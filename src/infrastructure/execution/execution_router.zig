const std = @import("std");
const Language = @import("../../domain/language.zig").Language;
const InterpreterConfig = @import("interpreter_config.zig").InterpreterConfig;
const ExecutionResult = @import("python_executor.zig").ExecutionResult;
const PythonExecutor = @import("python_executor.zig").PythonExecutor;

/// 执行路由错误类型
pub const RouterError = error{
    UnsupportedLanguage,
    InterpreterNotAvailable,
    ExecutionFailed,
    InvalidCode,
    Timeout,
};

/// Global atomic counter for generating unique temp file names
var temp_file_counter: std.atomic.Value(u64) = std.atomic.Value(u64).init(0);

/// 执行请求
pub const ExecutionRequest = struct {
    language: Language, // 目标语言
    code: []const u8, // 代码内容
    timeout_ms: ?u32, // 可选的超时时间(毫秒)
    working_dir: ?[]const u8, // 可选的工作目录

    /// 创建默认执行请求
    pub fn init(language: Language, code: []const u8) ExecutionRequest {
        return .{
            .language = language,
            .code = code,
            .timeout_ms = null,
            .working_dir = null,
        };
    }

    /// 设置超时时间
    pub fn withTimeout(self: ExecutionRequest, timeout_ms: u32) ExecutionRequest {
        var req = self;
        req.timeout_ms = timeout_ms;
        return req;
    }

    /// 设置工作目录
    pub fn withWorkingDir(self: ExecutionRequest, dir: []const u8) ExecutionRequest {
        var req = self;
        req.working_dir = dir;
        return req;
    }
};

/// 执行确认回调类型 - 返回 true 表示允许执行，false 表示拒绝
pub const ExecutionConfirmCallback = ?*const fn (language: Language, code: []const u8) bool;

/// Watchdog context for killing processes after timeout
const WatchdogCtx = struct {
    child: *std.process.Child,
    timeout_ms: u32,
    io: std.Io,
    done: *std.atomic.Value(bool),
};

fn watchdogFn(ctx: WatchdogCtx) void {
    var remaining = ctx.timeout_ms;
    while (remaining > 0) {
        std.Io.sleep(ctx.io, .{ .nanoseconds = 1_000_000 }, .awake) catch return;
        remaining -= 1;
        if (ctx.done.load(.acquire)) return;
    }
    // Double-check done before killing (race: child may have finished between last check and now)
    if (ctx.done.load(.acquire)) return;
    ctx.child.kill(ctx.io);
}

/// 执行路由管理器 - 统一管理多语言代码执行
pub const ExecutionRouter = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    python_executor: PythonExecutor,
    confirm_callback: ExecutionConfirmCallback,
    /// Directory for temp files (defaults to CWD). Set by App when a project is opened.
    temp_dir: []const u8 = ".",
    owned_temp_dir: bool = false,

    /// Initialize execution router
    pub fn init(allocator: std.mem.Allocator, io: std.Io) ExecutionRouter {
        return .{
            .allocator = allocator,
            .io = io,
            .python_executor = PythonExecutor.init(allocator, io),
            .confirm_callback = null,
        };
    }

    /// Set the temp directory for temp files (should be inside the project).
    /// Takes ownership of a copy of the string.
    pub fn setTempDir(self: *ExecutionRouter, dir: []const u8) void {
        if (self.owned_temp_dir) self.allocator.free(self.temp_dir);
        self.temp_dir = self.allocator.dupe(u8, dir) catch return;
        self.owned_temp_dir = true;
        self.python_executor.setTempDir(self.temp_dir);
    }

    /// 设置执行确认回调
    pub fn setConfirmCallback(self: *ExecutionRouter, callback: ExecutionConfirmCallback) void {
        self.confirm_callback = callback;
    }

    /// 执行代码
    pub fn execute(self: *ExecutionRouter, request: ExecutionRequest) RouterError!ExecutionResult {
        // 检查语言是否支持
        if (request.language == .Unknown or request.language == .Markdown) {
            return RouterError.UnsupportedLanguage;
        }

        // 执行确认 - 如果设置了回调，需要用户确认
        if (self.confirm_callback) |cb| {
            if (!cb(request.language, request.code)) {
                return RouterError.ExecutionFailed;
            }
        }

        // 获取解释器配置
        const config = InterpreterConfig.getConfig(request.language);

        // 检查解释器是否可用
        if (!config.isAvailable(self.io)) {
            return RouterError.InterpreterNotAvailable;
        }

        // 根据语言路由到对应的执行器
        return switch (request.language) {
            .Python => self.executePython(request),
            .Zig => self.executeInterpreted(request, .Zig),
            .JavaScript => self.executeInterpreted(request, .JavaScript),
            .TypeScript => self.executeInterpreted(request, .TypeScript),
            .Go => self.executeInterpreted(request, .Go),
            .Rust => self.executeRust(request),
            else => RouterError.UnsupportedLanguage,
        };
    }

    /// 执行Python代码
    fn executePython(self: *ExecutionRouter, request: ExecutionRequest) RouterError!ExecutionResult {
        return self.python_executor.executePythonCode(request.code) catch |err| {
            std.debug.print("Python execution error: {s}\n", .{@errorName(err)});
            return RouterError.ExecutionFailed;
        };
    }

    /// 通用解释型语言执行（Zig/JavaScript/TypeScript/Go）
    fn executeInterpreted(self: *ExecutionRouter, request: ExecutionRequest, lang: Language) RouterError!ExecutionResult {
        const config = InterpreterConfig.getConfig(lang);
        const unique_id = temp_file_counter.fetchAdd(1, .monotonic);
        var temp_name_buf: [256]u8 = undefined;
        const temp_file_name = std.fmt.bufPrintZ(&temp_name_buf, "zterm_{s}_temp_{d}{s}", .{ lang.toString(), unique_id, config.file_extension }) catch return RouterError.ExecutionFailed;

        // Write temp file inside temp_dir instead of CWD
        const full_temp_path = std.fs.path.join(self.allocator, &.{ self.temp_dir, temp_file_name }) catch return RouterError.ExecutionFailed;
        defer self.allocator.free(full_temp_path);

        var file = std.Io.Dir.cwd().createFile(self.io, full_temp_path, .{}) catch return RouterError.ExecutionFailed;
        var wbuf: [4096]u8 = undefined;
        var fw = file.writer(self.io, &wbuf);
        fw.interface.writeAll(request.code) catch {
            file.close(self.io);
            return RouterError.ExecutionFailed;
        };
        file.close(self.io);

        defer std.Io.Dir.cwd().deleteFile(self.io, full_temp_path) catch {};

        var argv = std.ArrayList([]const u8).empty;
        defer argv.deinit(self.allocator);

        argv.append(self.allocator, config.command) catch return RouterError.ExecutionFailed;
        for (config.args) |arg| {
            argv.append(self.allocator, arg) catch return RouterError.ExecutionFailed;
        }
        argv.append(self.allocator, full_temp_path) catch return RouterError.ExecutionFailed;

        return self.executeCommand(argv.items, config, request.timeout_ms);
    }

    /// 执行Rust代码
    fn executeRust(self: *ExecutionRouter, request: ExecutionRequest) RouterError!ExecutionResult {
        const config = InterpreterConfig.getConfig(.Rust);
        const unique_id = temp_file_counter.fetchAdd(1, .monotonic);

        var temp_src_buf: [256]u8 = undefined;
        const temp_src_name = std.fmt.bufPrintZ(&temp_src_buf, "zterm_rust_temp_{d}.rs", .{unique_id}) catch return RouterError.ExecutionFailed;
        var temp_exe_buf: [256]u8 = undefined;
        const temp_exe_name = std.fmt.bufPrintZ(&temp_exe_buf, "zterm_rust_temp_{d}{s}", .{ unique_id, if (@import("builtin").os.tag == .windows) ".exe" else "" }) catch return RouterError.ExecutionFailed;

        // Write temp files inside temp_dir
        const full_src_path = std.fs.path.join(self.allocator, &.{ self.temp_dir, temp_src_name }) catch return RouterError.ExecutionFailed;
        defer self.allocator.free(full_src_path);
        const full_exe_path = std.fs.path.join(self.allocator, &.{ self.temp_dir, temp_exe_name }) catch return RouterError.ExecutionFailed;
        defer self.allocator.free(full_exe_path);

        var file = std.Io.Dir.cwd().createFile(self.io, full_src_path, .{}) catch return RouterError.ExecutionFailed;
        file.writeStreamingAll(self.io, request.code) catch {
            file.close(self.io);
            return RouterError.ExecutionFailed;
        };
        file.close(self.io);

        defer std.Io.Dir.cwd().deleteFile(self.io, full_src_path) catch {};

        // Rust需要先编译再执行
        var argv_compile = std.ArrayList([]const u8).empty;
        defer argv_compile.deinit(self.allocator);

        argv_compile.append(self.allocator, config.command) catch return RouterError.ExecutionFailed;
        for (config.args) |arg| {
            argv_compile.append(self.allocator, arg) catch return RouterError.ExecutionFailed;
        }
        argv_compile.append(self.allocator, full_src_path) catch return RouterError.ExecutionFailed;
        argv_compile.append(self.allocator, "-o") catch return RouterError.ExecutionFailed;
        argv_compile.append(self.allocator, full_exe_path) catch return RouterError.ExecutionFailed;

        // 编译（带超时看门狗）
        var child_compile = std.process.spawn(self.io, .{
            .argv = argv_compile.items,
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        }) catch return RouterError.ExecutionFailed;

        var compile_done = std.atomic.Value(bool).init(false);
        const compile_watchdog_ctx = WatchdogCtx{ .child = &child_compile, .timeout_ms = (config.timeout_seconds * 1000) * 2, .io = self.io, .done = &compile_done };
        const compile_watchdog = std.Thread.spawn(.{}, watchdogFn, .{compile_watchdog_ctx}) catch null;

        const compile_stdout = readFileToBuffer(self.allocator, self.io, child_compile.stdout.?, config.max_output_bytes) catch {
            child_compile.kill(self.io);
            _ = child_compile.wait(self.io) catch {};
            compile_done.store(true, .release);
            if (compile_watchdog) |t| t.join();
            return RouterError.ExecutionFailed;
        };
        const compile_stderr = readFileToBuffer(self.allocator, self.io, child_compile.stderr.?, config.max_output_bytes) catch {
            child_compile.kill(self.io);
            _ = child_compile.wait(self.io) catch {};
            compile_done.store(true, .release);
            if (compile_watchdog) |t| t.join();
            return RouterError.ExecutionFailed;
        };
        const compile_term = child_compile.wait(self.io) catch return RouterError.ExecutionFailed;

        compile_done.store(true, .release);
        if (compile_watchdog) |t| t.join();

        if (compile_term != .exited or compile_term.exited != 0) {
            return ExecutionResult{
                .allocator = self.allocator,
                .success = false,
                .stdout = compile_stdout,
                .stderr = compile_stderr,
                .exit_code = compile_term.exited,
                .language = .Rust,
                .duration_ms = 0,
            };
        }

        self.allocator.free(compile_stdout);
        self.allocator.free(compile_stderr);

        // 执行编译后的程序（带超时看门狗）
        const start_time = std.Io.Clock.now(.awake, self.io).toMilliseconds();
        var child_run = std.process.spawn(self.io, .{
            .argv = &.{full_exe_path},
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        }) catch {
            std.Io.Dir.cwd().deleteFile(self.io, full_exe_path) catch {};
            return RouterError.ExecutionFailed;
        };

        var run_done = std.atomic.Value(bool).init(false);
        const run_watchdog_ctx = WatchdogCtx{ .child = &child_run, .timeout_ms = config.timeout_seconds * 1000, .io = self.io, .done = &run_done };
        const run_watchdog = std.Thread.spawn(.{}, watchdogFn, .{run_watchdog_ctx}) catch null;

        const run_stdout = readFileToBuffer(self.allocator, self.io, child_run.stdout.?, config.max_output_bytes) catch {
            child_run.kill(self.io);
            _ = child_run.wait(self.io) catch {};
            run_done.store(true, .release);
            if (run_watchdog) |t| t.join();
            return RouterError.ExecutionFailed;
        };
        const run_stderr = readFileToBuffer(self.allocator, self.io, child_run.stderr.?, config.max_output_bytes) catch {
            child_run.kill(self.io);
            _ = child_run.wait(self.io) catch {};
            run_done.store(true, .release);
            if (run_watchdog) |t| t.join();
            return RouterError.ExecutionFailed;
        };
        const run_term = child_run.wait(self.io) catch return RouterError.ExecutionFailed;

        run_done.store(true, .release);
        if (run_watchdog) |t| t.join();

        const end_time = std.Io.Clock.now(.awake, self.io).toMilliseconds();
        const duration_ms = if (end_time >= start_time) @as(u64, @intCast(end_time - start_time)) else 0;

        std.Io.Dir.cwd().deleteFile(self.io, full_exe_path) catch {};

        return ExecutionResult{
            .allocator = self.allocator,
            .success = run_term == .exited and run_term.exited == 0,
            .stdout = run_stdout,
            .stderr = run_stderr,
            .exit_code = run_term.exited,
            .language = .Rust,
            .duration_ms = duration_ms,
        };
    }

    /// 通用命令执行（带超时看门狗）
    fn executeCommand(self: *ExecutionRouter, argv: []const []const u8, config: InterpreterConfig, timeout_ms: ?u32) RouterError!ExecutionResult {
        const effective_timeout = timeout_ms orelse (config.timeout_seconds * 1000);
        const start_time = std.Io.Clock.now(.awake, self.io).toMilliseconds();

        var child = std.process.spawn(self.io, .{
            .argv = argv,
            .stdout = .pipe,
            .stderr = .pipe,
            .create_no_window = true,
        }) catch return RouterError.ExecutionFailed;

        var done = std.atomic.Value(bool).init(false);
        const watchdog_ctx = WatchdogCtx{ .child = &child, .timeout_ms = effective_timeout, .io = self.io, .done = &done };
        const watchdog = std.Thread.spawn(.{}, watchdogFn, .{watchdog_ctx}) catch null;

        const stdout_buf = readFileToBuffer(self.allocator, self.io, child.stdout.?, config.max_output_bytes) catch {
            child.kill(self.io);
            _ = child.wait(self.io) catch {};
            done.store(true, .release);
            if (watchdog) |t| t.join();
            return RouterError.ExecutionFailed;
        };
        const stderr_buf = readFileToBuffer(self.allocator, self.io, child.stderr.?, config.max_output_bytes) catch {
            child.kill(self.io);
            _ = child.wait(self.io) catch {};
            done.store(true, .release);
            if (watchdog) |t| t.join();
            return RouterError.ExecutionFailed;
        };

        const term = child.wait(self.io) catch {
            done.store(true, .release);
            if (watchdog) |t| t.join();
            return RouterError.ExecutionFailed;
        };

        done.store(true, .release);
        if (watchdog) |t| t.join();

        const end_time = std.Io.Clock.now(.awake, self.io).toMilliseconds();
        const duration_ms = if (end_time >= start_time) @as(u64, @intCast(end_time - start_time)) else 0;

        return ExecutionResult{
            .allocator = self.allocator,
            .success = term == .exited and term.exited == 0,
            .stdout = stdout_buf,
            .stderr = stderr_buf,
            .exit_code = if (term == .exited) @as(u32, term.exited) else 0,
            .language = config.language,
            .duration_ms = duration_ms,
        };
    }

    /// 从文件读取到 owned []u8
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
    const owned = try allocator.dupe(u8, result.items);
    result.deinit(allocator);
    return owned;
}

    /// 检查指定语言的解释器是否可用
    pub fn isLanguageAvailable(self: *ExecutionRouter, language: Language) bool {
        if (language == .Unknown or language == .Markdown) return false;
        const config = InterpreterConfig.getConfig(language);
        return config.isAvailable(self.io);
    }

    /// 释放执行路由器
    pub fn deinit(self: *ExecutionRouter) void {
        if (self.owned_temp_dir) self.allocator.free(self.temp_dir);
        self.python_executor.deinit();
    }

    /// 获取所有可用语言的列表
    pub fn getAvailableLanguages(self: *ExecutionRouter, allocator: std.mem.Allocator) ![]Language {
        var list = std.ArrayList(Language).empty;
        errdefer list.deinit(allocator);

        const languages = Language.getExecutableLanguages();

        for (languages) |lang| {
            if (self.isLanguageAvailable(lang)) {
                try list.append(allocator, lang);
            }
        }

        return list.toOwnedSlice(allocator);
    }
};
