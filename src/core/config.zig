const std = @import("std");
const json_utils = @import("json_utils.zig");

/// Obfuscate API key with XOR for at-rest storage.
/// Stores as "XOR:<garbage>" so we can distinguish obfuscated from plaintext.
const XOR_KEY: u8 = 0x5A;
const XOR_PREFIX = "XOR:";

fn obfuscateApiKey(allocator: std.mem.Allocator, key: []const u8) ![]const u8 {
    const result = try allocator.alloc(u8, key.len);
    for (key, 0..) |ch, i| {
        result[i] = ch ^ XOR_KEY;
    }
    // Prefix to distinguish from plaintext
    return std.fmt.allocPrint(allocator, "{s}{s}", .{ XOR_PREFIX, result });
}

fn deobfuscateApiKey(allocator: std.mem.Allocator, encoded: []const u8) ![]const u8 {
    // Check for XOR: prefix
    if (std.mem.startsWith(u8, encoded, XOR_PREFIX)) {
        const data = encoded[XOR_PREFIX.len..];
        const result = try allocator.alloc(u8, data.len);
        for (data, 0..) |ch, i| {
            result[i] = ch ^ XOR_KEY;
        }
        return result;
    }
    // No prefix — treat as plaintext (backward compat)
    return allocator.dupe(u8, encoded);
}

pub const ConfigError = error{
    FileNotFound,
    InvalidFormat,
    OutOfMemory,
    AccessDenied,
    InvalidValue,
    WriteFailed,
};

fn getDefaultFontPath() []const u8 {
    if (@import("builtin").os.tag == .windows) return "C:\\Windows\\Fonts\\msyh.ttc";
    if (@import("builtin").os.tag == .macos) return "/System/Library/Fonts/PingFang.ttc";
    return "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc";
}

fn getDefaultFallbackFontPath() []const u8 {
    if (@import("builtin").os.tag == .windows) return "C:\\Windows\\Fonts\\consola.ttf";
    if (@import("builtin").os.tag == .macos) return "/System/Library/Fonts/Menlo.ttc";
    return "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf";
}

pub const ModelEntry = struct {
    name: []const u8 = "",
    model_id: []const u8 = "",
    owned_name: bool = false,
    owned_model_id: bool = false,

    pub fn deinit(self: *ModelEntry, allocator: std.mem.Allocator) void {
        if (self.owned_name) allocator.free(self.name);
        if (self.owned_model_id) allocator.free(self.model_id);
    }
};

pub const ApiKeyEntry = struct {
    name: []const u8 = "",
    endpoint: []const u8 = "https://api.deepseek.com/v1/chat/completions",
    api_key: []const u8 = "",
    models: std.ArrayList(ModelEntry),
    owned_name: bool = false,
    owned_endpoint: bool = false,
    owned_api_key: bool = false,

    pub fn init(allocator: std.mem.Allocator) ApiKeyEntry {
        _ = allocator;
        return .{
            .models = std.ArrayList(ModelEntry).empty,
        };
    }

    pub fn deinit(self: *ApiKeyEntry, allocator: std.mem.Allocator) void {
        if (self.owned_name) allocator.free(self.name);
        if (self.owned_endpoint) allocator.free(self.endpoint);
        if (self.owned_api_key) {
            @memset(@constCast(self.api_key), 0);
            allocator.free(self.api_key);
        }
        for (self.models.items) |*m| m.deinit(allocator);
        self.models.deinit(allocator);
    }
};

fn getUserConfigDir(allocator: std.mem.Allocator) []const u8 {
    if (@import("builtin").os.tag == .windows) {
        const appdata_c = std.c.getenv("APPDATA") orelse "";
        const appdata = std.mem.span(appdata_c);
        if (appdata.len > 0) {
            const result = std.fs.path.join(allocator, &.{ appdata, "zterm" }) catch {
                return allocator.dupe(u8, "C:\\Users\\Administrator\\AppData\\Roaming\\zterm") catch "";
            };
            return result;
        }
        return allocator.dupe(u8, "C:\\Users\\Administrator\\AppData\\Roaming\\zterm") catch "";
    }
    return allocator.dupe(u8, "/home/user/.config/zterm") catch "";
}

pub const AppConfig = struct {
    window_width: u32 = 1280,
    window_height: u32 = 720,
    window_title: []const u8 = "ZTerm - AI Programming Assistant",

    font_path: []const u8 = getDefaultFontPath(),
    font_size: f32 = 18.0,
    font_fallback_path: []const u8 = getDefaultFallbackFontPath(),

    api_max_tokens: u32 = 4096,
    api_temperature: f32 = 0.7,
    api_timeout_ms: u32 = 60000,

    max_file_size: u64 = 100 * 1024 * 1024,
    max_tab_count: usize = 16,
    max_message_history: usize = 100,
    max_iterations: u32 = 100,

    theme_name: []const u8 = "default",
    show_line_numbers: bool = true,
    auto_save: bool = true,
    auto_save_interval_ms: u32 = 30000,

    log_level: []const u8 = "info",
    log_file: ?[]const u8 = null,
    log_show_timestamp: bool = true,
    log_show_colors: bool = true,

    allocator: std.mem.Allocator,
    config_path: ?[]const u8,

    // Multi-key support: each key has its own endpoint + list of models
    keys: std.ArrayList(ApiKeyEntry),
    active_key_idx: usize = 0,
    active_model_idx: usize = 0,

    owned_window_title: bool = false,
    owned_font_path: bool = false,
    owned_font_fallback_path: bool = false,
    owned_log_level: bool = false,
    owned_theme_name: bool = false,

    const DEFAULT_CONFIG_FILE = "zterm.json";

    pub fn init(allocator: std.mem.Allocator, io: std.Io) !AppConfig {
        var config = AppConfig{
            .allocator = allocator,
            .config_path = null,
            .keys = std.ArrayList(ApiKeyEntry).empty,
        };
        config.keys.append(config.allocator, ApiKeyEntry.init(allocator)) catch return error.OutOfMemory;

        // Use user directory for config — works from any project
        const user_dir = getUserConfigDir(allocator);
        defer allocator.free(user_dir);
        std.Io.Dir.cwd().createDirPath(io, user_dir) catch {};
        const config_file = std.fs.path.join(allocator, &.{ user_dir, "zterm.json" }) catch "zterm.json";
        config.config_path = config_file;

        std.log.info("Config path: {s}", .{config_file});
        config.loadFromFile(io, config_file) catch |err| switch (err) {
            error.FileNotFound => {},
            else => std.log.warn("Failed to load config file: {}", .{err}),
        };

        // Ensure at least one key exists
        if (config.keys.items.len == 0) {
        config.keys.append(config.allocator, ApiKeyEntry.init(allocator)) catch return error.OutOfMemory;
        }

        return config;
    }

    pub fn deinit(self: *AppConfig) void {
        for (self.keys.items) |*k| k.deinit(self.allocator);
        self.keys.deinit(self.allocator);
        if (self.config_path) |path| self.allocator.free(path);
        if (self.log_file) |lf| self.allocator.free(lf);
        if (self.owned_window_title) self.allocator.free(self.window_title);
        if (self.owned_font_path) self.allocator.free(self.font_path);
        if (self.owned_font_fallback_path) self.allocator.free(self.font_fallback_path);
        if (self.owned_log_level) self.allocator.free(self.log_level);
        if (self.owned_theme_name) self.allocator.free(self.theme_name);
    }

    pub fn loadFromFile(self: *AppConfig, io: std.Io, path: []const u8) ConfigError!void {
        const file = std.Io.Dir.cwd().openFile(io, path, .{}) catch |err| {
            return switch (err) {
                error.FileNotFound => ConfigError.FileNotFound,
                error.AccessDenied => ConfigError.AccessDenied,
                else => ConfigError.FileNotFound,
            };
        };
        defer file.close(io);

        // Read entire file using readStreaming (same pattern as identifier_handlers)
        var content_list = std.ArrayList(u8).empty;
        defer content_list.deinit(self.allocator);
        var read_buf: [8192]u8 = undefined;
        while (content_list.items.len < 1024 * 1024) {
            const max_read = @min(read_buf.len, 1024 * 1024 - content_list.items.len);
            const n = file.readStreaming(io, &[_][]u8{read_buf[0..max_read]}) catch break;
            if (n == 0) break;
            content_list.appendSlice(self.allocator, read_buf[0..n]) catch break;
        }
        const content = content_list.toOwnedSlice(self.allocator) catch return ConfigError.OutOfMemory;
        defer self.allocator.free(content);

        std.log.info("loadFromFile: read {} bytes from {s}", .{ content.len, path });

        var parsed = std.json.parseFromSlice(std.json.Value, self.allocator, content, .{}) catch return ConfigError.InvalidFormat;
        defer parsed.deinit();

        const root = parsed.value;
        if (root != .object) return ConfigError.InvalidFormat;

        // Window
        if (root.object.get("window")) |w| {
            if (w == .object) {
                if (w.object.get("width")) |v| { if (v == .integer) self.window_width = std.math.cast(u32, v.integer) orelse 1280; }
                if (w.object.get("height")) |v| { if (v == .integer) self.window_height = std.math.cast(u32, v.integer) orelse 720; }
                if (w.object.get("title")) |v| {
                    if (v == .string) {
                        if (self.owned_window_title) self.allocator.free(self.window_title);
                        self.window_title = self.allocator.dupe(u8, v.string) catch self.window_title;
                        self.owned_window_title = true;
                    }
                }
            }
        }

        // Font
        if (root.object.get("font")) |f| {
            if (f == .object) {
                if (f.object.get("path")) |v| {
                    if (v == .string) {
                        if (self.owned_font_path) self.allocator.free(self.font_path);
                        self.font_path = self.allocator.dupe(u8, v.string) catch self.font_path;
                        self.owned_font_path = true;
                    }
                }
                if (f.object.get("size")) |v| {
                    if (v == .float) self.font_size = @floatCast(v.float);
                    if (v == .integer) self.font_size = @floatFromInt(v.integer);
                }
                if (f.object.get("fallback")) |v| {
                    if (v == .string) {
                        if (self.owned_font_fallback_path) self.allocator.free(self.font_fallback_path);
                        self.font_fallback_path = self.allocator.dupe(u8, v.string) catch self.font_fallback_path;
                        self.owned_font_fallback_path = true;
                    }
                }
            }
        }

        // API keys — multi-key support
        if (root.object.get("keys")) |keys_arr| {
            if (keys_arr == .array) {
                // Clear existing keys
                for (self.keys.items) |*k| k.deinit(self.allocator);
                self.keys.clearRetainingCapacity();

                for (keys_arr.array.items) |key_val| {
                    if (key_val != .object) continue;
                    var entry = ApiKeyEntry.init(self.allocator);
                    if (key_val.object.get("name")) |v| {
                        if (v == .string) { entry.name = self.allocator.dupe(u8, v.string) catch ""; entry.owned_name = true; }
                    }
                    if (key_val.object.get("endpoint")) |v| {
                        if (v == .string) { entry.endpoint = self.allocator.dupe(u8, v.string) catch entry.endpoint; entry.owned_endpoint = true; }
                    }
                    if (key_val.object.get("api_key")) |v| {
                        if (v == .string) {
                            const raw = v.string;
                            if (raw.len > 0) {
                            // deobfuscateApiKey handles both formats:
                            // - "XOR:..." prefix → deobfuscate
                            // - no prefix → return as plaintext (backward compat)
                            const decoded = deobfuscateApiKey(self.allocator, raw) catch "";
                            entry.api_key = decoded;
                            entry.owned_api_key = decoded.len > 0;
                            }
                        }
                    }
                    if (key_val.object.get("models")) |models_arr| {
                        if (models_arr == .array) {
                            for (models_arr.array.items) |m_val| {
                                if (m_val != .object) continue;
                                var model = ModelEntry{};
                                if (m_val.object.get("name")) |v| {
                                    if (v == .string) { model.name = self.allocator.dupe(u8, v.string) catch ""; model.owned_name = true; }
                                }
                                if (m_val.object.get("model_id")) |v| {
                                    if (v == .string) { model.model_id = self.allocator.dupe(u8, v.string) catch ""; model.owned_model_id = true; }
                                }
                                entry.models.append(self.allocator, model) catch {};
                            }
                        }
                    }
                    self.keys.append(self.allocator, entry) catch {};
                }
            }
        }

        // Debug: log all keys loaded
        std.log.info("loadFromFile: loaded {} keys", .{self.keys.items.len});
        for (self.keys.items, 0..) |*k, ki| {
            std.log.info("  key[{}]: name={s}, endpoint={s}, models={}", .{ ki, k.name, k.endpoint, k.models.items.len });
        }

        // Active key/model indices
        if (root.object.get("active_key")) |v| {
            if (v == .integer) self.active_key_idx = std.math.cast(usize, v.integer) orelse 0;
        }
        if (root.object.get("active_model")) |v| {
            if (v == .integer) self.active_model_idx = std.math.cast(usize, v.integer) orelse 0;
        }

        // API params (global)
        if (root.object.get("api")) |api| {
            if (api == .object) {
                if (api.object.get("max_tokens")) |v| { if (v == .integer) self.api_max_tokens = std.math.cast(u32, v.integer) orelse 4096; }
                if (api.object.get("temperature")) |v| {
                    if (v == .float) self.api_temperature = @floatCast(v.float);
                    if (v == .integer) self.api_temperature = @floatFromInt(v.integer);
                }
                if (api.object.get("timeout_ms")) |v| { if (v == .integer) self.api_timeout_ms = std.math.cast(u32, v.integer) orelse 60000; }
                // Backward compat: single key/endpoint/model
                if (api.object.get("key")) |v| {
                    if (v == .string and v.string.len > 0 and self.keys.items.len > 0) {
                        var entry = self.keys.items[0];
                        if (entry.owned_api_key) self.allocator.free(entry.api_key);
                        entry.api_key = self.allocator.dupe(u8, v.string) catch "";
                        entry.owned_api_key = true;
                    }
                }
                if (api.object.get("endpoint")) |v| {
                    if (v == .string and self.keys.items.len > 0) {
                        var entry = self.keys.items[0];
                        if (entry.owned_endpoint) self.allocator.free(entry.endpoint);
                        entry.endpoint = self.allocator.dupe(u8, v.string) catch entry.endpoint;
                        entry.owned_endpoint = true;
                    }
                }
                if (api.object.get("model")) |v| {
                    if (v == .string and self.keys.items.len > 0) {
                        var entry = self.keys.items[0];
                        var model = ModelEntry{};
                        model.name = self.allocator.dupe(u8, v.string) catch "";
                        model.model_id = self.allocator.dupe(u8, v.string) catch "";
                        model.owned_name = true;
                        model.owned_model_id = true;
                        entry.models.clearRetainingCapacity();
                        entry.models.append(self.allocator, model) catch {};
                    }
                }
            }
        }

        // Editor
        if (root.object.get("editor")) |e| {
            if (e == .object) {
                if (e.object.get("max_file_size")) |v| { if (v == .integer) self.max_file_size = std.math.cast(u64, v.integer) orelse 104857600; }
                if (e.object.get("max_tab_count")) |v| { if (v == .integer) self.max_tab_count = std.math.cast(u32, v.integer) orelse 16; }
                if (e.object.get("show_line_numbers")) |v| { if (v == .bool) self.show_line_numbers = v.bool; }
                if (e.object.get("auto_save")) |v| { if (v == .bool) self.auto_save = v.bool; }
                if (e.object.get("auto_save_interval_ms")) |v| { if (v == .integer) self.auto_save_interval_ms = std.math.cast(u32, v.integer) orelse 30000; }
            }
        }

        // Log
        if (root.object.get("log")) |l| {
            if (l == .object) {
                if (l.object.get("level")) |v| {
                    if (v == .string) {
                        if (self.owned_log_level) self.allocator.free(self.log_level);
                        self.log_level = self.allocator.dupe(u8, v.string) catch self.log_level;
                        self.owned_log_level = true;
                    }
                }
                if (l.object.get("file")) |v| {
                    if (v == .string) {
                        if (self.log_file) |old| self.allocator.free(old);
                        self.log_file = self.allocator.dupe(u8, v.string) catch null;
                    }
                }
                if (l.object.get("show_timestamp")) |v| { if (v == .bool) self.log_show_timestamp = v.bool; }
                if (l.object.get("show_colors")) |v| { if (v == .bool) self.log_show_colors = v.bool; }
            }
        }

        // Theme
        if (root.object.get("theme")) |t| {
            if (t == .object) {
                if (t.object.get("name")) |v| {
                    if (v == .string) {
                        if (self.owned_theme_name) self.allocator.free(self.theme_name);
                        self.theme_name = self.allocator.dupe(u8, v.string) catch self.theme_name;
                        self.owned_theme_name = true;
                    }
                }
            }
        }

        // Store absolute path so saveToFile always writes to the same place
        const abs_path = std.fs.path.resolve(self.allocator, &.{path}) catch path;
        if (self.config_path) |old| self.allocator.free(old);
        self.config_path = self.allocator.dupe(u8, abs_path) catch null;
        if (abs_path.ptr != path.ptr) self.allocator.free(abs_path);
    }

    fn jsonEscapeToBuf(buf: *std.ArrayList(u8), allocator: std.mem.Allocator, str: []const u8) !void {
    try buf.append(allocator, '"');
    for (str) |ch| {
        switch (ch) {
            '"' => try buf.appendSlice(allocator, "\\\""),
            '\\' => try buf.appendSlice(allocator, "\\\\"),
            '\n' => try buf.appendSlice(allocator, "\\n"),
            '\r' => try buf.appendSlice(allocator, "\\r"),
            '\t' => try buf.appendSlice(allocator, "\\t"),
            else => {
                if (ch < 0x20) {
                    try buf.appendSlice(allocator, std.fmt.allocPrint(allocator, "\\u{x:0>4}", .{ch}) catch "");
                } else {
                    try buf.append(allocator, ch);
                }
            },
        }
    }
    try buf.append(allocator, '"');
}

fn writeFmt(writer: anytype, comptime fmt: []const u8, args: anytype) ConfigError!void {
        var w = writer;
        w.print(fmt, args) catch return ConfigError.OutOfMemory;
    }

fn writeJson(writer: anytype, str: []const u8) ConfigError!void {
        const w = writer;
        json_utils.writeJsonString(w, str) catch return ConfigError.OutOfMemory;
    }

fn appendFmt(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
    const s = std.fmt.allocPrint(alloc, fmt, args) catch return error.OutOfMemory;
    defer alloc.free(s);
    try buf.appendSlice(alloc, s);
}

    pub fn saveToFile(self: *AppConfig, io: std.Io) ConfigError!void {
        const path = self.config_path orelse DEFAULT_CONFIG_FILE;
        var buf = std.ArrayList(u8).empty;
        defer buf.deinit(self.allocator);

        try buf.appendSlice(self.allocator, "{\n");

        // Window
        try buf.appendSlice(self.allocator, "  \"window\": {\n    \"width\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.window_width});
        try buf.appendSlice(self.allocator, ",\n    \"height\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.window_height});
        try buf.appendSlice(self.allocator, "\n  },\n");

        // Font
        try buf.appendSlice(self.allocator, "  \"font\": {\n    \"path\": ");
        try jsonEscapeToBuf(&buf, self.allocator, self.font_path);
        try buf.appendSlice(self.allocator, ",\n    \"size\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{@as(u32, @intFromFloat(@round(self.font_size)))});
        try buf.appendSlice(self.allocator, ",\n    \"fallback\": ");
        try jsonEscapeToBuf(&buf, self.allocator, self.font_fallback_path);
        try buf.appendSlice(self.allocator, "\n  },\n");

        // API params (global)
        try buf.appendSlice(self.allocator, "  \"api\": {\n    \"max_tokens\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.api_max_tokens});
        try buf.appendSlice(self.allocator, ",\n    \"temperature\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.api_temperature});
        try buf.appendSlice(self.allocator, ",\n    \"timeout_ms\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.api_timeout_ms});
        try buf.appendSlice(self.allocator, "\n  },\n");

        // Editor
        try buf.appendSlice(self.allocator, "  \"editor\": {\n    \"max_file_size\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.max_file_size});
        try buf.appendSlice(self.allocator, ",\n    \"max_tab_count\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.max_tab_count});
        try buf.appendSlice(self.allocator, ",\n    \"show_line_numbers\": ");
        try buf.appendSlice(self.allocator, if (self.show_line_numbers) "true" else "false");
        try buf.appendSlice(self.allocator, ",\n    \"auto_save\": ");
        try buf.appendSlice(self.allocator, if (self.auto_save) "true" else "false");
        try buf.appendSlice(self.allocator, ",\n    \"auto_save_interval_ms\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.auto_save_interval_ms});
        try buf.appendSlice(self.allocator, "\n  },\n");

        // Log
        try buf.appendSlice(self.allocator, "  \"log\": {\n    \"level\": ");
        try jsonEscapeToBuf(&buf, self.allocator, self.log_level);
        try buf.appendSlice(self.allocator, ",\n    \"show_timestamp\": ");
        try buf.appendSlice(self.allocator, if (self.log_show_timestamp) "true" else "false");
        try buf.appendSlice(self.allocator, ",\n    \"show_colors\": ");
        try buf.appendSlice(self.allocator, if (self.log_show_colors) "true" else "false");
        try buf.appendSlice(self.allocator, "\n  },\n");

        // Theme
        try buf.appendSlice(self.allocator, "  \"theme\": {\n    \"name\": ");
        try jsonEscapeToBuf(&buf, self.allocator, self.theme_name);
        try buf.appendSlice(self.allocator, "\n  },\n");

        // Multi-key support
        try buf.appendSlice(self.allocator, "  \"keys\": [\n");
        for (self.keys.items, 0..) |*key, ki| {
            if (ki > 0) try buf.appendSlice(self.allocator, ",\n");
            try buf.appendSlice(self.allocator, "    {\n      \"name\": ");
            try jsonEscapeToBuf(&buf, self.allocator, key.name);
            try buf.appendSlice(self.allocator, ",\n      \"endpoint\": ");
            try jsonEscapeToBuf(&buf, self.allocator, key.endpoint);
            try buf.appendSlice(self.allocator, ",\n      \"api_key\": ");
            if (key.api_key.len > 0) {
                const obfuscated = obfuscateApiKey(self.allocator, key.api_key) catch key.api_key;
                defer self.allocator.free(obfuscated);
                try jsonEscapeToBuf(&buf, self.allocator, obfuscated);
            } else {
                try buf.appendSlice(self.allocator, "\"\"");
            }
            try buf.appendSlice(self.allocator, ",\n      \"models\": [\n");
            for (key.models.items, 0..) |*model, mi| {
                if (mi > 0) try buf.appendSlice(self.allocator, ",\n");
                try buf.appendSlice(self.allocator, "        {\n          \"name\": ");
                try jsonEscapeToBuf(&buf, self.allocator, model.name);
                try buf.appendSlice(self.allocator, ",\n          \"model_id\": ");
                try jsonEscapeToBuf(&buf, self.allocator, model.model_id);
                try buf.appendSlice(self.allocator, "\n        }");
            }
            try buf.appendSlice(self.allocator, "\n      ]\n    }");
        }
        try buf.appendSlice(self.allocator, "\n  ],\n");

        // Active key/model indices
        try buf.appendSlice(self.allocator, "  \"active_key\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.active_key_idx});
        try buf.appendSlice(self.allocator, ",\n  \"active_model\": ");
        try appendFmt(&buf, self.allocator, "{d}", .{self.active_model_idx});
        try buf.appendSlice(self.allocator, "\n}\n");

        // Debug: log all keys being saved (never log api_key in plaintext)
        std.log.info("saveToFile: writing {} keys, active_key={}", .{ self.keys.items.len, self.active_key_idx });
        for (self.keys.items, 0..) |*k, ki| {
            std.log.info("  key[{}]: name={s}, endpoint={s}, models={}", .{ ki, k.name, k.endpoint, k.models.items.len });
        }

        const file = std.Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
            return switch (err) {
                error.AccessDenied => ConfigError.AccessDenied,
                else => ConfigError.FileNotFound,
            };
        };
        defer file.close(io);

        file.writeStreamingAll(io, buf.items) catch return ConfigError.WriteFailed;
    }

    /// Get the active API key entry
    pub fn getActiveKey(self: AppConfig) ?*ApiKeyEntry {
        if (self.active_key_idx >= self.keys.items.len) return null;
        return &self.keys.items[self.active_key_idx];
    }

    /// Get the active model entry within the active key
    pub fn getActiveModel(self: AppConfig) ?*ModelEntry {
        if (self.getActiveKey()) |key| {
            if (self.active_model_idx >= key.models.items.len) return null;
            return &key.models.items[self.active_model_idx];
        }
        return null;
    }

    /// Get active API config for AI client
    pub fn getApiConfig(self: AppConfig) struct {
        endpoint: []const u8,
        model: []const u8,
        max_tokens: u32,
        temperature: f32,
        timeout_ms: u32,
    } {
        const key = self.getActiveKey() orelse return .{
            .endpoint = "",
            .model = "",
            .max_tokens = self.api_max_tokens,
            .temperature = self.api_temperature,
            .timeout_ms = self.api_timeout_ms,
        };
        const model = self.getActiveModel() orelse return .{
            .endpoint = key.endpoint,
            .model = "",
            .max_tokens = self.api_max_tokens,
            .temperature = self.api_temperature,
            .timeout_ms = self.api_timeout_ms,
        };
        return .{
            .endpoint = key.endpoint,
            .model = model.model_id,
            .max_tokens = self.api_max_tokens,
            .temperature = self.api_temperature,
            .timeout_ms = self.api_timeout_ms,
        };
    }

    pub fn getWindowSize(self: AppConfig) struct { width: u32, height: u32 } {
        return .{ .width = self.window_width, .height = self.window_height };
    }
};
