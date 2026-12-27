//! `main` of an app built with `addMacApp` in vapor's build.zig: opens a
//! window and shows the pages that the app's own `init` registers, the same
//! function the JS runtime calls in a browser.

const std = @import("std");
const app = @import("app");
const macos = @import("vapor-macos");
const options = @import("options");

pub const std_options: std.Options = if (@hasDecl(app, "std_options")) app.std_options else .{};

/// The app's `init` is exported, so it has the C calling convention.
fn init() void {
    app.init();
}

pub fn main() !void {
    try macos.run(.{
        .title = options.title,
        .width = options.width,
        .height = options.height,
        .init = init,
    });
}
