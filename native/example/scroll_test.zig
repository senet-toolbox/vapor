//! What the mouse wheel and a swipe on the trackpad move.

const std = @import("std");
const Vapor = @import("vapor");
const macos = @import("vapor-macos");

const ui = macos.testing;
const expectEqual = std.testing.expectEqual;

const Page = struct {
    var outer: Vapor.lib.Element = .{};
    var inner: Vapor.lib.Element = .{};
    var inner_height: f32 = 0;

    /// 500 of content in a box of 200, with a box in it that shows
    /// `inner_height` of its 300.
    fn page() void {
        Vapor.Stack().ref(&outer).id("outer").layout(.top_left).width(.px(300)).height(.px(200)).scroll(.scrollY()).children({
            Vapor.Box().ref(&inner).id("inner").width(.px(200)).height(.px(inner_height)).shrink(false).scroll(.scrollY()).children({
                Vapor.Box().id("content").width(.px(200)).height(.px(300)).shrink(false).end();
            });
            Vapor.Box().id("rest").width(.px(200)).height(.px(500 - inner_height)).shrink(false).end();
        });
    }

    fn init() void {
        Vapor.init(.{});
        Vapor.Page(.{ .route = "/" }, page, null);
    }
};

fn start(inner_height: f32) !void {
    Page.outer = .{};
    Page.inner = .{};
    Page.inner_height = inner_height;
    try macos.start(.{ .width = 600, .height = 400, .init = Page.init });
}

fn expectScrolled(inner: f32, outer: f32) !void {
    try expectEqual(inner, Page.inner.scrollTop());
    try expectEqual(outer, Page.outer.scrollTop());
}

test "the wheel over a box with nothing to scroll moves the one around it" {
    try start(300);
    defer macos.stop();
    try ui.scroll("content", 50, 0);
    try expectScrolled(0, 50);
    try ui.scroll("rest", 50, 0);
    try expectScrolled(0, 100);
    try ui.scroll("content", -30, 0);
    try expectScrolled(0, 70);
}

test "a box scrolls before the one around it, which goes on where it ends" {
    try start(100);
    defer macos.stop();
    try ui.scroll("content", 150, 0);
    try expectScrolled(150, 0);
    try ui.scroll("content", 60, 0);
    try expectScrolled(200, 0);
    try ui.scroll("content", 60, 0);
    try expectScrolled(200, 60);
    // Back up it has room again.
    try ui.scroll("content", -50, 0);
    try expectScrolled(150, 60);
}

test "a swipe stays with the box it began on" {
    try start(100);
    defer macos.stop();
    try ui.scroll("content", 200, 1);
    try ui.scroll("content", 60, 2);
    try ui.scroll("content", 0, 4);
    try std.testing.expect(Page.inner.scrollTop() >= 200);
    try expectEqual(0, Page.outer.scrollTop());
}
