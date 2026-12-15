const std = @import("std");
const Workspace = @import("../domain/workspace.zig").Workspace;
const WorkspaceConfig = @import("../domain/workspace.zig").WorkspaceConfig;
const FileInfo = @import("../domain/workspace.zig").FileInfo;
const DirectoryInfo = @import("../domain/workspace.zig").DirectoryInfo;

/// 工作区管理器错误
pub const WorkspaceError = error{
    PathNotFound,
    PathNotAccessible,
    FileTooLarge,
    ScanFailed,
    WorkspaceNotFound,
    OutOfMemory,
};

/// 工作区管理器
/// 负责管理工作区的创建、扫描和文件操作
pub const WorkspaceManager = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    current_workspace: ?Workspace,

    /// 初始化工作区管理器
    pub fn init(allocator: std.mem.Allocator, io: std.Io) WorkspaceManager {
        return WorkspaceManager{
            .allocator = allocator,
            .io = io,
            .current_workspace = null,
        };
    }

    /// 释放工作区管理器
    pub fn deinit(self: *WorkspaceManager) void {
        if (self.current_workspace) |*workspace| {
            workspace.deinit(self.allocator);
        }
    }

    /// 创建工作区
    pub fn createWorkspace(
        self: *WorkspaceManager,
        name: []const u8,
        root_path: []const u8,
    ) WorkspaceError!void {
        // 检查路径是否存在
        std.Io.Dir.cwd().access(self.io, root_path, .{}) catch {
            return WorkspaceError.PathNotFound;
        };

        // 释放旧工作区
        if (self.current_workspace) |*workspace| {
            workspace.deinit(self.allocator);
        }

        // 创建新配置
        const config = try WorkspaceConfig.default(self.allocator, name, root_path);

        // 创建新工作区
        var workspace = Workspace.init(self.allocator, config);

        // 扫描目录
        try self.scanDirectory(&workspace, root_path, 0);

        workspace.last_scan_time = std.Io.Clock.now(.awake, self.io).toMilliseconds();
        self.current_workspace = workspace;
    }

    /// 扫描目录（带深度限制）
    fn scanDirectory(self: *WorkspaceManager, workspace: *Workspace, path: []const u8, depth: u32) WorkspaceError!void {
        if (depth > 16) return; // max recursion depth to prevent stack overflow
        var dir = std.Io.Dir.cwd().openDir(self.io, path, .{ .iterate = true }) catch {
            return WorkspaceError.PathNotAccessible;
        };
        defer dir.close(self.io);

        var iter = dir.iterate();
        while (iter.next(self.io) catch {
            return WorkspaceError.ScanFailed;
        }) |entry| {
            const full_path = std.fs.path.join(self.allocator, &.{ path, entry.name }) catch continue;
            defer self.allocator.free(full_path);

            // 检查是否应该排除
            if (workspace.config.isExcluded(full_path)) {
                continue;
            }

            // 检查是否是隐藏文件
            if (!workspace.config.include_hidden and entry.name[0] == '.') {
                continue;
            }

            switch (entry.kind) {
                .file => {
                    // 获取文件信息
                    const stat = dir.statFile(self.io, entry.name, .{}) catch continue;

                    // 检查文件大小
                    if (stat.size > workspace.config.max_file_size) {
                        continue;
                    }

                    const file_info = FileInfo.init(
                        self.allocator,
                        full_path,
                        entry.name,
                        stat.size,
                        @intCast(stat.mtime.toMilliseconds()),
                    ) catch continue;

                    workspace.addFile(file_info) catch continue;
                },
                .directory => {
                    const dir_info = DirectoryInfo.init(
                        self.allocator,
                        full_path,
                        entry.name,
                    ) catch continue;

                    workspace.addDirectory(dir_info) catch continue;

                    // 递归扫描子目录
                    self.scanDirectory(workspace, full_path, depth + 1) catch continue;
                },
                else => {},
            }
        }
    }

    /// 获取当前工作区
    pub fn getCurrentWorkspace(self: WorkspaceManager) ?Workspace {
        return self.current_workspace;
    }

    /// 检查是否有工作区
    pub fn hasWorkspace(self: WorkspaceManager) bool {
        return self.current_workspace != null;
    }

    /// 刷新工作区（重新扫描）
    pub fn refreshWorkspace(self: *WorkspaceManager) WorkspaceError!void {
        if (self.current_workspace) |*workspace| {
            const config = workspace.config;
            const root_path = try self.allocator.dupe(u8, config.root_path);
            defer self.allocator.free(root_path);
            const name = try self.allocator.dupe(u8, config.name);
            defer self.allocator.free(name);

            // 释放旧工作区
            workspace.deinit(self.allocator);
            self.current_workspace = null;

            // 重新创建
            try self.createWorkspace(name, root_path);
        } else {
            return WorkspaceError.WorkspaceNotFound;
        }
    }

    /// 读取文件内容
    pub fn readFile(
        self: WorkspaceManager,
        relative_path: []const u8,
    ) WorkspaceError![]const u8 {
        if (self.current_workspace) |workspace| {
            const full_path = std.fs.path.join(self.allocator, &.{ workspace.config.root_path, relative_path }) catch {
                return WorkspaceError.PathNotFound;
            };
            defer self.allocator.free(full_path);

            const file = std.Io.Dir.cwd().openFile(self.io, full_path, .{}) catch {
                return WorkspaceError.PathNotFound;
            };
            defer file.close(self.io);

            const stat = file.stat(self.io) catch {
                return WorkspaceError.PathNotAccessible;
            };

            if (stat.size > workspace.config.max_file_size) {
                return WorkspaceError.FileTooLarge;
            }

            const content = self.allocator.alloc(u8, stat.size) catch {
                return WorkspaceError.PathNotAccessible;
            };

            var offset: usize = 0;
            while (offset < stat.size) {
                const n = file.readStreaming(self.io, &[_][]u8{content[offset..]}) catch {
                    self.allocator.free(content);
                    return WorkspaceError.PathNotAccessible;
                };
                if (n == 0) break;
                offset += n;
            }

            return content;
        } else {
            return WorkspaceError.WorkspaceNotFound;
        }
    }

    /// 写入文件内容
    pub fn writeFile(
        self: WorkspaceManager,
        relative_path: []const u8,
        content: []const u8,
    ) WorkspaceError!void {
        if (self.current_workspace) |workspace| {
            const full_path = std.fs.path.join(self.allocator, &.{ workspace.config.root_path, relative_path }) catch {
                return WorkspaceError.PathNotFound;
            };
            defer self.allocator.free(full_path);

            // 确保目录存在
            if (std.fs.path.dirname(full_path)) |dir_path| {
                std.Io.Dir.cwd().createDirPath(self.io, dir_path) catch |err| std.log.warn("Failed to create directory '{s}': {}", .{ dir_path, err });
            }

            const file = std.Io.Dir.cwd().createFile(self.io, full_path, .{}) catch {
                return WorkspaceError.PathNotAccessible;
            };
            defer file.close(self.io);

            file.writeStreamingAll(self.io, content) catch {
                return WorkspaceError.PathNotAccessible;
            };
        } else {
            return WorkspaceError.WorkspaceNotFound;
        }
    }

    /// 检查文件是否存在
    pub fn fileExists(self: WorkspaceManager, relative_path: []const u8) bool {
        if (self.current_workspace) |workspace| {
            const full_path = std.fs.path.join(self.allocator, &.{ workspace.config.root_path, relative_path }) catch {
                return false;
            };
            defer self.allocator.free(full_path);

            std.Io.Dir.cwd().access(self.io, full_path, .{}) catch {
                return false;
            };
            return true;
        }
        return false;
    }

    /// 获取工作区摘要（用于AI上下文）
    pub fn getWorkspaceSummary(self: WorkspaceManager, allocator: std.mem.Allocator) WorkspaceError![]const u8 {
        if (self.current_workspace) |workspace| {
            const stats = workspace.getStatistics();

            return std.fmt.allocPrint(
                allocator,
                "工作区: {s}\n" ++
                    "路径: {s}\n" ++
                    "文件总数: {d}\n" ++
                    "代码文件: {d}\n" ++
                    "Python: {d}, Zig: {d}, JS/TS: {d}, Go: {d}, Rust: {d}\n",
                .{
                    workspace.config.name,
                    workspace.config.root_path,
                    stats.total_files,
                    workspace.getCodeFileCount(),
                    stats.python_files,
                    stats.zig_files,
                    stats.javascript_files + stats.typescript_files,
                    stats.go_files,
                    stats.rust_files,
                },
            ) catch {
                return WorkspaceError.PathNotAccessible;
            };
        } else {
            return WorkspaceError.WorkspaceNotFound;
        }
    }

    /// 打印当前工作区信息
    pub fn printCurrentWorkspace(self: WorkspaceManager) void {
        if (self.current_workspace) |workspace| {
            workspace.print();
        } else {
            std.debug.print("没有活动的工作区\n", .{});
        }
    }
};
