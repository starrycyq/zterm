const std = @import("std");
const ScriptBlock = @import("../domain/script_block.zig").ScriptBlock;
const ScriptBlockType = @import("../domain/script_block.zig").ScriptBlockType;
const ParseResult = @import("../domain/script_block.zig").ParseResult;
const Phase = @import("../domain/phase.zig").Phase;
const Language = @import("../domain/language.zig").Language;

/// 脚本解析器
/// 解析AI响应中的标识符系统和代码块
pub const ScriptParser = struct {
    allocator: std.mem.Allocator,

    /// 初始化解析器
    pub fn init(allocator: std.mem.Allocator) ScriptParser {
        return ScriptParser{
            .allocator = allocator,
        };
    }

    /// 解析脚本内容
    /// @param content 要解析的内容
    /// @return 解析结果
    pub fn parse(self: ScriptParser, content: []const u8) !ParseResult {
        var result = ParseResult.init();
        errdefer result.deinit(self.allocator);

        var i: usize = 0;
        var current_text_start: usize = 0;

        while (i < content.len) {
            // Check system identifiers FIRST (before phase markers)
            // so <<<EXEC_RESULT>>> etc. are not misidentified as phase markers
            if (i + 2 < content.len and content[i] == '<' and content[i + 1] == '<' and content[i + 2] == '<') {
                if (self.isSystemIdentifierAt(content, i) or self.isCodeIdentifierAt(content, i)) {
                    // Save previous text
                    if (i > current_text_start) {
                        const text = content[current_text_start..i];
                        const trimmed = std.mem.trim(u8, text, " \n\r\t");
                        if (trimmed.len > 0) {
                            const block = try ScriptBlock.init(self.allocator, .TextBlock, trimmed);
                            try result.addBlock(self.allocator, block);
                        }
                    }

                    // Parse identifier
                    const tag_end = self.findTagEnd(content, i);
                    if (tag_end <= content.len) {
                        const tag = content[i..tag_end];
                        const block_type = self.classifySystemIdentifier(tag) orelse
                            self.classifyCodeIdentifier(tag) orelse
                            .TextBlock;

                        // Find segment content (next <<< or end)
                        const seg_end = self.findNextMarkerOrEnd(content, tag_end);
                        const seg_content = std.mem.trim(u8, content[tag_end..seg_end], " \n\r\t");

                        if (block_type == .CodeBlock) {
                            const lang = Language.fromString(self.extractLangFromTag(tag));
                            const block = try ScriptBlock.initCodeBlock(
                                self.allocator,
                                lang,
                                seg_content,
                            );
                            try result.addBlock(self.allocator, block);
                        } else if (seg_content.len > 0) {
                            const block = try ScriptBlock.initIdentifierBlock(
                                self.allocator,
                                block_type,
                                seg_content,
                            );
                            try result.addBlock(self.allocator, block);
                        }

                        i = seg_end;
                        current_text_start = i;
                        continue;
                    }
                }
            }

            // 检查阶段标记 (<<<PHASE>>>)
            if (self.isPhaseMarkerAt(content, i)) {
                // 保存之前的文本
                if (i > current_text_start) {
                    const text = content[current_text_start..i];
                    const trimmed = std.mem.trim(u8, text, " \n\r\t");
                    if (trimmed.len > 0) {
                        const block = try ScriptBlock.init(self.allocator, .TextBlock, trimmed);
                        try result.addBlock(self.allocator, block);
                    }
                }

                // 解析阶段标记
                const marker_end = self.findPhaseMarkerEnd(content, i);
                const marker = content[i..marker_end];
                const phase = self.parsePhaseMarker(marker);

                const block = try ScriptBlock.initPhaseMarker(self.allocator, phase);
                try result.addBlock(self.allocator, block);

                // 更新检测到的阶段（使用最后一个阶段标记）
                result.detected_phase = phase;

                i = marker_end;
                current_text_start = i;
                continue;
            }

            // 检查代码块 (```language\ncode\n```)
            if (self.isCodeBlockStartAt(content, i)) {
                // 保存之前的文本
                if (i > current_text_start) {
                    const text = content[current_text_start..i];
                    const trimmed = std.mem.trim(u8, text, " \n\r\t");
                    if (trimmed.len > 0) {
                        const block = try ScriptBlock.init(self.allocator, .TextBlock, trimmed);
                        try result.addBlock(self.allocator, block);
                    }
                }

                // 解析代码块
                const code_block_end = try self.parseCodeBlock(content, i, self.allocator, &result);

                i = code_block_end;
                current_text_start = i;
                continue;
            }

            // 检查动作块 (<<<ACTION:name>>>)
            if (self.isActionBlockAt(content, i)) {
                // 保存之前的文本
                if (i > current_text_start) {
                    const text = content[current_text_start..i];
                    const trimmed = std.mem.trim(u8, text, " \n\r\t");
                    if (trimmed.len > 0) {
                        const block = try ScriptBlock.init(self.allocator, .TextBlock, trimmed);
                        try result.addBlock(self.allocator, block);
                    }
                }

                // 解析动作块
                const action_end = self.findActionBlockEnd(content, i);
                const action_block = content[i..action_end];
                const action_name = self.parseActionName(action_block);

                // 查找动作内容（到下一个标记或结束）
                const content_end = self.findNextMarkerOrEnd(content, action_end);
                const action_content = content[action_end..content_end];

                const block = try ScriptBlock.initActionBlock(
                    self.allocator,
                    action_name,
                    std.mem.trim(u8, action_content, " \n\r\t"),
                );
                try result.addBlock(self.allocator, block);

                i = content_end;
                current_text_start = i;
                continue;
            }

            i += 1;
        }

        // 保存最后剩余的文本
        if (current_text_start < content.len) {
            const text = content[current_text_start..];
            const trimmed = std.mem.trim(u8, text, " \n\r\t");
            if (trimmed.len > 0) {
                const block = try ScriptBlock.init(self.allocator, .TextBlock, trimmed);
                try result.addBlock(self.allocator, block);
            }
        }

        return result;
    }

    /// 检查是否是阶段标记开始
    fn isPhaseMarkerAt(self: ScriptParser, content: []const u8, pos: usize) bool {
        if (pos + 3 > content.len) return false;
        if (!std.mem.eql(u8, content[pos .. pos + 3], "<<<")) return false;
        // Exclude END_XXX closing markers and system identifiers
        var i = pos + 3;
        while (i + 2 < content.len) : (i += 1) {
            if (std.mem.eql(u8, content[i .. i + 3], ">>>")) break;
        }
        if (i + 2 >= content.len) return false;
        const tag = content[pos .. i + 3];
        const inner = tag[3 .. tag.len - 3];
        if (std.mem.startsWith(u8, inner, "END_")) return false;
        if (self.classifySystemIdentifier(tag) != null) return false;
        if (self.classifyCodeIdentifier(tag) != null) return false;
        return !std.mem.eql(u8, content[pos .. pos + 9], "<<<ACTION:");
    }

    /// 查找阶段标记结束位置
    fn findPhaseMarkerEnd(self: ScriptParser, content: []const u8, start: usize) usize {
        _ = self;
        if (content.len < 3) return content.len;
        var i = start + 3;
        while (i + 2 < content.len) : (i += 1) {
            if (std.mem.eql(u8, content[i .. i + 3], ">>>")) {
                return i + 3;
            }
        }
        return content.len;
    }

    /// 解析阶段标记
    fn parsePhaseMarker(self: ScriptParser, marker: []const u8) Phase {
        _ = self;
        // marker 格式: <<<PHASE>>>
        if (marker.len < 6) return .Idle;

        const inner = marker[3 .. marker.len - 3]; // 提取 PHASE
        return Phase.fromString(inner);
    }

    /// 检查是否是代码块开始
    fn isCodeBlockStartAt(self: ScriptParser, content: []const u8, pos: usize) bool {
        _ = self;
        if (pos + 3 > content.len) return false;
        return std.mem.eql(u8, content[pos .. pos + 3], "```");
    }

    /// 解析代码块
    fn parseCodeBlock(self: ScriptParser, content: []const u8, start: usize, allocator: std.mem.Allocator, result: *ParseResult) !usize {
        _ = self;
        // 找到语言标识
        var lang_end = start + 3;
        while (lang_end < content.len and content[lang_end] != '\n') {
            lang_end += 1;
        }

        const lang_str = std.mem.trim(u8, content[start + 3 .. lang_end], " \n\r\t");
        const language = Language.fromString(lang_str);

        // 找到代码块结束
        const code_start = if (lang_end < content.len) lang_end + 1 else lang_end;
        var code_end = code_start;

        while (code_end + 2 < content.len) : (code_end += 1) {
            if (std.mem.eql(u8, content[code_end .. code_end + 3], "```")) {
                break;
            }
        }

        const code_content = content[code_start..code_end];

        // 创建代码块
        const block = try ScriptBlock.initCodeBlock(allocator, language, code_content);
        try result.addBlock(allocator, block);

        // 返回代码块结束位置
        return @min(code_end + 3, content.len);
    }

    /// 检查是否是动作块
    fn isActionBlockAt(self: ScriptParser, content: []const u8, pos: usize) bool {
        _ = self;
        if (pos + 10 > content.len) return false;
        return std.mem.eql(u8, content[pos .. pos + 9], "<<<ACTION:");
    }

    /// 查找动作块结束位置
    fn findActionBlockEnd(self: ScriptParser, content: []const u8, start: usize) usize {
        _ = self;
        if (content.len < 3) return content.len;
        var i = start + 10;
        while (i + 2 < content.len) : (i += 1) {
            if (std.mem.eql(u8, content[i .. i + 3], ">>>")) {
                return i + 3;
            }
        }
        return content.len;
    }

    /// 解析动作名称
    fn parseActionName(self: ScriptParser, action_block: []const u8) []const u8 {
        _ = self;
        // action_block 格式: <<<ACTION:name>>>
        if (action_block.len < 13) return "";

        // 提取 name
        const start = 10; // <<<ACTION: 的长度
        const end = action_block.len - 3; // >>> 的长度

        if (start < end) {
            return action_block[start..end];
        }
        return "";
    }

    /// 查找下一个标记或内容结束
    fn findNextMarkerOrEnd(self: ScriptParser, content: []const u8, start: usize) usize {
        _ = self;
        var i = start;
        while (i < content.len) {
            if (i + 3 <= content.len and std.mem.eql(u8, content[i .. i + 3], "<<<")) {
                return i;
            }
            i += 1;
        }
        return content.len;
    }

    /// 检查位置是否是系统返回标识符 (EXEC_RESULT, ENV_INFO, FILE_*, ERROR)
    fn isSystemIdentifierAt(self: ScriptParser, content: []const u8, pos: usize) bool {
        if (pos + 3 > content.len) return false;
        if (!std.mem.eql(u8, content[pos .. pos + 3], "<<<")) return false;
        // 找到 >>> 结束
        var i = pos + 3;
        while (i + 2 < content.len) : (i += 1) {
            if (std.mem.eql(u8, content[i .. i + 3], ">>>")) break;
        }
        if (i + 2 >= content.len) return false;
        const tag = content[pos .. i + 3];
        // Exclude END_XXX closing markers
        const inner = tag[3 .. tag.len - 3];
        if (std.mem.startsWith(u8, inner, "END_")) return false;
        return self.classifySystemIdentifier(tag) != null;
    }

    /// 查找标识符标签结束位置 (>>>)
    fn findTagEnd(self: ScriptParser, content: []const u8, start: usize) usize {
        _ = self;
        var i = start + 3;
        while (i + 2 < content.len) : (i += 1) {
            if (std.mem.eql(u8, content[i .. i + 3], ">>>")) {
                return i + 3;
            }
        }
        return content.len;
    }

    /// 分类系统标识符，返回对应的 ScriptBlockType
    fn classifySystemIdentifier(self: ScriptParser, tag: []const u8) ?ScriptBlockType {
        _ = self;
        const inner = tag[3 .. tag.len - 3]; // 提取标识符名称
        if (std.mem.eql(u8, inner, "EXEC_RESULT")) return .ExecResult;
        if (std.mem.eql(u8, inner, "ENV_INFO")) return .EnvInfo;
        if (std.mem.eql(u8, inner, "FILE_LIST")) return .FileList;
        if (std.mem.eql(u8, inner, "FILE_WRITTEN")) return .FileWritten;
        if (std.mem.eql(u8, inner, "FILE_CONTENT")) return .FileContent;
        if (std.mem.eql(u8, inner, "FILE_EDITED")) return .FileEdited;
        if (std.mem.eql(u8, inner, "ERROR")) return .Error;
        return null;
    }

    /// 检查位置是否是代码标识符 (<<<CODE>>>, <<<TEST>>>, <<<FIX>>>)
    fn isCodeIdentifierAt(self: ScriptParser, content: []const u8, pos: usize) bool {
        if (pos + 3 > content.len) return false;
        if (!std.mem.eql(u8, content[pos .. pos + 3], "<<<")) return false;
        var i = pos + 3;
        while (i + 2 < content.len) : (i += 1) {
            if (std.mem.eql(u8, content[i .. i + 3], ">>>")) break;
        }
        if (i + 2 >= content.len) return false;
        const tag = content[pos .. i + 3];
        // Exclude END_XXX closing markers
        const inner = tag[3 .. tag.len - 3];
        if (std.mem.startsWith(u8, inner, "END_")) return false;
        return self.classifyCodeIdentifier(tag) != null;
    }

    /// 分类代码标识符，返回 ScriptBlockType.CodeBlock
    fn classifyCodeIdentifier(self: ScriptParser, tag: []const u8) ?ScriptBlockType {
        _ = self;
        const inner = tag[3 .. tag.len - 3];
        if (std.mem.eql(u8, inner, "CODE")) return .CodeBlock;
        if (std.mem.eql(u8, inner, "TEST")) return .CodeBlock;
        if (std.mem.eql(u8, inner, "FIX")) return .CodeBlock;
        return null;
    }

    /// 从标识符标签提取语言（CODE 标识符后可能跟语言）
    /// For CODE/TEST/FIX identifiers, default to Python (the locked language).
    fn extractLangFromTag(self: ScriptParser, tag: []const u8) []const u8 {
        _ = self;
        _ = tag;
        return "python"; // CODE identifier — use default locked language
    }

    /// 快速检测是否包含阶段标记
    pub fn containsPhaseMarker(self: ScriptParser, content: []const u8) bool {
        _ = self;
        return std.mem.indexOf(u8, content, "<<<") != null;
    }

    /// 提取第一个阶段标记
    pub fn extractFirstPhase(self: ScriptParser, content: []const u8) Phase {
        if (std.mem.indexOf(u8, content, "<<<")) |start| {
            if (std.mem.indexOf(u8, content[start..], ">>>")) |end| {
                const marker = content[start .. start + end + 3];
                return self.parsePhaseMarker(marker);
            }
        }
        return .Idle;
    }
};

test "ScriptParser parses code identifier" {
    const parser = ScriptParser.init(std.testing.allocator);
    const input = "<<<CODE>>>";
    var result = try parser.parse(input);
    defer result.deinit(std.testing.allocator);

    // <<<CODE>>> is now a code identifier, not a phase marker.
    // Phase is detected from code blocks, not from <<<CODE>>> tags.
    try std.testing.expect(result.blocks.items.len >= 1);
    if (result.blocks.items.len > 0) {
        try std.testing.expectEqual(ScriptBlockType.CodeBlock, result.blocks.items[0].block_type);
    }
}

test "ScriptParser parses code block with language" {
    const parser = ScriptParser.init(std.testing.allocator);
    const input = "```python\nprint('hello')\n```";
    var result = try parser.parse(input);
    defer result.deinit(std.testing.allocator);

    const blocks = result.getExecutableBlocks(std.testing.allocator) catch &[_]ScriptBlock{};
    defer std.testing.allocator.free(blocks);
    try std.testing.expect(blocks.len >= 1);
    if (blocks.len > 0) {
        try std.testing.expectEqual(Language.Python, blocks[0].language);
    }
}

test "ScriptParser parses text and code block" {
    const parser = ScriptParser.init(std.testing.allocator);
    const input = "Let me write code\n```zig\nconst x = 1;\n```";
    var result = try parser.parse(input);
    defer result.deinit(std.testing.allocator);

    try std.testing.expect(result.blocks.items.len >= 2); // at least text + code
}

test "ScriptParser containsPhaseMarker" {
    const parser = ScriptParser.init(std.testing.allocator);
    try std.testing.expect(parser.containsPhaseMarker("<<<PLAN>>>"));
    try std.testing.expect(!parser.containsPhaseMarker("no markers here"));
}

test "ScriptParser extractFirstPhase" {
    const parser = ScriptParser.init(std.testing.allocator);
    try std.testing.expectEqual(Phase.Plan, parser.extractFirstPhase("some text <<<PLAN>>> more"));
    try std.testing.expectEqual(Phase.Idle, parser.extractFirstPhase("no phase"));
}

test "ScriptParser empty input" {
    const parser = ScriptParser.init(std.testing.allocator);
    var result = try parser.parse("");
    defer result.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), result.blocks.items.len);
    try std.testing.expectEqual(Phase.Idle, result.detected_phase);
}
