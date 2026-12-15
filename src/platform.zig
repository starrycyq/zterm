const std = @import("std");

/// Win32 platform utilities (folder picker, etc.)
pub const win32 = struct {
    // IFileDialog (Vista+) is more reliable than SHBrowseForFolderW
    const CLSID_FileOpenDialog = std.os.windows.GUID.parse("{DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7}");
    const IID_IFileOpenDialog = std.os.windows.GUID.parse("{D57C7288-D4AD-4768-BE02-9D969532D960}");

    const FOS_PICKFOLDERS: u32 = 0x00000020;
    const FOS_FORCEFILESYSTEM: u32 = 0x00000040;

    const HRESULT = i32;
    const S_OK: HRESULT = 0;

    const IFileOpenDialog = extern struct {
        vtable: *const IFileOpenDialogVTable,
    };

    const IFileOpenDialogVTable = extern struct {
        // IUnknown
        QueryInterface: *const anyopaque,
        AddRef: *const anyopaque,
        Release: *const fn (*IFileOpenDialog) callconv(.c) u32,
        // IModalWindow
        Show: *const fn (*IFileOpenDialog, ?*anyopaque) callconv(.c) HRESULT,
        // IFileDialog
        SetFileTypes: *const anyopaque,
        SetFileTypeIndex: *const anyopaque,
        GetFileTypeIndex: *const anyopaque,
        Advise: *const anyopaque,
        Unadvise: *const anyopaque,
        SetOptions: *const fn (*IFileOpenDialog, u32) callconv(.c) HRESULT,
        GetOptions: *const anyopaque,
        SetDefaultFolder: *const anyopaque,
        SetFolder: *const anyopaque,
        GetFolder: *const anyopaque,
        GetCurrentSelection: *const anyopaque,
        SetFileName: *const anyopaque,
        GetFileName: *const anyopaque,
        SetTitle: *const fn (*IFileOpenDialog, [*:0]const u16) callconv(.c) HRESULT,
        SetOkButtonLabel: *const anyopaque,
        SetFileNameLabel: *const anyopaque,
        GetResult: *const fn (*IFileOpenDialog, *?*IShellItem) callconv(.c) HRESULT,
        AddPlace: *const anyopaque,
        SetDefaultExtension: *const anyopaque,
        Close: *const anyopaque,
        SetClientGuid: *const anyopaque,
        ClearClientData: *const anyopaque,
        SetFilter: *const anyopaque,
        GetResults: *const anyopaque,
        GetSelectedItems: *const anyopaque,
    };

    const IShellItem = extern struct {
        vtable: *const IShellItemVTable,
    };

    const IShellItemVTable = extern struct {
        QueryInterface: *const anyopaque,
        AddRef: *const anyopaque,
        Release: *const fn (*IShellItem) callconv(.c) u32,
        BindToHandler: *const anyopaque,
        GetParent: *const anyopaque,
        GetDisplayName: *const fn (*IShellItem, u32, *?[*:0]u16) callconv(.c) HRESULT,
        GetAttributes: *const anyopaque,
        Compare: *const anyopaque,
    };

    const SIGDN_DESKTOPABSOLUTEPARSING: u32 = 0x80028000;

    extern "ole32" fn CoInitializeEx(reserved: ?*anyopaque, dwCoInit: u32) callconv(.c) HRESULT;
    extern "ole32" fn CoUninitialize() callconv(.c) void;
    extern "shell32" fn SHCreateItemFromParsingName(pszPath: [*:0]const u16, pbc: ?*anyopaque, riid: ?*const anyopaque, ppv: *?*anyopaque) callconv(.c) HRESULT;
    extern "ole32" fn CoTaskMemFree(ptr: ?*anyopaque) callconv(.c) void;

    const COINIT_APARTMENTTHREADED: u32 = 0x2;

    const CLSCTX_INPROC_SERVER: u32 = 0x1;

    /// Open a native folder picker dialog using IFileDialog (Vista+).
    /// Returns allocated UTF-8 path or null.
    pub fn pickFolder(allocator: std.mem.Allocator) ?[]const u8 {
        _ = CoInitializeEx(null, COINIT_APARTMENTTHREADED);
        defer CoUninitialize();

        var dialog: ?*IFileOpenDialog = null;
        const hr = CoCreateInstance(
            &CLSID_FileOpenDialog,
            null,
            CLSCTX_INPROC_SERVER,
            &IID_IFileOpenDialog,
            @ptrCast(&dialog),
        );
        if (hr != S_OK or dialog == null) return null;
        defer _ = dialog.?.vtable.Release(dialog.?);

        // Set options: pick folders only
        const options = FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM;
        if (dialog.?.vtable.SetOptions(dialog.?, options) != S_OK) return null;

        // Set title
        const title_u16 = std.unicode.utf8ToUtf16LeStringLiteral("Select Project Folder");
        _ = dialog.?.vtable.SetTitle(dialog.?, @ptrCast(title_u16.ptr));

        // Show dialog
        if (dialog.?.vtable.Show(dialog.?, null) != S_OK) return null;

        // Get result
        var item: ?*IShellItem = null;
        if (dialog.?.vtable.GetResult(dialog.?, &item) != S_OK) return null;
        defer _ = item.?.vtable.Release(item.?);

        // Get display name (path)
        var display_name: ?[*:0]u16 = null;
        if (item.?.vtable.GetDisplayName(item.?, SIGDN_DESKTOPABSOLUTEPARSING, &display_name) != S_OK) return null;
        defer CoTaskMemFree(@ptrCast(display_name));

        // Convert to UTF-8
        // Find length of UTF-16 string
        var len: usize = 0;
        while (display_name.?[len] != 0) : (len += 1) {}

        const path_u8 = std.unicode.utf16LeToUtf8Alloc(allocator, display_name.?[0..len :0]) catch return null;
        return path_u8;
    }

    // CoCreateInstance from ole32
    extern "ole32" fn CoCreateInstance(
        rclsid: *const std.os.windows.GUID,
        punkOuter: ?*anyopaque,
        dwClsCtx: u32,
        riid: *const std.os.windows.GUID,
        ppv: *?*anyopaque,
    ) callconv(.c) HRESULT;
};
