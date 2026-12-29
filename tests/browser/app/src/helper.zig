//! A program to put in the Mac app; CI runs it from there.
const std = @import("std");

pub fn main() void {
    std.debug.print("helped\n", .{});
}
