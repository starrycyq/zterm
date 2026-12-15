const c = @import("../c.zig").c;

/// Refined Light Theme - soft, modern, with depth and hierarchy
pub const Theme = struct {
    // ===== Backgrounds — clear 3-tier hierarchy (canvas → card → recessed) =====
    pub const bg_primary = ImVec4.hex(0xFFFFFF); // Panels (Explorer/Editor) — pure white card
    pub const bg_secondary = ImVec4.hex(0xFAFAFA); // Chat panel — near-white recessed
    pub const bg_outer = ImVec4.hex(0xE8E8EC); // DockSpace / between panels — canvas
    pub const bg_tertiary = ImVec4.hex(0xF0F0F2); // Active / pressed items
    pub const bg_hover = ImVec4.hex(0xF4F4F5); // Hover state
    pub const bg_selected = ImVec4.hex(0xDBEAFE); // Brand-tinted selection highlight (stronger)

    // ===== Surfaces =====
    pub const surface = ImVec4.hex(0xFFFFFF); // Cards / input fields
    pub const surface_hover = ImVec4.hex(0xF4F4F5);
    pub const surface_active = ImVec4.hex(0xE9E9EC);

    // ===== Borders — soft, refined =====
    pub const border = ImVec4.hex(0xE4E4E7); // Panel/separator border — soft
    pub const border_light = ImVec4.hex(0xE4E4E7);
    pub const border_strong = ImVec4.hex(0xD4D4D8); // Stronger separator
    pub const border_focus = ImVec4.hex(0x2563EB); // Focus ring — brand blue

    // ===== Text — strong ink for readability on white =====
    pub const text_primary = ImVec4.hex(0x18181B); // Primary ink — near-black
    pub const text_secondary = ImVec4.hex(0x27272A); // Secondary text — deepened for contrast
    pub const text_muted = ImVec4.hex(0x52525B); // Tertiary / placeholder — deepened
    pub const text_disabled = ImVec4.hex(0xA1A1AA); // Disabled / faint
    pub const text_inverse = ImVec4.hex(0xFFFFFF); // White on accent

    // ===== Accent — single brand hue =====
    pub const accent = ImVec4.hex(0x2563EB); // Brand blue
    pub const accent_hover = ImVec4.hex(0x3B82F6);
    pub const accent_active = ImVec4.hex(0x1D4ED8);
    pub const accent_light = ImVec4.hex(0xEFF6FF); // Tinted bg for selection

    // ===== Semantic =====
    pub const success = ImVec4.hex(0x16A34A); // Green
    pub const success_bg = ImVec4.hex(0xF0FDF4);
    pub const warning = ImVec4.hex(0xCA8A04); // Amber
    pub const warning_bg = ImVec4.hex(0xFEFCE8);
    pub const err = ImVec4.hex(0xDC2626); // Red — clear error signal
    pub const err_bg = ImVec4.hex(0xFEF2F2); // Light red bg
    pub const info = ImVec4.hex(0x2563EB);
    pub const info_bg = ImVec4.hex(0xEFF6FF);

    // ===== Aliases =====
    pub const background = bg_primary;
    pub const background_secondary = bg_secondary;
    pub const background_tertiary = bg_tertiary;
    pub const surface_normal = surface;
    pub const surface_hover_color = surface_hover;
    pub const text = text_primary;
    pub const text_secondary_color = text_secondary;
    pub const danger = err;

    // ===== Language =====
    pub const lang_python = ImVec4.hex(0x2B6CB0); // Python blue (was 3776AB)
    pub const lang_zig = ImVec4.hex(0xE8920A); // Zig orange (was F7A41D)
    pub const lang_javascript = ImVec4.hex(0x9A8800); // JS yellow (was B8A100)
    pub const lang_typescript = ImVec4.hex(0x2563EB); // TS blue (was 3178C6)
    pub const lang_go = ImVec4.hex(0x0097A7); // Go cyan (was 00ADD8)
    pub const lang_rust = ImVec4.hex(0xC76A4A); // Rust (was DEA584)
    pub const lang_markdown = ImVec4.hex(0x3B82F6); // Markdown (was 569CD6)

    // ===== Font Sizes (layered) =====
    pub const font_size_tiny: f32 = 13.0;
    pub const font_size_small: f32 = 14.0;
    pub const font_size_normal: f32 = 16.0;
    pub const font_size_medium: f32 = 17.0;
    pub const font_size_large: f32 = 18.0;
    pub const font_size_xlarge: f32 = 22.0;

    // ===== Spacing =====
    pub const spacing_xs: f32 = 5.0;
    pub const spacing_sm: f32 = 8.0;
    pub const spacing_md: f32 = 10.0;
    pub const spacing_lg: f32 = 14.0;
    pub const spacing_xl: f32 = 18.0;

    // ===== Rounding — 2 tiers + pill =====
    pub const radius_sm: f32 = 4.0;
    pub const radius_md: f32 = 6.0;
    pub const radius_lg: f32 = 8.0;

    pub fn apply() void {
        const style_ptr = c.ImGui_GetStyle();
        const style: *c.ImGuiStyle = @ptrCast(style_ptr);

        // === Spacing — airy for 16px base font, breathing room between rows ===
        style.WindowPadding = .{ .x = 14, .y = 12 };
        style.FramePadding = .{ .x = 10, .y = 6 };
        style.ItemSpacing = .{ .x = 12, .y = 8 };
        style.ItemInnerSpacing = .{ .x = 8, .y = 6 };
        style.TouchExtraPadding = .{ .x = 2, .y = 2 };
        style.IndentSpacing = 18.0;
        style.ScrollbarSize = 11.0;
        style.GrabMinSize = 10.0;

        // === Borders — thin, visible to separate panels ===
        style.WindowBorderSize = 1.0;
        style.ChildBorderSize = 1.0;
        style.PopupBorderSize = 1.0;
        style.FrameBorderSize = 1.0;
        style.TabBorderSize = 0.0;

        // === Rounding ===
        style.WindowRounding = radius_lg;
        style.ChildRounding = radius_md;
        style.FrameRounding = radius_sm;
        style.PopupRounding = radius_md;
        style.ScrollbarRounding = radius_lg;
        style.GrabRounding = radius_sm;
        style.TabRounding = radius_md;
        // Overline thickness for active tab. Default 1.0 is too thin under high
        // DPI and looks invisible — 2.0 gives a clear VSCode-style blue underline.
        style.TabBarOverlineSize = 2.0;

        // === Window backgrounds - 3-tier gray ===
        style.Colors[@intCast(c.ImGuiCol_WindowBg)] = bg_outer.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_ChildBg)] = ImVec4.hex(0x000000).withAlpha(0).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_PopupBg)] = ImVec4.hex(0xFFFFFF).withAlpha(0.97).toImVec4();

        // === Borders ===
        style.Colors[@intCast(c.ImGuiCol_Border)] = border.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_BorderShadow)] = .{ .x = 0, .y = 0, .z = 0, .w = 0.05 };

        // === Text ===
        style.Colors[@intCast(c.ImGuiCol_Text)] = text_primary.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TextDisabled)] = text_disabled.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_InputTextCursor)] = text_primary.toImVec4(); // InputText caret

        // === Title bar ===
        style.Colors[@intCast(c.ImGuiCol_TitleBg)] = bg_secondary.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TitleBgActive)] = bg_primary.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TitleBgCollapsed)] = bg_secondary.toImVec4();

        // === Menubar ===
        style.Colors[@intCast(c.ImGuiCol_MenuBarBg)] = surface.toImVec4();

        // === Buttons - soft style with border ===
        style.Colors[@intCast(c.ImGuiCol_Button)] = surface.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_ButtonHovered)] = accent_light.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_ButtonActive)] = accent.withAlpha(0.3).toImVec4();

        // === Frame / Input - white with subtle border ===
        style.Colors[@intCast(c.ImGuiCol_FrameBg)] = surface.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_FrameBgHovered)] = surface_hover.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_FrameBgActive)] = accent_light.toImVec4();

        // === Scrollbar - thin and subtle ===
        style.Colors[@intCast(c.ImGuiCol_ScrollbarBg)] = ImVec4.hex(0x000000).withAlpha(0).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_ScrollbarGrab)] = ImVec4.hex(0xD4D4D8).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_ScrollbarGrabHovered)] = ImVec4.hex(0xA1A1AA).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_ScrollbarGrabActive)] = ImVec4.hex(0x71717A).toImVec4();

        // === Checkmark ===
        style.Colors[@intCast(c.ImGuiCol_CheckMark)] = accent.toImVec4();

        // === Slider ===
        style.Colors[@intCast(c.ImGuiCol_SliderGrab)] = ImVec4.hex(0xD4D4D8).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_SliderGrabActive)] = accent.toImVec4();

        // === Text selection ===
        style.Colors[@intCast(c.ImGuiCol_TextSelectedBg)] = accent_light.toImVec4();

        // === Navigation ===
        style.Colors[@intCast(c.ImGuiCol_NavHighlight)] = accent.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_NavWindowingHighlight)] = text_secondary.withAlpha(0.7).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_NavWindowingDimBg)] = .{ .x = 0, .y = 0, .z = 0, .w = 0.2 };

        // === Separator ===
        style.Colors[@intCast(c.ImGuiCol_Separator)] = border_light.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_SeparatorHovered)] = border.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_SeparatorActive)] = accent.toImVec4();

        // === Tab - VSCode-style: active tab white with brand-blue bottom overline,
        // inactive tabs muted. TabSelectedOverline is the 2px blue underline that
        // marks the active tab — without it the active tab looks identical to
        // hover, which is why the "blue highlight" wasn't visible before.
        style.Colors[@intCast(c.ImGuiCol_Tab)] = bg_tertiary.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TabHovered)] = surface.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TabActive)] = surface.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TabSelectedOverline)] = accent.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TabUnfocused)] = bg_secondary.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TabUnfocusedActive)] = bg_hover.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TabDimmedSelectedOverline)] = accent.toImVec4();

        // === Docking ===
        style.Colors[@intCast(c.ImGuiCol_DockingPreview)] = accent.withAlpha(0.7).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_DockingEmptyBg)] = bg_outer.toImVec4();

        // === Table ===
        style.Colors[@intCast(c.ImGuiCol_TableHeaderBg)] = bg_tertiary.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TableBorderStrong)] = border.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TableBorderLight)] = border_light.toImVec4();
        style.Colors[@intCast(c.ImGuiCol_TableRowBg)] = .{ .x = 0, .y = 0, .z = 0, .w = 0 };
        style.Colors[@intCast(c.ImGuiCol_TableRowBgAlt)] = .{ .x = 0, .y = 0, .z = 0, .w = 0.02 };

        // === Drag & drop ===
        style.Colors[@intCast(c.ImGuiCol_DragDropTarget)] = accent.toImVec4();

        // === Header (Selectable / CollapsingHeader) - clear hover & selection for tree items ===
        style.Colors[@intCast(c.ImGuiCol_Header)] = ImVec4.hex(0x000000).withAlpha(0).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_HeaderHovered)] = ImVec4.hex(0xF4F4F5).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_HeaderActive)] = ImVec4.hex(0xE4E4E7).toImVec4();

        // === Resize grip ===
        style.Colors[@intCast(c.ImGuiCol_ResizeGrip)] = ImVec4.hex(0x000000).withAlpha(0).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_ResizeGripHovered)] = accent.withAlpha(0.4).toImVec4();
        style.Colors[@intCast(c.ImGuiCol_ResizeGripActive)] = accent.toImVec4();
    }
};

pub const ImVec4 = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32,

    pub fn hex(rgb: u32) ImVec4 {
        return .{
            .r = @as(f32, @floatFromInt((rgb >> 16) & 0xFF)) / 255.0,
            .g = @as(f32, @floatFromInt((rgb >> 8) & 0xFF)) / 255.0,
            .b = @as(f32, @floatFromInt(rgb & 0xFF)) / 255.0,
            .a = 1.0,
        };
    }

    pub fn toImVec4(self: ImVec4) c.ImVec4 {
        return .{
            .x = self.r,
            .y = self.g,
            .z = self.b,
            .w = self.a,
        };
    }

    pub fn withAlpha(self: ImVec4, alpha: f32) ImVec4 {
        return .{
            .r = self.r,
            .g = self.g,
            .b = self.b,
            .a = alpha,
        };
    }
};

pub fn getLanguageColor(lang: @import("../domain/language.zig").Language) ImVec4 {
    if (current_theme == .dark) {
        return switch (lang) {
            .Python => DarkTheme.lang_python,
            .Zig => DarkTheme.lang_zig,
            .JavaScript => DarkTheme.lang_javascript,
            .TypeScript => DarkTheme.lang_typescript,
            .Go => DarkTheme.lang_go,
            .Rust => DarkTheme.lang_rust,
            .C => DarkTheme.lang_python,
            .Cpp => DarkTheme.lang_typescript,
            .Java => DarkTheme.lang_rust,
            .Ruby => DarkTheme.lang_rust,
            .Shell => DarkTheme.lang_go,
            .HTML => DarkTheme.lang_markdown,
            .CSS => DarkTheme.lang_typescript,
            .JSON => DarkTheme.lang_javascript,
            .Markdown => DarkTheme.lang_markdown,
            .PlainText => DarkTheme.text_muted,
            .Unknown => DarkTheme.text_disabled,
        };
    }
    return switch (lang) {
        .Python => Theme.lang_python,
        .Zig => Theme.lang_zig,
        .JavaScript => Theme.lang_javascript,
        .TypeScript => Theme.lang_typescript,
        .Go => Theme.lang_go,
        .Rust => Theme.lang_rust,
        .C => Theme.lang_python,
        .Cpp => Theme.lang_typescript,
        .Java => Theme.lang_rust,
        .Ruby => Theme.lang_rust,
        .Shell => Theme.lang_go,
        .HTML => Theme.lang_markdown,
        .CSS => Theme.lang_typescript,
        .JSON => Theme.lang_javascript,
        .Markdown => Theme.lang_markdown,
        .PlainText => Theme.text_muted,
        .Unknown => Theme.text_disabled,
    };
}

/// Convert theme ImVec4 to cimgui ImVec4 — unified helper for all UI modules
pub fn tc(color: ImVec4) c.ImVec4 {
    return .{ .x = color.r, .y = color.g, .z = color.b, .w = color.a };
}

/// Convert theme ImVec4 to ImU32 (IM_COL32 = ABGR byte layout).
/// Manual conversion to avoid ImVec4-by-value ABI issues on Windows MSVC
/// (structs > 8 bytes are passed by hidden pointer; Zig @cImport may mismatch).
fn toByte(v: f32) u32 {
    const clamped = if (v < 0.0) 0.0 else if (v > 255.0) 255.0 else v;
    return @intFromFloat(clamped + 0.5);
}

/// Pack theme.ImVec4 → ImU32 (safe, no ImVec4-by-value C call).
pub fn col32(color: ImVec4) c.ImU32 {
    const r = toByte(color.r * 255.0);
    const g = toByte(color.g * 255.0);
    const b = toByte(color.b * 255.0);
    const a = toByte(color.a * 255.0);
    return (a << 24) | (b << 16) | (g << 8) | r;
}

/// Pack c.ImVec4 → ImU32 (for inline c.ImVec4{...} literals).
pub fn col32C(color: c.ImVec4) c.ImU32 {
    const r = toByte(color.x * 255.0);
    const g = toByte(color.y * 255.0);
    const b = toByte(color.z * 255.0);
    const a = toByte(color.w * 255.0);
    return (a << 24) | (b << 16) | (g << 8) | r;
}

/// Push style color using ImU32 variant (avoids ImVec4-by-value ABI issues).
pub fn pushColor(idx: c.ImGuiCol, color: ImVec4) void {
    c.ImGui_PushStyleColor(idx, col32(color));
}

/// Push style color from c.ImVec4 literal using ImU32 variant.
pub fn pushColorC(idx: c.ImGuiCol, color: c.ImVec4) void {
    c.ImGui_PushStyleColor(idx, col32C(color));
}

/// Theme type enum for light/dark switching
pub const ThemeType = enum { light, dark };

/// Current active theme type
var current_theme: ThemeType = .light;

/// Dark theme colors
pub const DarkTheme = struct {
    pub const bg_primary = ImVec4.hex(0x1E1E2E);
    pub const bg_secondary = ImVec4.hex(0x181825);
    pub const bg_tertiary = ImVec4.hex(0x11111B);
    pub const bg_outer = ImVec4.hex(0x0D0D16);
    pub const bg_hover = ImVec4.hex(0x313244);
    pub const surface = ImVec4.hex(0x313244);
    pub const accent = ImVec4.hex(0x89B4FA);
    pub const accent_light = ImVec4.hex(0x89B4FA).withAlpha(0.15);
    pub const border = ImVec4.hex(0x45475A);
    pub const border_light = ImVec4.hex(0x313244);
    pub const text_primary = ImVec4.hex(0xCDD6F4);
    pub const text_secondary = ImVec4.hex(0xA6ADC8);
    pub const text_muted = ImVec4.hex(0x6C7086);
    pub const text_disabled = ImVec4.hex(0x585B70);
    pub const lang_python = ImVec4.hex(0xA6E3A1);
    pub const lang_zig = ImVec4.hex(0xF9E2AF);
    pub const lang_javascript = ImVec4.hex(0xFAB387);
    pub const lang_typescript = ImVec4.hex(0x89B4FA);
    pub const lang_go = ImVec4.hex(0x94E2D5);
    pub const lang_rust = ImVec4.hex(0xF38BA8);
    pub const lang_markdown = ImVec4.hex(0xCBA6F7);
};

/// Apply the current theme to ImGui style
pub fn applyTheme() void {
    const style = c.ImGui_GetStyle();

    if (current_theme == .dark) {
        applyDarkTheme(style);
    } else {
        Theme.apply();
    }
}

fn applyDarkTheme(style: *c.ImGuiStyle) void {
    const radius_sm = @as(f32, 3.0);
    const radius_md = @as(f32, 5.0);
    const radius_lg = @as(f32, 8.0);

    style.WindowPadding = .{ .x = 8, .y = 8 };
    style.FramePadding = .{ .x = 8, .y = 4 };
    style.CellPadding = .{ .x = 4, .y = 2 };
    style.ItemSpacing = .{ .x = 8, .y = 4 };
    style.ItemInnerSpacing = .{ .x = 4, .y = 4 };
    style.IndentSpacing = 21.0;
    style.ScrollbarSize = 6.0;
    style.GrabMinSize = 8.0;

    style.WindowBorderSize = 0.0;
    style.ChildBorderSize = 1.0;
    style.PopupBorderSize = 1.0;
    style.FrameBorderSize = 1.0;
    style.TabBorderSize = 0.0;

    style.WindowRounding = radius_lg;
    style.ChildRounding = radius_md;
    style.FrameRounding = radius_sm;
    style.PopupRounding = radius_md;
    style.ScrollbarRounding = radius_lg;
    style.GrabRounding = radius_sm;
    style.TabRounding = radius_md;

    style.Colors[@intCast(c.ImGuiCol_WindowBg)] = DarkTheme.bg_outer.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_ChildBg)] = ImVec4.hex(0x000000).withAlpha(0).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_PopupBg)] = ImVec4.hex(0x1E1E2E).withAlpha(0.97).toImVec4();

    style.Colors[@intCast(c.ImGuiCol_Border)] = DarkTheme.border.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_BorderShadow)] = .{ .x = 0, .y = 0, .z = 0, .w = 0.3 };

    style.Colors[@intCast(c.ImGuiCol_Text)] = DarkTheme.text_primary.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TextDisabled)] = DarkTheme.text_disabled.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_InputTextCursor)] = DarkTheme.text_primary.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_TitleBg)] = DarkTheme.bg_secondary.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TitleBgActive)] = DarkTheme.bg_primary.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TitleBgCollapsed)] = DarkTheme.bg_secondary.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_MenuBarBg)] = DarkTheme.surface.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_Button)] = DarkTheme.surface.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_ButtonHovered)] = DarkTheme.accent_light.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_ButtonActive)] = DarkTheme.accent.withAlpha(0.3).toImVec4();

    style.Colors[@intCast(c.ImGuiCol_FrameBg)] = DarkTheme.surface.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_FrameBgHovered)] = DarkTheme.bg_hover.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_FrameBgActive)] = DarkTheme.accent_light.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_ScrollbarBg)] = ImVec4.hex(0x000000).withAlpha(0).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_ScrollbarGrab)] = ImVec4.hex(0x45475A).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_ScrollbarGrabHovered)] = ImVec4.hex(0x585B70).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_ScrollbarGrabActive)] = ImVec4.hex(0x6C7086).toImVec4();

    style.Colors[@intCast(c.ImGuiCol_CheckMark)] = DarkTheme.accent.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_SliderGrab)] = ImVec4.hex(0x585B70).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_SliderGrabActive)] = DarkTheme.accent.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_TextSelectedBg)] = DarkTheme.accent_light.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_NavHighlight)] = DarkTheme.accent.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_NavWindowingHighlight)] = ImVec4.hex(0xCDD6F4).withAlpha(0.7).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_NavWindowingDimBg)] = .{ .x = 0, .y = 0, .z = 0, .w = 0.4 };

    style.Colors[@intCast(c.ImGuiCol_Separator)] = DarkTheme.border_light.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_SeparatorHovered)] = DarkTheme.border.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_SeparatorActive)] = DarkTheme.accent.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_Tab)] = DarkTheme.bg_tertiary.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TabHovered)] = DarkTheme.surface.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TabActive)] = DarkTheme.surface.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TabUnfocused)] = DarkTheme.bg_secondary.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TabUnfocusedActive)] = DarkTheme.bg_hover.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_DockingPreview)] = DarkTheme.accent.withAlpha(0.7).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_DockingEmptyBg)] = DarkTheme.bg_outer.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_TableHeaderBg)] = DarkTheme.bg_tertiary.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TableBorderStrong)] = DarkTheme.border.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TableBorderLight)] = DarkTheme.border_light.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_TableRowBg)] = .{ .x = 0, .y = 0, .z = 0, .w = 0 };
    style.Colors[@intCast(c.ImGuiCol_TableRowBgAlt)] = .{ .x = 1, .y = 1, .z = 1, .w = 0.03 };

    style.Colors[@intCast(c.ImGuiCol_DragDropTarget)] = DarkTheme.accent.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_Header)] = ImVec4.hex(0x000000).withAlpha(0).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_HeaderHovered)] = DarkTheme.bg_hover.toImVec4();
    style.Colors[@intCast(c.ImGuiCol_HeaderActive)] = DarkTheme.surface.toImVec4();

    style.Colors[@intCast(c.ImGuiCol_ResizeGrip)] = ImVec4.hex(0x000000).withAlpha(0).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_ResizeGripHovered)] = DarkTheme.accent.withAlpha(0.4).toImVec4();
    style.Colors[@intCast(c.ImGuiCol_ResizeGripActive)] = DarkTheme.accent.toImVec4();
}

/// Switch between light and dark themes
pub fn setTheme(theme_type: ThemeType) void {
    current_theme = theme_type;
}

/// Get current theme type
pub fn getThemeType() ThemeType {
    return current_theme;
}

/// Current Theme colors - returns the right color based on active theme
pub const CT = struct {
    pub fn bg_primary() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_primary else Theme.bg_primary; }
    pub fn bg_secondary() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_secondary else Theme.bg_secondary; }
    pub fn bg_outer() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_outer else Theme.bg_outer; }
    pub fn bg_tertiary() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_tertiary else Theme.bg_tertiary; }
    pub fn bg_hover() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_hover else Theme.bg_hover; }
    pub fn bg_selected() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_hover else Theme.bg_selected; }
    pub fn surface() ImVec4 { return if (current_theme == .dark) DarkTheme.surface else Theme.surface; }
    pub fn surface_hover() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_hover else Theme.surface_hover; }
    pub fn surface_active() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_tertiary else Theme.surface_active; }
    pub fn border() ImVec4 { return if (current_theme == .dark) DarkTheme.border else Theme.border; }
    pub fn border_light() ImVec4 { return if (current_theme == .dark) DarkTheme.border_light else Theme.border_light; }
    pub fn border_strong() ImVec4 { return if (current_theme == .dark) DarkTheme.border else Theme.border_strong; }
    pub fn border_focus() ImVec4 { return if (current_theme == .dark) DarkTheme.accent else Theme.border_focus; }
    pub fn text_primary() ImVec4 { return if (current_theme == .dark) DarkTheme.text_primary else Theme.text_primary; }
    pub fn text_secondary() ImVec4 { return if (current_theme == .dark) DarkTheme.text_secondary else Theme.text_secondary; }
    pub fn text_muted() ImVec4 { return if (current_theme == .dark) DarkTheme.text_muted else Theme.text_muted; }
    pub fn text_disabled() ImVec4 { return if (current_theme == .dark) DarkTheme.text_disabled else Theme.text_disabled; }
    pub fn text_inverse() ImVec4 { return if (current_theme == .dark) DarkTheme.bg_primary else Theme.text_inverse; }
    pub fn accent() ImVec4 { return if (current_theme == .dark) DarkTheme.accent else Theme.accent; }
    pub fn accent_hover() ImVec4 { return if (current_theme == .dark) DarkTheme.accent_light else Theme.accent_hover; }
    pub fn accent_active() ImVec4 { return if (current_theme == .dark) DarkTheme.accent else Theme.accent_active; }
    pub fn accent_light() ImVec4 { return if (current_theme == .dark) DarkTheme.accent_light else Theme.accent_light; }
    pub fn success() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_python else Theme.success; }
    pub fn success_bg() ImVec4 { return if (current_theme == .dark) DarkTheme.accent_light else Theme.success_bg; }
    pub fn warning() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_zig else Theme.warning; }
    pub fn warning_bg() ImVec4 { return if (current_theme == .dark) DarkTheme.accent_light else Theme.warning_bg; }
    pub fn err() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_rust else Theme.err; }
    pub fn err_bg() ImVec4 { return if (current_theme == .dark) DarkTheme.accent_light else Theme.err_bg; }
    pub fn info() ImVec4 { return if (current_theme == .dark) DarkTheme.accent else Theme.info; }
    pub fn info_bg() ImVec4 { return if (current_theme == .dark) DarkTheme.accent_light else Theme.info_bg; }
    pub fn background() ImVec4 { return CT.bg_primary(); }
    pub fn background_secondary() ImVec4 { return CT.bg_secondary(); }
    pub fn background_tertiary() ImVec4 { return CT.bg_tertiary(); }
    pub fn surface_normal() ImVec4 { return CT.surface(); }
    pub fn surface_hover_color() ImVec4 { return CT.surface_hover(); }
    pub fn text() ImVec4 { return CT.text_primary(); }
    pub fn text_secondary_color() ImVec4 { return CT.text_secondary(); }
    pub fn danger() ImVec4 { return CT.err(); }
    pub fn lang_python() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_python else Theme.lang_python; }
    pub fn lang_zig() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_zig else Theme.lang_zig; }
    pub fn lang_javascript() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_javascript else Theme.lang_javascript; }
    pub fn lang_typescript() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_typescript else Theme.lang_typescript; }
    pub fn lang_go() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_go else Theme.lang_go; }
    pub fn lang_rust() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_rust else Theme.lang_rust; }
    pub fn lang_markdown() ImVec4 { return if (current_theme == .dark) DarkTheme.lang_markdown else Theme.lang_markdown; }
};

test "tc converts ImVec4 fields" {
    const color = ImVec4{ .r = 0.5, .g = 0.25, .b = 0.75, .a = 1.0 };
    const result = tc(color);
    try std.testing.expectEqual(@as(f32, 0.5), result.x);
    try std.testing.expectEqual(@as(f32, 0.25), result.y);
    try std.testing.expectEqual(@as(f32, 0.75), result.z);
    try std.testing.expectEqual(@as(f32, 1.0), result.w);
}

test "ImVec4.hex parses correctly" {
    const white = ImVec4.hex(0xFFFFFF);
    try std.testing.expectEqual(@as(f32, 1.0), white.r);
    try std.testing.expectEqual(@as(f32, 1.0), white.g);
    try std.testing.expectEqual(@as(f32, 1.0), white.b);
    try std.testing.expectEqual(@as(f32, 1.0), white.a);
}

test "ImVec4.withAlpha modifies alpha" {
    const base = ImVec4.hex(0xFF0000);
    const semi = base.withAlpha(0.5);
    try std.testing.expectEqual(@as(f32, 1.0), semi.r);
    try std.testing.expectEqual(@as(f32, 0.0), semi.g);
    try std.testing.expectEqual(@as(f32, 0.5), semi.a);
}

test "getLanguageColor returns different colors for different languages" {
    const python_color = getLanguageColor(.Python);
    const zig_color = getLanguageColor(.Zig);
    const unknown_color = getLanguageColor(.Unknown);
    // Python and Zig should have different colors
    try std.testing.expect(python_color.r != zig_color.r or python_color.g != zig_color.g or python_color.b != zig_color.b);
    // Unknown should be text_disabled
    try std.testing.expectEqual(Theme.text_disabled.r, unknown_color.r);
}

const std = @import("std");
