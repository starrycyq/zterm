# ZTerm 技术架构

## 系统架构

```
┌─────────────────────────────────────────────────────────┐
│                    ZTerm Application                    │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌───────────┐  │
│  │  App     │ │Conversation│ │FileTree  │ │CodeWorksp │  │
│  │  (main)  │ │  Panel    │ │          │ │   ace     │  │
│  └──────────┘ └──────────┘ └──────────┘ └───────────┘  │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐                │
│  │StatusBar │ │ MenuBar  │ │  Theme   │                │
│  └──────────┘ └──────────┘ └──────────┘                │
└───────────────────────┬─────────────────────────────────┘
                        │
┌───────────────────────┼─────────────────────────────────┐
│  Application Layer    │                                 │
│  ┌──────────┐ ┌──────┴───┐ ┌──────────┐ ┌───────────┐  │
│  │Execution │ │Script    │ │State     │ │Identifier │  │
│  │Engine    │ │Parser    │ │Machine   │ │Handlers   │  │
│  └──────────┘ └──────────┘ └──────────┘ └───────────┘  │
├─────────────────────────────────────────────────────────┤
│  Domain Layer                                          │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌───────────┐  │
│  │Language  │ │  Phase   │ │ScriptBlk │ │  State    │  │
│  │(16+ lang)│ │(11 phase)│ │          │ │           │  │
│  └──────────┘ └──────────┘ └──────────┘ └───────────┘  │
├─────────────────────────────────────────────────────────┤
│  Infrastructure Layer                                  │
│  ┌──────────┐ ┌──────────┐ ┌──────────┐                │
│  │Execution │ │Interpreter│ │Python    │                │
│  │Router    │ │Config    │ │Executor  │                │
│  └──────────┘ └──────────┘ └──────────┘                │
└───────────────────────┬─────────────────────────────────┘
                        │
┌───────────────────────┼─────────────────────────────────┐
│  AI Layer                                                │
│  ┌──────────┐                                            │
│  │AI Client │ (std.http, OpenAI-compatible)              │
│  └──────────┘                                            │
└─────────────────────────────────────────────────────────┘
```

## 核心模块

### 1. 双向标识符协议

ZTerm 的核心创新是 AI 与系统之间的结构化通信协议：

```
AI ──→ 系统                系统 ──→ AI
<<<CODE>>>        ──→      <<<EXEC_RESULT>>>
<<<TEST>>>        ──→      <<<EXEC_RESULT>>>
<<<FIX>>>         ──→      <<<EXEC_RESULT>>>
<<<WRITE_FILE>>>  ──→      <<<FILE_WRITTEN>>>
<<<READ_FILE>>>   ──→      <<<FILE_CONTENT>>>
<<<EDIT_FILE>>>   ──→      <<<FILE_EDITED>>>
<<<QUERY_ENV>>>   ──→      <<<ENV_INFO>>>
<<<QUERY_FILES>>> ──→      <<<FILE_LIST>>>
<<<DONE>>>        ──→      (结束)
```

所有 handler 逻辑集中在 `identifier_handlers.zig`，GUI 和 CLI 测试共享同一套实现。

### 2. 代码执行流程

```
1. AI响应 → ScriptParser解析
2. 提取可执行代码块（按语言分组）
3. 同语言代码块合并（Python块合并、JS块合并）
4. ExecutionRouter → 子进程执行
5. 收集结果（真实exit_code、stdout、stderr）
6. buildExecFeedback → 结构化反馈给AI
7. Auto-loop → 自动发送下一轮请求
```

### 3. Phase 状态机

```
Idle → Init → Plan → Tool → Explore → Code → Test → Fix → Review → Ask → Done
```

阶段不绑定语言（语言由用户选择）。代码块存在但无阶段标记时默认为 Code 阶段。

## UI 架构

使用 Dear ImGui 即时模式 GUI，采用三栏 Docking 布局：

- **Explorer 面板**（左）- 文件树，支持创建/删除文件和文件夹
- **Editor 面板**（中）- 多 Tab 编辑器
  - View 模式：语法高亮只读显示（`syntax_highlight.zig` 实现词法分析）
  - Edit 模式：`InputTextMultiline` 可编辑 + Save 按钮
  - Tab 切换：`ImGuiTabItemFlags_SetSelected` 强制激活
  - 面包屑路径：`folder_open` 图标 + chevron 分隔符
- **AI Chat 面板**（右）- 异步对话 + auto-loop
- **状态栏** - FPS、文件数、消息数、执行状态
- **菜单栏** - File / AI / Help / API KEY

## 字体系统

- 多层字体层级：`title` (18px) / `body` (16px) / `small` (13px) / `code` (15px JetBrains Mono)
- CJK 字体合并：`msyh.ttc` 合并到所有 UI 字体（解决中文显示）
- Font Awesome 6 图标合并到所有字体
- DPI 缩放：根据 `glfwGetWindowContentScale` 自动缩放

## IME 实现

GLFW 后端不提供 `Platform_SetImeDataFn`，自行实现：

- `imeDataCallback`：ImGui 光标位置 → `ScreenToClient` → `ImmSetCompositionWindow`
- `CFS_POINT` 模式定位候选窗到光标处

## 主题系统

- 明暗双主题（Catppuccin 灵感）
- 三层背景层级：`bg_primary`（白）→ `bg_secondary`（浅灰）→ `bg_outer`（灰）
- 品牌色 `#2563EB`（蓝色）
- 语法高亮配色：keyword（紫） / string（绿） / comment（灰） / number（琥珀）

## HTTP 通信

- **非流式请求**：使用 `std.http`（Zig 标准库，TLS 在 0.15.2 修复）
- AI 客户端为通用 OpenAI 兼容实现，支持 DeepSeek、ZhipuAI 等任意兼容端点
- 支持多 Key 管理（多个供应商 + 每个供应商多个模型）

---

*最后更新: 2026-12-07*

> AI生成
