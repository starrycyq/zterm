const std = @import("std");
const log = @import("log.zig");

pub const MessageType = enum {
    User,
    AI,
    System,
};

pub const Message = struct {
    msg_type: MessageType,
    content: []const u8,
    is_streaming: bool = false,
};

/// 应用状态管理（V3 分块架构）
pub const AppState = struct {
    allocator: std.mem.Allocator,
    messages: std.ArrayList(Message),
    is_ai_processing: bool = false,
    current_ai_content: std.ArrayList(u8),

    pub fn init(allocator: std.mem.Allocator) !AppState {
        return .{
            .allocator = allocator,
            .messages = try std.ArrayList(Message).initCapacity(allocator, 64),
            .current_ai_content = try std.ArrayList(u8).initCapacity(allocator, 4096),
        };
    }

    pub fn deinit(self: *AppState) void {
        for (self.messages.items) |msg| {
            self.allocator.free(msg.content);
        }
        self.messages.deinit(self.allocator);
        self.current_ai_content.deinit(self.allocator);
    }

    /// 添加用户消息
    pub fn addUserMessage(self: *AppState, content: []const u8) !void {
        const copy = try self.allocator.dupe(u8, content);
        try self.messages.append(self.allocator, .{
            .msg_type = .User,
            .content = copy,
        });
        log.info("[State] User message added: {s}", .{content});
    }

    /// 添加系统消息
    pub fn addSystemMessage(self: *AppState, content: []const u8) !void {
        const copy = try self.allocator.dupe(u8, content);
        try self.messages.append(self.allocator, .{
            .msg_type = .System,
            .content = copy,
        });
        log.info("[State] System message added: {s}", .{content});
    }

    /// 开始 AI 流式响应
    pub fn startAIStream(self: *AppState) !void {
        self.is_ai_processing = true;
        self.current_ai_content.clearRetainingCapacity();

        const placeholder = try self.allocator.dupe(u8, "...");
        try self.messages.append(self.allocator, .{
            .msg_type = .AI,
            .content = placeholder,
            .is_streaming = true,
        });
        log.info("[State] AI stream started", .{});
    }

    /// 追加 AI 内容
    pub fn appendAIContent(self: *AppState, content: []const u8) !void {
        try self.current_ai_content.appendSlice(self.allocator, content);

        if (self.messages.items.len > 0) {
            const last_idx = self.messages.items.len - 1;
            if (self.messages.items[last_idx].msg_type == .AI and
                self.messages.items[last_idx].is_streaming)
            {
                self.allocator.free(self.messages.items[last_idx].content);
                self.messages.items[last_idx].content = try self.allocator.dupe(
                    u8,
                    self.current_ai_content.items,
                );
            }
        }
    }

    /// 结束 AI 流式响应
    pub fn endAIStream(self: *AppState) void {
        self.is_ai_processing = false;
        self.current_ai_content.clearRetainingCapacity();

        if (self.messages.items.len > 0) {
            const last_idx = self.messages.items.len - 1;
            if (self.messages.items[last_idx].msg_type == .AI) {
                self.messages.items[last_idx].is_streaming = false;
            }
        }
        log.info("[State] AI stream ended", .{});
    }

    /// 获取所有消息（直接引用，用于渲染）
    pub fn getMessages(self: *AppState) []const Message {
        return self.messages.items;
    }

    /// 获取消息快照（需要释放）
    pub fn getMessagesSnapshot(self: *AppState, allocator: std.mem.Allocator) !std.ArrayList(Message) {
        var snapshot = std.ArrayList(Message).initCapacity(self.messages.items.len);
        errdefer {
            for (snapshot.items) |msg| allocator.free(msg.content);
            snapshot.deinit(allocator);
        }

        for (self.messages.items) |msg| {
            const copy = try allocator.dupe(u8, msg.content);
            try snapshot.append(allocator, .{
                .msg_type = msg.msg_type,
                .content = copy,
                .is_streaming = msg.is_streaming,
            });
        }
        return snapshot;
    }

    /// 检查 AI 是否正在处理
    pub fn isAIProcessing(self: *AppState) bool {
        return self.is_ai_processing;
    }

    /// 清空所有消息
    pub fn clearMessages(self: *AppState) void {
        for (self.messages.items) |msg| {
            self.allocator.free(msg.content);
        }
        self.messages.clearRetainingCapacity();
        self.current_ai_content.clearRetainingCapacity();
        self.is_ai_processing = false;
        log.info("[State] All messages cleared", .{});
    }
};

// 向后兼容的别名
pub const ChatState = AppState;
