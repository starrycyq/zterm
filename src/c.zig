const std = @import("std");

pub const c = @cImport({
    @cInclude("GLFW/glfw3.h");
    @cInclude("GL/gl.h");
    @cInclude("stb_image.h");
    @cInclude("dcimgui.h");
    @cInclude("texture_helper.h");
    @cInclude("dcimgui_impl_glfw.h");
    @cInclude("dcimgui_impl_opengl3.h");
});
