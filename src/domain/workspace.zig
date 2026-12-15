const std = @import("std");
const Language = @import("language.zig").Language;

/// 文件信息结构
pub const FileInfo = struct {
    path: []const u8, // 文件路径
    name: []const u8, // 文件名
    extension: []const u8, // 扩展名
    language: Language, // 文件语言
    size: u64, // 文件大小
    modified_time: i64, // 修改时间

    /// 创建文件信息
    pub fn init(
        allocator: std.mem.Allocator,
        path: []const u8,
        name: []const u8,
        size: u64,
        modified_time: i64,
    ) !FileInfo {
        const ext = std.fs.path.extension(name);
        return FileInfo{
            .path = try allocator.dupe(u8, path),
            .name = try allocator.dupe(u8, name),
            .extension = try allocator.dupe(u8, ext),
            .language = Language.fromExtension(ext),
            .size = size,
            .modified_time = modified_time,
        };
    }

    /// 释放文件信息
    pub fn deinit(self: *FileInfo, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
        allocator.free(self.name);
        allocator.free(self.extension);
    }

    /// 检查是否是代码文件
    pub fn isCodeFile(self: FileInfo) bool {
        return self.language != .Unknown and self.language != .Markdown;
    }

    /// 获取文件类型描述
    pub fn getTypeDescription(self: FileInfo) []const u8 {
        return switch (self.language) {
            .Python => "Python",
            .Zig => "Zig",
            .JavaScript => "JavaScript",
            .TypeScript => "TypeScript",
            .Go => "Go",
            .Rust => "Rust",
            .Markdown => "Markdown",
            .Unknown => "其他",
        };
    }
};

/// 目录信息结构
pub const DirectoryInfo = struct {
    path: []const u8, // 目录路径
    name: []const u8, // 目录名
    file_count: u32, // 文件数量
    subdir_count: u32, // 子目录数量

    /// 创建目录信息
    pub fn init(allocator: std.mem.Allocator, path: []const u8, name: []const u8) !DirectoryInfo {
        return DirectoryInfo{
            .path = try allocator.dupe(u8, path),
            .name = try allocator.dupe(u8, name),
            .file_count = 0,
            .subdir_count = 0,
        };
    }

    /// 释放目录信息
    pub fn deinit(self: *DirectoryInfo, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
        allocator.free(self.name);
    }
};

/// 工作区配置
pub const WorkspaceConfig = struct {
    name: []const u8, // 工作区名称
    root_path: []const u8, // 根路径
    max_file_size: u64, // 最大文件大小（字节）
    exclude_patterns: [][]const u8, // 排除模式
    include_hidden: bool, // 是否包含隐藏文件

    /// 创建默认配置
    pub fn default(allocator: std.mem.Allocator, name: []const u8, root_path: []const u8) !WorkspaceConfig {
        var config = WorkspaceConfig{
            .name = try allocator.dupe(u8, name),
            .root_path = try allocator.dupe(u8, root_path),
            .max_file_size = 10 * 1024 * 1024, // 10MB
            .exclude_patterns = try allocator.alloc([]const u8, 5),
            .include_hidden = false,
        };

        // 默认排除模式
        config.exclude_patterns[0] = try allocator.dupe(u8, ".git");
        config.exclude_patterns[1] = try allocator.dupe(u8, "node_modules");
        config.exclude_patterns[2] = try allocator.dupe(u8, ".zig-cache");
        config.exclude_patterns[3] = try allocator.dupe(u8, "zig-out");
        config.exclude_patterns[4] = try allocator.dupe(u8, "target"); // Rust构建目录

        return config;
    }

    /// 释放配置
    pub fn deinit(self: *WorkspaceConfig, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
        allocator.free(self.root_path);
        for (self.exclude_patterns) |pattern| {
            allocator.free(pattern);
        }
        allocator.free(self.exclude_patterns);
    }

    /// 检查路径是否应该被排除
    pub fn isExcluded(self: WorkspaceConfig, path: []const u8) bool {
        for (self.exclude_patterns) |pattern| {
            if (std.mem.indexOf(u8, path, pattern) != null) {
                return true;
            }
        }
        return false;
    }
};

/// 工作区结构
pub const Workspace = struct {
    allocator: std.mem.Allocator,
    config: WorkspaceConfig, // 工作区配置
    files: std.ArrayList(FileInfo), // 文件列表
    directories: std.ArrayList(DirectoryInfo), // 目录列表
    total_size: u64, // 总大小
    last_scan_time: i64, // 最后扫描时间

    /// 创建工作区
    pub fn init(allocator: std.mem.Allocator, config: WorkspaceConfig) Workspace {
        return Workspace{
            .allocator = allocator,
            .config = config,
            .files = std.ArrayList(FileInfo).empty,
            .directories = std.ArrayList(DirectoryInfo).empty,
            .total_size = 0,
            .last_scan_time = 0,
        };
    }

    /// 释放工作区
    pub fn deinit(self: *Workspace, allocator: std.mem.Allocator) void {
        for (self.files.items) |*file| {
            file.deinit(allocator);
        }
        self.files.deinit(allocator);

        for (self.directories.items) |*dir| {
            dir.deinit(allocator);
        }
        self.directories.deinit(allocator);

        self.config.deinit(allocator);
    }

    /// 添加文件
    pub fn addFile(self: *Workspace, file_info: FileInfo) !void {
        try self.files.append(self.allocator, file_info);
        self.total_size += file_info.size;
    }

    /// 添加目录
    pub fn addDirectory(self: *Workspace, dir_info: DirectoryInfo) !void {
        try self.directories.append(self.allocator, dir_info);
    }

    /// 获取代码文件数量
    pub fn getCodeFileCount(self: Workspace) usize {
        var count: usize = 0;
        for (self.files.items) |file| {
            if (file.isCodeFile()) {
                count += 1;
            }
        }
        return count;
    }

    /// 按语言获取文件
    pub fn getFilesByLanguage(self: Workspace, allocator: std.mem.Allocator, language: Language) ![]FileInfo {
        var list = std.ArrayList(FileInfo).empty;
        errdefer list.deinit(allocator);

        for (self.files.items) |file| {
            if (file.language == language) {
                try list.append(allocator, file);
            }
        }

        return list.toOwnedSlice(allocator);
    }

    /// 获取工作区统计信息
    pub fn getStatistics(self: Workspace) WorkspaceStatistics {
        var stats = WorkspaceStatistics{};
        stats.total_files = self.files.items.len;
        stats.total_directories = self.directories.items.len;
        stats.total_size = self.total_size;

        for (self.files.items) |file| {
            switch (file.language) {
                .Python => stats.python_files += 1,
                .Zig => stats.zig_files += 1,
                .JavaScript => stats.javascript_files += 1,
                .TypeScript => stats.typescript_files += 1,
                .Go => stats.go_files += 1,
                .Rust => stats.rust_files += 1,
                .Markdown => stats.markdown_files += 1,
                .C, .Cpp, .Java, .HTML, .CSS, .JSON, .PlainText => stats.other_files += 1,
                .Unknown => stats.other_files += 1,
            }
        }

        return stats;
    }

    /// 打印工作区信息
    pub fn print(self: Workspace) void {
        std.debug.print("\n========================================\n", .{});
        std.debug.print("📁 工作区: {s}\n", .{self.config.name});
        std.debug.print("========================================\n", .{});
        std.debug.print("根路径: {s}\n", .{self.config.root_path});
        std.debug.print("文件总数: {d}\n", .{self.files.items.len});
        std.debug.print("目录总数: {d}\n", .{self.directories.items.len});
        std.debug.print("代码文件: {d}\n", .{self.getCodeFileCount()});
        std.debug.print("总大小: {d} bytes\n", .{self.total_size});

        const stats = self.getStatistics();
        std.debug.print("\n📊 文件统计:\n", .{});
        if (stats.python_files > 0) std.debug.print("  Python: {d}\n", .{stats.python_files});
        if (stats.zig_files > 0) std.debug.print("  Zig: {d}\n", .{stats.zig_files});
        if (stats.javascript_files > 0) std.debug.print("  JavaScript: {d}\n", .{stats.javascript_files});
        if (stats.typescript_files > 0) std.debug.print("  TypeScript: {d}\n", .{stats.typescript_files});
        if (stats.go_files > 0) std.debug.print("  Go: {d}\n", .{stats.go_files});
        if (stats.rust_files > 0) std.debug.print("  Rust: {d}\n", .{stats.rust_files});
        if (stats.markdown_files > 0) std.debug.print("  Markdown: {d}\n", .{stats.markdown_files});

        std.debug.print("========================================\n", .{});
    }
};

/// 工作区统计信息
pub const WorkspaceStatistics = struct {
    total_files: usize = 0,
    total_directories: usize = 0,
    total_size: u64 = 0,
    python_files: usize = 0,
    zig_files: usize = 0,
    javascript_files: usize = 0,
    typescript_files: usize = 0,
    go_files: usize = 0,
    rust_files: usize = 0,
    markdown_files: usize = 0,
    other_files: usize = 0,
};
