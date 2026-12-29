//! Transitions and animations in the window, by a clock the test moves.

const std = @import("std");
const Vapor = @import("vapor");
const macos = @import("vapor-macos");

const ui = macos.testing;
const lib = Vapor.lib;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const near = std.testing.expectApproxEqAbs;

const Page = struct {
    var wide = false;
    var open = false;
    var other = false;
    var swapped = false;
    var dragged: lib.Element = .{};

    fn page() void {
        Vapor.Row().id("row").children({
            Vapor.Box().id("bar").width(.px(if (wide) 200 else 100)).height(.px(40)).background(.hex("#0000ff"))
                .transition(.{ .properties = &.{.width}, .duration = 100, .timing = .linear }).end();
            Vapor.Box().id("next").width(.px(40)).height(.px(40)).background(.hex("#00ff00")).end();
        });
        Vapor.Box().id("hovered").width(.px(100)).height(.px(40)).background(.hex("#000000")).hover(.{ .background = .hex("#ffffff") })
            .transition(.{ .duration = 100, .timing = .linear }).end();
        Vapor.Box().id("plain").width(.px(100)).height(.px(40)).background(.hex("#000000")).hover(.{ .background = .hex("#ffffff") }).end();
        Vapor.Box().ref(&dragged).id("dragged").width(.px(40)).height(.px(40)).background(.hex("#ff0000"))
            .transition(.{ .properties = &.{.transform}, .duration = 100, .timing = .linear }).end();
        if (open) {
            Vapor.Box().id("panel").animationEnter("panel-in").animationExit("panel-out")
                .pos(.{ .type = .fixed, .top = .px(0), .right = .px(0) }).width(.px(100)).height(.px(100)).background(.hex("#ff0000")).children({
                Vapor.Text("Inside").id("inside").animationEnter("panel-in").animationExit("panel-out").end();
            });
        }
        if (swapped) {
            Vapor.Text("Other").id("swap").end();
        } else {
            Vapor.Box().id("swap").animationExit("panel-out").width(.px(40)).height(.px(40)).background(.hex("#ff0000")).end();
        }
        if (other) Vapor.Box().id("beating").animation("beat").width(.px(40)).height(.px(40)).background(.hex("#ff0000")).end();
    }

    fn init() void {
        Vapor.init(.{});
        Vapor.Animation.new();
        Vapor.Animation.init("panel-in").prop(.opacity, 0, 1).propUnit(.right, -100, 0, .px).duration(100).build();
        Vapor.Animation.init("panel-out").prop(.opacity, 1, 0).propUnit(.right, 0, -100, .px).duration(100).build();
        Vapor.Animation.init("beat").at(0).set(.scale, 1).at(50).set(.scale, 2).at(100).set(.scale, 1).duration(100).infinite().build();
        wide = false;
        open = false;
        other = false;
        swapped = false;
        dragged = .{};
        Vapor.Page(.{ .route = "/" }, page, null);
    }

    fn show(what: *bool, value: bool) !void {
        what.* = value;
        Vapor.cycle();
        try ui.settle();
    }
};

fn start() !void {
    try macos.start(.{ .width = 600, .height = 400, .init = Page.init });
}

fn colorIn(element: []const u8) !Vapor.Types.Rgba {
    const box = try ui.frame(element);
    return ui.colorAt(box.x + 5, box.y + 5);
}

test "without a clock everything is at its end at once" {
    try start();
    defer macos.stop();
    try Page.show(&Page.wide, true);
    try expectEqual(200, (try ui.frame("bar")).w);
    try Page.show(&Page.open, true);
    try expectEqual(500, (try ui.frame("panel")).x);
    try Page.show(&Page.open, false);
    try expect(!ui.isMoving());
}

test "a width grows, and the neighbours move along" {
    try start();
    defer macos.stop();
    ui.play();
    try Page.show(&Page.wide, true);
    try expectEqual(100, (try ui.frame("bar")).w);
    try ui.advance(25);
    try near(@as(f64, 125), (try ui.frame("bar")).w, 0.01);
    try near(@as(f64, 125), (try ui.frame("next")).x - (try ui.frame("bar")).x, 0.01);
    // A render on the way starts nothing over.
    try Page.show(&Page.wide, true);
    try ui.advance(50);
    try near(@as(f64, 175), (try ui.frame("bar")).w, 0.01);
    // Back takes the 75 ms it took so far.
    try Page.show(&Page.wide, false);
    try ui.advance(37.5);
    try near(@as(f64, 137.5), (try ui.frame("bar")).w, 0.1);
    try ui.advance(38);
    try expectEqual(100, (try ui.frame("bar")).w);
    try expect(!ui.isMoving());
}

test "a hover fades in and out" {
    try start();
    defer macos.stop();
    ui.play();
    try ui.moveMouse("hovered", .{ 5, 5 });
    try expectEqual(0, (try colorIn("hovered")).r);
    try ui.advance(50);
    // The picture has the screen's colours, so halfway is not quite 128.
    const half = (try colorIn("hovered")).r;
    try expect(half > 100 and half < 160);
    try ui.advance(60);
    try expectEqual(255, (try colorIn("hovered")).r);
    try expect(!ui.isMoving());
    // Without a transition it is there at once.
    try ui.moveMouse("plain", .{ 5, 5 });
    try expectEqual(255, (try colorIn("plain")).r);
    try expect(ui.isMoving());
    try ui.advance(200);
    try expectEqual(0, (try colorIn("hovered")).r);
}

test "an element moves to where the app puts it, or jumps there" {
    try start();
    defer macos.stop();
    ui.play();
    const from = (try ui.frame("dragged")).x;
    _ = Page.dragged.translate3d(.{ .x = 100, .y = 0 });
    try ui.settle();
    try ui.advance(50);
    try near(from + 50, (try ui.frame("dragged")).x, 0.1);
    try ui.advance(60);
    try near(from + 100, (try ui.frame("dragged")).x, 0.1);
    Page.dragged.mutateStyleString("transition", "none");
    _ = Page.dragged.translate3d(.{ .x = 10, .y = 0 });
    try ui.settle();
    try near(from + 10, (try ui.frame("dragged")).x, 0.1);
}

test "a panel slides in, and out once it is gone" {
    try start();
    defer macos.stop();
    ui.play();
    try Page.show(&Page.open, true);
    try expectEqual(600, (try ui.frame("panel")).x);
    try ui.advance(50);
    try expectEqual(550, (try ui.frame("panel")).x);
    const half = try ui.colorAt(560, 90);
    try expect(half.a > 0.4 and half.a < 0.6);
    try ui.advance(60);
    try expectEqual(500, (try ui.frame("panel")).x);
    try expect(!ui.isMoving());

    try Page.show(&Page.open, false);
    try expect(!ui.exists("panel"));
    try expect(!ui.exists("inside"));
    // Its picture, with what was in it.
    try expect((try ui.colorAt(510, 90)).a > 0.9);
    try ui.advance(50);
    try expectEqual(0, (try ui.colorAt(510, 90)).a);
    const leaving = try ui.colorAt(560, 90);
    try expect(leaving.r > 200 and leaving.a > 0.4 and leaving.a < 0.6);
    // Opened again before it is gone.
    try Page.show(&Page.open, true);
    try ui.advance(200);
    try expectEqual(500, (try ui.frame("panel")).x);
    try expect(!ui.isMoving());
    try expect((try ui.colorAt(510, 90)).a > 0.9);
}

test "an element that becomes another kind" {
    try start();
    defer macos.stop();
    ui.play();
    try Page.show(&Page.swapped, true);
    try ui.advance(50);
    try expect(ui.exists("swap"));
    try ui.advance(100);
    try expect(!ui.isMoving());
    try Page.show(&Page.swapped, false);
    try ui.advance(10);
    try expectEqual(40, (try ui.frame("swap")).w);
}

test "an animation without an end" {
    try start();
    defer macos.stop();
    ui.play();
    try Page.show(&Page.other, true);
    try ui.advance(1025);
    try near(@as(f64, 60), (try ui.frame("beating")).w, 0.1);
    try ui.advance(25);
    try near(@as(f64, 80), (try ui.frame("beating")).w, 0.1);
    try expect(ui.isMoving());
    try Page.show(&Page.other, false);
    try expect(!ui.isMoving());
}

test "with Reduce motion on, colours fade and nothing moves" {
    try start();
    defer macos.stop();
    ui.playCalmly();
    try Page.show(&Page.wide, true);
    try expectEqual(200, (try ui.frame("bar")).w);
    try Page.show(&Page.other, true);
    try expect(!ui.isMoving());
    try ui.moveMouse("hovered", .{ 5, 5 });
    try ui.advance(50);
    const half = (try colorIn("hovered")).r;
    try expect(half > 100 and half < 160);
    try ui.advance(60);
    // It fades in where it is.
    try Page.show(&Page.open, true);
    try ui.advance(50);
    try expectEqual(500, (try ui.frame("panel")).x);
    const panel = try ui.colorAt(510, 90);
    try expect(panel.a > 0.4 and panel.a < 0.6);
}
