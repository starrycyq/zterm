const std = @import("std");

pub const Language = enum {
    Python,
    Zig,
    JavaScript,
    TypeScript,
    Go,
    Rust,
    C,
    Cpp,
    Java,
    Ruby,
    Shell,
    HTML,
    CSS,
    JSON,
    Markdown,
    PlainText,
    Unknown,

    pub fn fromString(s: []const u8) Language {
        // Case-insensitive comparison without allocation
        const eql = std.ascii.eqlIgnoreCase;
        if (eql(s, "python") or eql(s, "py")) return .Python;
        if (eql(s, "zig")) return .Zig;
        if (eql(s, "javascript") or eql(s, "js")) return .JavaScript;
        if (eql(s, "typescript") or eql(s, "ts")) return .TypeScript;
        if (eql(s, "go") or eql(s, "golang")) return .Go;
        if (eql(s, "rust") or eql(s, "rs")) return .Rust;
        if (eql(s, "c")) return .C;
        if (eql(s, "cpp") or eql(s, "c++") or eql(s, "cc")) return .Cpp;
        if (eql(s, "java")) return .Java;
        if (eql(s, "ruby") or eql(s, "rb")) return .Ruby;
        if (eql(s, "shell") or eql(s, "sh") or eql(s, "bash")) return .Shell;
        if (eql(s, "html") or eql(s, "htm")) return .HTML;
        if (eql(s, "css")) return .CSS;
        if (eql(s, "json")) return .JSON;
        if (eql(s, "markdown") or eql(s, "md")) return .Markdown;
        if (eql(s, "plaintext") or eql(s, "text") or eql(s, "txt")) return .PlainText;
        return .Unknown;
    }

    pub fn toString(self: Language) []const u8 {
        return switch (self) {
            .Python => "Python",
            .Zig => "Zig",
            .JavaScript => "JavaScript",
            .TypeScript => "TypeScript",
            .Go => "Go",
            .Rust => "Rust",
            .C => "C",
            .Cpp => "C++",
            .Java => "Java",
            .Ruby => "Ruby",
            .Shell => "Shell",
            .HTML => "HTML",
            .CSS => "CSS",
            .JSON => "JSON",
            .Markdown => "Markdown",
            .PlainText => "PlainText",
            .Unknown => "Unknown",
        };
    }

    pub fn getExtension(self: Language) []const u8 {
        return switch (self) {
            .Python => ".py",
            .Zig => ".zig",
            .JavaScript => ".js",
            .TypeScript => ".ts",
            .Go => ".go",
            .Rust => ".rs",
            .C => ".c",
            .Cpp => ".cpp",
            .Java => ".java",
            .Ruby => ".rb",
            .Shell => ".sh",
            .HTML => ".html",
            .CSS => ".css",
            .JSON => ".json",
            .Markdown => ".md",
            .PlainText => ".txt",
            .Unknown => "",
        };
    }

    pub fn fromExtension(ext: []const u8) Language {
        if (ext.len > 15) return .Unknown;

        // Normalize: ensure leading dot and lowercase comparison
        var buf: [16]u8 = undefined;
        const normalized = if (ext.len > 0 and ext[0] != '.') blk: {
            buf[0] = '.';
            const lower = std.ascii.lowerString(buf[1..], ext);
            break :blk buf[0 .. lower.len + 1];
        } else blk: {
            const lower = std.ascii.lowerString(&buf, ext);
            break :blk buf[0..lower.len];
        };

        if (std.mem.eql(u8, normalized, ".py") or std.mem.eql(u8, normalized, ".pyw")) return .Python;
        if (std.mem.eql(u8, normalized, ".zig")) return .Zig;
        if (std.mem.eql(u8, normalized, ".js") or std.mem.eql(u8, normalized, ".mjs") or std.mem.eql(u8, normalized, ".cjs")) return .JavaScript;
        if (std.mem.eql(u8, normalized, ".ts") or std.mem.eql(u8, normalized, ".tsx")) return .TypeScript;
        if (std.mem.eql(u8, normalized, ".go")) return .Go;
        if (std.mem.eql(u8, normalized, ".rs")) return .Rust;
        if (std.mem.eql(u8, normalized, ".c") or std.mem.eql(u8, normalized, ".h")) return .C;
        if (std.mem.eql(u8, normalized, ".cpp") or std.mem.eql(u8, normalized, ".cc") or std.mem.eql(u8, normalized, ".cxx") or std.mem.eql(u8, normalized, ".hpp") or std.mem.eql(u8, normalized, ".hxx")) return .Cpp;
        if (std.mem.eql(u8, normalized, ".java")) return .Java;
        if (std.mem.eql(u8, normalized, ".rb")) return .Ruby;
        if (std.mem.eql(u8, normalized, ".sh") or std.mem.eql(u8, normalized, ".bash")) return .Shell;
        if (std.mem.eql(u8, normalized, ".html") or std.mem.eql(u8, normalized, ".htm")) return .HTML;
        if (std.mem.eql(u8, normalized, ".css")) return .CSS;
        if (std.mem.eql(u8, normalized, ".json")) return .JSON;
        if (std.mem.eql(u8, normalized, ".md") or std.mem.eql(u8, normalized, ".markdown")) return .Markdown;
        if (std.mem.eql(u8, normalized, ".txt")) return .PlainText;
        return .Unknown;
    }

    pub fn fromPath(path: []const u8) Language {
        const ext = std.fs.path.extension(path);
        if (ext.len == 0) return .PlainText;
        return fromExtension(ext);
    }

    pub fn isExecutable(self: Language) bool {
        return switch (self) {
            .Python, .Zig, .JavaScript, .TypeScript, .Go, .Rust, .C, .Cpp, .Java, .Ruby, .Shell => true,
            .HTML, .CSS, .JSON, .Markdown, .PlainText, .Unknown => false,
        };
    }

    pub fn isCodeFile(self: Language) bool {
        return switch (self) {
            .Python, .Zig, .JavaScript, .TypeScript, .Go, .Rust, .C, .Cpp, .Java, .Ruby, .Shell, .HTML, .CSS, .JSON => true,
            .Markdown, .PlainText, .Unknown => false,
        };
    }

    pub fn getExecutableLanguages() []const Language {
        return &[_]Language{ .Python, .Zig, .JavaScript, .TypeScript, .Go, .Rust, .C, .Cpp, .Java };
    }

    pub fn getAllLanguages() []const Language {
        return &[_]Language{
            .Python,   .Zig,       .JavaScript, .TypeScript, .Go,  .Rust,
            .C,        .Cpp,       .Java,       .Ruby,       .Shell, .HTML, .CSS,
            .JSON,     .Markdown,  .PlainText,
        };
    }

    pub fn getDisplayName(self: Language) []const u8 {
        return switch (self) {
            .Python => "Python",
            .Zig => "Zig",
            .JavaScript => "JavaScript",
            .TypeScript => "TypeScript",
            .Go => "Go",
            .Rust => "Rust",
            .C => "C",
            .Cpp => "C++",
            .Java => "Java",
            .Ruby => "Ruby",
            .Shell => "Shell",
            .HTML => "HTML",
            .CSS => "CSS",
            .JSON => "JSON",
            .Markdown => "Markdown",
            .PlainText => "Plain Text",
            .Unknown => "Unknown",
        };
    }

    pub fn getSingleLineComment(self: Language) ?[]const u8 {
        return switch (self) {
            .Python => "#",
            .Zig, .JavaScript, .TypeScript, .Go, .Rust, .C, .Cpp, .Java => "//",
            .CSS => "/*",
            else => null,
        };
    }

    pub fn getMultiLineComment(self: Language) ?struct { start: []const u8, end: []const u8 } {
        return switch (self) {
            .Python => .{ .start = "\"\"\"", .end = "\"\"\"" },
            .Zig, .JavaScript, .TypeScript, .Go, .Rust, .C, .Cpp, .Java, .CSS => .{ .start = "/*", .end = "*/" },
            else => null,
        };
    }
};

const LanguageKeywords = struct {
    const zig_keywords = [_][]const u8{
        "const",   "var",      "pub",   "fn",          "return",   "if",       "else",   "while",   "for",
        "switch",  "try",      "catch", "defer",       "errdefer", "comptime", "inline", "noalias", "packed",
        "extern",  "export",   "test",  "unreachable", "struct",   "enum",     "union",  "opaque",  "usingnamespace",
        "anytype", "anyframe",
    };

    const python_keywords = [_][]const u8{
        "False",   "None",     "True",     "and",    "as",   "assert", "async",  "await",
        "break",   "class",    "continue", "def",    "del",  "elif",   "else",   "except",
        "finally", "for",      "from",     "global", "if",   "import", "in",     "is",
        "lambda",  "nonlocal", "not",      "or",     "pass", "raise",  "return", "try",
        "while",   "with",     "yield",
    };

    const javascript_keywords = [_][]const u8{
        "break",   "case",     "catch",  "class",  "const",  "continue",   "debugger",
        "default", "delete",   "do",     "else",   "export", "extends",    "finally",
        "for",     "function", "if",     "import", "in",     "instanceof", "new",
        "return",  "super",    "switch", "this",   "throw",  "try",        "typeof",
        "var",     "void",     "while",  "with",   "yield",  "let",        "static",
        "async",   "await",
    };

    const rust_keywords = [_][]const u8{
        "as",     "break",  "const", "continue", "crate",  "else",   "enum",
        "extern", "false",  "fn",    "for",      "if",     "impl",   "in",
        "let",    "loop",   "match", "mod",      "move",   "mut",    "pub",
        "ref",    "return", "self",  "Self",     "static", "struct", "super",
        "trait",  "true",   "type",  "unsafe",   "use",    "where",  "while",
        "async",  "await",  "dyn",
    };

    const go_keywords = [_][]const u8{
        "break",  "case",        "chan", "const",   "continue", "default", "defer",
        "else",   "fallthrough", "for",  "func",    "go",       "goto",    "if",
        "import", "interface",   "map",  "package", "range",    "return",  "select",
        "struct", "switch",      "type", "var",
    };

    const c_keywords = [_][]const u8{
        "auto",     "break",  "case",     "char",   "const",    "continue", "default",
        "do",       "double", "else",     "enum",   "extern",   "float",    "for",
        "goto",     "if",     "int",      "long",   "register", "return",   "short",
        "signed",   "sizeof", "static",   "struct", "switch",   "typedef",  "union",
        "unsigned", "void",   "volatile", "while",
    };

    const cpp_keywords = [_][]const u8{
        "alignas",     "alignof",   "and",        "and_eq",    "asm",      "auto",         "bitand",
        "bitor",       "bool",      "break",      "case",      "catch",    "char",         "char8_t",
        "char16_t",    "char32_t",  "class",      "compl",     "concept",  "const",        "consteval",
        "constexpr",   "constinit", "const_cast", "continue",  "co_await", "co_return",    "co_yield",
        "decltype",    "default",   "delete",     "do",        "double",   "dynamic_cast", "else",
        "enum",        "explicit",  "export",     "extern",    "false",    "float",        "for",
        "friend",      "goto",      "if",         "inline",    "int",      "long",         "mutable",
        "namespace",   "new",       "noexcept",   "not",       "not_eq",   "nullptr",      "operator",
        "or",          "or_eq",     "private",    "protected", "public",   "register",     "reinterpret_cast",
        "requires",    "return",    "short",      "signed",    "sizeof",   "static",       "static_assert",
        "static_cast", "struct",    "switch",     "template",  "this",     "thread_local", "throw",
        "true",        "try",       "typedef",    "typeid",    "typename", "union",        "unsigned",
        "using",       "virtual",   "void",       "volatile",  "wchar_t",  "while",        "xor",
        "xor_eq",
    };

    const java_keywords = [_][]const u8{
        "abstract", "assert", "boolean",    "break",     "byte",       "case",      "catch",
        "char",     "class",  "const",      "continue",  "default",    "do",        "double",
        "else",     "enum",   "extends",    "final",     "finally",    "float",     "for",
        "goto",     "if",     "implements", "import",    "instanceof", "int",       "interface",
        "long",     "native", "new",        "package",   "private",    "protected", "public",
        "return",   "short",  "static",     "strictfp",  "super",      "switch",    "synchronized",
        "this",     "throw",  "throws",     "transient", "try",        "void",      "volatile",
        "while",
    };
};

pub fn isKeyword(lang: Language, word: []const u8) bool {
    return switch (lang) {
        .Zig => containsKeyword(&LanguageKeywords.zig_keywords, word),
        .Python => containsKeyword(&LanguageKeywords.python_keywords, word),
        .JavaScript, .TypeScript => containsKeyword(&LanguageKeywords.javascript_keywords, word),
        .Rust => containsKeyword(&LanguageKeywords.rust_keywords, word),
        .Go => containsKeyword(&LanguageKeywords.go_keywords, word),
        .C => containsKeyword(&LanguageKeywords.c_keywords, word),
        .Cpp => containsKeyword(&LanguageKeywords.cpp_keywords, word),
        .Java => containsKeyword(&LanguageKeywords.java_keywords, word),
        else => false,
    };
}

fn containsKeyword(keywords: []const []const u8, word: []const u8) bool {
    for (keywords) |kw| {
        if (std.mem.eql(u8, kw, word)) {
            return true;
        }
    }
    return false;
}

test "Language.fromString case-insensitive" {
    try std.testing.expectEqual(Language.Python, Language.fromString("python"));
    try std.testing.expectEqual(Language.Python, Language.fromString("Python"));
    try std.testing.expectEqual(Language.Python, Language.fromString("py"));
    try std.testing.expectEqual(Language.Zig, Language.fromString("zig"));
    try std.testing.expectEqual(Language.Unknown, Language.fromString("brainfuck"));
}

test "Language.fromExtension with dots" {
    try std.testing.expectEqual(Language.Python, Language.fromExtension(".py"));
    try std.testing.expectEqual(Language.Zig, Language.fromExtension(".zig"));
    try std.testing.expectEqual(Language.Cpp, Language.fromExtension(".cpp"));
    try std.testing.expectEqual(Language.Cpp, Language.fromExtension(".hpp"));
    try std.testing.expectEqual(Language.Unknown, Language.fromExtension(".xyz"));
}

test "Language.fromExtension without dot normalizes" {
    try std.testing.expectEqual(Language.Zig, Language.fromExtension("zig"));
    try std.testing.expectEqual(Language.Python, Language.fromExtension("py"));
}

test "Language.fromPath" {
    try std.testing.expectEqual(Language.Zig, Language.fromPath("src/main.zig"));
    try std.testing.expectEqual(Language.Python, Language.fromPath("app.py"));
    try std.testing.expectEqual(Language.PlainText, Language.fromPath("README"));
    try std.testing.expectEqual(Language.Markdown, Language.fromPath("doc.md"));
}

test "Language.isExecutable" {
    try std.testing.expect(Language.Python.isExecutable());
    try std.testing.expect(Language.Zig.isExecutable());
    try std.testing.expect(!Language.HTML.isExecutable());
    try std.testing.expect(!Language.JSON.isExecutable());
}

test "Language.getExtension" {
    try std.testing.expectEqualStrings(".py", Language.Python.getExtension());
    try std.testing.expectEqualStrings(".zig", Language.Zig.getExtension());
    try std.testing.expectEqualStrings("", Language.Unknown.getExtension());
}

test "Language.getSingleLineComment" {
    try std.testing.expectEqualStrings("#", Language.Python.getSingleLineComment().?);
    try std.testing.expectEqualStrings("//", Language.Zig.getSingleLineComment().?);
    try std.testing.expect(Language.JSON.getSingleLineComment() == null);
}

test "isKeyword" {
    try std.testing.expect(isKeyword(.Zig, "const"));
    try std.testing.expect(isKeyword(.Python, "def"));
    try std.testing.expect(isKeyword(.Rust, "fn"));
    try std.testing.expect(!isKeyword(.Zig, "not_a_keyword"));
    try std.testing.expect(!isKeyword(.Markdown, "anything"));
}
