const std = @import("std");
const c = @import("./c.zig").c;

// DockBuilder functions from cimgui_internal.cpp (can't include dcimgui_internal.h
// because translate-c can't handle opaque struct embeddings; these use the ig prefix)
pub const ImGuiID = c.ImGuiID;
const ImGuiDir_Left: c_int = 0;
const ImGuiDir_Right: c_int = 1;
const ImGuiDir_Up: c_int = 2;
const ImGuiDir_Down: c_int = 3;

/// ImGuiDockNodeFlags_NoTabBar (1<<12) lives in imgui_internal.h which we don't
/// cimport. Completely removes the dock node tab bar so the three panels
/// (Explorer / Editor / AI Chat) show NO title bar — matching the design spec
/// where each panel renders its own internal header instead.
const DockNodeFlags_NoTabBar: c.ImGuiDockNodeFlags = @as(c.ImGuiDockNodeFlags, 1) << 12;

extern fn igDockBuilderRemoveNodeChildNodes(node_id: ImGuiID) void;
extern fn igDockBuilderSplitNode(node_id: ImGuiID, split_dir: c_int, size_ratio_for_node_at_dir: f32, out_id_at_dir: *ImGuiID, out_id_at_opposite_dir: *ImGuiID) ImGuiID;
extern fn igDockBuilderDockWindow(window_name: [*c]const u8, node_id: ImGuiID) void;
extern fn igDockBuilderFinish(node_id: ImGuiID) void;

/// Font Awesome icon glyph ranges — MUST be file-scope (not local) because ImGui
/// stores the pointer and builds the atlas lazily on first frame, long after
/// initialize() returns. A local variable would become a dangling pointer.
var fa_icon_ranges: [3]c.ImWchar = .{ 0xF000, 0xF8FF, 0 };
const platform = @import("./platform.zig");
const state = @import("./core/state.zig");
const config = @import("./core/config.zig");
const log_module = @import("./core/log.zig");
const ai_client = @import("./ai/client.zig");
const ExecutionEngine = @import("./application/execution_engine.zig").ExecutionEngine;
const ExecutionRouter = @import("./infrastructure/execution/execution_router.zig").ExecutionRouter;
const menu_bar = @import("./ui/menu_bar.zig");
const code_workspace = @import("./ui/code_workspace.zig");
const conversation = @import("./ui/conversation.zig");
const file_tree = @import("./ui/file_tree.zig");
const status_bar = @import("./ui/status_bar.zig");
const theme = @import("./ui/theme.zig");
const fonts = @import("./ui/fonts.zig");
const icons = @import("./ui/icons.zig");
const i18n = @import("./core/i18n.zig");

// === Win32 IME support ===
// The GLFW ImGui backend we ship does NOT implement Platform_SetImeDataFn,
// so ImGui never tells Windows where the text cursor is. The IME candidate
// window then pops up at (0,0) — the top-left corner of the window — instead
// of next to the cursor. This callback bridges that gap by calling
// ImmSetCompositionWindow with the cursor position from ImGui's IME data.
const POINT = extern struct { x: i32, y: i32 };
const RECT = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
const COMPOSITIONFORM = extern struct {
    dwStyle: u32,
    ptCurrentPos: POINT,
    rcArea: RECT,
};
const CFS_POINT: u32 = 0x0020;

const win32_ime = struct {
    extern "imm32" fn ImmGetContext(hwnd: ?*anyopaque) callconv(.c) ?*anyopaque;
    extern "imm32" fn ImmReleaseContext(hwnd: ?*anyopaque, himc: ?*anyopaque) callconv(.c) i32;
    extern "imm32" fn ImmSetCompositionWindow(himc: ?*anyopaque, compform: *COMPOSITIONFORM) callconv(.c) i32;
    extern "user32" fn ScreenToClient(hwnd: ?*anyopaque, lppoint: *POINT) callconv(.c) i32;
};

fn imeDataCallback(ctx: ?*c.ImGuiContext, viewport: ?*c.ImGuiViewport, data: ?*c.ImGuiPlatformImeData) callconv(.c) void {
    _ = ctx;
    const d = data orelse return;
    const vp = viewport orelse return;
    if (!d.*.WantVisible) return;

    const hwnd = vp.*.PlatformHandleRaw;
    if (hwnd == null) return;

    const himc = win32_ime.ImmGetContext(hwnd);
    if (himc == null) return;
    defer _ = win32_ime.ImmReleaseContext(hwnd, himc);

    // ImGui gives us screen coordinates; IMM32 wants client coordinates.
    var pt = POINT{
        .x = @intFromFloat(d.*.InputPos.x),
        .y = @intFromFloat(d.*.InputPos.y),
    };
    _ = win32_ime.ScreenToClient(hwnd, &pt);

    var cf = COMPOSITIONFORM{
        .dwStyle = CFS_POINT,
        .ptCurrentPos = pt,
        .rcArea = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 },
    };
    _ = win32_ime.ImmSetCompositionWindow(himc, &cf);
}

pub const AppError = error{
    InitializationFailed,
    WindowCreationFailed,
    NotInitialized,
    AlreadyInitialized,
};

const LayoutPreset = enum { three_panel, two_panel, single_panel };

fn testConnection(allocator: std.mem.Allocator, io: std.Io, api_key: []const u8, endpoint: []const u8, model: []const u8, done: *std.atomic.Value(bool), result: *bool) void {
    // Duplicate strings so we don't hold references to config-owned memory
    const key_copy = allocator.dupe(u8, api_key) catch {
        result.* = false;
        done.store(true, .release);
        return;
    };
    defer allocator.free(key_copy);
    const ep_copy = allocator.dupe(u8, endpoint) catch {
        result.* = false;
        done.store(true, .release);
        return;
    };
    defer allocator.free(ep_copy);
    const model_copy = allocator.dupe(u8, model) catch {
        result.* = false;
        done.store(true, .release);
        return;
    };
    defer allocator.free(model_copy);

    var client = ai_client.DeepSeekClient.initWithConfig(allocator, io, key_copy, ep_copy, model_copy, 30000, 4096) catch {
        result.* = false;
        done.store(true, .release);
        return;
    };
    defer client.deinit();
    const resp = client.sendMessage("You are a helpful assistant.", "Say hello.") catch {
        result.* = false;
        done.store(true, .release);
        return;
    };
    allocator.free(resp);
    result.* = true;
    done.store(true, .release);
}

pub const App = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    window: ?*c.GLFWwindow,
    im_ctx: ?*c.ImGuiContext,
    app_state: ?state.AppState,
    ai: ?ai_client.DeepSeekClient,
    cfg: ?config.AppConfig,
    execution_engine: ?ExecutionEngine,
    execution_router: ?ExecutionRouter,
    code_workspace_instance: ?code_workspace.CodeWorkspace,
    conversation_instance: ?conversation.Conversation,
    file_tree_instance: ?file_tree.FileTreeManager,
    sessions_dir: ?[]const u8, // owned — path to .zterm/sessions/
    session_save_counter: u32,
    initialized: bool,
    glfw_initialized: bool,
    dock_layout_initialized: bool,
    should_exit: bool,
    show_style_editor: bool,
    style_rounding: f32,
    style_pad_x: f32,
    style_item_spacing: f32,
    test_thread: ?std.Thread,
    test_result: bool,
    test_done: std.atomic.Value(bool),
    show_layout_panel: bool,
    show_about: bool,
    show_settings: bool,
    settings_api_key_buf: [256]u8,
    settings_api_key_len: usize,
    settings_apikey_buf: [256]u8,
    settings_apikey_visible: bool,
    settings_endpoint_buf: [256]u8,
    settings_model_buf: [128]u8,
    settings_prev_open: bool,
    // Saved on settings open, restored on Cancel
    settings_saved_temp: f32,
    settings_saved_max_tokens: u32,
    settings_saved_auto_loop: bool,
    settings_saved_theme_dark: bool,
    /// Current project directory path (owned). When set, session is saved to .zterm/ inside it.
    current_project_path: ?[]const u8,
    /// Pending layout preset to apply on next dock init
    pending_layout_preset: LayoutPreset,
    /// Last file-tree selection handled by handleFileSelection (path content).
    /// Lets us open a file only when the selection actually changes, not every
    /// frame. Plain buffer — no allocation, no deinit needed.
    last_sel_buf: [512]u8,
    last_sel_len: usize,
    // Font size hierarchy
    font_title: ?*c.ImFont,
    font_body: ?*c.ImFont,
    font_small: ?*c.ImFont,
    font_code: ?*c.ImFont,

    pub fn init(allocator: std.mem.Allocator, io: std.Io) App {
        return .{
            .allocator = allocator,
            .io = io,
            .window = null,
            .im_ctx = null,
            .app_state = null,
            .ai = null,
            .cfg = null,
            .execution_engine = null,
            .execution_router = null,
            .code_workspace_instance = null,
            .conversation_instance = null,
            .file_tree_instance = null,
            .sessions_dir = null,
            .session_save_counter = 0,
            .initialized = false,
            .glfw_initialized = false,
            .dock_layout_initialized = false,
            .should_exit = false,
            .show_style_editor = false,
            .style_rounding = 6.0,
            .style_pad_x = 8.0,
            .style_item_spacing = 8.0,
            .test_thread = null,
            .test_result = false,
            .test_done = std.atomic.Value(bool).init(false),
            .show_layout_panel = false,
            .show_about = false,
            .show_settings = false,
            .settings_api_key_buf = std.mem.zeroes([256]u8),
            .settings_api_key_len = 0,
            .settings_apikey_buf = std.mem.zeroes([256]u8),
            .settings_apikey_visible = false,
            .settings_endpoint_buf = std.mem.zeroes([256]u8),
            .settings_model_buf = std.mem.zeroes([128]u8),
            .settings_prev_open = false,
            .settings_saved_temp = 0.7,
            .settings_saved_max_tokens = 4096,
            .settings_saved_auto_loop = true,
            .settings_saved_theme_dark = false,
            .current_project_path = null,
            .pending_layout_preset = .three_panel,
            .last_sel_buf = std.mem.zeroes([512]u8),
            .last_sel_len = 0,
            .font_title = null,
            .font_body = null,
            .font_small = null,
            .font_code = null,
        };
    }

    pub fn deinit(self: *App) void {
        if (self.test_thread) |t| t.join();
        if (self.current_project_path) |p| self.allocator.free(p);
        if (self.file_tree_instance) |*ft| ft.deinit();
        // Save session on exit
        if (self.conversation_instance) |*cv| {
            if (self.current_project_path) |pp| {
                const ws_path = std.fmt.allocPrint(self.allocator, "{s}/.zterm/workspace.json", .{pp}) catch null;
                if (ws_path) |wp| {
                    cv.saveToFile(wp, self.io) catch |err| {
                        std.log.warn("Failed to save workspace on exit: {}", .{err});
                    };
                    self.allocator.free(wp);
                }
            } else {
                    cv.saveSession(self.sessions_dir orelse "", self.io) catch |err| {
                        std.log.warn("Failed to save session on exit: {}", .{err});
                    };
            }
            cv.deinit();
        }
        if (self.code_workspace_instance) |*cw| cw.deinit();
        if (self.execution_router) |_| {} // ExecutionRouter has no deinit
        if (self.execution_engine) |*ee| ee.deinit();
        if (self.ai) |*a| a.deinit();
        if (self.app_state) |*as| as.deinit();
        if (self.cfg) |*cf| cf.deinit();
        log_module.deinit();
        if (self.initialized) {
            c.cImGui_ImplOpenGL3_Shutdown();
            c.cImGui_ImplGlfw_Shutdown();
        }
        if (self.im_ctx) |ctx| {
            c.ImGui_DestroyContext(ctx);
            self.im_ctx = null;
        }
        if (self.window) |w| c.glfwDestroyWindow(w);
        if (self.sessions_dir) |sd| self.allocator.free(sd);
        if (self.glfw_initialized) {
            c.glfwTerminate();
            self.glfw_initialized = false;
        }
    }

    pub fn initialize(self: *App) !void {
        if (self.initialized) return AppError.AlreadyInitialized;

        // Load config FIRST — window size, font paths, log settings all come from here
        self.cfg = config.AppConfig.init(self.allocator, self.io) catch {
            return AppError.InitializationFailed;
        };
        errdefer if (self.cfg) |*cf| cf.deinit();

        // Initialize logging system from config
        if (self.cfg) |cf| {
            const log_level: log_module.LogLevel = if (std.mem.eql(u8, cf.log_level, "debug"))
                .Debug
            else if (std.mem.eql(u8, cf.log_level, "warning"))
                .Warning
            else if (std.mem.eql(u8, cf.log_level, "error"))
                .Error
            else
                .Info;

            log_module.init(.{
                .min_level = log_level,
                .show_timestamp = cf.log_show_timestamp,
                .show_level = true,
                .show_colors = cf.log_show_colors,
                .output_file = cf.log_file orelse ".zterm/zterm_debug.log",
            }, self.io) catch |err| {
                std.log.warn("Log system initialization failed: {}", .{err});
            };
        }

        if (c.glfwInit() == c.GLFW_FALSE) return AppError.InitializationFailed;
        self.glfw_initialized = true;
        errdefer {
            c.glfwTerminate();
            self.glfw_initialized = false;
        }

        c.glfwWindowHint(c.GLFW_CONTEXT_VERSION_MAJOR, 3);
        c.glfwWindowHint(c.GLFW_CONTEXT_VERSION_MINOR, 3);
        c.glfwWindowHint(c.GLFW_OPENGL_PROFILE, c.GLFW_OPENGL_CORE_PROFILE);

        // Use window dimensions from config
        const win_w: c_int = if (self.cfg) |cf| @intCast(cf.window_width) else 1400;
        const win_h: c_int = if (self.cfg) |cf| @intCast(cf.window_height) else 900;
        self.window = c.glfwCreateWindow(win_w, win_h, "ZTerm", null, null);
        if (self.window == null) return AppError.WindowCreationFailed;
        errdefer {
            if (self.window) |w| {
                c.glfwDestroyWindow(w);
                self.window = null;
            }
        }

        c.glfwMakeContextCurrent(self.window);
        c.glfwSwapInterval(1);

        // Get DPI scale factor for high-DPI displays
        var dpi_x: f32 = 1.0;
        var dpi_y: f32 = 1.0;
        c.glfwGetWindowContentScale(self.window.?, &dpi_x, &dpi_y);
        const dpi_scale = dpi_x;
        fonts.g_dpi_scale = dpi_scale;

        const im_ctx = c.ImGui_CreateContext(null);
        self.im_ctx = im_ctx;
        errdefer {
            c.ImGui_DestroyContext(im_ctx);
            self.im_ctx = null;
        }

        const io: *c.ImGuiIO = c.ImGui_GetIO();
        io.*.ConfigFlags |= c.ImGuiConfigFlags_NavEnableKeyboard;
        io.*.ConfigFlags |= c.ImGuiConfigFlags_DockingEnable;
        io.*.ConfigInputTextCursorBlink = true; // Enable blinking cursor
        io.*.ConfigInputTextEnterKeepActive = true; // Keep input active after Enter
        theme.applyTheme();

        // Scale all ImGui style sizes by DPI factor
        if (dpi_scale > 1.0) {
            const style = c.ImGui_GetStyle();
            c.ImGuiStyle_ScaleAllSizes(style, dpi_scale);
        }

        if (c.cImGui_ImplGlfw_InitForOpenGL(self.window.?, true) == false)
            return AppError.InitializationFailed;
        errdefer c.cImGui_ImplGlfw_Shutdown();

        if (c.cImGui_ImplOpenGL3_InitEx("#version 330") == false)
            return AppError.InitializationFailed;
        errdefer c.cImGui_ImplOpenGL3_Shutdown();

        // Register our IME callback. The GLFW backend we ship doesn't set
        // Platform_SetImeDataFn, so without this the IME candidate window
        // appears at (0,0) instead of next to the text cursor. Our callback
        // uses ImmSetCompositionWindow to position it at the cursor.
        if (@import("builtin").os.tag == .windows) {
            const platform_io = c.ImGui_GetPlatformIO();
            platform_io.*.Platform_SetImeDataFn = @ptrCast(&imeDataCallback);
        }

        // Load fonts with CJK support at multiple sizes for visual hierarchy
        // Font pixel sizes are scaled by DPI factor for crisp rendering on HiDPI
        const is_windows = @import("builtin").os.tag == .windows;

        // Resolve project root from the executable path so fonts load regardless of
        // the process working directory. exe lives at <root>/zig-out/bin/zterm.exe,
        // so the root is two parent levels up. ImGui's AddFontFromFileTTF asserts on
        // missing files, so we MUST pass valid absolute paths.
        var root_buf: [4096]u8 = undefined;
        const root_path: []const u8 = blk: {
            if (is_windows) {
                const K32 = struct {
                    extern "kernel32" fn GetModuleFileNameA(h: ?*anyopaque, b: [*]u8, n: u32) callconv(.c) u32;
                };
                var exe_buf: [4096]u8 = undefined;
                const exe_len = K32.GetModuleFileNameA(null, &exe_buf, exe_buf.len);
                if (exe_len > 0 and exe_len < exe_buf.len) {
                    const exe_str = exe_buf[0..exe_len];
                    if (std.mem.lastIndexOfScalar(u8, exe_str, '\\')) |i| {
                        var dir = exe_str[0..i];
                        if (std.mem.lastIndexOfScalar(u8, dir, '\\')) |j| dir = dir[0..j];
                        if (std.mem.lastIndexOfScalar(u8, dir, '\\')) |k| dir = dir[0..k];
                        @memcpy(root_buf[0..dir.len], dir);
                        break :blk root_buf[0..dir.len];
                    }
                }
            }
            break :blk ".";
        };
        var inter_semi: [4200]u8 = undefined;
        var inter_reg: [4200]u8 = undefined;
        const inter_semi_z: [*:0]const u8 = @ptrCast(std.fmt.bufPrintZ(&inter_semi, "{s}\\deps\\fonts\\Inter-SemiBold.ttf", .{root_path}) catch "deps/fonts/Inter-SemiBold.ttf");
        const inter_reg_z: [*:0]const u8 = @ptrCast(std.fmt.bufPrintZ(&inter_reg, "{s}\\deps\\fonts\\Inter-Regular.ttf", .{root_path}) catch "deps/fonts/Inter-Regular.ttf");

        // Build glyph ranges
        const latin_ranges = c.ImFontAtlas_GetGlyphRangesDefault(io.*.Fonts);
        const cjk_ranges = c.ImFontAtlas_GetGlyphRangesChineseSimplifiedCommon(io.*.Fonts);

        // Step 1: Load primary UI fonts (Inter) — pass NoLoadError so a missing
        // project font falls through to the system-font fallback below instead of
        // asserting inside ImGui.
        {
            var inter_cfg: c.ImFontConfig = fonts.defaultConfig();
            inter_cfg.Flags = c.ImFontFlags_NoLoadError;
            self.font_title = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, inter_semi_z, 18.0 * dpi_scale, &inter_cfg, latin_ranges);
            self.font_body = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, inter_reg_z, 16.0 * dpi_scale, &inter_cfg, latin_ranges);
            self.font_small = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, inter_reg_z, 13.0 * dpi_scale, &inter_cfg, latin_ranges);
        }

        // Step 2: Fall back to system CJK fonts if Inter not available
        if (self.font_body == null) {
            const system_font = if (is_windows) "C:\\Windows\\Fonts\\msyh.ttc" else "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc";
            const system_font_fallback = if (is_windows) "C:\\Windows\\Fonts\\simsun.ttc" else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf";
            const sys_z: [*:0]const u8 = @ptrCast(system_font.ptr);
            const sys_fb_z: [*:0]const u8 = @ptrCast(system_font_fallback.ptr);

            // NoLoadError so a missing system font doesn't assert; we fall through
            // to AddFontDefault() in Step 3 instead.
            var sys_cfg: c.ImFontConfig = fonts.defaultConfig();
            sys_cfg.Flags = c.ImFontFlags_NoLoadError;
            self.font_body = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, sys_z, 16.0 * dpi_scale, &sys_cfg, cjk_ranges);
            if (self.font_body == null) {
                self.font_body = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, sys_fb_z, 16.0 * dpi_scale, &sys_cfg, cjk_ranges);
            }
            if (self.font_title == null) {
                self.font_title = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, sys_z, 18.0 * dpi_scale, &sys_cfg, cjk_ranges);
            }
            if (self.font_small == null) {
                self.font_small = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, sys_z, 13.0 * dpi_scale, &sys_cfg, cjk_ranges);
            }
        }

        // Step 3: Fall back to default font if still nothing
        if (self.font_body == null) {
            self.font_body = c.ImFontAtlas_AddFontDefault(io.*.Fonts, null);
            if (self.font_title == null) self.font_title = self.font_body;
            if (self.font_small == null) self.font_small = self.font_body;
        }

        // Step 4: Merge CJK glyphs into UI fonts (if using Inter which lacks CJK)
        if (self.font_body != null) {
            const cjk_font = if (is_windows) "C:\\Windows\\Fonts\\msyh.ttc" else blk: {
                if (self.cfg) |cf| break :blk cf.font_fallback_path;
                break :blk "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc";
            };
            const cjk_font_fallback = if (is_windows) "C:\\Windows\\Fonts\\simsun.ttc" else cjk_font;
            const cjk_z: [*:0]const u8 = @ptrCast(cjk_font.ptr);
            const cjk_fb_z: [*:0]const u8 = @ptrCast(cjk_font_fallback.ptr);

            var cjk_cfg: c.ImFontConfig = fonts.defaultConfig();
            cjk_cfg.Flags = c.ImFontFlags_NoLoadError;
            cjk_cfg.MergeMode = true;

            // Try to merge CJK into body font
            cjk_cfg.DstFont = self.font_body;
            cjk_cfg.SizePixels = 16.0 * dpi_scale;
            if (c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, cjk_z, 16.0 * dpi_scale, &cjk_cfg, cjk_ranges) == null) {
                _ = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, cjk_fb_z, 16.0 * dpi_scale, &cjk_cfg, cjk_ranges);
            }

            // Merge CJK into title font
            if (self.font_title != null) {
                cjk_cfg.DstFont = self.font_title;
                cjk_cfg.SizePixels = 18.0 * dpi_scale;
                if (c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, cjk_z, 18.0 * dpi_scale, &cjk_cfg, cjk_ranges) == null) {
                    _ = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, cjk_fb_z, 18.0 * dpi_scale, &cjk_cfg, cjk_ranges);
                }
            }

            // Merge CJK into small font
            if (self.font_small != null) {
                cjk_cfg.DstFont = self.font_small;
                cjk_cfg.SizePixels = 13.0 * dpi_scale;
                if (c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, cjk_z, 13.0 * dpi_scale, &cjk_cfg, cjk_ranges) == null) {
                    _ = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, cjk_fb_z, 13.0 * dpi_scale, &cjk_cfg, cjk_ranges);
                }
            }
        }

        // Step 5: Merge Font Awesome 6 icons into all UI fonts.
        // Use an ABSOLUTE path resolved from the executable so loading does not
        // depend on the process working directory.
        var fa_path_buf: [4200]u8 = undefined;
        const fa_path = std.fmt.bufPrintZ(&fa_path_buf, "{s}\\deps\\fonts\\fa-solid-900.ttf", .{root_path}) catch "deps/fonts/fa-solid-900.ttf";

        var icon_cfg: c.ImFontConfig = fonts.defaultConfig();
        icon_cfg.Flags = c.ImFontFlags_NoLoadError;
        icon_cfg.MergeMode = true;
        icon_cfg.OversampleH = 2;
        icon_cfg.OversampleV = 1;
        icon_cfg.GlyphMinAdvanceX = 13.0;
        icon_cfg.GlyphMaxAdvanceX = 13.0;
        icon_cfg.PixelSnapH = true;

        if (self.font_body != null) {
            icon_cfg.DstFont = self.font_body;
            icon_cfg.SizePixels = 16.0 * dpi_scale;
            _ = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, fa_path, 16.0 * dpi_scale, &icon_cfg, &fa_icon_ranges);
        }
        if (self.font_title != null) {
            icon_cfg.DstFont = self.font_title;
            icon_cfg.SizePixels = 18.0 * dpi_scale;
            _ = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, fa_path, 18.0 * dpi_scale, &icon_cfg, &fa_icon_ranges);
        }
        if (self.font_small != null) {
            icon_cfg.DstFont = self.font_small;
            icon_cfg.SizePixels = 13.0 * dpi_scale;
            _ = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, fa_path, 13.0 * dpi_scale, &icon_cfg, &fa_icon_ranges);
        }

        // Step 6: Load code font (JetBrains Mono)
        {
            var jb_buf: [4200]u8 = undefined;
            const jb_z: [*:0]const u8 = @ptrCast(std.fmt.bufPrintZ(&jb_buf, "{s}\\deps\\fonts\\JetBrainsMono-Regular.ttf", .{root_path}) catch "deps/fonts/JetBrainsMono-Regular.ttf");
            var jb_cfg: c.ImFontConfig = fonts.defaultConfig();
            jb_cfg.Flags = c.ImFontFlags_NoLoadError;
            self.font_code = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, jb_z, 15.0 * dpi_scale, &jb_cfg, latin_ranges);
        }
        if (self.font_code == null and is_windows) {
            var consol_cfg: c.ImFontConfig = fonts.defaultConfig();
            consol_cfg.Flags = c.ImFontFlags_NoLoadError;
            self.font_code = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, "C:\\Windows\\Fonts\\consola.ttf", 15.0 * dpi_scale, &consol_cfg, latin_ranges);
        }
        if (self.font_code == null) {
            self.font_code = self.font_body;
        }

        // Step 6b: Merge CJK glyphs into the code font. The code font
        // (JetBrains Mono / Consolas) only ships Latin glyphs, so any Chinese
        // text opened in the editor renders as ◆◆◆ tofu. Merge msyh.ttc CJK
        // ranges so Markdown/docs with Chinese display correctly. This was the
        // root cause of "file content characters unrecognizable".
        if (self.font_code != null and self.font_code != self.font_body) {
            const cjk_code_font = if (is_windows) "C:\\Windows\\Fonts\\msyh.ttc" else blk: {
                if (self.cfg) |cf| break :blk cf.font_fallback_path;
                break :blk "/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc";
            };
            const cjk_code_fb = if (is_windows) "C:\\Windows\\Fonts\\simsun.ttc" else cjk_code_font;
            const cc_z: [*:0]const u8 = @ptrCast(cjk_code_font.ptr);
            const cc_fb_z: [*:0]const u8 = @ptrCast(cjk_code_fb.ptr);

            var code_cjk_cfg: c.ImFontConfig = fonts.defaultConfig();
            code_cjk_cfg.Flags = c.ImFontFlags_NoLoadError;
            code_cjk_cfg.MergeMode = true;
            code_cjk_cfg.DstFont = self.font_code;
            code_cjk_cfg.SizePixels = 15.0 * dpi_scale;
            if (c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, cc_z, 15.0 * dpi_scale, &code_cjk_cfg, cjk_ranges) == null) {
                _ = c.ImFontAtlas_AddFontFromFileTTF(io.*.Fonts, cc_fb_z, 15.0 * dpi_scale, &code_cjk_cfg, cjk_ranges);
            }
        }

        // Set defaults
        io.*.FontDefault = self.font_body;
        fonts.g_font_title = self.font_title;
        fonts.g_font_body = self.font_body;
        fonts.g_font_small = self.font_small;
        fonts.g_font_code = self.font_code;

        self.app_state = state.AppState.init(self.allocator) catch |err| {
            std.log.warn("AppState initialization failed: {}", .{err});
            return AppError.InitializationFailed;
        };
        errdefer if (self.app_state) |*as| as.deinit();

        if (self.cfg) |cf| {
            const active_key = cf.getActiveKey() orelse return;
            if (active_key.api_key.len > 0) {
                const api_config = cf.getApiConfig();
                self.ai = ai_client.DeepSeekClient.initWithConfig(self.allocator, self.io, active_key.api_key, api_config.endpoint, api_config.model, api_config.timeout_ms, cf.api_max_tokens) catch |err| {
                    std.log.warn("AI client initialization failed: {}", .{err});
                    return AppError.InitializationFailed;
                };
                errdefer if (self.ai) |*a| a.deinit();
            }
        }

        self.execution_engine = ExecutionEngine.init(self.allocator, self.io) catch |err| {
            std.log.warn("Execution engine initialization failed: {}", .{err});
            return AppError.InitializationFailed;
        };
        errdefer if (self.execution_engine) |*ee| ee.deinit();

        self.execution_router = ExecutionRouter.init(self.allocator, self.io);
        // Store router reference in execution engine's field... actually we keep it separate

        self.code_workspace_instance = code_workspace.CodeWorkspace.init(self.allocator, self.io);
        errdefer if (self.code_workspace_instance) |*cw| cw.deinit();

        // Sessions directory: .zterm/sessions/
        const sessions_path = std.fs.path.join(self.allocator, &.{ ".zterm", "sessions" }) catch null;
        self.sessions_dir = sessions_path;
        if (self.sessions_dir) |sd| std.Io.Dir.cwd().createDirPath(self.io, sd) catch {};

        self.conversation_instance = conversation.Conversation.init(self.allocator, self.io);
        errdefer if (self.conversation_instance) |*cv| cv.deinit();

        self.file_tree_instance = file_tree.FileTreeManager.init(self.allocator, self.io);
        errdefer if (self.file_tree_instance) |*ft| ft.deinit();

        // Wire the file tree header "open folder" icon to the project open dialog
        self.file_tree_instance.?.setOpenProjectCallback(
            @ptrCast(self),
            struct {
                fn call(ptr: *anyopaque) void {
                    const a: *App = @ptrCast(@alignCast(ptr));
                    a.actionOpenProject();
                }
            }.call,
        );

        self.file_tree_instance.?.loadDirectory(".") catch |err| {
            std.log.warn("Failed to load initial directory: {}", .{err});
        };

        status_bar.initStatusBar();
        status_bar.setAIStatus(if (self.ai != null) .ready else .disconnected);

        self.initialized = true;
    }

    pub fn run(self: *App) !void {
        if (!self.initialized) return AppError.NotInitialized;

        var last_frame_time: i128 = std.Io.Clock.now(.real, self.io).nanoseconds;

        while (!self.should_exit and c.glfwWindowShouldClose(self.window) == c.GLFW_FALSE) {
            // Frame rate limiter
            const target_frame_ns: i128 = 16_000_000;
            const now = std.Io.Clock.now(.real, self.io).nanoseconds;
            const elapsed = now - last_frame_time;
            if (elapsed < target_frame_ns) {
                std.Io.sleep(self.io, .{ .nanoseconds = @intCast(target_frame_ns - elapsed) }, .real) catch {};
            }
            last_frame_time = std.Io.Clock.now(.real, self.io).nanoseconds;

            c.glfwPollEvents();
            c.cImGui_ImplOpenGL3_NewFrame();
            c.cImGui_ImplGlfw_NewFrame();
            c.ImGui_NewFrame();
            self.render();

            c.ImGui_Render();

            const io: *c.ImGuiIO = c.ImGui_GetIO();
            c.glViewport(0, 0, @intFromFloat(io.*.DisplaySize.x), @intFromFloat(io.*.DisplaySize.y));
            const bg = theme.CT.bg_primary();
            c.glClearColor(bg.r, bg.g, bg.b, 1.0);
            c.glClear(c.GL_COLOR_BUFFER_BIT);
            c.cImGui_ImplOpenGL3_RenderDrawData(c.ImGui_GetDrawData());
            c.glfwSwapBuffers(self.window);
        }

        // Save config on exit
        if (self.cfg) |*cf| {
            cf.saveToFile(self.io) catch {};
        }
    }

    fn render(self: *App) void {
        if (!self.initialized) return;

        const io: *c.ImGuiIO = c.ImGui_GetIO();
        const sw = io.*.DisplaySize.x;
        const sh = io.*.DisplaySize.y;

        // Full-screen host window with menu bar (leave space for status bar at bottom)
        const sb_height: f32 = 28.0 * fonts.g_dpi_scale;
        c.ImGui_SetNextWindowPosEx(c.ImVec2{ .x = 0, .y = 0 }, c.ImGuiCond_Always, c.ImVec2{ .x = 0, .y = 0 });
        c.ImGui_SetNextWindowSize(c.ImVec2{ .x = sw, .y = sh - sb_height }, c.ImGuiCond_Always);

        const win_flags =
            c.ImGuiWindowFlags_NoTitleBar | c.ImGuiWindowFlags_NoResize |
            c.ImGuiWindowFlags_NoMove | c.ImGuiWindowFlags_NoCollapse |
            c.ImGuiWindowFlags_NoBringToFrontOnFocus | c.ImGuiWindowFlags_MenuBar |
            c.ImGuiWindowFlags_NoDocking;

        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 0, .y = 0 });
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_WindowBorderSize, 0);
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_ChildBorderSize, 0);

        if (c.ImGui_Begin("MainWin", null, win_flags)) {
            // Menu bar
            var mb = menu_bar.MenuBar.init(.{
                .ptr = @ptrCast(self),
                .refreshFileTreeFn = struct {
                    fn call(ptr: *anyopaque) void {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        a.actionRefreshFileTree();
                    }
                }.call,
                .clearConversationFn = struct {
                    fn call(ptr: *anyopaque) void {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        a.actionClearConversation();
                    }
                }.call,
                .exitFn = struct {
                    fn call(ptr: *anyopaque) void {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        a.actionExit();
                    }
                }.call,
                .openProjectFn = struct {
                    fn call(ptr: *anyopaque) void {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        a.actionOpenProject();
                    }
                }.call,
                .showStyleEditor = struct {
                    fn call(ptr: *anyopaque) *bool {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        return &a.show_style_editor;
                    }
                }.call,
                .showLayoutPanel = struct {
                    fn call(ptr: *anyopaque) *bool {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        return &a.show_layout_panel;
                    }
                }.call,
                .showAboutFn = struct {
                    fn call(ptr: *anyopaque) *bool {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        return &a.show_about;
                    }
                }.call,
                .showSettingsFn = struct {
                    fn call(ptr: *anyopaque) *bool {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        return &a.show_settings;
                    }
                }.call,
                .saveSessionFn = struct {
                    fn call(ptr: *anyopaque) void {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        a.actionSaveSession();
                    }
                }.call,
                .loadSessionFn = struct {
                    fn call(ptr: *anyopaque) void {
                        const a: *App = @ptrCast(@alignCast(ptr));
                        a.actionLoadSession();
                    }
                }.call,
            });
            mb.render();

            // Handle keyboard shortcuts
            self.handleKeyboardShortcuts();

            // DockSpace fills the area below menu bar.
            // NoTabBar: dock nodes never show a tab/title bar — each panel
            // renders its own internal header (EXPLORER label, tab strip, etc.),
            // matching the design spec. ImVec2 size=(0,0) is safe through the
            // MSVC/Zig ABI (zero bit-pattern).
            const dockspace_id = c.ImGui_GetID("MainDockSpace");
            _ = c.ImGui_DockSpaceEx(dockspace_id, c.ImVec2{ .x = 0, .y = 0 }, DockNodeFlags_NoTabBar, null);

            // Initialize dock layout on first frame
            if (!self.dock_layout_initialized) {
                self.initDockLayout(dockspace_id);
                self.dock_layout_initialized = true;
            }
        }
        c.ImGui_End();

        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();
        c.ImGui_PopStyleVar();

        // Render dockable panel windows
        self.renderExplorerPanel();
        self.renderEditorPanel();
        self.renderChatPanel();

        // Check for file selection change -> load into editor
        self.handleFileSelection();

        // Poll test connection result
        if (self.test_thread) |_| {
            if (self.test_done.load(.acquire)) {
            if (self.test_thread) |t| {
                t.join();
                self.test_thread = null;
            }
            if (self.test_result) {
                status_bar.setMessage("Connection OK");
            } else {
                status_bar.setMessage("Connection Failed");
            }
            }
        }

        // Auto-save session periodically
        self.session_save_counter += 1;
        if (self.session_save_counter >= 300) {
            self.session_save_counter = 0;
            if (self.conversation_instance) |*cv| {
                if (self.current_project_path) |pp| {
                    // Save to project workspace
                    const ws_path = std.fmt.allocPrint(self.allocator, "{s}/.zterm/workspace.json", .{pp}) catch null;
                    if (ws_path) |wp| {
                        cv.saveToFile(wp, self.io) catch |err| {
                            std.log.warn("Auto-save workspace failed: {}", .{err});
                        };
                        self.allocator.free(wp);
                    }
                } else {
                    // No project — save to global sessions
                    cv.saveSession(self.sessions_dir orelse "", self.io) catch |err| {
                        std.log.warn("Auto-save session failed: {}", .{err});
                    };
                }
            }
        }

        // Status bar
        status_bar.setFPS(io.*.Framerate);
        if (self.file_tree_instance) |*ft| {
            status_bar.setFileCount(ft.getFileCount());
        }
        if (self.conversation_instance) |*cv| {
            status_bar.setMessageCount(@intCast(cv.messages.items.len));
        }
        status_bar.renderStatusBar();

        // Dialogs
        if (self.show_layout_panel) {
            self.renderLayoutPanel();
        }
        if (self.show_style_editor) {
            self.renderStyleEditor();
        }
        if (self.show_about) {
            self.renderAboutDialog();
        }
        if (self.show_settings) {
            self.renderSettingsDialog();
        }
        self.settings_prev_open = self.show_settings;
    }

    fn initDockLayout(self: *App, dockspace_id: c.ImGuiID) void {
        // Clear any existing layout
        igDockBuilderRemoveNodeChildNodes(dockspace_id);

        switch (self.pending_layout_preset) {
            .three_panel => {
                // Split: left (22%) | rest (78%)
                var dock_left: ImGuiID = undefined;
                var dock_rest: ImGuiID = undefined;
                _ = igDockBuilderSplitNode(dockspace_id, ImGuiDir_Left, 0.22, &dock_left, &dock_rest);
                // Split rest: center (65%) | right (35%)
                var dock_center: ImGuiID = undefined;
                var dock_right: ImGuiID = undefined;
                _ = igDockBuilderSplitNode(dock_rest, ImGuiDir_Right, 0.35, &dock_right, &dock_center);
                igDockBuilderDockWindow("Explorer", dock_left);
                igDockBuilderDockWindow("Editor", dock_center);
                igDockBuilderDockWindow("AI Chat", dock_right);
            },
            .two_panel => {
                // Split: left (22%) | right (78%) — no AI chat panel
                var dock_left: ImGuiID = undefined;
                var dock_right: ImGuiID = undefined;
                _ = igDockBuilderSplitNode(dockspace_id, ImGuiDir_Left, 0.22, &dock_left, &dock_right);
                igDockBuilderDockWindow("Explorer", dock_left);
                igDockBuilderDockWindow("Editor", dock_right);
            },
            .single_panel => {
                // Single panel — Editor only
                igDockBuilderDockWindow("Editor", dockspace_id);
            },
        }
        igDockBuilderFinish(dockspace_id);
        self.pending_layout_preset = .three_panel; // Reset to default
    }

    fn renderExplorerPanel(self: *App) void {
        const panel_flags = c.ImGuiWindowFlags_NoCollapse;
        // Force every dock node this window lands in to drop its tab/title bar.
        // DockSpaceEx's NoTabBar flag only sticks to the ROOT node; split
        // children don't inherit it, so we must override per-window via the
        // WindowClass. This is what actually removes the "Explorer/Editor/AI
        // Chat" title bars that the design spec says should not exist.
        var wclass = std.mem.zeroes(c.ImGuiWindowClass);
        wclass.DockNodeFlagsOverrideSet = DockNodeFlags_NoTabBar;
        c.ImGui_SetNextWindowClass(&wclass);
        theme.pushColor(c.ImGuiCol_WindowBg, theme.CT.bg_primary());

        if (c.ImGui_Begin("Explorer", null, panel_flags)) {
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 10, .y = 8 });
            // Section header — small uppercase label per design spec
            fonts.pushFontSmall();
            theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
            c.ImGui_Text("EXPLORER");
            c.ImGui_PopStyleColor();
            fonts.popFont();
            c.ImGui_Spacing();

            if (self.file_tree_instance) |*ft| ft.render();
            c.ImGui_PopStyleVar();
        }
        c.ImGui_End();
        c.ImGui_PopStyleColor();
    }

    fn renderEditorPanel(self: *App) void {
        const panel_flags = c.ImGuiWindowFlags_NoCollapse;
        var wclass = std.mem.zeroes(c.ImGuiWindowClass);
        wclass.DockNodeFlagsOverrideSet = DockNodeFlags_NoTabBar;
        c.ImGui_SetNextWindowClass(&wclass);
        theme.pushColor(c.ImGuiCol_WindowBg, theme.CT.bg_primary());

        if (c.ImGui_Begin("Editor", null, panel_flags)) {
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 12, .y = 8 });
            if (self.code_workspace_instance) |*cw| {
                var router_ptr: ?*ExecutionRouter = null;
                if (self.execution_router) |*r| router_ptr = r;
                var conv_msgs: ?[]code_workspace.ConvMessage = null;
                if (self.conversation_instance) |*cv| {
                    const msgs = cv.messages.items;
                    conv_msgs = @ptrCast(msgs);
                }
                cw.render(router_ptr, 0, 0, 0, conv_msgs);
            }
            c.ImGui_PopStyleVar();
        }
        c.ImGui_End();
        c.ImGui_PopStyleColor();
    }

    fn renderChatPanel(self: *App) void {
        const panel_flags = c.ImGuiWindowFlags_NoCollapse;
        var wclass = std.mem.zeroes(c.ImGuiWindowClass);
        wclass.DockNodeFlagsOverrideSet = DockNodeFlags_NoTabBar;
        c.ImGui_SetNextWindowClass(&wclass);
        theme.pushColor(c.ImGuiCol_WindowBg, theme.CT.bg_primary());

        if (c.ImGui_Begin("AI Chat", null, panel_flags)) {
            c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_WindowPadding, c.ImVec2{ .x = 10, .y = 8 });
            if (self.conversation_instance) |*cv| {
                // New chat button
                if (c.ImGui_SmallButton("+ New Chat")) {
                    cv.newSession();
                    // Also clear the code workspace
                    if (self.code_workspace_instance) |*cw| {
                        for (cw.code_rounds.items) |*round| round.deinit(cw.allocator);
                        cw.code_rounds.clearRetainingCapacity();
                        cw.round_counter = 0;
                        cw.last_result = null;
                    }
                }
                c.ImGui_Spacing();
                // Model switcher — shows current model, click to switch
                if (self.cfg) |*cf| {
                    const active_key = cf.getActiveKey();
                    if (active_key) |key| {
                        if (key.models.items.len > 0) {
                            var ms_buf: [64]u8 = undefined;
                            const active_model = cf.getActiveModel();
                            if (active_model) |_| {
                                _ = std.fmt.bufPrintZ(&ms_buf, "{s}", .{active_model.?.name}) catch "";
                            }
                            if (c.ImGui_BeginCombo("##model_switch", &ms_buf, 0)) {
                                for (key.models.items, 0..) |*model, mi| {
                                    var ml_buf: [64]u8 = undefined;
                                    _ = std.fmt.bufPrintZ(&ml_buf, "{s}", .{model.name}) catch "";
                                    var ml_selected = mi == cf.active_model_idx;
                                    if (c.ImGui_SelectableBoolPtr(&ml_buf, &ml_selected, 0)) {
                                        cf.active_model_idx = mi;
                                        self.actionSwitchModel();
                                    }
                                }
                                c.ImGui_EndCombo();
                            }
                            c.ImGui_Spacing();
                        }
                    }
                }

                var engine_ptr: ?*ExecutionEngine = null;
                if (self.execution_engine) |*ee| engine_ptr = ee;
                var cw_ptr: ?*code_workspace.CodeWorkspace = null;
                if (self.code_workspace_instance) |*cw| cw_ptr = cw;
                var ai_ptr: ?*ai_client.DeepSeekClient = null;
                if (self.ai) |*a| ai_ptr = a;
                cv.setAIPtr(ai_ptr);
                cv.render(engine_ptr, cw_ptr, 0);
            }
            c.ImGui_PopStyleVar();
        }
        c.ImGui_End();
        c.ImGui_PopStyleColor();
    }

    /// Handle file tree selection: open the clicked file into the multi-tab
    /// editor (VSCode-style). We track the last handled path in a fixed buffer
    /// so a file is opened only when the selection actually changes — calling
    /// openFile() every frame would be harmless (it dedupes), but this avoids
    /// repeated status-bar messages and language re-syncs.
    fn handleFileSelection(self: *App) void {
        if (self.file_tree_instance) |*ft| {
            if (self.code_workspace_instance) |*cw| {
                if (ft.getSelectedPath()) |path| {
                    // Skip if this exact path was already handled
                    const already = self.last_sel_len > 0 and
                        self.last_sel_len == path.len and
                        std.mem.eql(u8, self.last_sel_buf[0..self.last_sel_len], path);
                    if (already) return;

                    // Path traversal guard
                    if (std.mem.indexOf(u8, path, "..") != null) {
                        status_bar.setMessage(i18n.tr("invalid_file_path"));
                        return;
                    }

                    // Open (or switch to) the file in a tab. openFile loads
                    // content, detects language, and makes the tab active.
                    if (cw.openFile(path)) {
                        // Switch middle panel to file view when opening a file
                        cw.preview_mode = .file;
                        // Sync language lock in conversation
                        if (self.conversation_instance) |*cv| {
                            cv.target_language = cw.selected_language;
                            status_bar.setLanguage(cw.selected_language);
                        }
                        var msg_buf: [256]u8 = undefined;
                        const base_name = std.fs.path.basename(path);
                        const fmt_str = i18n.tr("loaded");
                        var msg_len: usize = 0;
                        var fi: usize = 0;
                        while (fi < fmt_str.len) {
                            if (fi + 1 < fmt_str.len and fmt_str[fi] == '{' and fmt_str[fi + 1] == 's') {
                                const copy_len = @min(base_name.len, msg_buf.len - 1 - msg_len);
                                @memcpy(msg_buf[msg_len..][0..copy_len], base_name[0..copy_len]);
                                msg_len += copy_len;
                                fi += 2;
                            } else {
                                msg_buf[msg_len] = fmt_str[fi];
                                msg_len += 1;
                                fi += 1;
                            }
                        }
                        msg_buf[msg_len] = 0;
                        status_bar.setMessage(msg_buf[0..msg_len]);
                    }

                    // Remember this path so we don't reprocess it next frame
                    const n = @min(path.len, self.last_sel_buf.len);
                    @memcpy(self.last_sel_buf[0..n], path[0..n]);
                    self.last_sel_len = n;
                }
            }
        }
    }

    /// Handle global keyboard shortcuts
    fn handleKeyboardShortcuts(self: *App) void {
        const io = c.ImGui_GetIO();
        const ctrl = io.*.KeyCtrl;

        // Ctrl+S: Save session
        if (ctrl and c.ImGui_IsKeyPressed(c.ImGuiKey_S)) {
            self.actionSaveSession();
        }
        // Ctrl+O: Open project
        if (ctrl and c.ImGui_IsKeyPressed(c.ImGuiKey_O)) {
            self.actionOpenProject();
        }
        // Ctrl+R: Refresh file tree
        if (ctrl and c.ImGui_IsKeyPressed(c.ImGuiKey_R)) {
            self.actionRefreshFileTree();
        }
        // Ctrl+L: Clear conversation
        if (ctrl and c.ImGui_IsKeyPressed(c.ImGuiKey_L)) {
            self.actionClearConversation();
        }
        // Ctrl+,: Open settings
        if (ctrl and c.ImGui_IsKeyPressed(c.ImGuiKey_Comma)) {
            self.show_settings = true;
        }
        // F5: Refresh file tree
        if (c.ImGui_IsKeyPressed(c.ImGuiKey_F5)) {
            self.actionRefreshFileTree();
        }
        // Escape: Cancel AI request
        if (c.ImGui_IsKeyPressed(c.ImGuiKey_Escape)) {
            if (self.conversation_instance) |*cv| {
                cv.cancelRequest();
            }
        }
    }

    // === Public actions called by menu bar ===

    pub fn actionRefreshFileTree(self: *App) void {
        if (self.file_tree_instance) |*ft| ft.refresh() catch |err| {
            std.log.warn("Failed to refresh file tree: {}", .{err});
        };
    }

    pub fn actionClearConversation(self: *App) void {
        if (self.conversation_instance) |*cv| cv.clear();
    }

    /// Switch active model: persist config, rebuild AI client, update status
    pub fn actionSwitchModel(self: *App) void {
        if (self.cfg) |*cf| {
            cf.saveToFile(self.io) catch {};
            if (self.ai) |*a| a.deinit();
            self.ai = null;
            if (cf.getActiveKey()) |k| {
                if (k.api_key.len > 0) {
                    const api_config = cf.getApiConfig();
                    self.ai = ai_client.DeepSeekClient.initWithConfig(self.allocator, self.io, k.api_key, api_config.endpoint, api_config.model, api_config.timeout_ms, cf.api_max_tokens) catch null;
                }
            }
            status_bar.setAIStatus(if (self.ai != null) .ready else .disconnected);
        }
    }

    pub fn actionExit(self: *App) void {
        self.should_exit = true;
    }

    pub fn actionOpenFile(self: *App, path: []const u8) void {
        // Clear code workspace — old project's tabs, AI replies, code rounds
        // must not leak into the new project (causes crashes when preview_mode
        // is .ai_reply and stale latest_ai_response is parsed with old language).
        if (self.code_workspace_instance) |*cw| cw.clear();

        if (self.file_tree_instance) |*ft| {
            ft.loadDirectory(path) catch |err| {
                std.log.warn("Failed to open directory '{s}': {}", .{ path, err });
            };
        }
        // Track project path for session management
        if (self.current_project_path) |old| self.allocator.free(old);
        self.current_project_path = self.allocator.dupe(u8, path) catch null;
        // Write file operations to project directory
        if (self.conversation_instance) |*cv| {
            cv.project_path = path;
        }

        // Create .zterm/ workspace directory inside the project
        const zterm_path = std.fs.path.join(self.allocator, &.{ path, ".zterm" }) catch null;
        if (zterm_path) |zp| {
            std.Io.Dir.cwd().createDirPath(self.io, zp) catch {};
            // Create temp subdirectory for execution temp files
            const temp_path = std.fs.path.join(self.allocator, &.{ zp, "temp" }) catch null;
            if (temp_path) |tp| {
                std.Io.Dir.cwd().createDirPath(self.io, tp) catch {};
                if (self.execution_router) |*r| r.setTempDir(tp);
                self.allocator.free(tp);
            }
            self.allocator.free(zp);
        }

        // Auto-load existing workspace if present
        if (self.conversation_instance) |*cv| {
            const ws_path = std.fmt.allocPrint(self.allocator, "{s}/.zterm/workspace.json", .{path}) catch null;
            if (ws_path) |wp| {
                cv.loadFromFile(wp, self.io) catch {};
                self.allocator.free(wp);
                status_bar.setMessage(i18n.tr("session_auto_loaded"));
            }
        }
    }

    pub fn actionOpenProject(self: *App) void {
        if (platform.win32.pickFolder(self.allocator)) |path_u8| {
            self.actionOpenFile(path_u8);
        }
    }

    /// Get the workspace file path inside the current project's .zterm/ directory
    fn getSessionPath(self: *App) ?[]const u8 {
        if (self.current_project_path == null) return null;
        return std.fmt.allocPrint(self.allocator, "{s}/.zterm/workspace.json", .{self.current_project_path.?}) catch null;
    }

    pub fn actionSaveSession(self: *App) void {
        if (self.conversation_instance) |*cv| {
            const session_path = self.getSessionPath() orelse "zterm_session.json";
            cv.saveToFile(session_path, self.io) catch |err| {
                std.log.warn("Failed to save session: {}", .{err});
                status_bar.setMessage(i18n.tr("save_session_failed"));
                return;
            };
            status_bar.setMessage(i18n.tr("session_saved"));
            if (self.current_project_path != null) {
                status_bar.setMessage(i18n.tr("session_saved_path"));
            }
        }
    }

    pub fn actionLoadSession(self: *App) void {
        if (self.conversation_instance) |*cv| {
            const session_path = self.getSessionPath() orelse "zterm_session.json";
            cv.clearSession();
            cv.loadFromFile(session_path, self.io) catch |err| {
                std.log.warn("Failed to load session: {}", .{err});
                status_bar.setMessage(i18n.tr("load_session_failed"));
                return;
            };
            status_bar.setMessage(i18n.tr("session_loaded"));
        }
    }

    // === Debug panels ===

    fn renderLayoutPanel(self: *App) void {
        c.ImGui_SetNextWindowSize(c.ImVec2{ .x = 350 * fonts.g_dpi_scale, .y = 240 * fonts.g_dpi_scale }, c.ImGuiCond_FirstUseEver);
        if (!c.ImGui_Begin(i18n.tr("layout_editor"), &self.show_layout_panel, 0)) {
            c.ImGui_End();
            return;
        }

        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
        c.ImGui_Text(i18n.tr("layout_presets"));
        c.ImGui_PopStyleColor();
        c.ImGui_Separator();
        c.ImGui_Spacing();

        c.ImGui_TextWrapped(i18n.tr("layout_hint"));
        c.ImGui_Spacing();

        if (c.ImGui_Button(i18n.tr("layout_default"))) {
            self.applyLayoutPreset(.three_panel);
        }
        c.ImGui_SameLine();
        if (c.ImGui_Button(i18n.tr("layout_wide"))) {
            self.applyLayoutPreset(.two_panel);
        }
        c.ImGui_SameLine();
        if (c.ImGui_Button(i18n.tr("layout_focus"))) {
            self.applyLayoutPreset(.single_panel);
        }

        c.ImGui_Spacing();
        c.ImGui_Separator();
        c.ImGui_Spacing();

        if (c.ImGui_Button(i18n.tr("layout_reset"))) {
            self.dock_layout_initialized = false;
        }

        c.ImGui_End();
    }

    fn applyLayoutPreset(self: *App, preset: LayoutPreset) void {
        self.dock_layout_initialized = false;
        // Trigger re-init with new layout on next frame
        self.pending_layout_preset = preset;
    }

    fn renderAboutDialog(self: *App) void {
        c.ImGui_SetNextWindowSize(c.ImVec2{ .x = 400, .y = 220 }, c.ImGuiCond_FirstUseEver);
        if (!c.ImGui_Begin(i18n.tr("about"), &self.show_about, c.ImGuiWindowFlags_NoResize)) {
            c.ImGui_End();
            return;
        }

        theme.pushColor(c.ImGuiCol_Text, theme.CT.accent());
        c.ImGui_Text("ZTerm");
        c.ImGui_PopStyleColor();
        c.ImGui_SameLine();
        c.ImGui_Text("v1.0.0");

        c.ImGui_Spacing();
        c.ImGui_TextWrapped(i18n.tr("about_desc1"));
        c.ImGui_Spacing();
        c.ImGui_TextWrapped(i18n.tr("about_desc2"));
        c.ImGui_Spacing();
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
        c.ImGui_Text(i18n.tr("about_license"));
        c.ImGui_Text(i18n.tr("about_built"));
        c.ImGui_PopStyleColor();

        c.ImGui_End();
    }

    fn renderStyleEditor(self: *App) void {
        c.ImGui_SetNextWindowSize(c.ImVec2{ .x = 480, .y = 400 }, c.ImGuiCond_FirstUseEver);
        if (!c.ImGui_Begin(i18n.tr("style_editor"), &self.show_style_editor, 0)) {
            c.ImGui_End();
            return;
        }

        // --- Theme Toggle ---
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
        c.ImGui_Text(i18n.tr("style_theme"));
        c.ImGui_PopStyleColor();
        c.ImGui_Separator();
        c.ImGui_Spacing();

        var is_dark: bool = theme.getThemeType() == .dark;
        if (c.ImGui_Checkbox(i18n.tr("dark_theme"), &is_dark)) {
            theme.setTheme(if (is_dark) .dark else .light);
            theme.applyTheme();
        }
        c.ImGui_SameLine();
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_muted());
        c.ImGui_TextDisabled(i18n.tr("theme_mocha"));
        c.ImGui_PopStyleColor();

        c.ImGui_Spacing();

        // --- Spacing & Rounding ---
        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
        c.ImGui_Text(i18n.tr("style_spacing"));
        c.ImGui_PopStyleColor();
        c.ImGui_Separator();
        c.ImGui_Spacing();

        var rounding: f32 = self.style_rounding;
        c.ImGui_PushStyleVar(c.ImGuiStyleVar_WindowRounding, rounding);
        c.ImGui_PushItemWidth(200.0 * fonts.g_dpi_scale);
        if (c.ImGui_SliderFloat("##rounding", &rounding, 0.0, 12.0)) {
            self.style_rounding = rounding;
        }
        c.ImGui_PopItemWidth();
        c.ImGui_PopStyleVar();
        c.ImGui_TextDisabled(i18n.tr("style_rounding"));

        c.ImGui_Spacing();

        var pad_x: f32 = self.style_pad_x;
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_FramePadding, .{ .x = pad_x, .y = 6 });
        c.ImGui_PushItemWidth(200.0 * fonts.g_dpi_scale);
        if (c.ImGui_SliderFloat("##padx", &pad_x, 2.0, 16.0)) {
            self.style_pad_x = pad_x;
        }
        c.ImGui_PopItemWidth();
        c.ImGui_PopStyleVar();
        c.ImGui_TextDisabled(i18n.tr("style_padx"));

        c.ImGui_Spacing();

        var item_spacing: f32 = self.style_item_spacing;
        c.ImGui_PushStyleVarImVec2(c.ImGuiStyleVar_ItemSpacing, .{ .x = item_spacing, .y = item_spacing });
        c.ImGui_PushItemWidth(200.0 * fonts.g_dpi_scale);
        if (c.ImGui_SliderFloat("##spacing", &item_spacing, 2.0, 16.0)) {
            self.style_item_spacing = item_spacing;
        }
        c.ImGui_PopItemWidth();
        c.ImGui_PopStyleVar();
        c.ImGui_TextDisabled(i18n.tr("style_itemspacing"));

        c.ImGui_Spacing();
        c.ImGui_TextDisabled(i18n.tr("style_hint"));
        c.ImGui_End();
    }

    fn renderSettingsDialog(self: *App) void {
        // Cover the middle panel area (Editor dock)
        const io: *c.ImGuiIO = c.ImGui_GetIO();
        const sb_height: f32 = 28.0 * fonts.g_dpi_scale;
        const x = io.*.DisplaySize.x * 0.22;
        const y = sb_height;
        const w = io.*.DisplaySize.x * 0.78 * 0.65;
        const h = io.*.DisplaySize.y - sb_height * 2;
        c.ImGui_SetNextWindowPos(c.ImVec2{ .x = x, .y = y }, c.ImGuiCond_Always);
        c.ImGui_SetNextWindowSize(c.ImVec2{ .x = w, .y = h }, c.ImGuiCond_Always);
        if (!c.ImGui_Begin(i18n.tr("settings"), &self.show_settings, 0)) {
            c.ImGui_End();
            return;
        }

        theme.pushColor(c.ImGuiCol_Text, theme.CT.text_primary());
        c.ImGui_Text(i18n.tr("api_config"));
        c.ImGui_PopStyleColor();
        c.ImGui_Separator();
        c.ImGui_Spacing();

        // Key list — text only
        if (self.cfg) |*cf| {
            // First open: load active key's data into buffers
            if (self.show_settings and !self.settings_prev_open and cf.active_key_idx < cf.keys.items.len) {
                var k = &cf.keys.items[cf.active_key_idx];
                if (k.name.len > 0) {
                    const len = @min(k.name.len, self.settings_api_key_buf.len - 1);
                    @memcpy(self.settings_api_key_buf[0..len], k.name[0..len]);
                    self.settings_api_key_buf[len] = 0;
                }
                if (k.endpoint.len > 0) {
                    const len = @min(k.endpoint.len, self.settings_endpoint_buf.len - 1);
                    @memcpy(self.settings_endpoint_buf[0..len], k.endpoint[0..len]);
                    self.settings_endpoint_buf[len] = 0;
                }
                if (k.api_key.len > 0) {
                    const len = @min(k.api_key.len, self.settings_apikey_buf.len - 1);
                    @memcpy(self.settings_apikey_buf[0..len], k.api_key[0..len]);
                    self.settings_apikey_buf[len] = 0;
                }
                // Load active model name into buffer
                if (cf.active_model_idx < k.models.items.len) {
                    const mname = k.models.items[cf.active_model_idx].name;
                    const mlen = @min(mname.len, self.settings_model_buf.len - 1);
                    @memcpy(self.settings_model_buf[0..mlen], mname[0..mlen]);
                    self.settings_model_buf[mlen] = 0;
                } else {
                    self.settings_model_buf[0] = 0;
                }
            }
            for (cf.keys.items, 0..) |*key, ki| {
                const is_active = ki == cf.active_key_idx;
                theme.pushColor(c.ImGuiCol_Text, if (is_active) theme.CT.accent() else theme.CT.text_primary());
                // Active key shows buffer value, others show stored name
                const display_name = if (is_active and self.settings_api_key_buf[0] != 0)
                    self.settings_api_key_buf[0..std.mem.indexOfScalar(u8, &self.settings_api_key_buf, 0) orelse 0]
                else if (key.name.len > 0) key.name
                else "Unnamed";
                var nb: [128]u8 = undefined;
                const name_label = std.fmt.bufPrintZ(&nb, "{s}", .{display_name}) catch "";
                c.ImGui_Text(name_label);
                c.ImGui_PopStyleColor();
                c.ImGui_SameLine();
                var sb: [32]u8 = undefined;
                const sel_label = std.fmt.bufPrintZ(&sb, "##sel{d}", .{ki}) catch "";
                if (c.ImGui_SmallButton(sel_label)) {
                    cf.active_key_idx = ki;
                    cf.active_model_idx = 0;
                    // Reload all fields for the newly selected key
                    if (key.name.len > 0) {
                        const len = @min(key.name.len, self.settings_api_key_buf.len - 1);
                        @memcpy(self.settings_api_key_buf[0..len], key.name[0..len]);
                        self.settings_api_key_buf[len] = 0;
                    } else {
                        self.settings_api_key_buf[0] = 0;
                    }
                    if (key.endpoint.len > 0) {
                        const len = @min(key.endpoint.len, self.settings_endpoint_buf.len - 1);
                        @memcpy(self.settings_endpoint_buf[0..len], key.endpoint[0..len]);
                        self.settings_endpoint_buf[len] = 0;
                    } else {
                        self.settings_endpoint_buf[0] = 0;
                    }
                    if (key.api_key.len > 0) {
                        const len = @min(key.api_key.len, self.settings_apikey_buf.len - 1);
                        @memcpy(self.settings_apikey_buf[0..len], key.api_key[0..len]);
                        self.settings_apikey_buf[len] = 0;
                    } else {
                        self.settings_apikey_buf[0] = 0;
                    }
                    // Load active model name into model buffer
                    if (key.models.items.len > 0) {
                        const mname = key.models.items[0].name;
                        const len = @min(mname.len, self.settings_model_buf.len - 1);
                        @memcpy(self.settings_model_buf[0..len], mname[0..len]);
                        self.settings_model_buf[len] = 0;
                    } else {
                        self.settings_model_buf[0] = 0;
                    }
                }
                c.ImGui_SameLine();
                var dkb: [32]u8 = undefined;
                const delk_label = std.fmt.bufPrintZ(&dkb, "##delk{d}", .{ki}) catch "";
                if (c.ImGui_SmallButton(delk_label)) {
                    key.deinit(cf.allocator);
                    _ = cf.keys.orderedRemove(ki);
                    if (cf.active_key_idx >= cf.keys.items.len) {
                        cf.active_key_idx = if (cf.keys.items.len > 0) cf.keys.items.len - 1 else 0;
                    }
                    self.settings_api_key_buf[0] = 0;
                    self.settings_endpoint_buf[0] = 0;
                    self.settings_apikey_buf[0] = 0;
                    self.settings_model_buf[0] = 0;
                    // Persist deletion immediately
                    cf.saveToFile(self.io) catch {};
                    // Rebuild AI client if active key changed
                    if (self.ai) |*a| a.deinit();
                    self.ai = null;
                    if (cf.getActiveKey()) |k| {
                        if (k.api_key.len > 0) {
                            const api_config = cf.getApiConfig();
                            self.ai = ai_client.DeepSeekClient.initWithConfig(self.allocator, self.io, k.api_key, api_config.endpoint, api_config.model, api_config.timeout_ms, cf.api_max_tokens) catch null;
                        }
                    }
                    status_bar.setAIStatus(if (self.ai != null) .ready else .disconnected);
                    break;
                }
            }

            c.ImGui_Spacing();
            if (c.ImGui_Button(i18n.tr("add_key"))) {
                cf.keys.append(cf.allocator, config.ApiKeyEntry.init(cf.allocator)) catch {};
            }

            // Edit active key
            if (cf.active_key_idx < cf.keys.items.len) {
                var active_key = &cf.keys.items[cf.active_key_idx];

                var ln: [16]u8 = undefined;
                c.ImGui_Text(std.fmt.bufPrintZ(&ln, "{s}:", .{i18n.tr("key_name")}) catch "");
                c.ImGui_SameLine();
                _ = c.ImGui_InputText("##keyname", &self.settings_api_key_buf, self.settings_api_key_buf.len, 0);

                c.ImGui_Spacing();
                var epn: [16]u8 = undefined;
                c.ImGui_Text(std.fmt.bufPrintZ(&epn, "{s}:", .{i18n.tr("endpoint")}) catch "");
                c.ImGui_SameLine();
                _ = c.ImGui_InputText("##endpoint", &self.settings_endpoint_buf, self.settings_endpoint_buf.len, 0);

                c.ImGui_Spacing();
                var kan: [16]u8 = undefined;
                c.ImGui_Text(std.fmt.bufPrintZ(&kan, "{s}:", .{i18n.tr("api_key")}) catch "");
                c.ImGui_SameLine();
                // Toggle visibility button
                var eye_buf: [8]u8 = undefined;
                const eye_label = std.fmt.bufPrintZ(&eye_buf, "{s}", .{if (self.settings_apikey_visible) "Hide" else "Show"}) catch "Show";
                theme.pushColor(c.ImGuiCol_Button, theme.CT.surface());
                theme.pushColor(c.ImGuiCol_ButtonHovered, theme.CT.surface_hover());
                if (c.ImGui_SmallButton(eye_label)) {
                    self.settings_apikey_visible = !self.settings_apikey_visible;
                }
                c.ImGui_PopStyleColor();
                c.ImGui_PopStyleColor();
                c.ImGui_SameLine();
                _ = c.ImGui_InputTextWithHintEx("##apikey", "sk-...", &self.settings_apikey_buf, self.settings_apikey_buf.len, if (self.settings_apikey_visible) 0 else c.ImGuiInputTextFlags_Password, null, null);

                c.ImGui_Spacing();
                var mln: [24]u8 = undefined;
                c.ImGui_Text(std.fmt.bufPrintZ(&mln, "{s}:", .{i18n.tr("models")}) catch "");
                for (active_key.models.items, 0..) |*model, mi| {
                    const is_active_model = mi == cf.active_model_idx;
                    theme.pushColor(c.ImGuiCol_Text, if (is_active_model) theme.CT.accent() else theme.CT.text_primary());
                    var mb: [128]u8 = undefined;
                    const mlabel = std.fmt.bufPrintZ(&mb, "{s}", .{model.name}) catch "";
                    c.ImGui_Text(mlabel);
                    c.ImGui_PopStyleColor();
                    c.ImGui_SameLine();
                    var smb: [32]u8 = undefined;
                    const smlabel = std.fmt.bufPrintZ(&smb, "##selm{d}", .{mi}) catch "";
                    if (c.ImGui_SmallButton(smlabel)) {
                        cf.active_model_idx = mi;
                        // Load selected model name into edit buffer
                        const mname = model.name;
                        const mlen = @min(mname.len, self.settings_model_buf.len - 1);
                        @memcpy(self.settings_model_buf[0..mlen], mname[0..mlen]);
                        self.settings_model_buf[mlen] = 0;
                    }
                    c.ImGui_SameLine();
                    var dmb: [32]u8 = undefined;
                    const dmlabel = std.fmt.bufPrintZ(&dmb, "##delm{d}", .{mi}) catch "";
                    if (c.ImGui_SmallButton(dmlabel)) {
                        model.deinit(cf.allocator);
                        _ = active_key.models.orderedRemove(mi);
                        if (cf.active_model_idx >= active_key.models.items.len) {
                            cf.active_model_idx = if (active_key.models.items.len > 0) active_key.models.items.len - 1 else 0;
                        }
                        // Persist deletion immediately
                        cf.saveToFile(self.io) catch {};
                        // Rebuild AI client if active model changed
                        if (self.ai) |*a| a.deinit();
                        self.ai = null;
                        if (cf.getActiveKey()) |k| {
                            if (k.api_key.len > 0) {
                                const api_config = cf.getApiConfig();
                                self.ai = ai_client.DeepSeekClient.initWithConfig(self.allocator, self.io, k.api_key, api_config.endpoint, api_config.model, api_config.timeout_ms, cf.api_max_tokens) catch null;
                            }
                        }
                        status_bar.setAIStatus(if (self.ai != null) .ready else .disconnected);
                        break;
                    }
                }

                c.ImGui_Spacing();
                if (c.ImGui_Button(i18n.tr("add_model"))) {
                    var new_model = config.ModelEntry{};
                    new_model.name = self.allocator.dupe(u8, "New Model") catch "";
                    new_model.model_id = self.allocator.dupe(u8, "New Model") catch "";
                    new_model.owned_name = true;
                    new_model.owned_model_id = true;
                    active_key.models.append(cf.allocator, new_model) catch {};
                }

                // Edit selected model — one field only
                if (cf.active_model_idx < active_key.models.items.len) {
                    c.ImGui_Spacing();
                    var emn: [32]u8 = undefined;
                    c.ImGui_Text(std.fmt.bufPrintZ(&emn, "{s}:", .{i18n.tr("model_name")}) catch "");
                    c.ImGui_SameLine();
                    _ = c.ImGui_InputText("##modelname", &self.settings_model_buf, self.settings_model_buf.len, 0);

                    c.ImGui_Spacing();
                    if (c.ImGui_Button(i18n.tr("save_edit"))) {
                    var m = &active_key.models.items[cf.active_model_idx];
                    const new_name_len = std.mem.indexOfScalar(u8, &self.settings_model_buf, 0) orelse 0;
                    if (new_name_len > 0) {
                        if (m.owned_name) cf.allocator.free(m.name);
                        m.name = self.allocator.dupe(u8, self.settings_model_buf[0..new_name_len]) catch m.name;
                        m.owned_name = true;
                        if (m.owned_model_id) cf.allocator.free(m.model_id);
                        m.model_id = self.allocator.dupe(u8, self.settings_model_buf[0..new_name_len]) catch m.model_id;
                        m.owned_model_id = true;
                    }
                    }
                }
            }
        }

        c.ImGui_Spacing();
        c.ImGui_Separator();
        c.ImGui_Spacing();

        if (c.ImGui_Button(i18n.tr("save"))) {
            std.log.info("Settings save clicked", .{});
            if (self.cfg) |*cf| {
                std.log.info("Save: active_key_idx={}, total_keys={}", .{ cf.active_key_idx, cf.keys.items.len });
                if (cf.active_key_idx < cf.keys.items.len) {
                    var key = &cf.keys.items[cf.active_key_idx];
                    std.log.info("Save: old key[{}] name={s}, api_key={s}", .{ cf.active_key_idx, key.name, key.api_key });
                    if (key.owned_name) cf.allocator.free(key.name);
                    const name_len = std.mem.indexOfScalar(u8, &self.settings_api_key_buf, 0) orelse 0;
                    std.log.info("Save: buffer name_len={}, buf={s}", .{ name_len, self.settings_api_key_buf[0..name_len] });
                    key.name = self.allocator.dupe(u8, self.settings_api_key_buf[0..name_len]) catch key.name;
                    key.owned_name = true;
                    if (key.owned_endpoint) cf.allocator.free(key.endpoint);
                    const ep_len = std.mem.indexOfScalar(u8, &self.settings_endpoint_buf, 0) orelse 0;
                    key.endpoint = self.allocator.dupe(u8, self.settings_endpoint_buf[0..ep_len]) catch key.endpoint;
                    key.owned_endpoint = true;
                    if (key.owned_api_key) {
                        @memset(@constCast(key.api_key), 0);
                        cf.allocator.free(key.api_key);
                    }
                    const key_len = std.mem.indexOfScalar(u8, &self.settings_apikey_buf, 0) orelse 0;
                    key.api_key = self.allocator.dupe(u8, self.settings_apikey_buf[0..key_len]) catch "";
                    key.owned_api_key = true;
                }
                cf.saveToFile(self.io) catch {};
                // Reinitialize AI client with new config
                if (self.ai) |*a| a.deinit();
                self.ai = null;
                if (self.cfg) |cf2| {
                    if (cf2.getActiveKey()) |k| {
                        if (k.api_key.len > 0) {
                            const api_config = cf2.getApiConfig();
                            self.ai = ai_client.DeepSeekClient.initWithConfig(self.allocator, self.io, k.api_key, api_config.endpoint, api_config.model, api_config.timeout_ms, cf2.api_max_tokens) catch null;
                        }
                    }
                }
                status_bar.setAIStatus(if (self.ai != null) .ready else .disconnected);
            }
            self.show_settings = false;
        }
        c.ImGui_SameLine();
        if (c.ImGui_Button(i18n.tr("test_conn"))) {
            if (self.cfg) |cf| {
                // Read from input buffers (what user is currently editing), not saved config
                const ep_len = std.mem.indexOfScalar(u8, &self.settings_endpoint_buf, 0) orelse 0;
                const key_len = std.mem.indexOfScalar(u8, &self.settings_apikey_buf, 0) orelse 0;
                const model_len = std.mem.indexOfScalar(u8, &self.settings_model_buf, 0) orelse 0;
                // Fall back to saved config if buffers are empty
                const saved_key = cf.getActiveKey();
                const ep = if (ep_len > 0) self.settings_endpoint_buf[0..ep_len] else if (saved_key) |k| k.endpoint else "";
                const key = if (key_len > 0) self.settings_apikey_buf[0..key_len] else if (saved_key) |k| k.api_key else "";
                const model_id = if (model_len > 0) self.settings_model_buf[0..model_len] else blk: {
                    const m = cf.getActiveModel();
                    break :blk if (m) |mm| mm.model_id else "";
                };
                if (key.len == 0) {
                    status_bar.setMessage("No API Key");
                } else {
                    if (self.test_thread) |t| {
                        t.join();
                        self.test_thread = null;
                    }
                    self.test_done.store(false, .release);
                    self.test_result = false;
                    self.test_thread = std.Thread.spawn(.{}, testConnection, .{ self.allocator, self.io, key, ep, model_id, &self.test_done, &self.test_result }) catch null;
                    status_bar.setMessage("Testing...");
                }
            }
        }
        c.ImGui_SameLine();
        if (c.ImGui_Button(i18n.tr("cancel"))) {
            self.show_settings = false;
        }

        c.ImGui_End();
    }
};
