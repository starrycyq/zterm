const std = @import("std");
const c = @import("../c.zig").c;
const theme = @import("theme.zig");
const fonts = @import("fonts.zig");
const icons = @import("icons.zig");
const i18n = @import("../core/i18n.zig");

/// Menu actions interface — breaks circular dependency between menu_bar and app
pub const MenuActions = struct {
    ptr: *anyopaque,
    refreshFileTreeFn: *const fn (*anyopaque) void,
    clearConversationFn: *const fn (*anyopaque) void,
    exitFn: *const fn (*anyopaque) void,
    openProjectFn: *const fn (*anyopaque) void,
    showStyleEditor: *const fn (*anyopaque) *bool,
    showLayoutPanel: *const fn (*anyopaque) *bool,
    showAboutFn: *const fn (*anyopaque) *bool,
    showSettingsFn: *const fn (*anyopaque) *bool,
    saveSessionFn: *const fn (*anyopaque) void,
    loadSessionFn: *const fn (*anyopaque) void,

    pub fn refreshFileTree(self: MenuActions) void {
        self.refreshFileTreeFn(self.ptr);
    }
    pub fn clearConversation(self: MenuActions) void {
        self.clearConversationFn(self.ptr);
    }
    pub fn exit(self: MenuActions) void {
        self.exitFn(self.ptr);
    }
    pub fn openProject(self: MenuActions) void {
        self.openProjectFn(self.ptr);
    }
    pub fn getShowStyleEditor(self: MenuActions) *bool {
        return self.showStyleEditor(self.ptr);
    }
    pub fn getShowLayoutPanel(self: MenuActions) *bool {
        return self.showLayoutPanel(self.ptr);
    }
    pub fn getShowAbout(self: MenuActions) *bool {
        return self.showAboutFn(self.ptr);
    }
    pub fn getShowSettings(self: MenuActions) *bool {
        return self.showSettingsFn(self.ptr);
    }
    pub fn saveSession(self: MenuActions) void {
        self.saveSessionFn(self.ptr);
    }
    pub fn loadSession(self: MenuActions) void {
        self.loadSessionFn(self.ptr);
    }
};

pub const MenuBar = struct {
    actions: MenuActions,

    pub fn init(actions: MenuActions) MenuBar {
        return .{
            .actions = actions,
        };
    }

    pub fn render(self: *MenuBar) void {
        // Compact item spacing for the toolbar row
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_ItemSpacing, .{ .x = 5, .y = 4 });
        defer c.ImGui_PopStyleVar();

        if (c.ImGui_BeginMenuBar()) {
            self.renderLogo();
            self.renderMenus();
            c.ImGui_EndMenuBar();
        }
    }

    /// Brand logo: per design spec — a blue rounded-square badge with a white
    /// bold "Z", followed by the "ZTerm" wordmark. This replaces the earlier
    /// terminal glyph (>_ ) which did not match the design.
    fn renderLogo(self: *MenuBar) void {
        _ = self;

        // Blue badge button with white "Z". ButtonEx with an explicit square
        // size keeps the badge close to the design's 24x24 rounded square.
        fonts.pushFontTitle();
        theme.pushColor(c.ImGuiCol_Button, theme.CT.accent());
        theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.accent_hover());
        theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.accent_active());
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_inverse());
        theme.pushColor(c.ImGuiCol_Border, theme.CT.accent().withAlpha(0));
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameRounding, 6.0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameBorderSize, 0);
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, c.ImVec2{ .x = 0, .y = 0 });
        _ = c.ImGui_ButtonEx("Z", c.ImVec2{ .x = 24.0 * fonts.g_dpi_scale, .y = 24.0 * fonts.g_dpi_scale });
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        fonts.popFont();

        c.ImGui_SameLineEx(0, 8);

        // "ZTerm" wordmark in primary ink
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
        c.ImGui_TextUnformatted("ZTerm");
        c.ImGui_PopStyleColor();

        // Subtle separator
        c.ImGui_SameLineEx(0, 14);
        theme.pushColor(c.ImGuiCol_Text, theme.CT.border_strong());
        c.ImGui_TextUnformatted("|");
        c.ImGui_PopStyleColor();
        c.ImGui_SameLineEx(0, 14);
    }

    fn renderFileMenu(self: *MenuBar) void {
        if (c.ImGui_BeginMenu(i18n.tr("file"))) {
            if (c.ImGui_MenuItem(i18n.tr("open_project"))) self.actions.openProject();
            if (c.ImGui_MenuItem(i18n.tr("refresh_tree"))) self.actions.refreshFileTree();
            c.ImGui_Separator();
            if (c.ImGui_MenuItem(i18n.tr("save_session"))) self.actions.saveSession();
            if (c.ImGui_MenuItem(i18n.tr("load_session"))) self.actions.loadSession();
            c.ImGui_Separator();
            if (c.ImGui_MenuItem(i18n.tr("exit"))) self.actions.exit();
            c.ImGui_EndMenu();
        }
    }

    fn renderAIMenu(self: *MenuBar) void {
        if (c.ImGui_BeginMenu(i18n.tr("ai_menu"))) {
            if (c.ImGui_MenuItem(i18n.tr("clear_conversation"))) self.actions.clearConversation();
            c.ImGui_EndMenu();
        }
    }

    fn renderHelpMenu(self: *MenuBar) void {
        if (c.ImGui_BeginMenu(i18n.tr("help"))) {
            // Language toggle: translated label, stable ID via ## so item
            // state survives language switches.
            var lang_buf: [64]u8 = undefined;
            if (c.ImGui_MenuItem(std.fmt.bufPrintZ(&lang_buf, "{s}##lang_toggle", .{i18n.tr("lang_ui")}) catch "##lang_toggle")) i18n.toggleLang();
            if (c.ImGui_MenuItem(i18n.tr("about"))) self.actions.getShowAbout().* = true;
            if (c.ImGui_MenuItem(i18n.tr("style_editor"))) self.actions.getShowStyleEditor().* = true;
            if (c.ImGui_MenuItem(i18n.tr("layout_editor"))) self.actions.getShowLayoutPanel().* = true;
            c.ImGui_EndMenu();
        }
    }

    /// Dropdown menus
    fn renderMenus(self: *MenuBar) void {
        self.renderFileMenu();
        self.renderAIMenu();
        self.renderHelpMenu();

        // API KEY — direct menu, clicking opens settings
        if (c.ImGui_BeginMenu(i18n.tr("settings"))) {
            if (c.ImGui_MenuItem(i18n.tr("settings_btn"))) self.actions.getShowSettings().* = true;
            c.ImGui_EndMenu();
        }
    }

    /// Flat, borderless icon button with tooltip
    fn renderIconButton(self: *MenuBar, icon: [:0]const u8, tooltip: [:0]const u8) bool {
        _ = self;

        theme.pushColor(c.ImGuiCol_Button, theme.ImVec4.hex(0x000000).withAlpha(0));
        theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.bg_hover());
        theme.pushColor(c.ImGuiCol_ButtonActive, theme.CT.bg_tertiary());
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
        theme.pushColor(c.ImGuiCol_Border, theme.ImVec4.hex(0x000000).withAlpha(0));
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_FrameBorderSize, 0);
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, .{ .x = 6, .y = 4 });

        const clicked = c.ImGui_ButtonEx(icon.ptr, .{ .x = 0, .y = 0 });

        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();
        c.ImGui_PopStyleColor();

        if (c.ImGui_IsItemHovered(c.ImGuiHoveredFlags_DelayShort)) {
            _ = c.ImGui_BeginTooltip();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            c.ImGui_TextUnformatted(tooltip);
            c.ImGui_PopStyleColor();
            c.ImGui_EndTooltip();
        }

        return clicked;
    }
};

test "MenuActions calls correct function pointers" {
    var called_refresh = false;
    var called_exit = false;

    const TestCtx = struct {
        refresh_called: *bool,
        exit_called: *bool,
    };
    var ctx = TestCtx{ .refresh_called = &called_refresh, .exit_called = &called_exit };

    const actions = MenuActions{
        .ptr = @ptrCast(&ctx),
        .refreshFileTreeFn = struct {
            fn call(ptr: *anyopaque) void {
                const c2: *TestCtx = @ptrCast(@alignCast(ptr));
                c2.refresh_called.* = true;
            }
        }.call,
        .clearConversationFn = struct {
            fn call(_: *anyopaque) void {}
        }.call,
        .exitFn = struct {
            fn call(ptr: *anyopaque) void {
                const c2: *TestCtx = @ptrCast(@alignCast(ptr));
                c2.exit_called.* = true;
            }
        }.call,
        .openProjectFn = struct {
            fn call(_: *anyopaque) void {}
        }.call,
        .showStyleEditor = struct {
            fn call(_: *anyopaque) *bool {
                @panic("unused");
            }
        }.call,
        .showLayoutPanel = struct {
            fn call(_: *anyopaque) *bool {
                @panic("unused");
            }
        }.call,
        .showAboutFn = struct {
            fn call(_: *anyopaque) *bool {
                @panic("unused");
            }
        }.call,
        .showSettingsFn = struct {
            fn call(_: *anyopaque) *bool {
                @panic("unused");
            }
        }.call,
        .saveSessionFn = struct {
            fn call(_: *anyopaque) void {}
        }.call,
        .loadSessionFn = struct {
            fn call(_: *anyopaque) void {}
        }.call,
    };

    try std.testing.expect(!called_refresh);
    actions.refreshFileTree();
    try std.testing.expect(called_refresh);

    try std.testing.expect(!called_exit);
    actions.exit();
    try std.testing.expect(called_exit);
}
