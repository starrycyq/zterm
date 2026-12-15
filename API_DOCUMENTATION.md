# ZTerm API 文档

**版本**: 1.0.0
**最后更新**: 2026-12-05

---

## 核心枚举

### Language (domain/language.zig)

```zig
pub const Language = enum {
    Python, Zig, JavaScript, TypeScript, Go, Rust,
    C, Cpp, Java, Ruby, Shell, HTML, CSS, JSON, Markdown, PlainText, Unknown,
};
```

方法: `fromString`, `toString`, `getExtension`, `fromExtension`, `fromPath`, `isExecutable`, `isCodeFile`, `getSingleLineComment`, `getMultiLineComment`, `getDisplayName`

### Phase (domain/phase.zig)

```zig
pub const Phase = enum {
    Idle, Init, Plan, Tool, Explore, Code, Test, Fix, Review, Ask, Done,
};
```

方法: `fromString`, `toString`, `getDisplayName`, `getDescription`, `canTransitionTo`, `getPossibleNextPhases`, `isTerminal`, `getAllPhases`

---

## 标识符处理器 (application/identifier_handlers.zig)

GUI和CLI共享的纯函数模块，所有函数返回 `![]const u8`（caller必须free）。

```zig
/// 系统提示词常量
pub const SYSTEM_PROMPT: []const u8

/// 查询执行环境（真实subprocess调用python --version等）
pub fn handleQueryEnv(allocator: std.mem.Allocator, io: std.Io) ![]const u8

/// 列出工作区文件（最多200个，从project_path或cwd扫描）
pub fn handleQueryFiles(allocator: std.mem.Allocator, io: std.Io, project_path: []const u8) ![]const u8

/// 写文件（解析<<<WRITE_FILE>>>...<<<END_WRITE_FILE>>>，写入project_path或cwd）
pub fn handleWriteFile(allocator: std.mem.Allocator, io: std.Io, project_path: []const u8, ai_response: []const u8) ![]const u8

/// 读文件（解析<<<READ_FILE>>>...<<<END_READ_FILE>>>，从project_path或cwd读取，最大65536字节）
pub fn handleReadFile(allocator: std.mem.Allocator, io: std.Io, project_path: []const u8, ai_response: []const u8) ![]const u8

/// 搜索替换编辑文件（---search---/---replace---模式，从project_path或cwd读写）
pub fn handleEditFile(allocator: std.mem.Allocator, io: std.Io, project_path: []const u8, ai_response: []const u8) ![]const u8

/// 构建执行结果反馈（<<<EXEC_RESULT>>>格式）
pub fn buildExecFeedback(
    allocator: std.mem.Allocator,
    phase: Phase,
    exit_code: u8,
    outputs: [][]const u8,
    errors: [][]const u8,
    executed: u32,
    duration_ms: u64,
) ![]const u8
```

> **路径安全**: 所有文件操作通过 `isPathSafe()` 校验，拒绝包含 `..` 的路径遍历和绝对路径。

---

## 执行引擎 (application/execution_engine.zig)

```zig
pub const ExecutionEngine = struct {
    pub fn init(allocator: std.mem.Allocator, io: std.Io) !ExecutionEngine
    pub fn deinit(self: *ExecutionEngine) void
    pub fn setWorkspace(self: *ExecutionEngine, name: []const u8, path: []const u8) !void

    /// 处理完整AI响应（解析+状态转换+合并执行+结构化反馈）
    pub fn processAIResponse(self: *ExecutionEngine, context: ExecutionContext) ExecutionEngineError!ExecutionEngineResult

    /// 直接合并执行代码块（不涉及状态转换）
    pub fn executeBlocksMerged(self: *ExecutionEngine, blocks: []const ScriptBlock) ExecutionEngineError!ExecutionEngineResult

    pub fn getCurrentPhase(self: ExecutionEngine) Phase
    pub fn getCurrentLanguage(self: ExecutionEngine) Language
    pub fn setLanguage(self: *ExecutionEngine, language: Language) void
};

pub const ExecutionEngineResult = struct {
    success: bool,
    phase: Phase,
    exit_code: u8,        // 真实子进程退出码
    executed_blocks: u32,
    outputs: std.ArrayList([]const u8),
    errors: std.ArrayList([]const u8),
    duration_ms: u64,
};
```

---

## AI客户端 (ai/client.zig)

```zig
pub const DeepSeekClient = struct {
    /// 从配置初始化（支持任意OpenAI兼容端点）
    pub fn initWithConfig(
        allocator: std.mem.Allocator,
        io: std.Io,
        api_key: []const u8,
        base_url: []const u8,
        model: []const u8,
        timeout_ms: u32,
        max_tokens: u32,
        temperature: f32,
    ) !DeepSeekClient

    pub fn deinit(self: *DeepSeekClient) void

    /// 非流式请求（通过std.http）
    pub fn sendMessage(self: *DeepSeekClient, system_prompt: []const u8, user_msg: []const u8) ![]const u8

    /// 非流式请求（带多轮对话历史）
    pub fn sendMessageWithHistory(self: *DeepSeekClient, messages: []HistoryMessage) ![]const u8

    /// 非流式请求（带取消标志，用于GUI异步请求）
    pub fn sendMessageWithHistoryCancellable(self: *DeepSeekClient, messages: []HistoryMessage, cancel_flag: ?*std.atomic.Value(bool)) !?[]const u8
};
```

---

## 配置系统 (core/config.zig)

```zig
pub const AppConfig = struct {
    pub fn init(allocator: std.mem.Allocator, io: std.Io) !AppConfig
    pub fn deinit(self: *AppConfig) void
    pub fn saveToFile(self: *AppConfig, io: std.Io) ConfigError!void
    pub fn getActiveKey(self: *AppConfig) ?*ApiKey
    pub fn setApiKey(self: *AppConfig, key: []const u8) void
    pub fn getWindowSize(self: *AppConfig) WindowSize
    pub fn getApiConfig(self: *AppConfig) ApiConfig
};

pub const ApiKey = struct {
    name: []const u8,       // 供应商名称（如 "DeepSeek"）
    endpoint: []const u8,   // API端点URL
    api_key: []const u8,    // API密钥
    models: std.ArrayList(Model),
};

pub const Model = struct {
    name: []const u8,       // 显示名称
    model_id: []const u8,  // 模型ID
};

pub const ApiConfig = struct {
    endpoint: []const u8,
    model: []const u8,
    max_tokens: u32,
    temperature: f32,
    timeout_ms: u32,
};
```

> **多Key管理**: 支持配置多个API供应商（keys数组），每个供应商下可配置多个模型。通过 `active_key_idx` 和 `active_model_idx` 切换当前使用的供应商和模型。向后兼容旧单key格式。

---

## UI模块

### CodeWorkspace (ui/code_workspace.zig)

```zig
pub const OpenTab = struct {
    path: []const u8,           // 文件完整路径（owned）
    name: []const u8,           // 标签页显示名（owned）
    language: Language,          // 语言类型
    buffer: []u8,               // 编辑缓冲区（owned，动态分配）
    buffer_len: usize,
    view_mode: bool,            // true=View模式, false=Edit模式
    image_texture_id: ?u64,     // 图片预览纹理ID
    image_width: u32,
    image_height: u32,
};

pub const CodeWorkspace = struct {
    pub fn init(allocator: std.mem.Allocator, io: std.Io) CodeWorkspace
    pub fn deinit(self: *CodeWorkspace) void
    pub fn openFile(self: *CodeWorkspace, path: []const u8) bool  // 打开文件到新Tab
    pub fn closeTab(self: *CodeWorkspace, idx: usize) void        // 关闭Tab
    pub fn activeTab(self: *CodeWorkspace) ?*OpenTab              // 获取当前Tab
    pub fn getActiveCode(self: *CodeWorkspace) []const u8         // 当前代码内容
    pub fn saveActiveFile(self: *CodeWorkspace) bool              // 保存当前文件
    pub fn render(self: *CodeWorkspace, ...) void
};
```

### SyntaxHighlight (ui/syntax_highlight.zig)

```zig
/// 语法高亮渲染（只读显示）
/// 支持：keyword, string, comment, number, identifier, operator, punctuation
/// 自动跳过UTF-8 BOM，正确处理多字节CJK字符
pub fn renderCode(code: []const u8, lang: Language) void
```

### FileTreeManager (ui/file_tree.zig)

```zig
pub const FileTreeManager = struct {
    pub fn init(allocator: std.mem.Allocator, io: std.Io) FileTreeManager
    pub fn loadDirectory(self: *FileTreeManager, path: []const u8) FileTreeError!void
    pub fn refresh(self: *FileTreeManager) FileTreeError!void
    pub fn createFile(self: *FileTreeManager, dir_path: []const u8, name: []const u8) ![]const u8
    pub fn createDirectory(self: *FileTreeManager, dir_path: []const u8, name: []const u8) ![]const u8
    pub fn deletePath(self: *FileTreeManager, path: []const u8) !void
    pub fn getSelectedPath(self: *FileTreeManager) ?[]const u8
    pub fn render(self: *FileTreeManager) void
};
```

### Theme (ui/theme.zig)

```zig
pub const ThemeType = enum { light, dark };

pub fn applyTheme() void                    // 应用当前主题
pub fn setTheme(theme_type: ThemeType) void // 切换主题
pub fn getThemeType() ThemeType             // 获取当前主题
```

---

## 变更日志

### v1.0.0 (2026-07-26)
- 多Tab编辑器（View/Edit双模式）
- 语法高亮（15+语言词法分析）
- 暗色主题支持
- CJK字体与IME支持
- 面包屑路径导航
- 文件树增强（创建/删除）
- 配置GUI（Settings对话框）
- 快捷键系统
- 升级至 Zig 0.16.0

### v0.2.0 (2026-04-25)
- 双向标识符协议（9个AI标识符 + 7个系统标识符）
- 文件操作（WRITE/READ/EDIT_FILE）
- 代码块合并
- 真实退出码
- 标识符处理器共享模块
- CLI集成测试（环境变量配置）
- 开源准备

### v0.1.0 (2026-04-22)
- 初始版本
- 基础框架搭建
- GUI主程序运行

### v1.0.1 (2026-12-05)
- 配置持久化修复（saveToFile 保存全部字段：window/font/api/editor/log/theme）
- 文件操作统一使用 project_path（READ_FILE/EDIT_FILE/QUERY_FILES）
- AI客户端 max_tokens/temperature 可配置（不再硬编码）
- 执行超时看门狗（防止死循环代码永久阻塞）
- handleEditFile 解析重写（单遍扫描，修复 search/replace 状态不一致）
- script_parser 整数下溢修复
- getUserConfigDir 改用 APPDATA 环境变量
- 清理流式死代码（streamMessage/processStreamBuffer/extractContent）
- processAIResponsePipeline 重构（复用 ExecutionEngine.processAIResponse）
- workspace_manager 递归深度限制
- 文档全面对齐代码

> AI生成
