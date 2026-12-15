//! 文件统计工具（占位版：第 1 步只输出行数，第 3 步补全完整 CLI）

const std = @import("std");
const count = @import("count.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const args = try std.process.argsAlloc(gpa.allocator());
    defer gpa.allocator().free(args);

    if (args.len < 2) {
        std.debug.print("用法: {s} <文件...>\n", .{args[0]});
        return error.Usage;
    }

    for (args[1..]) |path| {
        const lines = try count.countLines(path, gpa.allocator());
        std.debug.print("{s}: 行数 = {}\n", .{ path, lines });
    }
}