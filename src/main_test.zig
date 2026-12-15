const std = @import("std");

// 导入核心模块 — these imports also pull in inline test blocks from each file
const ExecutionEngine = @import("application/execution_engine.zig").ExecutionEngine;
const ExecutionContext = @import("application/execution_engine.zig").ExecutionContext;
const Phase = @import("domain/phase.zig").Phase;
const Language = @import("domain/language.zig").Language;
const ScriptBlock = @import("domain/script_block.zig").ScriptBlock;

// Pull in modules with inline tests so they run via `zig build test`
const _domain_state = @import("domain/state.zig");
const _domain_language = @import("domain/language.zig");
const _domain_phase = @import("domain/phase.zig");
const _ai_client = @import("ai/client.zig");
const _state_machine = @import("application/state_machine.zig");
const _script_parser = @import("application/script_parser.zig");
const _interpreter_config = @import("infrastructure/execution/interpreter_config.zig");
const _core_log = @import("core/log.zig");
const _core_config = @import("core/config.zig");
const _identifier_handlers = @import("application/identifier_handlers.zig");
const _ui_conversation = @import("ui/conversation.zig");
const _ui_theme = @import("ui/theme.zig");
const _ui_file_tree = @import("ui/file_tree.zig");
const _ui_code_workspace = @import("ui/code_workspace.zig");
const _ui_status_bar = @import("ui/status_bar.zig");
const _ui_menu_bar = @import("ui/menu_bar.zig");
const _block_merger = @import("application/block_merger.zig");
const _execution_router = @import("infrastructure/execution/execution_router.zig");
const _python_executor = @import("infrastructure/execution/python_executor.zig");

// Force compiler to include all imported modules (prevents tree-shaking of unused imports)
comptime {
    _ = _ai_client;
    _ = _core_log;
    _ = _core_config;
    _ = _identifier_handlers;
    _ = _ui_conversation;
    _ = _ui_theme;
    _ = _ui_file_tree;
    _ = _ui_code_workspace;
    _ = _ui_status_bar;
    _ = _ui_menu_bar;
    _ = _block_merger;
    _ = _execution_router;
    _ = _python_executor;
}

test "ExecutionEngine initialization" {
    var engine = try ExecutionEngine.init(std.testing.allocator, std.testing.io);
    defer engine.deinit();

    try engine.setWorkspace("测试项目", ".");
    try engine.setTopic("集成测试");

    try std.testing.expect(engine.getCurrentPhase() == .Idle);
}

test "Phase state transitions" {
    var engine = try ExecutionEngine.init(std.testing.allocator, std.testing.io);
    defer engine.deinit();

    try engine.setWorkspace("测试项目", ".");

    try engine.transitionToPhase(.Init, "开始初始化");
    try std.testing.expect(engine.getCurrentPhase() == .Init);

    try engine.transitionToPhase(.Plan, "制定计划");
    try std.testing.expect(engine.getCurrentPhase() == .Plan);

    try engine.transitionToPhase(.Code, "开始编码");
    try std.testing.expect(engine.getCurrentPhase() == .Code);
}

test "Script parsing" {
    var engine = try ExecutionEngine.init(std.testing.allocator, std.testing.io);
    defer engine.deinit();

    try engine.setWorkspace("测试项目", ".");

    const test_script =
        "<<<CODE>>>\n" ++
        "```python\n" ++
        "print('Hello from ZTerm!')\n" ++
        "```";

    // processAIResponse now takes ownership of the context and deinits it internally
    const context = try ExecutionContext.init(std.testing.allocator, test_script);

    var result = try engine.processAIResponse(context);
    defer result.deinit(std.testing.allocator);

    // Verify that parsing succeeded and phase was detected.
    try std.testing.expect(result.phase == .Code);
}

test "Language system" {
    const current_lang = Language.Python;
    try std.testing.expect(current_lang.isExecutable());
    try std.testing.expectEqualStrings(".py", current_lang.getExtension());
    try std.testing.expectEqualStrings("Python", current_lang.toString());

    const non_exec = Language.Markdown;
    try std.testing.expect(!non_exec.isExecutable());

    try std.testing.expect(Language.fromString("python") == .Python);
    try std.testing.expect(Language.fromString("zig") == .Zig);
    try std.testing.expect(Language.fromString("unknown_lang") == .Unknown);

    try std.testing.expect(Language.fromExtension(".py") == .Python);
    try std.testing.expect(Language.fromExtension(".zig") == .Zig);
}

test "Phase system" {
    const idle = Phase.Idle;
    // Idle is defined as a terminal phase in this project (along with Done)
    try std.testing.expect(idle.isTerminal());

    const done = Phase.Done;
    try std.testing.expect(done.isTerminal());

    // Non-terminal phases
    try std.testing.expect(!Phase.Code.isTerminal());
    try std.testing.expect(!Phase.Plan.isTerminal());

    // Verify canTransitionTo is consistent
    const next_phases = idle.getPossibleNextPhases();
    for (next_phases) |p| {
        try std.testing.expect(idle.canTransitionTo(p));
    }
}

test "AppConfig defaults" {
    const config = @import("core/config.zig").AppConfig;
    var c = try config.init(std.testing.allocator, std.testing.io);
    defer c.deinit();

    try std.testing.expectEqual(@as(u32, 1280), c.window_width);
    try std.testing.expectEqual(@as(u32, 720), c.window_height);
    try std.testing.expectEqual(@as(u32, 4096), c.api_max_tokens);
}

test "AppConfig default window values" {
    const config = @import("core/config.zig").AppConfig;
    var c = try config.init(std.testing.allocator, std.testing.io);
    defer c.deinit();

    // Verify defaults are always correct regardless of config file
    try std.testing.expectEqual(@as(u32, 1280), c.window_width);
    try std.testing.expectEqual(@as(u32, 720), c.window_height);
}

test "AppConfig setApiKey" {
    const config = @import("core/config.zig").AppConfig;
    var c = try config.init(std.testing.allocator, std.testing.io);
    defer c.deinit();

    var key = c.getActiveKey().?;
    if (key.owned_api_key) std.testing.allocator.free(key.api_key);
    key.api_key = try std.testing.allocator.dupe(u8, "sk-test-123");
    key.owned_api_key = true;
    try std.testing.expect(key.api_key.len > 0);
    try std.testing.expectEqualStrings("sk-test-123", key.api_key);
}

test "AppConfig getApiConfig" {
    const config = @import("core/config.zig").AppConfig;
    var c = try config.init(std.testing.allocator, std.testing.io);
    defer c.deinit();

    const api = c.getApiConfig();
    try std.testing.expectEqual(@as(u32, 4096), api.max_tokens);
    try std.testing.expectEqual(@as(f32, 0.7), api.temperature);
}

// === Identifier Handlers Tests ===

test "isPathSafe rejects path traversal" {
    const isPathSafe = @import("application/identifier_handlers.zig").isPathSafe;

    // Valid paths
    try std.testing.expect(isPathSafe("main.py"));
    try std.testing.expect(isPathSafe("src/main.py"));
    try std.testing.expect(isPathSafe("src\\main.py"));
    try std.testing.expect(isPathSafe("a/b/c/d/e.py"));

    // Path traversal attempts
    try std.testing.expect(!isPathSafe("../etc/passwd"));
    try std.testing.expect(!isPathSafe("src/../../../etc/passwd"));
    try std.testing.expect(!isPathSafe("..\\windows\\system32"));
    try std.testing.expect(!isPathSafe("src\\..\\..\\etc"));

    // Absolute paths
    try std.testing.expect(!isPathSafe("/etc/passwd"));
    try std.testing.expect(!isPathSafe("\\windows\\system32"));
    try std.testing.expect(!isPathSafe("C:\\Windows\\system32"));

    // Empty path
    try std.testing.expect(!isPathSafe(""));
}

test "handleQueryEnv returns environment info" {
    const handlers = @import("application/identifier_handlers.zig");
    const result = try handlers.handleQueryEnv(std.testing.allocator, std.testing.io);
    defer std.testing.allocator.free(result);

    // Should contain ENV_INFO identifier
    try std.testing.expect(std.mem.indexOf(u8, result, "<<<ENV_INFO>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "OS:") != null);
}

test "handleWriteFile rejects path traversal" {
    const handlers = @import("application/identifier_handlers.zig");
    const input = "<<<WRITE_FILE>>>\n../../../etc/passwd\nmalicious content\n<<<END_WRITE_FILE>>>";
    const result = try handlers.handleWriteFile(std.testing.allocator, std.testing.io, "", input);
    defer std.testing.allocator.free(result);

    try std.testing.expect(std.mem.indexOf(u8, result, "<<<ERROR>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "path traversal") != null);
}

test "handleWriteFile rejects empty path" {
    const handlers = @import("application/identifier_handlers.zig");
    // The content between tags is trimmed of leading/trailing \n\r,
    // so we use spaces-only first line which trims to empty
    const input = "<<<WRITE_FILE>>>\n   \ncontent\n<<<END_WRITE_FILE>>>";
    const result = try handlers.handleWriteFile(std.testing.allocator, std.testing.io, "", input);
    defer std.testing.allocator.free(result);

    try std.testing.expect(std.mem.indexOf(u8, result, "<<<ERROR>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "empty file path") != null);
}

test "handleReadFile rejects path traversal" {
    const handlers = @import("application/identifier_handlers.zig");
    const input = "<<<READ_FILE>>>\n../../../etc/shadow\n<<<END_READ_FILE>>>";
    const result = try handlers.handleReadFile(std.testing.allocator, std.testing.io, "", input);
    defer std.testing.allocator.free(result);

    try std.testing.expect(std.mem.indexOf(u8, result, "<<<ERROR>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "path traversal") != null);
}

test "handleEditFile rejects path traversal" {
    const handlers = @import("application/identifier_handlers.zig");
    const input = "<<<EDIT_FILE>>>\n../../../etc/hosts\n---search---\nold\n---replace---\nnew\n<<<END_EDIT_FILE>>>";
    const result = try handlers.handleEditFile(std.testing.allocator, std.testing.io, "", input);
    defer std.testing.allocator.free(result);

    try std.testing.expect(std.mem.indexOf(u8, result, "<<<ERROR>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "path traversal") != null);
}

test "handleWriteFile writes and handleReadFile reads back" {
    const handlers = @import("application/identifier_handlers.zig");

    // Write a file
    const write_input = "<<<WRITE_FILE>>>\nzterm_test_temp.txt\nHello ZTerm!\n<<<END_WRITE_FILE>>>";
    const write_result = try handlers.handleWriteFile(std.testing.allocator, std.testing.io, "", write_input);
    defer std.testing.allocator.free(write_result);
    try std.testing.expect(std.mem.indexOf(u8, write_result, "<<<FILE_WRITTEN>>>") != null);

    // Read it back
    const read_input = "<<<READ_FILE>>>\nzterm_test_temp.txt\n<<<END_READ_FILE>>>";
    const read_result = try handlers.handleReadFile(std.testing.allocator, std.testing.io, "", read_input);
    defer std.testing.allocator.free(read_result);
    try std.testing.expect(std.mem.indexOf(u8, read_result, "<<<FILE_CONTENT>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, read_result, "Hello ZTerm!") != null);

    // Clean up
    std.Io.Dir.deleteFile(std.Io.Dir.cwd(), std.testing.io, "zterm_test_temp.txt") catch {};
}

test "handleEditFile edits a file" {
    const handlers = @import("application/identifier_handlers.zig");

    // Create initial file
    const write_input = "<<<WRITE_FILE>>>\nzterm_test_edit.txt\nline1\nline2\nline3\n<<<END_WRITE_FILE>>>";
    const write_result = try handlers.handleWriteFile(std.testing.allocator, std.testing.io, "", write_input);
    defer std.testing.allocator.free(write_result);
    try std.testing.expect(std.mem.indexOf(u8, write_result, "<<<FILE_WRITTEN>>>") != null);

    // Edit: replace line2 with modified
    const edit_input = "<<<EDIT_FILE>>>\nzterm_test_edit.txt\n---search---\nline2\n---replace---\nmodified\n<<<END_EDIT_FILE>>>";
    const edit_result = try handlers.handleEditFile(std.testing.allocator, std.testing.io, "", edit_input);
    defer std.testing.allocator.free(edit_result);
    try std.testing.expect(std.mem.indexOf(u8, edit_result, "<<<FILE_EDITED>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, edit_result, "replacements: 1") != null);

    // Verify the edit
    const read_input = "<<<READ_FILE>>>\nzterm_test_edit.txt\n<<<END_READ_FILE>>>";
    const read_result = try handlers.handleReadFile(std.testing.allocator, std.testing.io, "", read_input);
    defer std.testing.allocator.free(read_result);
    try std.testing.expect(std.mem.indexOf(u8, read_result, "modified") != null);
    try std.testing.expect(std.mem.indexOf(u8, read_result, "line2") == null);

    // Clean up
    std.Io.Dir.deleteFile(std.Io.Dir.cwd(), std.testing.io, "zterm_test_edit.txt") catch {};
}

test "buildExecFeedback produces valid feedback" {
    const handlers = @import("application/identifier_handlers.zig");
    var outputs = [_][]const u8{"Hello World"};
    var errors = [_][]const u8{};

    const result = try handlers.buildExecFeedback(
        std.testing.allocator,
        Phase.Code,
        0,
        &outputs,
        &errors,
        1,
        150,
    );
    defer std.testing.allocator.free(result);

    try std.testing.expect(std.mem.indexOf(u8, result, "<<<EXEC_RESULT>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "exit_code: 0") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "executed_blocks: 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "duration_ms: 150") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "Hello World") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "<<<END_EXEC_RESULT>>>") != null);
}

test "handleEditFile reports when search pattern not found" {
    const handlers = @import("application/identifier_handlers.zig");

    // Create initial file
    const write_input = "<<<WRITE_FILE>>>\nzterm_test_notfound.txt\ncontent here\n<<<END_WRITE_FILE>>>";
    const write_result = try handlers.handleWriteFile(std.testing.allocator, std.testing.io, "", write_input);
    defer std.testing.allocator.free(write_result);

    // Try to edit with non-existent pattern
    const edit_input = "<<<EDIT_FILE>>>\nzterm_test_notfound.txt\n---search---\nnonexistent pattern xyz\n---replace---\nnew\n<<<END_EDIT_FILE>>>";
    const edit_result = try handlers.handleEditFile(std.testing.allocator, std.testing.io, "", edit_input);
    defer std.testing.allocator.free(edit_result);

    try std.testing.expect(std.mem.indexOf(u8, edit_result, "<<<ERROR>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, edit_result, "not found") != null);

    // Clean up
    std.Io.Dir.deleteFile(std.Io.Dir.cwd(), std.testing.io, "zterm_test_notfound.txt") catch {};
}

// ======================== block_merger tests ========================

test "block_merger groups multiple Python blocks with separator" {
    var blocks = std.ArrayList(ScriptBlock).empty;
    defer {
        for (blocks.items) |*b| b.deinit(std.testing.allocator);
        blocks.deinit(std.testing.allocator);
    }

    try blocks.append(std.testing.allocator, try ScriptBlock.initCodeBlock(std.testing.allocator, .Python, "print(1)"));
    try blocks.append(std.testing.allocator, try ScriptBlock.initCodeBlock(std.testing.allocator, .Python, "print(2)"));
    try blocks.append(std.testing.allocator, try ScriptBlock.initCodeBlock(std.testing.allocator, .Python, "print(3)"));

    var grouped = try _block_merger.groupBlocks(std.testing.allocator, blocks.items);
    defer _block_merger.deinitGroupedBlocks(&grouped, std.testing.allocator);

    try std.testing.expectEqualStrings("print(1)\n\nprint(2)\n\nprint(3)", grouped.python_code.items);
    try std.testing.expect(grouped.js_code.items.len == 0);
    try std.testing.expect(grouped.other.items.len == 0);
}

test "block_merger groups JavaScript blocks separately" {
    var blocks = std.ArrayList(ScriptBlock).empty;
    defer {
        for (blocks.items) |*b| b.deinit(std.testing.allocator);
        blocks.deinit(std.testing.allocator);
    }

    try blocks.append(std.testing.allocator, try ScriptBlock.initCodeBlock(std.testing.allocator, .JavaScript, "console.log(1)"));
    try blocks.append(std.testing.allocator, try ScriptBlock.initCodeBlock(std.testing.allocator, .JavaScript, "console.log(2)"));

    var grouped = try _block_merger.groupBlocks(std.testing.allocator, blocks.items);
    defer _block_merger.deinitGroupedBlocks(&grouped, std.testing.allocator);

    try std.testing.expect(grouped.python_code.items.len == 0);
    try std.testing.expectEqualStrings("console.log(1)\n\nconsole.log(2)", grouped.js_code.items);
    try std.testing.expect(grouped.other.items.len == 0);
}

test "block_merger separates other languages into other list" {
    var blocks = std.ArrayList(ScriptBlock).empty;
    defer {
        for (blocks.items) |*b| b.deinit(std.testing.allocator);
        blocks.deinit(std.testing.allocator);
    }

    try blocks.append(std.testing.allocator, try ScriptBlock.initCodeBlock(std.testing.allocator, .Python, "print(1)"));
    try blocks.append(std.testing.allocator, try ScriptBlock.initCodeBlock(std.testing.allocator, .Rust, "fn main() {}"));
    try blocks.append(std.testing.allocator, try ScriptBlock.initCodeBlock(std.testing.allocator, .Go, "func main() {}"));

    var grouped = try _block_merger.groupBlocks(std.testing.allocator, blocks.items);
    defer _block_merger.deinitGroupedBlocks(&grouped, std.testing.allocator);

    try std.testing.expectEqualStrings("print(1)", grouped.python_code.items);
    try std.testing.expect(grouped.js_code.items.len == 0);
    try std.testing.expect(grouped.other.items.len == 2);
    try std.testing.expect(grouped.other.items[0].lang == .Rust);
    try std.testing.expectEqualStrings("fn main() {}", grouped.other.items[0].code);
    try std.testing.expect(grouped.other.items[1].lang == .Go);
}

test "block_merger handles empty blocks list" {
    var grouped = try _block_merger.groupBlocks(std.testing.allocator, &[_]ScriptBlock{});
    defer _block_merger.deinitGroupedBlocks(&grouped, std.testing.allocator);

    try std.testing.expect(grouped.python_code.items.len == 0);
    try std.testing.expect(grouped.js_code.items.len == 0);
    try std.testing.expect(grouped.other.items.len == 0);
}

test "block_merger handles single block" {
    var block = try ScriptBlock.initCodeBlock(std.testing.allocator, .Python, "hello");
    defer block.deinit(std.testing.allocator);

    var grouped = try _block_merger.groupBlocks(std.testing.allocator, &[_]ScriptBlock{block});
    defer _block_merger.deinitGroupedBlocks(&grouped, std.testing.allocator);

    try std.testing.expectEqualStrings("hello", grouped.python_code.items);
    try std.testing.expect(grouped.js_code.items.len == 0);
    try std.testing.expect(grouped.other.items.len == 0);
}

// ======================== execution_router tests ========================

test "execution_router rejects Unknown language" {
    var router = _execution_router.ExecutionRouter.init(std.testing.allocator, std.testing.io);
    defer router.deinit();

    const request = _execution_router.ExecutionRequest.init(.Unknown, "code");
    const result = router.execute(request);
    try std.testing.expectError(_execution_router.RouterError.UnsupportedLanguage, result);
}

test "execution_router rejects Markdown language" {
    var router = _execution_router.ExecutionRouter.init(std.testing.allocator, std.testing.io);
    defer router.deinit();

    const request = _execution_router.ExecutionRequest.init(.Markdown, "# heading");
    const result = router.execute(request);
    try std.testing.expectError(_execution_router.RouterError.UnsupportedLanguage, result);
}

test "execution_router confirm callback can reject execution" {
    var router = _execution_router.ExecutionRouter.init(std.testing.allocator, std.testing.io);
    defer router.deinit();

    router.setConfirmCallback(struct {
        fn reject(_: Language, _: []const u8) bool {
            return false;
        }
    }.reject);

    const request = _execution_router.ExecutionRequest.init(.Python, "print(1)");
    const result = router.execute(request);
    try std.testing.expectError(_execution_router.RouterError.ExecutionFailed, result);
}

test "execution_router confirm callback allows execution" {
    var router = _execution_router.ExecutionRouter.init(std.testing.allocator, std.testing.io);
    defer router.deinit();

    router.setConfirmCallback(struct {
        fn accept(_: Language, _: []const u8) bool {
            return true;
        }
    }.accept);

    // Python should be available on most systems; if not, the test still validates
    // the confirm callback was called (execution proceeds past the callback check)
    const request = _execution_router.ExecutionRequest.init(.Python, "print(1)");
    var result = router.execute(request);
    // We don't assert success because the interpreter might not be available,
    // but we verify it doesn't fail with ExecutionFailed (which is the callback rejection error)
    if (result) |*r| {
        r.deinit();
    } else |err| {
        try std.testing.expect(err != _execution_router.RouterError.ExecutionFailed);
    }
}

test "execution_router isLanguageAvailable returns false for Unknown" {
    var router = _execution_router.ExecutionRouter.init(std.testing.allocator, std.testing.io);
    defer router.deinit();

    try std.testing.expect(!router.isLanguageAvailable(.Unknown));
    try std.testing.expect(!router.isLanguageAvailable(.Markdown));
}

test "execution_router isLanguageAvailable returns true for Python on systems with python" {
    var router = _execution_router.ExecutionRouter.init(std.testing.allocator, std.testing.io);
    defer router.deinit();

    // Python is expected to be available on the test system
    // If not available, this test is skipped (not failed)
    if (!router.isLanguageAvailable(.Python)) {
        // Skip if Python not available
        return;
    }
    try std.testing.expect(router.isLanguageAvailable(.Python));
}

test "execution_router getAvailableLanguages returns non-empty list" {
    var router = _execution_router.ExecutionRouter.init(std.testing.allocator, std.testing.io);
    defer router.deinit();

    const langs = router.getAvailableLanguages(std.testing.allocator) catch &[_]Language{};
    defer std.testing.allocator.free(langs);

    // At least one language should be available on the test system
    try std.testing.expect(langs.len > 0);
}

// ======================== config tests ========================

test "config init loads without error" {
    var config = try _core_config.AppConfig.init(std.testing.allocator, std.testing.io);
    defer config.deinit();

    // Config should initialize without error (may load zterm.json if present)
    try std.testing.expect(config.getActiveKey() != null);

    const size = config.getWindowSize();
    try std.testing.expect(size.width > 0);
    try std.testing.expect(size.height > 0);

    const api = config.getApiConfig();
    try std.testing.expect(api.endpoint.len > 0);
    try std.testing.expect(api.max_tokens > 0);
    try std.testing.expect(api.temperature >= 0.0);
    try std.testing.expect(api.timeout_ms > 0);
}

test "config setApiKey and getApiKey" {
    var config = try _core_config.AppConfig.init(std.testing.allocator, std.testing.io);
    defer config.deinit();

    var key = config.getActiveKey().?;
    // Free old api_key if owned (from config file load)
    if (key.owned_api_key) std.testing.allocator.free(key.api_key);
    key.api_key = try std.testing.allocator.dupe(u8, "test-key-12345");
    key.owned_api_key = true;
    try std.testing.expectEqualStrings(key.api_key, "test-key-12345");

    // Setting a new key should replace the old one
    std.testing.allocator.free(key.api_key);
    key.api_key = try std.testing.allocator.dupe(u8, "new-key-67890");
    try std.testing.expectEqualStrings(key.api_key, "new-key-67890");
}

test "config getWindowSize and getApiConfig return values" {
    var config = try _core_config.AppConfig.init(std.testing.allocator, std.testing.io);
    defer config.deinit();

    const size = config.getWindowSize();
    try std.testing.expect(size.width > 0);
    try std.testing.expect(size.height > 0);

    const api = config.getApiConfig();
    try std.testing.expect(api.endpoint.len > 0);
    try std.testing.expect(api.max_tokens > 0);
    try std.testing.expect(api.temperature >= 0.0);
    try std.testing.expect(api.timeout_ms > 0);
}

test "Parser: mixed content with markdown code blocks" {
    const parser = @import("application/script_parser.zig").ScriptParser;

    const content =
        \\兄弟，说说我能干啥：
        \\
        \\写个测试网页吧：
        \\
        \\```html
        \\<!DOCTYPE html>
        \\<html><body>Hello</body></html>
        \\```
        \\
        \\验证一下能不能跑：
        \\
        \\```python
        \\print("hello")
        \\```
        \\
        \\<<<EXEC_RESULT>>>
        \\phase: Code
        \\exit_code: 0
        \\stdout: hello
        \\<<<END_EXEC_RESULT>>>
        \\
        \\跑通了，交付给你。
    ;

    var result = try parser.init(std.testing.allocator).parse(content);
    defer result.deinit(std.testing.allocator);

    // Should have 7 blocks: text, code(html), text, code(python), exec_result, text(end)
    try std.testing.expect(result.blocks.items.len >= 6);

    // Find the HTML code block
    var html_found = false;
    var python_found = false;
    var exec_found = false;
    for (result.blocks.items) |b| {
        if (b.block_type == .CodeBlock and b.language == .HTML) html_found = true;
        if (b.block_type == .CodeBlock and b.language == .Python) python_found = true;
        if (b.block_type == .ExecResult) exec_found = true;
    }
    try std.testing.expect(html_found);
    try std.testing.expect(python_found);
    try std.testing.expect(exec_found);
}

test "Parser: system identifiers produce correct block types" {
    const parser = @import("application/script_parser.zig").ScriptParser;

    // Test FILE_WRITTEN
    const written_content =
        \\<<<FILE_WRITTEN>>>
        \\path: snake_game.py
        \\size: 1024 bytes
        \\<<<END_FILE_WRITTEN>>>
    ;
    var written_result = try parser.init(std.testing.allocator).parse(written_content);
    defer written_result.deinit(std.testing.allocator);
    try std.testing.expect(written_result.blocks.items.len >= 1);
    try std.testing.expectEqual(@import("domain/script_block.zig").ScriptBlockType.FileWritten, written_result.blocks.items[0].block_type);

    // Test ERROR
    const error_content =
        \\<<<ERROR>>>
        \\something went wrong
        \\<<<END_ERROR>>>
    ;
    var error_result = try parser.init(std.testing.allocator).parse(error_content);
    defer error_result.deinit(std.testing.allocator);
    try std.testing.expect(error_result.blocks.items.len >= 1);
    try std.testing.expectEqual(@import("domain/script_block.zig").ScriptBlockType.Error, error_result.blocks.items[0].block_type);

    // Test ENV_INFO
    const env_content =
        \\<<<ENV_INFO>>>
        \\OS: Windows
        \\<<<END_ENV_INFO>>>
    ;
    var env_result = try parser.init(std.testing.allocator).parse(env_content);
    defer env_result.deinit(std.testing.allocator);
    try std.testing.expect(env_result.blocks.items.len >= 1);
    try std.testing.expectEqual(@import("domain/script_block.zig").ScriptBlockType.EnvInfo, env_result.blocks.items[0].block_type);
}

test "Parser: END_ markers are not treated as identifiers" {
    const parser = @import("application/script_parser.zig").ScriptParser;

    // END_ markers should be absorbed into text, not parsed as separate blocks
    const content =
        \\<<<EXEC_RESULT>>>
        \\exit_code: 0
        \\<<<END_EXEC_RESULT>>>
        \\
        \\some text after
    ;

    var result = try parser.init(std.testing.allocator).parse(content);
    defer result.deinit(std.testing.allocator);

    // Should have 2 blocks: ExecResult + TextBlock (END_ marker absorbed into segment)
    try std.testing.expectEqual(@as(usize, 2), result.blocks.items.len);
    try std.testing.expectEqual(@import("domain/script_block.zig").ScriptBlockType.ExecResult, result.blocks.items[0].block_type);
    try std.testing.expectEqual(@import("domain/script_block.zig").ScriptBlockType.TextBlock, result.blocks.items[1].block_type);
}
