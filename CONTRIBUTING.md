# Contributing to ZTerm

Thanks for your interest in contributing! ZTerm is an AI-powered IDE built with Zig and Dear ImGui.

## Prerequisites

- Zig 0.16.0+
- MinGW-w64 (Windows)
- Git

## Getting Started

```bash
git clone https://github.com/starrycyq/zterm.git
cd zterm
zig build run
```

## Development Workflow

1. Fork the repo and create a feature branch
2. Make your changes
3. Ensure it builds: `zig build`
4. Run tests: `zig build test`
5. Submit a pull request

## Code Style

- Follow Zig's official formatting (`zig fmt`)
- Use descriptive names for functions and variables
- Add comments for complex logic (especially ImGui state management)
- Keep functions focused — one responsibility per function

## Project Structure

ZTerm follows a layered architecture:

- `src/ui/` — ImGui-based UI components (conversation panel, file tree, code editor, syntax highlighting, theming, fonts, icons)
- `src/application/` — Business logic (execution engine, AI response parsing, phase state machine, workspace management, code block merging, identifier handlers)
- `src/domain/` — Domain models (Language, Phase, ScriptBlock, workflow state, workspace)
- `src/ai/` — AI client (OpenAI-compatible HTTP communication)
- `src/core/` — Cross-cutting concerns (config, i18n, logging, state, JSON utilities)
- `src/infrastructure/` — Infrastructure layer (execution router for subprocess management, interpreter configuration and availability detection, Python executor)
- `src/presentation/` — Presentation-layer shared helpers

## Reporting Issues

- Use GitHub Issues
- Include: OS, Zig version, steps to reproduce, expected vs actual behavior
- Screenshots are helpful for UI bugs

## Pull Request Guidelines

- One feature/fix per PR
- Clear commit messages
- Update documentation if needed
- Test your changes thoroughly

## Areas Needing Help

- Linux/macOS platform support
- Additional language syntax highlighting
- Code folding and search/replace
- Git integration
- Plugin system

## License

By contributing, you agree that your contributions will be licensed under the MIT License.

> AI生成
