const std = @import("std");
const c = @import("../c.zig").c;

/// Global font pointers accessible by UI modules
/// This module breaks the circular dependency between app.zig and UI modules.
pub var g_font_title: ?*c.ImFont = null;
pub var g_font_body: ?*c.ImFont = null;
pub var g_font_small: ?*c.ImFont = null;
pub var g_font_code: ?*c.ImFont = null;
pub var g_dpi_scale: f32 = 1.0;

/// Returns an ImFontConfig with ImGui's intended default values.
///
/// IMPORTANT: do NOT use std.mem.zeroes(ImFontConfig). Several ImFontConfig
/// fields have NON-ZERO defaults in ImGui 1.92 (FontDataOwnedByAtlas=true,
/// GlyphMaxAdvanceX=FLT_MAX, RasterizerMultiply=1.0, RasterizerDensity=1.0,
/// ExtraSizeScale=1.0). Zeroing them makes glyphs invisible: RasterizerMultiply=0
/// dims glyphs to fully transparent, ExtraSizeScale=0 zeroes the rasterizer
/// scale, GlyphMaxAdvanceX=0 clamps every glyph width to zero. This is the root
/// cause of "all text disappeared" in the UI. Always go through this helper.
pub fn defaultConfig() c.ImFontConfig {
    var cfg: c.ImFontConfig = std.mem.zeroes(c.ImFontConfig);
    cfg.FontDataOwnedByAtlas = true;
    cfg.MergeMode = false;
    cfg.PixelSnapH = false;
    cfg.OversampleH = 0; // 0 == auto (ImGui picks 1 or 2 by size)
    cfg.OversampleV = 0; // 0 == auto (== 1)
    cfg.EllipsisChar = 0;
    cfg.GlyphMinAdvanceX = 0.0;
    cfg.GlyphMaxAdvanceX = std.math.floatMax(f32); // FLT_MAX default
    cfg.GlyphExtraAdvanceX = 0.0;
    cfg.RasterizerMultiply = 1.0;
    cfg.RasterizerDensity = 1.0;
    cfg.ExtraSizeScale = 1.0;
    cfg.FontNo = 0;
    cfg.FontLoaderFlags = 0;
    return cfg;
}

pub fn pushFontTitle() void {
    if (g_font_title) |f| c.ImGui_PushFont(f);
}
pub fn pushFontNormal() void {
    if (g_font_body) |f| c.ImGui_PushFont(f);
}
pub fn pushFontSmall() void {
    if (g_font_small) |f| c.ImGui_PushFont(f);
}
pub fn pushFontCode() void {
    if (g_font_code) |f| c.ImGui_PushFont(f);
}
pub fn popFont() void {
    c.ImGui_PopFont();
}
pub fn popFontNormal() void {
    c.ImGui_PopFont();
}
