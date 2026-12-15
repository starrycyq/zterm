const std = @import("std");

/// 工作流阶段枚举
/// ZTerm的核心工作流程分为多个阶段，每个阶段有特定的目标和语言约束
pub const Phase = enum {
    Idle, // 空闲状态 - 等待用户输入
    Init, // 初始化阶段 - 设置项目环境
    Plan, // 规划阶段 - 制定执行计划
    Tool, // 工具阶段 - 执行工具操作
    Explore, // 探索阶段 - 分析项目结构
    Code, // 编码阶段 - 编写代码
    Test, // 测试阶段 - 运行测试
    Fix, // 修复阶段 - 修复问题
    Review, // 审查阶段 - 代码审查
    Ask, // 询问阶段 - 向用户提问
    Done, // 完成阶段 - 任务完成

    /// 从字符串解析阶段
    pub fn fromString(s: []const u8) Phase {
        // 支持多种格式：大写、小写、首字母大写
        if (std.mem.eql(u8, s, "IDLE") or std.mem.eql(u8, s, "idle") or std.mem.eql(u8, s, "Idle")) return .Idle;
        if (std.mem.eql(u8, s, "INIT") or std.mem.eql(u8, s, "init") or std.mem.eql(u8, s, "Init")) return .Init;
        if (std.mem.eql(u8, s, "PLAN") or std.mem.eql(u8, s, "plan") or std.mem.eql(u8, s, "Plan")) return .Plan;
        if (std.mem.eql(u8, s, "TOOL") or std.mem.eql(u8, s, "tool") or std.mem.eql(u8, s, "Tool")) return .Tool;
        if (std.mem.eql(u8, s, "EXPLORE") or std.mem.eql(u8, s, "explore") or std.mem.eql(u8, s, "Explore")) return .Explore;
        if (std.mem.eql(u8, s, "CODE") or std.mem.eql(u8, s, "code") or std.mem.eql(u8, s, "Code")) return .Code;
        if (std.mem.eql(u8, s, "TEST") or std.mem.eql(u8, s, "test") or std.mem.eql(u8, s, "Test")) return .Test;
        if (std.mem.eql(u8, s, "FIX") or std.mem.eql(u8, s, "fix") or std.mem.eql(u8, s, "Fix")) return .Fix;
        if (std.mem.eql(u8, s, "REVIEW") or std.mem.eql(u8, s, "review") or std.mem.eql(u8, s, "Review")) return .Review;
        if (std.mem.eql(u8, s, "ASK") or std.mem.eql(u8, s, "ask") or std.mem.eql(u8, s, "Ask")) return .Ask;
        if (std.mem.eql(u8, s, "DONE") or std.mem.eql(u8, s, "done") or std.mem.eql(u8, s, "Done")) return .Done;
        return .Idle;
    }

    /// 转换为字符串（大写格式，用于标识符）
    pub fn toString(self: Phase) []const u8 {
        return switch (self) {
            .Idle => "IDLE",
            .Init => "INIT",
            .Plan => "PLAN",
            .Tool => "TOOL",
            .Explore => "EXPLORE",
            .Code => "CODE",
            .Test => "TEST",
            .Fix => "FIX",
            .Review => "REVIEW",
            .Ask => "ASK",
            .Done => "DONE",
        };
    }

    /// 获取阶段的显示名称（用于UI展示）
    pub fn getDisplayName(self: Phase) []const u8 {
        return switch (self) {
            .Idle => "空闲",
            .Init => "初始化",
            .Plan => "规划",
            .Tool => "工具",
            .Explore => "探索",
            .Code => "编码",
            .Test => "测试",
            .Fix => "修复",
            .Review => "审查",
            .Ask => "询问",
            .Done => "完成",
        };
    }

    /// 获取阶段的描述
    pub fn getDescription(self: Phase) []const u8 {
        return switch (self) {
            .Idle => "等待用户输入",
            .Init => "初始化项目环境",
            .Plan => "制定执行计划",
            .Tool => "执行工具操作",
            .Explore => "分析项目结构",
            .Code => "编写代码",
            .Test => "运行测试",
            .Fix => "修复问题",
            .Review => "代码审查",
            .Ask => "向用户提问",
            .Done => "任务完成",
        };
    }

    /// 检查阶段是否允许转换到目标阶段
    pub fn canTransitionTo(self: Phase, target: Phase) bool {
        // 定义允许的状态转换
        return switch (self) {
            .Idle => target == .Init or target == .Plan or target == .Explore or target == .Code or target == .Ask or target == .Done,
            .Init => target == .Plan or target == .Explore or target == .Ask or target == .Idle,
            .Plan => target == .Tool or target == .Explore or target == .Code or target == .Ask or target == .Idle,
            .Tool => target == .Explore or target == .Code or target == .Test or target == .Ask or target == .Idle,
            .Explore => target == .Plan or target == .Code or target == .Ask or target == .Idle,
            .Code => target == .Test or target == .Review or target == .Ask or target == .Idle,
            .Test => target == .Fix or target == .Review or target == .Code or target == .Ask or target == .Idle,
            .Fix => target == .Test or target == .Code or target == .Ask or target == .Idle,
            .Review => target == .Code or target == .Test or target == .Done or target == .Ask or target == .Idle,
            .Ask => target == .Plan or target == .Code or target == .Idle or target == .Done,
            .Done => target == .Idle or target == .Init,
        };
    }

    /// 获取所有可能的下一个阶段
    pub fn getPossibleNextPhases(self: Phase) []const Phase {
        return switch (self) {
            .Idle => &[_]Phase{ .Init, .Plan, .Explore, .Code, .Ask, .Done },
            .Init => &[_]Phase{ .Plan, .Explore, .Ask, .Idle },
            .Plan => &[_]Phase{ .Tool, .Explore, .Code, .Ask, .Idle },
            .Tool => &[_]Phase{ .Explore, .Code, .Test, .Ask, .Idle },
            .Explore => &[_]Phase{ .Plan, .Code, .Ask, .Idle },
            .Code => &[_]Phase{ .Test, .Review, .Ask, .Idle },
            .Test => &[_]Phase{ .Fix, .Review, .Code, .Ask, .Idle },
            .Fix => &[_]Phase{ .Test, .Code, .Ask, .Idle },
            .Review => &[_]Phase{ .Code, .Test, .Done, .Ask, .Idle },
            .Ask => &[_]Phase{ .Plan, .Code, .Idle, .Done },
            .Done => &[_]Phase{ .Idle, .Init },
        };
    }

    /// 检查是否是终止阶段
    pub fn isTerminal(self: Phase) bool {
        return self == .Done or self == .Idle;
    }

    /// 获取所有阶段列表
    pub fn getAllPhases() []const Phase {
        return &[_]Phase{
            .Idle, .Init, .Plan, .Tool,   .Explore,
            .Code, .Test, .Fix,  .Review, .Ask,
            .Done,
        };
    }
};

test "Phase.fromString case-insensitive" {
    try std.testing.expectEqual(Phase.Idle, Phase.fromString("IDLE"));
    try std.testing.expectEqual(Phase.Idle, Phase.fromString("idle"));
    try std.testing.expectEqual(Phase.Init, Phase.fromString("Init"));
    try std.testing.expectEqual(Phase.Done, Phase.fromString("DONE"));
    try std.testing.expectEqual(Phase.Idle, Phase.fromString("unknown"));
}

test "Phase.toString roundtrip" {
    const phases = Phase.getAllPhases();
    for (phases) |p| {
        try std.testing.expectEqual(p, Phase.fromString(p.toString()));
    }
}

test "Phase.canTransitionTo Idle transitions" {
    try std.testing.expect(Phase.Idle.canTransitionTo(.Init));
    try std.testing.expect(Phase.Idle.canTransitionTo(.Plan));
    try std.testing.expect(Phase.Idle.canTransitionTo(.Code));
    try std.testing.expect(Phase.Idle.canTransitionTo(.Explore));
    try std.testing.expect(!Phase.Idle.canTransitionTo(.Test));
    try std.testing.expect(!Phase.Idle.canTransitionTo(.Fix));
}

test "Phase.canTransitionTo Done can restart" {
    try std.testing.expect(Phase.Done.canTransitionTo(.Idle));
    try std.testing.expect(Phase.Done.canTransitionTo(.Init));
    try std.testing.expect(!Phase.Done.canTransitionTo(.Code));
}

test "Phase.isTerminal" {
    try std.testing.expect(Phase.Done.isTerminal());
    try std.testing.expect(Phase.Idle.isTerminal());
    try std.testing.expect(!Phase.Code.isTerminal());
    try std.testing.expect(!Phase.Plan.isTerminal());
}

test "Phase.getPossibleNextPhases matches canTransitionTo" {
    const phases = Phase.getAllPhases();
    for (phases) |from| {
        const next = from.getPossibleNextPhases();
        for (next) |target| {
            try std.testing.expect(from.canTransitionTo(target));
        }
        // Verify that phases NOT in next cannot be transitioned to
        for (phases) |other| {
            const allowed = for (next) |n| {
                if (n == other) break true;
            } else false;
            try std.testing.expectEqual(allowed, from.canTransitionTo(other));
        }
    }
}
