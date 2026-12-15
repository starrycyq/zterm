const std = @import("std");
const Phase = @import("./phase.zig").Phase;
const Language = @import("./language.zig").Language;

pub const StateError = error{
    InvalidTransition,
    InvalidPhase,
    OutOfMemory,
    InvalidState,
};

pub const State = struct {
    current_phase: Phase,
    previous_phase: ?Phase,
    topic: ?[]const u8,
    last_script: ?[]const u8,
    last_error: ?[]const u8,
    language: Language,
    iteration_count: u32,
    max_iterations: u32,
    is_paused: bool,
    is_completed: bool,

    const MAX_ITERATIONS: u32 = 100;

    pub fn init(allocator: std.mem.Allocator) !State {
        _ = allocator;
        return .{
            .current_phase = .Idle,
            .previous_phase = null,
            .topic = null,
            .last_script = null,
            .last_error = null,
            .language = .Unknown,
            .iteration_count = 0,
            .max_iterations = MAX_ITERATIONS,
            .is_paused = false,
            .is_completed = false,
        };
    }

    pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
        if (self.topic) |s| allocator.free(s);
        if (self.last_script) |s| allocator.free(s);
        if (self.last_error) |s| allocator.free(s);
    }

    pub fn transitionTo(self: *State, new_phase: Phase) StateError!void {
        if (!self.current_phase.canTransitionTo(new_phase)) {
            return StateError.InvalidTransition;
        }

        self.previous_phase = self.current_phase;
        self.current_phase = new_phase;
    }

    pub fn setPhase(self: *State, new_phase: Phase) void {
        self.previous_phase = self.current_phase;
        self.current_phase = new_phase;
    }

    pub fn setLanguage(self: *State, lang: Language) void {
        self.language = lang;
    }

    pub fn getPhase(self: State) Phase {
        return self.current_phase;
    }

    pub fn setTopic(self: *State, allocator: std.mem.Allocator, new_topic: []const u8) !void {
        if (self.topic) |old| allocator.free(old);
        self.topic = try allocator.dupe(u8, new_topic);
    }

    pub fn setLastScript(self: *State, allocator: std.mem.Allocator, script: []const u8) !void {
        if (self.last_script) |old| allocator.free(old);
        self.last_script = try allocator.dupe(u8, script);
    }

    pub fn setLastError(self: *State, allocator: std.mem.Allocator, err_msg: []const u8) !void {
        if (self.last_error) |old| allocator.free(old);
        self.last_error = try allocator.dupe(u8, err_msg);
    }

    pub fn incrementIteration(self: *State) bool {
        if (self.iteration_count >= self.max_iterations) {
            return false;
        }
        self.iteration_count += 1;
        return true;
    }

    pub fn resetIteration(self: *State) void {
        self.iteration_count = 0;
    }

    pub fn pause(self: *State) void {
        self.is_paused = true;
    }

    pub fn resumeExecution(self: *State) void {
        self.is_paused = false;
    }

    pub fn complete(self: *State) void {
        self.is_completed = true;
        self.previous_phase = self.current_phase;
        self.current_phase = .Done;
    }

    pub fn reset(self: *State, allocator: std.mem.Allocator) void {
        if (self.topic) |s| allocator.free(s);
        if (self.last_script) |s| allocator.free(s);
        if (self.last_error) |s| allocator.free(s);

        self.topic = null;
        self.last_script = null;
        self.last_error = null;
        self.current_phase = .Idle;
        self.previous_phase = null;
        self.iteration_count = 0;
        self.is_paused = false;
        self.is_completed = false;
    }

    pub fn canProceed(self: *State) bool {
        return !self.is_paused and !self.is_completed;
    }

    pub fn isAtMaxIterations(self: *State) bool {
        return self.iteration_count >= self.max_iterations;
    }

    pub fn getPhaseDescription(self: State) []const u8 {
        return self.current_phase.getDescription();
    }

    pub fn hasError(self: State) bool {
        if (self.last_error) |s| return s.len > 0;
        return false;
    }
};

pub const AppState = struct {
    allocator_internal: std.mem.Allocator,
    current_phase: Phase,
    workspace_path: ?[]const u8,
    current_file: ?[]const u8,
    messages: std.ArrayList([]const u8),
    state: State,

    pub fn init(allocator: std.mem.Allocator) !AppState {
        return .{
            .allocator_internal = allocator,
            .current_phase = .Idle,
            .workspace_path = null,
            .current_file = null,
            .messages = std.ArrayList([]const u8).empty,
            .state = try State.init(allocator),
        };
    }

    pub fn deinit(self: *AppState) void {
        if (self.workspace_path) |path| {
            self.allocator_internal.free(path);
        }
        if (self.current_file) |file| {
            self.allocator_internal.free(file);
        }
        for (self.messages.items) |msg| {
            self.allocator_internal.free(msg);
        }
        self.messages.deinit(self.allocator_internal);
        self.state.deinit(self.allocator_internal);
    }

    pub fn setWorkspacePath(self: *AppState, path: []const u8) !void {
        if (self.workspace_path) |old_path| {
            self.allocator_internal.free(old_path);
        }
        self.workspace_path = try self.allocator_internal.dupe(u8, path);
    }

    pub fn setCurrentFile(self: *AppState, file: []const u8) !void {
        if (self.current_file) |old_file| {
            self.allocator_internal.free(old_file);
        }
        self.current_file = try self.allocator_internal.dupe(u8, file);
    }

    pub fn addMessage(self: *AppState, message: []const u8) !void {
        const msg_copy = try self.allocator_internal.dupe(u8, message);
        try self.messages.append(self.allocator_internal, msg_copy);
    }

    pub fn clearMessages(self: *AppState) void {
        for (self.messages.items) |msg| {
            self.allocator_internal.free(msg);
        }
        self.messages.clearRetainingCapacity();
    }

    pub fn transitionPhase(self: *AppState, new_phase: Phase) !void {
        try self.state.transitionTo(new_phase);
        self.current_phase = new_phase;
    }
};

test "State init defaults" {
    const s = try State.init(std.testing.allocator);
    try std.testing.expectEqual(Phase.Idle, s.current_phase);
    try std.testing.expectEqual(@as(?Phase, null), s.previous_phase);
    try std.testing.expectEqual(@as(?[]const u8, null), s.topic);
    try std.testing.expectEqual(@as(?[]const u8, null), s.last_script);
    try std.testing.expectEqual(@as(?[]const u8, null), s.last_error);
    try std.testing.expectEqual(Language.Unknown, s.language);
    try std.testing.expectEqual(@as(u32, 0), s.iteration_count);
    try std.testing.expectEqual(@as(u32, 100), s.max_iterations);
    try std.testing.expect(!s.is_paused);
    try std.testing.expect(!s.is_completed);
}

test "State setTopic allocates and replaces" {
    var s = try State.init(std.testing.allocator);
    defer s.deinit(std.testing.allocator);

    try s.setTopic(std.testing.allocator, "hello");
    try std.testing.expectEqualStrings("hello", s.topic.?);

    // Replace frees old, sets new
    try s.setTopic(std.testing.allocator, "world");
    try std.testing.expectEqualStrings("world", s.topic.?);
}

test "State setLastError and hasError" {
    var s = try State.init(std.testing.allocator);
    defer s.deinit(std.testing.allocator);

    try std.testing.expect(!s.hasError());

    try s.setLastError(std.testing.allocator, "something broke");
    try std.testing.expect(s.hasError());
    try std.testing.expectEqualStrings("something broke", s.last_error.?);
}

test "State deinit frees all optional strings" {
    var s = try State.init(std.testing.allocator);
    try s.setTopic(std.testing.allocator, "topic");
    try s.setLastScript(std.testing.allocator, "script");
    try s.setLastError(std.testing.allocator, "error");
    // Should not leak — deinit frees all three
    s.deinit(std.testing.allocator);
}

test "State reset clears everything" {
    var s = try State.init(std.testing.allocator);
    defer s.deinit(std.testing.allocator);

    try s.setTopic(std.testing.allocator, "t");
    s.iteration_count = 50;
    s.is_paused = true;

    s.reset(std.testing.allocator);

    try std.testing.expectEqual(@as(?[]const u8, null), s.topic);
    try std.testing.expectEqual(@as(u32, 0), s.iteration_count);
    try std.testing.expect(!s.is_paused);
    try std.testing.expectEqual(Phase.Idle, s.current_phase);
}

test "State incrementIteration respects max" {
    var s = try State.init(std.testing.allocator);
    defer s.deinit(std.testing.allocator);

    s.iteration_count = 99;
    try std.testing.expect(s.incrementIteration()); // 100 == max
    try std.testing.expect(!s.incrementIteration()); // over max
    try std.testing.expect(s.isAtMaxIterations());
}

test "State canProceed respects pause and complete" {
    var s = try State.init(std.testing.allocator);
    defer s.deinit(std.testing.allocator);

    try std.testing.expect(s.canProceed());
    s.pause();
    try std.testing.expect(!s.canProceed());
    s.resumeExecution();
    try std.testing.expect(s.canProceed());
    s.complete();
    try std.testing.expect(!s.canProceed());
    try std.testing.expectEqual(Phase.Done, s.current_phase);
}

test "AppState setWorkspacePath and setCurrentFile" {
    var a = try AppState.init(std.testing.allocator);
    defer a.deinit();

    try a.setWorkspacePath("/tmp/project");
    try std.testing.expectEqualStrings("/tmp/project", a.workspace_path.?);

    try a.setCurrentFile("/tmp/project/main.zig");
    try std.testing.expectEqualStrings("/tmp/project/main.zig", a.current_file.?);

    // Replace frees old
    try a.setWorkspacePath("/new/path");
    try std.testing.expectEqualStrings("/new/path", a.workspace_path.?);
}

test "AppState addMessage and clearMessages" {
    var a = try AppState.init(std.testing.allocator);
    defer a.deinit();

    try a.addMessage("hello");
    try a.addMessage("world");
    try std.testing.expectEqual(@as(usize, 2), a.messages.items.len);
    try std.testing.expectEqualStrings("hello", a.messages.items[0]);
    try std.testing.expectEqualStrings("world", a.messages.items[1]);

    a.clearMessages();
    try std.testing.expectEqual(@as(usize, 0), a.messages.items.len);
}
