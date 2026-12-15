const std = @import("std");
const Language = @import("language.zig").Language;
const Phase = @import("phase.zig").Phase;

/// 脚本块类型
pub const ScriptBlockType = enum {
    PhaseMarker, // Phase marker (e.g. <<<INIT>>>)
    CodeBlock, // Code block (<<<CODE>>> or ```lang)
    TextBlock, // Text block (plain text)
    ActionBlock, // Action block (e.g. <<<ACTION:xxx>>>)
    ExecResult, // Execution result (<<<EXEC_RESULT>>>)
    EnvInfo, // Environment info (<<<ENV_INFO>>>)
    FileList, // File list (<<<FILE_LIST>>>)
    FileWritten, // File written (<<<FILE_WRITTEN>>>)
    FileContent, // File content (<<<FILE_CONTENT>>>)
    FileEdited, // File edited (<<<FILE_EDITED>>>)
    Error, // Error (<<<ERROR>>>)
};

/// 脚本块结构
/// 表示解析后的一个脚本单元
pub const ScriptBlock = struct {
    block_type: ScriptBlockType, // 块类型
    phase: Phase, // Associated phase (if phase marker)
    language: Language, // 代码语言
    content: []const u8, // 块内容
    metadata: []const u8, // 元数据（如动作名称）

    /// 创建新的脚本块
    pub fn init(
        allocator: std.mem.Allocator,
        block_type: ScriptBlockType,
        content: []const u8,
    ) !ScriptBlock {
        return ScriptBlock{
            .block_type = block_type,
            .phase = .Idle,
            .language = .Unknown,
            .content = try allocator.dupe(u8, content),
            .metadata = try allocator.dupe(u8, ""),
        };
    }

    /// Create a phase marker block
    pub fn initPhaseMarker(
        allocator: std.mem.Allocator,
        phase: Phase,
    ) !ScriptBlock {
        return ScriptBlock{
            .block_type = .PhaseMarker,
            .phase = phase,
            .language = .Unknown,
            .content = try allocator.dupe(u8, phase.toString()),
            .metadata = try allocator.dupe(u8, ""),
        };
    }

    /// Create a code block
    pub fn initCodeBlock(
        allocator: std.mem.Allocator,
        language: Language,
        content: []const u8,
    ) !ScriptBlock {
        return ScriptBlock{
            .block_type = .CodeBlock,
            .phase = .Idle,
            .language = language,
            .content = try allocator.dupe(u8, content),
            .metadata = try allocator.dupe(u8, ""),
        };
    }

    /// Create an action block
    pub fn initActionBlock(
        allocator: std.mem.Allocator,
        action_name: []const u8,
        content: []const u8,
    ) !ScriptBlock {
        return ScriptBlock{
            .block_type = .ActionBlock,
            .phase = .Idle,
            .language = .Unknown,
            .content = try allocator.dupe(u8, content),
            .metadata = try allocator.dupe(u8, action_name),
        };
    }

    /// Create an identifier-tagged block (EXEC_RESULT, ENV_INFO, FILE_*, ERROR, etc.)
    pub fn initIdentifierBlock(
        allocator: std.mem.Allocator,
        block_type: ScriptBlockType,
        content: []const u8,
    ) !ScriptBlock {
        return ScriptBlock{
            .block_type = block_type,
            .phase = .Idle,
            .language = .Unknown,
            .content = try allocator.dupe(u8, content),
            .metadata = try allocator.dupe(u8, ""),
        };
    }

    /// 释放脚本块资源
    pub fn deinit(self: *ScriptBlock, allocator: std.mem.Allocator) void {
        allocator.free(self.content);
        allocator.free(self.metadata);
    }

    /// Check if this block is executable code
    pub fn isExecutable(self: ScriptBlock) bool {
        return self.block_type == .CodeBlock and
            self.language != .Unknown and
            self.language != .Markdown;
    }

    /// Get block description
    pub fn getDescription(self: ScriptBlock) []const u8 {
        return switch (self.block_type) {
            .PhaseMarker => "Phase marker",
            .CodeBlock => "Code block",
            .TextBlock => "Text block",
            .ActionBlock => "Action block",
            .ExecResult => "Execution result",
            .EnvInfo => "Environment info",
            .FileList => "File list",
            .FileWritten => "File written",
            .FileContent => "File content",
            .FileEdited => "File edited",
            .Error => "Error",
        };
    }

    /// Print block info (for debugging)
    pub fn print(self: ScriptBlock) void {
        std.debug.print("\n[{s}]\n", .{self.getDescription()});
        std.debug.print("Type: {s}\n", .{@tagName(self.block_type)});

        if (self.phase != .Idle) {
            std.debug.print("Phase: {s}\n", .{self.phase.toString()});
        }

        if (self.language != .Unknown) {
            std.debug.print("Language: {s}\n", .{self.language.toString()});
        }

        if (self.metadata.len > 0) {
            std.debug.print("Metadata: {s}\n", .{self.metadata});
        }

        if (self.content.len > 0) {
            const preview_len = @min(self.content.len, 100);
            std.debug.print("Preview: {s}...\n", .{self.content[0..preview_len]});
        }
    }
};

/// 脚本解析结果
pub const ParseResult = struct {
    blocks: std.ArrayList(ScriptBlock), // 解析出的所有块
    detected_phase: Phase, // 检测到的目标阶段
    has_errors: bool, // 是否有解析错误
    error_message: []const u8, // 错误信息

    /// 初始化解析结果
    pub fn init() ParseResult {
        return ParseResult{
            .blocks = std.ArrayList(ScriptBlock).empty,
            .detected_phase = .Idle,
            .has_errors = false,
            .error_message = "",
        };
    }

    /// 释放解析结果
    pub fn deinit(self: *ParseResult, allocator: std.mem.Allocator) void {
        for (self.blocks.items) |*block| {
            block.deinit(allocator);
        }
        self.blocks.deinit(allocator);
        if (self.error_message.len > 0) {
            allocator.free(self.error_message);
        }
    }

    /// 添加脚本块
    pub fn addBlock(self: *ParseResult, allocator: std.mem.Allocator, block: ScriptBlock) !void {
        try self.blocks.append(allocator, block);
    }

    /// 设置错误信息
    pub fn setError(self: *ParseResult, allocator: std.mem.Allocator, msg: []const u8) !void {
        self.has_errors = true;
        if (self.error_message.len > 0) {
            allocator.free(self.error_message);
        }
        self.error_message = try allocator.dupe(u8, msg);
    }

    /// 获取所有可执行的代码块
    /// IMPORTANT: The returned slice contains SHALLOW COPIES — content and metadata
    /// pointers are shared with self.blocks. The caller MUST NOT use the returned
    /// blocks after calling self.deinit(), as that would free the underlying memory.
    /// Only call allocator.free() on the returned slice itself (not the block contents).
    pub fn getExecutableBlocks(self: ParseResult, allocator: std.mem.Allocator) ![]ScriptBlock {
        var list = std.ArrayList(ScriptBlock).empty;
        errdefer list.deinit(allocator);

        for (self.blocks.items) |block| {
            if (block.isExecutable()) {
                try list.append(allocator, block);
            }
        }

        return list.toOwnedSlice(allocator);
    }

    /// 打印解析结果
    pub fn print(self: ParseResult) void {
        std.debug.print("\n========================================\n", .{});
        std.debug.print("📄 解析结果\n", .{});
        std.debug.print("========================================\n", .{});
        std.debug.print("检测到阶段: {s}\n", .{self.detected_phase.toString()});
        std.debug.print("总块数: {d}\n", .{self.blocks.items.len});

        if (self.has_errors) {
            std.debug.print("❌ 错误: {s}\n", .{self.error_message});
        }

        for (self.blocks.items, 0..) |block, i| {
            std.debug.print("\n--- 块 {d} ---", .{i + 1});
            block.print();
        }

        std.debug.print("\n========================================\n", .{});
    }
};
