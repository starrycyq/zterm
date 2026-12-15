const std = @import("std");
const c = @import("../c.zig").c;
const theme = @import("theme.zig");
const Language = @import("../domain/language.zig").Language;
const isKeyword = @import("../domain/language.zig").isKeyword;

/// Syntax-aware code renderer for read-only code display.
/// Tokenizes code and renders keywords, strings, comments, numbers with distinct colors.
const TokenType = enum {
    keyword,
    string,
    comment,
    number,
    identifier,
    operator,
    punctuation,
    whitespace,
    plain,
};

const SyntaxColors = struct {
    keyword: c.ImVec4,
    string: c.ImVec4,
    comment: c.ImVec4,
    number: c.ImVec4,
    identifier: c.ImVec4,
    operator: c.ImVec4,
    punctuation: c.ImVec4,
    plain: c.ImVec4,
};

fn getColors() SyntaxColors {
    return .{
        .keyword = theme.tc(theme.ImVec4.hex(0x7C3AED)), // purple — tok-kw
        .string = theme.tc(theme.ImVec4.hex(0x16A34A)), // green — tok-str
        .comment = theme.tc(theme.ImVec4.hex(0xA1A1AA)), // ink-4 — tok-cmt
        .number = theme.tc(theme.ImVec4.hex(0xCA8A04)), // amber — tok-num
        .identifier = theme.tc(theme.CT.text_primary()),
        .operator = theme.tc(theme.ImVec4.hex(0x71717A)), // ink-3 — tok-op
        .punctuation = theme.tc(theme.ImVec4.hex(0x52525B)), // tok-punct
        .plain = theme.tc(theme.CT.text_primary()),
    };
}

/// Render code with syntax highlighting (read-only display)
pub fn renderCode(code: []const u8, lang: Language) void {
    const colors = getColors();

    // Skip UTF-8 BOM (EF BB BF) if present at the start of the file.
    // Some editors (Notepad, VS Code with BOM option) save files with a BOM,
    // which would render as a visible glyph or garbage character at the top.
    var i: usize = 0;
    if (code.len >= 3 and code[0] == 0xEF and code[1] == 0xBB and code[2] == 0xBF) {
        i = 3;
    }
    while (i < code.len) {
        // HTML tag highlighting: <tagname ...> or </tagname>
        if (lang == .HTML and i + 1 < code.len and code[i] == '<') {
            const tag_start = i;
            i += 1; // skip <
            if (i < code.len and code[i] == '/') i += 1; // skip /
            // Tag name
            const name_start = i;
            while (i < code.len and (std.ascii.isAlphanumeric(code[i]) or code[i] == '-')) : (i += 1) {}
            if (i > name_start) {
                // Render < or </ in punctuation color
                const open_tag = code[tag_start..name_start];
                renderToken(open_tag, colors.punctuation);
                // Render tag name in keyword color
                renderToken(code[name_start..i], colors.keyword);
            } else {
                renderToken(code[tag_start..i], colors.punctuation);
            }
            // Inside tag: render everything until >
            while (i < code.len and code[i] != '>') {
                if (code[i] == '"') {
                    const str_start = i;
                    i += 1;
                    while (i < code.len and code[i] != '"') : (i += 1) {}
                    if (i < code.len) i += 1; // skip closing "
                    renderToken(code[str_start..i], colors.string);
                } else if (std.ascii.isAlphanumeric(code[i]) or code[i] == '-' or code[i] == '_') {
                    // Attribute name
                    const attr_start = i;
                    while (i < code.len and (std.ascii.isAlphanumeric(code[i]) or code[i] == '-' or code[i] == '_')) : (i += 1) {}
                    renderToken(code[attr_start..i], colors.identifier);
                } else {
                    // Single char: space, =, !, etc.
                    renderToken(code[i..i + 1], colors.plain);
                    i += 1;
                }
            }
            if (i < code.len and code[i] == '>') {
                renderToken(code[i..i + 1], colors.punctuation);
                i += 1;
            }
            continue;
        }

        // Skip leading whitespace, render it as-is
        const ws_start = i;
        while (i < code.len and isWhitespace(code[i])) : (i += 1) {}
        if (i > ws_start) {
            const ws = code[ws_start..i];
            c.ImGui_TextUnformattedEx(ws.ptr, ws.ptr + ws.len);
            if (i >= code.len) break;
            // If the whitespace contained a newline, we don't need SameLine
            if (std.mem.indexOfScalar(u8, ws, '\n') != null) continue;
            c.ImGui_SameLineEx(0, 0);
        }

        // Comment: // or # (for Python/Shell)
        if (isLineCommentStart(code, i, lang)) {
            const start = i;
            while (i < code.len and code[i] != '\n') : (i += 1) {}
            renderToken(code[start..i], colors.comment);
            continue;
        }

        // Block comment: /* ... */
        if (i + 1 < code.len and code[i] == '/' and code[i + 1] == '*') {
            const start = i;
            i += 2;
            while (i + 1 < code.len and !(code[i] == '*' and code[i + 1] == '/')) : (i += 1) {}
            if (i + 1 < code.len) i += 2;
            renderToken(code[start..i], colors.comment);
            continue;
        }

        // String literal: "..." or '...'
        if (code[i] == '"' or code[i] == '\'') {
            const quote = code[i];
            const start = i;
            i += 1;
            while (i < code.len and code[i] != quote and code[i] != '\n') {
                if (code[i] == '\\') i += 1; // skip escaped char
                i += 1;
            }
            if (i < code.len and code[i] == quote) i += 1;
            renderToken(code[start..i], colors.string);
            continue;
        }

        // Number literal
        if (isDigit(code[i]) or (code[i] == '.' and i + 1 < code.len and isDigit(code[i + 1]))) {
            const start = i;
            // Handle hex: 0x...
            if (code[i] == '0' and i + 1 < code.len and (code[i + 1] == 'x' or code[i + 1] == 'X')) {
                i += 2;
                while (i < code.len and isHexDigit(code[i])) : (i += 1) {}
            } else {
                while (i < code.len and (isDigit(code[i]) or code[i] == '.')) : (i += 1) {}
            }
            // Suffix like f, L, u, etc.
            if (i < code.len and (code[i] == 'f' or code[i] == 'F' or code[i] == 'L' or code[i] == 'u' or code[i] == 'U')) i += 1;
            renderToken(code[start..i], colors.number);
            continue;
        }

        // Identifier or keyword
        if (isIdentStart(code[i])) {
            const start = i;
            while (i < code.len and isIdentChar(code[i])) : (i += 1) {}
            const word = code[start..i];
            if (isKeyword(lang, word)) {
                renderToken(word, colors.keyword);
            } else if (isBuiltinLiteral(word)) {
                renderToken(word, colors.number);
            } else {
                renderToken(word, colors.identifier);
            }
            continue;
        }

        // Operator
        if (isOperatorChar(code[i])) {
            const start = i;
            while (i < code.len and isOperatorChar(code[i])) : (i += 1) {}
            renderToken(code[start..i], colors.operator);
            continue;
        }

        // Punctuation
        if (isPunctuation(code[i])) {
            renderToken(code[i .. i + 1], colors.punctuation);
            i += 1;
            continue;
        }

        // Fallback: render a full UTF-8 character (1-4 bytes).
        // Previously this did `code[i..i+1]` which sliced a single BYTE,
        // splitting multi-byte UTF-8 sequences (e.g. CJK = 3 bytes) into
        // invalid fragments that ImGui rendered as black diamonds (U+FFFD).
        // We now compute the full character length and render it whole.
        const char_len = utf8CharLen(code[i]);
        const end = @min(i + char_len, code.len);
        renderToken(code[i..end], colors.identifier);
        i = end;
    }
}

/// Return the byte length of the UTF-8 character starting at `byte`.
/// First byte pattern determines how many continuation bytes follow.
fn utf8CharLen(byte: u8) usize {
    if (byte < 0x80) return 1; // ASCII
    if (byte & 0xE0 == 0xC0) return 2; // 110xxxxx
    if (byte & 0xF0 == 0xE0) return 3; // 1110xxxx (CJK lives here)
    if (byte & 0xF8 == 0xF0) return 4; // 11110xxx (emoji etc.)
    return 1; // invalid leading byte — treat as single byte to avoid infinite loop
}

/// Render a single token with the given color
fn renderToken(text: []const u8, color: c.ImVec4) void {
    theme.pushColorC(c.ImGuiCol_Text, color);
    c.ImGui_TextUnformattedEx(text.ptr, text.ptr + text.len);
    c.ImGui_PopStyleColor();
    c.ImGui_SameLineEx(0, 0);
}

// --- Character classification helpers ---

fn isWhitespace(ch: u8) bool {
    return ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r';
}

fn isDigit(ch: u8) bool {
    return ch >= '0' and ch <= '9';
}

fn isHexDigit(ch: u8) bool {
    return isDigit(ch) or (ch >= 'a' and ch <= 'f') or (ch >= 'A' and ch <= 'F');
}

fn isIdentStart(ch: u8) bool {
    return (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or ch == '_';
}

fn isIdentChar(ch: u8) bool {
    return isIdentStart(ch) or isDigit(ch);
}

fn isOperatorChar(ch: u8) bool {
    return ch == '+' or ch == '-' or ch == '*' or ch == '/' or ch == '%' or
        ch == '=' or ch == '!' or ch == '<' or ch == '>' or ch == '&' or
        ch == '|' or ch == '^' or ch == '~' or ch == '?';
}

fn isPunctuation(ch: u8) bool {
    return ch == '(' or ch == ')' or ch == '{' or ch == '}' or
        ch == '[' or ch == ']' or ch == ';' or ch == ',' or
        ch == ':' or ch == '.' or ch == '@';
}

fn isBuiltinLiteral(word: []const u8) bool {
    const literals = [_][]const u8{
        "true", "false", "null", "nil", "None", "True", "False",
        "undefined", "NaN", "Infinity",
    };
    for (literals) |lit| {
        if (std.mem.eql(u8, word, lit)) return true;
    }
    return false;
}

fn isLineCommentStart(code: []const u8, i: usize, lang: Language) bool {
    if (i + 1 >= code.len) return false;
    // C-style: //
    if (code[i] == '/' and code[i + 1] == '/') return true;
    // Python/Shell/Ruby: #
    if (code[i] == '#' and (lang == .Python or lang == .Shell or lang == .Ruby)) return true;
    return false;
}
