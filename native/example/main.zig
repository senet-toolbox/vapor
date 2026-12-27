const std = @import("std");
const Vapor = @import("vapor");
const macos = @import("vapor-macos");
const app = @import("app.zig");

pub const std_options: std.Options = .{ .logFn = Vapor.lib.log };

pub fn main() !void {
    try macos.run(.{ .title = "Vapor", .width = 820, .height = 520, .init = app.init });
}
