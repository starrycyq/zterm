const std = @import("std");

pub const Lang = enum { chinese, english };

var current_lang: Lang = .chinese;

pub fn getLang() Lang {
    return current_lang;
}

pub fn setLang(lang: Lang) void {
    current_lang = lang;
}

pub fn toggleLang() void {
    current_lang = if (current_lang == .chinese) .english else .chinese;
}

/// Translate a key to the current language.
/// Returns the translated string (sentinel-terminated for C interop).
/// Unknown keys return the key itself.
pub fn tr(key: [:0]const u8) [:0]const u8 {
    return switch (current_lang) {
        .chinese => tr_cn(key),
        .english => tr_en(key),
    };
}

/// Convert []const u8 to [:0]const u8 (safe for string literals that are null-terminated)
pub fn zc(s: []const u8) [:0]const u8 {
    return s[0..s.len :0];
}

/// Runtime-format a translated string containing {s} and {d} specifiers.
/// `args` is a slice of pre-formatted strings — each {s} or {d} consumes
/// the next element in order.
pub fn trFmt(allocator: std.mem.Allocator, fmt: []const u8, args: []const []const u8) ![]u8 {
    var buf = std.ArrayList(u8).empty;
    errdefer buf.deinit(allocator);
    var i: usize = 0;
    var ai: usize = 0;
    while (i < fmt.len) : (i += 1) {
        if (i + 1 < fmt.len and fmt[i] == '{' and (fmt[i + 1] == 's' or fmt[i + 1] == 'd') and ai < args.len) {
            try buf.appendSlice(allocator, args[ai]);
            ai += 1;
            i += 1;
        } else {
            try buf.append(allocator, fmt[i]);
        }
    }
    return buf.toOwnedSlice(allocator);
}

fn tr_cn(key: [:0]const u8) [:0]const u8 {
    const pairs = [_]struct { key: []const u8, val: [:0]const u8 }{
        // Menu bar
        .{ .key = "file", .val = "文件" },
        .{ .key = "open_project", .val = "打开项目..." },
        .{ .key = "refresh_tree", .val = "刷新文件树" },
        .{ .key = "save_session", .val = "保存会话" },
        .{ .key = "load_session", .val = "加载会话" },
        .{ .key = "exit", .val = "退出" },
        .{ .key = "ai_menu", .val = "AI" },
        .{ .key = "settings", .val = "API KEY" },
        .{ .key = "clear_conversation", .val = "清空对话" },
        .{ .key = "help", .val = "帮助" },
        .{ .key = "about", .val = "关于 ZTerm" },
        .{ .key = "style_editor", .val = "样式编辑器" },
        .{ .key = "layout_editor", .val = "布局编辑器" },
        .{ .key = "search", .val = "搜索..." },
        .{ .key = "settings_btn", .val = "设置" },
        .{ .key = "refresh_btn", .val = "刷新" },
        .{ .key = "new_file_folder", .val = "新建文件 / 文件夹" },
        .{ .key = "lang_ui", .val = "界面语言" },

        // Conversation
        .{ .key = "ai_assistant", .val = "AI 助手" },
        .{ .key = "send", .val = "发送" },
        .{ .key = "stop", .val = "停止" },
        .{ .key = "cancel", .val = "取消" },
        .{ .key = "clear", .val = "清空" },
        .{ .key = "welcome", .val = "欢迎使用 ZTerm" },
        .{ .key = "welcome_desc", .val = "告诉 AI 你想构建什么。它会写代码、运行并自动修复问题。" },
        .{ .key = "feature_lang", .val = "用任意语言编写代码" },
        .{ .key = "feature_exec", .val = "自动执行并修复错误" },
        .{ .key = "feature_iter", .val = "多轮迭代改进" },
        .{ .key = "feature_session", .val = "保存和加载会话" },
        .{ .key = "try_saying", .val = "试试说：" },
        .{ .key = "example1", .val = "帮我写一个猜数字游戏" },
        .{ .key = "example2", .val = "创建一个简单的计算器" },
        .{ .key = "example3", .val = "写一个文件整理脚本" },
        .{ .key = "example4", .val = "做一个天气查询工具" },
        .{ .key = "you", .val = "你" },
        .{ .key = "current_question", .val = "当前问题" },
        .{ .key = "history", .val = "历史问题" },
        .{ .key = "system", .val = "系统" },
        .{ .key = "thinking", .val = "思考中" },
        .{ .key = "ai_not_configured", .val = "AI 未配置。请在设置中填入 API Key。" },
        .{ .key = "out_of_memory", .val = "内存不足" },
        .{ .key = "thread_start_failed", .val = "启动请求线程失败" },
        .{ .key = "request_cancelled", .val = "请求已取消。" },
        .{ .key = "invalid_api_key", .val = "API Key 无效，请检查设置。" },
        .{ .key = "network_error", .val = "网络错误，请检查连接。" },
        .{ .key = "request_timeout", .val = "请求超时，请重试。" },
        .{ .key = "rate_limited", .val = "请求频率受限，请稍后重试。" },
        .{ .key = "server_error", .val = "AI 服务器错误，请稍后重试。" },
        .{ .key = "response_failed", .val = "获取 AI 响应失败。" },
        .{ .key = "unknown_error", .val = "未知错误。" },
        .{ .key = "parse_failed", .val = "解析 AI 响应失败" },
        .{ .key = "lang_mismatch", .val = "语言不匹配" },
        .{ .key = "code_exec_failed", .val = "代码执行失败" },
        .{ .key = "task_completed", .val = "<<<DONE>>> 任务已完成。" },
        .{ .key = "query_env_failed", .val = "<<<ERROR>>> 查询环境失败" },
        .{ .key = "query_files_failed", .val = "<<<ERROR>>> 查询文件失败" },
        .{ .key = "autoloop_max", .val = "<<<DONE>>> 自动循环已达最大迭代次数，停止。" },
        .{ .key = "lang_mismatch_warn", .val = "[系统] 语言不匹配：AI 生成了 {s} 代码，但环境已锁定为 {s}。仍将执行。" },

        // Code workspace
        .{ .key = "view", .val = "查看" },
        .{ .key = "edit", .val = "编辑" },
        .{ .key = "save", .val = "保存" },
        .{ .key = "test_conn", .val = "测试连接" },
        .{ .key = "file_saved", .val = "文件已保存" },
        .{ .key = "save_failed", .val = "保存失败" },
        .{ .key = "run", .val = "运行" },
        .{ .key = "copy", .val = "复制" },
        .{ .key = "no_file_open", .val = "未打开文件" },
        .{ .key = "open_file_hint", .val = "从资源管理器打开文件开始编辑。" },
        .{ .key = "file_preview", .val = "文件预览" },
        .{ .key = "ai_reply", .val = "AI回复" },
        .{ .key = "no_ai_reply", .val = "暂无AI回复" },
        .{ .key = "ai_code", .val = "AI 代码" },
        .{ .key = "generating", .val = "生成中..." },
        .{ .key = "unsupported_lang", .val = "不支持的语言" },
        .{ .key = "interpreter_not_installed", .val = "解释器未安装" },
        .{ .key = "execution_failed", .val = "执行失败" },
        .{ .key = "invalid_code", .val = "代码无效" },
        .{ .key = "execution_timeout", .val = "执行超时" },
        .{ .key = "unknown_error2", .val = "未知错误" },
        .{ .key = "round", .val = "第 {d} 轮" },
        .{ .key = "blocks", .val = "({d} 个代码块)" },
        .{ .key = "success", .val = "成功" },
        .{ .key = "retry", .val = "重试" },
        .{ .key = "completed", .val = "  完成  ({d}ms)" },
        .{ .key = "needs_attention", .val = "  需要关注  ({d}ms)" },
        .{ .key = "browser_open", .val = "浏览器打开" },
        .{ .key = "exec_engine_not_init", .val = "执行引擎未初始化" },
        .{ .key = "no_code_editor", .val = "编辑器中没有代码" },

        // File tree
        .{ .key = "no_folder", .val = "未打开文件夹" },
        .{ .key = "refreshing", .val = "  刷新中..." },
        .{ .key = "new_file", .val = "新建文件" },
        .{ .key = "new_folder", .val = "新建文件夹" },
        .{ .key = "open_file", .val = "打开文件" },
        .{ .key = "expand_all", .val = "全部展开" },
        .{ .key = "collapse", .val = "折叠" },
        .{ .key = "delete", .val = "删除" },
        .{ .key = "copy_path", .val = "复制路径" },
        .{ .key = "refresh", .val = "刷新" },
        .{ .key = "enter_name", .val = "输入名称..." },
        .{ .key = "delete_title", .val = "删除" },
        .{ .key = "delete_confirm", .val = "确定要删除\"{s}\"？" },
        .{ .key = "delete_cannot_undo", .val = "此操作不可撤销。" },
        .{ .key = "ok", .val = "确定" },

        // Status bar
        .{ .key = "ai_ready", .val = "AI 就绪" },
        .{ .key = "ai_thinking", .val = "AI 思考中" },
        .{ .key = "ai_error", .val = "AI 错误" },
        .{ .key = "ai_off", .val = "AI 未连接" },
        .{ .key = "files_msgs", .val = "{s}  {d} 个文件 |  {s}  {d} 条消息" },
        .{ .key = "phase_idle", .val = "空闲" },
        .{ .key = "phase_running", .val = "运行中" },
        .{ .key = "phase_success", .val = "成功" },
        .{ .key = "phase_failed", .val = "失败" },

        // App dialogs
        .{ .key = "about_desc1", .val = "基于 Zig 和 Dear ImGui 构建的 AI 编程 IDE。" },
        .{ .key = "about_desc2", .val = "支持双向标识符协议，实现 AI 与系统的结构化通信。" },
        .{ .key = "about_license", .val = "许可证: MIT" },
        .{ .key = "about_built", .val = "使用 Zig 0.16.0 + Dear ImGui + GLFW 3.4 构建" },
        .{ .key = "api_config", .val = "API 配置" },
        .{ .key = "model_params", .val = "模型参数" },
        .{ .key = "appearance", .val = "外观" },
        .{ .key = "dark_theme", .val = "深色主题" },
        .{ .key = "autoloop", .val = "自动循环" },
        .{ .key = "enable_autoloop", .val = "启用自动循环" },
        .{ .key = "autoloop_hint", .val = "(自动继续 AI 工作流)" },
        .{ .key = "max_iterations", .val = "最大迭代次数:" },
        .{ .key = "layout_presets", .val = "布局预设" },
        .{ .key = "layout_hint", .val = "选择布局预设。拖拽面板边框调整大小。右键标签栏可取消停靠/重新排列。" },
        .{ .key = "layout_default", .val = "默认（三栏）" },
        .{ .key = "layout_wide", .val = "宽编辑器（两栏）" },
        .{ .key = "layout_focus", .val = "专注模式（单栏）" },
        .{ .key = "layout_reset", .val = "重置布局" },
        .{ .key = "style_theme", .val = "主题" },
        .{ .key = "style_spacing", .val = "间距与圆角" },
        .{ .key = "style_rounding", .val = "窗口圆角: %.1f" },
        .{ .key = "style_padx", .val = "框架内边距 X: %.1f" },
        .{ .key = "style_itemspacing", .val = "元素间距: %.1f" },
        .{ .key = "style_hint", .val = "拖动滑块实时预览。改动即时生效。" },
        .{ .key = "theme_mocha", .val = "(Catppuccin Mocha)" },
        .{ .key = "add_key", .val = "添加 Key" },
        .{ .key = "add_model", .val = "添加模型" },
        .{ .key = "model_name", .val = "模型名称" },
        .{ .key = "save_edit", .val = "保存编辑" },
        .{ .key = "key_name", .val = "供应商" },
        .{ .key = "models", .val = "模型" },
        .{ .key = "api_key", .val = "API Key" },

        // Status messages
        .{ .key = "session_saved", .val = "会话已保存" },
        .{ .key = "session_saved_path", .val = "会话已保存到 .zterm/session.json" },
        .{ .key = "session_loaded", .val = "会话已加载" },
        .{ .key = "load_session_failed", .val = "加载会话失败（文件可能不存在）" },
        .{ .key = "save_session_failed", .val = "保存会话失败" },
        .{ .key = "session_auto_loaded", .val = "会话已从 .zterm/session.json 自动加载" },
        .{ .key = "invalid_file_path", .val = "无效的文件路径" },
        .{ .key = "loaded", .val = "已加载: {s}" },
        .{ .key = "file_loaded", .val = "文件已加载" },
    };
    for (pairs) |p| {
        if (std.mem.eql(u8, key, p.key)) return p.val;
    }
    return key;
}

fn tr_en(key: [:0]const u8) [:0]const u8 {
    const pairs = [_]struct { key: []const u8, val: [:0]const u8 }{
        // Menu bar
        .{ .key = "file", .val = "File" },
        .{ .key = "open_project", .val = "Open Project..." },
        .{ .key = "refresh_tree", .val = "Refresh Tree" },
        .{ .key = "save_session", .val = "Save Session" },
        .{ .key = "load_session", .val = "Load Session" },
        .{ .key = "exit", .val = "Exit" },
        .{ .key = "ai_menu", .val = "AI" },
        .{ .key = "settings", .val = "API KEY" },
        .{ .key = "clear_conversation", .val = "Clear Conversation" },
        .{ .key = "help", .val = "Help" },
        .{ .key = "about", .val = "About ZTerm" },
        .{ .key = "style_editor", .val = "Style Editor" },
        .{ .key = "layout_editor", .val = "Layout Editor" },
        .{ .key = "search", .val = "Search..." },
        .{ .key = "settings_btn", .val = "Settings" },
        .{ .key = "refresh_btn", .val = "Refresh" },
        .{ .key = "new_file_folder", .val = "New File / Folder" },
        .{ .key = "lang_ui", .val = "Language" },

        // Conversation
        .{ .key = "ai_assistant", .val = "AI Assistant" },
        .{ .key = "send", .val = "Send" },
        .{ .key = "stop", .val = "Stop" },
        .{ .key = "cancel", .val = "Cancel" },
        .{ .key = "clear", .val = "Clear" },
        .{ .key = "welcome", .val = "Welcome to ZTerm" },
        .{ .key = "welcome_desc", .val = "Tell AI what you want to build. It writes code, runs it, and fixes problems automatically." },
        .{ .key = "feature_lang", .val = "Write code in any language" },
        .{ .key = "feature_exec", .val = "Auto-execute and fix errors" },
        .{ .key = "feature_iter", .val = "Multi-round iterative improvement" },
        .{ .key = "feature_session", .val = "Save and load sessions" },
        .{ .key = "try_saying", .val = "Try saying:" },
        .{ .key = "example1", .val = "Help me write a number guessing game" },
        .{ .key = "example2", .val = "Create a simple calculator" },
        .{ .key = "example3", .val = "Make a file organizer script" },
        .{ .key = "example4", .val = "Build a weather query tool" },
        .{ .key = "you", .val = "You" },
        .{ .key = "current_question", .val = "Current Question" },
        .{ .key = "history", .val = "History" },
        .{ .key = "system", .val = "System" },
        .{ .key = "thinking", .val = "Thinking" },
        .{ .key = "ai_not_configured", .val = "AI not configured. Set API key in Settings." },
        .{ .key = "out_of_memory", .val = "Out of memory" },
        .{ .key = "thread_start_failed", .val = "Failed to start request thread" },
        .{ .key = "request_cancelled", .val = "Request cancelled." },
        .{ .key = "invalid_api_key", .val = "Invalid API key. Check settings." },
        .{ .key = "network_error", .val = "Network error. Check connection." },
        .{ .key = "request_timeout", .val = "Request timed out. Retry." },
        .{ .key = "rate_limited", .val = "Rate limited. Try later." },
        .{ .key = "server_error", .val = "AI server error. Try later." },
        .{ .key = "response_failed", .val = "Failed to get AI response." },
        .{ .key = "unknown_error", .val = "Unknown error." },
        .{ .key = "parse_failed", .val = "Failed to parse AI response" },
        .{ .key = "lang_mismatch", .val = "Language mismatch" },
        .{ .key = "code_exec_failed", .val = "Code execution failed" },
        .{ .key = "task_completed", .val = "<<<DONE>>> Task completed." },
        .{ .key = "query_env_failed", .val = "<<<ERROR>>> Failed to query environment" },
        .{ .key = "query_files_failed", .val = "<<<ERROR>>> Failed to query files" },
        .{ .key = "autoloop_max", .val = "<<<DONE>>> Auto-loop reached maximum iterations. Stopping." },
        .{ .key = "lang_mismatch_warn", .val = "[System] Language mismatch: AI generated {s} code, but environment is locked to {s}. Executing anyway." },

        // Code workspace
        .{ .key = "view", .val = "View" },
        .{ .key = "edit", .val = "Edit" },
        .{ .key = "save", .val = "Save" },
        .{ .key = "test_conn", .val = "Test Connection" },
        .{ .key = "file_saved", .val = "File saved" },
        .{ .key = "save_failed", .val = "Save failed" },
        .{ .key = "run", .val = "Run" },
        .{ .key = "copy", .val = "Copy" },
        .{ .key = "no_file_open", .val = "No file open" },
        .{ .key = "open_file_hint", .val = "Open a file from the Explorer to start editing." },
        .{ .key = "file_preview", .val = "File" },
        .{ .key = "ai_reply", .val = "AI Reply" },
        .{ .key = "no_ai_reply", .val = "No AI reply yet" },
        .{ .key = "ai_code", .val = "AI CODE" },
        .{ .key = "generating", .val = "Generating..." },
        .{ .key = "unsupported_lang", .val = "Unsupported language" },
        .{ .key = "interpreter_not_installed", .val = "Interpreter not installed" },
        .{ .key = "execution_failed", .val = "Execution failed" },
        .{ .key = "invalid_code", .val = "Invalid code" },
        .{ .key = "execution_timeout", .val = "Execution timed out" },
        .{ .key = "unknown_error2", .val = "Unknown error" },
        .{ .key = "round", .val = "Round {d}" },
        .{ .key = "blocks", .val = "({d} blocks)" },
        .{ .key = "success", .val = "OK" },
        .{ .key = "retry", .val = "RETRY" },
        .{ .key = "completed", .val = "  Completed  ({d}ms)" },
        .{ .key = "needs_attention", .val = "  Needs Attention  ({d}ms)" },
        .{ .key = "browser_open", .val = "Open in Browser" },
        .{ .key = "exec_engine_not_init", .val = "Execution engine not initialized" },
        .{ .key = "no_code_editor", .val = "No code in editor" },

        // File tree
        .{ .key = "no_folder", .val = "No folder opened" },
        .{ .key = "refreshing", .val = "  Refreshing..." },
        .{ .key = "new_file", .val = "New File" },
        .{ .key = "new_folder", .val = "New Folder" },
        .{ .key = "open_file", .val = "Open File" },
        .{ .key = "expand_all", .val = "Expand All" },
        .{ .key = "collapse", .val = "Collapse" },
        .{ .key = "delete", .val = "Delete" },
        .{ .key = "copy_path", .val = "Copy Path" },
        .{ .key = "refresh", .val = "Refresh" },
        .{ .key = "enter_name", .val = "Enter name..." },
        .{ .key = "delete_title", .val = "Delete" },
        .{ .key = "delete_confirm", .val = "Are you sure you want to delete \\\"{s}\\\"?" },
        .{ .key = "delete_cannot_undo", .val = "This action cannot be undone." },
        .{ .key = "ok", .val = "OK" },

        // Status bar
        .{ .key = "ai_ready", .val = "AI Ready" },
        .{ .key = "ai_thinking", .val = "AI Thinking" },
        .{ .key = "ai_error", .val = "AI Error" },
        .{ .key = "ai_off", .val = "AI Off" },
        .{ .key = "files_msgs", .val = "{s}  {d} files |  {s}  {d} msgs" },
        .{ .key = "phase_idle", .val = "Idle" },
        .{ .key = "phase_running", .val = "Running" },
        .{ .key = "phase_success", .val = "OK" },
        .{ .key = "phase_failed", .val = "Failed" },

        // App dialogs
        .{ .key = "about_desc1", .val = "An AI-powered programming IDE built with Zig and Dear ImGui." },
        .{ .key = "about_desc2", .val = "Features a Bidirectional Identifier Protocol for structured AI-system communication." },
        .{ .key = "about_license", .val = "License: MIT" },
        .{ .key = "about_built", .val = "Built with Zig 0.16.0 + Dear ImGui + GLFW 3.4" },
        .{ .key = "api_config", .val = "API Configuration" },
        .{ .key = "model_params", .val = "Model Parameters" },
        .{ .key = "appearance", .val = "Appearance" },
        .{ .key = "dark_theme", .val = "Dark Theme" },
        .{ .key = "autoloop", .val = "Auto-Loop" },
        .{ .key = "enable_autoloop", .val = "Enable Auto-Loop" },
        .{ .key = "autoloop_hint", .val = "(auto-continue AI workflow)" },
        .{ .key = "max_iterations", .val = "Max Iterations:" },
        .{ .key = "layout_presets", .val = "Layout Presets" },
        .{ .key = "layout_hint", .val = "Choose a layout preset. Drag panel borders to resize. Right-click tab bar to undock." },
        .{ .key = "layout_default", .val = "Default (3-Panel)" },
        .{ .key = "layout_wide", .val = "Wide Editor (2-Panel)" },
        .{ .key = "layout_focus", .val = "Focus Mode (1-Panel)" },
        .{ .key = "layout_reset", .val = "Reset Layout" },
        .{ .key = "style_theme", .val = "Theme" },
        .{ .key = "style_spacing", .val = "Spacing & Rounding" },
        .{ .key = "style_rounding", .val = "Window Rounding: %.1f" },
        .{ .key = "style_padx", .val = "Frame Padding X: %.1f" },
        .{ .key = "style_itemspacing", .val = "Item Spacing: %.1f" },
        .{ .key = "style_hint", .val = "Adjust sliders to preview. Changes apply live." },
        .{ .key = "theme_mocha", .val = "(Catppuccin Mocha)" },
        .{ .key = "add_key", .val = "Add Key" },
        .{ .key = "add_model", .val = "Add Model" },
        .{ .key = "model_name", .val = "Model Name" },
        .{ .key = "save_edit", .val = "Save Edit" },
        .{ .key = "key_name", .val = "Provider" },
        .{ .key = "models", .val = "Models" },
        .{ .key = "api_key", .val = "API Key" },

        // Status messages
        .{ .key = "session_saved", .val = "Session saved" },
        .{ .key = "session_saved_path", .val = "Session saved to .zterm/session.json" },
        .{ .key = "session_loaded", .val = "Session loaded" },
        .{ .key = "load_session_failed", .val = "Load session failed (file may not exist)" },
        .{ .key = "save_session_failed", .val = "Save session failed" },
        .{ .key = "session_auto_loaded", .val = "Session auto-loaded from .zterm/session.json" },
        .{ .key = "invalid_file_path", .val = "Invalid file path" },
        .{ .key = "loaded", .val = "Loaded: {s}" },
        .{ .key = "file_loaded", .val = "File loaded" },
    };
    for (pairs) |p| {
        if (std.mem.eql(u8, key, p.key)) return p.val;
    }
    return key;
}
