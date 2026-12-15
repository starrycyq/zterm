const std = @import("std");
const c = @import("../c.zig").c;
const ai_client = @import("../ai/client.zig");
const presentation = @import("../presentation/common.zig");
const theme = @import("theme.zig");
const fonts = @import("fonts.zig");
const icons = @import("icons.zig");
const ExecutionEngine = @import("../application/execution_engine.zig").ExecutionEngine;
const ExecutionContext = @import("../application/execution_engine.zig").ExecutionContext;
const ScriptParser = @import("../application/script_parser.zig").ScriptParser;
const ScriptBlock = @import("../domain/script_block.zig").ScriptBlock;
const Language = @import("../domain/language.zig").Language;
const Phase = @import("../domain/phase.zig").Phase;
const handlers = @import("../application/identifier_handlers.zig");
const json_utils = @import("../core/json_utils.zig");
const status_bar = @import("status_bar.zig");
const CodeWorkspace = @import("code_workspace.zig").CodeWorkspace;
const i18n = @import("../core/i18n.zig");
const log_module = @import("../core/log.zig");

const MAX_INPUT: usize = 8192;
const MAX_MESSAGES: usize = 200;

/// Async request state for non-blocking AI calls
const RequestState = enum {
    idle,
    requesting,
    completed,
    failed,
};

pub const Conversation = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    messages: std.ArrayList(Message),
    input_buf: [MAX_INPUT]u8,
    scroll_to_bottom: bool,
    is_waiting: bool,
    project_path: []const u8 = "",

    // Session metadata
    session_id: []const u8 = "",      // owned
    session_name: []const u8 = "",    // owned
    session_path: ?[]const u8 = null, // owned — file path for save/load

    // Memory / compression
    long_term_memory: []const u8 = "", // owned — compressed summary of older exchanges
    memory_keep_recent: u32 = 20,     // number of recent messages to keep fully intact

    // Async request fields
    request_state: RequestState,
    request_thread: ?std.Thread,
    request_mutex: std.atomic.Mutex,
    request_result: ?[]const u8,
    request_error: ?ai_client.DeepSeekError,
    request_cancelled: std.atomic.Value(bool),

    // Execution engine reference (set each frame from App)
    execution_engine_ptr: ?*ExecutionEngine,

    // Auto-loop control
    auto_loop_enabled: bool,
    auto_loop_count: u32,
    auto_loop_max: u32,
    auto_loop_cooldown: u32, // frames to wait before next auto-loop request (main-thread only, no atomic needed)

    // Stored AI pointer (set each frame from render)
    stored_ai_ptr: ?*ai_client.DeepSeekClient,

    // Code workspace reference (set each frame from App)
    code_workspace_ptr: ?*CodeWorkspace,

    // Input focus control
    input_needs_focus: bool,
    input_active: bool,

    // Language lock: constrains AI to generate code only in this language
    target_language: Language,

    const MessageRole = enum { user, assistant, system };
    pub const Message = struct { role: MessageRole, content: []const u8, owned: bool };

    // Exchange-based storage: one exchange = user input + AI segments + system segments
    const SegmentType = enum { text, code, exec_result, file_written, file_content, file_edited, error_msg, query_env, query_files, done };
    const Segment = struct { type: SegmentType, content: []const u8 };
    const Exchange = struct {
        user: []const u8,                    // owned
        ai_segments: std.ArrayList(Segment), // owned content
        system_segments: std.ArrayList(Segment), // owned content
    };

    pub fn init(allocator: std.mem.Allocator, io: std.Io) Conversation {
        var self = Conversation{
            .allocator = allocator,
            .io = io,
            .messages = std.ArrayList(Message).empty,
            .input_buf = undefined,
            .scroll_to_bottom = false,
            .is_waiting = false,
            .request_state = .idle,
            .request_thread = null,
            .request_mutex = .unlocked,
            .request_result = null,
            .request_error = null,
            .request_cancelled = std.atomic.Value(bool).init(false),
            .execution_engine_ptr = null,
            .auto_loop_enabled = true,
            .auto_loop_count = 0,
            .auto_loop_max = 10,
            .auto_loop_cooldown = 0,
            .stored_ai_ptr = null,
            .code_workspace_ptr = null,
            .input_needs_focus = true,
            .input_active = false,
            .target_language = .Python,
            .session_id = "",
            .session_name = "",
            .session_path = null,
            .long_term_memory = "",
            .memory_keep_recent = 20,
        };
        @memset(&self.input_buf, 0);
        return self;
    }

    pub fn deinit(self: *Conversation) void {
        // Signal background thread to abort, then wait for it to finish
        self.request_cancelled.store(true, .release);
        if (self.request_thread) |t| {
            t.join();
            self.request_thread = null;
        }
        if (self.request_result) |r| self.allocator.free(r);
        for (self.messages.items) |*m| if (m.owned) self.allocator.free(m.content);
        self.messages.deinit(self.allocator);
        if (self.session_id.len > 0) self.allocator.free(self.session_id);
        if (self.session_name.len > 0) self.allocator.free(self.session_name);
        if (self.session_path) |p| self.allocator.free(p);
        if (self.long_term_memory.len > 0) self.allocator.free(self.long_term_memory);
    }

    /// Set the AI client pointer (called each frame from App)
    pub fn setAIPtr(self: *Conversation, ai: ?*ai_client.DeepSeekClient) void {
        self.stored_ai_ptr = ai;
    }

    /// Start a new session: clear messages, reset state, generate new ID
    pub fn newSession(self: *Conversation) void {
        self.cancelRequest();
        if (self.request_thread) |t| {
            t.join();
            self.request_thread = null;
        }
        if (self.request_result) |r| {
            self.allocator.free(r);
            self.request_result = null;
        }
        for (self.messages.items) |*m| if (m.owned) self.allocator.free(m.content);
        self.messages.clearRetainingCapacity();
        self.is_waiting = false;
        self.auto_loop_enabled = true;
        self.auto_loop_count = 0;
        self.auto_loop_cooldown = 0;
        self.scroll_to_bottom = true;
        self.input_needs_focus = true;

        // Generate new session ID
        if (self.session_id.len > 0) self.allocator.free(self.session_id);
        if (self.session_name.len > 0) self.allocator.free(self.session_name);
        self.session_id = std.fmt.allocPrint(self.allocator, "{d}", .{std.Io.Clock.now(.awake, self.io).toNanoseconds()}) catch "";
        self.session_name = std.fmt.allocPrint(self.allocator, "New Session {s}", .{self.session_id[0..@min(8, self.session_id.len)]}) catch "";
    }

    pub fn addUserMessage(self: *Conversation, content: []const u8) !void {
        try self.messages.append(self.allocator, .{ .role = .user, .content = try self.allocator.dupe(u8, content), .owned = true });
        self.scroll_to_bottom = true;
        self.trimMessages();
        self.compressMemory() catch {};
    }

    pub fn addAIMessage(self: *Conversation, content: []const u8) !void {
        try self.messages.append(self.allocator, .{ .role = .assistant, .content = try self.allocator.dupe(u8, content), .owned = true });
        self.scroll_to_bottom = true;
        self.trimMessages();
        self.compressMemory() catch {};
    }

    pub fn addSystemMessage(self: *Conversation, content: []const u8) !void {
        try self.messages.append(self.allocator, .{ .role = .system, .content = try self.allocator.dupe(u8, content), .owned = true });
        self.scroll_to_bottom = true;
        self.trimMessages();
    }

    fn trimMessages(self: *Conversation) void {
        while (self.messages.items.len > MAX_MESSAGES) {
            const old = self.messages.orderedRemove(0);
            if (old.owned) self.allocator.free(old.content);
        }
    }

    /// Compress older messages into long-term memory, keeping recent ones intact.
    /// Called automatically when message count exceeds memory_keep_recent.
    fn compressMemory(self: *Conversation) !void {
        if (self.messages.items.len <= self.memory_keep_recent) return;
        if (self.messages.items.len == 0) return;

        // Messages to compress: everything before the recent window
        const compress_count = self.messages.items.len - self.memory_keep_recent;
        if (compress_count == 0) return;

        // Build a summary of compressed messages by scanning for identifier markers
        var summary = std.ArrayList(u8).empty;
        defer summary.deinit(self.allocator);

        try summary.appendSlice(self.allocator, "[Previous context summary]\n");

        for (self.messages.items[0..compress_count]) |m| {
            switch (m.role) {
                .user => {
                    try summary.appendSlice(self.allocator, "User: ");
                    // Truncate long user messages to 100 chars
                    const preview = if (m.content.len > 100) m.content[0..100] else m.content;
                    try summary.appendSlice(self.allocator, preview);
                    if (m.content.len > 100) try summary.appendSlice(self.allocator, "...");
                    try summary.appendSlice(self.allocator, "\n");
                },
                .assistant => {
                    // Extract identifier type for AI messages
                    const seg_type = identifySegmentType(m.content);
                    try summary.appendSlice(self.allocator, "AI: ");
                    try summary.appendSlice(self.allocator, @tagName(seg_type));
                    // Extract file paths from CODE/WRITE_FILE/EDIT_FILE segments
                    if (std.mem.indexOf(u8, m.content, "<<<WRITE_FILE>>>") != null or
                        std.mem.indexOf(u8, m.content, "<<<EDIT_FILE>>>") != null)
                    {
                        // Find path line (first non-empty line after identifier)
                        if (std.mem.indexOf(u8, m.content, "\n")) |nl| {
                            const after = m.content[nl + 1 ..];
                            const path_end = std.mem.indexOfScalar(u8, after, '\n') orelse after.len;
                            if (path_end > 0) {
                            try summary.appendSlice(self.allocator, " -> ");
                            try summary.appendSlice(self.allocator, after[0..path_end]);
                        }
                        }
                    }
                    try summary.appendSlice(self.allocator, "\n");
                },
                .system => {
                    // Summarize system messages by type
                    if (std.mem.indexOf(u8, m.content, "<<<EXEC_RESULT>>>") != null) {
                        // Extract exit code
                        const ec_idx = std.mem.indexOf(u8, m.content, "exit_code:");
                        if (ec_idx) |_| {
                            var epos = ec_idx.? + 10;
                            while (epos < m.content.len and (m.content[epos] == ' ' or m.content[epos] == '\n')) : (epos += 1) {}
                            const ec_start = epos;
                            while (epos < m.content.len and m.content[epos] >= '0' and m.content[epos] <= '9') : (epos += 1) {}
                            try summary.appendSlice(self.allocator, "Code executed, exit ");
                            try summary.appendSlice(self.allocator, m.content[ec_start..epos]);
                            try summary.appendSlice(self.allocator, "\n");
                        } else {
                            try summary.appendSlice(self.allocator, "Code executed\n");
                        }
                    } else if (std.mem.indexOf(u8, m.content, "<<<FILE_WRITTEN>>>") != null) {
                        try summary.appendSlice(self.allocator, "File written\n");
                    } else if (std.mem.indexOf(u8, m.content, "<<<FILE_EDITED>>>") != null) {
                        try summary.appendSlice(self.allocator, "File edited\n");
                    } else if (std.mem.indexOf(u8, m.content, "<<<ERROR>>>") != null) {
                        try summary.appendSlice(self.allocator, "Error: ");
                        // Truncate to 100 chars
                        const preview = if (m.content.len > 100) m.content[0..100] else m.content;
                        try summary.appendSlice(self.allocator, preview);
                        try summary.appendSlice(self.allocator, "\n");
                    } else {
                        try summary.appendSlice(self.allocator, "System: ");
                        const preview = if (m.content.len > 80) m.content[0..80] else m.content;
                        try summary.appendSlice(self.allocator, preview);
                        try summary.appendSlice(self.allocator, "\n");
                    }
                },
            }
        }

        // Append to existing long-term memory (check before freeing)
        const old_memory = self.long_term_memory;
        if (old_memory.len > 0) {
            self.long_term_memory = try std.fmt.allocPrint(self.allocator, "{s}\n{s}", .{ old_memory, summary.items });
            self.allocator.free(old_memory);
        } else {
            self.long_term_memory = try self.allocator.dupe(u8, summary.items);
        }

        // Remove compressed messages from the list
        var i: usize = 0;
        while (i < compress_count) : (i += 1) {
            const old = self.messages.orderedRemove(0);
            if (old.owned) self.allocator.free(old.content);
        }
    }

    pub fn clear(self: *Conversation) void {
        self.cancelRequest();
        if (self.request_thread) |t| {
            t.join();
            self.request_thread = null;
        }
        if (self.request_result) |r| {
            self.allocator.free(r);
            self.request_result = null;
        }
        self.request_state = .idle;
        self.auto_loop_enabled = true;
        self.auto_loop_count = 0;
        for (self.messages.items) |*m| if (m.owned) self.allocator.free(m.content);
        self.messages.clearRetainingCapacity();
        self.is_waiting = false;
    }

    /// Cancel the in-flight AI request. Can be called from the main thread.
    /// The background thread will detect the cancellation and terminate promptly.
    pub fn cancelRequest(self: *Conversation) void {
        if (!self.is_waiting) return;
        self.request_cancelled.store(true, .release);
        self.auto_loop_enabled = false; // Stop auto-loop on cancel
    }

    pub fn render(self: *Conversation, execution_engine: ?*ExecutionEngine, code_workspace: ?*CodeWorkspace, input_height: f32) void {
        // Store references for this frame
        self.execution_engine_ptr = execution_engine;
        self.code_workspace_ptr = code_workspace;

        // Check for async request completion
        self.pollRequestResult();

        // Header - title on left, code language dropdown on right (same line)
        c.ImGui_AlignTextToFramePadding();
        fonts.pushFontTitle();
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
        var header_buf: [64]u8 = undefined;
        c.ImGui_TextUnformatted(zcstr(&header_buf, i18n.tr("ai_assistant")));
        c.ImGui_PopStyleColor();
        fonts.popFont();

        // Language dropdown on a new line below the title
        c.ImGui_AlignTextToFramePadding();
        fonts.pushFontSmall();
        renderLangLock(&self.target_language);
        fonts.popFont();

        // Messages area - use available region minus input area minus status bar overlap
        const avail = c.ImGui_GetContentRegionAvail();
        const status_bar_h: f32 = 28.0 * fonts.g_dpi_scale;
        const input_area_h: f32 = 120.0 * fonts.g_dpi_scale; // multi-line input + buttons + spacing
        const msg_h = @max(avail.y - input_area_h - status_bar_h, 20);

        if (msg_h > 20) {
            if (c.ImGui_BeginChild("##msgs", c.ImVec2{ .x = -1, .y = msg_h }, 0, 0)) {
                self.renderMessages();
            }
            c.ImGui_EndChild();
        }

        c.ImGui_Separator();
        c.ImGui_Spacing();

        // Input area
        self.renderInput(input_height);
    }

    fn renderMessages(self: *Conversation) void {
        const user_msgs = self.collectUserMessages();
        if (user_msgs.len == 0) {
            renderWelcome();
            return;
        }

        // History questions (all but last) under one collapsed "历史问题" header
        if (user_msgs.len > 1) {
            var hist_buf: [64]u8 = undefined;
            const hist_label = zcstr(&hist_buf, i18n.tr("history"));
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            if (c.ImGui_CollapsingHeader(hist_label, c.ImGuiTreeNodeFlags_FramePadding)) {
                c.ImGui_Spacing();
                for (user_msgs[0..user_msgs.len - 1]) |msg| {
                    renderUserMsg(msg);
                    c.ImGui_Spacing();
                }
            }
            c.ImGui_PopStyleColor();
            c.ImGui_Spacing();
        }

        // Current question (last) — just render directly, no collapsible header
        renderUserMsg(user_msgs[user_msgs.len - 1]);

        // Show typing indicator when waiting for AI response
        if (self.is_waiting) {
            renderTypingIndicator();
        }

        if (self.scroll_to_bottom) {
            c.ImGui_SetScrollHereY(1.0);
            self.scroll_to_bottom = false;
        }
    }

    /// Collect user message contents into a list of owned slices.
    fn collectUserMessages(self: *Conversation) [][]const u8 {
        var result = std.ArrayList([]const u8).empty;
        for (self.messages.items) |m| {
            if (m.role == .user) {
                result.append(self.allocator, m.content) catch {};
            }
        }
        return result.items;
    }

    /// Render the current (last) user question — expanded with question text as header.
    fn renderUserBlock(content: []const u8) void {
        // Use the first line of the question as the collapsible header
        var label_end = content.len;
        for (content, 0..) |ch, i| {
            if (ch == '\n') {
                label_end = i;
                break;
            }
        }
        const label_src = if (label_end > 40) content[0..40] else content[0..label_end];
        var label_buf: [64]u8 = undefined;
        const label_z = zcstr(&label_buf, label_src);

        theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
        if (c.ImGui_CollapsingHeader(label_z, c.ImGuiTreeNodeFlags_DefaultOpen | c.ImGuiTreeNodeFlags_FramePadding)) {
            c.ImGui_Spacing();
            renderUserMsg(content);
            c.ImGui_Spacing();
        }
        c.ImGui_PopStyleColor();
    }

    fn renderWelcome() void {
        const avail = c.ImGui_GetContentRegionAvail();
        c.ImGui_SetCursorPosY(c.ImGui_GetCursorPosY() + avail.y * 0.10);
        c.ImGui_Dummy(c.ImVec2{ .x = 1, .y = 1 });

        fonts.pushFontTitle();
        theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
        var title_buf: [64]u8 = undefined;
        var title_fb: [64]u8 = undefined;
        c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&title_buf, "{s} {s}", .{ icons.terminal, i18n.tr("welcome") }) catch zcstr(&title_fb, i18n.tr("welcome")));
        c.ImGui_PopStyleColor();
        fonts.popFont();

        c.ImGui_Spacing();
        c.ImGui_Spacing();

        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
        presentation.renderTextWrapped(i18n.tr("welcome_desc"));
        c.ImGui_PopStyleColor();

        c.ImGui_Spacing();
        c.ImGui_Spacing();

        // Feature highlights
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
        const features = [_]struct { icon: []const u8, text: []const u8 }{
            .{ .icon = icons.code, .text = i18n.tr("feature_lang") },
            .{ .icon = icons.bolt, .text = i18n.tr("feature_exec") },
            .{ .icon = icons.sync, .text = i18n.tr("feature_iter") },
            .{ .icon = icons.save, .text = i18n.tr("feature_session") },
        };
        for (features) |f| {
            theme.pushColor(c.ImGuiCol_Text, theme.CT.success().withAlpha(0.8));
            var fb: [64]u8 = undefined;
            c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&fb, "  {s}", .{f.icon}) catch "  * ");
            c.ImGui_SameLine();
            c.ImGui_PopStyleColor();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
            c.ImGui_TextUnformatted(@ptrCast(f.text));
            c.ImGui_PopStyleColor();
        }
        c.ImGui_PopStyleColor();

        c.ImGui_Spacing();
        c.ImGui_Spacing();

        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
        var try_buf: [64]u8 = undefined;
        c.ImGui_TextUnformatted(zcstr(&try_buf, i18n.tr("try_saying")));
        c.ImGui_PopStyleColor();

        c.ImGui_Spacing();

        const examples = [_][]const u8{
            i18n.tr("example1"),
            i18n.tr("example2"),
            i18n.tr("example3"),
            i18n.tr("example4"),
        };
        for (examples) |ex| {
            theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
            c.ImGui_BulletText("%.*s", ex.len, ex.ptr);
            c.ImGui_PopStyleColor();
        }
    }

    fn renderUserMsg(content: []const u8) void {
        // User message: right-aligned brand-tinted card (msg-user style)
        const avail = c.ImGui_GetContentRegionAvail().x;
        const max_w = avail * 0.85;
        const pad: f32 = 10.0 * fonts.g_dpi_scale;

        // Push content to the right
        c.ImGui_SetCursorPosX(c.ImGui_GetCursorPosX() + avail - max_w);

        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.accent_light());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.border_light());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = pad, .y = 6 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 8.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);
        defer {
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        if (c.ImGui_BeginChild("##umsg", c.ImVec2{ .x = max_w, .y = 0 }, c.ImGuiChildFlags_Borders | c.ImGuiChildFlags_AutoResizeY, 0)) {
            // Role label with icon
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            fonts.pushFontSmall();
            var you_label: [32]u8 = undefined;
            var you_fb: [32]u8 = undefined;
            c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&you_label, "{s} {s}", .{ icons.user, i18n.tr("you") }) catch zcstr(&you_fb, i18n.tr("you")));
            fonts.popFont();
            c.ImGui_PopStyleColor();
            c.ImGui_PushTextWrapPos(c.ImGui_GetCursorPosX() + c.ImGui_GetContentRegionAvail().x - 4);
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
            defer c.ImGui_PopStyleColor();
            presentation.renderText(content);
            c.ImGui_PopTextWrapPos();
        }
        c.ImGui_EndChild();

        c.ImGui_Spacing();
    }

    fn renderAIMsg(content: []const u8) void {
        // AI message: left-aligned white card with success left border (msg-ai style)
        const avail = c.ImGui_GetContentRegionAvail().x;
        const max_w = avail * 0.85;
        const pad: f32 = 10.0 * fonts.g_dpi_scale;

        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.surface());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.border_light());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = pad, .y = 6 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 8.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);
        defer {
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        if (c.ImGui_BeginChild("##amsg", c.ImVec2{ .x = max_w, .y = 0 }, c.ImGuiChildFlags_Borders | c.ImGuiChildFlags_AutoResizeY, 0)) {
            // Draw 2px success-colored left bar (border-left accent)
            const draw_list = c.ImGui_GetWindowDrawList();
            const p_min = c.ImGui_GetWindowPos();
            const p_max = c.ImGui_GetWindowSize();
            const bar_x = p_min.x + 1.0;
            const bar_y0 = p_min.y + 1.0;
            const bar_y1 = p_min.y + p_max.y - 1.0;
            c.ImDrawList_AddRectFilledEx(
                draw_list,
                c.ImVec2{ .x = bar_x, .y = bar_y0 },
                c.ImVec2{ .x = bar_x + 2.0, .y = bar_y1 },
                theme.col32(theme.CT.success()),
                2.0,
                0,
            );

            // Role label with icon
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            fonts.pushFontSmall();
            var ai_label: [32]u8 = undefined;
            c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&ai_label, "{s} AI", .{icons.comment}) catch "AI");
            fonts.popFont();
            c.ImGui_PopStyleColor();

            c.ImGui_PushTextWrapPos(c.ImGui_GetCursorPosX() + c.ImGui_GetContentRegionAvail().x - 4);
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
            defer c.ImGui_PopStyleColor();
            // Only render text content — code blocks are shown in the center editor
            renderTextWithoutCode(content);
            c.ImGui_PopTextWrapPos();
        }
        c.ImGui_EndChild();

        c.ImGui_Spacing();
    }

    /// Render AI message text but skip ```...``` code blocks
    /// (code is displayed in the center CodeWorkspace panel instead)
    fn renderTextWithoutCode(content: []const u8) void {
        var i: usize = 0;
        var in_code = false;
        var text_start: usize = 0;

        while (i < content.len) {
            // Check for ``` marker
            if (i + 2 < content.len and content[i] == '`' and content[i + 1] == '`' and content[i + 2] == '`') {
                // Render text before this marker
                if (!in_code and i > text_start) {
                    const text = std.mem.trim(u8, content[text_start..i], " \n\r\t");
                    if (text.len > 0) {
                        presentation.renderText(text);
                    }
                }
                in_code = !in_code;
                // Skip past the ``` and any language tag on same line
                i += 3;
                if (!in_code) {
                    // We just closed a code block — skip trailing newline
                    while (i < content.len and (content[i] == '\n' or content[i] == '\r')) i += 1;
                    text_start = i;
                } else {
                    // Opening ``` — skip language tag line
                    while (i < content.len and content[i] != '\n') i += 1;
                    if (i < content.len) i += 1; // skip the \n
                    // Skip the entire code content until closing ```
                    while (i < content.len) {
                        if (i + 2 < content.len and content[i] == '`' and content[i + 1] == '`' and content[i + 2] == '`') {
                            in_code = false;
                            i += 3;
                            while (i < content.len and (content[i] == '\n' or content[i] == '\r')) i += 1;
                            text_start = i;
                            break;
                        }
                        i += 1;
                    }
                }
                continue;
            }
            i += 1;
        }
        // Render remaining text after last code block
        if (!in_code and content.len > text_start) {
            const text = std.mem.trim(u8, content[text_start..], " \n\r\t");
            if (text.len > 0) {
                presentation.renderText(text);
            }
        }
    }

    fn renderSysMsg(content: []const u8) void {
        // System message: inline small text, left-aligned (like AI msg but muted)
        const avail = c.ImGui_GetContentRegionAvail().x;
        const max_w = avail * 0.85;
        const pad: f32 = 10.0 * fonts.g_dpi_scale;

        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.surface());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.border_light());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = pad, .y = 4 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 6.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);
        defer {
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        if (c.ImGui_BeginChild("##smsg", c.ImVec2{ .x = max_w, .y = 0 }, c.ImGuiChildFlags_Borders | c.ImGuiChildFlags_AutoResizeY, 0)) {
            fonts.pushFontSmall();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            presentation.renderText(content);
            c.ImGui_PopStyleColor();
            fonts.popFont();
        }
        c.ImGui_EndChild();

        c.ImGui_Spacing();
    }

    /// Animated typing indicator bubble shown while waiting for AI response
    fn renderTypingIndicator() void {
        const avail = c.ImGui_GetContentRegionAvail().x;
        const max_w = avail * 0.45;
        const pad: f32 = 10.0 * fonts.g_dpi_scale;

        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.surface());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.border_light());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = pad, .y = 6 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 8.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);
        defer {
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        if (c.ImGui_BeginChild("##typing", c.ImVec2{ .x = max_w, .y = 0 }, c.ImGuiChildFlags_Borders | c.ImGuiChildFlags_AutoResizeY, 0)) {
            // Draw 2px success left bar to match AI message style
            const draw_list = c.ImGui_GetWindowDrawList();
            const p_min = c.ImGui_GetWindowPos();
            const p_max = c.ImGui_GetWindowSize();
            const bar_x = p_min.x + 1.0;
            c.ImDrawList_AddRectFilledEx(
                draw_list,
                c.ImVec2{ .x = bar_x, .y = p_min.y + 1.0 },
                c.ImVec2{ .x = bar_x + 2.0, .y = p_min.y + p_max.y - 1.0 },
                theme.col32(theme.CT.success()),
                2.0,
                0,
            );

            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            fonts.pushFontSmall();
            c.ImGui_TextUnformatted("AI");
            c.ImGui_PopStyleColor();
            c.ImGui_SameLine();

            // Animated dots
            const frame = @divFloor(@as(u32, @intFromFloat(c.ImGui_GetTime() * 2.5)), 1);
            var dots_buf: [64]u8 = undefined;
            var dots_fb: [64]u8 = undefined;
            const thinking = i18n.tr("thinking");
            const dots = switch (frame % 4) {
                0 => std.fmt.bufPrintZ(&dots_buf, "{s}.", .{thinking}) catch zcstr(&dots_fb, thinking),
                1 => std.fmt.bufPrintZ(&dots_buf, "{s}..", .{thinking}) catch zcstr(&dots_fb, thinking),
                else => std.fmt.bufPrintZ(&dots_buf, "{s}...", .{thinking}) catch zcstr(&dots_fb, thinking),
            };
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            c.ImGui_TextUnformatted(dots);
            c.ImGui_PopStyleColor();
            fonts.popFont();
        }
        c.ImGui_EndChild();
        c.ImGui_Spacing();
    }

    fn renderInput(self: *Conversation, input_height: f32) void {
        _ = input_height;
        fonts.pushFontNormal();
        defer fonts.popFontNormal();

        // Input with white background and border
        theme.pushColor(c.ImGuiCol_FrameBg, theme.CT.surface());
        theme.pushColor(c.ImGuiCol_FrameBgHovered, theme.CT.surface());
        theme.pushColor(c.ImGuiCol_FrameBgActive, theme.CT.accent_light());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 10, .y = 6 });
        defer {
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        // Auto-focus input on first frame or after sending
        if (self.input_needs_focus) {
            c.ImGui_SetKeyboardFocusHereEx(0);
            self.input_needs_focus = false;
        }

        // Ensure text color is black for cursor visibility
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
        defer c.ImGui_PopStyleColor();

        // Capture Enter key state BEFORE InputText processes it
        const enter_pressed = c.ImGui_IsKeyPressed(c.ImGuiKey_Enter);
        const io = c.ImGui_GetIO();
        const ctrl_held = io.*.KeyCtrl;

        // Multi-line input: CtrlEnterForNewLine = Enter doesn't insert newline
        // Save previous frame's active state for Enter detection
        const was_active = self.input_active;
        _ = c.ImGui_InputTextMultilineEx("##inp", &self.input_buf, MAX_INPUT, c.ImVec2{ .x = -1, .y = 56.0 * fonts.g_dpi_scale }, c.ImGuiInputTextFlags_CtrlEnterForNewLine, null, null);
        self.input_active = c.ImGui_IsItemActive();

        c.ImGui_Spacing();

        // Buttons row - right-aligned
        const bw: f32 = 90.0 * fonts.g_dpi_scale;
        const avail_w = c.ImGui_GetContentRegionAvail().x;
        const btn_x = @max(0, avail_w - bw * 2 - 8);
        c.ImGui_SetCursorPosX(btn_x);
        c.ImGui_Dummy(c.ImVec2{ .x = 1, .y = 0 });

        if (self.is_waiting) {
            // Cancel: danger-styled button to interrupt the request
            theme.pushColorC(c.ImGuiCol_Button, c.ImVec4{ .x = 0.85, .y = 0.15, .z = 0.15, .w = 1.0 });
            theme.pushColorC(c.ImGuiCol_ButtonHovered, c.ImVec4{ .x = 0.95, .y = 0.25, .z = 0.25, .w = 1.0 });
            theme.pushColorC(c.ImGuiCol_ButtonActive, c.ImVec4{ .x = 0.75, .y = 0.1, .z = 0.1, .w = 1.0 });
            theme.pushColorC(c.ImGuiCol_Text, c.ImVec4{ .x = 1.0, .y = 1.0, .z = 1.0, .w = 1.0 });
            theme.pushColorC(c.ImGuiCol_Border, c.ImVec4{ .x = 0, .y = 0, .z = 0, .w = 0 });
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 16, .y = 5 });
            defer {
                c.ImGui_PopStyleVar();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
            }

            var lb: [64]u8 = undefined;
            var lb_fb: [64]u8 = undefined;
            const label = if (self.auto_loop_count > 0)
                std.fmt.bufPrintZ(&lb, "{s} {s} ({d})", .{ icons.stop, i18n.tr("stop"), self.auto_loop_count }) catch zcstr(&lb_fb, i18n.tr("stop"))
            else
                std.fmt.bufPrintZ(&lb, "{s} {s}", .{icons.stop, i18n.tr("cancel")}) catch zcstr(&lb_fb, i18n.tr("cancel"));
            if (c.ImGui_Button(label)) {
                self.cancelRequest();
            }
        } else {
            // Send: accent filled button
            theme.pushColor(c.ImGuiCol_Button, theme.CT.accent());
            theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.accent_hover());
            theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.accent_active());
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_inverse());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.accent().withAlpha(0));
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 16, .y = 5 });
            defer {
                c.ImGui_PopStyleVar();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
            }

            var send_label: [64]u8 = undefined;
            var send_fb: [64]u8 = undefined;
            if (c.ImGui_Button(std.fmt.bufPrintZ(&send_label, "{s} {s}", .{ icons.play, i18n.tr("send") }) catch zcstr(&send_fb, i18n.tr("send")))) {
                self.doSend();
            }
        }

        c.ImGui_SameLine();

        // Clear: outline button
        theme.pushColor(c.ImGuiCol_Button, theme.CT.surface());
        theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.surface_hover());
        theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.surface_active());
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 16, .y = 5 });
        defer {
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        var clear_label: [64]u8 = undefined;
        var clear_fb: [64]u8 = undefined;
        if (c.ImGui_Button(std.fmt.bufPrintZ(&clear_label, "{s} {s}", .{ icons.trash, i18n.tr("clear") }) catch zcstr(&clear_fb, i18n.tr("clear")))) {
            self.clear();
        }

        // Check for plain Enter key to send (Ctrl+Enter inserts newline instead)
        // Use was_active (from previous frame) because CtrlEnterForNewLine deactivates on Enter
        if (enter_pressed and !ctrl_held and was_active and !self.is_waiting) {
            self.doSend();
        }
    }

    fn doSend(self: *Conversation) void {
        // Reject if a request is already in progress (don't block UI by joining)
        if (self.is_waiting) return;

        const input = std.mem.sliceTo(&self.input_buf, 0);
        if (input.len == 0) return;

        self.addUserMessage(input) catch return;
        // Dup input BEFORE clearing the buffer — input is a slice of input_buf
        const input_copy = self.allocator.dupe(u8, input) catch {
            self.addSystemMessage(i18n.tr("out_of_memory")) catch {};
            return;
        };
        @memset(&self.input_buf, 0);
        self.input_needs_focus = true; // Re-focus input after clearing

        // Reset auto-loop counter on user-initiated send
        self.auto_loop_count = 0;

        const ai = self.stored_ai_ptr orelse {
            self.allocator.free(input_copy);
            self.addSystemMessage(i18n.tr("ai_not_configured")) catch |err2| std.log.warn("Failed to add message: {}", .{err2});
            return;
        };
        self.is_waiting = true;
        self.request_cancelled.store(false, .release);
        self.startAsyncRequest(ai, input_copy);
    }

    /// Spawn a background thread for the AI request
    fn startAsyncRequest(self: *Conversation, ai: *ai_client.DeepSeekClient, user_input: []const u8) void {
        // Should never have a previous thread here (doSend rejects while waiting)
        // But guard just in case
        if (self.request_thread) |t| {
            t.join();
            self.request_thread = null;
        }
        if (self.request_result) |r| {
            self.allocator.free(r);
            self.request_result = null;
        }
        self.request_error = null;

        // Duplicate input for the thread (input_buf will be cleared)
        const input_copy = self.allocator.dupe(u8, user_input) catch {
            self.addSystemMessage(i18n.tr("out_of_memory")) catch {};
            self.is_waiting = false;
            return;
        };

        const ctx = AsyncContext{
            .conversation = self,
            .ai = ai,
            .user_input = input_copy,
        };

        while (!self.request_mutex.tryLock()) _ = std.Thread.yield() catch {};
        self.request_state = .requesting;
        self.request_mutex.unlock();

        const thread = std.Thread.spawn(.{}, asyncRequestFn, .{ctx}) catch {
            self.allocator.free(input_copy);
            self.addSystemMessage(i18n.tr("thread_start_failed")) catch {};
            self.is_waiting = false;
            return;
        };
        self.request_thread = thread;
    }

    const AsyncContext = struct {
        conversation: *Conversation,
        ai: *ai_client.DeepSeekClient,
        user_input: []const u8,
    };

    /// Background thread entry point
    fn asyncRequestFn(ctx: AsyncContext) void {
        const self = ctx.conversation;
        defer self.allocator.free(ctx.user_input);

        // Check cancellation before starting
        if (self.request_cancelled.load(.acquire)) return;

        // Build full conversation history and send (with cancellation support)
        const history = self.buildHistoryForRequest() catch {
            log_module.warn("buildHistoryForRequest failed, falling back to simple message", .{});
            // Fallback to simple message if history build fails
            if (self.request_cancelled.load(.acquire)) return;
            const result = ctx.ai.sendMessageCancellable(
                "You are a helpful coding assistant. Answer concisely in the user's language.",
                ctx.user_input,
                &self.request_cancelled,
            );
            while (!self.request_mutex.tryLock()) _ = std.Thread.yield() catch {};
            if (result) |resp| {
                self.request_result = resp;
                self.request_state = .completed;
            } else |err| {
                self.request_error = err;
                self.request_state = .failed;
            }
            self.request_mutex.unlock();
            return;
        };

        if (self.request_cancelled.load(.acquire)) {
            self.freeHistory(history);
            return;
        }

        const result = ctx.ai.sendMessageWithHistoryCancellable(history, &self.request_cancelled);
        self.freeHistory(history);

        if (self.request_cancelled.load(.acquire)) {
            if (result) |resp| self.allocator.free(resp) else |_| {}
            return;
        }

        while (!self.request_mutex.tryLock()) _ = std.Thread.yield() catch {};
        if (result) |resp| {
            self.request_result = resp;
            self.request_state = .completed;
        } else |err| {
            self.request_error = err;
            self.request_state = .failed;
        }
        self.request_mutex.unlock();
    }

    /// Called each frame from the main thread to check async request state
    fn pollRequestResult(self: *Conversation) void {
        while (!self.request_mutex.tryLock()) _ = std.Thread.yield() catch {};
        const state = self.request_state;
        self.request_mutex.unlock();

        if (state == .requesting) return;

        // Join the thread
        if (self.request_thread) |t| {
            t.join();
            self.request_thread = null;
        }

        while (!self.request_mutex.tryLock()) _ = std.Thread.yield() catch {};
        const result = self.request_result;
        const err = self.request_error;
        self.request_result = null;
        self.request_error = null;
        self.request_state = .idle;
        self.request_mutex.unlock();

        // Clear is_waiting BEFORE processing so auto-loop can fire
        self.is_waiting = false;

        switch (state) {
            .completed => {
                if (result) |resp| {
                    self.addAIMessage(resp) catch |e2| std.log.warn("Failed to add AI message: {}", .{e2});

                    // Process the AI response through the execution pipeline
                    if (self.execution_engine_ptr) |engine| {
                        self.processAIResponsePipeline(engine, resp);
                    } else {
                        // Engine not available — still show AI response in center panel
                        if (self.code_workspace_ptr) |cw| {
                            cw.setLatestAIResponse(resp) catch {};
                            cw.preview_mode = .ai_reply;
                        }
                    }

                    self.allocator.free(resp);
                }
            },
            .failed => {
                log_module.warn("AI request failed: {?}", .{err});
                const msg = if (err) |e| switch (e) {
                    error.Cancelled => i18n.tr("request_cancelled"),
                    error.InvalidApiKey => i18n.tr("invalid_api_key"),
                    error.NetworkError => i18n.tr("network_error"),
                    error.Timeout => i18n.tr("request_timeout"),
                    error.RateLimited => i18n.tr("rate_limited"),
                    error.ServerError => i18n.tr("server_error"),
                    else => i18n.tr("response_failed"),
                } else i18n.tr("unknown_error");
                self.addSystemMessage(msg) catch |e2| std.log.warn("Failed to add system message: {}", .{e2});
            },
            else => {},
        }

    }

    /// Process AI response through: parse → handle queries → execute → structured feedback → auto-loop
    fn processAIResponsePipeline(self: *Conversation, engine: *ExecutionEngine, ai_response: []const u8) void {
        // Always show AI response in the middle panel, regardless of content type
        if (self.code_workspace_ptr) |cw| {
            cw.setLatestAIResponse(ai_response) catch {};
            cw.preview_mode = .ai_reply;
        }

        // Parse to check for file operations and get code blocks for workspace push
        const parser = ScriptParser.init(self.allocator);
        var parse_result = parser.parse(ai_response) catch |err| {
            std.log.warn("AI response parse failed: {}", .{err});
            self.addSystemMessage(i18n.tr("parse_failed")) catch {};
            return;
        };
        defer parse_result.deinit(self.allocator);

        const detected_phase = parse_result.detected_phase;

        // Get executable blocks regardless of phase detection
        const executable_blocks = parse_result.getExecutableBlocks(self.allocator) catch |err| {
            std.log.warn("Failed to get executable blocks: {}", .{err});
            return;
        };
        defer self.allocator.free(executable_blocks);
        const has_code = executable_blocks.len > 0;

        // Handle query identifiers when phase is Idle and no code
        if (detected_phase == .Idle and !has_code) {
            if (std.mem.indexOf(u8, ai_response, "<<<QUERY_ENV>>>") != null) {
                self.handleQueryEnv();
                return;
            }
            if (std.mem.indexOf(u8, ai_response, "<<<QUERY_FILES>>>") != null) {
                self.handleQueryFiles();
                return;
            }
        }

        // Handle file operation identifiers (can appear alongside code or when phase is not Idle)
        if (std.mem.indexOf(u8, ai_response, "<<<WRITE_FILE>>>") != null) {
            self.handleWriteFile(ai_response);
            return;
        }
        if (std.mem.indexOf(u8, ai_response, "<<<READ_FILE>>>") != null) {
            self.handleReadFile(ai_response);
            return;
        }
        if (std.mem.indexOf(u8, ai_response, "<<<EDIT_FILE>>>") != null) {
            self.handleEditFile(ai_response);
            return;
        }

        // No file operations — proceed with code execution via ExecutionEngine
        // (handles phase detection, state transition, merge+execute internally)
        if (has_code) {
            // Validate code blocks against locked language
            for (executable_blocks) |block| {
                if (block.language != self.target_language and block.language.isExecutable()) {
                    const msg = langMismatchMsg(self.allocator, block.language.toString(), self.target_language.toString()) catch i18n.tr("lang_mismatch");
                    defer if (!std.mem.eql(u8, msg, i18n.tr("lang_mismatch"))) self.allocator.free(msg);
                    self.addSystemMessage(msg) catch {};
                }
            }

            // Push code blocks to workspace before execution
            if (self.code_workspace_ptr) |cw| {
                cw.startCodeRound() catch |err| {
                    std.log.warn("Failed to start code round: {}", .{err});
                };
                for (executable_blocks) |block| {
                    cw.addCodeToCurrentRound(block.language, block.content) catch |err| {
                        std.log.warn("Failed to add code block to workspace: {}", .{err});
                    };
                }
            }

            // Execute via ExecutionEngine — it takes ownership of context and frees it
            const ctx = ExecutionContext.init(self.allocator, ai_response) catch {
                self.addSystemMessage(i18n.tr("code_exec_failed")) catch {};
                return;
            };

            const exec_result = engine.processAIResponse(ctx) catch |err| {
                std.log.warn("processAIResponse failed: {}", .{err});
                self.addSystemMessage(i18n.tr("code_exec_failed")) catch {};
                return;
            };
            defer {
                var mutable = exec_result;
                mutable.deinit(self.allocator);
            }

            // Update status bar with detected phase
            status_bar.setPhase(exec_result.phase);

            // Build structured feedback using shared handler
            const feedback_str = handlers.buildExecFeedback(
                self.allocator,
                exec_result.phase,
                exec_result.exit_code,
                exec_result.outputs.items,
                exec_result.errors.items,
                exec_result.executed_blocks,
                exec_result.duration_ms,
            ) catch |err| {
                std.log.warn("Failed to build exec feedback: {}", .{err});
                return;
            };
            defer self.allocator.free(feedback_str);

            self.addSystemMessage(feedback_str) catch |err| {
                std.log.warn("Failed to add system message: {}", .{err});
            };

            // Mark the current code round with execution result
            if (self.code_workspace_ptr) |cw| {
                if (cw.code_rounds.items.len > 0) {
                    const latest = &cw.code_rounds.items[cw.code_rounds.items.len - 1];
                    latest.exec_success = exec_result.exit_code == 0;
                }
            }
        }

        // Handle DONE after potential code execution
        if (detected_phase == .Done and !has_code) {
            status_bar.setPhase(.Done);
            self.addSystemMessage(i18n.tr("task_completed")) catch {};
            return;
        }

        // Auto-loop: only when code was executed (AI submitted code to run)
        // Don't auto-loop on plain text responses — that would loop forever
        if (self.auto_loop_enabled and has_code and detected_phase != .Done) {
            self.startAutoLoopRequest();
        }
    }

    /// Handle <<<QUERY_ENV>>> - return environment information using system identifiers
    fn handleQueryEnv(self: *Conversation) void {
        const result = handlers.handleQueryEnv(self.allocator, self.io) catch {
            self.addSystemMessage(i18n.tr("query_env_failed")) catch {};
            if (self.auto_loop_enabled) self.startAutoLoopRequest();
            return;
        };
        defer self.allocator.free(result);
        self.addSystemMessage(result) catch {};

        // Auto-loop to continue after query
        if (self.auto_loop_enabled) {
            self.startAutoLoopRequest();
        }
    }

    /// Handle <<<WRITE_FILE>>> - write content to a file
    fn handleWriteFile(self: *Conversation, ai_response: []const u8) void {
        const result = handlers.handleWriteFile(self.allocator, self.io, self.project_path, ai_response) catch |err| {
            const msg = std.fmt.allocPrint(self.allocator, "<<<ERROR>>> WRITE_FILE: {s}", .{@errorName(err)}) catch return;
            defer self.allocator.free(msg);
            self.addSystemMessage(msg) catch {};
            if (self.auto_loop_enabled) self.startAutoLoopRequest();
            return;
        };
        defer self.allocator.free(result);
        self.addSystemMessage(result) catch {};

        if (self.auto_loop_enabled) self.startAutoLoopRequest();
    }

    /// Handle <<<READ_FILE>>> - read file contents and return to AI
    fn handleReadFile(self: *Conversation, ai_response: []const u8) void {
        const result = handlers.handleReadFile(self.allocator, self.io, self.project_path, ai_response) catch |err| {
            const msg = std.fmt.allocPrint(self.allocator, "<<<ERROR>>> READ_FILE: {s}", .{@errorName(err)}) catch return;
            defer self.allocator.free(msg);
            self.addSystemMessage(msg) catch {};
            if (self.auto_loop_enabled) self.startAutoLoopRequest();
            return;
        };
        defer self.allocator.free(result);
        self.addSystemMessage(result) catch {};

        if (self.auto_loop_enabled) self.startAutoLoopRequest();
    }

    /// Handle <<<EDIT_FILE>>> - search and replace in a file
    fn handleEditFile(self: *Conversation, ai_response: []const u8) void {
        const result = handlers.handleEditFile(self.allocator, self.io, self.project_path, ai_response) catch |err| {
            const msg = std.fmt.allocPrint(self.allocator, "<<<ERROR>>> EDIT_FILE: {s}", .{@errorName(err)}) catch return;
            defer self.allocator.free(msg);
            self.addSystemMessage(msg) catch {};
            if (self.auto_loop_enabled) self.startAutoLoopRequest();
            return;
        };
        defer self.allocator.free(result);
        self.addSystemMessage(result) catch {};

        if (self.auto_loop_enabled) self.startAutoLoopRequest();
    }

    /// Handle <<<QUERY_FILES>>> - list workspace files using system identifiers
    fn handleQueryFiles(self: *Conversation) void {
        const result = handlers.handleQueryFiles(self.allocator, self.io, self.project_path) catch {
            self.addSystemMessage(i18n.tr("query_files_failed")) catch {};
            if (self.auto_loop_enabled) self.startAutoLoopRequest();
            return;
        };
        defer self.allocator.free(result);
        self.addSystemMessage(result) catch {};

        // Auto-loop to continue after query
        if (self.auto_loop_enabled) {
            self.startAutoLoopRequest();
        }
    }

    /// Start an auto-loop request (sends conversation history to continue the loop)
    fn startAutoLoopRequest(self: *Conversation) void {
        if (self.is_waiting) return;
        // Cooldown: wait a few frames between auto-loop requests to avoid rate limiting
        if (self.auto_loop_cooldown > 0) {
            self.auto_loop_cooldown -= 1;
            return;
        }

        // Safety: stop auto-loop after max iterations
        self.auto_loop_count += 1;
        if (self.auto_loop_count > self.auto_loop_max) {
            self.addSystemMessage(i18n.tr("autoloop_max")) catch {};
            return;
        }

        const ai = self.getCurrentAIPtr() orelse return;
        self.is_waiting = true;
        self.request_cancelled.store(false, .release);

        // Duplicate the system prompt and messages for the thread
        const history = self.buildHistoryForRequest() catch {
            self.is_waiting = false;
            return;
        };

        const ctx = AutoLoopContext{
            .conversation = self,
            .ai = ai,
            .history = history,
        };

        while (!self.request_mutex.tryLock()) _ = std.Thread.yield() catch {};
        self.request_state = .requesting;
        self.request_mutex.unlock();

        const thread = std.Thread.spawn(.{}, autoLoopRequestFn, .{ctx}) catch {
            self.freeHistory(history);
            self.is_waiting = false;
            return;
        };
        self.request_thread = thread;
        // Set cooldown for next auto-loop (30 frames ≈ 0.5s at 60fps)
        self.auto_loop_cooldown = 30;
    }

    const AutoLoopContext = struct {
        conversation: *Conversation,
        ai: *ai_client.DeepSeekClient,
        history: []ai_client.DeepSeekClient.HistoryMessage,
    };

    /// Background thread for auto-loop AI request
    fn autoLoopRequestFn(ctx: AutoLoopContext) void {
        const self = ctx.conversation;
        defer self.freeHistory(ctx.history);

        if (self.request_cancelled.load(.acquire)) return;

        const result = ctx.ai.sendMessageWithHistoryCancellable(ctx.history, &self.request_cancelled);

        if (self.request_cancelled.load(.acquire)) {
            if (result) |resp| self.allocator.free(resp) else |_| {}
            return;
        }

        while (!self.request_mutex.tryLock()) _ = std.Thread.yield() catch {};
        if (result) |resp| {
            self.request_result = resp;
            self.request_state = .completed;
        } else |err| {
            self.request_error = err;
            self.request_state = .failed;
        }
        self.request_mutex.unlock();
    }

    /// Get the AI client pointer (temporary helper until we store it)
    fn getCurrentAIPtr(self: *Conversation) ?*ai_client.DeepSeekClient {
        // We need the AI pointer — it's passed during render, but we don't store it.
        // For now, we'll need to store it during render.
        return self.stored_ai_ptr;
    }

    /// Build the system prompt - describes the COMPLETE system state and capabilities
    /// Build system prompt with language constraint injected.
    /// Caller must free the returned string if it differs from handlers.SYSTEM_PROMPT.
    fn buildSystemPrompt(self: *Conversation) ?[]const u8 {
        const base = handlers.SYSTEM_PROMPT;
        const lang_name = self.target_language.toString();
        const lang_constraint = std.fmt.allocPrint(self.allocator,
            \\\n=== LANGUAGE CONSTRAINT ===
            \\The user has locked the language environment to {s}.
            \\You MUST write ALL code blocks in {s} only.
            \\Do NOT use any other programming language.
            \\Use ```{s} tags for your code blocks.
        , .{ lang_name, lang_name, lang_name }) catch return base;

        defer self.allocator.free(lang_constraint);
        return std.fmt.allocPrint(self.allocator, "{s}{s}", .{ base, lang_constraint }) catch base;
    }

    /// Build conversation history for AI request (with system prompt)
    fn buildHistoryForRequest(self: *Conversation) ![]ai_client.DeepSeekClient.HistoryMessage {
        const system_prompt = self.buildSystemPrompt() orelse "You are a helpful coding assistant.";
        // The prompt content is duped into the message, so free the dynamic prompt after
        defer {
            // Only free if it's not the static SYSTEM_PROMPT constant
            if (system_prompt.ptr != handlers.SYSTEM_PROMPT.ptr) {
                self.allocator.free(system_prompt);
            }
        }

        // Count: 1 system + N conversation messages
        var messages = std.ArrayList(ai_client.DeepSeekClient.HistoryMessage).empty;
        errdefer {
            for (messages.items) |m| {
                // role is a static string literal — do not free
                self.allocator.free(m.content);
            }
            messages.deinit(self.allocator);
        }

        // System message
        try messages.append(self.allocator, .{
            .role = "system",
            .content = try self.allocator.dupe(u8, system_prompt),
        });

        // Long-term memory as a follow-up system message
        if (self.long_term_memory.len > 0) {
            try messages.append(self.allocator, .{
                .role = "system",
                .content = try self.allocator.dupe(u8, self.long_term_memory),
            });
        }

        // Conversation messages (recent ones only — older ones are compressed into long_term_memory)
        for (self.messages.items) |m| {
            const role_str: []const u8 = switch (m.role) {
                .user => "user",
                .assistant => "assistant",
                .system => "system",
            };
            try messages.append(self.allocator, .{
                .role = role_str, // static string literal — not owned
                .content = try self.allocator.dupe(u8, m.content),
            });
        }

        return messages.toOwnedSlice(self.allocator);
    }

    /// Free history allocated by buildHistoryForRequest
    fn freeHistory(self: *Conversation, history: []ai_client.DeepSeekClient.HistoryMessage) void {
        for (history) |m| {
            // role is a static string literal — do not free
            self.allocator.free(m.content);
        }
        self.allocator.free(history);
    }

    pub fn getInput(self: *Conversation) ?[]const u8 {
        const s = std.mem.sliceTo(&self.input_buf, 0);
        return if (s.len > 0) s else null;
    }

    pub fn clearInput(self: *Conversation) void {
        @memset(&self.input_buf, 0);
    }

    /// Render the language lock selector in the chat header
    fn renderLangLock(target_lang: *Language) void {

        var nb: [32]u8 = undefined;
        const label = std.fmt.bufPrintZ(&nb, "{s}", .{target_lang.toString()}) catch "Python";

        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 4, .y = 1 });
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_ItemSpacing, c.ImVec2{ .x = 4, .y = 0 });
        theme.pushColor(c.ImGuiCol_Button, theme.CT.accent().withAlpha(0.15));
        theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.accent().withAlpha(0.25));
        theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.accent().withAlpha(0.35));
        theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.accent().withAlpha(0.4));
        theme.pushColor(c.ImGuiCol_PopupBg, theme.CT.bg_primary());
        defer {
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
        }

        c.ImGui_SetNextItemWidth(80.0 * fonts.g_dpi_scale);
        if (c.ImGui_BeginCombo("##langlock", label, 0)) {
            const langs = Language.getExecutableLanguages();
            for (langs) |lang| {
                var lb: [32]u8 = undefined;
                const il = std.fmt.bufPrintZ(&lb, "  {s}  ", .{lang.toString()}) catch continue;
                if (c.ImGui_Selectable(il)) {
                    target_lang.* = lang;
                    status_bar.setLanguage(lang);
                }
                if (target_lang.* == lang) c.ImGui_SetItemDefaultFocus();
            }
            c.ImGui_EndCombo();
        }
    }

    /// Persist conversation to a JSON file for session recovery
    pub fn saveToFile(self: *Conversation, filepath: []const u8, io: std.Io) !void {
        var file = try std.Io.Dir.cwd().createFile(io, filepath, .{});
        defer file.close(io);

        var buf = std.ArrayList(u8).empty;
        defer buf.deinit(self.allocator);

        try self.writeExchangeJson(&buf, null);

        var wbuf: [4096]u8 = undefined;
        var fw = file.writer(io, &wbuf);
        try fw.interface.writeAll(buf.items);
    }

    /// Write conversation state in exchange format to a buffer.
    /// Shared by saveToFile and saveSession so both use the same format.
    /// If session_name is non-null, writes a "name" field (for saveSession).
    fn writeExchangeJson(self: *Conversation, buf: *std.ArrayList(u8), session_name: ?[]const u8) !void {
        var allocating = std.Io.Writer.Allocating.fromArrayList(self.allocator, buf);

        if (session_name) |name| {
            try allocating.writer.writeAll("{\n  \"name\": ");
            try json_utils.writeJsonString(&allocating.writer, name);
        } else {
            try allocating.writer.writeAll("{");
        }

        // Group flat messages into exchanges
        var exchanges = std.ArrayList(Exchange).empty;
        defer {
            for (exchanges.items) |*ex| {
                self.allocator.free(ex.user);
                for (ex.ai_segments.items) |*s| self.allocator.free(s.content);
                for (ex.system_segments.items) |*s| self.allocator.free(s.content);
                ex.ai_segments.deinit(self.allocator);
                ex.system_segments.deinit(self.allocator);
            }
            exchanges.deinit(self.allocator);
        }

        for (self.messages.items) |msg| {
            switch (msg.role) {
                .user => {
                    var ex = Exchange{
                        .user = self.allocator.dupe(u8, msg.content) catch "",
                        .ai_segments = std.ArrayList(Segment).empty,
                        .system_segments = std.ArrayList(Segment).empty,
                    };
                    ex.ai_segments = std.ArrayList(Segment).empty;
                    ex.system_segments = std.ArrayList(Segment).empty;
                    try exchanges.append(self.allocator, ex);
                },
                .assistant => {
                    if (exchanges.items.len == 0) {
                        try exchanges.append(self.allocator, .{
                            .user = self.allocator.dupe(u8, "") catch "",
                            .ai_segments = std.ArrayList(Segment).empty,
                            .system_segments = std.ArrayList(Segment).empty,
                        });
                    }
                    var last = &exchanges.items[exchanges.items.len - 1];
                    const seg_type = identifySegmentType(msg.content);
                    try last.ai_segments.append(self.allocator, .{
                        .type = seg_type,
                        .content = self.allocator.dupe(u8, msg.content) catch "",
                    });
                },
                .system => {
                    if (exchanges.items.len == 0) {
                        try exchanges.append(self.allocator, .{
                            .user = self.allocator.dupe(u8, "") catch "",
                            .ai_segments = std.ArrayList(Segment).empty,
                            .system_segments = std.ArrayList(Segment).empty,
                        });
                    }
                    var last = &exchanges.items[exchanges.items.len - 1];
                    const seg_type = identifySegmentType(msg.content);
                    try last.system_segments.append(self.allocator, .{
                        .type = seg_type,
                        .content = self.allocator.dupe(u8, msg.content) catch "",
                    });
                },
            }
        }

        // Write JSON fields (opening brace already written above)
        try allocating.writer.writeAll(",\n  \"language\": \"");
        const lang_name = self.target_language.toString();
        try json_utils.writeJsonString(&allocating.writer, lang_name);
        try allocating.writer.writeAll("\",\n  \"memory\": ");
        try json_utils.writeJsonString(&allocating.writer, self.long_term_memory);
        try allocating.writer.writeAll(",\n  \"exchanges\": [\n");

        for (exchanges.items, 0..) |ex, ei| {
            if (ei > 0) try allocating.writer.writeAll(",\n");
            try allocating.writer.writeAll("    {\n      \"user\": ");
            try json_utils.writeJsonString(&allocating.writer, ex.user);
            try allocating.writer.writeAll(",\n      \"ai\": [");
            for (ex.ai_segments.items, 0..) |seg, si| {
                if (si > 0) try allocating.writer.writeAll(", ");
                try allocating.writer.print("{{\"type\":\"{s}\",\"content\":", .{@tagName(seg.type)});
                try json_utils.writeJsonString(&allocating.writer, seg.content);
                try allocating.writer.writeAll("}");
            }
            try allocating.writer.writeAll("],\n      \"system\": [");
            for (ex.system_segments.items, 0..) |seg, si| {
                if (si > 0) try allocating.writer.writeAll(", ");
                try allocating.writer.print("{{\"type\":\"{s}\",\"content\":", .{@tagName(seg.type)});
                try json_utils.writeJsonString(&allocating.writer, seg.content);
                try allocating.writer.writeAll("}");
            }
            try allocating.writer.writeAll("]\n    }");
        }
        try allocating.writer.writeAll("\n  ]\n}\n");
    }

    /// Save session to .zterm/sessions/<id>.json (exchange-based format)
    pub fn saveSession(self: *Conversation, sessions_dir: []const u8, io: std.Io) !void {
        if (self.session_id.len == 0) return;
        if (self.messages.items.len == 0) return;

        const filepath = std.fmt.allocPrint(self.allocator, "{s}/{s}.json", .{ sessions_dir, self.session_id }) catch return;
        defer self.allocator.free(filepath);

        var file = try std.Io.Dir.cwd().createFile(io, filepath, .{});
        defer file.close(io);

        var buf = std.ArrayList(u8).empty;
        defer buf.deinit(self.allocator);

        try self.writeExchangeJson(&buf, self.session_name);

        var wbuf: [4096]u8 = undefined;
        var fw = file.writer(io, &wbuf);
        try fw.interface.writeAll(buf.items);
    }

    /// Identify segment type from content markers
    fn identifySegmentType(content: []const u8) SegmentType {
        if (std.mem.indexOf(u8, content, "<<<CODE>>>") != null) return .code;
        if (std.mem.indexOf(u8, content, "<<<EXEC_RESULT>>>") != null) return .exec_result;
        if (std.mem.indexOf(u8, content, "<<<FILE_WRITTEN>>>") != null) return .file_written;
        if (std.mem.indexOf(u8, content, "<<<FILE_CONTENT>>>") != null) return .file_content;
        if (std.mem.indexOf(u8, content, "<<<FILE_EDITED>>>") != null) return .file_edited;
        if (std.mem.indexOf(u8, content, "<<<ERROR>>>") != null) return .error_msg;
        if (std.mem.indexOf(u8, content, "<<<QUERY_ENV>>>") != null) return .query_env;
        if (std.mem.indexOf(u8, content, "<<<QUERY_FILES>>>") != null) return .query_files;
        if (std.mem.indexOf(u8, content, "<<<DONE>>>") != null) return .done;
        return .text;
    }

    /// Load conversation from a JSON file (restores session)
    pub fn loadFromFile(self: *Conversation, filepath: []const u8, io: std.Io) !void {
        // Cancel any in-flight request and clear existing messages
        // before loading new state — otherwise the request thread may
        // race with message list mutations and crash.
        self.clearSession();

        var file = std.Io.Dir.cwd().openFile(io, filepath, .{}) catch |err| switch (err) {
            error.FileNotFound => return,
            else => return err,
        };
        defer file.close(io);

        var rbuf: [8192]u8 = undefined;
        var content_list = std.ArrayList(u8).empty;
        defer content_list.deinit(self.allocator);
        while (content_list.items.len < 10 * 1024 * 1024) {
            const max_read = @min(rbuf.len, 10 * 1024 * 1024 - content_list.items.len);
            const n = file.readStreaming(io, &[_][]u8{rbuf[0..max_read]}) catch break;
            if (n == 0) break;
            content_list.appendSlice(self.allocator, rbuf[0..n]) catch break;
        }
        const content = content_list.items;
        if (content.len == 0) return;

        // Use JSON parser for safety
        var parsed = std.json.parseFromSlice(std.json.Value, self.allocator, content, .{}) catch return;
        defer parsed.deinit();

        const root = parsed.value;
        if (root != .object) return;

        // Parse language
        if (root.object.get("language")) |v| {
            if (v == .string) self.target_language = Language.fromString(v.string);
        }

        // Parse memory
        if (root.object.get("memory")) |v| {
            if (v == .string) {
                if (self.long_term_memory.len > 0) self.allocator.free(self.long_term_memory);
                self.long_term_memory = self.allocator.dupe(u8, v.string) catch "";
            }
        }

        // Parse exchanges (new format) or messages (old format)
        if (root.object.get("exchanges")) |ex| {
            if (ex == .array) {
                for (ex.array.items) |ex_val| {
                    if (ex_val != .object) continue;
                    // User message
                    if (ex_val.object.get("user")) |u| {
                        if (u == .string) try self.addMessageInternal(.user, u.string);
                    }
                    // AI segments
                    if (ex_val.object.get("ai")) |ai_arr| {
                        if (ai_arr == .array) {
                            for (ai_arr.array.items) |seg| {
                                if (seg != .object) continue;
                                if (seg.object.get("content")) |ct| {
                                    if (ct == .string) try self.addMessageInternal(.assistant, ct.string);
                                }
                            }
                        }
                    }
                    // System segments
                    if (ex_val.object.get("system")) |sys_arr| {
                        if (sys_arr == .array) {
                            for (sys_arr.array.items) |seg| {
                                if (seg != .object) continue;
                                if (seg.object.get("content")) |ct| {
                                    if (ct == .string) try self.addMessageInternal(.system, ct.string);
                                }
                            }
                        }
                    }
                }
            }
        } else if (root.object.get("messages")) |msgs| {
            // Old format: flat message list
            if (msgs == .array) {
                for (msgs.array.items) |m| {
                    if (m != .object) continue;
                    var role: ?[]const u8 = null;
                    var msg_content: ?[]const u8 = null;
                    if (m.object.get("role")) |r| {
                        if (r == .string) role = r.string;
                    }
                    if (m.object.get("content")) |ct| {
                        if (ct == .string) msg_content = ct.string;
                    }
                    if (role) |r| {
                        const msg_role: MessageRole = if (std.mem.eql(u8, r, "user"))
                            .user
                        else if (std.mem.eql(u8, r, "assistant"))
                            .assistant
                        else
                            .system;
                        if (msg_content) |mc| {
                            try self.addMessageInternal(msg_role, mc);
                        }
                    }
                }
            }
        }
    }
    fn addMessageInternal(self: *Conversation, role: MessageRole, content: []const u8) !void {
        const msg = Message{
            .role = role,
            .content = try self.allocator.dupe(u8, content),
            .owned = true,
        };
        try self.messages.append(self.allocator, msg);
    }

    /// Clear the conversation history (reset session)
    pub fn clearSession(self: *Conversation) void {
        // Cancel and join any in-flight request before freeing messages
        self.request_cancelled.store(true, .release);
        if (self.request_thread) |t| {
            t.join();
            self.request_thread = null;
        }
        // Free request_result and request_error if present
        if (self.request_result) |r| {
            self.allocator.free(r);
            self.request_result = null;
        }
        // request_error is a union with a pointer — free the inner value if it's an error object
        if (self.request_error) |_| {
            // request_error stores error enums (no allocation), but clear it for safety
            self.request_error = null;
        }
        self.request_state = .idle;
        self.is_waiting = false;
        self.auto_loop_enabled = true;
        for (self.messages.items) |m| {
            self.allocator.free(m.content);
        }
        self.messages.clearRetainingCapacity();
        self.auto_loop_count = 0;
    }
};

/// Copy a runtime string into a null-terminated stack buffer for C bindings.
fn zcstr(buf: anytype, s: []const u8) [:0]u8 {
    const n = @min(s.len, buf.len - 1);
    @memcpy(buf[0..n], s[0..n]);
    buf[n] = 0;
    return buf[0..n :0];
}

/// Build the language-mismatch warning in the current UI language.
/// Duplicates the "lang_mismatch_warn" format strings from i18n.zig:
/// std.fmt.allocPrint requires a comptime format string, but i18n.tr()
/// is runtime-only, so each language is formatted at its own call site.
fn langMismatchMsg(allocator: std.mem.Allocator, ai_lang: []const u8, target_lang: []const u8) ![]u8 {
    if (i18n.getLang() == .chinese) return std.fmt.allocPrint(allocator,
        "[系统] 语言不匹配：AI 生成了 {s} 代码，但环境已锁定为 {s}。仍将执行。",
        .{ ai_lang, target_lang });
    return std.fmt.allocPrint(allocator,
        "[System] Language mismatch: AI generated {s} code, but environment is locked to {s}. Executing anyway.",
        .{ ai_lang, target_lang });
}

/// Simple JSON string escape (handles \ " \n \r \t)
fn escapeJson(allocator: std.mem.Allocator, input: []const u8) ![]u8 {
    var buf = std.ArrayList(u8).empty;
    errdefer buf.deinit(allocator);

    for (input) |ch| {
        switch (ch) {
            '\\' => try buf.appendSlice(allocator, "\\\\"),
            '\"' => try buf.appendSlice(allocator, "\\\""),
            '\n' => try buf.appendSlice(allocator, "\\n"),
            '\r' => try buf.appendSlice(allocator, "\\r"),
            '\t' => try buf.appendSlice(allocator, "\\t"),
            else => try buf.append(allocator, ch),
        }
    }
    return buf.toOwnedSlice(allocator);
}

test "Conversation init/deinit" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    try std.testing.expectEqual(@as(usize, 0), conv.messages.items.len);
    try std.testing.expect(!conv.is_waiting);
}

test "Conversation addUserMessage" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    try conv.addUserMessage("hello");
    try std.testing.expectEqual(@as(usize, 1), conv.messages.items.len);
    try std.testing.expectEqual(Conversation.MessageRole.user, conv.messages.items[0].role);
    try std.testing.expectEqualStrings("hello", conv.messages.items[0].content);
}

test "Conversation addAIMessage" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    try conv.addAIMessage("world");
    try std.testing.expectEqual(@as(usize, 1), conv.messages.items.len);
    try std.testing.expectEqual(Conversation.MessageRole.assistant, conv.messages.items[0].role);
}

test "Conversation addSystemMessage" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    try conv.addSystemMessage("system note");
    try std.testing.expectEqual(Conversation.MessageRole.system, conv.messages.items[0].role);
}

test "Conversation trimMessages" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    var i: usize = 0;
    while (i < MAX_MESSAGES + 10) : (i += 1) {
        try conv.addUserMessage("msg");
    }
    // compressMemory kicks in after memory_keep_recent, so we end up with fewer than MAX_MESSAGES
    try std.testing.expect(conv.messages.items.len <= MAX_MESSAGES);
    try std.testing.expect(conv.messages.items.len == conv.memory_keep_recent);
}

test "Conversation clear" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    try conv.addUserMessage("a");
    try conv.addAIMessage("b");
    try conv.addSystemMessage("c");
    conv.clear();
    try std.testing.expectEqual(@as(usize, 0), conv.messages.items.len);
    try std.testing.expect(!conv.is_waiting);
}

test "Conversation doSend rejects while waiting" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    // Simulate waiting state
    conv.is_waiting = true;
    // Write something to input_buf
    @memcpy(conv.input_buf[0..5], "hello");
    conv.input_buf[5] = 0;
    // doSend should return immediately without adding messages
    conv.doSend();
    try std.testing.expectEqual(@as(usize, 0), conv.messages.items.len);
}

test "Conversation doSend without AI adds system message" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    @memcpy(conv.input_buf[0..4], "test");
    conv.input_buf[4] = 0;
    conv.doSend();
    try std.testing.expectEqual(@as(usize, 2), conv.messages.items.len); // user + system
    try std.testing.expectEqual(Conversation.MessageRole.system, conv.messages.items[1].role);
}

test "Conversation doSend empty input does nothing" {
    var conv = Conversation.init(std.testing.allocator, std.testing.io);
    defer conv.deinit();
    conv.input_buf[0] = 0;
    conv.doSend();
    try std.testing.expectEqual(@as(usize, 0), conv.messages.items.len);
}
