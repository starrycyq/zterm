const std = @import("std");
const c = @import("../c.zig").c;
const theme = @import("theme.zig");
const fonts = @import("fonts.zig");

pub fn renderMarkdown(content: []const u8) void {
    var i: usize = 0;
    var in_code_block = false;
    var code_block_buf: [4096]u8 = undefined;
    var code_block_len: usize = 0;

    if (content.len >= 3 and content[0] == 0xEF and content[1] == 0xBB and content[2] == 0xBF) {
        i = 3;
    }

    while (i < content.len) {
        if (i + 2 < content.len and content[i] == '`' and content[i + 1] == '`' and content[i + 2] == '`') {
            if (in_code_block) {
                renderCodeBlock(code_block_buf[0..code_block_len]);
                in_code_block = false;
                code_block_len = 0;
            } else {
                in_code_block = true;
                code_block_len = 0;
            }
            i += 3;
            continue;
        }

        if (in_code_block) {
            if (i < content.len and code_block_len < code_block_buf.len - 1) {
                code_block_buf[code_block_len] = content[i];
                code_block_len += 1;
            }
            i += 1;
            continue;
        }

        const line_start = i;
        while (i < content.len and content[i] != '\n') : (i += 1) {}
        const line = content[line_start..i];
        if (i < content.len) i += 1;

        if (line.len == 0 or (line.len == 1 and line[0] == '\r')) {
            c.ImGui_Spacing();
            continue;
        }

        if (line.len > 0 and line[0] == '#') {
            var hashes: usize = 0;
            while (hashes < line.len and hashes < 6 and line[hashes] == '#') : (hashes += 1) {}
            if (hashes > 0 and hashes < line.len and (line[hashes] == ' ' or line[hashes] == '\t')) {
                const heading_text = std.mem.trim(u8, line[hashes..], " \t");
                c.ImGui_Spacing();
                c.ImGui_Spacing();
                if (hashes <= 2) {
                    fonts.pushFontTitle();
                } else {
                    fonts.pushFontNormal();
                }
                theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
                c.ImGui_TextUnformattedEx(heading_text.ptr, heading_text.ptr + heading_text.len);
                c.ImGui_PopStyleColor();
                fonts.popFont();
                c.ImGui_Spacing();
                continue;
            }
        }

        if (line.len >= 3 and (line[0] == '-' or line[0] == '*') and
            line[1] == line[0] and line[2] == line[0])
        {
            c.ImGui_Separator();
            c.ImGui_Spacing();
            continue;
        }

        if (std.ascii.isDigit(line[0])) {
            var num_end: usize = 0;
            while (num_end < line.len and std.ascii.isDigit(line[num_end])) : (num_end += 1) {}
            if (num_end + 1 < line.len and line[num_end] == '.' and line[num_end + 1] == ' ') {
                renderListItem(line[num_end + 2..]);
                continue;
            }
        }

        if (line.len > 0 and (line[0] == '-' or line[0] == '*' or line[0] == '+') and
            line.len > 1 and line[1] == ' ')
        {
            renderListItem(line[2..]);
            continue;
        }

        renderMarkdownInline(line);
        c.ImGui_Spacing();
    }

    if (in_code_block and code_block_len > 0) {
        renderCodeBlock(code_block_buf[0..code_block_len]);
    }
}

fn renderListItem(text: []const u8) void {
    theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
    c.ImGui_TextUnformattedEx("  - ".ptr, "  - ".ptr + 4);
    c.ImGui_PopStyleColor();
    renderMarkdownInline(text);
}

fn renderMarkdownInline(text: []const u8) void {
    var i: usize = 0;
    while (i < text.len) {
        if (text[i] == '`') {
            const start = i + 1;
            var j: usize = start;
            while (j < text.len and text[j] != '`') : (j += 1) {}
            if (j < text.len) {
                const code_text = text[start..j];
                theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
                c.ImGui_TextUnformattedEx(code_text.ptr, code_text.ptr + code_text.len);
                c.ImGui_PopStyleColor();
                i = j + 1;
                continue;
            }
        }

        if (i + 1 < text.len and text[i] == '*' and text[i + 1] == '*') {
            const start = i + 2;
            var j: usize = start;
            while (j + 1 < text.len and !(text[j] == '*' and text[j + 1] == '*')) : (j += 1) {}
            if (j + 1 < text.len) {
                const bold_text = text[start..j];
                fonts.pushFontTitle();
                theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
                c.ImGui_TextUnformattedEx(bold_text.ptr, bold_text.ptr + bold_text.len);
                c.ImGui_PopStyleColor();
                fonts.popFont();
                i = j + 2;
                continue;
            }
        }

        const chunk_start = i;
        while (i < text.len and text[i] != '`' and text[i] != '*') : (i += 1) {}
        if (i > chunk_start) {
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
            c.ImGui_TextUnformattedEx(text[chunk_start..i].ptr, text[chunk_start..i].ptr + (i - chunk_start));
            c.ImGui_PopStyleColor();
        }
        // If we stopped at a special char but didn't consume it, skip it
        if (i == chunk_start and i < text.len and (text[i] == '`' or text[i] == '*')) {
            i += 1;
        }
    }
}

fn renderCodeBlock(code: []const u8) void {
    c.ImGui_Spacing();
    theme.pushColor(c.ImGuiCol_ChildBg, theme.CT.surface());
    theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
    c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 10, .y = 8 });
    c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildRounding, 6.0);
    c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 1.0);

    if (c.ImGui_BeginChild("##md_code", c.ImVec2{ .x = -1, .y = 0 }, c.ImGuiChildFlags_Borders, c.ImGuiWindowFlags_AlwaysVerticalScrollbar)) {
        fonts.pushFontCode();
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
        c.ImGui_PushTextWrapPos(c.ImGui_GetContentRegionAvail().x);
        c.ImGui_TextUnformattedEx(code.ptr, code.ptr + code.len);
        c.ImGui_PopTextWrapPos();
        c.ImGui_PopStyleColor();
        fonts.popFont();
    }
    c.ImGui_EndChild();
    c.ImGui_PopStyleVar();
    c.ImGui_PopStyleVar();
    c.ImGui_PopStyleVar();
    c.ImGui_PopStyleColor();
    c.ImGui_PopStyleColor();
    c.ImGui_Spacing();
}
