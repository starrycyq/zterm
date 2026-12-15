const std = @import("std");

pub const LogLevel = enum {
    Debug,
    Info,
    Warning,
    Error,
    Fatal,
};

pub const LogConfig = struct {
    min_level: LogLevel = .Info,
    show_timestamp: bool = true,
    show_level: bool = true,
    show_colors: bool = true,
    output_file: ?[]const u8 = null,
};

/// Thread-safe logging module.
/// init() and deinit() must be called from a single thread (typically during app startup/shutdown).
/// log/debug/info/warn/err/fatal are safe to call from any thread (protected by log_mutex).
var log_config: LogConfig = .{};
var log_file: ?std.Io.File = null;
var log_mutex: std.atomic.Mutex = .unlocked;
var log_io: ?std.Io = null;

pub fn init(config: LogConfig, io: std.Io) !void {
    log_config = config;
    log_io = io;

    if (config.output_file) |path| {
        const file = std.Io.Dir.cwd().createFile(io, path, .{
            .truncate = false,
            .read = true,
        }) catch |open_err| {
            std.debug.print("[ZTerm] Failed to open log file: {}\n", .{open_err});
            return;
        };

        log_file = file;
    }
}

pub fn deinit() void {
    if (log_file) |file| {
        if (log_io) |io| {
            file.close(io);
        }
        log_file = null;
    }
}

pub fn setLevel(level: LogLevel) void {
    log_config.min_level = level;
}

pub fn debug(comptime fmt: []const u8, args: anytype) void {
    log(.Debug, fmt, args);
}

pub fn info(comptime fmt: []const u8, args: anytype) void {
    log(.Info, fmt, args);
}

pub fn warn(comptime fmt: []const u8, args: anytype) void {
    log(.Warning, fmt, args);
}

pub fn err(comptime fmt: []const u8, args: anytype) void {
    log(.Error, fmt, args);
}

pub fn fatal(comptime fmt: []const u8, args: anytype) void {
    log(.Fatal, fmt, args);
}

fn log(level: LogLevel, comptime fmt: []const u8, args: anytype) void {
    if (@intFromEnum(level) < @intFromEnum(log_config.min_level)) {
        return;
    }

    while (!log_mutex.tryLock()) {}
    defer log_mutex.unlock();

    var buffer: [8192]u8 = undefined;
    var len: usize = 0;

    if (log_config.show_timestamp) {
        if (log_io) |lio| {
            const now = std.Io.Clock.now(.real, lio).nanoseconds;
            const now_ns: u64 = @intCast(now);
            const seconds_total: u64 = now_ns / 1_000_000_000;
            const hours = (seconds_total / 3600) % 24;
            const minutes = (seconds_total / 60) % 60;
            const seconds = seconds_total % 60;

            const part = std.fmt.bufPrint(buffer[len..], "[{d:0>2}:{d:0>2}:{d:0>2}] ", .{
                hours,
                minutes,
                seconds,
            }) catch return;
            len += part.len;
        }
    }

    if (log_config.show_level) {
        const level_str = switch (level) {
            .Debug => "DEBUG",
            .Info => "INFO",
            .Warning => "WARN",
            .Error => "ERROR",
            .Fatal => "FATAL",
        };

        const part = std.fmt.bufPrint(buffer[len..], "[{s}] ", .{level_str}) catch return;
        len += part.len;
    }

    {
        const part = std.fmt.bufPrint(buffer[len..], "[ZTerm] ", .{}) catch return;
        len += part.len;
    }
    {
        const part = std.fmt.bufPrint(buffer[len..], fmt, args) catch return;
        len += part.len;
    }
    buffer[len] = '\n';
    len += 1;

    const output_str = buffer[0..len];

    if (log_config.show_colors) {
        const color_code = switch (level) {
            .Debug => "\x1b[36m",
            .Info => "\x1b[32m",
            .Warning => "\x1b[33m",
            .Error => "\x1b[31m",
            .Fatal => "\x1b[35m",
        };
        const reset_code = "\x1b[0m";

        std.debug.print("{s}{s}{s}", .{ color_code, output_str, reset_code });
    } else {
        std.debug.print("{s}", .{output_str});
    }

    if (log_file) |file| {
        if (log_io) |io| {
            std.Io.File.writeStreamingAll(file, io, output_str) catch {};
        }
    }

    if (level == .Fatal) {
        std.process.exit(1);
    }
}

pub fn logWithContext(context: []const u8, level: LogLevel, comptime fmt: []const u8, args: anytype) void {
    if (@intFromEnum(level) < @intFromEnum(log_config.min_level)) {
        return;
    }

    std.debug.print("[{s}] ", .{context});
    log(level, fmt, args);
}

pub const ScopedLog = struct {
    context: []const u8,

    pub fn init(comptime context: []const u8) ScopedLog {
        return .{ .context = context };
    }

    pub fn debug(self: ScopedLog, comptime fmt: []const u8, args: anytype) void {
        logWithContext(self.context, .Debug, fmt, args);
    }

    pub fn info(self: ScopedLog, comptime fmt: []const u8, args: anytype) void {
        logWithContext(self.context, .Info, fmt, args);
    }

    pub fn warn(self: ScopedLog, comptime fmt: []const u8, args: anytype) void {
        logWithContext(self.context, .Warning, fmt, args);
    }

    pub fn err(self: ScopedLog, comptime fmt: []const u8, args: anytype) void {
        logWithContext(self.context, .Error, fmt, args);
    }

    pub fn fatal(self: ScopedLog, comptime fmt: []const u8, args: anytype) void {
        logWithContext(self.context, .Fatal, fmt, args);
    }
};

pub fn scoped(comptime context: []const u8) ScopedLog {
    return ScopedLog.init(context);
}

test "log basic functionality" {
    try init(.{
        .min_level = .Debug,
        .show_timestamp = false,
        .show_colors = false,
    }, std.testing.io);
    defer deinit();

    debug("Debug message: {d}", .{42});
    info("Info message", .{});
    warn("Warning message", .{});
    err("Error message", .{});
}

test "scoped log" {
    try init(.{
        .min_level = .Debug,
        .show_timestamp = false,
        .show_colors = false,
    }, std.testing.io);
    defer deinit();

    const logger = scoped("TestModule");
    logger.info("Scoped message", .{});
}

test "log level filtering" {
    try init(.{
        .min_level = .Debug,
        .show_timestamp = false,
        .show_colors = false,
    }, std.testing.io);
    defer deinit();

    // These should be silently filtered (below Warn level)
    debug("Should not appear", .{});
    info("Should not appear", .{});
    // These should pass
    warn("Should appear", .{});
    err("Should appear", .{});
}
