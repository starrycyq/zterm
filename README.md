# ZTerm

ZTerm is an AI-powered programming IDE built with Zig 0.16.0 and Dear ImGui. It integrates an AI coding agent directly into a lightweight native editor, enabling autonomous code writing, execution, and file management through a bidirectional identifier protocol.

## Features

- **AI Coding Agent** - Autonomous multi-round coding loop with auto-execution and feedback
- **Bidirectional Identifier Protocol** - Structured communication between AI and system (CODE, TEST, FIX, WRITE_FILE, READ_FILE, EDIT_FILE, DONE, etc.)
- **Multi-tab Editor with View/Edit Modes** - Syntax-highlighted read-only view plus editable plain-text mode
- **Syntax Highlighting** - Tokenizer-based coloring for 16+ languages (keywords, strings, comments, numbers, operators)
- **File Explorer** - Create/delete operations with breadcrumb path navigation
- **CJK Font Support** - Chinese/Japanese/Korean rendering with proper IME candidate window positioning
- **Light & Dark Theme** - Catppuccin-inspired dual theme system
- **OpenAI-Compatible API** - Works with DeepSeek, ZhipuAI, or any compatible endpoint
- **Code Block Merging** - Same-language blocks merged automatically before execution
- **Multi-Runtime Execution** - Python, Zig, JavaScript, TypeScript, Go, Rust via subprocess
- **API Key Security** - XOR obfuscation for at-rest storage in config file
- **Lightweight** - ~8MB binary, no Electron, no web runtime

## Screenshots

*(Add screenshots here after first release)*

## Project Structure

```
src/
├── ai/                         # AI client (OpenAI-compatible, std.http)
│   └── client.zig
├── application/                # Application layer
│   ├── execution_engine.zig        # Execution engine (block merging + execution)
│   ├── script_parser.zig           # AI response parser
│   ├── state_machine.zig           # Phase state machine
│   ├── workspace_manager.zig       # Workspace management
│   ├── identifier_handlers.zig     # Identifier handlers (shared by GUI/CLI)
│   └── block_merger.zig            # Same-language block merging
├── core/                       # Core modules
│   ├── config.zig                  # Configuration (zterm.json)
│   ├── i18n.zig                    # Internationalization (zh/en)
│   ├── log.zig                     # Logging system
│   ├── state.zig                   # State management
│   └── json_utils.zig              # JSON utilities
├── domain/                     # Domain layer
│   ├── language.zig                # 16-language enum
│   ├── phase.zig                   # 11-phase enum
│   ├── script_block.zig            # ParseResult + ScriptBlock
│   ├── state.zig                   # Workflow state
│   └── workspace.zig               # Workspace model
├── infrastructure/             # Infrastructure layer
│   └── execution/
│   ├── execution_router.zig    # Execution router (subprocess management)
│   ├── interpreter_config.zig  # Interpreter config & availability detection
│   └── python_executor.zig     # Python executor
├── presentation/               # Presentation layer
│   └── common.zig
├── ui/                         # UI components
│   ├── conversation.zig            # AI chat panel (async + auto-loop)
│   ├── file_tree.zig               # File tree (create/delete/context menu)
│   ├── code_workspace.zig          # Multi-tab editor (View/Edit modes)
│   ├── markdown_render.zig         # Markdown rendering
│   ├── syntax_highlight.zig        # Syntax highlighting (lexer)
│   ├── status_bar.zig              # Status bar
│   ├── menu_bar.zig                # Menu bar
│   ├── theme.zig                   # Light/Dark theme system
│   ├── fonts.zig                   # Font loading (CJK + icons + DPI)
│   └── icons.zig                   # Font Awesome 6 glyph constants
├── app.zig                     # Main app (window, docking, IME callback)
├── main.zig                    # Entry point
├── main_test.zig               # Unit test entry
├── pipeline_test.zig           # CLI integration test
├── platform.zig                # Platform-specific (Win32 folder picker)
└── c.zig                       # Unified C import declarations

deps/                           # Bundled dependencies (no install needed)
├── GLFW/glfw-3.4.bin.WIN64/    # GLFW 3.4 headers + binaries
├── cimgui/                     # Dear ImGui + cimgui C bindings source
└── fonts/                      # Inter, JetBrains Mono, Font Awesome 6, app icon
```

## Build Requirements

- [Zig 0.16.0+](https://ziglang.org/) (tested with 0.16.0)
- MinGW-w64 (for C++ linking on Windows)
- Python 3.x, Node.js, or other language runtimes (for code execution)

> GLFW 3.4 binaries, cimgui source, and fonts are bundled in `deps/` — no manual dependency installation needed.

## Build & Run

```bash
zig build        # Build the IDE
zig build run    # Build and run
zig build test   # Run unit tests
```

## Configuration

Config file is located in the user config directory (Windows: `%APPDATA%\zterm\zterm.json`).

```json
{
  "window": { "width": 1400, "height": 900 },
  "api": {
    "max_tokens": 4096,
    "temperature": 0.7,
    "timeout_ms": 60000
  },
  "keys": [
    {
      "name": "DeepSeek",
      "endpoint": "https://api.deepseek.com/v1/chat/completions",
      "api_key": "YOUR_API_KEY",
      "models": [
        { "name": "DeepSeek Chat", "model_id": "deepseek-chat" }
      ]
    }
  ],
  "active_key": 0,
  "active_model": 0
}
```

API key can also be set via Settings dialog in the app (Ctrl+, or menu API KEY > 设置).

## Bidirectional Identifier Protocol

The core innovation of ZTerm is a structured communication protocol between the AI agent and the system:

### AI -> System
| Identifier | Purpose |
|---|---|
| `<<<CODE>>>` | Submit code for execution |
| `<<<TEST>>>` | Submit test code |
| `<<<FIX>>>` | Submit bug fix code |
| `<<<QUERY_ENV>>>` | Query execution environment |
| `<<<QUERY_FILES>>>` | List workspace files |
| `<<<WRITE_FILE>>>` | Write/create a file |
| `<<<READ_FILE>>>` | Read file contents |
| `<<<EDIT_FILE>>>` | Edit file via search/replace |
| `<<<DONE>>>` | Declare task complete |

### System -> AI
| Identifier | Content |
|---|---|
| `<<<EXEC_RESULT>>>` | exit_code, stdout, stderr, duration |
| `<<<ENV_INFO>>>` | OS, Python/Node versions |
| `<<<FILE_LIST>>>` | Workspace file listing |
| `<<<FILE_WRITTEN>>>` | Write result (path, size) |
| `<<<FILE_CONTENT>>>` | Read result (path, lines, content) |
| `<<<FILE_EDITED>>>` | Edit result (path, replacement count) |
| `<<<ERROR>>>` | Error details |

## Keyboard Shortcuts

- **Ctrl+O**: Open project folder
- **Ctrl+R / F5**: Refresh file tree
- **Ctrl+S**: Save session
- **Ctrl+L**: Clear conversation
- **Ctrl+,**: Open settings
- **Esc**: Cancel AI request

## Platform Support

- **Windows**: Fully supported (tested on Windows 10/11)
- **Linux**: Not yet supported (GLFW/ImGui deps need adaptation)
- **macOS**: Not yet supported

## Known Issues

- **Interactive scripts**: Scripts requiring keyboard input (e.g. `input()`) cannot run in subprocess mode — Run button is for non-interactive scripts only.
- **std.http TLS**: Uses Zig's native HTTP client for all requests.
- **GLFW IME**: Custom `Platform_SetImeDataFn` callback implemented for Windows IME candidate window positioning.

## Contributing

Contributions welcome! Please read CONTRIBUTING.md before submitting PRs.

## License

MIT

> AI生成
