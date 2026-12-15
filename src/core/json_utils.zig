const std = @import("std");

/// Write a JSON-escaped string to any writer.
/// Handles: ", \, newline, carriage return, tab, and control characters (< 0x20).
pub fn writeJsonString(writer: anytype, str: []const u8) !void {
    var w = writer;
    try w.writeByte('"');
    for (str) |ch| {
        switch (ch) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            else => {
                if (ch < 0x20) {
                    try w.print("\\u{x:0>4}", .{ch});
                } else {
                    try w.writeByte(ch);
                }
            },
        }
    }
    try w.writeByte('"');
}

/// Escape a string for JSON and return an allocated copy (without surrounding quotes).
pub fn jsonEscape(allocator: std.mem.Allocator, str: []const u8) ![]const u8 {
    var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 256) catch return error.OutOfMemory;
    var w = &allocating.writer;
    for (str) |ch| {
        switch (ch) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            else => {
                if (ch < 0x20) {
                    try w.print("\\u{x:0>4}", .{ch});
                } else {
                    try w.writeByte(ch);
                }
            },
        }
    }
    var owned = allocating.toArrayList();
    return owned.toOwnedSlice(allocator);
}

test "writeJsonString escapes special characters" {
    var allocating = std.Io.Writer.Allocating.initCapacity(std.testing.allocator, 256) catch return error.OutOfMemory;
    const w = &allocating.writer;

    try writeJsonString(w, "hello\nworld\"test\\path\tend");
    var owned = allocating.toArrayList();
    const result = owned.items;

    try std.testing.expect(std.mem.indexOf(u8, result, "\\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "\\\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "\\\\") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "\\t") != null);
    owned.deinit(std.testing.allocator);
}

test "jsonEscape returns escaped string without quotes" {
    const result = try jsonEscape(std.testing.allocator, "line1\nline2");
    defer std.testing.allocator.free(result);
    try std.testing.expectEqualStrings("line1\\nline2", result);
}
