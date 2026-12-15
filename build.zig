const std = @import("std");

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const target = b.standardTargetOptions(.{});
    const is_windows = target.result.os.tag == .windows;

    const glfw_include = "deps/GLFW/glfw-3.4.bin.WIN64/include";
    const imgui_include = "deps/cimgui";

    const imgui_sources = [_][]const u8{
        "deps/cimgui/imgui.cpp",
        "deps/cimgui/imgui_draw.cpp",
        "deps/cimgui/imgui_widgets.cpp",
        "deps/cimgui/imgui_tables.cpp",
        "deps/cimgui/imgui_demo.cpp",
        "deps/cimgui/dcimgui.cpp",
        "deps/cimgui/cimgui_internal.cpp",
        "deps/cimgui/backends/imgui_impl_glfw.cpp",
        "deps/cimgui/backends/dcimgui_impl_glfw.cpp",
        "deps/cimgui/backends/imgui_impl_opengl3.cpp",
        "deps/cimgui/backends/dcimgui_impl_opengl3.cpp",
    };

    // Build cimgui as a static library using Zig's native C++ compilation.
    // NOTE: cimgui is forced to ReleaseFast even in Debug builds. ImGui's C++
    // code contains float->int casts (e.g. ImFloor) that are technically UB for
    // out-of-range floats; Zig's Debug C++ compilation inserts safety checks
    // that panic on them, crashing the app on certain font metrics. ReleaseFast
    // disables those checks so ImGui behaves as it does under a normal C++ compiler.
    const cimgui_mod = b.createModule(.{
        .target = target,
        .optimize = .ReleaseFast,
        .link_libcpp = true,
    });
    for (imgui_sources) |src| {
        cimgui_mod.addCSourceFile(.{
            .file = b.path(src),
            .flags = &.{"-std=c++17"},
            .language = .cpp,
        });
    }
    cimgui_mod.addIncludePath(b.path(glfw_include));
    cimgui_mod.addIncludePath(b.path(imgui_include));
    cimgui_mod.addIncludePath(b.path("deps/cimgui/backends"));

    const cimgui_lib = b.addLibrary(.{
        .name = "cimgui",
        .root_module = cimgui_mod,
        .linkage = .static,
    });

    // === Main executable ===
    {
        const mod = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        });
        const exe = b.addExecutable(.{ .name = "zterm", .root_module = mod });
        if (is_windows) exe.subsystem = .Windows;
        addSystemLibs(mod, target);
        mod.linkLibrary(cimgui_lib);

        // stb_image implementation (single C file)
        mod.addCSourceFile(.{
            .file = b.path("deps/stb_image.c"),
            .flags = &.{},
        });
        // Texture helper for ImTextureRef (inline function wrapper)
        mod.addCSourceFile(.{
            .file = b.path("deps/texture_helper.c"),
            .flags = &.{},
        });

        // Embed the application icon + version info into the exe via a Windows
        // resource file. zig rc compiles zterm.rc → .res, which the linker
        // merges into the final PE. The first ICON resource (ID 1) becomes the
        // exe's icon shown in Explorer / taskbar.
        if (is_windows) {
            mod.addWin32ResourceFile(.{
                .file = b.path("zterm.rc"),
                .flags = &.{"/c65001"}, // UTF-8 codepage
            });
        }

        b.installArtifact(exe);

        // Install glfw3.dll next to the executable so it runs regardless of CWD.
        // Without this, a clean build leaves zig-out/bin without the DLL and the
        // process fails to start with "glfw3.dll not found".
        if (is_windows) {
            b.installFile("deps/GLFW/glfw-3.4.bin.WIN64/lib-mingw-w64/glfw3.dll", "bin/glfw3.dll");
        }

        const run_cmd = b.addRunArtifact(exe);
        run_cmd.step.dependOn(b.getInstallStep());
        const run_step = b.step("run", "Run ZTerm");
        run_step.dependOn(&run_cmd.step);
    }

    // === Unit tests ===
    {
        const mod = b.createModule(.{
            .root_source_file = b.path("src/main_test.zig"),
            .target = target,
            .optimize = optimize,
        });
        const unit_tests = b.addTest(.{ .root_module = mod });
        addSystemLibs(mod, target);
        mod.linkLibrary(cimgui_lib);

        const run_unit_tests = b.addRunArtifact(unit_tests);
        if (is_windows) {
            const existing_path = b.graph.environ_map.get("PATH") orelse "";
            const test_path = b.fmt("deps\\GLFW\\glfw-3.4.bin.WIN64\\lib-mingw-w64;{s}", .{existing_path});
            run_unit_tests.setEnvironmentVariable("PATH", test_path);
        }
        const test_step = b.step("test", "Run unit tests");
        test_step.dependOn(&run_unit_tests.step);
    }

    // === Pipeline integration test ===
    {
        const mod = b.createModule(.{
            .root_source_file = b.path("src/pipeline_test.zig"),
            .target = target,
            .optimize = optimize,
        });
        const pipeline_test = b.addExecutable(.{ .name = "pipeline_test", .root_module = mod });
        if (is_windows) {
            mod.linkSystemLibrary("secur32", .{});
            mod.linkSystemLibrary("crypt32", .{});
        }
        mod.link_libcpp = true;

        const run_pipeline_test = b.addRunArtifact(pipeline_test);
        if (is_windows) {
            const existing_path = b.graph.environ_map.get("PATH") orelse "";
            const pipeline_path = b.fmt("deps\\GLFW\\glfw-3.4.bin.WIN64\\lib-mingw-w64;{s}", .{existing_path});
            run_pipeline_test.setEnvironmentVariable("PATH", pipeline_path);
        }
        const pipeline_step = b.step("pipeline", "Run AI pipeline integration test");
        pipeline_step.dependOn(&run_pipeline_test.step);
    }
}

fn addSystemLibs(m: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    m.addIncludePath(m.owner.path("deps"));
    m.addIncludePath(m.owner.path("deps/GLFW/glfw-3.4.bin.WIN64/include"));
    m.addIncludePath(m.owner.path("deps/cimgui"));
    m.addIncludePath(m.owner.path("deps/cimgui/backends"));
    if (target.result.os.tag == .windows) {
        m.linkSystemLibrary("opengl32", .{});
        m.linkSystemLibrary("gdi32", .{});
        m.linkSystemLibrary("user32", .{});
        m.linkSystemLibrary("shell32", .{});
        m.linkSystemLibrary("ole32", .{});
        m.linkSystemLibrary("secur32", .{});
        m.linkSystemLibrary("crypt32", .{});
        m.linkSystemLibrary("imm32", .{});
        m.addLibraryPath(m.owner.path("deps/GLFW/glfw-3.4.bin.WIN64/lib-mingw-w64"));
        m.linkSystemLibrary("glfw3", .{});
    }
}
