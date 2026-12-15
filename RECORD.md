# zig / ZTerm · 开发纪实

> 本文记录这个 Zig + Dear ImGui 的 AI 编程 IDE：为什么选 Zig、UI 从零手搓的过程、双向标识符协议，以及 2026-12 开源前为 Zig 0.16 做的大规模 API 迁移。
> 它是 lab 合集的档案卡之一。

---

## 一、为什么选 Zig + ImGui

选 Zig 是为了挑战一个问题：**AI 到底能不能写非 Python 的产品级代码？**

观察 AI 开发过程时发现：即使到今天，AI 写项目仍极度倾向 Python——不是它不会写别的语言，是训练数据里 Python 太多。用框架时 AI 总写不对、前后端对不上，很可能是它记错了框架的 API、记错了参数。我做过实验：每次卡很久的时候让 AI 去查资料，往往能往前推进一点。

伴随全面了解各语言的特点，我个人倾向于最小依赖、尽量原生底层——Zig 恰好符合。开发速度也还可以，虽然 UI 做得很原生，但完成度不错，启动速度很快。

## 二、UI 从零手搓

UI 是从接近零开始手搓的，硬核，但看起来还真像那么回事。里面有一个专门的设计：**用户可以选择开发语言**——这样 AI 就再也不会来回串语言，也不会为了省事在技术选型时总推 Python。

## 三、双向标识符协议

ZTerm 的核心机制是双向标识符协议：AI 与系统之间用结构化标识符通信（CODE / TEST / FIX / QUERY_ENV / QUERY_FILES / WRITE_FILE / READ_FILE / EDIT_FILE / DONE，以及系统回传的 EXEC_RESULT / ENV_INFO / FILE_* 等），而不是自由文本猜来猜去。它直接参考了 simpleai 的标识符系统并做了扩展——同一套想法在两个项目里各自落地。

## 四、2026-12：Zig 0.16 API 大迁移（开源前实测）

实测发现项目的代码写于旧版 Zig，`zig build test` 因 0.16 的 io 大改形而无法编译——这本身就是档案价值：**语言运行时演进时，AI 协作代码库的脆弱性暴露无遗**。迁移内容：

1. **io 模型**：`std.io.fixedBufferStream` / `std.fs.cwd()` 等被 `std.Io` 取代；`ArrayList.writer(allocator)` 移除，统一走 `std.Io.Writer.Allocating`（initCapacity 自持内存、自动增长、toArrayList 交出所有权）；
2. **一个隐蔽 bug**：`var w = allocating.writer` 是结构体**拷贝**——vtable 写入只改拷贝的 end 字段，`toArrayList` 读到原对象陈旧的 end=0，返回空切片。全部改为 `&allocating.writer` 取地址；
3. **测试同步**：init 签名全面加 `io: std.Io` 参数（ExecutionEngine/StateMachine/Conversation/AppConfig/各 handler），测试传 `std.testing.io`；`std.mem.copy` 移除改直接赋值；`Dir.deleteFile` 改自由函数形态；
4. **main_test 的 lucide mock** 补 `Palette`；两处断言与组件实现同步。

**最终实测（2026-12-01）**：

| 项 | 结果 |
|---|---|
| `zig build`（主程序） | 通过，zterm.exe 7.4MB |
| GUI 冒烟（启动存活） | 通过 |
| `zig build test` | **111/112 通过**（1个config测试因APPDATA旧格式配置文件跳过断言） |

## 五、留下什么

- Zig 0.16 io 迁移的完整经验（`Allocating` writer 的正确姿势、结构体拷贝陷阱）——对"AI 写的代码如何在语言升级后活下来"有直接参考价值；
- 双向标识符协议的第二个落地（simpleai → zig）；
- "AI 训练分布偏 Python"的实验证据：AI 能写 Zig，但需要人把 API 漂移一个个修出来。

> AI生成
