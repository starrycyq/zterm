const std = @import("std");
const c = @import("../c.zig").c;
const Language = @import("../domain/language.zig").Language;
const ExecutionRouter = @import("../infrastructure/execution/execution_router.zig").ExecutionRouter;
const theme = @import("theme.zig");
const presentation = @import("../presentation/common.zig");
const fonts = @import("fonts.zig");
const syntax = @import("syntax_highlight.zig");
const markdown_render = @import("markdown_render.zig");
const icons = @import("icons.zig");
const i18n = @import("../core/i18n.zig");
const status_bar = @import("status_bar.zig");
const ScriptParser = @import("../application/script_parser.zig").ScriptParser;
const ScriptBlock = @import("../domain/script_block.zig").ScriptBlock;
const ParseResult = @import("../domain/script_block.zig").ParseResult;

/// Simple message struct for rendering conversation history in the center panel.
pub const ConvMessage = struct {
    role: enum { user, assistant, system },
    content: []const u8,
};

pub const CodeBlock = struct {
    language: Language,
    code: []const u8,
    owned: bool,
};

/// A round of AI-generated code — one per AI response
pub const CodeRound = struct {
    round_num: u32,
    blocks: std.ArrayList(CodeBlock),
    exec_success: ?bool, // null = not executed yet

    pub fn init(allocator: std.mem.Allocator, round_num: u32) CodeRound {
        _ = allocator;
        return .{
            .round_num = round_num,
            .blocks = std.ArrayList(CodeBlock).empty,
            .exec_success = null,
        };
    }

    pub fn deinit(self: *CodeRound, allocator: std.mem.Allocator) void {
        for (self.blocks.items) |*b| if (b.owned) allocator.free(b.code);
        self.blocks.deinit(allocator);
    }
};

pub const ExecutionResult = struct {
    success: bool,
    output: []const u8,
    error_msg: []const u8,
    execution_time_ms: u64,
};

/// An open file tab — VSCode-style multi-tab editor. Each tab owns its own
/// edit buffer so switching between files preserves unsaved edits per file.
/// `view_mode` toggles between syntax-highlighted read-only display (View)
/// and editable plain InputText (Edit). Default is View so code shows colors
/// immediately — Edit is a toggle for when the user actually wants to type.
pub const OpenTab = struct {
    path: []const u8, // owned — full path
    name: []const u8, // owned — basename for tab label
    language: Language,
    buffer: []u8, // owned — dynamically allocated file content + null terminator
    buffer_len: usize,
    view_mode: bool,
    /// OpenGL texture ID for image preview (null if not an image)
    image_texture_id: ?u64,
    image_width: u32,
    image_height: u32,

    fn deinit(self: *OpenTab, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
        allocator.free(self.name);
        allocator.free(self.buffer);
        if (self.image_texture_id) |tex| {
            var tex_u32: c.GLuint = @intCast(tex);
            c.glDeleteTextures(1, &tex_u32);
        }
    }
};

pub const CodeWorkspace = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    code_rounds: std.ArrayList(CodeRound),
    round_counter: u32,
    last_result: ?ExecutionResult,
    pending_code: []const u8,
    /// Multi-tab: list of open files + index of the visible/active tab.
    open_tabs: std.ArrayList(OpenTab),
    active_tab_idx: usize,
    /// Set to true by openFile()/closeTab() to force the tab bar to switch to
    /// active_tab_idx on the next render frame. ImGui's TabBar maintains its
    /// own internal selected-tab state — without ImGuiTabItemFlags_SetSelected,
    /// opening file B while file A is active leaves A selected even though
    /// active_tab_idx points at B. Cleared after one frame so user clicks work.
    force_tab_select: bool,
    selected_language: Language,
    /// Preview mode: file editor or AI reply viewer
    preview_mode: enum { file, ai_reply },
    /// Latest AI response text (set by Conversation for AI reply preview)
    latest_ai_response: []const u8,
    text_id_counter: u32,
    codeblock_id_counter: u32,

    pub fn init(allocator: std.mem.Allocator, io: std.Io) CodeWorkspace {
        var self: CodeWorkspace = undefined;
        self.allocator = allocator;
        self.io = io;
        self.code_rounds = std.ArrayList(CodeRound).empty;
        self.round_counter = 0;
        self.last_result = null;
        self.pending_code = "";
        self.open_tabs = std.ArrayList(OpenTab).empty;
        self.active_tab_idx = 0;
        self.force_tab_select = false;
        self.selected_language = .Python;
        self.preview_mode = .ai_reply;
        self.latest_ai_response = "";
        self.text_id_counter = 0;
        self.codeblock_id_counter = 0;
        return self;
    }

    pub fn deinit(self: *CodeWorkspace) void {
        for (self.code_rounds.items) |*r| r.deinit(self.allocator);
        self.code_rounds.deinit(self.allocator);
        for (self.open_tabs.items) |*t| t.deinit(self.allocator);
        self.open_tabs.deinit(self.allocator);
        if (self.last_result) |*r| {
            self.allocator.free(r.output);
            self.allocator.free(r.error_msg);
        }
        if (self.pending_code.len > 0) self.allocator.free(self.pending_code);
        if (self.latest_ai_response.len > 0) self.allocator.free(self.latest_ai_response);
    }

    /// Start a new code round for a fresh AI response
    pub fn startCodeRound(self: *CodeWorkspace) !void {
        self.round_counter += 1;
        const round = CodeRound.init(self.allocator, self.round_counter);
        try self.code_rounds.append(self.allocator, round);
    }

    /// Add a code block to the current (latest) round
    pub fn addCodeToCurrentRound(self: *CodeWorkspace, language: Language, code: []const u8) !void {
        if (self.code_rounds.items.len == 0) try self.startCodeRound();
        const round = &self.code_rounds.items[self.code_rounds.items.len - 1];
        try round.blocks.append(self.allocator, .{ .language = language, .code = try self.allocator.dupe(u8, code), .owned = true });
    }

    pub fn setPendingCode(self: *CodeWorkspace, code: []const u8) !void {
        const new_code = try self.allocator.dupe(u8, code);
        if (self.pending_code.len > 0) self.allocator.free(self.pending_code);
        self.pending_code = new_code;
    }

    /// Set the latest AI response for AI reply preview mode
    pub fn setLatestAIResponse(self: *CodeWorkspace, response: []const u8) !void {
        const new_resp = try self.allocator.dupe(u8, response);
        if (self.latest_ai_response.len > 0) self.allocator.free(self.latest_ai_response);
        self.latest_ai_response = new_resp;
    }

    /// Open a file into the multi-tab editor. If the file is already open in
    /// an existing tab, switch to it. Otherwise load its content into a new tab
    /// and make it active. Returns true if a new tab was created.
    pub fn openFile(self: *CodeWorkspace, path: []const u8) bool {
        // Check if already open — switch to existing tab
        for (self.open_tabs.items, 0..) |*tab, i| {
            if (std.mem.eql(u8, tab.path, path)) {
                if (self.active_tab_idx != i) {
                    self.active_tab_idx = i;
                    self.force_tab_select = true;
                    self.selected_language = tab.language;
                }
                return false;
            }
        }

        // Load file content
        const file = std.Io.Dir.cwd().openFile(self.io, path, .{}) catch return false;
        defer file.close(self.io);

        // Load file content using readStreaming (Zig 0.16 safe pattern)
        var content_list = std.ArrayList(u8).empty;
        defer content_list.deinit(self.allocator);
        var read_buf: [8192]u8 = undefined;
        while (content_list.items.len < 2 * 1024 * 1024) {
            const max_read = @min(read_buf.len, 2 * 1024 * 1024 - content_list.items.len);
            const n = file.readStreaming(self.io, &[_][]u8{read_buf[0..max_read]}) catch break;
            if (n == 0) break;
            content_list.appendSlice(self.allocator, read_buf[0..n]) catch break;
        }
        const content = content_list.items;
        const size = content.len;

        const lang = Language.fromPath(path);
        const name = std.fs.path.basename(path);

        // Image preview: decode with stb_image and create OpenGL texture.
        // Images don't need a text buffer.
        var image_texture_id: ?u64 = null;
        var image_width: u32 = 0;
        var image_height: u32 = 0;
        if (isImageFile(path)) {
            if (!loadImageTexture(self.allocator, path, &image_texture_id, &image_width, &image_height)) {
                return false; // image decode failed — don't open the tab
            }
        }

        // Text files: limit to 2MB (HTML/Markdown/JSON redesign pages are routinely >32KB)
        if (image_texture_id == null and size > 2 * 1024 * 1024) return false;

        // Allocate text buffer (content + null terminator); images get a 1-byte buffer
        const buf_len: usize = if (image_texture_id != null) 1 else @as(usize, @intCast(size)) + 1;
        const buffer = self.allocator.alloc(u8, buf_len) catch return false;

        if (image_texture_id != null) {
            buffer[0] = 0;
        } else {
            // JSON auto-format: parse and re-serialize with indentation
            if (lang == .JSON) {
                const formatted = formatJson(self.allocator, content) orelse content;
                if (formatted.ptr != content.ptr) {
                    @memcpy(buffer[0..formatted.len], formatted);
                    buffer[formatted.len] = 0;
                    self.allocator.free(formatted);
                } else {
                    @memcpy(buffer[0..content.len], content);
                    buffer[content.len] = 0;
                }
            } else {
                @memcpy(buffer[0..content.len], content);
                buffer[content.len] = 0;
            }
            // content is owned by content_list — freed by defer deinit
        }

        // Allocate path/name before the struct literal so we can free them
        // manually if the list append fails.
        const path_dup = self.allocator.dupe(u8, path) catch {
            self.allocator.free(buffer);
            return false;
        };
        const name_dup = self.allocator.dupe(u8, name) catch {
            self.allocator.free(buffer);
            self.allocator.free(path_dup);
            return false;
        };

        const tab: OpenTab = .{
            .path = path_dup,
            .name = name_dup,
            .language = lang,
            .buffer = buffer,
            .buffer_len = if (image_texture_id != null) 0 else size,
            .view_mode = true,
            .image_texture_id = image_texture_id,
            .image_width = image_width,
            .image_height = image_height,
        };

        self.open_tabs.append(self.allocator, tab) catch {
            self.allocator.free(tab.path);
            self.allocator.free(tab.name);
            self.allocator.free(tab.buffer);
            return false;
        };
        self.active_tab_idx = self.open_tabs.items.len - 1;
        self.force_tab_select = true;
        self.selected_language = lang;
        return true;
    }

    /// Close a tab by index. Adjusts active_tab_idx to stay in bounds.
    pub fn closeTab(self: *CodeWorkspace, idx: usize) void {
        if (idx >= self.open_tabs.items.len) return;
        self.open_tabs.items[idx].deinit(self.allocator);
        _ = self.open_tabs.orderedRemove(idx);
        if (self.active_tab_idx >= self.open_tabs.items.len) {
            self.active_tab_idx = if (self.open_tabs.items.len > 0) self.open_tabs.items.len - 1 else 0;
            self.force_tab_select = true;
        }
        if (self.open_tabs.items.len > 0) {
            self.selected_language = self.open_tabs.items[self.active_tab_idx].language;
        }
    }

    /// Pointer to the active tab, or null if no tabs are open.
    pub fn activeTab(self: *CodeWorkspace) ?*OpenTab {
        if (self.open_tabs.items.len == 0) return null;
        if (self.active_tab_idx >= self.open_tabs.items.len) return null;
        return &self.open_tabs.items[self.active_tab_idx];
    }

    /// Active tab's code as a slice (null-terminated buffer contents).
    pub fn getActiveCode(self: *CodeWorkspace) []const u8 {
        if (self.activeTab()) |tab| {
            return std.mem.sliceTo(tab.buffer, 0);
        }
        return "";
    }

    /// Write the active tab's edit buffer back to its file on disk.
    /// Returns true on success. Uses the same std.Io createFile pattern as
    /// config.saveToFile — createFile truncates by default so the old content
    /// is fully replaced.
    pub fn saveActiveFile(self: *CodeWorkspace) bool {
        const tab = self.activeTab() orelse return false;
        const content = std.mem.sliceTo(tab.buffer, 0);
        const file = std.Io.Dir.cwd().createFile(self.io, tab.path, .{}) catch return false;
        defer file.close(self.io);
        var wbuf: [4096]u8 = undefined;
        var writer = file.writer(self.io, &wbuf);
        writer.interface.writeAll(content) catch return false;
        return true;
    }

    pub fn clear(self: *CodeWorkspace) void {
        if (self.pending_code.len > 0) self.allocator.free(self.pending_code);
        self.pending_code = "";
        for (self.code_rounds.items) |*r| r.deinit(self.allocator);
        self.code_rounds.clearRetainingCapacity();
        self.round_counter = 0;
        if (self.last_result) |*r| {
            self.allocator.free(r.output);
            self.allocator.free(r.error_msg);
            self.last_result = null;
        }
        // Close all editor tabs
        for (self.open_tabs.items) |*t| t.deinit(self.allocator);
        self.open_tabs.clearRetainingCapacity();
        self.active_tab_idx = 0;
        self.force_tab_select = false;
        // Clear AI reply preview
        if (self.latest_ai_response.len > 0) self.allocator.free(self.latest_ai_response);
        self.latest_ai_response = "";
        // Reset preview mode to file view
        self.preview_mode = .ai_reply;
    }

    /// Set execution result — duplicates the provided strings (caller retains ownership)
    pub fn setExecutionResult(self: *CodeWorkspace, success: bool, output: []const u8, error_msg: []const u8, time_ms: u64) !void {
        // Dup first, then free old values (avoid use-after-free if dupe fails)
        const new_output = try self.allocator.dupe(u8, output);
        const new_error = try self.allocator.dupe(u8, error_msg);
        if (self.last_result) |*r| {
            self.allocator.free(r.output);
            self.allocator.free(r.error_msg);
        }
        self.last_result = .{
            .success = success,
            .output = new_output,
            .error_msg = new_error,
            .execution_time_ms = time_ms,
        };
    }

    /// Set execution result taking ownership of the provided strings
    pub fn setExecutionResultOwned(self: *CodeWorkspace, success: bool, output: []const u8, error_msg: []const u8, time_ms: u64) void {
        if (self.last_result) |*r| {
            self.allocator.free(r.output);
            self.allocator.free(r.error_msg);
        }
        self.last_result = .{
            .success = success,
            .output = output,
            .error_msg = error_msg,
            .execution_time_ms = time_ms,
        };
    }

    fn doRun(self: *CodeWorkspace, router: ?*ExecutionRouter) void {
        const r = router orelse return;

        const code = self.getActiveCode();
        if (code.len == 0) return;

        const start = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        const result = r.execute(.{
            .language = self.selected_language,
            .code = code,
            .timeout_ms = 30000,
            .working_dir = null,
        }) catch |err| {
            const end = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
            const emsg = switch (err) {
                error.UnsupportedLanguage => i18n.tr("unsupported_lang"),
                error.InterpreterNotAvailable => i18n.tr("interpreter_not_installed"),
                error.ExecutionFailed => i18n.tr("execution_failed"),
                error.InvalidCode => i18n.tr("invalid_code"),
                error.Timeout => i18n.tr("execution_timeout"),
            };
            self.setExecutionResult(false, "", emsg, @intCast(end - start)) catch |err2| std.log.warn("Failed to set execution result: {}", .{err2});
            return;
        };

        const end = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        var mutable_result = result;
        const buffers = mutable_result.consume();
        self.setExecutionResultOwned(result.success, buffers.stdout, buffers.stderr, @intCast(end - start));
        mutable_result.deinit();
    }

    /// render with execution router for the Run button
    /// If conversation_messages is non-null, renders AI reply from conversation history
    /// instead of latest_ai_response.
    pub fn render(self: *CodeWorkspace, router: ?*ExecutionRouter, btn_w: f32, btn_h: f32, editor_margin: f32, conversation_messages: ?[]const ConvMessage) void {
        _ = btn_w;
        _ = btn_h;
        _ = editor_margin;

        // === Editor panel with complete border frame ===
        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.bg_primary());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 0, .y = 0 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 6.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);
        if (c.ImGui_BeginChild("##editor_panel", c.ImVec2{ .x = -1, .y = -1 }, c.ImGuiChildFlags_Borders, c.ImGuiWindowFlags_NoScrollbar)) {
        // === Preview mode toggle: File / AI Reply ===
        {
            const file_label = i18n.tr("file_preview");
            const ai_label = i18n.tr("ai_reply");
            var mlb: [32]u8 = undefined;
            const mode_label = std.fmt.bufPrintZ(&mlb, "{s} | {s}", .{ file_label, ai_label }) catch "File | AI Reply";
            if (c.ImGui_Button(mode_label)) {
                self.preview_mode = if (self.preview_mode == .file) .ai_reply else .file;
            }
        }
        c.ImGui_Spacing();

        if (self.preview_mode == .ai_reply) {
            self.renderAIReplyPreview(conversation_messages);
        } else {
        var close_idx: ?usize = null;

        if (self.open_tabs.items.len > 0) {
            if (c.ImGui_BeginTabBar("##editor_tabs", c.ImGuiTabBarFlags_Reorderable | c.ImGuiTabBarFlags_FittingPolicyScroll | c.ImGuiTabBarFlags_DrawSelectedOverline)) {
                const target_idx = self.active_tab_idx;
                var i: usize = 0;
                while (i < self.open_tabs.items.len) {
                    const tab = &self.open_tabs.items[i];
                    var open: bool = true;
                    var lb: [256]u8 = undefined;
                    const label = std.fmt.bufPrintZ(&lb, "{s}##tab{d}", .{ tab.name, i }) catch break;

                    const tab_flags: c.ImGuiTabItemFlags = if (self.force_tab_select and i == target_idx)
                        c.ImGuiTabItemFlags_SetSelected
                    else
                        0;

                    if (c.ImGui_BeginTabItem(label, &open, tab_flags)) {
                        if (!self.force_tab_select) {
                            self.active_tab_idx = i;
                            self.selected_language = tab.language;
                        }
                        c.ImGui_EndTabItem();
                    }

                    if (!open) close_idx = i;
                    i += 1;
                }
                c.ImGui_EndTabBar();
                self.force_tab_select = false;
            }
        }

        if (close_idx) |idx| {
            self.closeTab(idx);
        }

        // === Breadcrumb path bar ===
        if (self.activeTab()) |tab| {
            fonts.pushFontSmall();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_ItemSpacing, c.ImVec2{ .x = 3, .y = 4 });

            c.ImGui_TextUnformatted(icons.folder_open);
            c.ImGui_SameLineEx(0, 4);

            const path = tab.path;
            var seg_start: usize = 0;
            var first = true;
            var i: usize = 0;
            while (i <= path.len) : (i += 1) {
                const is_sep = i < path.len and (path[i] == '/' or path[i] == '\\');
                const is_end = i == path.len;
                if (is_sep or is_end) {
                    if (i > seg_start) {
                        const seg = path[seg_start..i];
                        if (!first) {
                            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_disabled());
                            c.ImGui_TextUnformatted(icons.chevron_right);
                            c.ImGui_PopStyleColor();
                            c.ImGui_SameLineEx(0, 3);
                        }
                        if (is_end) {
                            c.ImGui_PopStyleColor(); // pop muted
                            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
                            c.ImGui_TextUnformattedEx(seg.ptr, seg.ptr + seg.len);
                            c.ImGui_PopStyleColor();
                            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
                        } else {
                            c.ImGui_TextUnformattedEx(seg.ptr, seg.ptr + seg.len);
                        }
                        c.ImGui_SameLineEx(0, 3);
                        first = false;
                    }
                    seg_start = i + 1;
                }
            }
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            fonts.popFont();

            // Thin separator line below breadcrumb
            c.ImGui_Spacing();
        }

        // === Editor area for active tab ===
        if (self.activeTab()) |tab| {
            c.ImGui_Spacing();

            // View / Edit mode toggle — sits at the top-right of the editor.
            // View = syntax-highlighted read-only display (colorful).
            // Edit = plain InputText, editable but monochrome.
            {
                const label_str: []const u8 = if (tab.view_mode) i18n.tr("view") else i18n.tr("edit");
                var lb2: [16]u8 = undefined;
                const label_z = std.fmt.bufPrintZ(&lb2, "{s}", .{label_str}) catch i18n.tr("view");
                const text_sz = c.ImGui_CalcTextSize(label_z);
                const pad_x: f32 = 12.0 * 2; // FramePadding.x * 2
                const btn_total_w = text_sz.x + pad_x;
                // Right-align within the content region.
                // GetContentRegionAvail().x = usable width (excludes both left
                // and right WindowPadding). Adding it to the current cursor X
                // and subtracting the button width places the button flush right.
                // Previously used GetWindowWidth() - btn_total_w - WindowPadding.x
                // which was off by one WindowPadding.x (window width includes
                // both left+right padding, but cursor X is relative to content
                // start), causing the button to be clipped on the right.
                const avail_x = c.ImGui_GetContentRegionAvail().x;
                c.ImGui_SetCursorPosX(c.ImGui_GetCursorPosX() + avail_x - btn_total_w);
                theme.pushColor(c.ImGuiCol_Button, if (tab.view_mode) theme.CT.surface() else theme.CT.accent());
                theme.pushColor(c.ImGuiCol_ButtonHovered, if (tab.view_mode) theme.CT.surface_hover() else theme.CT.accent_hover());
                theme.pushColor(c.ImGuiCol_ButtonActive, if (tab.view_mode) theme.CT.surface_active() else theme.CT.accent_active());
                theme.pushColor(c.ImGuiCol_Text, if (tab.view_mode) theme.CT.text_secondary() else theme.CT.text_inverse());
                theme.pushColor(c.ImGuiCol_Border, if (tab.view_mode) theme.CT.border() else theme.CT.accent().withAlpha(0));
                c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 12, .y = 3 });
                if (c.ImGui_Button(label_z)) {
                    tab.view_mode = !tab.view_mode;
                }
                c.ImGui_PopStyleVar();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
            }

            if (tab.view_mode) {
                // === View mode ===
                var handled = false;
                theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.surface());
                theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
                c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 12, .y = 10 });
                c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, theme.Theme.radius_md);
                c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);

                const avail = c.ImGui_GetContentRegionAvail();
                const editor_h = @max(avail.y - 60.0 * fonts.g_dpi_scale, 80);
                var view_buf: [128]u8 = undefined;
                const view_id = std.fmt.bufPrintZ(&view_buf, "##view_{s}", .{tab.name}) catch "##view";

                // --- Image preview ---
                if (tab.image_texture_id) |tex_id| {
                    if (c.ImGui_BeginChild(view_id, c.ImVec2{ .x = -1, .y = editor_h }, c.ImGuiChildFlags_Borders, c.ImGuiWindowFlags_AlwaysVerticalScrollbar)) {
                        var img_w: f32 = @floatFromInt(tab.image_width);
                        var img_h: f32 = @floatFromInt(tab.image_height);
                        const area_w = c.ImGui_GetContentRegionAvail().x - 24;
                        const area_h = c.ImGui_GetContentRegionAvail().y - 24;
                        const scale = @min(area_w / img_w, area_h / img_h);
                        if (scale > 1.0) {
                            img_w = @floatFromInt(tab.image_width);
                            img_h = @floatFromInt(tab.image_height);
                        } else {
                            img_w *= scale;
                            img_h *= scale;
                        }
                        c.ImGui_Image(c.zterm_textureRefFromID(tex_id), c.ImVec2{ .x = img_w, .y = img_h });
                    }
                    c.ImGui_EndChild();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleColor();
                    c.ImGui_PopStyleColor();
                    handled = true;
                }

                // --- Markdown rendering ---
                if (!handled and tab.language == .Markdown) {
                    if (c.ImGui_BeginChild(view_id, c.ImVec2{ .x = -1, .y = editor_h }, c.ImGuiChildFlags_Borders, c.ImGuiWindowFlags_AlwaysVerticalScrollbar)) {
                        const content = std.mem.sliceTo(tab.buffer, 0);
                        markdown_render.renderMarkdown(content);
                    }
                    c.ImGui_EndChild();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleColor();
                    c.ImGui_PopStyleColor();
                    handled = true;
                }

                // --- HTML: syntax highlighted source + browser button ---
                if (!handled and tab.language == .HTML) {
                    if (c.ImGui_BeginChild(view_id, c.ImVec2{ .x = -1, .y = editor_h }, c.ImGuiChildFlags_Borders, c.ImGuiWindowFlags_AlwaysVerticalScrollbar)) {
                            fonts.pushFontCode();
                            const content = std.mem.sliceTo(tab.buffer, 0);
                            syntax.renderCode(content, tab.language);
                            fonts.popFont();
                        c.ImGui_EndChild();
                    }
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleColor();
                    c.ImGui_PopStyleColor();

                    // Browser open button — always visible, below the code view
                    c.ImGui_Spacing();
                    theme.pushColor(c.ImGuiCol_Button, theme.CT.accent());
                    theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.accent_hover());
                    theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.accent_active());
                    theme.pushColor(c.ImGuiCol_Text, theme.CT.text_inverse());
                    theme.pushColor(c.ImGuiCol_Border, theme.CT.accent().withAlpha(0));
                    c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 12, .y = 3 });
                    if (c.ImGui_Button(i18n.tr("browser_open"))) {
                        openInBrowser(tab.path);
                    }
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleColor();
                    c.ImGui_PopStyleColor();
                    c.ImGui_PopStyleColor();
                    c.ImGui_PopStyleColor();
                    c.ImGui_PopStyleColor();
                    handled = true;
                }

                // === Default: syntax-highlighted code ===
                if (!handled) {
                    if (c.ImGui_BeginChild(view_id, c.ImVec2{ .x = -1, .y = editor_h }, c.ImGuiChildFlags_Borders, c.ImGuiWindowFlags_AlwaysVerticalScrollbar)) {
                        fonts.pushFontCode();
                            const content = std.mem.sliceTo(tab.buffer, 0);
                            syntax.renderCode(content, tab.language);
                        fonts.popFont();
                    }
                    c.ImGui_EndChild();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleVar();
                    c.ImGui_PopStyleColor();
                    c.ImGui_PopStyleColor();
                }
            } else {
                // === Edit mode: plain editable InputText (monochrome) ===
                fonts.pushFontCode();
                theme.pushColor(c.ImGuiCol_FrameBg, theme.CT.surface());
                theme.pushColor(c.ImGuiCol_FrameBgHovered, theme.CT.surface());
                theme.pushColor(c.ImGuiCol_FrameBgActive, theme.CT.accent_light());
                theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
                theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
                c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 10, .y = 6 });

                const avail = c.ImGui_GetContentRegionAvail();
                const editor_h = @max(avail.y - 60.0 * fonts.g_dpi_scale, 80);
                _ = c.ImGui_InputTextMultilineEx("##editor", tab.buffer.ptr, tab.buffer.len, c.ImVec2{ .x = -1, .y = editor_h }, 0, null, null);

                c.ImGui_PopStyleVar();
                c.ImGui_PopStyleColor(); // Text
                c.ImGui_PopStyleColor(); // Border
                c.ImGui_PopStyleColor(); // FrameBgActive
                c.ImGui_PopStyleColor(); // FrameBgHovered
                c.ImGui_PopStyleColor(); // FrameBg
                fonts.popFont();

                // Save button — only shown in Edit mode. Writes the buffer
                // content back to the file on disk.
                c.ImGui_Spacing();
                theme.pushColor(c.ImGuiCol_Button, theme.CT.success());
                theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.success().withAlpha(0.85));
                theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.success().withAlpha(0.7));
                theme.pushColor(c.ImGuiCol_Text, theme.CT.text_inverse());
                theme.pushColor(c.ImGuiCol_Border, theme.CT.success().withAlpha(0));
                c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 16, .y = 5 });
                if (c.ImGui_Button(i18n.tr("save"))) {
                    if (self.saveActiveFile()) {
                        status_bar.setMessage(i18n.tr("file_saved"));
                    } else {
                        status_bar.setMessage(i18n.tr("save_failed"));
                    }
                }
                c.ImGui_PopStyleVar();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_SameLine();
            }

            c.ImGui_Spacing();

            // Run button: accent filled
            theme.pushColor(c.ImGuiCol_Button, theme.CT.accent());
            theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.accent_hover());
            theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.accent_active());
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_inverse());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.accent().withAlpha(0));
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 16, .y = 5 });
            if (c.ImGui_Button(i18n.tr("run"))) {
                self.doRun(router);
            }
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        } else {
            // Empty state — no tabs open
            c.ImGui_Spacing();
            c.ImGui_Spacing();
            fonts.pushFontTitle();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            c.ImGui_Text(i18n.tr("no_file_open"));
            c.ImGui_PopStyleColor();
            fonts.popFont();
            c.ImGui_Spacing();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_disabled());
            c.ImGui_Text(i18n.tr("open_file_hint"));
            c.ImGui_PopStyleColor();
        }

        } // end else (file preview mode)

        c.ImGui_EndChild();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        } // end BeginChild

        // AI code rounds — only shown in file view mode.
        // In AI reply mode, code is already rendered as structured segments
        // inside renderAIReplyPreview() above.
        if (self.preview_mode == .file and self.code_rounds.items.len > 0) {
            c.ImGui_Spacing();
            c.ImGui_Separator();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
            c.ImGui_Text(i18n.tr("ai_code"));
            c.ImGui_PopStyleColor();
            c.ImGui_Spacing();

            for (self.code_rounds.items, 0..) |*round, ri| {
                self.renderCodeRound(round, ri);
            }
        }

        if (self.pending_code.len > 0) {
            c.ImGui_Spacing();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.warning());
            defer c.ImGui_PopStyleColor();
            c.ImGui_Text(i18n.tr("generating"));
            theme.pushColor(c.ImGuiCol_FrameBg, theme.CT.bg_tertiary());
            defer c.ImGui_PopStyleColor();
            c.ImGui_PushTextWrapPos(c.ImGui_GetCursorPosX() + c.ImGui_GetContentRegionAvail().x);
            presentation.renderText(self.pending_code);
            c.ImGui_PopTextWrapPos();
        }

        if (self.last_result) |r| {
            c.ImGui_Spacing();
            renderResult(&r);
        }
    }

    fn doCopy(self: *CodeWorkspace) void {
        const code = self.getActiveCode();
        if (code.len > 0) {
            var buf: [32769]u8 = undefined;
            const len = @min(code.len, buf.len - 1);
            @memcpy(buf[0..len], code[0..len]);
            buf[len] = 0;
            c.ImGui_SetClipboardText(buf[0..].ptr);
        }
    }

    /// Render AI reply in the center panel — single scroll container,
    /// segments rendered inline in order, no per-segment scrollbars.
    /// If conversation_messages is provided, renders from conversation history.
    /// Otherwise falls back to latest_ai_response.
    fn renderAIReplyPreview(self: *CodeWorkspace, conversation_messages: ?[]const ConvMessage) void {
        self.text_id_counter = 0;
        self.codeblock_id_counter = 0;

        // Single scroll container for the entire AI reply
        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.bg_primary());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 12, .y = 10 });
        if (c.ImGui_BeginChild("##ai_reply_scroll", c.ImVec2{ .x = -1, .y = -1 }, 0, c.ImGuiWindowFlags_AlwaysVerticalScrollbar)) {
            if (conversation_messages) |msgs| {
                // Render from conversation history — assistant + system messages
                for (msgs) |msg| {
                    if (msg.role == .user) continue; // user messages shown in right panel
                    self.renderAISegmentsInline(msg.content);
                    c.ImGui_Spacing();
                }
            } else {
                // Fallback: render latest_ai_response
                const response = self.latest_ai_response;
                if (response.len == 0) {
                    c.ImGui_Spacing();
                    c.ImGui_Spacing();
                    fonts.pushFontTitle();
                    theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
                    c.ImGui_Text(i18n.tr("no_ai_reply"));
                    c.ImGui_PopStyleColor();
                    fonts.popFont();
                } else {
                    self.renderAISegmentsInline(response);
                }
            }
        }
        c.ImGui_EndChild();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleColor();
    }

    /// Parse and render all segments of a message using ScriptParser.
    fn renderAISegmentsInline(self: *CodeWorkspace, content: []const u8) void {
        var parse_result = ScriptParser.init(self.allocator).parse(content) catch return;
        defer parse_result.deinit(self.allocator);

        for (parse_result.blocks.items) |block| {
            switch (block.block_type) {
                .TextBlock => {
                    const body = stripIdentifiers(block.content);
                    if (body.len > 0) renderTextInline(body);
                },
                .CodeBlock => {
                    self.renderCodeInline(block.content, block.language.toString());
                },
                .ExecResult => {
                    self.renderSegmentChild(block.content, theme.CT.bg_secondary(), if (std.mem.indexOf(u8, block.content, "exit_code:0") != null) theme.CT.success() else theme.CT.warning());
                },
                .EnvInfo, .FileList => {
                    self.renderSegmentChild(block.content, theme.CT.bg_secondary(), theme.CT.accent());
                },
                .FileWritten, .FileEdited => {
                    self.renderSegmentChild(block.content, theme.CT.bg_secondary(), theme.CT.success());
                },
                .FileContent => {
                    self.renderSegmentChildCode(block.content);
                },
                .Error => {
                    self.renderSegmentChild(block.content, theme.CT.bg_secondary(), theme.CT.err());
                },
                .PhaseMarker, .ActionBlock => {},
            }
        }
    }

    /// Render a segment as a child with bg tint and text color.
    fn renderSegmentChild(self: *CodeWorkspace, content: []const u8, bg: anytype, text_color: anytype) void {
        var md_buf: [4096]u8 = undefined;
        const body = stripMarkdownInto(&md_buf, stripIdentifiers(content));
        c.ImGui_Spacing();
        theme.pushColor(c.ImGuiCol_ChildBg, bg);
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 8, .y = 6 });
        var id_buf: [32]u8 = undefined;
        const id = std.fmt.bufPrintZ(&id_buf, "##seg_{d}", .{self.text_id_counter}) catch "##seg";
        self.text_id_counter += 1;
        if (c.ImGui_BeginChild(id, c.ImVec2{ .x = -1, .y = 0 }, 0, 0)) {
            theme.pushColor(c.ImGuiCol_Text, text_color);
            fonts.pushFontNormal();
            c.ImGui_PushTextWrapPos(c.ImGui_GetContentRegionAvail().x - 4);
            presentation.renderText(body);
            c.ImGui_PopTextWrapPos();
            fonts.popFontNormal();
            c.ImGui_PopStyleColor();
        }
        c.ImGui_EndChild();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleColor();
    }

    /// Render a segment as a child with code font (for file content).
    fn renderSegmentChildCode(self: *CodeWorkspace, content: []const u8) void {
        c.ImGui_Spacing();
        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.bg_secondary());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 8, .y = 6 });
        var id_buf: [32]u8 = undefined;
        const id = std.fmt.bufPrintZ(&id_buf, "##segcode_{d}", .{self.text_id_counter}) catch "##segcode";
        self.text_id_counter += 1;
        if (c.ImGui_BeginChild(id, c.ImVec2{ .x = -1, .y = 0 }, 0, 0)) {
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
            fonts.pushFontCode();
            syntax.renderCode(content, self.selected_language);
            fonts.popFont();
            c.ImGui_PopStyleColor();
        }
        c.ImGui_EndChild();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleColor();
    }

    /// Render plain text inline — just text, no card border.
    fn renderTextInline(content: []const u8) void {
        var md_buf: [4096]u8 = undefined;
        const body = stripMarkdownInto(&md_buf, stripIdentifiers(content));
        if (body.len == 0) return;
        c.ImGui_Spacing();
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
        fonts.pushFontNormal();
        c.ImGui_PushTextWrapPos(c.ImGui_GetContentRegionAvail().x - 4);
        presentation.renderText(body);
        c.ImGui_PopTextWrapPos();
        fonts.popFontNormal();
        c.ImGui_PopStyleColor();
    }

    /// Render a code block as a collapsible card.
    fn renderCodeInline(self: *CodeWorkspace, code: []const u8, lang: []const u8) void {
        c.ImGui_Spacing();

        const detected_lang = blk: {
            if (std.mem.eql(u8, lang, "python") or std.mem.eql(u8, lang, "py")) break :blk Language.Python;
            if (std.mem.eql(u8, lang, "zig")) break :blk Language.Zig;
            if (std.mem.eql(u8, lang, "javascript") or std.mem.eql(u8, lang, "js")) break :blk Language.JavaScript;
            if (std.mem.eql(u8, lang, "typescript") or std.mem.eql(u8, lang, "ts")) break :blk Language.TypeScript;
            if (std.mem.eql(u8, lang, "go")) break :blk Language.Go;
            if (std.mem.eql(u8, lang, "rust")) break :blk Language.Rust;
            if (std.mem.eql(u8, lang, "c")) break :blk Language.C;
            if (std.mem.eql(u8, lang, "cpp") or std.mem.eql(u8, lang, "c++")) break :blk Language.Cpp;
            if (std.mem.eql(u8, lang, "html")) break :blk Language.HTML;
            if (std.mem.eql(u8, lang, "json")) break :blk Language.JSON;
            if (std.mem.eql(u8, lang, "markdown") or std.mem.eql(u8, lang, "md")) break :blk Language.Markdown;
            break :blk self.selected_language;
        };

        // Collapsible header with unique ID
        var label_buf: [80]u8 = undefined;
        const lang_display = if (lang.len > 0) lang else "text";
        const label = std.fmt.bufPrintZ(&label_buf, "{s} {s}##code_{d}", .{ icons.code, lang_display, self.codeblock_id_counter }) catch "##code";
        self.codeblock_id_counter += 1;
        theme.pushColor(c.ImGuiCol_Text, theme.CT.success());
        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.bg_secondary());
        if (c.ImGui_CollapsingHeader(label, 0)) {
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 8, .y = 6 });
            var id_buf: [32]u8 = undefined;
            const id = std.fmt.bufPrintZ(&id_buf, "##code_{d}", .{self.codeblock_id_counter}) catch "##code";
            self.codeblock_id_counter += 1;
            if (c.ImGui_BeginChild(id, c.ImVec2{ .x = -1, .y = 0 }, 0, 0)) {
                theme.pushColor(c.ImGuiCol_Text, theme.CT.success());
                fonts.pushFontCode();
                syntax.renderCode(code, detected_lang);
                fonts.popFont();
                c.ImGui_PopStyleColor();
            }
            c.ImGui_EndChild();
            c.ImGui_PopStyleVar();
        }
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
    }

    /// Strip identifier markers (<<<XXX>>> and <<<END_XXX>>>) from content
    fn stripIdentifiers(content: []const u8) []const u8 {
        var start: usize = 0;
        var end = content.len;
        // Skip leading identifier
        if (std.mem.indexOf(u8, content, "<<<") == null) return content;
        const first_nl = std.mem.indexOf(u8, content, "\n") orelse return content[3..];
        start = first_nl + 1;
        // Strip trailing end tag
        if (std.mem.lastIndexOf(u8, content, ">>>")) |last_gt| {
            // Check if there's a newline before the end tag
            const before_tag = content[0..last_gt];
            if (std.mem.lastIndexOf(u8, before_tag, "\n")) |last_nl| {
                end = last_nl;
                }
            }
        if (start >= end) return "";
        return content[start..end];
    }

    /// Strip markdown formatting markers (**bold**, ## headings) in-place.
    /// Writes result into out buffer, returns slice of out.
    fn stripMarkdownInto(out: []u8, content: []const u8) []const u8 {
        if (content.len > out.len) return content; // too long, skip stripping
        var j: usize = 0;
        var i: usize = 0;
        while (i < content.len) : (i += 1) {
            // Skip ** pairs
            if (i + 1 < content.len and content[i] == '*' and content[i + 1] == '*') {
                i += 1; // skip both **
                continue;
            }
            // Skip ## heading markers
            if (i + 1 < content.len and content[i] == '#' and content[i + 1] == '#') {
                while (i < content.len and (content[i] == '#' or content[i] == ' ')) i += 1;
                i -= 1; // will be +1'd by loop
                continue;
            }
            out[j] = content[i];
            j += 1;
        }
        return out[0..j];
    }

    fn renderCodeRound(self: *CodeWorkspace, round: *const CodeRound, round_idx: usize) void {

        // Round header
        const round_num_str = std.fmt.allocPrint(self.allocator, "{d}", .{round.round_num}) catch return;
        defer self.allocator.free(round_num_str);
        const round_text = i18n.trFmt(self.allocator, i18n.tr("round"), &[_][]const u8{round_num_str}) catch return;
        defer self.allocator.free(round_text);
        var hb: [128]u8 = undefined;
        const header = std.fmt.bufPrintZ(&hb, "{s}##round{d}", .{ round_text, round_idx }) catch return;

        // Bordered child window for the entire round — semi-transparent, rounded
        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.accent().withAlpha(0.03));
        theme.pushColor(c.ImGuiCol_Border, theme.CT.accent().withAlpha(0.2));
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 10, .y = 8 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 8.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);
        defer {
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        // Calculate height: max 300px per round, or auto-size if small
        const max_round_h: f32 = 300.0 * fonts.g_dpi_scale;
        if (c.ImGui_BeginChild(header, c.ImVec2{ .x = -1, .y = max_round_h }, c.ImGuiChildFlags_Borders, c.ImGuiWindowFlags_None)) {
            // Round title bar
            theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
            var rns: [32]u8 = undefined;
            const round_num_str2 = std.fmt.bufPrint(&rns, "{d}", .{round.round_num}) catch "";
            var completed_text: []const u8 = "";
            var alloc_r_ok: bool = false;
            const alloc_r = i18n.trFmt(self.allocator, i18n.tr("round"), &[_][]const u8{round_num_str2});
            if (alloc_r) |t| { completed_text = t; alloc_r_ok = true; } else |_| {}
            defer if (alloc_r_ok) self.allocator.free(completed_text);
            var tb: [64]u8 = undefined;
            c.ImGui_Text(std.fmt.bufPrintZ(&tb, "{s}  ", .{completed_text}) catch "");
            c.ImGui_PopStyleColor();

            c.ImGui_SameLine();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            var cb: [32]u8 = undefined;
            var bns: [32]u8 = undefined;
            const block_num_str = std.fmt.bufPrint(&bns, "{d}", .{round.blocks.items.len}) catch "";
            var blocks_text: []const u8 = "";
            var alloc_b_ok: bool = false;
            const alloc_b = i18n.trFmt(self.allocator, i18n.tr("blocks"), &[_][]const u8{block_num_str});
            if (alloc_b) |t| { blocks_text = t; alloc_b_ok = true; } else |_| {}
            defer if (alloc_b_ok) self.allocator.free(blocks_text);
            c.ImGui_Text(std.fmt.bufPrintZ(&cb, "{s}", .{blocks_text}) catch "");
            c.ImGui_PopStyleColor();

            if (round.exec_success) |s| {
                c.ImGui_SameLine();
                if (s) {
                    theme.pushColor(c.ImGuiCol_Text, theme.CT.success());
                    c.ImGui_Text(i18n.tr("success"));
                } else {
                    theme.pushColor(c.ImGuiCol_Text, theme.CT.warning());
                    c.ImGui_Text(i18n.tr("retry"));
                }
                c.ImGui_PopStyleColor();
            }

            c.ImGui_Spacing();
            c.ImGui_Separator();
            c.ImGui_Spacing();

            // Render each code block within this round
            for (round.blocks.items, 0..) |*block, bi| {
                // Block header: language label + copy button
                var lb: [64]u8 = undefined;
                const lang_label = std.fmt.bufPrintZ(&lb, "{s}##lang_r{d}_b{d}", .{ block.language.toString(), round_idx, bi }) catch continue;

                if (c.ImGui_CollapsingHeader(lang_label, c.ImGuiTreeNodeFlags_DefaultOpen)) {
                    // Code display with syntax highlighting and subtle bg
                    theme.pushColor(c.ImGuiCol_ChildBg, theme.ImVec4.hex(0x1E1E2E).withAlpha(0.04));
                    c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 8, .y = 5 });
                    c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 4.0);
                    c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 0.0);
                    defer {
                        c.ImGui_PopStyleVar();
                        c.ImGui_PopStyleVar();
                        c.ImGui_PopStyleVar();
                        c.ImGui_PopStyleColor();
                    }

                    // Render code in a child window for scrollability
                    var code_buf: [128]u8 = undefined;
                    const code_child = std.fmt.bufPrintZ(&code_buf, "##code_r{d}_b{d}", .{ round_idx, bi }) catch "##code";
                    if (c.ImGui_BeginChild(code_child, c.ImVec2{ .x = -1, .y = 0 }, c.ImGuiChildFlags_AutoResizeY, 0)) {
                        fonts.pushFontSmall();
                        syntax.renderCode(block.code, block.language);
                        fonts.popFont();
                    }
                    c.ImGui_EndChild();

                    c.ImGui_Spacing();

                    // Copy button for this block
                    var cpb: [64]u8 = undefined;
                    const copy_label = std.fmt.bufPrintZ(&cpb, "{s}##cp_r{d}_b{d}", .{ i18n.tr("copy"), round_idx, bi }) catch i18n.tr("copy");
                    theme.pushColor(c.ImGuiCol_Button, theme.CT.surface());
                    theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.surface_hover());
                    theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
                    theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
                    c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 12, .y = 3 });
                    defer {
                        c.ImGui_PopStyleVar();
                        c.ImGui_PopStyleColor();
                        c.ImGui_PopStyleColor();
                        c.ImGui_PopStyleColor();
                        c.ImGui_PopStyleColor();
                    }
                    if (c.ImGui_Button(copy_label)) {
                        var tmp: [32769]u8 = undefined;
                        const len = @min(block.code.len, tmp.len - 1);
                        @memcpy(tmp[0..len], block.code[0..len]);
                        tmp[len] = 0;
                        c.ImGui_SetClipboardText(tmp[0..].ptr);
                    }
                }
                c.ImGui_Spacing();
            }
        }
        c.ImGui_EndChild();

        c.ImGui_Spacing();
    }

    fn renderResult(result: *const ExecutionResult) void {
        c.ImGui_Spacing();

        // Full-width status bar — green for OK, warm amber for attention needed
        if (result.success) {
            theme.pushColor(c.ImGuiCol_Button, theme.CT.success().withAlpha(0.12));
            theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.success().withAlpha(0.18));
            theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.success().withAlpha(0.24));
            theme.pushColor(c.ImGuiCol_Text, theme.CT.success());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.success().withAlpha(0.25));
        } else {
            theme.pushColor(c.ImGuiCol_Button, theme.CT.warning().withAlpha(0.12));
            theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.warning().withAlpha(0.18));
            theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.warning().withAlpha(0.24));
            theme.pushColor(c.ImGuiCol_Text, theme.CT.warning());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.warning().withAlpha(0.25));
        }
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 16, .y = 10 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameRounding, 8.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameBorderSize, 1.0);
        defer {
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        // Status text — big, friendly
        var sb: [128]u8 = undefined;
        if (result.success) {
            var ms_buf: [32]u8 = undefined;
            const ms_str = std.fmt.bufPrint(&ms_buf, "{d}", .{result.execution_time_ms}) catch "";
            const fmt_c = i18n.tr("completed");
            var wi: usize = 0;
            var ri: usize = 0;
            while (ri < fmt_c.len and wi < sb.len - 1) : (ri += 1) {
                if (ri + 1 < fmt_c.len and fmt_c[ri] == '{' and (fmt_c[ri + 1] == 's' or fmt_c[ri + 1] == 'd')) {
                    for (ms_str) |ch| { sb[wi] = ch; wi += 1; }
                    ri += 1;
                } else {
                    sb[wi] = fmt_c[ri]; wi += 1;
                }
            }
            sb[wi] = 0;
            const status_text = sb[0..wi :0];
            _ = c.ImGui_ButtonEx(status_text, c.ImVec2{ .x = -1, .y = 0 });
        } else {
            var ms_buf2: [32]u8 = undefined;
            const ms_str2 = std.fmt.bufPrint(&ms_buf2, "{d}", .{result.execution_time_ms}) catch "";
            const fmt_n = i18n.tr("needs_attention");
            var wi2: usize = 0;
            var ri2: usize = 0;
            while (ri2 < fmt_n.len and wi2 < sb.len - 1) : (ri2 += 1) {
                if (ri2 + 1 < fmt_n.len and fmt_n[ri2] == '{' and (fmt_n[ri2 + 1] == 's' or fmt_n[ri2 + 1] == 'd')) {
                    for (ms_str2) |ch| { sb[wi2] = ch; wi2 += 1; }
                    ri2 += 1;
                } else {
                    sb[wi2] = fmt_n[ri2]; wi2 += 1;
                }
            }
            sb[wi2] = 0;
            const status_text = sb[0..wi2 :0];
            _ = c.ImGui_ButtonEx(status_text, c.ImVec2{ .x = -1, .y = 0 });
        }

        // Output section
        if (result.output.len > 0) {
            c.ImGui_Spacing();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 8, .y = 4 });
            c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameRounding, 4.0);
            theme.pushColor(c.ImGuiCol_FrameBg, theme.CT.bg_secondary().withAlpha(0.5));
            c.ImGui_PushTextWrapPos(c.ImGui_GetCursorPosX() + c.ImGui_GetContentRegionAvail().x);
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
            presentation.renderText(result.output);
            c.ImGui_PopStyleColor();
            c.ImGui_PopTextWrapPos();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
        }

        // Error section — clear red signal for failures
        if (!result.success and result.error_msg.len > 0) {
            c.ImGui_Spacing();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.err());
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 8, .y = 4 });
            c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameRounding, 4.0);
            theme.pushColor(c.ImGuiCol_FrameBg, theme.CT.err_bg());
            c.ImGui_PushTextWrapPos(c.ImGui_GetCursorPosX() + c.ImGui_GetContentRegionAvail().x);
            theme.pushColor(c.ImGuiCol_Text, theme.CT.err());
            presentation.renderText(result.error_msg);
            c.ImGui_PopStyleColor();
            c.ImGui_PopTextWrapPos();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
        }
    }
};

// === Helper functions ===

const SW_SHOWNORMAL: c_int = 1;

// ShellExecuteW from shell32.dll (linked by default on Windows)
extern fn ShellExecuteW(
    hwnd: ?*anyopaque,
    operation: [*:0]const u16,
    file: [*:0]const u16,
    parameters: ?[*:0]const u16,
    directory: ?[*:0]const u16,
    show: c_int,
) callconv(.c) ?*anyopaque;

fn openInBrowser(path: []const u8) void {
    // Convert path to wide string (null-terminated)
    var wide_buf: [512]u16 = undefined;
    const wide_len = std.unicode.utf8ToUtf16Le(wide_buf[0..], path) catch return;
    wide_buf[wide_len] = 0; // null terminator

    // Wide string "open"
    const open_w = [_]u16{ 'o', 'p', 'e', 'n', 0 };

    const result = ShellExecuteW(
        null,
        @ptrCast(&open_w[0]),
        @ptrCast(&wide_buf[0]),
        null,
        null,
        SW_SHOWNORMAL,
    );
    if (@intFromPtr(result) <= 32) {
        std.debug.print("Failed to open in browser: result={any}\n", .{result});
    }
}

fn isImageFile(path: []const u8) bool {
    const ext = std.fs.path.extension(path);
    return std.mem.eql(u8, ext, ".png") or std.mem.eql(u8, ext, ".jpg") or
        std.mem.eql(u8, ext, ".jpeg") or std.mem.eql(u8, ext, ".bmp") or
        std.mem.eql(u8, ext, ".gif");
}

fn loadImageTexture(allocator: std.mem.Allocator, path: []const u8, tex_id: *?u64, width: *u32, height: *u32) bool {
    var x: c_int = 0;
    var y: c_int = 0;
    var channels: c_int = 0;
    // stbi_load needs null-terminated path — allocate a copy with null terminator
    const path_cstr = allocator.alloc(u8, path.len + 1) catch return false;
    @memcpy(path_cstr[0..path.len], path);
    path_cstr[path.len] = 0;
    defer allocator.free(path_cstr);
    const pixels = c.stbi_load(path_cstr.ptr, &x, &y, &channels, 4) orelse return false;
    if (x <= 0 or y <= 0) {
        c.stbi_image_free(pixels);
        return false;
    }

    var tex: c.GLuint = 0;
    c.glGenTextures(1, &tex);
    c.glBindTexture(c.GL_TEXTURE_2D, tex);
    c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_LINEAR);
    c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_LINEAR);
    c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, 0x812F); // GL_CLAMP_TO_EDGE
    c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, 0x812F); // GL_CLAMP_TO_EDGE
    c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_RGBA, x, y, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, pixels);
    c.stbi_image_free(pixels);

    tex_id.* = tex;
    width.* = @intCast(x);
    height.* = @intCast(y);
    return true;
}

/// Simple JSON formatter: adds indentation and newlines based on brace/bracket depth.
/// Returns null if the input doesn't look like JSON.
fn formatJson(allocator: std.mem.Allocator, input: []const u8) ?[]u8 {
    // Quick check: must contain { or [
    if (std.mem.indexOf(u8, input, "{") == null and std.mem.indexOf(u8, input, "[") == null) return null;

    var buf = std.ArrayList(u8).empty;
    defer buf.deinit(allocator);

    var depth: usize = 0;
    var i: usize = 0;

    while (i < input.len) : (i += 1) {
        const ch = input[i];

        if (ch == '{' or ch == '[') {
            if (buf.items.len > 0 and buf.items[buf.items.len - 1] != '\n') {
                buf.append(allocator, '\n') catch return null;
            }
            for (0..depth * 2) |_| buf.append(allocator, ' ') catch return null;
            buf.append(allocator, ch) catch return null;
            buf.append(allocator, '\n') catch return null;
            depth += 1;
        } else if (ch == '}' or ch == ']') {
            depth = @max(depth - 1, 0);
            if (buf.items.len > 0 and buf.items[buf.items.len - 1] != '\n') {
                buf.append(allocator, '\n') catch return null;
            }
            for (0..depth * 2) |_| buf.append(allocator, ' ') catch return null;
            buf.append(allocator, ch) catch return null;
        } else if (ch == ',') {
            buf.append(allocator, ch) catch return null;
            buf.append(allocator, '\n') catch return null;
            for (0..depth * 2) |_| buf.append(allocator, ' ') catch return null;
        } else if (ch == ':') {
            buf.append(allocator, ch) catch return null;
            buf.append(allocator, ' ') catch return null;
        } else if (ch == ' ' or ch == '\n' or ch == '\r' or ch == '\t') {
            // Skip existing whitespace
        } else {
            buf.append(allocator, ch) catch return null;
        }
    }

    return buf.toOwnedSlice(allocator) catch null;
}

test "CodeWorkspace init defaults" {
    var cw = CodeWorkspace.init(std.testing.allocator, undefined);
    defer cw.deinit();
    try std.testing.expectEqual(@as(usize, 0), cw.open_tabs.items.len);
    try std.testing.expectEqual(Language.Python, cw.selected_language);
    try std.testing.expect(cw.last_result == null);
}

test "CodeWorkspace setExecutionResult stores result" {
    var cw = CodeWorkspace.init(std.testing.allocator, undefined);
    defer cw.deinit();
    try cw.setExecutionResult(true, "output", "", 100);
    try std.testing.expect(cw.last_result != null);
    try std.testing.expect(cw.last_result.?.success);
    try std.testing.expectEqual(@as(u64, 100), cw.last_result.?.execution_time_ms);
}
