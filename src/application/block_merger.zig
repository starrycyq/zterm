const std = @import("std");
const Language = @import("../domain/language.zig").Language;
const ScriptBlock = @import("../domain/script_block.zig").ScriptBlock;

pub const BlockEntry = struct { lang: Language, code: []const u8 };

pub const GroupedBlocks = struct {
    python_code: std.ArrayList(u8),
    js_code: std.ArrayList(u8),
    other: std.ArrayList(BlockEntry),
};

pub const GroupError = error{OutOfMemory};

pub fn groupBlocks(allocator: std.mem.Allocator, blocks: []const ScriptBlock) GroupError!GroupedBlocks {
    var result = GroupedBlocks{
        .python_code = std.ArrayList(u8).empty,
        .js_code = std.ArrayList(u8).empty,
        .other = std.ArrayList(BlockEntry).empty,
    };
    errdefer deinitGroupedBlocks(&result, allocator);

    for (blocks) |block| {
        switch (block.language) {
            .Python => {
                if (result.python_code.items.len > 0) {
                    try result.python_code.appendSlice(allocator, "\n\n");
                }
                try result.python_code.appendSlice(allocator, block.content);
            },
            .JavaScript => {
                if (result.js_code.items.len > 0) {
                    try result.js_code.appendSlice(allocator, "\n\n");
                }
                try result.js_code.appendSlice(allocator, block.content);
            },
            else => try result.other.append(allocator, .{ .lang = block.language, .code = block.content }),
        }
    }
    return result;
}

pub fn deinitGroupedBlocks(gb: *GroupedBlocks, allocator: std.mem.Allocator) void {
    gb.python_code.deinit(allocator);
    gb.js_code.deinit(allocator);
    gb.other.deinit(allocator);
}
