const std = @import("std");
const Language = @import("../../domain/language.zig").Language;

/// 解释器配置 - 定义每种语言的执行配置
pub const InterpreterConfig = struct {
    language: Language,
    command: []const u8,
    args: []const []const u8,
    file_extension: []const u8,
    supports_direct_execution: bool,
    max_output_bytes: usize,
    timeout_seconds: u32,

    // Cache for interpreter availability (lazily initialized)
    var availability_cache: std.AutoHashMap(Language, bool) = undefined;
    var cache_initialized: bool = false;
    var cache_mutex: std.atomic.Mutex = .unlocked;

    /// 获取Windows平台的配置
    pub fn getWindowsConfig(lang: Language) InterpreterConfig {
        return switch (lang) {
            .Python => .{
                .language = .Python,
                .command = "python",
                .args = &.{},
                .file_extension = ".py",
                .supports_direct_execution = false,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 30,
            },
            .Zig => .{
                .language = .Zig,
                .command = "zig",
                .args = &.{"run"},
                .file_extension = ".zig",
                .supports_direct_execution = true,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 60,
            },
            .JavaScript => .{
                .language = .JavaScript,
                .command = "node",
                .args = &.{},
                .file_extension = ".js",
                .supports_direct_execution = true,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 30,
            },
            .TypeScript => .{
                .language = .TypeScript,
                .command = "npx",
                .args = &.{"ts-node"},
                .file_extension = ".ts",
                .supports_direct_execution = false,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 60,
            },
            .Go => .{
                .language = .Go,
                .command = "go",
                .args = &.{"run"},
                .file_extension = ".go",
                .supports_direct_execution = true,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 60,
            },
            .Rust => .{
                .language = .Rust,
                .command = "rustc",
                .args = &.{ "--edition", "2021" },
                .file_extension = ".rs",
                .supports_direct_execution = false,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 120,
            },
            .Markdown => .{
                .language = .Markdown,
                .command = "",
                .args = &.{},
                .file_extension = ".md",
                .supports_direct_execution = false,
                .max_output_bytes = 0,
                .timeout_seconds = 0,
            },
            .C => .{
                .language = .C,
                .command = "gcc",
                .args = &.{},
                .file_extension = ".c",
                .supports_direct_execution = false,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 60,
            },
            .Cpp => .{
                .language = .Cpp,
                .command = "g++",
                .args = &.{},
                .file_extension = ".cpp",
                .supports_direct_execution = false,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 60,
            },
            .Java => .{
                .language = .Java,
                .command = "java",
                .args = &.{},
                .file_extension = ".java",
                .supports_direct_execution = false,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 60,
            },
            .HTML, .CSS, .JSON, .PlainText, .Ruby, .Shell => .{
                .language = lang,
                .command = "",
                .args = &.{},
                .file_extension = "",
                .supports_direct_execution = false,
                .max_output_bytes = 0,
                .timeout_seconds = 0,
            },
            .Unknown => .{
                .language = .Unknown,
                .command = "",
                .args = &.{},
                .file_extension = "",
                .supports_direct_execution = false,
                .max_output_bytes = 0,
                .timeout_seconds = 0,
            },
        };
    }

    /// 获取Linux/Mac平台的配置 (only difference: python3 instead of python)
    pub fn getUnixConfig(lang: Language) InterpreterConfig {
        // Reuse Windows config but override Python command
        if (lang == .Python) {
            return .{
                .language = .Python,
                .command = "python3",
                .args = &.{},
                .file_extension = ".py",
                .supports_direct_execution = false,
                .max_output_bytes = 10 * 1024 * 1024,
                .timeout_seconds = 30,
            };
        }
        return getWindowsConfig(lang);
    }

    /// 根据当前平台获取配置
    pub fn getConfig(lang: Language) InterpreterConfig {
        if (@import("builtin").os.tag == .windows) {
            return getWindowsConfig(lang);
        } else {
            return getUnixConfig(lang);
        }
    }

    /// 检查解释器是否可用（结果缓存，线程安全）
    pub fn isAvailable(self: InterpreterConfig, io: std.Io) bool {
        if (self.language == .Unknown or self.language == .Markdown) return false;
        if (self.command.len == 0) return false;

        // Initialize cache lazily (thread-safe)
        while (!cache_mutex.tryLock()) {}
        defer cache_mutex.unlock();

        if (!cache_initialized) {
            availability_cache = std.AutoHashMap(Language, bool).init(std.heap.page_allocator);
            cache_initialized = true;
        }

        // Check cache first
        if (availability_cache.get(self.language)) |cached| {
            return cached;
        }

        // Check by spawning a version check process
        const check_args = &.{ self.command, "--version" };
        var child = std.process.spawn(io, .{ .argv = check_args, .stdout = .ignore, .stderr = .ignore, .create_no_window = true }) catch {
            availability_cache.put(self.language, false) catch {};
            return false;
        };

        const term = child.wait(io) catch {
            availability_cache.put(self.language, false) catch {};
            return false;
        };

        const available = term == .exited and term.exited == 0;
        availability_cache.put(self.language, available) catch {};
        return available;
    }

    /// 清除可用性缓存（用于重新检测）
    pub fn clearAvailabilityCache() void {
        while (!cache_mutex.tryLock()) {}
        defer cache_mutex.unlock();
        if (cache_initialized) {
            availability_cache.clearAndFree();
            cache_initialized = false;
        }
    }

    /// 释放缓存资源（应用退出时调用）
    pub fn deinitCache() void {
        while (!cache_mutex.tryLock()) {}
        defer cache_mutex.unlock();
        if (cache_initialized) {
            availability_cache.deinit();
            cache_initialized = false;
        }
    }
};

test "InterpreterConfig.getWindowsConfig Python" {
    const cfg = InterpreterConfig.getWindowsConfig(.Python);
    try std.testing.expectEqual(Language.Python, cfg.language);
    try std.testing.expectEqualStrings("python", cfg.command);
    try std.testing.expectEqualStrings(".py", cfg.file_extension);
    try std.testing.expect(!cfg.supports_direct_execution);
}

test "InterpreterConfig.getWindowsConfig Zig" {
    const cfg = InterpreterConfig.getWindowsConfig(.Zig);
    try std.testing.expectEqual(Language.Zig, cfg.language);
    try std.testing.expectEqualStrings("zig", cfg.command);
    try std.testing.expect(cfg.supports_direct_execution);
    try std.testing.expectEqual(@as(u32, 60), cfg.timeout_seconds);
}

test "InterpreterConfig.getWindowsConfig JavaScript" {
    const cfg = InterpreterConfig.getWindowsConfig(.JavaScript);
    try std.testing.expectEqualStrings("node", cfg.command);
    try std.testing.expect(cfg.supports_direct_execution);
}

test "InterpreterConfig.getWindowsConfig Rust" {
    const cfg = InterpreterConfig.getWindowsConfig(.Rust);
    try std.testing.expectEqualStrings("rustc", cfg.command);
    try std.testing.expectEqual(@as(u32, 120), cfg.timeout_seconds);
}

test "InterpreterConfig.getWindowsConfig unknown returns empty command" {
    const cfg = InterpreterConfig.getWindowsConfig(.HTML);
    try std.testing.expectEqualStrings("", cfg.command);
    try std.testing.expectEqualStrings("", cfg.file_extension);
}
