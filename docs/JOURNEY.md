# ZTerm 开发纪实

## 项目简介

ZTerm 是一个基于 Zig + Dear ImGui 的 AI 编程 IDE，主打"可选语言"——用户选定一种编程语言，AI 在整个工作流中只用该语言写代码、执行、迭代。核心创新是一套双向标识符协议，AI 和系统通过标识符通信，用户不可见，由系统解析后以不同样式块呈现。

## 开发历程

### 第一阶段：全面代码审查

对项目约 5000 行 Zig 代码做全面审查，发现 18 个问题，按严重程度分三级：

- P1（安全/正确性）：DeepSeekClient 悬空指针、ScriptParser 差一错误、API Key 明文日志、配置文件明文存储
- P2（健壮性）：compressMemory O(n²)、自旋锁忙等、死代码、路径安全不完整、临时文件写入 CWD
- P3（代码质量）：会话格式不一致、AI 指针冗余、错误吞掉、模型切换逻辑嵌在 render 等

全部修复，构建通过，111 测试全绿。

### 第二阶段：崩溃修复

用户报告"打开别的项目崩溃"，通过 Windows API 写文件日志定位到三个根因：

1. `setTempDir` 存了 slice 但没 dupe，紧接着 free，temp_dir 悬空
2. `loadFromFile` 没有先取消未完成的 AI 请求线程，直接修改 messages 列表，数据竞争
3. 文件树 `renderNode` 捕获旧 root 指针，按钮点击触发 `loadDirectory` 销毁旧 root，use-after-free

三个都修了，构建通过，111 测试全绿。

### 第三阶段：API Key 混淆

为安全给配置文件里的 API Key 做 XOR 混淆。踩了三个坑：

1. XOR 0x5A 是自身逆运算——`deobfuscate(明文) = 乱码`，`decoded != raw` 恒为 true，永远用乱码当 key
2. 改为检查 `sk-` 前缀——但用户的 key 是 `ms-` 开头，不匹配，又走错分支
3. 最终加前缀标记 `XOR:` 区分格式——有前缀则解密，没有则当明文，向后兼容

### 第四阶段：AI 回复渲染重构

这是最大的一块。用户要求 AI 回复按标识符结构化呈现，而不是平铺文本。

**设计文档**（docs/DESIGN.html）定义了：
- 双向标识符协议（AI→System 和 System→AI）
- 解析策略（同时处理 `<<<` 和 ` ``` `）
- 显示策略（段类型样式表）
- 渲染流程（对话历史流渲染）

**实现**：
- 段类型枚举新增 ExecResult、EnvInfo、FileList、FileWritten、FileContent、FileEdited、Error
- 解析器增强：同时识别 `<<<` 标识符和 markdown 代码块，排除 END_ 结束标记
- 渲染器重写：单个滚动容器，各段连续渲染，颜色区分类型，无边框
- 纯文本 markdown 标记剥离（`**`、`##`）
- 代码块可折叠卡片 + 唯一 ID（消除 ImGui ID 冲突）
- 对话历史流渲染（中间面板显示完整对话流，不是只显示最新回复）

踩的坑：
- `stripMarkdown` 返回栈缓冲切片，函数返回后栈被覆盖，下一帧渲染乱码——改为传入调用方缓冲
- 代码块 `CollapsingHeader` 没加唯一 ID，多个代码块冲突——加 `##code_{counter}` 后缀
- 渲染器每段用 `BeginChild` 带边框，内容被拆散、中间空白——改为单个滚动容器连续渲染

### 第五阶段：UI 调整

- 右侧对话区：只显示用户问题，可折叠，当前展开历史折叠
- 中间区：默认 AI 回复模式，文件打开时切文件视图，AI 回复时切回
- 移除：搜索框（递归遍历导致崩溃）、清空/复制/测试按钮、菜单栏刷新按钮
- 设置按钮：改成第四个顶级菜单项"API KEY"，和文件/AI/帮助并列，点击打开设置窗口（覆盖中间面板区域）
- 文件树刷新按钮保留
- Run 按钮静默化（`create_no_window = true`）
- 设置窗口：覆盖中间 Editor 面板区域，Ctrl+, 快捷打开

### 第六阶段：测试补充

替换了两个 debug-print 测试（只打印不断言），补充了有实际断言的测试：

- Parser: 混合内容验证 HTML/Python 代码块和 ExecResult 段类型
- Parser: 系统标识符验证 FileWritten/Error/EnvInfo 段类型
- Parser: END_ 标记不被当作独立标识符（验证排除逻辑）

111 测试全绿。

## 双向标识符协议

ZTerm 的核心创新。AI 和系统通过 `<<<XXX>>>` 标识符通信，标识符对用户不可见，系统解析后以不同样式块呈现。

**AI → System**：`<<<CODE>>>`、`<<<TEST>>>`、`<<<FIX>>>`、`<<<QUERY_ENV>>>`、`<<<QUERY_FILES>>>`、`<<<WRITE_FILE>>>`、`<<<READ_FILE>>>`、`<<<EDIT_FILE>>>`、`<<<DONE>>>`

**System → AI**：`<<<EXEC_RESULT>>>`、`<<<ENV_INFO>>>`、`<<<FILE_LIST>>>`、`<<<FILE_WRITTEN>>>`、`<<<FILE_CONTENT>>>`、`<<<FILE_EDITED>>>`、`<<<ERROR>>>`

AI 回复可能是混合内容（纯文本 + 代码块 + 执行结果 + 文件操作），解析器按标识符和 markdown 代码块分割成段，每段按类型渲染：
- 纯文本：无边框，正常字体
- 代码段：微妙背景色 + 语法高亮 + 可折叠卡片
- 执行结果：绿/黄背景
- 文件操作：蓝/绿背景
- 错误：红背景

整个对话流在一个滚动容器内，只有一个滚动条，段自适应高度无内部滚动条。

## 技术栈

- Zig 0.16（系统级语言，内存安全，无 GC）
- Dear ImGui（ Immediate Mode GUI）
- GLFW + OpenGL 3（窗口和渲染）
- DeepSeek API（AI 后端）
- Windows COM（文件夹选择对话框）

## 已知问题

- 设置窗口通过菜单点击可弹出，覆盖中间 Editor 面板区域；Ctrl+, 快捷打开
- 交互式脚本（如需要键盘输入的程序）不能在子进程管道模式下运行，Run 按钮只适合非交互式脚本

## 开发节奏

一点一点来，别着急。每个功能单独验证稳不稳再推进。长任务用后台运行+轮询。纪实流程：用户讲述→AI 润色→写可编辑 HTML 底稿→用户直接改→AI 以 HTML 为准回写→子智能体多视角审→收口提交。

> AI生成
