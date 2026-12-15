//! Font Awesome 6 Free Solid icon glyphs
//! Codepoints for use with ImGui text rendering
//! Usage: c.ImGui_Text(icons.folder); or with format: c.ImGui_Text(icons.fa("folder"));
const c = @import("../c.zig").c;

/// Icon glyphs as null-terminated UTF-8 strings for ImGui
pub const folder = "\xef\x81\xbb"; // fa-folder \uf07b
pub const folder_open = "\xef\x81\xbc"; // fa-folder-open \uf07c
pub const file = "\xef\x85\x9b"; // fa-file \uf15b
pub const file_code = "\xef\x87\x89"; // fa-file-code \uf1c9
pub const file_image = "\xef\x87\x85"; // fa-file-image \uf1c5
pub const file_pdf = "\xef\x87\x81"; // fa-file-pdf \uf1c1
pub const file_text = "\xef\x85\x9c"; // fa-file-alt \uf15c
pub const file_archive = "\xef\x87\x86"; // fa-file-archive (zip) \uf1c6
pub const file_video = "\xef\x87\x88"; // fa-file-video \uf1c8
pub const file_audio = "\xef\x87\x87"; // fa-file-audio \uf1c7

pub const search = "\xef\x80\x82"; // fa-search \uf002
pub const home = "\xef\x80\x95"; // fa-home \uf015
pub const cog = "\xef\x80\x93"; // fa-cog \uf013
pub const cogs = "\xef\x82\x85"; // fa-cogs \uf085
pub const wrench = "\xef\x82\xad"; // fa-wrench \uf0ad
pub const play = "\xef\x81\x8b"; // fa-play \uf04b
pub const stop = "\xef\x81\x8d"; // fa-stop \uf04d
pub const pause = "\xef\x81\x8c"; // fa-pause \uf04c
pub const forward = "\xef\x81\x8e"; // fa-forward \uf04e
pub const backward = "\xef\x81\x8a"; // fa-backward \uf04a
pub const sync = "\xef\x80\xa1"; // fa-sync \uf021
pub const redo = "\xef\x80\x9e"; // fa-redo \uf01e
pub const undo = "\xef\x83\xa2"; // fa-undo \uf0e2

pub const check = "\xef\x80\x8c"; // fa-check \uf00c
pub const times = "\xef\x80\x8d"; // fa-times \uf00d
pub const plus = "\xef\x81\xa7"; // fa-plus \uf067
pub const minus = "\xef\x81\xa8"; // fa-minus \uf068
pub const trash = "\xef\x8b\xad"; // fa-trash-alt \uf2ed
pub const edit = "\xef\x81\x84"; // fa-edit \uf044
pub const save = "\xef\x83\x87"; // fa-save \uf0c7
pub const copy = "\xef\x83\x85"; // fa-copy \uf0c5
pub const paste = "\xef\x83\xaa"; // fa-paste \uf0ea
pub const cut = "\xef\x83\x84"; // fa-cut \uf0c4
pub const download = "\xef\x80\x99"; // fa-download \uf019
pub const upload = "\xef\x82\x93"; // fa-upload \uf093

pub const chevron_right = "\xef\x81\x94"; // fa-chevron-right \uf054
pub const chevron_left = "\xef\x81\x93"; // fa-chevron-left \uf053
pub const chevron_down = "\xef\x81\xb8"; // fa-chevron-down \uf078
pub const chevron_up = "\xef\x81\xb7"; // fa-chevron-up \uf077
pub const caret_right = "\xef\x83\x9a"; // fa-caret-right \uf0da
pub const caret_left = "\xef\x83\x99"; // fa-caret-left \uf0d9
pub const caret_down = "\xef\x83\x97"; // fa-caret-down \uf0d7
pub const caret_up = "\xef\x83\x98"; // fa-caret-up \uf0d8

pub const bars = "\xef\x83\x89"; // fa-bars \uf0c9 (hamburger menu)
pub const ellipsis_h = "\xef\x85\x81"; // fa-ellipsis-h \uf141
pub const ellipsis_v = "\xef\x85\x82"; // fa-ellipsis-v \uf142
pub const filter = "\xef\x82\xb0"; // fa-filter \uf0b0

pub const comment = "\xef\x81\xb5"; // fa-comment \uf075
pub const comments = "\xef\x82\x86"; // fa-comments \uf086
pub const envelope = "\xef\x83\xa0"; // fa-envelope \uf0e0
pub const user = "\xef\x80\x87"; // fa-user \uf007
pub const users = "\xef\x83\x80"; // fa-users \uf0c0
pub const star = "\xef\x80\x85"; // fa-star \uf005
pub const heart = "\xef\x80\x84"; // fa-heart \uf004
pub const bell = "\xef\x83\xb3"; // fa-bell \uf0f3
pub const bookmark = "\xef\x80\xae"; // fa-bookmark \uf02e
pub const tag = "\xef\x80\xab"; // fa-tag \uf02b
pub const tags = "\xef\x80\xac"; // fa-tags \uf02c
pub const link = "\xef\x83\x81"; // fa-link \uf0c1
pub const external_link = "\xef\x82\x8e"; // fa-external-link-alt \uf08e

pub const info_circle = "\xef\x81\x9a"; // fa-info-circle \uf05a
pub const warning = "\xef\x81\xb1"; // fa-exclamation-triangle \uf071
pub const exclamation_circle = "\xef\x81\xaa"; // fa-exclamation-circle \uf06a
pub const question_circle = "\xef\x81\x99"; // fa-question-circle \uf059
pub const check_circle = "\xef\x81\x98"; // fa-check-circle \uf058
pub const times_circle = "\xef\x81\x97"; // fa-times-circle \uf057
pub const ban = "\xef\x81\x9e"; // fa-ban \uf05e
pub const lock = "\xef\x80\xa3"; // fa-lock \uf023
pub const unlock = "\xef\x82\x9c"; // fa-unlock \uf09c
pub const shield = "\xef\x84\xb2"; // fa-shield-alt \uf132

pub const code = "\xef\x84\xa1"; // fa-code \uf121
pub const terminal = "\xef\x84\xa0"; // fa-terminal \uf120
pub const bug = "\xef\x86\x88"; // fa-bug \uf188
pub const flask = "\xef\x83\x83"; // fa-flask \uf0c3
pub const database = "\xef\x87\x80"; // fa-database \uf1c0
pub const server = "\xef\x88\xb3"; // fa-server \uf233
pub const cloud = "\xef\x83\x82"; // fa-cloud \uf0c2
pub const globe = "\xef\x82\xac"; // fa-globe \uf0ac
pub const bolt = "\xef\x83\xa7"; // fa-bolt \uf0e7
pub const lightbulb = "\xef\x83\xab"; // fa-lightbulb \uf0eb
pub const key = "\xef\x82\x84"; // fa-key \uf084
pub const keyboard = "\xef\x84\x9c"; // fa-keyboard \uf11c
pub const mouse = "\xef\xa3\x8c"; // fa-mouse \uf8cc
pub const desktop = "\xef\x84\x88"; // fa-desktop \uf108
pub const laptop = "\xef\x84\x89"; // fa-laptop \uf109
pub const mobile = "\xef\x84\x8b"; // fa-mobile \uf10b
pub const tablet = "\xef\x84\x8a"; // fa-tablet \uf10a
pub const plug = "\xef\x87\xa6"; // fa-plug \uf1e6
pub const power_off = "\xef\x80\x91"; // fa-power-off \uf011
pub const wifi = "\xef\x87\xab"; // fa-wifi \uf1eb

pub const image = "\xef\x80\xbe"; // fa-image \uf03e
pub const film = "\xef\x80\x88"; // fa-film \uf008
pub const music = "\xef\x80\x81"; // fa-music \uf001
pub const microphone = "\xef\x84\xb0"; // fa-microphone \uf130
pub const camera = "\xef\x80\xb0"; // fa-camera \uf030
pub const video = "\xef\x80\xbd"; // fa-video \uf03d

// NOTE: Font Awesome brand icons (python, js, html5, github, etc.) live in a
// SEPARATE "brands" font file that we do not load. Referencing their codepoints
// against fa-solid-900.ttf renders a missing glyph ("?"). To stay safe, we map
// every former brand constant to a solid glyph that exists, so any accidental
// use still renders a sensible icon instead of "?".
pub const python = "\xef\x87\x89"; // fa-file-code \uf1c9 (solid stand-in)
pub const rust = "\xef\x87\x89"; // fa-file-code \uf1c9 (solid stand-in)
pub const js = "\xef\x87\x89"; // fa-file-code \uf1c9 (solid stand-in)
pub const html5 = "\xef\x85\x9b"; // fa-file \uf15b (solid stand-in)
pub const css3 = "\xef\x85\x9b"; // fa-file \uf15b (solid stand-in)
pub const github = "\xef\x84\xa6"; // fa-link \uf0c1 (solid stand-in for github)
pub const git = "\xef\x87\x89"; // fa-file-code \uf1c9 (solid stand-in)
pub const docker = "\xef\x87\x86"; // fa-file-archive \uf1c6 (solid stand-in)
pub const linux = "\xef\x84\x88"; // fa-desktop \uf108 (solid stand-in)

/// Helper: returns an icon glyph as a null-terminated string
pub fn fa(icon: []const u8) ?[*:0]const u8 {
    if (std.mem.eql(u8, icon, "folder")) return @ptrCast(folder.ptr);
    if (std.mem.eql(u8, icon, "folder_open")) return @ptrCast(folder_open.ptr);
    if (std.mem.eql(u8, icon, "file")) return @ptrCast(file.ptr);
    if (std.mem.eql(u8, icon, "file_code")) return @ptrCast(file_code.ptr);
    if (std.mem.eql(u8, icon, "file_image")) return @ptrCast(file_image.ptr);
    if (std.mem.eql(u8, icon, "file_pdf")) return @ptrCast(file_pdf.ptr);
    if (std.mem.eql(u8, icon, "file_text")) return @ptrCast(file_text.ptr);
    if (std.mem.eql(u8, icon, "search")) return @ptrCast(search.ptr);
    if (std.mem.eql(u8, icon, "home")) return @ptrCast(home.ptr);
    if (std.mem.eql(u8, icon, "cog")) return @ptrCast(cog.ptr);
    if (std.mem.eql(u8, icon, "play")) return @ptrCast(play.ptr);
    if (std.mem.eql(u8, icon, "stop")) return @ptrCast(stop.ptr);
    if (std.mem.eql(u8, icon, "check")) return @ptrCast(check.ptr);
    if (std.mem.eql(u8, icon, "times")) return @ptrCast(times.ptr);
    if (std.mem.eql(u8, icon, "plus")) return @ptrCast(plus.ptr);
    if (std.mem.eql(u8, icon, "trash")) return @ptrCast(trash.ptr);
    if (std.mem.eql(u8, icon, "edit")) return @ptrCast(edit.ptr);
    if (std.mem.eql(u8, icon, "save")) return @ptrCast(save.ptr);
    if (std.mem.eql(u8, icon, "download")) return @ptrCast(download.ptr);
    if (std.mem.eql(u8, icon, "chevron_right")) return @ptrCast(chevron_right.ptr);
    if (std.mem.eql(u8, icon, "chevron_down")) return @ptrCast(chevron_down.ptr);
    if (std.mem.eql(u8, icon, "chevron_left")) return @ptrCast(chevron_left.ptr);
    if (std.mem.eql(u8, icon, "comment")) return @ptrCast(comment.ptr);
    if (std.mem.eql(u8, icon, "user")) return @ptrCast(user.ptr);
    if (std.mem.eql(u8, icon, "star")) return @ptrCast(star.ptr);
    if (std.mem.eql(u8, icon, "info_circle")) return @ptrCast(info_circle.ptr);
    if (std.mem.eql(u8, icon, "warning")) return @ptrCast(warning.ptr);
    if (std.mem.eql(u8, icon, "code")) return @ptrCast(code.ptr);
    if (std.mem.eql(u8, icon, "terminal")) return @ptrCast(terminal.ptr);
    if (std.mem.eql(u8, icon, "bug")) return @ptrCast(bug.ptr);
    if (std.mem.eql(u8, icon, "cogs")) return @ptrCast(cogs.ptr);
    if (std.mem.eql(u8, icon, "bars")) return @ptrCast(bars.ptr);
    if (std.mem.eql(u8, icon, "database")) return @ptrCast(database.ptr);
    if (std.mem.eql(u8, icon, "lock")) return @ptrCast(lock.ptr);
    if (std.mem.eql(u8, icon, "globe")) return @ptrCast(globe.ptr);
    return null;
}

const std = @import("std");