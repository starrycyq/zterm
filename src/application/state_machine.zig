const std = @import("std");
const Phase = @import("../domain/phase.zig").Phase;
const State = @import("../domain/state.zig").State;
const Language = @import("../domain/language.zig").Language;

/// 状态转换事件
pub const TransitionEvent = struct {
    from: Phase, // 起始阶段
    to: Phase, // 目标阶段
    reason: []const u8, // 转换原因
    timestamp: i64, // 转换时间

    pub fn init(io: std.Io, from: Phase, to: Phase, reason: []const u8) TransitionEvent {
        return .{
            .from = from,
            .to = to,
            .reason = reason,
            .timestamp = std.Io.Timestamp.now(io, .real).toMilliseconds(),
        };
    }
};

/// 状态机错误类型
pub const StateMachineError = error{
    InvalidTransition, // 无效的状态转换
    StateNotInitialized, // 状态未初始化
    LanguageConstraintViolation, // 违反语言约束
    OutOfMemory, // 内存不足
};

/// 状态机回调函数类型
pub const StateChangeCallback = *const fn (event: TransitionEvent, userdata: ?*anyopaque) void;

/// 增强型状态机
/// 管理工作流状态转换，强制执行语言约束
pub const StateMachine = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    state: State, // 当前状态
    history: std.ArrayList(TransitionEvent), // 转换历史
    on_state_change: ?StateChangeCallback, // 状态变化回调
    callback_userdata: ?*anyopaque, // 回调用户数据

    /// 初始化状态机
    pub fn init(allocator: std.mem.Allocator, io: std.Io) !StateMachine {
        return StateMachine{
            .allocator = allocator,
            .io = io,
            .state = try State.init(allocator),
            .history = std.ArrayList(TransitionEvent).empty,
            .on_state_change = null,
            .callback_userdata = null,
        };
    }

    /// 释放状态机资源
    pub fn deinit(self: *StateMachine) void {
        self.state.deinit(self.allocator);
        self.history.deinit(self.allocator);
    }

    /// 设置状态变化回调
    pub fn setOnStateChange(
        self: *StateMachine,
        callback: StateChangeCallback,
        userdata: ?*anyopaque,
    ) void {
        self.on_state_change = callback;
        self.callback_userdata = userdata;
    }

    /// 获取当前阶段
    pub fn getCurrentPhase(self: StateMachine) Phase {
        return self.state.current_phase;
    }

    /// 获取当前状态
    pub fn getState(self: StateMachine) State {
        return self.state;
    }

    /// 获取当前选择的语言
    pub fn getCurrentLanguage(self: StateMachine) Language {
        return self.state.language;
    }

    /// 设置当前语言（用户手动选择）
    pub fn setLanguage(self: *StateMachine, language: Language) void {
        self.state.setLanguage(language);
    }

    /// 检查语言是否有效（已选择）
    pub fn isLanguageSelected(self: StateMachine) bool {
        return self.state.language != .Unknown;
    }

    /// 尝试转换到目标阶段
    /// @param target_phase 目标阶段
    /// @param reason 转换原因
    /// @return 转换成功返回true，失败返回错误
    pub fn transitionTo(
        self: *StateMachine,
        target_phase: Phase,
        reason: []const u8,
    ) StateMachineError!void {
        const current_phase = self.state.current_phase;

        // 检查转换是否有效
        if (!current_phase.canTransitionTo(target_phase)) {
            return StateMachineError.InvalidTransition;
        }

        // 执行转换
        self.state.setPhase(target_phase);

        // 记录转换事件
        const event = TransitionEvent.init(self.io, current_phase, target_phase, reason);
        try self.history.append(self.allocator, event);

        // 触发回调
        if (self.on_state_change) |callback| {
            callback(event, self.callback_userdata);
        }
    }

    /// 强制转换到目标阶段（跳过有效性检查）
    /// 用于错误恢复等特殊情况
    pub fn forceTransitionTo(
        self: *StateMachine,
        target_phase: Phase,
        reason: []const u8,
    ) !void {
        const current_phase = self.state.current_phase;

        // 执行转换
        self.state.setPhase(target_phase);

        // 记录转换事件
        const event = TransitionEvent.init(self.io, current_phase, target_phase, reason);
        try self.history.append(self.allocator, event);

        // 触发回调
        if (self.on_state_change) |callback| {
            callback(event, self.callback_userdata);
        }
    }

    /// 设置主题
    pub fn setTopic(self: *StateMachine, topic: []const u8) !void {
        try self.state.setTopic(self.allocator, topic);
    }

    /// 获取主题
    pub fn getTopic(self: StateMachine) []const u8 {
        return self.state.topic orelse "";
    }

    /// 增加迭代次数
    pub fn incrementIteration(self: *StateMachine) void {
        _ = self.state.incrementIteration();
    }

    /// 获取当前迭代次数
    pub fn getIterationCount(self: StateMachine) u32 {
        return self.state.iteration_count;
    }

    /// 设置最后执行的脚本
    pub fn setLastScript(self: *StateMachine, script: []const u8) !void {
        try self.state.setLastScript(self.allocator, script);
    }

    /// 设置错误信息
    pub fn setError(self: *StateMachine, error_msg: []const u8) !void {
        try self.state.setLastError(self.allocator, error_msg);
    }

    /// 清除错误信息
    pub fn clearError(self: *StateMachine) void {
        if (self.state.last_error) |old| {
            self.allocator.free(old);
        }
        self.state.last_error = null;
    }

    /// 检查是否有错误
    pub fn hasError(self: StateMachine) bool {
        return self.state.hasError();
    }

    /// 获取错误信息
    pub fn getError(self: StateMachine) []const u8 {
        return self.state.last_error orelse "";
    }

    /// 重置状态机
    pub fn reset(self: *StateMachine) !void {
        self.state.reset(self.allocator);
        self.history.clearRetainingCapacity();
    }

    /// 获取转换历史
    pub fn getHistory(self: StateMachine) []const TransitionEvent {
        return self.history.items;
    }

    /// 获取可能的下一个阶段
    pub fn getPossibleNextPhases(self: StateMachine) []const Phase {
        return self.state.current_phase.getPossibleNextPhases();
    }

    /// 检查是否可以转换到目标阶段
    pub fn canTransitionTo(self: StateMachine, target_phase: Phase) bool {
        return self.state.current_phase.canTransitionTo(target_phase);
    }

    /// 获取当前阶段的描述
    pub fn getCurrentPhaseDescription(self: StateMachine) []const u8 {
        return self.state.current_phase.getDescription();
    }

    /// 获取当前阶段的显示名称
    pub fn getCurrentPhaseDisplayName(self: StateMachine) []const u8 {
        return self.state.current_phase.getDisplayName();
    }

    /// 检查是否是终止阶段
    pub fn isInTerminalPhase(self: StateMachine) bool {
        return self.state.current_phase.isTerminal();
    }

    /// 打印当前状态信息（用于调试）
    pub fn printStatus(self: StateMachine) void {
        std.debug.print("\n========================================\n", .{});
        std.debug.print("📊 状态机状态\n", .{});
        std.debug.print("========================================\n", .{});
        std.debug.print("当前阶段: {s} ({s})\n", .{
            self.getCurrentPhaseDisplayName(),
            self.state.current_phase.toString(),
        });
        std.debug.print("阶段描述: {s}\n", .{self.getCurrentPhaseDescription()});
        std.debug.print("强制语言: {s}\n", .{self.state.language.toString()});
        std.debug.print("当前主题: {s}\n", .{self.state.topic orelse "(无)"});
        std.debug.print("当前轮次: {d}\n", .{self.state.iteration_count});

        if (self.hasError()) {
            std.debug.print("❌ 错误信息: {s}\n", .{self.state.last_error orelse ""});
        }

        const next_phases = self.getPossibleNextPhases();
        std.debug.print("\n可能的下一个阶段:\n", .{});
        for (next_phases) |phase| {
            std.debug.print("  → {s}\n", .{phase.toString()});
        }

        std.debug.print("========================================\n", .{});
    }
};

test "StateMachine init defaults" {
    const sm = try StateMachine.init(std.testing.allocator, std.testing.io);
    defer {
        var s = sm;
        s.deinit();
    }
    try std.testing.expectEqual(Phase.Idle, sm.getCurrentPhase());
    try std.testing.expect(!sm.hasError());
    try std.testing.expectEqual(@as(u32, 0), sm.getIterationCount());
}

test "StateMachine setTopic and getTopic" {
    var sm = try StateMachine.init(std.testing.allocator, std.testing.io);
    defer sm.deinit();

    try sm.setTopic("build system");
    try std.testing.expectEqualStrings("build system", sm.getTopic());

    // Replace topic
    try sm.setTopic("web server");
    try std.testing.expectEqualStrings("web server", sm.getTopic());
}

test "StateMachine setError and clearError" {
    var sm = try StateMachine.init(std.testing.allocator, std.testing.io);
    defer sm.deinit();

    try std.testing.expect(!sm.hasError());
    try sm.setError("compile failed");
    try std.testing.expect(sm.hasError());
    try std.testing.expectEqualStrings("compile failed", sm.getError());

    sm.clearError();
    try std.testing.expect(!sm.hasError());
    try std.testing.expectEqualStrings("", sm.getError());
}

test "StateMachine incrementIteration" {
    var sm = try StateMachine.init(std.testing.allocator, std.testing.io);
    defer sm.deinit();

    sm.incrementIteration();
    sm.incrementIteration();
    try std.testing.expectEqual(@as(u32, 2), sm.getIterationCount());
}

test "StateMachine setLanguage" {
    var sm = try StateMachine.init(std.testing.allocator, std.testing.io);
    defer sm.deinit();

    try std.testing.expect(!sm.isLanguageSelected());
    sm.setLanguage(.Zig);
    try std.testing.expect(sm.isLanguageSelected());
    try std.testing.expectEqual(Language.Zig, sm.getCurrentLanguage());
}

test "StateMachine reset clears all state" {
    var sm = try StateMachine.init(std.testing.allocator, std.testing.io);
    defer sm.deinit();

    try sm.setTopic("test topic");
    try sm.setError("some error");
    sm.incrementIteration();

    try sm.reset();

    try std.testing.expectEqual(Phase.Idle, sm.getCurrentPhase());
    try std.testing.expect(!sm.hasError());
    try std.testing.expectEqual(@as(u32, 0), sm.getIterationCount());
}
