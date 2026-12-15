const std = @import("std");
const c = @import("../c.zig").c;
const Language = @import("../domain/language.zig").Language;

/// Get language short label for UI display
pub fn getLanguageLabel(lang: Language) []const u8 {
    return switch (lang) {
        .Python => "PY",
        .Zig => "ZIG",
        .JavaScript => "JS",
        .TypeScript => "TS",
        .Go => "GO",
        .Rust => "RS",
        .C => "C",
        .Cpp => "C++",
        .Java => "JV",
        .HTML => "HTML",
        .CSS => "CSS",
        .JSON => "JSON",
        .Markdown => "MD",
        .PlainText => "TXT",
        .Unknown => "?",
    };
}

/// Render text to ImGui (safely handles non-null-terminated strings)
pub fn renderText(content: []const u8) void {
    c.ImGui_Text("%.*s", content.len, content.ptr);
}

/// Render auto-wrapping text to ImGui
pub fn renderTextWrapped(content: []const u8) void {
    c.ImGui_PushTextWrapPos(c.ImGui_GetCursorPosX() + c.ImGui_GetContentRegionAvail().x);
    c.ImGui_Text("%.*s", content.len, content.ptr);
    c.ImGui_PopTextWrapPos();
}
