# ZTerm 项目设计

## 项目概述

ZTerm — AI驱动的编程IDE，用Zig和Dear ImGui构建。

核心定位：将AI编程代理集成到编辑器中，通过双向标识符协议实现自主代码编写、测试和文件管理。

## 技术栈

- **编程语言**: Zig 0.16.0
- **GUI框架**: GLFW 3.4 + Dear ImGui (cimgui C绑定)
- **图形渲染**: OpenGL 3.3+
- **HTTP通信**: std.http（Zig标准库）
- **字体**: Inter + JetBrains Mono + Font Awesome 6 + msyh.ttc (CJK)
- **构建系统**: Zig Build System

## 核心设计

### 双向标识符协议

AI与系统通过结构化标识符通信，而非自由文本。系统提示词描述能力（赋能），而非限制。

- AI使用 `<<<CODE>>>`、`<<<WRITE_FILE>>>` 等标识符向系统发出指令
- 系统使用 `<<<EXEC_RESULT>>>`、`<<<FILE_WRITTEN>>>` 等标识符返回结果
- 每个标识符都有明确定义的输入输出格式

### 代码块合并

同一AI响应中的同语言代码块在执行前自动合并，避免Python类重定义冲突。

### 自包含执行

每轮执行独立——不累积代码。AI必须在每次提交中包含所有需要的定义。

### Auto-Loop

GUI模式下支持自动循环：代码执行完成后自动发送结果给AI，AI继续工作，直到 `<<<DONE>>>`。

## 目录结构

```
src/
├── ai/                    # AI客户端（OpenAI兼容）
│   └── client.zig
├── application/           # 应用层
│   ├── execution_engine.zig    # 执行引擎（代码块合并+执行）
│   ├── script_parser.zig       # AI响应解析器
│   ├── state_machine.zig       # Phase状态机
│   ├── workspace_manager.zig   # 工作区管理
│   ├── identifier_handlers.zig # 标识符处理器（共享）
│   └── block_merger.zig        # 代码块合并
├── core/                  # 核心模块
│   ├── config.zig              # 配置（zterm.json）
│   ├── log.zig                 # 日志系统
│   ├── state.zig               # 状态管理
│   ├── json_utils.zig          # JSON工具
│   └── i18n.zig                # 国际化（中/英）
├── domain/                # 领域层
│   ├── language.zig            # 16种语言枚举
│   ├── phase.zig               # 11个Phase枚举
│   ├── script_block.zig        # ParseResult + ScriptBlock
│   ├── state.zig               # 工作流状态
│   └── workspace.zig           # 工作区模型
├── infrastructure/        # 基础设施层
│   └── execution/
│       ├── execution_router.zig    # 执行路由（子进程管理+超时看门狗）
│       ├── interpreter_config.zig  # 解释器配置与可用性检测
│       └── python_executor.zig     # Python执行器
├── presentation/          # 表现层
│   └── common.zig
├── ui/                    # UI组件
│   ├── conversation.zig        # AI对话面板（异步+auto-loop）
│   ├── file_tree.zig           # 文件树（创建/删除/右键菜单）
│   ├── code_workspace.zig      # 多Tab编辑器（View/Edit模式）
│   ├── syntax_highlight.zig    # 语法高亮（词法分析）
│   ├── markdown_render.zig     # Markdown渲染
│   ├── status_bar.zig          # 状态栏
│   ├── menu_bar.zig            # 菜单栏
│   ├── theme.zig               # 明暗双主题
│   ├── fonts.zig               # 字体加载（CJK+图标+DPI）
│   └── icons.zig               # Font Awesome 6图标常量
├── app.zig               # 主应用（窗口、Docking、IME回调）
├── main.zig              # 入口
├── main_test.zig         # 单元测试入口
├── pipeline_test.zig     # CLI集成测试
├── platform.zig          # 平台相关（Win32文件夹选择器）
└── c.zig                 # C导入统一声明
```

---

*最后更新: 2026-12-05*

> AI生成
