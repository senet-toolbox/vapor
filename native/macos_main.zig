//! `main` of an app built with `addMacApp` in vapor's build.zig: opens a
//! window and shows the pages that the app's own `init` registers, the same
//! function the JS runtime calls in a browser.

const std = @import("std");
const app = @import("app");
const macos = @import("vapor-macos");
const options = @import("options");
const assets = @import("assets");
const Theme = @import("theme");

pub const std_options: std.Options = if (@hasDecl(app, "std_options")) app.std_options else .{};

/// The app's `init` is exported, so it has the C calling convention.
fn init() void {
    app.init();
}

/// As the JS runtime does, so the app's own idea of the theme fits.
fn themeRestored(name: []const u8) void {
    if (!@hasDecl(Theme, "setTheme") or !@hasDecl(Theme, "Mode")) return;
    if (std.meta.stringToEnum(Theme.Mode, name)) |mode| Theme.setTheme(mode);
}

const files = blk: {
    var out: [assets.file_paths.len]macos.File = undefined;
    for (&out, assets.file_paths, assets.file_data) |*file, path, data| file.* = .{ .path = path, .data = data };
    break :blk out;
};

pub fn main() !void {
    try macos.run(.{
        .title = options.title,
        .width = options.width,
        .height = options.height,
        .init = init,
        .base_url = options.base_url,
        .fonts = &assets.fonts,
        .font_family = options.font_family,
        .icon_css = assets.icon_css,
        .files = &files,
        .themeRestored = themeRestored,
    });
}
