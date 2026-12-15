const std = @import("std");
const app = @import("app.zig");
const InterpreterConfig = @import("infrastructure/execution/interpreter_config.zig").InterpreterConfig;

pub fn main(init: std.process.Init) !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer {
        const leaked = gpa.deinit();
        if (leaked == .leak) {
            std.log.err("Memory leak detected!", .{});
        }
    }
    const allocator = gpa.allocator();

    // 创建应用实例
    var application = app.App.init(allocator, init.io);
    defer application.deinit();

    // 初始化
    try application.initialize();

    // 运行主循环
    try application.run();

    // 清理全局资源
    InterpreterConfig.deinitCache();
}
