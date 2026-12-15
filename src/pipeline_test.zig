const std = @import("std");
const http = std.http;
const ScriptParser = @import("application/script_parser.zig").ScriptParser;
const Phase = @import("domain/phase.zig").Phase;
const ScriptBlock = @import("domain/script_block.zig").ScriptBlock;
const Language = @import("domain/language.zig").Language;
const handlers = @import("application/identifier_handlers.zig");
const json_utils = @import("core/json_utils.zig");
const block_merger = @import("application/block_merger.zig");

const MAX_ROUNDS = 50;

const Msg = struct { role: []const u8, content: []const u8 };

const Scenario = struct {
    name: []const u8,
    language: []const u8,
    task: []const u8,
};

fn selectScenario(name: []const u8) ?Scenario {
    const scenarios = [_]Scenario{
        .{
            .name = "python",
            .language = "Python",
            .task = "帮我用Python开发一个文本冒险游戏引擎，分步实现：第1步先实现基础GameEngine类和Room类（房间有名称、描述、出口），创建3个互连的房间并打印地图验证。第2步实现Player类（当前位置、背包、移动），让玩家在房间间移动并打印轨迹。第3步实现Item类和物品交互（捡起、使用），加入几个物品测试。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。",
        },
        .{
            .name = "js",
            .language = "JavaScript",
            .task = "用JavaScript开发一个命令行待办事项管理器，分步实现：第1步实现TodoList类（添加/删除/列表），测试基本功能。第2步实现save/load功能，用JSON文件持久化，测试保存后重新加载。第3步实现优先级排序和按状态过滤。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。只用JavaScript，不要用其他语言。",
        },
        .{
            .name = "zig",
            .language = "Zig",
            .task = "用Zig开发一个文件统计工具，分步实现：第1步实现countLines函数，统计文件行数，测试几个文件。第2步实现countWords和countChars函数，测试。第3步实现一个main函数，读取命令行参数，对指定文件输出行数/词数/字符数。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。只用Zig，不要用其他语言。",
        },
        .{
            .name = "rust",
            .language = "Rust",
            .task = "用Rust开发一个简单的JSON解析器，分步实现：第1步实现一个Token枚举和lex函数，把JSON字符串分解为token序列，测试。第2步实现parseValue函数，递归解析JSON值（对象/数组/字符串/数字/布尔/null），测试。第3步实现一个main函数，读取文件并解析，打印解析结果。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。只用Rust，不要用其他语言。",
        },
        .{
            .name = "go",
            .language = "Go",
            .task = "用Go开发一个简单的学生成绩管理系统，分步实现：第1步实现Student结构体（姓名、分数）和AddStudent函数，测试。第2步实现CalculateAverage函数，计算平均分，测试。第3步实现一个main函数，读取学生数据并输出成绩报告。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。只用Go，不要用其他语言。",
        },
        .{
            .name = "ts",
            .language = "TypeScript",
            .task = "用TypeScript开发一个简单的类型安全计算器，分步实现：第1步实现一个Calculator类（加/减/乘/除），测试基本运算。第2步实现历史记录功能，记录每次运算和结果，测试。第3步实现一个main函数，演示计算器使用。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。只用TypeScript，不要用其他语言。",
        },
        .{
            .name = "c",
            .language = "C",
            .task = "用C开发一个简单的学生成绩管理系统，分步实现：第1步实现Student结构体（姓名、分数）和AddStudent函数，测试。第2步实现CalculateAverage函数，计算平均分，测试。第3步实现一个main函数，读取学生数据并输出成绩报告。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。只用C，不要用其他语言。",
        },
        .{
            .name = "cpp",
            .language = "C++",
            .task = "用C++开发一个简单的学生成绩管理系统，分步实现：第1步实现Student结构体（姓名、分数）和AddStudent函数，测试。第2步实现CalculateAverage函数，计算平均分，测试。第3步实现一个main函数，读取学生数据并输出成绩报告。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。只用C++，不要用其他语言。",
        },
        .{
            .name = "java",
            .language = "Java",
            .task = "用Java开发一个简单的学生成绩管理系统，分步实现：第1步实现Student类（姓名、分数）和AddStudent方法，测试。第2步实现CalculateAverage方法，计算平均分，测试。第3步实现一个main方法，读取学生数据并输出成绩报告。每完成一步都用<<<CODE>>>提交并测试，确认正确后再做下一步，最后用<<<DONE>>>完成。只用Java，不要用其他语言。",
        },
        .{
            .name = "query",
            .language = "Query",
            .task = "请用<<<QUERY_ENV>>>检查执行环境，然后用<<<QUERY_FILES>>>查看当前工作目录有哪些文件，最后用<<<DONE>>>完成。",
        },
    };
    for (scenarios) |s| {
        if (std.mem.eql(u8, name, s.name)) return s;
    }
    return null;
}

fn buildMessagesJson(allocator: std.mem.Allocator, pairs: []const Msg) ![]const u8 {
    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 1024) catch return error.OutOfMemory;
    var w = &allocating.writer;
    for (pairs, 0..) |p, i| {
        if (i > 0) try w.writeByte(',');
        const escaped = try json_utils.jsonEscape(allocator, p.content);
        defer allocator.free(escaped);
        try w.print("{{\"role\":\"{s}\",\"content\":\"{s}\"}}", .{ p.role, escaped });
    }
    var owned = allocating.toArrayList();
    return owned.toOwnedSlice(allocator);
}

fn callAI(allocator: std.mem.Allocator, io: std.Io, api_key: []const u8, api_endpoint: []const u8, api_model: []const u8, messages_json: []const u8) ![]const u8 {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    var allocating = std.Io.Writer.Allocating.initCapacity(alloc, 2048) catch return error.OutOfMemory;
    var w = &allocating.writer;
    try w.print("{{\"model\":\"{s}\",\"messages\":[{s}],\"max_tokens\":4096,\"temperature\":0.7,\"stream\":false}}", .{ api_model, messages_json });
    const body = allocating.toArrayList();

    var client = http.Client{ .allocator = alloc, .io = io };
    defer client.deinit();

    const uri = try std.Uri.parse(api_endpoint);

    var req = try client.request(.POST, uri, .{});
    defer req.deinit();

    const auth_header = try std.fmt.allocPrint(alloc, "Bearer {s}", .{api_key});
    req.headers.content_type = .{ .override = "application/json" };
    req.headers.authorization = .{ .override = auth_header };
    req.headers.accept_encoding = .{ .override = "identity" };

    try req.sendBodyComplete(body.items);

    var resp = try req.receiveHead(try alloc.alloc(u8, 16384));

    var reader_buf: [8192]u8 = undefined;
    const reader = resp.reader(&reader_buf);
    var read_buf: [65536]u8 = undefined;
    const n = reader.readSliceShort(&read_buf) catch |err| switch (err) {
        error.ReadFailed => return error.InvalidResponse,
    };
    var content_list = std.ArrayList(u8).empty;
    defer content_list.deinit(allocator);
    try content_list.appendSlice(allocator, read_buf[0..n]);
    // Read more if buffer was filled completely
    while (n == read_buf.len) {
        const n2 = reader.readSliceShort(&read_buf) catch |err| switch (err) {
            error.ReadFailed => break,
        };
        try content_list.appendSlice(allocator, read_buf[0..n2]);
        if (n2 < read_buf.len) break;
    }
    const stdout = content_list.items;

    if (stdout.len == 0) return error.InvalidResponse;

    var parsed = std.json.parseFromSlice(std.json.Value, allocator, stdout, .{}) catch {
        return error.InvalidResponse;
    };
    defer parsed.deinit();

    const root = parsed.value;
    if (root != .object) return error.InvalidResponse;
    const choices = root.object.get("choices") orelse return error.InvalidResponse;
    if (choices != .array or choices.array.items.len == 0) return error.InvalidResponse;
    const message = choices.array.items[0].object.get("message") orelse return error.InvalidResponse;
    const content = message.object.get("content") orelse return error.InvalidResponse;
    if (content != .string) return error.InvalidResponse;

    return allocator.dupe(u8, content.string);
}

const ScriptResult = struct {
    stdout: []const u8,
    stderr: []const u8,
    exit_code: u8,
};

fn runScript(allocator: std.mem.Allocator, io: std.Io, interpreter: []const u8, ext: []const u8, code: []const u8) !ScriptResult {
    const tmp_path = try std.fmt.allocPrint(allocator, "zterm_script_{}{s}", .{ std.Io.Timestamp.now(io, .real).toMilliseconds(), ext });
    defer allocator.free(tmp_path);
    const tmp_file = try std.Io.Dir.cwd().createFile(io, tmp_path, .{});
    defer tmp_file.close(io);
    try tmp_file.writeStreamingAll(io, code);
    const result = std.process.run(allocator, io, .{
        .argv = &.{ interpreter, tmp_path },
    }) catch return ScriptResult{ .stdout = "", .stderr = "Failed to spawn interpreter", .exit_code = 1 };
    const exit_code: u8 = if (result.term == .exited) result.term.exited else 1;
    std.Io.Dir.cwd().deleteFile(io, tmp_path) catch {};
    return ScriptResult{ .stdout = result.stdout, .stderr = result.stderr, .exit_code = exit_code };
}

fn runScriptWithArgs(allocator: std.mem.Allocator, io: std.Io, argv: []const []const u8) !ScriptResult {
    const result = std.process.run(allocator, io, .{
        .argv = argv,
    }) catch return ScriptResult{ .stdout = "", .stderr = "Failed to spawn", .exit_code = 1 };
    const exit_code: u8 = if (result.term == .exited) result.term.exited else 1;
    // Dup first, then free original
    const stdout_copy = try allocator.dupe(u8, result.stdout);
    const stderr_copy = try allocator.dupe(u8, result.stderr);
    allocator.free(result.stdout);
    allocator.free(result.stderr);
    return ScriptResult{
        .stdout = stdout_copy,
        .stderr = stderr_copy,
        .exit_code = exit_code,
    };
}

/// Merge same-language code blocks into single scripts and execute each
fn executeMergedBlocks(
    allocator: std.mem.Allocator,
    io: std.Io,
    blocks: []const ScriptBlock,
) !struct { success: bool, exit_code: u8, outputs: std.ArrayList([]const u8), errors: std.ArrayList([]const u8), executed: u32, duration_ms: u64 } {
    const start_time = std.Io.Timestamp.now(io, .real).toMilliseconds();
    var outputs = std.ArrayList([]const u8).empty;
    var errors = std.ArrayList([]const u8).empty;
    var executed: u32 = 0;
    var exit_code: u8 = 0;

    var grouped = block_merger.groupBlocks(allocator, blocks) catch |err| {
        std.debug.print("  Failed to group blocks: {}\n", .{err});
        return .{ .success = false, .exit_code = 1, .outputs = outputs, .errors = errors, .executed = executed, .duration_ms = @intCast(std.Io.Timestamp.now(io, .real).toMilliseconds() - start_time) };
    };
    defer block_merger.deinitGroupedBlocks(&grouped, allocator);

    if (grouped.python_code.items.len > 0) {
        std.debug.print("  Running Python (merged blocks)...\n", .{});
        const result = runScript(allocator, io, "python", ".py", grouped.python_code.items) catch |err| {
            try errors.append(allocator, try std.fmt.allocPrint(allocator, "Python execution failed: {}", .{err}));
            return .{ .success = false, .exit_code = 1, .outputs = outputs, .errors = errors, .executed = executed, .duration_ms = @intCast(std.Io.Timestamp.now(io, .real).toMilliseconds() - start_time) };
        };
        if (result.stdout.len > 0) try outputs.append(allocator, try allocator.dupe(u8, result.stdout));
        if (result.stderr.len > 0) try errors.append(allocator, try allocator.dupe(u8, result.stderr));
        allocator.free(result.stdout);
        allocator.free(result.stderr);
        if (result.exit_code != 0 and exit_code == 0) exit_code = result.exit_code;
        if (result.exit_code == 0) executed += 1;
    }

    if (grouped.js_code.items.len > 0) {
        std.debug.print("  Running JavaScript (merged blocks)...\n", .{});
        const result = runScript(allocator, io, "node", ".js", grouped.js_code.items) catch |err| {
            try errors.append(allocator, try std.fmt.allocPrint(allocator, "JS execution failed: {}", .{err}));
            return .{ .success = false, .exit_code = 1, .outputs = outputs, .errors = errors, .executed = executed, .duration_ms = @intCast(std.Io.Timestamp.now(io, .real).toMilliseconds() - start_time) };
        };
        if (result.stdout.len > 0) try outputs.append(allocator, try allocator.dupe(u8, result.stdout));
        if (result.stderr.len > 0) try errors.append(allocator, try allocator.dupe(u8, result.stderr));
        allocator.free(result.stdout);
        allocator.free(result.stderr);
        if (result.exit_code != 0 and exit_code == 0) exit_code = result.exit_code;
        if (result.exit_code == 0) executed += 1;
    }

    for (grouped.other.items) |item| {
        const ext = switch (item.lang) {
            .Zig => ".zig",
            .TypeScript => ".ts",
            .Go => ".go",
            .Rust => ".rs",
            .C => ".c",
            .Cpp => ".cpp",
            .Java => ".java",
            else => ".txt",
        };
        const tmp_path = try std.fmt.allocPrint(allocator, "zterm_script_{}{s}", .{ std.Io.Timestamp.now(io, .real).toMilliseconds(), ext });
        defer allocator.free(tmp_path);
        const tmp_file = try std.Io.Dir.cwd().createFile(io, tmp_path, .{});
        defer tmp_file.close(io);
        try tmp_file.writeStreamingAll(io, item.code);
        defer std.Io.Dir.cwd().deleteFile(io, tmp_path) catch {};

        // Build correct argv per language
        var argv = std.ArrayList([]const u8).empty;
        defer argv.deinit(allocator);

        switch (item.lang) {
            .Zig => {
                try argv.append(allocator, "zig");
                try argv.append(allocator, "run");
                try argv.append(allocator, tmp_path);
            },
            .Go => {
                try argv.append(allocator, "go");
                try argv.append(allocator, "run");
                try argv.append(allocator, tmp_path);
            },
            .TypeScript => {
                try argv.append(allocator, "npx");
                try argv.append(allocator, "ts-node");
                try argv.append(allocator, tmp_path);
            },
            .C => {
                // gcc compile then run
                const exe_path = try std.fmt.allocPrint(allocator, "{s}.exe", .{tmp_path[0 .. tmp_path.len - 2]});
                defer allocator.free(exe_path);
                try argv.append(allocator, "gcc");
                try argv.append(allocator, tmp_path);
                try argv.append(allocator, "-o");
                try argv.append(allocator, exe_path);
                const compile_result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "C compile failed: {}", .{err}));
                    continue;
                };
                argv.clearRetainingCapacity();
                if (compile_result.exit_code != 0) {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "C compile error:\n{s}", .{compile_result.stderr}));
                    allocator.free(compile_result.stdout);
                    allocator.free(compile_result.stderr);
                    continue;
                }
                allocator.free(compile_result.stdout);
                allocator.free(compile_result.stderr);
                try argv.append(allocator, exe_path);
                const run_result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "C run failed: {}", .{err}));
                    continue;
                };
                if (run_result.stdout.len > 0) try outputs.append(allocator, run_result.stdout);
                if (run_result.stderr.len > 0) try errors.append(allocator, run_result.stderr);
                if (run_result.exit_code != 0 and exit_code == 0) exit_code = run_result.exit_code;
                if (run_result.exit_code == 0) executed += 1;
                continue;
            },
            .Cpp => {
                const exe_path = try std.fmt.allocPrint(allocator, "{s}.exe", .{tmp_path[0 .. tmp_path.len - 4]});
                defer allocator.free(exe_path);
                try argv.append(allocator, "g++");
                try argv.append(allocator, tmp_path);
                try argv.append(allocator, "-o");
                try argv.append(allocator, exe_path);
                const compile_result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Cpp compile failed: {}", .{err}));
                    continue;
                };
                argv.clearRetainingCapacity();
                if (compile_result.exit_code != 0) {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Cpp compile error:\n{s}", .{compile_result.stderr}));
                    allocator.free(compile_result.stdout);
                    allocator.free(compile_result.stderr);
                    continue;
                }
                allocator.free(compile_result.stdout);
                allocator.free(compile_result.stderr);
                try argv.append(allocator, exe_path);
                const run_result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Cpp run failed: {}", .{err}));
                    continue;
                };
                if (run_result.stdout.len > 0) try outputs.append(allocator, run_result.stdout);
                if (run_result.stderr.len > 0) try errors.append(allocator, run_result.stderr);
                if (run_result.exit_code != 0 and exit_code == 0) exit_code = run_result.exit_code;
                if (run_result.exit_code == 0) executed += 1;
                continue;
            },
            .Java => {
                // javac compile then java run
                try argv.append(allocator, "javac");
                try argv.append(allocator, tmp_path);
                const compile_result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Java compile failed: {}", .{err}));
                    continue;
                };
                argv.clearRetainingCapacity();
                if (compile_result.exit_code != 0) {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Java compile error:\n{s}", .{compile_result.stderr}));
                    allocator.free(compile_result.stdout);
                    allocator.free(compile_result.stderr);
                    continue;
                }
                allocator.free(compile_result.stdout);
                allocator.free(compile_result.stderr);
                // Extract class name (filename without .java)
                const class_name = tmp_path[0 .. tmp_path.len - 5];
                try argv.append(allocator, "java");
                try argv.append(allocator, class_name);
                const run_result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Java run failed: {}", .{err}));
                    continue;
                };
                if (run_result.stdout.len > 0) try outputs.append(allocator, run_result.stdout);
                if (run_result.stderr.len > 0) try errors.append(allocator, run_result.stderr);
                if (run_result.exit_code != 0 and exit_code == 0) exit_code = run_result.exit_code;
                if (run_result.exit_code == 0) executed += 1;
                continue;
            },
            .Rust => {
                const exe_path = try std.fmt.allocPrint(allocator, "{s}.exe", .{tmp_path[0 .. tmp_path.len - 3]});
                defer allocator.free(exe_path);
                try argv.append(allocator, "rustc");
                try argv.append(allocator, tmp_path);
                try argv.append(allocator, "-o");
                try argv.append(allocator, exe_path);
                const compile_result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Rust compile failed: {}", .{err}));
                    continue;
                };
                argv.clearRetainingCapacity();
                if (compile_result.exit_code != 0) {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Rust compile error:\n{s}", .{compile_result.stderr}));
                    allocator.free(compile_result.stdout);
                    allocator.free(compile_result.stderr);
                    continue;
                }
                allocator.free(compile_result.stdout);
                allocator.free(compile_result.stderr);
                try argv.append(allocator, exe_path);
                const run_result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
                    try errors.append(allocator, try std.fmt.allocPrint(allocator, "Rust run failed: {}", .{err}));
                    continue;
                };
                if (run_result.stdout.len > 0) try outputs.append(allocator, run_result.stdout);
                if (run_result.stderr.len > 0) try errors.append(allocator, run_result.stderr);
                if (run_result.exit_code != 0 and exit_code == 0) exit_code = run_result.exit_code;
                if (run_result.exit_code == 0) executed += 1;
                continue;
            },
            else => {
                try errors.append(allocator, try std.fmt.allocPrint(allocator, "Unsupported language: {s}", .{item.lang.toString()}));
                continue;
            },
        }

        // For interpreted languages (Zig, Go, TypeScript)
        const result = runScriptWithArgs(allocator, io, argv.items) catch |err| {
            try errors.append(allocator, try std.fmt.allocPrint(allocator, "Execution failed ({s}): {}", .{ item.lang.toString(), err }));
            continue;
        };
        if (result.stdout.len > 0) try outputs.append(allocator, result.stdout);
        if (result.stderr.len > 0) try errors.append(allocator, result.stderr);
        if (result.exit_code != 0 and exit_code == 0) exit_code = result.exit_code;
        if (result.exit_code == 0) executed += 1;
    }

    const success = errors.items.len == 0 and executed > 0;
    return .{ .success = success, .exit_code = exit_code, .outputs = outputs, .errors = errors, .executed = executed, .duration_ms = @intCast(std.Io.Timestamp.now(io, .real).toMilliseconds() - start_time) };
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    // Read API config from environment variables (Windows-compatible)
    const api_key = init.environ_map.get("ZTERM_API_KEY") orelse {
        std.debug.print("Error: ZTERM_API_KEY environment variable not set\n", .{});
        std.debug.print("Usage: set ZTERM_API_KEY=your-key-here\n", .{});
        std.debug.print("Optional: set ZTERM_API_ENDPOINT=... (default: DeepSeek)\n", .{});
        std.debug.print("Optional: set ZTERM_API_MODEL=... (default: deepseek-chat)\n", .{});
        return;
    };
    const api_endpoint = init.environ_map.get("ZTERM_API_ENDPOINT") orelse "https://api.deepseek.com/v1/chat/completions";
    const api_model = init.environ_map.get("ZTERM_API_MODEL") orelse "deepseek-chat";

    // Select scenario from environment variable
    const scenario_name = init.environ_map.get("ZTERM_SCENARIO") orelse "python";
    const scenario = selectScenario(scenario_name) orelse {
        std.debug.print("Unknown scenario: {s}\n", .{scenario_name});
        std.debug.print("Available: python, js, zig, rust, go, ts, c, cpp, java, query\n", .{});
        return;
    };

    const task = scenario.task;

    std.debug.print("\n", .{});
    std.debug.print("╔══════════════════════════════════════════════════════════════╗\n", .{});
    std.debug.print("║   ZTerm AI Pipeline Test - Multi-Language Scenarios          ║\n", .{});
    std.debug.print("╚══════════════════════════════════════════════════════════════╝\n", .{});
    std.debug.print(" Scenario: {s}\n", .{scenario.name});
    std.debug.print(" Language: {s}\n", .{scenario.language});
    std.debug.print(" Task: {s}\n", .{task});
    std.debug.print(" API:  {s} / {s}\n", .{ api_endpoint, api_model });
    std.debug.print(" Max rounds: {}\n\n", .{MAX_ROUNDS});

    const parser = ScriptParser.init(allocator);

    var history = std.ArrayList(Msg).empty;
    defer {
        for (history.items) |m| {
            allocator.free(m.role);
            allocator.free(m.content);
        }
        history.deinit(allocator);
    }

    try history.append(allocator, .{ .role = try allocator.dupe(u8, "system"), .content = try allocator.dupe(u8, handlers.SYSTEM_PROMPT) });
    try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, task) });

    var rounds_completed: usize = 0;
    var done_reached = false;

    while (rounds_completed < MAX_ROUNDS) {
        rounds_completed += 1;
        std.debug.print("━━━ Round {} ━━━\n\n", .{rounds_completed});

        const msg_json = try buildMessagesJson(allocator, history.items);
        defer allocator.free(msg_json);

        std.debug.print("[AI thinking...]\n\n", .{});
        const ai_response = callAI(allocator, io, api_key, api_endpoint, api_model, msg_json) catch |err| {
            std.debug.print("FAILED: AI request error: {}\n", .{err});
            break;
        };

        const max_display = 1200;
        if (ai_response.len > max_display) {
            std.debug.print("{s}\n... (truncated, total {} chars)\n\n", .{ ai_response[0..max_display], ai_response.len });
        } else {
            std.debug.print("{s}\n\n", .{ai_response});
        }

        // Add AI response to history
        try history.append(allocator, .{ .role = try allocator.dupe(u8, "assistant"), .content = try allocator.dupe(u8, ai_response) });

        // Parse the response
        var parse_result = parser.parse(ai_response) catch {
            std.debug.print("  Parse failed\n\n", .{});
            try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, "请使用标识符继续（<<<CODE>>>、<<<QUERY_ENV>>>、<<<DONE>>>等）。") });
            allocator.free(ai_response);
            continue;
        };
        defer parse_result.deinit(allocator);

        const detected_phase = parse_result.detected_phase;

        // Get executable blocks regardless of phase detection
        const executable_blocks = parse_result.getExecutableBlocks(allocator) catch &[_]ScriptBlock{};
        defer allocator.free(executable_blocks);
        const has_code = executable_blocks.len > 0;

        // Apply effective phase: if Idle but has code, treat as Code
        const effective_phase: Phase = if (detected_phase == .Idle and has_code) .Code else detected_phase;

        // Handle query identifiers
        if (detected_phase == .Idle) {
            if (std.mem.indexOf(u8, ai_response, "<<<QUERY_ENV>>>") != null) {
                std.debug.print("  Handling <<<QUERY_ENV>>>...\n", .{});
                const env_info = handlers.handleQueryEnv(allocator, io) catch {
                    const err_msg = try allocator.dupe(u8, "<<<ERROR>>> Failed to query environment\n");
                    std.debug.print("  System response:\n{s}\n", .{err_msg});
                    try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = err_msg });
                    allocator.free(ai_response);
                    continue;
                };
                std.debug.print("  System response:\n{s}\n", .{env_info});
                try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, env_info) });
                allocator.free(env_info);
                allocator.free(ai_response);
                continue;
            }
            if (std.mem.indexOf(u8, ai_response, "<<<QUERY_FILES>>>") != null) {
                std.debug.print("  Handling <<<QUERY_FILES>>>...\n", .{});
                const file_list = handlers.handleQueryFiles(allocator, io, "") catch {
                    const err_msg = try allocator.dupe(u8, "<<<ERROR>>> Failed to query files\n");
                    std.debug.print("  System response:\n{s}\n", .{err_msg});
                    try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = err_msg });
                    allocator.free(ai_response);
                    continue;
                };
                std.debug.print("  System response:\n{s}\n", .{file_list});
                try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, file_list) });
                allocator.free(file_list);
                allocator.free(ai_response);
                continue;
            }
        }

        // Handle file operation identifiers (regardless of phase)
        if (std.mem.indexOf(u8, ai_response, "<<<WRITE_FILE>>>") != null) {
            std.debug.print("  Handling <<<WRITE_FILE>>>...\n", .{});
            const result = handlers.handleWriteFile(allocator, io, "", ai_response) catch
                try std.fmt.allocPrint(allocator, "<<<ERROR>>> WRITE_FILE failed", .{});
            defer allocator.free(result);
            std.debug.print("  System response:\n{s}\n", .{result});
            try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, result) });
            if (std.mem.indexOf(u8, ai_response, "<<<DONE>>>") != null) {
                std.debug.print("\n  ★ AI also declared <<<DONE>>>! Project complete!\n", .{});
                done_reached = true;
                allocator.free(ai_response);
                break;
            }
            allocator.free(ai_response);
            continue;
        }
        if (std.mem.indexOf(u8, ai_response, "<<<READ_FILE>>>") != null) {
            std.debug.print("  Handling <<<READ_FILE>>>...\n", .{});
            const result = handlers.handleReadFile(allocator, io, "", ai_response) catch
                try std.fmt.allocPrint(allocator, "<<<ERROR>>> READ_FILE failed", .{});
            defer allocator.free(result);
            std.debug.print("  System response:\n{s}\n", .{result});
            try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, result) });
            allocator.free(ai_response);
            continue;
        }
        if (std.mem.indexOf(u8, ai_response, "<<<EDIT_FILE>>>") != null) {
            std.debug.print("  Handling <<<EDIT_FILE>>>...\n", .{});
            const result = handlers.handleEditFile(allocator, io, "", ai_response) catch
                try std.fmt.allocPrint(allocator, "<<<ERROR>>> EDIT_FILE failed", .{});
            defer allocator.free(result);
            std.debug.print("  System response:\n{s}\n", .{result});
            try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, result) });
            allocator.free(ai_response);
            continue;
        }

        // No identifier detected
        if (detected_phase == .Idle and !has_code) {
            std.debug.print("  No identifier detected - asking AI to use identifiers\n\n", .{});
            try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, "请使用标识符继续（<<<CODE>>>、<<<WRITE_FILE>>>、<<<QUERY_ENV>>>、<<<DONE>>>等）。") });
            allocator.free(ai_response);
            continue;
        }

        // Handle DONE
        std.debug.print("  Phase: {s} | Code blocks: {}\n", .{ effective_phase.toString(), executable_blocks.len });

        // Execute code if present
        if (has_code) {
            var exec_result = executeMergedBlocks(allocator, io, executable_blocks) catch |err| {
                std.debug.print("  Execution error: {}\n\n", .{err});
                try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try std.fmt.allocPrint(allocator, "<<<ERROR>>> Execution failed: {}<<<END_ERROR>>>", .{err}) });
                allocator.free(ai_response);
                continue;
            };

            std.debug.print("  Success: {} | Executed: {} | Time: {}ms\n", .{ exec_result.success, exec_result.executed, exec_result.duration_ms });

            // Build structured feedback using shared handler
            const feedback = handlers.buildExecFeedback(
                allocator,
                effective_phase,
                exec_result.exit_code,
                exec_result.outputs.items,
                exec_result.errors.items,
                exec_result.executed,
                exec_result.duration_ms,
            ) catch "<<<ERROR>>> Failed to build feedback";
            defer allocator.free(feedback);

            // Print output preview
            if (exec_result.outputs.items.len > 0) {
                std.debug.print("\n  ┌─ Output ─\n", .{});
                for (exec_result.outputs.items) |output| {
                    var lines = std.mem.splitSequence(u8, output, "\n");
                    var line_count: usize = 0;
                    while (lines.next()) |line| {
                        if (line_count >= 20) {
                            std.debug.print("  │ ... (more lines)\n", .{});
                            break;
                        }
                        std.debug.print("  │ {s}\n", .{line});
                        line_count += 1;
                    }
                }
                std.debug.print("  └──────────\n", .{});
            }
            if (exec_result.errors.items.len > 0) {
                std.debug.print("\n  ┌─ Errors ─\n", .{});
                for (exec_result.errors.items) |err_msg| {
                    var lines = std.mem.splitSequence(u8, err_msg, "\n");
                    var line_count: usize = 0;
                    while (lines.next()) |line| {
                        if (line_count >= 10) {
                            std.debug.print("  │ ... (more lines)\n", .{});
                            break;
                        }
                        std.debug.print("  │ {s}\n", .{line});
                        line_count += 1;
                    }
                }
                std.debug.print("  └──────────\n", .{});
            }

            // Add structured feedback to history
            try history.append(allocator, .{ .role = try allocator.dupe(u8, "user"), .content = try allocator.dupe(u8, feedback) });

            // Cleanup
            for (exec_result.outputs.items) |o| allocator.free(o);
            exec_result.outputs.deinit(allocator);
            for (exec_result.errors.items) |e| allocator.free(e);
            exec_result.errors.deinit(allocator);
        }

        // Check for DONE after potential code execution
        if (effective_phase == .Done and !has_code) {
            std.debug.print("\n  ★ AI declared <<<DONE>>>! Project complete!\n", .{});
            done_reached = true;
            allocator.free(ai_response);
            break;
        }

        std.debug.print("\n", .{});
        allocator.free(ai_response);
    }

    if (rounds_completed >= MAX_ROUNDS and !done_reached) {
        std.debug.print("\n  Reached max rounds ({}) - stopping\n", .{MAX_ROUNDS});
    }

    std.debug.print("\n╔══════════════════════════════════════════════════════════════╗\n", .{});
    std.debug.print("║  Total rounds: {}                                            ║\n", .{rounds_completed});
    if (done_reached) {
        std.debug.print("║  Status: <<<DONE>>> - AI completed the project!             ║\n", .{});
    } else {
        std.debug.print("║  Status: Stopped (max rounds or error)                      ║\n", .{});
    }
    std.debug.print("╚══════════════════════════════════════════════════════════════╝\n\n", .{});

}
