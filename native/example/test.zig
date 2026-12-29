//! The AppKit host, driven through real views and events in a window that is
//! never shown. Set VAPOR_SNAPSHOTS to a directory to look at the pages.

const std = @import("std");
const Vapor = @import("vapor");
const macos = @import("vapor-macos");
const app = @import("app.zig");

const ui = macos.testing;
const expect = std.testing.expect;
const expectText = struct {
    fn f(id: []const u8, text: []const u8) !void {
        try std.testing.expectEqualStrings(text, try ui.text(id));
    }
}.f;

fn open() !void {
    try macos.start(.{ .width = 820, .height = 520, .init = app.init });
}

fn snapshot(comptime name: []const u8) !void {
    const directory = std.c.getenv("VAPOR_SNAPSHOTS") orelse return;
    var buffer: [1024]u8 = undefined;
    try ui.snapshot(try std.fmt.bufPrint(&buffer, "{s}/" ++ name ++ ".png", .{std.mem.span(directory)}));
}

test "clicks reach buttons, and the page follows" {
    try open();
    defer macos.stop();
    try expectText("count", "0");
    try snapshot("counter");
    try ui.click("plus");
    try ui.click("plus");
    try expect(!ui.exists("plenty"));
    try ui.click("plus");
    try expectText("count", "3");
    try expectText("plenty", "That is plenty.");
    try ui.click("minus");
    try expectText("count", "2");
    try expect(!ui.exists("plenty"));
}

test "boxes are where CSS would put them" {
    try open();
    defer macos.stop();
    const sidebar = try ui.frame("sidebar");
    try std.testing.expectEqual(180, sidebar.w);
    try std.testing.expectEqual(520, sidebar.h);
    const page = try ui.frame("page");
    try std.testing.expectEqual(180, page.x);
    try std.testing.expectEqual(640, page.w);
    // 20 of padding and 1 of border around buttons of 44, with 16 between.
    const counter = try ui.frame("counter");
    try std.testing.expectEqual(44 + 16 + 80 + 16 + 44 + 42, counter.w);
    try std.testing.expectEqual(48 + 42, counter.h);
    const plus = try ui.frame("plus");
    try std.testing.expectEqual(counter.x + counter.w - 21 - 44, plus.x);
    // The theme button is pushed down by a box that grows.
    const theme = try ui.frame("theme");
    try std.testing.expectEqual(520 - 16, theme.y + theme.h);
}

test "text wraps to the window" {
    try open();
    defer macos.stop();
    const wide = try ui.frame("about");
    try expect(wide.w <= 420);
    try ui.resize(460, 520);
    const narrow = try ui.frame("about");
    try expect(narrow.w <= 460 - 180 - 64);
    try expect(narrow.h > wide.h);
    try snapshot("narrow");
}

test "links change the page" {
    try open();
    defer macos.stop();
    try ui.click("nav-list");
    try std.testing.expectEqualStrings("/list", ui.path());
    try expectText("title", "List");
    try expect(!ui.exists("counter"));
    try ui.click("nav-counter");
    try std.testing.expectEqualStrings("/", ui.path());
    try expect(ui.exists("counter"));
}

test "typing, adding with the button and with Enter, removing" {
    try open();
    defer macos.stop();
    try ui.click("nav-list");
    try snapshot("empty");
    try ui.enter("draft", "First");
    try std.testing.expectEqualStrings("First", app.draft);
    try expectText("draft", "First");
    try ui.click("add");
    try expectText("item-text-0", "First");
    try expectText("draft", "");

    const line = "A line longer than the 256 bytes an event's text used to be cut to. ";
    const long = line ++ line ++ line ++ line ++ line;
    try ui.enter("draft", long);
    try ui.pressEnter("draft");
    // Shown without the space at the end, as in CSS.
    const shown = std.mem.trimEnd(u8, long, " ");
    try expectText("item-text-1", shown);
    try snapshot("list");
    // The long text ends early to leave the button its width.
    const text = try ui.frame("item-text-1");
    const button = try ui.frame("remove-1");
    try expect(text.x + text.w <= button.x);
    try std.testing.expectEqual((try ui.frame("remove-0")).w, button.w);
    try ui.click("remove-0");
    try expectText("item-text-0", shown);
    try expect(!ui.exists("item-1"));
}

test "a long list scrolls inside its box" {
    try open();
    defer macos.stop();
    try ui.click("nav-list");
    for (0..30) |i| {
        var buffer: [16]u8 = undefined;
        try ui.enter("draft", try std.fmt.bufPrint(&buffer, "Item {d}", .{i}));
        try ui.click("add");
    }
    const list = try ui.frame("items");
    try std.testing.expectEqual(520 - 32, list.y + list.h);
    const last = try ui.frame("item-29");
    try expect(last.y > 520);
    try expect(last.h > 30);
    try snapshot("scrolled");
}

test "the theme switches" {
    try open();
    defer macos.stop();
    try std.testing.expectEqualStrings("light", Vapor.lib.Native.currentTheme().?.name);
    try ui.click("theme");
    try std.testing.expectEqualStrings("dark", Vapor.lib.Native.currentTheme().?.name);
    try ui.setHovered("nav-list", true);
    try snapshot("dark");
}

test {
    _ = @import("motion_test.zig");
    _ = @import("scroll_test.zig");
    _ = @import("services_test.zig");
    _ = @import("text_area_test.zig");
}
