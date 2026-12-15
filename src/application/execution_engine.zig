const std = @import("std");
const StateMachine = @import("state_machine.zig").StateMachine;
const ScriptParser = @import("script_parser.zig").ScriptParser;
const WorkspaceManager = @import("workspace_manager.zig").WorkspaceManager;
const ExecutionRouter = @import("../infrastructure/execution/execution_router.zig").ExecutionRouter;
const Phase = @import("../domain/phase.zig").Phase;
const Language = @import("../domain/language.zig").Language;
const ScriptBlock = @import("../domain/script_block.zig").ScriptBlock;
const ParseResult = @import("../domain/script_block.zig").ParseResult;
const block_merger = @import("block_merger.zig");

/// 执行引擎错误
pub const ExecutionEngineError = error{
    NotInitialized,
    InvalidPhase,
    LanguageConstraintViolation,
    ExecutionFailed,
    WorkspaceNotSet,
    ParseError,
    OutOfMemory,
};

/// 执行上下文
pub const ExecutionContext = struct {
    ai_response: []const u8, // AI响应内容
    auto_execute: bool, // 是否自动执行
    save_output: bool, // 是否保存输出
    metadata: std.StringHashMap([]const u8), // 元数据

    pub fn init(allocator: std.mem.Allocator, ai_response: []const u8) !ExecutionContext {
        return ExecutionContext{
            .ai_response = try allocator.dupe(u8, ai_response),
            .auto_execute = false,
            .save_output = true,
            .metadata = std.StringHashMap([]const u8).init(allocator),
        };
    }

    pub fn deinit(self: *ExecutionContext, allocator: std.mem.Allocator) void {
        allocator.free(self.ai_response);
        var iter = self.metadata.iterator();
        while (iter.next()) |entry| {
            allocator.free(entry.key_ptr.*);
            allocator.free(entry.value_ptr.*);
        }
        self.metadata.deinit();
    }
};

/// 执行结果
pub const ExecutionEngineResult = struct {
    success: bool, // 是否成功
    phase: Phase, // 目标阶段
    exit_code: u8, // 真实子进程退出码（多个时取首个非零）
    executed_blocks: u32, // 执行的代码块数量
    outputs: std.ArrayList([]const u8), // 输出内容
    errors: std.ArrayList([]const u8), // 错误信息
    duration_ms: u64, // 执行时间

    pub fn init(allocator: std.mem.Allocator) ExecutionEngineResult {
        _ = allocator;
        return ExecutionEngineResult{
            .success = false,
            .phase = .Idle,
            .exit_code = 0,
            .executed_blocks = 0,
            .outputs = std.ArrayList([]const u8).empty,
            .errors = std.ArrayList([]const u8).empty,
            .duration_ms = 0,
        };
    }

    pub fn deinit(self: *ExecutionEngineResult, allocator: std.mem.Allocator) void {
        for (self.outputs.items) |output| {
            allocator.free(output);
        }
        self.outputs.deinit(allocator);

        for (self.errors.items) |err| {
            allocator.free(err);
        }
        self.errors.deinit(allocator);
    }

    pub fn addOutput(self: *ExecutionEngineResult, allocator: std.mem.Allocator, output: []const u8) !void {
        try self.outputs.append(allocator, try allocator.dupe(u8, output));
    }

    pub fn addError(self: *ExecutionEngineResult, allocator: std.mem.Allocator, error_msg: []const u8) !void {
        try self.errors.append(allocator, try allocator.dupe(u8, error_msg));
    }
};

/// 执行引擎
/// 整合所有组件，执行完整的AI工作流
pub const ExecutionEngine = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    state_machine: StateMachine,
    script_parser: ScriptParser,
    workspace_manager: WorkspaceManager,
    execution_router: ExecutionRouter,
    initialized: bool,

    /// 初始化执行引擎
    pub fn init(allocator: std.mem.Allocator, io: std.Io) !ExecutionEngine {
        return ExecutionEngine{
            .allocator = allocator,
            .io = io,
            .state_machine = try StateMachine.init(allocator, io),
            .script_parser = ScriptParser.init(allocator),
            .workspace_manager = WorkspaceManager.init(allocator, io),
            .execution_router = ExecutionRouter.init(allocator, io),
            .initialized = true,
        };
    }

    /// 释放执行引擎
    pub fn deinit(self: *ExecutionEngine) void {
        self.state_machine.deinit();
        self.workspace_manager.deinit();
        self.execution_router.deinit();
    }

    /// 设置工作区
    pub fn setWorkspace(
        self: *ExecutionEngine,
        name: []const u8,
        root_path: []const u8,
    ) !void {
        try self.workspace_manager.createWorkspace(name, root_path);
    }

    /// 处理AI响应
    /// 解析响应、转换状态、执行代码
    /// 注意：此函数获取 context 的所有权，调用后不应再使用 context
    pub fn processAIResponse(
        self: *ExecutionEngine,
        context: ExecutionContext,
    ) ExecutionEngineError!ExecutionEngineResult {
        var ctx = context;
        defer ctx.deinit(self.allocator);

        const start_time = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        var result = ExecutionEngineResult.init(self.allocator);
        errdefer result.deinit(self.allocator);

        // 1. 解析AI响应
        var parse_result = self.script_parser.parse(ctx.ai_response) catch {
            return ExecutionEngineError.ParseError;
        };
        defer parse_result.deinit(self.allocator);

        // 2. 获取可执行的代码块
        const executable_blocks = parse_result.getExecutableBlocks(self.allocator) catch {
            return ExecutionEngineError.OutOfMemory;
        };
        defer self.allocator.free(executable_blocks);

        // 3. 检测目标阶段 — 代码块存在但无阶段标记时默认为Code阶段
        const detected_phase = parse_result.detected_phase;
        const effective_phase: Phase = if (detected_phase == .Idle and executable_blocks.len > 0) .Code else detected_phase;

        if (effective_phase == .Idle) {
            try result.addError(self.allocator, "No valid phase marker detected and no code blocks");
            return result;
        }
        result.phase = effective_phase;

        // 4. 尝试状态转换
        const current_phase = self.state_machine.getCurrentPhase();
        if (current_phase != effective_phase) {
            self.state_machine.transitionTo(effective_phase, "AI响应触发") catch |err| {
                const allocated_msg = std.fmt.allocPrint(
                    self.allocator,
                    "Phase transition failed: {s}",
                    .{@errorName(err)},
                ) catch null;
                defer {
                    if (allocated_msg) |m| self.allocator.free(m);
                }
                const err_msg: []const u8 = allocated_msg orelse "Phase transition failed";
                try result.addError(self.allocator, err_msg);
                return result;
            };
        }

        // 5. 合并同语言代码块并执行
        self.mergeAndExecute(&result, executable_blocks);

        // 6. 设置执行结果
        result.success = result.errors.items.len == 0 and result.executed_blocks > 0;
        const end_time = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        result.duration_ms = @intCast(end_time - start_time);

        return result;
    }

    /// 合并执行代码块 — 合并同语言代码块后执行，供外部直接调用
    pub fn executeBlocksMerged(
        self: *ExecutionEngine,
        blocks: []const ScriptBlock,
    ) ExecutionEngineError!ExecutionEngineResult {
        const start_time = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        var result = ExecutionEngineResult.init(self.allocator);
        errdefer result.deinit(self.allocator);

        self.mergeAndExecute(&result, blocks);

        result.success = result.errors.items.len == 0 and result.executed_blocks > 0;
        const end_time = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
        result.duration_ms = @intCast(end_time - start_time);

        return result;
    }

    /// Internal: merge same-language code blocks and execute them
    fn mergeAndExecute(
        self: *ExecutionEngine,
        result: *ExecutionEngineResult,
        blocks: []const ScriptBlock,
    ) void {
        var grouped = block_merger.groupBlocks(self.allocator, blocks) catch |err| {
            std.log.warn("Failed to group blocks: {}", .{err});
            return;
        };
        defer block_merger.deinitGroupedBlocks(&grouped, self.allocator);

        if (grouped.python_code.items.len > 0) {
            self.executeAndRecord(result, .Python, grouped.python_code.items) catch |err| {
                std.log.warn("Python execution record failed: {}", .{err});
            };
        }
        if (grouped.js_code.items.len > 0) {
            self.executeAndRecord(result, .JavaScript, grouped.js_code.items) catch |err| {
                std.log.warn("JavaScript execution record failed: {}", .{err});
            };
        }
        for (grouped.other.items) |item| {
            self.executeAndRecord(result, item.lang, item.code) catch |err| {
                std.log.warn("{s} execution record failed: {}", .{ item.lang.toString(), err });
            };
        }
    }

    /// 执行代码并记录结果（内部辅助方法）
    fn executeAndRecord(
        self: *ExecutionEngine,
        result: *ExecutionEngineResult,
        language: Language,
        code: []const u8,
    ) !void {
        const exec_result = self.execution_router.execute(.{
            .code = code,
            .language = language,
            .timeout_ms = 30000,
            .working_dir = null,
        }) catch |err| {
            const err_msg = std.fmt.allocPrint(
                self.allocator,
                "执行失败 ({s}): {s}",
                .{ language.toString(), @errorName(err) },
            ) catch return;
            defer self.allocator.free(err_msg);
            try result.addError(self.allocator, err_msg);
            if (result.exit_code == 0) result.exit_code = 1;
            return;
        };

        // 记录真实退出码（取首个非零）
        if (exec_result.exit_code != 0 and result.exit_code == 0) {
            result.exit_code = @truncate(exec_result.exit_code);
        }

        if (exec_result.stdout.len > 0) {
            try result.addOutput(self.allocator, exec_result.stdout);
        }
        if (exec_result.stderr.len > 0) {
            try result.addError(self.allocator, exec_result.stderr);
        }
        if (exec_result.success) {
            result.executed_blocks += 1;
        }

        // Free directly via the result's allocator to isolate the issue
        if (!exec_result.consumed) {
            if (exec_result.stdout.len > 0) exec_result.allocator.free(exec_result.stdout);
            if (exec_result.stderr.len > 0) exec_result.allocator.free(exec_result.stderr);
        }
    }

    /// 获取当前状态
    pub fn getCurrentPhase(self: ExecutionEngine) Phase {
        return self.state_machine.getCurrentPhase();
    }

    /// 获取当前选择的语言
    pub fn getCurrentLanguage(self: ExecutionEngine) Language {
        return self.state_machine.getCurrentLanguage();
    }

    /// 设置当前语言（用户手动选择）
    pub fn setLanguage(self: *ExecutionEngine, language: Language) void {
        self.state_machine.setLanguage(language);
    }

    /// 手动转换阶段
    pub fn transitionToPhase(
        self: *ExecutionEngine,
        phase: Phase,
        reason: []const u8,
    ) ExecutionEngineError!void {
        self.state_machine.transitionTo(phase, reason) catch |err| {
            return switch (err) {
                error.InvalidTransition => ExecutionEngineError.InvalidPhase,
                error.OutOfMemory => ExecutionEngineError.OutOfMemory,
                else => ExecutionEngineError.InvalidPhase,
            };
        };
    }

    /// 设置主题
    pub fn setTopic(self: *ExecutionEngine, topic: []const u8) !void {
        try self.state_machine.setTopic(topic);
    }

    /// 获取主题
    pub fn getTopic(self: ExecutionEngine) []const u8 {
        return self.state_machine.getTopic();
    }

    /// 获取工作区摘要
    pub fn getWorkspaceSummary(self: ExecutionEngine) ExecutionEngineError![]const u8 {
        return self.workspace_manager.getWorkspaceSummary(self.allocator) catch {
            return ExecutionEngineError.WorkspaceNotSet;
        };
    }

    /// 打印引擎状态
    pub fn printStatus(self: ExecutionEngine) void {
        std.debug.print("\n========================================\n", .{});
        std.debug.print("⚙️  执行引擎状态\n", .{});
        std.debug.print("========================================\n", .{});

        self.state_machine.printStatus();

        if (self.workspace_manager.hasWorkspace()) {
            std.debug.print("\n📁 工作区: 已加载\n", .{});
        } else {
            std.debug.print("\n📁 工作区: 未设置\n", .{});
        }

        std.debug.print("========================================\n", .{});
    }
};
