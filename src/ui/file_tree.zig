const std = @import("std");
const c = @import("../c.zig").c;
const Language = @import("../domain/language.zig").Language;
const theme = @import("theme.zig");
const fonts = @import("fonts.zig");
const icons = @import("icons.zig");
const i18n = @import("../core/i18n.zig");

pub const FileTreeError = error{
    PathNotFound,
    NotADirectory,
    OutOfMemory,
    InvalidPath,
    TooManyFiles,
};

/// Recursive tree node — lazy-loaded children, expand/collapse state
pub const TreeNode = struct {
    name: []const u8,
    path: []const u8,
    is_dir: bool,
    language: Language,
    children: std.ArrayList(*TreeNode),
    children_loaded: bool,
    expanded: bool,

    fn create(allocator: std.mem.Allocator, name: []const u8, path: []const u8, is_dir: bool) !*TreeNode {
        const node = try allocator.create(TreeNode);
        node.* = .{
            .name = try allocator.dupe(u8, name),
            .path = try allocator.dupe(u8, path),
            .is_dir = is_dir,
            .language = if (!is_dir) Language.fromPath(path) else .Unknown,
            .children = std.ArrayList(*TreeNode).empty,
            .children_loaded = false,
            .expanded = false,
        };
        return node;
    }

    fn destroy(self: *TreeNode, allocator: std.mem.Allocator) void {
        for (self.children.items) |child| child.destroy(allocator);
        self.children.deinit(allocator);
        allocator.free(self.name);
        allocator.free(self.path);
        allocator.destroy(self);
    }

    fn loadChildren(self: *TreeNode, allocator: std.mem.Allocator, io: std.Io) void {
        if (self.children_loaded) return;

        var dir = std.Io.Dir.cwd().openDir(io, self.path, .{ .iterate = true }) catch return;
        defer dir.close(io);

        self.children_loaded = true; // Only set after openDir succeeds

        var raw = std.ArrayList(*TreeNode).empty;
        defer raw.deinit(allocator);

        var iter = dir.iterate();
        var count: usize = 0;
        while (iter.next(io) catch null) |entry| {
            if (count >= 500) break;
            if (entry.name.len > 0 and entry.name[0] == '.') continue;

            const full_path = std.fs.path.join(allocator, &.{ self.path, entry.name }) catch continue;
            const is_dir = entry.kind == .directory;

            const child = TreeNode.create(allocator, entry.name, full_path, is_dir) catch {
                allocator.free(full_path);
                continue;
            };
            allocator.free(full_path); // TreeNode.create duped the path internally
            raw.append(allocator, child) catch {
                child.destroy(allocator);
                continue;
            };
            count += 1;
        }

        // Sort: directories first, then alphabetically
        std.mem.sort(*TreeNode, raw.items, {}, struct {
            fn lessThan(_: void, a: *TreeNode, b: *TreeNode) bool {
                if (a.is_dir != b.is_dir) return a.is_dir;
                return std.mem.lessThan(u8, a.name, b.name);
            }
        }.lessThan);

        for (raw.items) |child| {
            self.children.append(allocator, child) catch {
                child.destroy(allocator);
                continue;
            };
        }
    }
};

pub const FileTreeManager = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    root_path: ?[]const u8,
    root_node: ?*TreeNode,
    selected_file_path: ?[]const u8,
    cached_file_count: u32,
    dirty: bool,
    /// Refresh feedback animation: counts down from REFRESH_ANIM_MS to 0.
    /// While > 0 the header refresh icon pulses in accent blue and a
    /// "Refreshing…" badge appears, so the user perceives the refresh action
    /// (previously it was silent). Decayed each frame by io.DeltaTime.
    refresh_anim_ms: f32,
    /// Pending file-system action from the context menu. When set, an inline
    /// InputText + OK/Cancel prompt is rendered at the top of the tree so the
    /// user can type the new file/folder name. The action targets the directory
    /// that was right-clicked (action_dir, owned).
    pending_action: ?PendingAction,
    /// Directory the pending action targets (the right-clicked dir, or the
    /// parent of the right-clicked file). Owned allocation.
    action_dir: ?[]const u8,
    /// Inline input buffer for the new-item prompt.
    action_name_buf: [256]u8,
    action_name_len: usize,
    /// Pending delete confirmation — path to delete (owned). When set, a
    /// confirm dialog is rendered.
    pending_delete: ?[]const u8,
    /// Optional callback — fired when the user clicks the "open folder" icon
    /// in the tree header. Wired from app.zig to trigger the project open dialog.
    open_project_ctx: ?*anyopaque,
    open_project_fn: ?*const fn (*anyopaque) void,

    const REFRESH_ANIM_MS: f32 = 700.0;

    const PendingAction = enum { new_file, new_folder };

    pub fn init(allocator: std.mem.Allocator, io: std.Io) FileTreeManager {
        return .{
            .allocator = allocator,
            .io = io,
            .root_path = null,
            .root_node = null,
            .selected_file_path = null,
            .cached_file_count = 0,
            .dirty = true,
            .refresh_anim_ms = 0.0,
            .pending_action = null,
            .action_dir = null,
            .action_name_buf = std.mem.zeroes([256]u8),
            .action_name_len = 0,
            .pending_delete = null,
            .open_project_ctx = null,
            .open_project_fn = null,
        };
    }

    pub fn setOpenProjectCallback(self: *FileTreeManager, ctx: ?*anyopaque, fn_ptr: ?*const fn (*anyopaque) void) void {
        self.open_project_ctx = ctx;
        self.open_project_fn = fn_ptr;
    }

    pub fn deinit(self: *FileTreeManager) void {
        if (self.root_node) |node| node.destroy(self.allocator);
        if (self.root_path) |p| self.allocator.free(p);
        if (self.selected_file_path) |p| self.allocator.free(p);
        if (self.action_dir) |p| self.allocator.free(p);
        if (self.pending_delete) |p| self.allocator.free(p);
    }

    pub fn loadDirectory(self: *FileTreeManager, path: []const u8) FileTreeError!void {
        if (self.root_node) |node| node.destroy(self.allocator);
        self.root_node = null;

        if (self.root_path) |p| self.allocator.free(p);
        self.root_path = self.allocator.dupe(u8, path) catch return FileTreeError.OutOfMemory;

        if (self.selected_file_path) |p| self.allocator.free(p);
        self.selected_file_path = null;

        // Resolve root name — if path is ".", get actual cwd folder name
        var root_name: []const u8 = undefined;
        var name_buf: [4096]u8 = undefined;
        if (std.mem.eql(u8, path, ".")) {
            // Try Windows GetCurrentDirectory
            const kernel32 = struct {
                extern "kernel32" fn GetCurrentDirectoryA(nBufferLength: u32, lpBuffer: [*]u8) callconv(.c) u32;
            };
            const len = kernel32.GetCurrentDirectoryA(name_buf.len, &name_buf);
            if (len > 0 and len < name_buf.len) {
                root_name = std.fs.path.basename(name_buf[0..len]);
            } else {
                root_name = "Project";
            }
        } else {
            root_name = std.fs.path.basename(path);
        }
        const root = TreeNode.create(self.allocator, root_name, path, true) catch return FileTreeError.OutOfMemory;
        self.root_node = root;
        root.loadChildren(self.allocator, self.io);
        root.expanded = true;

        self.dirty = true;
        self.updateFileCount();
    }

    pub fn refresh(self: *FileTreeManager) FileTreeError!void {
        if (self.root_node) |node| {
            self.refreshNode(node);
        }
        self.dirty = true;
        self.updateFileCount();
        // Kick off the refresh-feedback animation so the user perceives the
        // refresh (previously it was silent). Decayed in render().
        self.refresh_anim_ms = REFRESH_ANIM_MS;
    }

    fn refreshNode(self: *FileTreeManager, node: *TreeNode) void {
        if (!node.is_dir or !node.children_loaded) return;

        // Save expanded child paths for restoration
        var old_expanded = std.ArrayList([]const u8).empty;
        defer {
            for (old_expanded.items) |p| self.allocator.free(p);
            old_expanded.deinit(self.allocator);
        }
        for (node.children.items) |child| {
            if (child.expanded) {
                const dup = self.allocator.dupe(u8, child.path) catch continue;
                old_expanded.append(self.allocator, dup) catch {
                    self.allocator.free(dup);
                };
            }
        }

        // Destroy old children
        for (node.children.items) |child| child.destroy(self.allocator);
        node.children.clearRetainingCapacity();
        node.children_loaded = false;

        // Reload
        node.loadChildren(self.allocator, self.io);

        // Restore expansion and recurse
        for (node.children.items) |child| {
            for (old_expanded.items) |ep| {
                if (std.mem.eql(u8, child.path, ep)) {
                    child.expanded = true;
                    break;
                }
            }
            if (child.expanded) {
                self.refreshNode(child);
            }
        }
    }

    /// Recursively expand all children of a node
    fn expandAll(self: *FileTreeManager, node: *TreeNode) void {
        node.expanded = true;
        if (!node.children_loaded) node.loadChildren(self.allocator, self.io);
        for (node.children.items) |child| {
            self.expandAll(child);
        }
    }

    pub fn getFileCount(self: *FileTreeManager) u32 {
        if (self.dirty) {
            self.updateFileCount();
            self.dirty = false;
        }
        return self.cached_file_count;
    }

    pub fn setSelectedPath(self: *FileTreeManager, path: []const u8) void {
        if (self.selected_file_path) |old| self.allocator.free(old);
        self.selected_file_path = self.allocator.dupe(u8, path) catch null;
    }

    pub fn getSelectedPath(self: *FileTreeManager) ?[]const u8 {
        return self.selected_file_path;
    }

    /// Create a new file under the given directory. Returns the full path on
    /// success (owned by caller). The file is created empty. If it already
    /// exists, this returns an error.
    pub fn createFile(self: *FileTreeManager, dir_path: []const u8, name: []const u8) ![]const u8 {
        const full = try std.fs.path.join(self.allocator, &.{ dir_path, name });
        errdefer self.allocator.free(full);
        // Create empty file (fails if exists)
        var d = try std.Io.Dir.cwd().openDir(self.io, dir_path, .{});
        defer d.close(self.io);
        const f = d.createFile(self.io, name, .{ .exclusive = true }) catch |err| {
            self.allocator.free(full);
            return err;
        };
        f.close(self.io);
        return full;
    }

    /// Create a new directory under the given directory.
    pub fn createDirectory(self: *FileTreeManager, dir_path: []const u8, name: []const u8) ![]const u8 {
        const full = try std.fs.path.join(self.allocator, &.{ dir_path, name });
        errdefer self.allocator.free(full);
        var d = try std.Io.Dir.cwd().openDir(self.io, dir_path, .{});
        defer d.close(self.io);
        d.createDir(self.io, name, .default_dir) catch |err| {
            self.allocator.free(full);
            return err;
        };
        return full;
    }

    /// Delete a file or directory (recursively for directories).
    pub fn deletePath(self: *FileTreeManager, path: []const u8) !void {
        var d = try std.Io.Dir.cwd().openDir(self.io, ".", .{});
        defer d.close(self.io);
        d.deleteTree(self.io, path) catch |err| return err;
    }

    /// Begin a new-file / new-folder action. Stores the target dir and opens
    /// the inline name prompt. Frees any previous pending action.
    fn startAction(self: *FileTreeManager, action: PendingAction, dir: []const u8) void {
        if (self.action_dir) |old| self.allocator.free(old);
        self.action_dir = self.allocator.dupe(u8, dir) catch null;
        self.pending_action = action;
        self.action_name_len = 0;
        self.action_name_buf[0] = 0;
    }

    /// Request a delete confirmation dialog for the given path.
    fn requestDelete(self: *FileTreeManager, path: []const u8) void {
        if (self.pending_delete) |old| self.allocator.free(old);
        self.pending_delete = self.allocator.dupe(u8, path) catch null;
    }

    /// Execute the pending new-file/new-folder action.
    fn commitAction(self: *FileTreeManager) void {
        const action = self.pending_action orelse return;
        const dir = self.action_dir orelse return;
        const name = self.action_name_buf[0..self.action_name_len];
        if (name.len == 0) {
            self.cancelAction();
            return;
        }
        const result = switch (action) {
            .new_file => self.createFile(dir, name),
            .new_folder => self.createDirectory(dir, name),
        };
        if (result) |full_path| {
            self.allocator.free(full_path);
            self.refresh() catch {};
        } else |_| {}
        self.cancelAction();
    }

    fn cancelAction(self: *FileTreeManager) void {
        self.pending_action = null;
        if (self.action_dir) |p| {
            self.allocator.free(p);
            self.action_dir = null;
        }
        self.action_name_len = 0;
        self.action_name_buf[0] = 0;
    }

    /// Execute the pending delete.
    fn commitDelete(self: *FileTreeManager) void {
        const path = self.pending_delete orelse return;
        self.deletePath(path) catch {};
        // If we deleted the currently selected file, clear selection
        if (self.selected_file_path) |sp| {
            if (std.mem.eql(u8, sp, path)) {
                self.allocator.free(sp);
                self.selected_file_path = null;
            }
        }
        self.cancelDelete();
        self.refresh() catch {};
    }

    fn cancelDelete(self: *FileTreeManager) void {
        if (self.pending_delete) |p| self.allocator.free(p);
        self.pending_delete = null;
    }

    fn updateFileCount(self: *FileTreeManager) void {
        if (self.root_path) |rp| {
            var count: u32 = 0;
            var dir = std.Io.Dir.cwd().openDir(self.io, rp, .{ .iterate = true }) catch {
                self.cached_file_count = 0;
                return;
            };
            defer dir.close(self.io);
            var walker = dir.walk(self.allocator) catch return;
            defer walker.deinit();
            while (walker.next(self.io) catch null) |entry| {
                if (entry.kind == .file) count += 1;
            }
            self.cached_file_count = count;
        } else {
            self.cached_file_count = 0;
        }
    }

    pub fn render(self: *FileTreeManager) void {
        // Decay the refresh-feedback animation timer each frame.
        if (self.refresh_anim_ms > 0.0) {
            const dt = c.ImGui_GetIO().*.DeltaTime;
            self.refresh_anim_ms -= dt * 1000.0;
            if (self.refresh_anim_ms < 0.0) self.refresh_anim_ms = 0.0;
        }

        if (self.root_node == null) {
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            defer c.ImGui_PopStyleColor();
            c.ImGui_Text(i18n.tr("no_folder"));
            return;
        }

        var root = self.root_node orelse return;

        // Project name sub-header: folder-open icon + project name + action buttons
        // AlignTextToFramePadding aligns the icon/name text with the refresh
        // Button frame on the right, so the header row stays on one baseline.
        c.ImGui_AlignTextToFramePadding();
        {
            theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
            c.ImGui_TextUnformatted(icons.folder_open);
            c.ImGui_PopStyleColor();
            c.ImGui_SameLine();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
            var nb: [256]u8 = undefined;
            c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&nb, " {s}", .{root.name}) catch "");
            c.ImGui_PopStyleColor();

            // Refreshing badge — shown only while the refresh animation runs,
            // gives clear feedback that the refresh happened (was silent before).
            if (self.refresh_anim_ms > 0.0) {
                c.ImGui_SameLine();
                fonts.pushFontSmall();
                theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
                c.ImGui_TextUnformatted(i18n.tr("refreshing"));
                c.ImGui_PopStyleColor();
                fonts.popFont();
            }

            // Action buttons on the right: new + open-folder + refresh
            c.ImGui_SameLine();
            const btn_w: f32 = 20.0 * fonts.g_dpi_scale;
            const btn_gap: f32 = 4.0 * fonts.g_dpi_scale;
            const total_w = btn_w * 3 + btn_gap * 2;
            c.ImGui_SetCursorPosX(c.ImGui_GetWindowWidth() - total_w - 8.0);

            theme.pushColor(c.ImGuiCol_Button, theme.ImVec4.hex(0x000000).withAlpha(0));
            theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.bg_hover());
            theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.bg_tertiary());
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 3, .y = 2 });
            c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameBorderSize, 0);

            // New file/folder button — opens a dropdown menu targeting the
            // project root. Only shown when a project is loaded.
            if (self.root_path != null) {
                theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
                if (c.ImGui_Button(icons.plus)) {
                    c.ImGui_OpenPopup("##new_menu", 0);
                }
                if (c.ImGui_IsItemHovered(0)) {
                    c.ImGui_SetTooltip(i18n.tr("new_file_folder"));
                }
                c.ImGui_PopStyleColor();

                // Dropdown menu — items create at project root
                if (c.ImGui_BeginPopup("##new_menu", 0)) {
                    theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
                    var nlb: [64]u8 = undefined;
                    if (c.ImGui_MenuItemEx(std.fmt.bufPrintZ(&nlb, "{s}##new_file", .{i18n.tr("new_file")}) catch i18n.tr("new_file"), null, false, true)) {
                        if (self.root_path) |rp| self.startAction(.new_file, rp);
                    }
                    if (c.ImGui_MenuItemEx(std.fmt.bufPrintZ(&nlb, "{s}##new_folder", .{i18n.tr("new_folder")}) catch i18n.tr("new_folder"), null, false, true)) {
                        if (self.root_path) |rp| self.startAction(.new_folder, rp);
                    }
                    c.ImGui_PopStyleColor();
                    c.ImGui_EndPopup();
                }

                c.ImGui_SameLineEx(0, btn_gap);
            }

            // Open folder button
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            if (c.ImGui_Button(icons.folder_open)) {
                if (self.open_project_fn) |fp| if (self.open_project_ctx) |ctx| fp(ctx);
            }
            c.ImGui_PopStyleColor();

            c.ImGui_SameLineEx(0, btn_gap);

            // Refresh button
            if (self.refresh_anim_ms > 0.0) {
                const t = self.refresh_anim_ms / REFRESH_ANIM_MS;
                const pulse: f32 = 0.45 + 0.55 * (0.5 + 0.5 * @sin(t * 12.0));
                theme.pushColor(c.ImGuiCol_Text, theme.CT.accent().withAlpha(pulse));
            } else {
                theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            }
            if (c.ImGui_Button(icons.sync)) {
                self.refresh() catch {};
            }
            c.ImGui_PopStyleColor();

            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();

            c.ImGui_Spacing();
        }

        // Re-fetch root — the "open folder" button above may have called
        // loadDirectory() which frees the old root and creates a new one.
        // Using the stale `root` pointer below would be use-after-free.
        root = self.root_node orelse return;

        // === Inline new-file/new-folder prompt ===
        // Rendered at the top of the panel when a context-menu action is pending.
        // The user types a name and presses Enter (or clicks OK) to create.
        if (self.pending_action != null) {
            self.renderActionPrompt();
        }

        // === Delete confirmation modal ===
        if (self.pending_delete != null) {
            self.renderDeleteConfirm();
        }

        // Scrollable tree area — size=(0,0) uses all remaining space.
        // MUST pass (0,0) not (-1,h): non-zero ImVec2-by-value gets corrupted
        // by MSVC/Zig ABI mismatch (float struct passed in wrong register class).
        if (c.ImGui_BeginChild("##tree_scroll", c.ImVec2{ .x = 0, .y = 0 }, 0, c.ImGuiWindowFlags_None)) {
            fonts.pushFontSmall();
            defer fonts.popFont();

            // Comfortable row spacing + taller rows. ItemSpacing.y is the gap
            // between entries; FramePadding.y adds height to each Selectable
            // row so files don't feel cramped. Widened from (2,5)/(6,5) after
            // user feedback that rows were too dense.
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_ItemSpacing, c.ImVec2{ .x = 2, .y = 7 });
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 8, .y = 6 });
            defer {
                c.ImGui_PopStyleVar();
                c.ImGui_PopStyleVar();
            }

            // Render root's CHILDREN at depth 0 (root itself is shown as the project header above)
            if (root.children_loaded) {
                for (root.children.items) |child| {
                    self.renderNode(child, 0);
                }
            }
        }
        c.ImGui_EndChild();
    }

    /// Inline prompt for naming a new file or folder. Uses ImGui InputText
    /// with Enter to confirm and Escape to cancel.
    fn renderActionPrompt(self: *FileTreeManager) void {
        const action = self.pending_action.?;
        const label_text = switch (action) {
            .new_file => i18n.tr("new_file"),
            .new_folder => i18n.tr("new_folder"),
        };

        // Bordered box so the prompt stands out from the tree
        theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.bg_secondary());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.accent().withAlpha(0.4));
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 10, .y = 8 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 6.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);

        if (c.ImGui_BeginChild("##action_prompt", c.ImVec2{ .x = 0, .y = 0 }, c.ImGuiChildFlags_Borders | c.ImGuiChildFlags_AutoResizeY, 0)) {
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
            c.ImGui_TextUnformatted(label_text);
            c.ImGui_PopStyleColor();
            c.ImGui_Spacing();

            // Name input
            theme.pushColor(c.ImGuiCol_FrameBg, theme.CT.surface());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.border_focus());
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 8, .y = 5 });
            c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameRounding, 4.0);
            c.ImGui_SetNextItemWidth(-1);
            const flags = c.ImGuiInputTextFlags_EnterReturnsTrue | c.ImGuiInputTextFlags_EscapeClearsAll;
            const confirmed = c.ImGui_InputTextWithHintEx("##action_name", i18n.tr("enter_name"), &self.action_name_buf, self.action_name_buf.len, flags, null, null);
            // Track length manually since InputText doesn't report it
            self.action_name_len = blk: {
                var n: usize = 0;
                while (n < self.action_name_buf.len and self.action_name_buf[n] != 0) : (n += 1) {}
                break :blk n;
            };
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();

            c.ImGui_Spacing();

            // OK / Cancel buttons
            theme.pushColor(c.ImGuiCol_Button, theme.CT.accent());
            theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.accent_hover());
            theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.accent_active());
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_inverse());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.accent().withAlpha(0));
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 14, .y = 4 });
            const ok_clicked = c.ImGui_Button(i18n.tr("ok")) or confirmed;
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();

            c.ImGui_SameLine();

            theme.pushColor(c.ImGuiCol_Button, theme.CT.surface());
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 14, .y = 4 });
            if (c.ImGui_Button(i18n.tr("cancel"))) {
                self.cancelAction();
            }
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();

            if (ok_clicked) {
                self.commitAction();
            }
        }
        c.ImGui_EndChild();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        c.ImGui_Spacing();
    }

    /// Modal-style confirmation for deleting a file or folder.
    fn renderDeleteConfirm(self: *FileTreeManager) void {
        const path = self.pending_delete.?;
        const name = std.fs.path.basename(path);

        c.ImGui_OpenPopup("##delete_confirm", 0);
        // Center the popup
        const viewport = c.ImGui_GetMainViewport();
        c.ImGui_SetNextWindowPosEx(c.ImVec2{ .x = viewport.*.Size.x / 2, .y = viewport.*.Size.y / 2 }, c.ImGuiCond_Appearing, c.ImVec2{ .x = 0.5, .y = 0.5 });

        theme.pushColor(c.ImGuiCol_PopupBg, theme.CT.surface());
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 20, .y = 16 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_WindowRounding, 8.0);

        var open: bool = true;
        if (c.ImGui_BeginPopupModal("##delete_confirm", &open, c.ImGuiWindowFlags_NoTitleBar | c.ImGuiWindowFlags_AlwaysAutoResize)) {
            // Warning icon + title
            theme.pushColor(c.ImGuiCol_Text, theme.CT.warning());
            c.ImGui_TextUnformatted(icons.warning);
            c.ImGui_PopStyleColor();
            c.ImGui_SameLine();
            fonts.pushFontTitle();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
            c.ImGui_TextUnformatted(i18n.tr("delete"));
            c.ImGui_PopStyleColor();
            fonts.popFont();

            c.ImGui_Spacing();

            // Message
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
            var mb: [512]u8 = undefined;
            var name_buf: [256]u8 = undefined;
            const name_str = std.fmt.bufPrint(&name_buf, "{s}", .{name}) catch name;
            var msg: []const u8 = "";
            var alloc_d_ok: bool = false;
            const alloc_d = i18n.trFmt(self.allocator, i18n.tr("delete_confirm"), &[_][]const u8{name_str});
            if (alloc_d) |t| { msg = t; alloc_d_ok = true; } else |_| {}
            defer if (alloc_d_ok) self.allocator.free(msg);
            c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&mb, "{s}", .{msg}) catch "");
            c.ImGui_PopStyleColor();

            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            c.ImGui_TextUnformatted(i18n.tr("delete_cannot_undo"));
            c.ImGui_PopStyleColor();

            c.ImGui_Spacing();
            c.ImGui_Spacing();

            // Delete (danger) / Cancel buttons
            theme.pushColor(c.ImGuiCol_Button, theme.CT.danger());
            theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.danger().withAlpha(0.85));
            theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.danger().withAlpha(0.7));
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_inverse());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.danger().withAlpha(0));
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 16, .y = 5 });
            if (c.ImGui_Button(i18n.tr("delete"))) {
                self.commitDelete();
                c.ImGui_CloseCurrentPopup();
            }
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();

            c.ImGui_SameLine();

            theme.pushColor(c.ImGuiCol_Button, theme.CT.surface());
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
            theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 16, .y = 5 });
            if (c.ImGui_Button(i18n.tr("cancel"))) {
                self.cancelDelete();
                c.ImGui_CloseCurrentPopup();
            }
            c.ImGui_PopStyleVar();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();

            c.ImGui_EndPopup();
        }
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleColor();

        if (!open) self.cancelDelete();
    }

    fn renderNode(self: *FileTreeManager, node: *TreeNode, depth: usize) void {
        const indent_step: f32 = 14.0 * fonts.g_dpi_scale;
        const indent = @as(f32, @floatFromInt(depth)) * indent_step;

        const is_sel = if (self.selected_file_path) |sp|
            std.mem.eql(u8, node.path, sp)
        else
            false;

        // Build display label: [chevron] [icon]  [name]
        // Using Selectable label to render the entire row avoids DrawList
        // AddText which suffers from ImVec2-by-value ABI mismatch on MSVC
        // (non-zero ImVec2 positions get corrupted during register passing).
        const chev: []const u8 = if (node.is_dir)
            (if (node.expanded) icons.chevron_down else icons.chevron_right)
        else
            "  ";
        const icon: []const u8 = if (node.is_dir)
            (if (node.expanded) icons.folder_open else icons.folder)
        else
            iconFile(node.language);

        var label_buf: [512]u8 = undefined;
        const label = std.fmt.bufPrintZ(&label_buf, "{s} {s}  {s}", .{ chev, icon, node.name }) catch return;

        // Indent
        c.ImGui_SetCursorPosX(c.ImGui_GetCursorPosX() + indent);

        // Selection styling — brand-tinted bg for selected, surface-2 for hover
        if (is_sel) {
            theme.pushColor(c.ImGuiCol_Header, theme.CT.bg_selected());
            theme.pushColor(c.ImGuiCol_HeaderHovered, theme.CT.bg_selected());
            theme.pushColor(c.ImGuiCol_HeaderActive, theme.CT.bg_selected());
        } else {
            theme.pushColor(c.ImGuiCol_HeaderHovered, theme.CT.bg_hover());
            theme.pushColor(c.ImGuiCol_HeaderActive, theme.CT.bg_tertiary());
        }

        // Text color: folders=brand blue (icon+name, per design spec),
        // files=muted gray, selected=brand blue with bg highlight.
        const name_color = if (is_sel)
            theme.CT.accent()
        else if (node.is_dir)
            theme.CT.accent()
        else
            theme.CT.text_muted();
        theme.pushColor(c.ImGuiCol_Text, name_color);

        // SelectableEx with size=(0,0) — zero values pass correctly through the
        // MSVC/Zig ABI boundary (zero bit-pattern is identical in int/XMM regs).
        const clicked = c.ImGui_SelectableEx(label, is_sel, 0, c.ImVec2{ .x = 0, .y = 0 });

        c.ImGui_PopStyleColor(); // text color
        if (is_sel) {
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        } else {
            c.ImGui_PopStyleColor();
            c.ImGui_PopStyleColor();
        }

        // Tooltip on hover
        if (c.ImGui_IsItemHovered(c.ImGuiHoveredFlags_DelayNormal)) {
            _ = c.ImGui_BeginTooltip();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            var tb: [512]u8 = undefined;
            const tip = std.fmt.bufPrintZ(&tb, "{s}", .{node.path}) catch "";
            c.ImGui_TextUnformatted(tip);
            c.ImGui_PopStyleColor();
            c.ImGui_EndTooltip();
        }

        // Context menu — right-click actions. New File / New Folder target the
        // node if it's a directory, or the node's parent if it's a file.
        if (c.ImGui_BeginPopupContextItem()) {
            var mlb: [64]u8 = undefined;
            if (node.is_dir) {
                if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##dir_new_file", .{i18n.tr("new_file")}) catch i18n.tr("new_file"))) {
                    self.startAction(.new_file, node.path);
                }
                if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##dir_new_folder", .{i18n.tr("new_folder")}) catch i18n.tr("new_folder"))) {
                    self.startAction(.new_folder, node.path);
                }
                c.ImGui_Separator();
                if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##dir_expand", .{i18n.tr("expand_all")}) catch i18n.tr("expand_all"))) {
                    self.expandAll(node);
                }
                if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##dir_collapse", .{i18n.tr("collapse")}) catch i18n.tr("collapse"))) node.expanded = false;
            } else {
                if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##file_open", .{i18n.tr("open_file")}) catch i18n.tr("open_file"))) {
                    self.setSelectedPath(node.path);
                }
                c.ImGui_Separator();
                if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##file_new", .{i18n.tr("new_file")}) catch i18n.tr("new_file"))) {
                    // Parent directory of this file
                    const parent = std.fs.path.dirname(node.path) orelse node.path;
                    self.startAction(.new_file, parent);
                }
                if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##file_new_folder", .{i18n.tr("new_folder")}) catch i18n.tr("new_folder"))) {
                    const parent = std.fs.path.dirname(node.path) orelse node.path;
                    self.startAction(.new_folder, parent);
                }
            }
            c.ImGui_Separator();
            if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##ctx_delete", .{i18n.tr("delete")}) catch i18n.tr("delete"))) {
                self.requestDelete(node.path);
            }
            if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##ctx_copy_path", .{i18n.tr("copy_path")}) catch i18n.tr("copy_path"))) {
                var tmp: [512]u8 = undefined;
                const len = @min(node.path.len, tmp.len - 1);
                @memcpy(tmp[0..len], node.path[0..len]);
                tmp[len] = 0;
                c.ImGui_SetClipboardText(tmp[0..].ptr);
            }
            c.ImGui_Separator();
            if (c.ImGui_Selectable(std.fmt.bufPrintZ(&mlb, "{s}##ctx_refresh", .{i18n.tr("refresh")}) catch i18n.tr("refresh"))) {
                self.refresh() catch {};
            }
            c.ImGui_EndPopup();
        }

        // Click handling
        if (clicked) {
            if (node.is_dir) {
                node.expanded = !node.expanded;
                if (node.expanded and !node.children_loaded) {
                    node.loadChildren(self.allocator, self.io);
                }
            } else {
                self.setSelectedPath(node.path);
            }
        }

        // Recurse into expanded directories
        if (node.is_dir and node.expanded and node.children_loaded) {
            for (node.children.items) |child| {
                self.renderNode(child, depth + 1);
            }
        }
    }
};

fn iconFile(lang: Language) []const u8 {
    return switch (lang) {
        .Markdown => icons.file_text,
        .Unknown => icons.file,
        else => icons.file_code,
    };
}

test "TreeNode create and destroy" {
    const allocator = std.testing.allocator;
    const node = try TreeNode.create(allocator, "test.txt", "/path/to/test.txt", false);
    defer node.destroy(allocator);
    try std.testing.expectEqualStrings("test.txt", node.name);
    try std.testing.expectEqualStrings("/path/to/test.txt", node.path);
    try std.testing.expect(!node.is_dir);
    try std.testing.expect(!node.expanded);
    try std.testing.expect(!node.children_loaded);
}

test "TreeNode create directory" {
    const allocator = std.testing.allocator;
    const node = try TreeNode.create(allocator, "src", "/proj/src", true);
    defer node.destroy(allocator);
    try std.testing.expect(node.is_dir);
    try std.testing.expectEqual(Language.Unknown, node.language);
}

test "FileTreeManager setSelectedPath and getSelectedPath" {
    var ft = FileTreeManager.init(std.testing.allocator, undefined);
    defer ft.deinit();
    try std.testing.expect(ft.getSelectedPath() == null);
    ft.setSelectedPath("src/main.zig");
    try std.testing.expect(ft.getSelectedPath() != null);
    try std.testing.expectEqualStrings("src/main.zig", ft.getSelectedPath().?);
}

test "FileTreeManager setSelectedPath replaces old" {
    var ft = FileTreeManager.init(std.testing.allocator, undefined);
    defer ft.deinit();
    ft.setSelectedPath("a.txt");
    ft.setSelectedPath("b.txt");
    try std.testing.expectEqualStrings("b.txt", ft.getSelectedPath().?);
}
