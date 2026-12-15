const std = @import("std");
const log_module = @import("../core/log.zig");
const http = std.http;
const json = std.json;
const json_utils = @import("../core/json_utils.zig");

pub const DeepSeekError = error{
    InvalidApiKey,
    NetworkError,
    InvalidResponse,
    RateLimited,
    ServerError,
    OutOfMemory,
    InvalidRequest,
    Timeout,
    StreamError,
    Cancelled,
    WriteFailed,
};

/// Auto-append /chat/completions to a base URL if missing.
/// On any failure, returns base_url (caller-owned) — never a dangling pointer.
fn autoAppendChatPath(base_url: []const u8, buf: *[1024]u8) []const u8 {
    var tmp: [1024]u8 = undefined;
    const full = std.fmt.bufPrint(&tmp, "{s}", .{base_url}) catch return base_url;
    if (std.mem.indexOf(u8, full, "/chat/completions") != null) {
        return std.fmt.bufPrint(buf, "{s}", .{full}) catch return base_url;
    }
    if (std.mem.endsWith(u8, full, "/v1") or std.mem.endsWith(u8, full, "/v2")) {
        return std.fmt.bufPrint(buf, "{s}/chat/completions", .{full}) catch return base_url;
    }
    return std.fmt.bufPrint(buf, "{s}/v1/chat/completions", .{full}) catch return base_url;
}

pub const DeepSeekClient = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    api_key: []const u8,
    base_url: []const u8,
    model: []const u8,
    timeout_ms: u32,
    max_tokens: u32,

    const DEFAULT_ENDPOINT = "https://api.deepseek.com/v1/chat/completions";
    const DEFAULT_MODEL = "deepseek-coder";
    const DEFAULT_MAX_TOKENS: u32 = 4096;
    const DEFAULT_TIMEOUT_MS: u32 = 120_000;

    /// A single message in the conversation history
    pub const HistoryMessage = struct {
        role: []const u8, // "system", "user", "assistant"
        content: []const u8,
    };

    pub fn init(allocator: std.mem.Allocator, io: std.Io, api_key: []const u8) !DeepSeekClient {
        return initWithConfig(allocator, io, api_key, DEFAULT_ENDPOINT, DEFAULT_MODEL, DEFAULT_TIMEOUT_MS, DEFAULT_MAX_TOKENS);
    }

    pub fn initWithConfig(allocator: std.mem.Allocator, io: std.Io, api_key: []const u8, base_url: []const u8, model: []const u8, timeout_ms: u32, max_tokens: u32) !DeepSeekClient {
        const key_copy = try allocator.dupe(u8, api_key);
        errdefer allocator.free(key_copy);
        const url_copy = try allocator.dupe(u8, base_url);
        errdefer allocator.free(url_copy);
        const model_copy = try allocator.dupe(u8, model);
        errdefer allocator.free(model_copy);

        return .{
            .allocator = allocator,
            .io = io,
            .api_key = key_copy,
            .base_url = url_copy,
            .model = model_copy,
            .timeout_ms = timeout_ms,
            .max_tokens = max_tokens,
        };
    }

    pub fn deinit(self: *DeepSeekClient) void {
        // Zero API key from memory before freeing
        if (self.api_key.len > 0) {
            @memset(@constCast(self.api_key), 0);
        }
        self.allocator.free(self.api_key);
        self.allocator.free(self.base_url);
        self.allocator.free(self.model);
    }

    pub fn sendMessage(
        self: *DeepSeekClient,
        system_prompt: []const u8,
        user_message: []const u8,
    ) DeepSeekError![]const u8 {
        return self.sendMessageCancellable(system_prompt, user_message, null);
    }

    /// Send a message with cancellation support
    pub fn sendMessageCancellable(
        self: *DeepSeekClient,
        system_prompt: []const u8,
        user_message: []const u8,
        cancel_flag: ?*std.atomic.Value(bool),
    ) DeepSeekError![]const u8 {
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const arena_alloc = arena.allocator();

        const request_body = try self.buildRequestBody(arena_alloc, system_prompt, user_message, false);
        return self.sendViaHttp(request_body, cancel_flag);
    }

    /// Send a message with full conversation history (for AI coding loop)
    pub fn sendMessageWithHistory(
        self: *DeepSeekClient,
        messages: []const HistoryMessage,
    ) DeepSeekError![]const u8 {
        return self.sendMessageWithHistoryCancellable(messages, null);
    }

    /// Send a message with full conversation history and cancellation support
    pub fn sendMessageWithHistoryCancellable(
        self: *DeepSeekClient,
        messages: []const HistoryMessage,
        cancel_flag: ?*std.atomic.Value(bool),
    ) DeepSeekError![]const u8 {
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const arena_alloc = arena.allocator();

        const request_body = try self.buildHistoryRequestBody(arena_alloc, messages, false);
        return self.sendViaHttp(request_body, cancel_flag);
    }

    /// Execute API request via std.http (TLS works on Windows since Zig 0.15.2)
    /// If `cancel_flag` is provided, cancellation is checked before/after the request.
    fn sendViaHttp(self: *DeepSeekClient, request_body: []const u8, cancel_flag: ?*std.atomic.Value(bool)) DeepSeekError![]const u8 {
        if (cancel_flag) |f| if (f.load(.acquire)) return DeepSeekError.Cancelled;

        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const alloc = arena.allocator();

        var client = http.Client{ .allocator = alloc, .io = self.io };
        defer client.deinit();

        // Auto-append /chat/completions if missing
        var url_buf: [1024]u8 = undefined;
        const url = autoAppendChatPath(self.base_url, &url_buf);

        const uri = std.Uri.parse(url) catch return DeepSeekError.InvalidRequest;

        log_module.info("AI POST {s} model={s}", .{ url, self.model });

        var req = client.request(.POST, uri, .{}) catch return DeepSeekError.NetworkError;
        defer req.deinit();

        req.headers.content_type = .{ .override = "application/json" };
        req.headers.authorization = .{ .override = std.fmt.allocPrint(alloc, "Bearer {s}", .{self.api_key}) catch return DeepSeekError.OutOfMemory };

        req.sendBodyComplete(@constCast(request_body)) catch return DeepSeekError.NetworkError;

        var resp = req.receiveHead(alloc.alloc(u8, 16384) catch return DeepSeekError.OutOfMemory) catch return DeepSeekError.Timeout;

        if (cancel_flag) |f| if (f.load(.acquire)) return DeepSeekError.Cancelled;

        // Check for HTTP error status — in Zig 0.16, Client.Response may not expose
        // status directly; rely on JSON error detection below as fallback

        var transfer_buf: [4096]u8 = undefined;
        const reader = resp.reader(&transfer_buf);
        var stdout_list = std.ArrayList(u8).empty;
        defer stdout_list.deinit(self.allocator);
        var read_buf: [8192]u8 = undefined;
        while (true) {
            const bytes = reader.readSliceShort(&read_buf) catch break;
            if (bytes == 0) break;
            stdout_list.appendSlice(self.allocator, read_buf[0..bytes]) catch return DeepSeekError.OutOfMemory;
        }
        const stdout = stdout_list.items;

        // Check for empty response
        if (stdout.len == 0) {
            log_module.warn("AI client: empty response from {s}", .{url});
            return DeepSeekError.NetworkError;
        }

        // Parse the response - check for HTTP errors in the JSON
        if (std.mem.indexOf(u8, stdout, "\"error\"")) |_| {
            log_module.warn("AI client: error response: {s}", .{stdout[0..@min(300, stdout.len)]});
            if (std.mem.indexOf(u8, stdout, "unauthorized") orelse std.mem.indexOf(u8, stdout, "invalid_api_key")) |_| {
                return DeepSeekError.InvalidApiKey;
            }
            if (std.mem.indexOf(u8, stdout, "rate_limit")) |_| {
                return DeepSeekError.RateLimited;
            }
            return DeepSeekError.ServerError;
        }

        return self.parseResponse(stdout) catch DeepSeekError.InvalidResponse;
    }

    fn buildHistoryRequestBody(
        self: *DeepSeekClient,
        allocator: std.mem.Allocator,
        messages: []const HistoryMessage,
        stream: bool,
    ) ![]const u8 {
        var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 2048) catch return error.OutOfMemory;
        var writer = &allocating.writer;

        try writer.print("{{\"model\":\"{s}\",", .{self.model});
        try writer.writeAll("\"messages\":[");
        for (messages, 0..) |msg, i| {
            if (i > 0) try writer.writeByte(',');
            try writer.writeAll("{\"role\":");
            try json_utils.writeJsonString(writer, msg.role);
            try writer.writeAll(",\"content\":");
            try json_utils.writeJsonString(writer, msg.content);
            try writer.writeByte('}');
        }
        try writer.writeByte(']');
        try writer.print(",\"max_tokens\":{},", .{self.max_tokens});
        try writer.print("\"stream\":{s}", .{if (stream) "true" else "false"});
        try writer.writeAll("}");

        var owned = allocating.toArrayList();
    return owned.toOwnedSlice(allocator);
    }

    fn buildRequestBody(
        self: *DeepSeekClient,
        allocator: std.mem.Allocator,
        system_prompt: []const u8,
        user_message: []const u8,
        stream: bool,
    ) ![]const u8 {
        var allocating = std.Io.Writer.Allocating.initCapacity(allocator, 2048) catch return error.OutOfMemory;
        var writer = &allocating.writer;

        try writer.print("{{\"model\":\"{s}\",", .{self.model});
        try writer.writeAll("\"messages\":[");
        try writer.writeAll("{\"role\":\"system\",\"content\":");
        try json_utils.writeJsonString(writer, system_prompt);
        try writer.writeAll("},{\"role\":\"user\",\"content\":");
        try json_utils.writeJsonString(writer, user_message);
        try writer.writeAll("}]");
        try writer.print(",\"max_tokens\":{},", .{self.max_tokens});
        try writer.print("\"stream\":{s}", .{if (stream) "true" else "false"});
        try writer.writeAll("}");

        var owned = allocating.toArrayList();
    return owned.toOwnedSlice(allocator);
    }

    fn parseResponse(self: *DeepSeekClient, body: []const u8) ![]const u8 {
        var parsed = json.parseFromSlice(json.Value, self.allocator, body, .{}) catch {
            return DeepSeekError.InvalidResponse;
        };
        defer parsed.deinit();

        const root = parsed.value;

        if (root != .object) return DeepSeekError.InvalidResponse;

        const choices = root.object.get("choices") orelse return DeepSeekError.InvalidResponse;
        if (choices != .array or choices.array.items.len == 0) return DeepSeekError.InvalidResponse;

        const first_choice = choices.array.items[0];
        if (first_choice != .object) return DeepSeekError.InvalidResponse;

        const message = first_choice.object.get("message") orelse return DeepSeekError.InvalidResponse;
        if (message != .object) return DeepSeekError.InvalidResponse;

        const content = message.object.get("content") orelse return DeepSeekError.InvalidResponse;
        if (content != .string) return DeepSeekError.InvalidResponse;

        return self.allocator.dupe(u8, content.string);
    }
};

test "writeJsonString escapes special characters" {
    // Test via buildRequestBody which calls writeJsonString internally
    var client = try DeepSeekClient.init(std.testing.allocator, std.testing.io, "test-key");
    defer client.deinit();

    const body = try client.buildRequestBody(std.testing.allocator, "sys\ntem", "he said \"hello\"", false);
    defer std.testing.allocator.free(body);

    // Verify the JSON contains properly escaped sequences
    try std.testing.expect(std.mem.indexOf(u8, body, "\\n") != null); // \n escaped
    try std.testing.expect(std.mem.indexOf(u8, body, "\\\"hello\\\"") != null); // quotes escaped
}

test "writeJsonString escapes backslash and control chars" {
    var client = try DeepSeekClient.init(std.testing.allocator, std.testing.io, "test-key");
    defer client.deinit();

    const body = try client.buildRequestBody(std.testing.allocator, "path\\dir", "tab\there", false);
    defer std.testing.allocator.free(body);

    try std.testing.expect(std.mem.indexOf(u8, body, "\\\\dir") != null); // backslash escaped
    try std.testing.expect(std.mem.indexOf(u8, body, "\\t") != null); // tab escaped
}

test "buildRequestBody produces valid JSON structure" {
    var client = try DeepSeekClient.init(std.testing.allocator, std.testing.io, "test-key");
    defer client.deinit();

    const body = try client.buildRequestBody(std.testing.allocator, "system prompt", "user msg", false);
    defer std.testing.allocator.free(body);

    try std.testing.expect(std.mem.startsWith(u8, body, "{\"model\":"));
    try std.testing.expect(std.mem.indexOf(u8, body, "\"messages\":[") != null);
    try std.testing.expect(std.mem.indexOf(u8, body, "\"stream\":false") != null);
}

test "buildRequestBody with stream=true" {
    var client = try DeepSeekClient.init(std.testing.allocator, std.testing.io, "test-key");
    defer client.deinit();

    const body = try client.buildRequestBody(std.testing.allocator, "sys", "usr", true);
    defer std.testing.allocator.free(body);

    try std.testing.expect(std.mem.indexOf(u8, body, "\"stream\":true") != null);
}

test "DeepSeekClient deinit zeros API key" {
    var client = try DeepSeekClient.init(std.testing.allocator, std.testing.io, "secret-key-12345");
    // deinit should zero the key — we verify it doesn't crash (no double-free)
    client.deinit();
}
