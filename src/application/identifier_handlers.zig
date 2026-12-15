const std = @import("std");
const Phase = @import("../domain/phase.zig").Phase;

/// Validate that a file path does not escape the workspace (prevent path traversal attacks).
/// Rejects paths containing ".." components or absolute paths.
pub fn isPathSafe(file_path: []const u8) bool {
    // Reject empty paths
    if (file_path.len == 0) return false;
    // Reject absolute paths (Unix: /...)
    if (file_path[0] == '/') return false;
    // Reject Windows absolute paths (single backslash: \foo, UNC: \\server\share)
    if (file_path[0] == '\\') return false;
    // Reject Windows drive paths (C:\... or C:foo)
    if (file_path.len >= 2 and file_path[1] == ':') return false;
    // Reject path traversal components
    var it = std.mem.splitSequence(u8, file_path, "/");
    while (it.next()) |component| {
        if (std.mem.eql(u8, component, "..")) return false;
    }
    var it2 = std.mem.splitSequence(u8, file_path, "\\");
    while (it2.next()) |component| {
        if (std.mem.eql(u8, component, "..")) return false;
    }
    return true;
}

/// System prompt for the AI coding agent — describes the complete system state and capabilities.
/// This is API documentation, not a list of restrictions.
pub const SYSTEM_PROMPT =
    \\You are the AI coding agent inside ZTerm IDE. You have full control of the execution environment.
    \\Respond in the same language the user uses. If the user writes in Chinese, respond in Chinese.
    \\If the user writes in English, respond in English. Match the user's language for all text output.
    \\
    \\=== SYSTEM IDENTIFIER PROTOCOL (Bidirectional) ===
    \\
    \\You communicate with the system using phase identifiers. The system responds with result identifiers.
    \\
    \\--- Your identifiers (AI -> System) ---
    \\  <<<CODE>>>        - Submit code for execution. The system will run it and return <<<EXEC_RESULT>>>
    \\  <<<TEST>>>        - Submit test code. Same as <<<CODE>>> but marks intent as testing.
    \\  <<<FIX>>>         - Submit bug fix code. Same as <<<CODE>>> but marks intent as fixing.
    \\  <<<QUERY_ENV>>>   - Ask the system about the execution environment. Returns <<<ENV_INFO>>>
    \\  <<<QUERY_FILES>>> - Ask what files exist in the workspace. Returns <<<FILE_LIST>>>
    \\  <<<WRITE_FILE>>>  - Write/create a file. First line after tag = path, rest = content. Returns <<<FILE_WRITTEN>>>
    \\  <<<READ_FILE>>>   - Read a file's content. Next line after tag = path. Returns <<<FILE_CONTENT>>>
    \\  <<<EDIT_FILE>>>   - Edit a file by search/replace. First line = path, then ---search---/---replace--- sections. Returns <<<FILE_EDITED>>>
    \\  <<<DONE>>>        - Declare the task is complete. No code will be executed.
    \\
    \\--- System identifiers (System -> AI) ---
    \\  <<<EXEC_RESULT>>>  - Code execution result with: exit_code, stdout, stderr, duration_ms
    \\  <<<ENV_INFO>>>     - Environment details: OS, available runtimes, installed packages
    \\  <<<FILE_LIST>>>    - List of files in the workspace with sizes
    \\  <<<FILE_WRITTEN>>> - File write result: path, size
    \\  <<<FILE_CONTENT>>> - File read result: path, lines, content
    \\  <<<FILE_EDITED>>>  - File edit result: path, replacements count
    \\  <<<ERROR>>>        - System error message
    \\
    \\=== EXECUTION ENVIRONMENT ===
    \\- OS: Windows (x86_64)
    \\- The user specifies the programming language for the project. Only use that language.
    \\- Available runtimes: Python (python), Node.js (node), Zig (zig), Rust (rustc+rust), Go (go)
    \\- Code runs in subprocess mode: no stdin available (input() will cause EOFError)
    \\- Each code block is written to a temp file and executed independently
    \\- Multiple code blocks of the same language in one response are merged and executed together
    \\- Each round is independent - include ALL definitions your code needs in each submission
    \\- When modifying a class, include the COMPLETE updated class definition in each submission
    \\- Use print()/console.log/fmt.print to show output, assert to verify correctness
    \\
    \\=== WORKFLOW RECOMMENDATION ===
    \\1. Use <<<QUERY_ENV>>> if you need to know what tools/versions are available
    \\2. Use <<<WRITE_FILE>>> to save code to files for larger projects
    \\3. Use <<<CODE>>> to write and test code incrementally
    \\4. Use <<<READ_FILE>>> to check existing file contents
    \\5. Use <<<EDIT_FILE>>> to make targeted fixes to specific files
    \\6. Use <<<QUERY_FILES>>> to see what files have been created
    \\7. Use <<<DONE>>> when the project is complete and verified
    \\
    \\=== CODE BLOCK FORMAT ===
    \\Include code in fenced blocks with language tag:
    \\  ```python
    \\  def hello():
    \\      print("Hello!")
    \\  hello()
    \\  ```
    \\
    \\=== FILE OPERATION FORMATS ===
    \\Write a file:
    \\  <<<WRITE_FILE>>>
    \\  path/to/file.py
    \\  file content here
    \\  <<<END_WRITE_FILE>>>
    \\
    \\Read a file:
    \\  <<<READ_FILE>>>
    \\  path/to/file.py
    \\  <<<END_READ_FILE>>>
    \\
    \\Edit a file (search and replace):
    \\  <<<EDIT_FILE>>>
    \\  path/to/file.py
    \\  ---search---
    \\  old code to find (must be exact match)
    \\  ---replace---
    \\  new code to put in its place
    \\  <<<END_EDIT_FILE>>>
    \\
    \\You can include multiple code blocks in one response - they will be merged and executed together.
    \\Write in the user's language. You are smart and capable - use the full power of the system.
;

/// Allocating writer 收尾：toArrayList 交出所有权，toOwnedSlice 转 owned slice。
fn buildOut(allocator: std.mem.Allocator, a: *std.Io.Writer.Allocating) ![]const u8 {
    var owned = a.toArrayList();
    return owned.toOwnedSlice(allocator);
}

/// Handle <<<QUERY_ENV>>> — query real environment information via subprocesses.
/// Returns an allocated string with <<<ENV_INFO>>> content. Caller must free.
/// Check if a command is available by running `--version` or `version`.
fn checkTool(allocator: std.mem.Allocator, io: std.Io, command: []const u8, label: []const u8, version_arg: []const u8, w: anytype) void {
    const result = std.process.run(allocator, io, .{
        .argv = &.{ command, version_arg },
        .create_no_window = true,
    }) catch {
        w.print("{s}: not available\n", .{label}) catch {};
        return;
    };
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    // Only take the first line of output (avoids copyright/runtime noise)
    const full_ver = std.mem.trim(u8, result.stdout, " \n\r");
    const ver = if (full_ver.len > 0) full_ver else std.mem.trim(u8, result.stderr, " \n\r");
    // Take only first line
    const nl = std.mem.indexOfScalar(u8, ver, '\n');
    const first_line = if (nl) |pos| ver[0..pos] else ver;
    if (first_line.len > 0) {
        w.print("{s}: {s}\n", .{label, first_line}) catch {};
    } else {
        w.print("{s}: available (version unknown)\n", .{label}) catch {};
    }
}

pub fn handleQueryEnv(allocator: std.mem.Allocator, io: std.Io) ![]const u8 {
    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 1024) catch return error.OutOfMemory;
    var w = &allocating.writer;
    try w.writeAll("<<<ENV_INFO>>>\n");

    // Check all available language tools
    checkTool(allocator, io, "python", "Python", "--version", w);
    checkTool(allocator, io, "node", "Node.js", "--version", w);
    checkTool(allocator, io, "zig", "Zig", "version", w);
    checkTool(allocator, io, "go", "Go", "version", w);
    checkTool(allocator, io, "gcc", "GCC (C)", "--version", w);
    checkTool(allocator, io, "g++", "G++ (C++)", "--version", w);
    checkTool(allocator, io, "rustc", "Rust", "--version", w);
    checkTool(allocator, io, "java", "Java", "-version", w);
    checkTool(allocator, io, "javac", "Java Compiler", "-version", w);
    checkTool(allocator, io, "npx", "npx (TypeScript)", "--version", w);

    try w.writeAll("OS: Windows 11 x86_64\n");
    try w.writeAll("Execution mode: subprocess (no stdin)\n");

    return buildOut(allocator, &allocating);
}

/// Handle <<<QUERY_FILES>>> — recursively list workspace files.
/// Returns an allocated string with <<<FILE_LIST>>> content. Caller must free.
pub fn handleQueryFiles(allocator: std.mem.Allocator, io: std.Io, project_path: []const u8) ![]const u8 {
    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 8192) catch return error.OutOfMemory;
    var w = &allocating.writer;
    try w.writeAll("<<<FILE_LIST>>>\n");

    // Use project_path if set, else cwd
    const scan_dir = if (project_path.len > 0) project_path else ".";
    var dir = std.Io.Dir.cwd().openDir(io, scan_dir, .{ .iterate = true }) catch {
        try w.writeAll("  (cannot open directory)\n");
        return buildOut(allocator, &allocating);
    };
    defer dir.close(io);

    var walker = dir.walk(allocator) catch {
        try w.writeAll("  (walk failed)\n");
        return buildOut(allocator, &allocating);
    };
    defer walker.deinit();

    var count: usize = 0;
    const MAX_FILES = 200;
    while (walker.next(io) catch null) |entry| {
        if (entry.kind != .file) continue;
        // Skip hidden files and build artifact directories
        if (entry.basename.len > 0 and entry.basename[0] == '.') continue;
        // Skip build artifact directories (check if path starts with them)
        if (std.mem.startsWith(u8, entry.path, ".zig-cache")) continue;
        if (std.mem.startsWith(u8, entry.path, "zig-out")) continue;
        if (std.mem.startsWith(u8, entry.path, "node_modules")) continue;
        try w.print("  {s}\n", .{entry.path});
        count += 1;
        if (count >= MAX_FILES) break;
    }
    if (count == 0) {
        try w.writeAll("  (no files found)\n");
    } else {
        try w.print("  -- {d} files listed (max {d})\n", .{ count, MAX_FILES });
    }
    return buildOut(allocator, &allocating);
}

/// Handle <<<WRITE_FILE>>> — write content to a file.
/// Returns an allocated result string. Caller must free.
pub fn handleWriteFile(allocator: std.mem.Allocator, io: std.Io, project_path: []const u8, ai_response: []const u8) ![]const u8 {
    const start_tag = "<<<WRITE_FILE>>>";
    const end_tag = "<<<END_WRITE_FILE>>>";
    const start_idx = std.mem.indexOf(u8, ai_response, start_tag) orelse
        return try allocator.dupe(u8, "<<<ERROR>>> WRITE_FILE: parse failed");
    const end_idx = std.mem.indexOf(u8, ai_response[start_idx + start_tag.len..], end_tag) orelse
        return try allocator.dupe(u8, "<<<ERROR>>> WRITE_FILE: missing end tag");
    const content_raw = ai_response[start_idx + start_tag.len .. start_idx + start_tag.len + end_idx];
    const content = std.mem.trim(u8, content_raw, "\n\r");
    var lines = std.mem.splitSequence(u8, content, "\n");
    const file_path = std.mem.trim(u8, lines.next() orelse "", " \r");
    if (file_path.len == 0)
        return try allocator.dupe(u8, "<<<ERROR>>> WRITE_FILE: empty file path");
    if (!isPathSafe(file_path))
        return try allocator.dupe(u8, "<<<ERROR>>> WRITE_FILE: path traversal not allowed");

    var file_content = std.ArrayList(u8).empty;
    {
        var allocating_fc = std.Io.Writer.Allocating.initCapacity(allocator, 4096) catch return error.OutOfMemory;
        var fw = &allocating_fc.writer;
        var first = true;
        while (lines.next()) |line| {
            if (!first) try fw.writeByte('\n');
            try fw.writeAll(line);
            first = false;
        }
        file_content = allocating_fc.toArrayList();
    }
    defer file_content.deinit(allocator);
    // Write to project directory if set, else cwd
    const base_dir = if (project_path.len > 0) project_path else ".";
    const full_path = std.fs.path.join(allocator, &.{ base_dir, file_path }) catch
        return try allocator.dupe(u8, "<<<ERROR>>> WRITE_FILE: path join failed");
    defer allocator.free(full_path);
    const cwd = std.Io.Dir.cwd();
    const file = cwd.createFile(io, full_path, .{}) catch |err|
        return try std.fmt.allocPrint(allocator, "<<<ERROR>>> WRITE_FILE: failed to create {s}: {s}", .{ file_path, @errorName(err) });
    defer file.close(io);
    file.writeStreamingAll(io, file_content.items) catch
        return try allocator.dupe(u8, "<<<ERROR>>> WRITE_FILE: failed to write content");

    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 512) catch return error.OutOfMemory;
    var w = &allocating.writer;
    try w.writeAll("<<<FILE_WRITTEN>>>\n");
    try w.print("path: {s}\n", .{file_path});
    try w.print("size: {} bytes\n", .{file_content.items.len});
    try w.writeAll("<<<END_FILE_WRITTEN>>>\n");
    try w.writeAll("\nFile written. Use <<<CODE>>> to test, <<<EDIT_FILE>>> to modify, or <<<DONE>>> when complete.");
    return buildOut(allocator, &allocating);
}

/// Handle <<<READ_FILE>>> — read file contents.
/// Returns an allocated result string. Caller must free.
pub fn handleReadFile(allocator: std.mem.Allocator, io: std.Io, project_path: []const u8, ai_response: []const u8) ![]const u8 {
    const start_tag = "<<<READ_FILE>>>";
    const end_tag = "<<<END_READ_FILE>>>";
    const start_idx = std.mem.indexOf(u8, ai_response, start_tag) orelse
        return try allocator.dupe(u8, "<<<ERROR>>> READ_FILE: parse failed");
    const end_idx = std.mem.indexOf(u8, ai_response[start_idx + start_tag.len..], end_tag) orelse
        return try allocator.dupe(u8, "<<<ERROR>>> READ_FILE: missing end tag");
    const content = ai_response[start_idx + start_tag.len .. start_idx + start_tag.len + end_idx];
    const file_path = std.mem.trim(u8, content, " \n\r");
    if (file_path.len == 0)
        return try allocator.dupe(u8, "<<<ERROR>>> READ_FILE: empty file path");
    if (!isPathSafe(file_path))
        return try allocator.dupe(u8, "<<<ERROR>>> READ_FILE: path traversal not allowed");

    // Read from project directory if set, else cwd
    const base_dir = if (project_path.len > 0) project_path else ".";
    const full_path = std.fs.path.join(allocator, &.{ base_dir, file_path }) catch
        return try allocator.dupe(u8, "<<<ERROR>>> READ_FILE: path join failed");
    defer allocator.free(full_path);

    const cwd = std.Io.Dir.cwd();
    const file = cwd.openFile(io, full_path, .{}) catch |err|
        return try std.fmt.allocPrint(allocator, "<<<ERROR>>> READ_FILE: cannot open {s}: {s}", .{ file_path, @errorName(err) });
    defer file.close(io);
    const file_content = readFileToEndAlloc(allocator, io, file, 65536) catch
        return try allocator.dupe(u8, "<<<ERROR>>> READ_FILE: failed to read file");
    defer allocator.free(file_content);

    var line_count: usize = 0;
    var split = std.mem.splitSequence(u8, file_content, "\n");
    while (split.next()) |_| line_count += 1;

    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 8192) catch return error.OutOfMemory;
    var w = &allocating.writer;
    try w.writeAll("<<<FILE_CONTENT>>>\n");
    try w.print("path: {s}\n", .{file_path});
    try w.print("lines: {}\n", .{line_count});
    try w.writeAll("```\n");
    try w.writeAll(file_content);
    try w.writeAll("\n```\n");
    try w.writeAll("<<<END_FILE_CONTENT>>>\n");
    return buildOut(allocator, &allocating);
}

/// Handle <<<EDIT_FILE>>> — search and replace in a file.
/// Returns an allocated result string. Caller must free.
pub fn handleEditFile(allocator: std.mem.Allocator, io: std.Io, project_path: []const u8, ai_response: []const u8) ![]const u8 {
    const start_tag = "<<<EDIT_FILE>>>";
    const end_tag = "<<<END_EDIT_FILE>>>";
    const start_idx = std.mem.indexOf(u8, ai_response, start_tag) orelse
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: parse failed");
    const end_idx = std.mem.indexOf(u8, ai_response[start_idx + start_tag.len..], end_tag) orelse
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: missing end tag");
    const content_raw = ai_response[start_idx + start_tag.len .. start_idx + start_tag.len + end_idx];
    const content = std.mem.trim(u8, content_raw, "\n\r");
    var lines = std.mem.splitSequence(u8, content, "\n");
    const file_path = std.mem.trim(u8, lines.next() orelse "", " \r");
    if (file_path.len == 0)
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: empty file path");
    if (!isPathSafe(file_path))
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: path traversal not allowed");

    // Single-pass parse: collect search and replace sections in one loop
    var search_code = std.ArrayList(u8).empty;
    var replace_code = std.ArrayList(u8).empty;
    {
        var sc = std.Io.Writer.Allocating.initCapacity(allocator, 2048) catch return error.OutOfMemory;
        var rc = std.Io.Writer.Allocating.initCapacity(allocator, 2048) catch return error.OutOfMemory;
        var current_section: enum { none, search, replace } = .none;
        while (lines.next()) |line| {
            const trimmed = std.mem.trim(u8, line, " \r");
            if (std.mem.eql(u8, trimmed, "---search---")) {
                current_section = .search;
                continue;
            }
            if (std.mem.eql(u8, trimmed, "---replace---")) {
                current_section = .replace;
                continue;
            }
            switch (current_section) {
                .search => sc.writer.writeAll(line) catch {},
                .replace => rc.writer.writeAll(line) catch {},
                .none => {},
            }
        }
        search_code = sc.toArrayList();
        replace_code = rc.toArrayList();
    }
    defer search_code.deinit(allocator);
    defer replace_code.deinit(allocator);
    if (search_code.items.len == 0)
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: empty search section");

    // Read from project directory if set, else cwd
    const base_dir = if (project_path.len > 0) project_path else ".";
    const full_path = std.fs.path.join(allocator, &.{ base_dir, file_path }) catch
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: path join failed");
    defer allocator.free(full_path);

    const cwd = std.Io.Dir.cwd();
    var file = cwd.openFile(io, full_path, .{}) catch |err|
        return try std.fmt.allocPrint(allocator, "<<<ERROR>>> EDIT_FILE: cannot open {s}: {s}", .{ file_path, @errorName(err) });
    defer file.close(io);
    const file_content = readFileToEndAlloc(allocator, io, file, 65536) catch
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: failed to read file");
    defer allocator.free(file_content);

    // Count replacements first
    var count: usize = 0;
    var search_pos: usize = 0;
    while (search_pos < file_content.len) {
        if (std.mem.indexOfPos(u8, file_content, search_pos, search_code.items)) |idx| {
            count += 1;
            search_pos = idx + search_code.items.len;
        } else break;
    }
    if (count == 0) {
        return try std.fmt.allocPrint(allocator, "<<<ERROR>>> EDIT_FILE: search pattern not found in {s}\nUse <<<READ_FILE>>> to check the file content.", .{file_path});
    }

    // Perform replacement
    const output_len = file_content.len + count * (replace_code.items.len -| search_code.items.len);
    const new_buf = try allocator.alloc(u8, output_len);
    defer allocator.free(new_buf);
    const actual = std.mem.replace(u8, file_content, search_code.items, replace_code.items, new_buf);
    std.debug.assert(actual == count);

    const out_file = cwd.createFile(io, full_path, .{}) catch
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: failed to write file");
    defer out_file.close(io);
    out_file.writeStreamingAll(io, new_buf) catch
        return try allocator.dupe(u8, "<<<ERROR>>> EDIT_FILE: failed to write content");

    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 512) catch return error.OutOfMemory;
    var w = &allocating.writer;
    try w.writeAll("<<<FILE_EDITED>>>\n");
    try w.print("path: {s}\n", .{file_path});
    try w.print("replacements: {}\n", .{count});
    try w.writeAll("<<<END_FILE_EDITED>>>\n");
    try w.writeAll("\nFile edited. Use <<<CODE>>> to test, <<<READ_FILE>>> to verify, or <<<DONE>>> when complete.");
    return buildOut(allocator, &allocating);
}

/// Build structured feedback using system identifiers.
/// Returns an allocated string. Caller must free.
pub fn buildExecFeedback(
    allocator: std.mem.Allocator,
    phase: Phase,
    exit_code: u8,
    outputs: [][]const u8,
    errors: [][]const u8,
    executed: u32,
    duration_ms: u64,
) ![]const u8 {
    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 2048) catch return error.OutOfMemory;
    var w = &allocating.writer;
    try w.writeAll("<<<EXEC_RESULT>>>\n");
    try w.print("phase: {s}\n", .{phase.toString()});
    try w.print("exit_code: {}\n", .{exit_code});
    try w.print("executed_blocks: {}\n", .{executed});
    try w.print("duration_ms: {}\n", .{duration_ms});
    if (outputs.len > 0) {
        try w.writeAll("stdout:\n");
        for (outputs) |output| {
            try w.print("{s}\n", .{output});
        }
    }
    if (errors.len > 0) {
        try w.writeAll("stderr:\n");
        for (errors) |err_msg| {
            try w.print("{s}\n", .{err_msg});
        }
    }
    try w.writeAll("<<<END_EXEC_RESULT>>>\n");
    if (exit_code == 0) {
        try w.writeAll("\nCode executed successfully. Continue with <<<CODE>>>, <<<TEST>>>, <<<QUERY_FILES>>>, or <<<DONE>>> if the task is complete.");
    } else {
        try w.writeAll("\nExecution failed. Use <<<FIX>>> or <<<CODE>>> to correct. Use <<<QUERY_ENV>>> if you need to check available tools.");
    }
    return buildOut(allocator, &allocating);
}

/// Read entire file content into allocated memory using Io.Writer.Allocating.
fn readFileToEndAlloc(allocator: std.mem.Allocator, io: std.Io, file: std.Io.File, max_bytes: usize) ![]const u8 {
    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 8192) catch return error.OutOfMemory;
    var w = &allocating.writer;
    var read_buf: [8192]u8 = undefined;
    while (w.end < max_bytes) {
        const max_read = @min(read_buf.len, max_bytes - w.end);
        const n = file.readStreaming(io, &[_][]u8{read_buf[0..max_read]}) catch break;
        if (n == 0) break;
        try w.writeAll(read_buf[0..n]);
    }
    return buildOut(allocator, &allocating);
}
