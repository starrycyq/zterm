const std = @import("std");
const Language = @import("../../domain/language.zig").Language;

/// 执行结果
pub const ExecutionResult = struct {
    allocator: std.mem.Allocator,
    success: bool, // 是否执行成功
    stdout: []const u8, // 标准输出
    stderr: []const u8, // 标准错误
    exit_code: u32, // 退出代码
    language: Language, // 执行语言
    duration_ms: u64, // 执行时长(毫秒)
    consumed: bool = false, // Whether stdout/stderr ownership has been transferred

    /// 释放结果占用的内存
    pub fn deinit(self: *ExecutionResult) void {
        if (!self.consumed) {
            if (self.stdout.len > 0) self.allocator.free(self.stdout);
            if (self.stderr.len > 0) self.allocator.free(self.stderr);
        }
        self.consumed = true;
    }

    /// Transfer ownership of stdout/stderr to the caller.
    /// After calling this, deinit() will NOT free stdout/stderr.
    pub fn consume(self: *ExecutionResult) struct { stdout: []const u8, stderr: []const u8 } {
        self.consumed = true;
        return .{ .stdout = self.stdout, .stderr = self.stderr };
    }
};

/// Python代码执行器
pub const PythonExecutor = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    temp_dir: []const u8 = ".",
    owned_temp_dir: bool = false,

    /// Global atomic counter for generating unique temp file names
    var temp_file_counter: std.atomic.Value(u64) = std.atomic.Value(u64).init(0);

    /// Initialize Python executor
    pub fn init(allocator: std.mem.Allocator, io: std.Io) PythonExecutor {
        return .{ .allocator = allocator, .io = io };
    }

    /// Set the temp directory for temp files (takes ownership of a copy)
    pub fn setTempDir(self: *PythonExecutor, dir: []const u8) void {
        if (self.owned_temp_dir) self.allocator.free(self.temp_dir);
        self.temp_dir = self.allocator.dupe(u8, dir) catch return;
        self.owned_temp_dir = true;
    }

    /// Release resources
    pub fn deinit(self: *PythonExecutor) void {
        if (self.owned_temp_dir) self.allocator.free(self.temp_dir);
    }

    /// 执行Python代码
    pub fn executePythonCode(self: *PythonExecutor, code: []const u8) !ExecutionResult {
        const start_time = std.Io.Clock.now(.awake, self.io).toMilliseconds();

        const temp_file = try self.createPythonTempFile(code);
        defer {
            std.Io.Dir.cwd().deleteFile(self.io, temp_file) catch {};
            self.allocator.free(temp_file);
        }

        const result = try self.executeWithPython(temp_file);

        const end_time = std.Io.Clock.now(.awake, self.io).toMilliseconds();
        const duration_ms = if (end_time >= start_time) @as(u64, @intCast(end_time - start_time)) else 0;

        return ExecutionResult{
            .allocator = self.allocator,
            .success = result.term == .exited,
            .stdout = result.stdout,
            .stderr = result.stderr,
            .exit_code = if (result.term == .exited) @as(u32, result.term.exited) else 0,
            .language = .Python,
            .duration_ms = duration_ms,
        };
    }

    fn createPythonTempFile(self: *PythonExecutor, code: []const u8) ![]const u8 {
        const unique_id = temp_file_counter.fetchAdd(1, .monotonic);
        const file_name = std.fmt.allocPrint(self.allocator, "zterm_python_{d}.py", .{unique_id}) catch
            return error.OutOfMemory;

        const full_code = std.fmt.allocPrint(self.allocator, "#!/usr/bin/env python3\n" ++
            "# -*- coding: utf-8 -*-\n" ++
            "{s}\n", .{code}) catch return error.OutOfMemory;
        defer self.allocator.free(full_code);

        // Write temp file inside temp_dir
        const full_path = std.fs.path.join(self.allocator, &.{ self.temp_dir, file_name }) catch return error.OutOfMemory;
        self.allocator.free(file_name);

        var file = std.Io.Dir.cwd().createFile(self.io, full_path, .{}) catch return error.FileSystemError;
        defer file.close(self.io);

        try file.writeStreamingAll(self.io, full_code);
        return full_path;
    }

    fn executeWithPython(self: *PythonExecutor, file_path: []const u8) !ReadResult {
        var child = std.process.spawn(self.io, .{
            .argv = &.{ "python", file_path },
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        }) catch |err| {
            std.log.warn("Failed to spawn python: {}", .{err});
            return error.ExecutionFailed;
        };

        // Read output BEFORE waiting so pipes don't deadlock (buffer may fill)
        const stdout_buf = try readFileToBuffer(self.allocator, self.io, child.stdout.?, 10 * 1024 * 1024);
        const stderr_buf = try readFileToBuffer(self.allocator, self.io, child.stderr.?, 1024 * 1024);

        const term = try child.wait(self.io);

        return .{
            .stdout = stdout_buf,
            .stderr = stderr_buf,
            .term = term,
        };
    }

    pub fn checkPythonEnvironment(self: *PythonExecutor) bool {
        var child = std.process.spawn(self.io, .{
            .argv = &.{ "python", "--version" },
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        }) catch return false;

        const stdout_buf = readFileToBuffer(self.allocator, self.io, child.stdout.?, 1024) catch return false;
        defer self.allocator.free(stdout_buf);
        const stderr_buf = readFileToBuffer(self.allocator, self.io, child.stderr.?, 1024) catch return false;
        defer self.allocator.free(stderr_buf);

        const term = child.wait(self.io) catch return false;

        return term == .exited and term.exited == 0;
    }
};

const ReadResult = struct {
    stdout: []const u8,
    stderr: []const u8,
    term: std.process.Child.Term,
};

fn readFileToBuffer(allocator: std.mem.Allocator, io: std.Io, file: std.Io.File, max_bytes: usize) ![]const u8 {
    var buf: [8192]u8 = undefined;
    var result = std.ArrayList(u8).empty;
    errdefer result.deinit(allocator);
    while (result.items.len < max_bytes) {
        const max_read = @min(buf.len, max_bytes - result.items.len);
        const bytes = file.readStreaming(io, &[_][]u8{buf[0..max_read]}) catch break;
        if (bytes == 0) break;
        try result.appendSlice(allocator, buf[0..bytes]);
    }
    // Take ownership of the allocated memory by creating a fresh alloc + copy
    const owned = try allocator.dupe(u8, result.items);
    result.deinit(allocator);
    return owned;
}
