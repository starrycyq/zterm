const std = @import("std");
const c = @import("../c.zig").c;
const Phase = @import("../domain/phase.zig").Phase;
const Language = @import("../domain/language.zig").Language;
const theme = @import("theme.zig");
const fonts = @import("fonts.zig");
const icons = @import("icons.zig");
const i18n = @import("../core/i18n.zig");

pub const AIStatus = enum { ready, thinking, err_status, disconnected };
pub const ExecutionStatus = enum { idle, running, success, failed };

pub const StatusBar = struct {
    ai_status: AIStatus,
    current_phase: Phase,
    current_language: Language,
    execution_status: ExecutionStatus,
    file_count: u32,
    message_count: u32,
    fps: f32,
    status_msg: [256]u8,
    status_msg_len: usize,
    // Progress / animation state
    progress: f32, // 0.0 - 1.0 for AI/execution progress
    status_msg_timer: f32, // remaining seconds for status message
    thinking_frame: u32, // animation frame counter for AI thinking

    pub fn init() StatusBar {
        var self: StatusBar = undefined;
        self.ai_status = .disconnected;
        self.current_phase = .Idle;
        self.current_language = .Python;
        self.execution_status = .idle;
        self.file_count = 0;
        self.message_count = 0;
        self.fps = 0;
        self.status_msg = undefined;
        self.status_msg_len = 0;
        self.progress = 0.0;
        self.status_msg_timer = 0.0;
        self.thinking_frame = 0;
        @memset(&self.status_msg, 0);
        return self;
    }

    pub fn setAIStatus(self: *StatusBar, s: AIStatus) void {
        self.ai_status = s;
        if (s == .thinking) {
            self.progress = 0.0;
        }
    }
    pub fn setPhase(self: *StatusBar, p: Phase) void {
        self.current_phase = p;
    }
    pub fn setLanguage(self: *StatusBar, l: Language) void {
        self.current_language = l;
    }
    pub fn setExecutionStatus(self: *StatusBar, s: ExecutionStatus) void {
        self.execution_status = s;
    }
    pub fn setFileCount(self: *StatusBar, n: u32) void {
        self.file_count = n;
    }
    pub fn setMessageCount(self: *StatusBar, n: u32) void {
        self.message_count = n;
    }
    pub fn setFPS(self: *StatusBar, f: f32) void {
        self.fps = f;
    }
    pub fn setProgress(self: *StatusBar, p: f32) void {
        self.progress = @max(0.0, @min(1.0, p));
    }

    pub fn setMessage(self: *StatusBar, m: []const u8) void {
        const len = @min(m.len, self.status_msg.len - 1);
        @memcpy(self.status_msg[0..len], m[0..len]);
        self.status_msg[len] = 0;
        self.status_msg_len = len;
        self.status_msg_timer = 4.0; // Show for 4 seconds
    }

    pub fn render(self: *StatusBar) void {
        const io: *c.ImGuiIO = c.ImGui_GetIO();
        const w = io.*.DisplaySize.x;
        const h: f32 = 28.0 * fonts.g_dpi_scale;

        // Update animation
        self.thinking_frame += 1;
        if (self.status_msg_timer > 0) {
            self.status_msg_timer -= io.*.DeltaTime;
            if (self.status_msg_timer <= 0) {
                self.status_msg_len = 0;
                self.status_msg[0] = 0;
            }
        }

        // Animate progress during thinking
        if (self.ai_status == .thinking and self.progress < 0.95) {
            self.progress += io.*.DeltaTime * 0.15; // slow auto-advance
            self.progress = @min(self.progress, 0.95);
        }

        c.ImGui_SetNextWindowPosEx(c.ImVec2{ .x = 0, .y = io.*.DisplaySize.y - h }, c.ImGuiCond_Always, c.ImVec2{ .x = 0, .y = 0 });
        c.ImGui_SetNextWindowSize(c.ImVec2{ .x = w, .y = h }, c.ImGuiCond_Always);

        const flags =
            c.ImGuiWindowFlags_NoTitleBar | c.ImGuiWindowFlags_NoResize |
            c.ImGuiWindowFlags_NoMove | c.ImGuiWindowFlags_NoScrollbar |
            c.ImGuiWindowFlags_NoBringToFrontOnFocus | c.ImGuiWindowFlags_NoScrollWithMouse;

        theme.pushColor(c.ImGuiCol_WindowBg, theme.CT.bg_secondary());
        defer c.ImGui_PopStyleColor();
        theme.pushColor(c.ImGuiCol_Border, theme.CT.border());
        defer c.ImGui_PopStyleColor();
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 10, .y = 6 });
        defer c.ImGui_PopStyleVar();
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_ItemSpacing, c.ImVec2{ .x = 20, .y = 0 });
        defer c.ImGui_PopStyleVar();
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_WindowBorderSize, 0);
        defer c.ImGui_PopStyleVar();
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_WindowRounding, 0);
        defer c.ImGui_PopStyleVar();

        if (c.ImGui_Begin("##statusbar", null, flags)) {
            // Top border line for clean separation from content above
            {
                const draw_list = c.ImGui_GetWindowDrawList();
                const wpos = c.ImGui_GetWindowPos();
                const wsize = c.ImGui_GetWindowSize();
                c.ImDrawList_AddLine(
                    draw_list,
                    c.ImVec2{ .x = wpos.x, .y = wpos.y },
                    c.ImVec2{ .x = wpos.x + wsize.x, .y = wpos.y },
                    theme.col32(theme.CT.border()),
                );
            }
            fonts.pushFontSmall();
            defer fonts.popFont();

            const bar_w = c.ImGui_GetWindowWidth() - 20.0;

            // === Section 1: AI Status ===
            {
                const ai_icon = switch (self.ai_status) {
                    .ready => icons.check_circle,
                    .thinking => icons.sync,
                    .err_status => icons.exclamation_circle,
                    .disconnected => icons.times_circle,
                };
                const ai_label = switch (self.ai_status) {
                    .ready => i18n.tr("ai_ready"),
                    .thinking => i18n.tr("ai_thinking"),
                    .err_status => i18n.tr("ai_error"),
                    .disconnected => i18n.tr("ai_off"),
                };
                const ai_color = self.aiStatusColor();
                theme.pushColor(c.ImGuiCol_Text, ai_color);
                var aib: [64]u8 = undefined;
                const ai_text = std.fmt.bufPrintZ(&aib, "{s} {s}", .{ ai_icon, ai_label }) catch ai_label;
                c.ImGui_TextUnformatted(@ptrCast(ai_text));
                c.ImGui_PopStyleColor();
            }

            c.ImGui_SameLine();
            self.renderSeparator();
            c.ImGui_SameLine();

            // === Section 2: Phase & Execution ===
            self.renderPhaseLabel();
            c.ImGui_SameLine();
            self.renderSeparator();
            c.ImGui_SameLine();

            // Language + Execution status badge
            {
                var lb: [16]u8 = undefined;
                theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
                c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&lb, "{s}", .{self.current_language.toString()}) catch "?");
                c.ImGui_PopStyleColor();
            }
            c.ImGui_SameLine();
            self.renderExecBadge();

            // === Section 3: Progress bar (visible during AI thinking or execution) ===
            if (self.progress > 0.01) {
                c.ImGui_SameLine();
                const progress_w: f32 = 80.0 * fonts.g_dpi_scale;
                const progress_x = @min(c.ImGui_GetCursorPosX() + 4, bar_w - progress_w - 120);
                c.ImGui_SetCursorPosX(progress_x);
                self.renderProgressBar(progress_w);
            }

            // === Section 4: Status message (fades out) ===
            if (self.status_msg_len > 0 and self.status_msg_timer > 0) {
                c.ImGui_SameLine();
                const alpha = @min(self.status_msg_timer, 1.0); // fade in last second
                const msg_color = theme.CT.text_muted().withAlpha(alpha);
                theme.pushColor(c.ImGuiCol_Text, msg_color);
                var mb: [256]u8 = undefined;
                const msg = self.status_msg[0..self.status_msg_len];
                c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&mb, "{s}", .{msg}) catch "?");
                c.ImGui_PopStyleColor();
            }

            // === Section 5: Right side - file & message counts ===
            // FPS counter removed per user request — it's a debug metric, not
            // useful for normal users.
            const counts_text = blk: {
                var fc_buf: [32]u8 = undefined;
                const file_str = std.fmt.bufPrint(&fc_buf, "{d}", .{self.file_count}) catch "";
                var mc_buf: [32]u8 = undefined;
                const msg_str = std.fmt.bufPrint(&mc_buf, "{d}", .{self.message_count}) catch "";
                const fmt = i18n.tr("files_msgs");
                const all_args = [_][]const u8{ icons.file, file_str, icons.comment, msg_str };
                var cb: [128]u8 = undefined;
                var wi: usize = 0;
                var ri: usize = 0;
                var ai: usize = 0;
                while (ri < fmt.len and wi < cb.len - 1) : (ri += 1) {
                    if (ri + 1 < fmt.len and fmt[ri] == '{' and (fmt[ri + 1] == 's' or fmt[ri + 1] == 'd') and ai < all_args.len) {
                        for (all_args[ai]) |ch| {
                            cb[wi] = ch;
                            wi += 1;
                        }
                        ai += 1;
                        ri += 2; // skip {s} or {d}
                        if (ri < fmt.len and fmt[ri] == '}') ri += 1; // skip }
                    } else {
                        cb[wi] = fmt[ri];
                        wi += 1;
                    }
                }
                cb[wi] = 0;
                break :blk cb[0..wi :0];
            };

            const counts_w = c.ImGui_CalcTextSize(counts_text).x;
            const right_w = counts_w + 20;

            const right_x = bar_w - right_w;
            c.ImGui_SetCursorPosX(@max(right_x, c.ImGui_GetCursorPosX()));
            c.ImGui_SameLine();

            {
                theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
                c.ImGui_TextUnformatted(counts_text);
                c.ImGui_PopStyleColor();
            }
        }
        c.ImGui_End();
    }

    // === Private render helpers ===

    fn aiStatusColor(self: StatusBar) theme.ImVec4 {
        return switch (self.ai_status) {
            .ready => theme.CT.success(),
            .thinking => theme.CT.accent(),
            .err_status => theme.CT.danger(),
            .disconnected => theme.CT.text_disabled(),
        };
    }

var g_thinking_label_buf: [64]u8 = undefined;

fn thinkingLabel(self: *StatusBar) []const u8 {
    // Spinning animation with dots
    const frame = self.thinking_frame / 30;
    const count = (frame % 3) + 1;
    const base = i18n.tr("ai_thinking");
    const dots: []const u8 = switch (count) {
        1 => ".",
        2 => "..",
        else => "...",
    };
    _ = std.fmt.bufPrintZ(&g_thinking_label_buf, "{s}{s}", .{ base, dots }) catch base;
    return g_thinking_label_buf[0..];
}

    fn renderStatusDot(self: *StatusBar, color: theme.ImVec4) void {
        _ = self;
        const dot_size: f32 = 8.0 * fonts.g_dpi_scale;
        const draw_list = c.ImGui_GetWindowDrawList();
        const cursor = c.ImGui_GetCursorScreenPos();
        const center_x = cursor.x + dot_size / 2 + 2;
        const center_y = cursor.y + 10.0 * fonts.g_dpi_scale;
        const radius = dot_size / 2;

        // Outer glow
        c.ImDrawList_AddCircleFilled(
            draw_list,
            c.ImVec2{ .x = center_x, .y = center_y },
            radius + 2,
            theme.col32(color.withAlpha(0.2)),
            0,
        );
        // Inner dot
        c.ImDrawList_AddCircleFilled(
            draw_list,
            c.ImVec2{ .x = center_x, .y = center_y },
            radius,
            theme.col32(color),
            0,
        );
        // Advance cursor
        c.ImGui_SetCursorPosX(c.ImGui_GetCursorPosX() + dot_size + 6);
    }

    fn renderSeparator(self: *StatusBar) void {
        _ = self;
        // Drawn vertical line — cleaner than a text glyph
        const draw_list = c.ImGui_GetWindowDrawList();
        const pos = c.ImGui_GetCursorScreenPos();
        const x = pos.x + 3;
        const y1 = pos.y + 7;
        const y2 = pos.y + 21;
        c.ImDrawList_AddLine(
            draw_list,
            c.ImVec2{ .x = x, .y = y1 },
            c.ImVec2{ .x = x, .y = y2 },
            theme.col32(theme.CT.border()),
        );
        c.ImGui_SetCursorPosX(c.ImGui_GetCursorPosX() + 7);
    }

    fn renderPhaseLabel(self: *StatusBar) void {
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_secondary());
        var pb: [32]u8 = undefined;
        c.ImGui_TextUnformatted(std.fmt.bufPrintZ(&pb, "{s}", .{self.current_phase.getDisplayName()}) catch "?");
        c.ImGui_PopStyleColor();
    }

    fn renderExecBadge(self: *StatusBar) void {
        const color = switch (self.execution_status) {
            .idle => theme.CT.text_disabled(),
            .running => theme.CT.accent(),
            .success => theme.CT.success(),
            .failed => theme.CT.danger(),
        };
        const label = switch (self.execution_status) {
            .idle => i18n.tr("phase_idle"),
            .running => i18n.tr("phase_running"),
            .success => i18n.tr("phase_success"),
            .failed => i18n.tr("phase_failed"),
        };

        // Small colored badge background
        const draw_list = c.ImGui_GetWindowDrawList();
        const pos = c.ImGui_GetCursorScreenPos();
        const text_size = c.ImGui_CalcTextSize(label);
        const pad: f32 = 4.0 * fonts.g_dpi_scale;
        const badge_w = text_size.x + pad * 2;
        const badge_h = text_size.y + pad;

        const rect_min = c.ImVec2{ .x = pos.x, .y = pos.y + 2 };
        const rect_max = c.ImVec2{ .x = pos.x + badge_w, .y = pos.y + badge_h };
        c.ImDrawList_AddRectFilledEx(
            draw_list,
            rect_min,
            rect_max,
            theme.col32(color.withAlpha(0.15)),
            4.0,
            0,
        );

        c.ImGui_SetCursorPosX(c.ImGui_GetCursorPosX() + pad);
        theme.pushColor(c.ImGuiCol_Text, color);
        c.ImGui_TextUnformatted(label);
        c.ImGui_PopStyleColor();
        c.ImGui_SetCursorPosX(c.ImGui_GetCursorPosX() + pad);
    }

    fn renderProgressBar(self: *StatusBar, width: f32) void {
        const h: f32 = 6.0 * fonts.g_dpi_scale;
        const pos = c.ImGui_GetCursorScreenPos();
        const draw_list = c.ImGui_GetWindowDrawList();

        // Background track
        const track_min = c.ImVec2{ .x = pos.x, .y = pos.y + 10 };
        const track_max = c.ImVec2{ .x = pos.x + width, .y = pos.y + 10 + h };
        c.ImDrawList_AddRectFilledEx(
            draw_list,
            track_min,
            track_max,
            theme.col32(theme.CT.bg_tertiary()),
            3.0,
            0,
        );

        // Filled portion
        const fill_w = width * self.progress;
        if (fill_w > 0) {
            const fill_color = if (self.ai_status == .thinking)
                theme.CT.accent()
            else
                theme.CT.success();
            c.ImDrawList_AddRectFilledEx(
                draw_list,
                track_min,
                c.ImVec2{ .x = pos.x + fill_w, .y = pos.y + 10 + h },
                theme.col32(fill_color),
                3.0,
                0,
            );
        }

        c.ImGui_SetCursorPosX(c.ImGui_GetCursorPosX() + width + 8);
    }
};

var g_sb: ?StatusBar = null;

pub fn initStatusBar() void {
    g_sb = StatusBar.init();
}
pub fn getStatusBar() *StatusBar {
    return &g_sb.?;
}
pub fn renderStatusBar() void {
    if (g_sb) |*s| s.render();
}
pub fn setAIStatus(s: AIStatus) void {
    if (g_sb) |*sb| sb.setAIStatus(s);
}
pub fn setPhase(p: Phase) void {
    if (g_sb) |*sb| sb.setPhase(p);
}
pub fn setLanguage(l: Language) void {
    if (g_sb) |*sb| sb.setLanguage(l);
}
pub fn setExecutionStatus(s: ExecutionStatus) void {
    if (g_sb) |*sb| sb.setExecutionStatus(s);
}
pub fn setFileCount(n: u32) void {
    if (g_sb) |*sb| sb.setFileCount(n);
}
pub fn setMessageCount(n: u32) void {
    if (g_sb) |*sb| sb.setMessageCount(n);
}
pub fn setFPS(f: f32) void {
    if (g_sb) |*sb| sb.setFPS(f);
}
pub fn setProgress(p: f32) void {
    if (g_sb) |*sb| sb.setProgress(p);
}
pub fn setMessage(m: []const u8) void {
    if (g_sb) |*sb| sb.setMessage(m);
}

test "StatusBar init defaults" {
    const sb = StatusBar.init();
    try std.testing.expectEqual(AIStatus.disconnected, sb.ai_status);
    try std.testing.expectEqual(ExecutionStatus.idle, sb.execution_status);
    try std.testing.expectEqual(@as(u32, 0), sb.file_count);
    try std.testing.expectEqual(@as(u32, 0), sb.message_count);
}

test "StatusBar setAIStatus" {
    var sb = StatusBar.init();
    sb.setAIStatus(.ready);
    try std.testing.expectEqual(AIStatus.ready, sb.ai_status);
}

test "StatusBar setExecutionStatus" {
    var sb = StatusBar.init();
    sb.setExecutionStatus(.running);
    try std.testing.expectEqual(ExecutionStatus.running, sb.execution_status);
}

test "StatusBar setMessage truncates long message" {
    var sb = StatusBar.init();
    const long_msg = "a" ** 300;
    sb.setMessage(long_msg);
    try std.testing.expect(sb.status_msg_len < long_msg.len);
    try std.testing.expectEqual(@as(u8, 0), sb.status_msg[sb.status_msg_len]);
}
