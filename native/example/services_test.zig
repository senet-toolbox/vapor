//! What an app uses of the browser besides the page, on a Mac: timers,
//! requests to a server, storage, the clipboard, icons and hooks.

const std = @import("std");
const Vapor = @import("vapor");
const Theme = @import("theme");
const macos = @import("vapor-macos");

const Fetch = Vapor.Fetch;
const Text = Vapor.Text;
const lib = Vapor.lib;
const ui = macos.testing;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

var answers: usize = 0;
var answer: ?Fetch.Result = null;
var fired: usize = 0;
var ticks: usize = 0;
var mounted: usize = 0;
var destroyed: usize = 0;
var show_part = true;

fn count(counter: *usize) void {
    counter.* += 1;
}

fn init() void {
    Vapor.init(.{});
    Vapor.setGlobalStyleVariables(.{ .themes = &.{
        .{ .name = "light", .theme = Theme.Light, .default = true },
        .{ .name = "dark", .theme = Theme.Dark },
    } });
    Vapor.Page(.{ .route = "/" }, page, null);
    Vapor.Page(.{ .route = "/other" }, otherPage, null);
}

fn page() void {
    Vapor.Stack().id("page").children({
        Text(fired).id("fired").end();
        Vapor.Icon(.{ .web = "bi bi-house" }).id("icon").font(20, null, null).end();
        if (answer) |result| switch (result) {
            .ok => |response| Text(response.body).id("body").end(),
            .err => |err| Text(err.message).id("error").end(),
        };
        if (show_part) Vapor.Box().id("part").onMount(count, .{&mounted}).onDestroy(count, .{&destroyed}).children({});
    });
}

fn otherPage() void {
    Text("Other").id("other").end();
}

fn open(base_url: ?[]const u8) !void {
    answers = 0;
    answer = null;
    fired = 0;
    ticks = 0;
    mounted = 0;
    destroyed = 0;
    show_part = true;
    try macos.start(.{
        .init = init,
        .base_url = base_url,
        // Any installed font does.
        .icon_css = "@font-face{font-family:\"Menlo\"}.bi-house::before{content:\"\\48\"}",
    });
}

test "a timeout runs once, and the page follows" {
    try open(null);
    defer macos.stop();
    lib.timeout("once", 10, count, .{&fired});
    // Starting the same one again replaces it.
    lib.timeout("once", 20, count, .{&fired});
    lib.timeout("cancelled", 5, count, .{&fired});
    lib.cancelTimeout("cancelled");
    lib.timeout("last", 60, count, .{&ticks});
    try ui.waitUntil(struct {
        fn done() bool {
            return ticks == 1;
        }
    }.done);
    try expectEqual(1, fired);
    try expectEqualStrings("1", try ui.text("fired"));
    try expect(lib.nowMs() >= 60);
}

test "an interval repeats until it is cancelled" {
    try open(null);
    defer macos.stop();
    lib.loopInterval("tick", 5, count, .{&ticks});
    try ui.waitUntil(struct {
        fn done() bool {
            return ticks >= 3;
        }
    }.done);
    lib.cancelTimeout("tick");
    const before = ticks;
    lib.timeout("later", 40, count, .{&fired});
    try ui.waitUntil(struct {
        fn done() bool {
            return fired == 1;
        }
    }.done);
    try expectEqual(before, ticks);
}

test "what is stored is there after a restart" {
    {
        try open(null);
        defer macos.stop();
        Vapor.store("name", "Ærø \"1\"");
        Vapor.store("size", @as(u32, 42));
        lib.toggleTheme();
    }
    try open(null);
    defer macos.stop();
    defer lib.clearPersistentStorage();
    try expectEqualStrings("Ærø \"1\"", Vapor.load([]const u8, "name").?);
    try expectEqual(42, Vapor.load(u32, "size").?);
    try expectEqual(null, Vapor.load(u32, "nothing"));
    // `run` shows the theme chosen last; a test starts with the default.
    try expectEqualStrings("light", lib.Native.currentTheme().?.name);
    try expectEqualStrings("dark", lib.Native.restoreTheme(false).?);

    lib.clearPersistentStorage();
    try expectEqual(null, Vapor.load(u32, "size"));
}

fn sizedPage() void {
    Vapor.Row().id("row").spacing(10).padding(.all(20)).layout(.x_between_center).width(.percent(100))
        .responsive(.mobile, .{ .direction = .column, .padding = .all(4), .spacing = 2 })
        .responsive(.desktop, .{ .padding = .all(40) }).children({
        Text("Phone").id("phone").showOn(.mobile).end();
        Text("Tablet").id("tablet").showOn(.tablet).end();
        Text("Desktop").id("desktop").showOn(.desktop).end();
        Text("Not on phones").id("large").hideOn(.mobile).end();
        Text(if (Vapor.isMobile()) "narrow" else "wide").id("width").end();
    });
}

test "styles for a screen size follow the window" {
    try macos.start(.{ .width = 1100, .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, sizedPage, null);
        }
    }.f });
    defer macos.stop();
    const Expected = struct { width: f64, padding: f32, shown: []const []const u8, hidden: []const []const u8 };
    for ([_]Expected{
        .{ .width = 1100, .padding = 40, .shown = &.{ "desktop", "large", "tablet" }, .hidden = &.{"phone"} },
        .{ .width = 768, .padding = 20, .shown = &.{ "tablet", "large" }, .hidden = &.{ "phone", "desktop" } },
        .{ .width = 767, .padding = 4, .shown = &.{"phone"}, .hidden = &.{ "tablet", "desktop", "large" } },
        .{ .width = 1024, .padding = 40, .shown = &.{ "desktop", "large", "tablet" }, .hidden = &.{"phone"} },
    }) |wanted| {
        try ui.resize(wanted.width, 500);
        const first = try ui.frame(wanted.shown[0]);
        try expectEqual(wanted.padding, first.y);
        for (wanted.shown) |id| try expect(ui.visible(id));
        for (wanted.hidden) |id| try expect(!ui.visible(id));
        const width = try ui.frame("width");
        if (wanted.width < 768) {
            try expectEqualStrings("narrow", try ui.text("width"));
            // A column, still centered across it: as in CSS, the alignment
            // was made for the row.
            try expectEqual(first.y + first.h + 2, width.y);
        } else {
            try expectEqualStrings("wide", try ui.text("width"));
            try expectEqual(first.y, width.y);
        }
    }
}

fn flexPage() void {
    Vapor.Row().id("cards").width(.percent(100)).wrap(.wrap).spacing(20)
        .responsive(.mobile, .{ .direction = .column, .flex_wrap = .nowrap }).children({
        for (0..3) |i| Vapor.Box().id(Vapor.fmtln("card-{d}", .{i})).width(.growFrom(240)).height(.px(10)).children({});
    });
    Vapor.Row().id("bar").width(.percent(100)).children({
        Text("SELECT").id("statement").width(.growFromContent).end();
        Vapor.Box().id("double").width(.growShare(2, 100)).children({});
        Vapor.Box().id("keeps").width(.px(300)).children({});
        Vapor.Box().id("gives").width(.px(300)).shrink(true).children({});
    });
}

test "sizes to grow from, and shrinking" {
    try macos.start(.{ .width = 800, .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, flexPage, null);
        }
    }.f });
    defer macos.stop();
    // Three of 240 fit in 800 with their gaps; each gets a third of the rest,
    // to the nearest pixels, which are a point on some screens.
    for (0..3) |i| {
        const card = try ui.frame(Vapor.fmtln("card-{d}", .{i}));
        try std.testing.expectApproxEqAbs(@as(f32, 760.0 / 3.0), card.w, 1);
        try expectEqual(0, card.y);
    }
    // What is left goes to the two that grow, twice as much to one.
    try ui.resize(1000, 500);
    const statement = try ui.frame("statement");
    const double = try ui.frame("double");
    try expect(statement.w > 100);
    try std.testing.expectApproxEqAbs(400, statement.w + double.w, 0.51);
    try expect(double.w > statement.w);
    // Too narrow: only the one that keeps its size has it.
    try ui.resize(500, 500);
    try expectEqual(300, (try ui.frame("keeps")).w);
    try expect((try ui.frame("gives")).w < 200);
    // CSS `flex` follows the direction: down a column, 240 is the height.
    try expectEqual(240, (try ui.frame("card-1")).h);
    try expectEqual(260, (try ui.frame("card-1")).y);
}

test "opacity past the ends is held to them, as in CSS" {
    try expectEqual(1, ui.opacityOf(.{ .a = 255 }));
    try expectEqual(0, ui.opacityOf(.{ .a = -1 }));
    try expectEqual(0.5, ui.opacityOf(.{ .a = 0.5 }));
}

const square = "<svg viewBox=\"0 0 10 10\" fill=\"none\" xmlns=\"http://www.w3.org/2000/svg\"><rect width=\"10\" height=\"10\"/></svg>";
const wide_mark = "<svg viewBox=\"0 0 20 10\" xmlns=\"http://www.w3.org/2000/svg\"><rect width=\"20\" height=\"10\"/></svg>";
const themed = "<svg viewBox=\"0 0 10 10\" xmlns=\"http://www.w3.org/2000/svg\"><rect width=\"10\" height=\"10\" fill=\"rgba(var(--accent))\"/></svg>";
const current = "<svg width=\"12\" height=\"6\" xmlns=\"http://www.w3.org/2000/svg\"><rect width=\"12\" height=\"6\" fill=\"currentColor\"/></svg>";

fn svgPage() void {
    Vapor.Row().children({
        for ([_][]const u8{ "red", "green", "blue", "accent" }, [_]Vapor.Types.Color{ .hex("#ff0000"), .hex("#00ff00"), .hex("#0000ff"), .palette(.accent) }) |name, color| {
            Vapor.Box().id(name).size(.squarePx(10)).background(color).children({});
        }
    });
    Vapor.Stack().id("drawings").layout(.top_left).spacing(10).children({
        Vapor.Svg(.{ .svg = square }).id("svg").size(.squarePx(30)).fill(.hex("#ff0000")).end();
        // Its box is wider than it is: it stays in proportion, in the middle.
        Vapor.Svg(.{ .svg = square }).id("letterboxed").width(.px(90)).height(.px(30)).fill(.hex("#ff0000")).end();
        Vapor.Svg(.{ .svg = themed }).id("themed").size(.squarePx(30)).end();
        Vapor.Row().id("colored").textColor(.hex("#0000ff")).children({
            Vapor.Svg(.{ .svg = current }).id("current").end();
        });
        Vapor.Graphic(.{ .src = "/assets/mark.svg" }).id("graphic").layout(.center).size(.squarePx(40)).fill(.hex("#00ff00")).end();
        Vapor.Graphic(.{ .src = "/assets/missing.svg" }).id("missing").size(.squarePx(10)).end();
        Vapor.Svg(.{ .svg = "<svg><g" }).id("broken").size(.squarePx(10)).end();
    });
}

/// The colour at a point of `element` is the one of the plain box `same_as`,
/// whatever the display makes of it.
fn expectColor(same_as: []const u8, element: []const u8, across: f32, down: f32) !void {
    const wanted = try colorIn(same_as, 0.5, 0.5);
    const got = try colorIn(element, across, down);
    errdefer std.debug.print("{s} at {d}, {d}: {any}, not {any}\n", .{ element, across, down, got, wanted });
    try std.testing.expectApproxEqAbs(1, got.a, 0.01);
    for ([3]u8{ wanted.r, wanted.g, wanted.b }, [3]u8{ got.r, got.g, got.b }) |want, is| {
        try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(want)), @as(f32, @floatFromInt(is)), 4);
    }
}

fn colorIn(element: []const u8, across: f32, down: f32) !Vapor.Types.Rgba {
    const box = try ui.frame(element);
    return ui.colorAt(box.x + box.w * across, box.y + box.h * down);
}

/// Whether anything is drawn between two heights in `element`.
fn hasInk(element: []const u8, from: f32, to: f32) !bool {
    const box = try ui.frame(element);
    var y = from + 1;
    while (y < to) : (y += 2) {
        var x: f32 = 0.5;
        while (x < box.w) : (x += 1) if ((try ui.colorAt(box.x + x, box.y + y)).a > 0) return true;
    }
    return false;
}

/// Nothing is drawn there; the window shows through.
fn expectNothing(element: []const u8, across: f32, down: f32) !void {
    try expectEqual(0, (try colorIn(element, across, down)).a);
}

test "svg takes the page's colours and sizes" {
    // Two of the drawings are missing, which is reported.
    const level = std.testing.log_level;
    std.testing.log_level = .err;
    defer std.testing.log_level = level;
    try macos.start(.{
        .files = &.{.{ .path = "/assets/mark.svg", .data = wide_mark }},
        .init = struct {
            fn f() void {
                Vapor.init(.{});
                Vapor.setGlobalStyleVariables(.{ .themes = &.{
                    .{ .name = "light", .theme = Theme.Light, .default = true },
                    .{ .name = "dark", .theme = Theme.Dark },
                } });
                Vapor.Page(.{ .route = "/" }, svgPage, null);
            }
        }.f,
    });
    defer macos.stop();
    try expectColor("red", "svg", 0.1, 0.1);
    try expectColor("red", "letterboxed", 0.5, 0.1);
    try expectNothing("letterboxed", 0.2, 0.5);
    try expectColor("accent", "themed", 0.5, 0.5);
    // With no size from the page it has its own.
    const own = try ui.frame("current");
    try expectEqual(12, own.w);
    try expectEqual(6, own.h);
    try expectColor("blue", "current", 0.5, 0.5);
    // Twice as wide as high, so half of its square box.
    try expectColor("green", "graphic", 0.1, 0.5);
    try expectNothing("graphic", 0.5, 0.15);
    try expect(ui.exists("broken"));

    lib.toggleTheme();
    try ui.settle();
    try expectColor("accent", "themed", 0.5, 0.5);
}

fn movedPage() void {
    Vapor.Box().id("box").pos(.relative).width(.px(200)).height(.px(32)).children({
        Vapor.Text("Search").id("label").pos(.{ .type = .absolute, .left = .px(12), .top = .percent(50) })
            .transform(.{ .trans_y = -50, .scale_size = 0.5, .size_type = .percent, .type = &.{ .translateY, .scale } }).end();
    });
    Vapor.Box().id("up").width(.px(40)).height(.px(20)).transform(.up(5)).children({
        Vapor.Button(count, .{&fired}).id("inside").width(.px(40)).height(.px(20)).children({});
    });
    Vapor.Box().id("next").width(.px(40)).height(.px(20)).children({});
    Vapor.Box().id("corner").width(.px(40)).height(.px(20)).transform(.scaleDecimal(2)).transformOrigin(.left).children({});
    Vapor.Box().id("grows").width(.px(40)).height(.px(20)).hover(.{ .transform = .scaleDecimal(1.5) }).children({});
}

test "transforms move and scale without the neighbours noticing" {
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, movedPage, null);
        }
    }.f });
    defer macos.stop();
    fired = 0;
    // Centered in its box, whatever its own height.
    const label = try ui.frame("label");
    try std.testing.expectApproxEqAbs(16, label.y + label.h / 2, 0.01);
    try expectEqual(12, label.h);
    try expect(label.x > 12);
    try expectEqual(27, (try ui.frame("up")).y);
    try expectEqual(27, (try ui.frame("inside")).y);
    try expectEqual(52, (try ui.frame("next")).y);
    try ui.click("inside");
    try expectEqual(1, fired);
    const corner = try ui.frame("corner");
    try expectEqual(0, corner.x);
    try expectEqual(80, corner.w);
    try expectEqual(62, corner.y);
    try ui.setHovered("grows", true);
    try expectEqual(60, (try ui.frame("grows")).w);
    try ui.setHovered("grows", false);
    try expectEqual(40, (try ui.frame("grows")).w);
}

const long_word = "a_word_without_any_place_to_break_that_is_wider_than_its_box";

const many_words = "one two three four five six seven eight nine ten eleven twelve";

fn textPage() void {
    Vapor.Stack().id("text-page").width(.px(120)).layout(.top_left).textTransform(.uppercase).children({
        Text(many_words).id("high").width(.percent(100)).height(.px(80)).lineHeight(20).maxLines(1).end();
        Text("  Straße \n  in   Århus ").id("upper").end();
        Text("as WRITTEN").id("none").textTransform(.none).end();
        Text("ÆBLE Pie").id("lower").textTransform(.lowercase).end();
        Text("don't SHOUT, æble").id("capitalize").textTransform(.capitalize).end();
        Text("one\ntwo  three").id("pre").textTransform(.none).whiteSpace(.pre).end();
        Text("one\n two  three").id("pre-line").textTransform(.none).whiteSpace(.pre_line).end();
        Text(long_word).id("sticks-out").width(.percent(100)).end();
        Text(long_word).id("breaks").width(.percent(100)).overflowWrap(.break_word).end();
        Text("a-word-with-places-to-break").id("hyphens").width(.percent(100)).end();
        Vapor.Row().id("narrow").width(.px(60)).children({
            Text(long_word).id("anywhere").overflowWrap(.anywhere).end();
        });
        Vapor.Row().id("wide").width(.px(60)).children({
            Text(long_word).id("break-word").overflowWrap(.break_word).end();
        });
        Text("Spaced").id("plain").textTransform(.none).end();
        Text("Spaced").id("spaced").textTransform(.none).letterSpacing(2).end();
        Text("Tight").id("tight").lineHeight(12).end();
        Text("Tall").id("tall").lineHeight(40).end();
        Text(many_words).id("all-lines").lineHeight(20).end();
        Text(many_words).id("two-lines").lineHeight(20).maxLines(2).end();
        Text("one\ntwo\nthree").id("two-kept").whiteSpace(.pre_wrap).lineHeight(20).maxLines(2).end();
        Text("one").id("one-of-two").lineHeight(20).maxLines(2).end();
    });
}

test "text styles" {
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, textPage, null);
        }
    }.f });
    defer macos.stop();
    // Spaces and line breaks become one space, and the case is inherited.
    try expectEqualStrings("STRASSE IN ÅRHUS", try ui.text("upper"));
    try expectEqualStrings("as WRITTEN", try ui.text("none"));
    try expectEqualStrings("æble pie", try ui.text("lower"));
    try expectEqualStrings("Don't SHOUT, Æble", try ui.text("capitalize"));
    try expectEqualStrings("one\ntwo  three", try ui.text("pre"));
    try expectEqualStrings("one\ntwo three", try ui.text("pre-line"));
    try expectEqual(48, (try ui.frame("pre")).h);

    // CSS lets a long word stick out of its box on one line unless told.
    try expectEqual(24, (try ui.frame("sticks-out")).h);
    const breaks = try ui.frame("breaks");
    try expect(breaks.h > 48);
    try expect(breaks.w <= 120);
    try expect((try ui.frame("hyphens")).h >= 48);
    // In a row, only `anywhere` lets the text be narrower than the word.
    try expectEqual(60, (try ui.frame("anywhere")).w);
    try expect((try ui.frame("break-word")).w > 300);

    const plain = try ui.frame("plain");
    const spaced = try ui.frame("spaced");
    try std.testing.expectApproxEqAbs(plain.w + 6 * 2, spaced.w, 1);
    try expectEqual(12, (try ui.frame("tight")).h);
    try expectEqual(40, (try ui.frame("tall")).h);

    try expect((try ui.frame("all-lines")).h > 40);
    try expectEqual(40, (try ui.frame("two-lines")).h);
    try expectEqual(40, (try ui.frame("two-kept")).h);
    try expectEqual(20, (try ui.frame("one-of-two")).h);
    try expect(try hasInk("high", 0, 20));
    try expect(!try hasInk("high", 20, 80));
    // The rest is still there to read out.
    try expectEqualStrings("ONE TWO THREE FOUR FIVE SIX SEVEN EIGHT NINE TEN ELEVEN TWELVE", try ui.text("two-lines"));
}

fn fontPage() void {
    Vapor.Stack().layout(.top_left).children({
        Text("body").id("body").end();
        const weights = [_]u16{ 100, 300, 400, 600, 700 };
        for (weights) |weight| Text("static").id(Vapor.fmtln("static-{d}", .{weight})).font(16, weight, null).fontFamily("Helvetica Neue").end();
        for (weights) |weight| Text("a variable font").id(Vapor.fmtln("variable-{d}", .{weight})).font(16, weight, null).fontFamily("Not Here, STIX Two Text").end();
        Text("slanted").id("slanted").font(16, 300, null).fontFamily("Helvetica Neue").fontStyle(.italic).end();
        Text("mono").id("mono").fontFamily("monospace").end();
    });
}

test "fonts by the weights of CSS" {
    try macos.start(.{ .font_family = "Avenir Next, sans-serif", .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, fontPage, null);
        }
    }.f });
    defer macos.stop();
    try expectEqualStrings("AvenirNext-Regular", try ui.fontName("body"));
    try expectEqualStrings("HelveticaNeue-UltraLight", try ui.fontName("static-100"));
    try expectEqualStrings("HelveticaNeue-Light", try ui.fontName("static-300"));
    try expectEqualStrings("HelveticaNeue", try ui.fontName("static-400"));
    // It has no 600, and not the condensed one.
    try expectEqualStrings("HelveticaNeue-Bold", try ui.fontName("static-600"));
    try expectEqualStrings("HelveticaNeue-LightItalic", try ui.fontName("slanted"));
    try expect(std.mem.indexOf(u8, try ui.fontName("mono"), "Menlo") != null);

    // One file with the weights 400 to 700.
    if (!std.mem.startsWith(u8, try ui.fontName("variable-400"), "STIX")) return error.SkipZigTest;
    const regular = (try ui.frame("variable-400")).w;
    try expectEqual(regular, (try ui.frame("variable-100")).w);
    try expect((try ui.frame("variable-600")).w > regular);
    try expect((try ui.frame("variable-700")).w > (try ui.frame("variable-600")).w);
}

const Follower = struct {
    var tip: lib.Element = .{};
    var shown = false;

    fn page() void {
        Vapor.Box().id("plot").pos(.relative).width(.px(200)).height(.px(100)).onEvent(.pointermove, follow, .{}).onEvent(.pointerleave, leave, .{}).children({
            Vapor.Box().ref(&tip).id("tip").pos(.tl(.px(0), .px(0), .absolute)).width(.px(10)).height(.px(10))
                .background(.hex("#ff0000")).opacity(if (shown) 1 else 0).end();
        });
        Vapor.Button(render, .{}).id("render").children({
            Text("Render").end();
        });
    }

    fn follow(event: *Vapor.Event) void {
        const box = tip.getBoundingClientRect().?;
        std.debug.assert(box.width == 10);
        _ = tip.translate3d(.{ .x = event.clientX() + 20, .y = event.clientY() });
        tip.mutateStyleString("opacity", "1");
        tip.mutateStyleString("visibility", "visible");
        tip.mutateStyleString("transition", "opacity 1s");
    }

    fn leave(_: *Vapor.Event) void {
        tip.mutateStyleString("opacity", "0");
        tip.mutateStyleString("visibility", "hidden");
    }

    fn render() void {
        shown = !shown;
    }

    fn isDrawn() !bool {
        return (try colorIn("tip", 0.5, 0.5)).a > 0;
    }
};

test "the app's font list" {
    const S = struct {
        fn start() void {
            Vapor.init(.{});
            Vapor.setFonts(.{
                .files = &.{
                    .{ .family = "Squares", .src = "/assets/squares.woff2" },
                    // The weights here count, not the 400 its file has.
                    .{ .family = "Squares", .src = "/assets/squares-other.woff2", .weight = 200 },
                    // A file that says it is a family of its own.
                    .{ .family = "Squares", .src = "/assets/squares-medium.woff2", .weight = 600 },
                },
                .body = "Squares, sans-serif",
                .icons = "Squares",
            });
            Vapor.Page(.{ .route = "/" }, show, null);
        }
        fn show() void {
            Vapor.Row().children({
                Text("AAAA").id("body").font(20, null, null).end();
                Text("AAAA").id("light").font(20, 100, null).end();
                Text("AAAA").id("heavy").font(20, 700, null).end();
                Vapor.Icon(.{ .letter = "\u{f425}" }).id("letter").font(20, null, .hex("#ff0000")).end();
                Vapor.Box().id("red").size(.squarePx(10)).background(.hex("#ff0000")).children({});
            });
        }
    };
    try macos.start(.{ .init = S.start, .files = &.{
        .{ .path = "/assets/squares.woff2", .data = @embedFile("squares.woff2") },
        .{ .path = "/assets/squares-other.woff2", .data = @embedFile("squares-other.woff2") },
        .{ .path = "/assets/squares-medium.woff2", .data = @embedFile("squares-medium.woff2") },
    } });
    defer macos.stop();
    // The file calls itself "Vapor Test Squares".
    try expectEqualStrings("VaporTestSquares-Regular", try ui.fontName("body"));
    try expectEqualStrings("VaporTestSquares-Other", try ui.fontName("light"));
    try expectEqualStrings("VaporTestSquares-Medium", try ui.fontName("heavy"));
    try expectEqual(80, (try ui.frame("body")).w);
    try expectEqual(20, (try ui.frame("letter")).w);
    try expectColor("red", "letter", 0.5, 0.5);
}

test "an element follows the mouse without a render" {
    Follower.shown = false;
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, Follower.page, null);
        }
    }.f });
    defer macos.stop();
    const plot = try ui.frame("plot");
    try expect(!try Follower.isDrawn());
    try ui.moveMouse("plot", .{ 30, 40 });
    try expect(try Follower.isDrawn());
    try expectEqual(plot.x * 2 + 50, (try ui.frame("tip")).x);
    try ui.moveMouse("plot", .{ 60, 10 });
    try expectEqual(plot.x * 2 + 80, (try ui.frame("tip")).x);
    try expectEqual(plot.y * 2 + 10, (try ui.frame("tip")).y);
    try ui.moveMouse("plot", null);
    try expect(!try Follower.isDrawn());

    // A render keeps it where it is, and its new opacity counts.
    try ui.click("render");
    try expect(try Follower.isDrawn());
    try expectEqual(plot.x * 2 + 80, (try ui.frame("tip")).x);
    try ui.click("render");
    try expect(!try Follower.isDrawn());
}

const Hovers = struct {
    var entered: u32 = 0;
    var left: u32 = 0;
    var hidden = false;

    fn page() void {
        Vapor.Stack().id("list").width(.px(100)).height(.px(60)).scroll(.scrollY()).layout(.top_left).children({
            for ([_][]const u8{ "first", "second", "third", "fourth" }) |name| {
                Vapor.Button(cover, .{}).id(name).width(.px(100)).height(.px(30)).shrink(false).background(.hex("#0000ff"))
                    .hover(.{ .background = .hex("#ff0000") }).onEvent(.pointerenter, enter, .{}).onEvent(.pointerleave, leave, .{}).children({
                    Text(name).end();
                });
            }
        });
        Text("Pointed at").id("text").background(.hex("#0000ff")).hover(.{ .background = .hex("#ff0000") }).end();
        if (hidden) Vapor.Box().id("cover").pos(.tl(.px(0), .px(0), .absolute)).width(.px(300)).height(.px(300)).children({});
    }

    fn enter(_: *Vapor.Event) void {
        entered += 1;
    }
    fn leave(_: *Vapor.Event) void {
        left += 1;
    }
    fn cover() void {
        hidden = true;
    }

    /// Only `wanted` looks hovered, and as many were entered as left but it.
    fn expectHovered(wanted: ?[]const u8) !void {
        for ([_][]const u8{ "first", "second", "text" }) |name| {
            errdefer std.debug.print("{s}\n", .{name});
            try expectEqual(if (wanted) |w| std.mem.eql(u8, w, name) else false, try isRed(name));
        }
        const buttons: u32 = if (wanted == null or std.mem.eql(u8, wanted.?, "text")) 0 else 1;
        try expectEqual(buttons, entered - left);
    }
};

test "only what is under the mouse is hovered" {
    Hovers.entered = 0;
    Hovers.left = 0;
    Hovers.hidden = false;
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, Hovers.page, null);
        }
    }.f });
    defer macos.stop();
    try Hovers.expectHovered(null);
    try ui.moveMouse("first", .{ 5, 5 });
    try Hovers.expectHovered("first");
    // It is on the next one at once, with nothing between them.
    try ui.moveMouse("second", .{ 5, 5 });
    try Hovers.expectHovered("second");
    try ui.moveMouse("text", .{ 2, 2 });
    try Hovers.expectHovered("text");
    try ui.moveMouse("second", .{ 5, 5 });
    try ui.moveMouse("second", null);
    try Hovers.expectHovered(null);

    // The page moves and the mouse does not.
    try ui.moveMouse("second", .{ 5, 5 });
    var fourth: lib.Element = .{ .id = "fourth" };
    fourth.scrollIntoView(.{});
    try ui.settle();
    try expectEqual(1, Hovers.entered - Hovers.left);
    try expect(try isRed("fourth"));

    try ui.click("fourth");
    try expect(Hovers.hidden);
    try expect(!try isRed("fourth"));
    try expectEqual(Hovers.entered, Hovers.left);
}

fn isRed(element: []const u8) !bool {
    const color = try colorIn(element, 0.99, 0.1);
    return color.r > 200 and color.g < 100 and color.b < 100;
}

test "copying" {
    try open(null);
    defer macos.stop();
    Vapor.Clipboard.copy("copied from a test");
    try expectEqualStrings("copied from a test", ui.copied().?);
}

test "icons are letters of the icon font" {
    try open(null);
    defer macos.stop();
    try expectEqualStrings("H", try ui.text("icon"));
    const icon = try ui.frame("icon");
    try expect(icon.w > 0 and icon.h > 0);
}

test "mount and destroy hooks run once" {
    try open(null);
    defer macos.stop();
    try expectEqual(1, mounted);
    lib.cycle();
    try ui.settle();
    try expectEqual(1, mounted);
    try expectEqual(0, destroyed);

    show_part = false;
    lib.cycle();
    try ui.settle();
    try expectEqual(1, destroyed);

    show_part = true;
    lib.cycle();
    try ui.settle();
    try expectEqual(2, mounted);
    // Leaving the page destroys it too, but not twice.
    Vapor.navigate("/other");
    try ui.settle();
    try expect(ui.exists("other"));
    try expectEqual(2, destroyed);
}

// ── Requests ────────────────────────────────────────────────────────────────

/// Answers one connection after another, with what it was asked.
const Server = struct {
    threaded: std.Io.Threaded,
    listener: std.Io.net.Server,
    thread: std.Thread,
    base_url: [64]u8 = undefined,
    stopping: std.atomic.Value(bool) = .init(false),

    fn start(self: *Server) ![]const u8 {
        self.* = .{ .threaded = .init(std.heap.smp_allocator, .{}), .listener = undefined, .thread = undefined };
        const io = self.threaded.io();
        const address: std.Io.net.IpAddress = try .parse("127.0.0.1", 0);
        self.listener = try address.listen(io, .{});
        self.thread = try .spawn(.{}, serve, .{self});
        return std.fmt.bufPrint(&self.base_url, "http://127.0.0.1:{d}", .{self.listener.socket.address.getPort()});
    }

    fn stop(self: *Server) void {
        const io = self.threaded.io();
        self.stopping.store(true, .release);
        // Wakes the thread, which waits for a connection.
        if (self.listener.socket.address.connect(io, .{ .mode = .stream })) |stream| stream.close(io) else |_| {}
        self.thread.join();
        self.listener.deinit(io);
        self.threaded.deinit();
    }

    fn serve(self: *Server) void {
        const io = self.threaded.io();
        while (true) {
            const stream = self.listener.accept(io) catch return;
            defer stream.close(io);
            if (self.stopping.load(.acquire)) return;
            respond(io, stream) catch |err| std.debug.print("test server: {t}\n", .{err});
        }
    }

    fn respond(io: std.Io, stream: std.Io.net.Stream) !void {
        var in: [8192]u8 = undefined;
        var out: [8192]u8 = undefined;
        var reader = stream.reader(io, &in);
        var writer = stream.writer(io, &out);
        var http: std.http.Server = .init(&reader.interface, &writer.interface);
        var asked = try http.receiveHead();
        const target = asked.head.target;

        var said: [4096]u8 = undefined;
        var text: std.Io.Writer = .fixed(&said);
        try text.print("{t} {s}", .{ asked.head.method, target });
        var headers = asked.iterateHeaders();
        while (headers.next()) |header| {
            for ([_][]const u8{ "content-type", "x-trace", "cookie", "origin" }) |name| {
                if (std.ascii.eqlIgnoreCase(header.name, name)) try text.print("\n{s}: {s}", .{ name, header.value });
            }
        }
        const status: std.http.Status = if (std.mem.eql(u8, target, "/missing"))
            .not_found
        else if (std.mem.eql(u8, target, "/moved")) .found else .ok;
        if (asked.head.method.requestHasBody()) {
            var body: [1024]u8 = undefined;
            const contents = try asked.readerExpectNone(&body).allocRemaining(std.heap.smp_allocator, .limited(1024));
            defer std.heap.smp_allocator.free(contents);
            try text.print("\n\n{s}", .{contents});
        }
        try asked.respond(text.buffered(), .{
            .status = status,
            .keep_alive = false,
            .extra_headers = &.{
                .{ .name = "Content-Type", .value = "text/plain" },
                .{ .name = "Set-Cookie", .value = "seen=yes" },
                .{ .name = "Location", .value = "/new" },
            },
        });
    }
};

fn take(result: Fetch.Result, counter: *usize) void {
    answer = result;
    counter.* += 1;
}

fn ask(path: []const u8, options: Fetch.Options) !Fetch.Result {
    answers = 0;
    Vapor.fetch(path, options).handle(take, .{&answers});
    try expectEqual(0, answers);
    try ui.waitUntil(struct {
        fn done() bool {
            return answers == 1;
        }
    }.done);
    return answer.?;
}

test "requests reach the server, and the page follows the answer" {
    var server: Server = undefined;
    try open(try server.start());
    defer macos.stop();
    defer server.stop();

    // Without cookies, as a run before this one may have left some.
    const got = (try ask("/things?page=2", .{ .credentials = "omit" })).ok;
    try expectEqual(200, got.status);
    try expectEqualStrings("GET /things?page=2", got.body);
    try expectEqualStrings("text/plain", got.content_type);
    try expect(std.mem.endsWith(u8, got.url, "/things?page=2"));
    try expect(!got.redirected);
    try expectEqualStrings("GET /things?page=2", try ui.text("body"));

    const posted = (try ask("/things", .{
        .method = .POST,
        .headers = .{ .content_type = "application/json" },
        .extra_headers = &.{.{ .name = "X-Trace", .value = "7" }},
        .body = "{\"n\": 1}",
        .body_type = .json,
        .credentials = "omit",
    })).ok;
    try expect(std.mem.startsWith(u8, posted.body, "POST /things\n"));
    try expect(std.mem.indexOf(u8, posted.body, "content-type: application/json") != null);
    try expect(std.mem.indexOf(u8, posted.body, "x-trace: 7") != null);
    try expect(std.mem.endsWith(u8, posted.body, "\n\n{\"n\": 1}"));
    // As from a page of the site at `base_url`, which servers check. The GET
    // above went without: a browser sends none to the page's own site.
    try expect(std.mem.indexOf(u8, posted.body, "\norigin: http://127.0.0.1:") != null);

    // A session: the cookie the server sets comes back.
    _ = try ask("/login", .{ .use_credentials = true });
    const with_cookie = (try ask("/me", .{ .use_credentials = true })).ok;
    try expect(std.mem.indexOf(u8, with_cookie.body, "cookie: seen=yes") != null);

    const moved = (try ask("/moved", .{ .credentials = "omit" })).ok;
    try expect(moved.redirected);
    try expect(std.mem.endsWith(u8, moved.url, "/new"));

    const missing = (try ask("/missing", .{ .credentials = "omit" })).err;
    try expectEqual(404, missing.code);
    try expectEqual(.http, missing.kind);
    try expectEqualStrings("Not Found", missing.message);
    try expectEqualStrings("GET /missing", missing.body);
}

test "a request without an answer ends in an error" {
    var server: Server = undefined;
    const base_url = try server.start();
    server.stop();
    try open(base_url);
    defer macos.stop();
    const refused = (try ask("/", .{})).err;
    try expectEqual(0, refused.code);
    try expectEqual(.network, refused.kind);
    try expect(refused.message.len > 0);
    try expect(ui.exists("error"));
}

test "a cancelled request is not answered, nor one of a window that closed" {
    var server: Server = undefined;
    const base_url = try server.start();
    defer server.stop();
    try open(base_url);
    {
        defer macos.stop();
        const cancelled = Vapor.fetch("/cancelled", .{});
        cancelled.handle(take, .{&answers});
        cancelled.cancel();
        lib.timeout("later", 100, count, .{&fired});
        try ui.waitUntil(struct {
            fn done() bool {
                return fired == 1;
            }
        }.done);
        try expectEqual(0, answers);
        Vapor.fetch("/late", .{}).handle(take, .{&answers});
    }
    try open(base_url);
    defer macos.stop();
    lib.timeout("later", 100, count, .{&fired});
    try ui.waitUntil(struct {
        fn done() bool {
            return fired == 1;
        }
    }.done);
    try expectEqual(0, answers);
}

fn codePage() void {
    Vapor.Code("plain").id("plain").end();
    // As the highlighters of vapor's apps make one.
    const block: lib.ElementDecl = .{ .state_type = .static, .elem_type = .Code, .style = &.{ .id = "block" } };
    _ = lib.LifeCycle.open(block);
    lib.LifeCycle.configure(block);
    Text("const").id("keyword").end();
    lib.LifeCycle.close({});
}

test "code holds a text or elements" {
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, codePage, null);
        }
    }.f });
    defer macos.stop();
    try expectEqualStrings("plain", try ui.text("plain"));
    try expectEqualStrings("const", try ui.text("keyword"));
    try expect((try ui.frame("block")).h >= (try ui.frame("keyword")).h);
}

/// Not known to the compiler, as when an app divides by a count of 0.
var nothing: f32 = 0;

fn unsizedPage() void {
    const infinite = 100 / nothing;
    const nan = infinite * nothing;
    Vapor.Stack().id("parent").width(.px(300)).layout(.top_left).children({
        Vapor.Box().id("infinite").width(.px(infinite)).height(.px(20)).children({});
        Vapor.Box().id("nan").width(.px(nan)).height(.px(20)).children({});
        Vapor.Box().id("bounded").width(.px(50)).height(.px(20)).minWidth(.px(infinite)).children({});
        Vapor.Box().id("moved").width(.px(50)).height(.px(20)).transform(.translate(nan, infinite, .px)).children({});
    });
}

test "a size that is not a number is ignored, as in CSS" {
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, unsizedPage, null);
        }
    }.f });
    defer macos.stop();
    try expectEqual(0, (try ui.frame("infinite")).w);
    try expectEqual(0, (try ui.frame("nan")).w);
    try expectEqual(50, (try ui.frame("bounded")).w);
    try expectEqual(60, (try ui.frame("moved")).y - (try ui.frame("parent")).y);
}

var picked: usize = 0;
var covered: usize = 0;

fn menuPage() void {
    Vapor.Stack().id("page").width(.px(300)).layout(.top_left).children({
        Vapor.Row().width(.px(300)).height(.px(20)).pos(.relative).children({
            Vapor.Box().pos(.tl(.px(20), .px(0), .absolute)).zIndex(1000).children({
                Vapor.Button(count, .{&picked}).id("choice").width(.px(100)).height(.px(20)).children({});
            });
        });
        // As high as the menu is something in the table, but not the table.
        Vapor.Row().width(.px(300)).height(.px(20)).pos(.relative).children({
            Vapor.Button(count, .{&covered}).id("table").width(.px(300)).height(.px(20)).children({});
            Vapor.Box().id("corner").pos(.tl(.px(5), .px(200), .absolute)).zIndex(1000).size(.squarePx(6)).children({});
        });
        // Seen through, so what is in it stays in its own layer.
        Vapor.Row().width(.px(300)).height(.px(20)).pos(.relative).opacity(0.5).children({
            Vapor.Box().pos(.tl(.px(20), .px(0), .absolute)).zIndex(1000).children({
                Vapor.Button(count, .{&picked}).id("under").width(.px(100)).height(.px(20)).children({});
            });
        });
        Vapor.Button(count, .{&covered}).id("last").width(.px(300)).height(.px(20)).children({});
    });
}

test "a menu with a z-index lies over what comes after its parent" {
    picked = 0;
    covered = 0;
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, menuPage, null);
        }
    }.f });
    defer macos.stop();
    try expectEqual((try ui.frame("table")).y, (try ui.frame("choice")).y);
    try ui.click("choice");
    try expectEqual(1, picked);
    try expectEqual((try ui.frame("table")).y + 5, (try ui.frame("corner")).y);
    try expectEqual((try ui.frame("table")).x + 200, (try ui.frame("corner")).x);
    try expectEqual((try ui.frame("last")).y, (try ui.frame("under")).y);
    try ui.click("under");
    try expectEqual(1, picked);
    try expectEqual(1, covered);
}

var is_open = false;

fn setOpen(to: bool) void {
    is_open = to;
}

fn selectPage() void {
    Vapor.Stack().id("list").width(.px(300)).height(.px(200)).scroll(.scrollY()).layout(.top_left).children({
        Vapor.Box().width(.px(300)).height(.px(150)).children({});
        Vapor.Row().width(.px(300)).height(.px(20)).pos(.relative).children({
            Vapor.Button(setOpen, .{true}).id("trigger").width(.px(100)).height(.px(20)).children({});
            if (is_open) {
                Vapor.Box().pos(.tl(.px(20), .px(0), .absolute)).zIndex(1000).children({
                    Vapor.Button(count, .{&picked}).id("option").width(.px(100)).height(.px(20)).children({});
                });
                // Closes the menu when the click is beside it.
                Vapor.Box().id("beside").pos(.full(.fixed)).zIndex(999).children({
                    Vapor.Button(setOpen, .{false}).id("close").size(.full).pos(.tl(.px(0), .px(0), .fixed)).end();
                });
            }
        });
        Vapor.Box().width(.px(300)).height(.px(400)).children({});
    });
}

test "an open menu lies over the layer that closes it, wherever the list is scrolled" {
    picked = 0;
    is_open = false;
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, selectPage, null);
        }
    }.f });
    defer macos.stop();
    var list: lib.Element = .{ .id = "list" };
    list.scrollTo(.{ .top = 100 });
    try ui.click("trigger");
    try expect(is_open);
    const trigger = try ui.frame("trigger");
    try expectEqual((try ui.frame("list")).y + 50, trigger.y);
    try expectEqual(trigger.y + 20, (try ui.frame("option")).y);
    try ui.click("option");
    try expectEqual(1, picked);
    try expect(is_open);
    try ui.click("close");
    try expect(!is_open);
    try expectEqual(trigger.y, (try ui.frame("trigger")).y);
}

const red: Vapor.Types.Color = .hex("#FF0000");
const blue: Vapor.Types.Color = .hex("#0000FF");
const Shadow = Vapor.Types.Shadow;

fn paintedPage() void {
    Vapor.Stack().width(.px(300)).layout(.top_left).padding(.all(20)).spacing(20).children({
        // Nothing of the box itself: its shadow is not seen through it.
        Vapor.Box().id("card").size(.squarePx(40)).shadow(.card(red)).children({});
        Vapor.Box().id("clipped").size(.squarePx(40)).scroll(.scrollY()).shadow(Shadow.init().dropSpread(0, 0, 0, 5, red)).children({});
        Vapor.Box().id("blurred").size(.squarePx(40)).shadow(Shadow.init().drop(0, 0, 10, red)).children({});
        Vapor.Box().id("inset").size(.squarePx(40)).background(blue).shadow(Shadow.init().inset(0, -4, red)).children({});
        Vapor.Box().id("lifted").size(.squarePx(40)).background(blue).hover(.{ .new_shadow = Shadow.init().drop(8, 8, 0, red) }).children({});
        Vapor.Box().id("dots").size(.squarePx(36)).layer(.dot(3, 12, red)).children({});
        Vapor.Box().id("rows").size(.squarePx(40)).layer(.line(4, 10, .horizontal, red)).children({});
        Vapor.Box().id("slanted").size(.squarePx(40)).layer(.line(10, 20, .diagonal_up, red)).children({});
        Vapor.Box().id("faded").size(.squarePx(40)).layer(.gradient(.linear, .to_right, &.{ red, blue })).children({});
        Vapor.Box().id("dashed").size(.squarePx(40)).border(.sharp(.all(4), red)).borderStyle(.dashed).children({});
    });
}

/// How red the window is against the page's white: 0, to about 0.7, as the
/// screen's red is another one than the page's.
fn redness(element: []const u8, x: f32, y: f32) !f32 {
    const frame = try ui.frame(element);
    const color = try ui.colorAt(frame.x + x, frame.y + y);
    return color.a * (1 - @as(f32, @floatFromInt(color.g)) / 255);
}

fn expectRed(is_red: bool, element: []const u8, x: f32, y: f32) !void {
    const found = try redness(element, x, y);
    if (if (is_red) found > 0.6 else found < 0.1) return;
    std.debug.print("{s} at {d}, {d}: {d:.2} red, wanted {}\n", .{ element, x, y, found, is_red });
    return error.WrongColor;
}

test "shadows, patterns and dashes are painted as in CSS" {
    try macos.start(.{ .height = 800, .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.setGlobalStyleVariables(.{ .themes = &.{.{ .name = "light", .theme = Theme.Light, .default = true }} });
            Vapor.Page(.{ .route = "/" }, paintedPage, null);
        }
    }.f });
    defer macos.stop();

    // 4 to the right and down, and not under the box.
    try expectRed(true, "card", 42, 20);
    try expectRed(true, "card", 20, 42);
    try expectRed(false, "card", 20, 20);
    try expectRed(false, "card", 42, 1);
    try expectRed(false, "card", 46, 20);
    // What it cuts off is what is in it.
    try expectRed(true, "clipped", 43, 20);
    try expectRed(true, "clipped", -3, 20);
    try expectRed(false, "clipped", 47, 20);

    const near = try redness("blurred", 41, 20);
    const far = try redness("blurred", 46, 20);
    try expect(near > 0.15 and near < 0.5);
    try expect(far > 0.01 and far < near / 2);
    try expectRed(false, "blurred", 20, 20);

    const edge = try ui.frame("inset");
    try expect((try ui.colorAt(edge.x + 20, edge.y + 38)).r > 200);
    try expect((try ui.colorAt(edge.x + 20, edge.y + 34)).r < 100);

    try expectRed(false, "lifted", 45, 20);
    try ui.setHovered("lifted", true);
    try expectRed(true, "lifted", 45, 20);
    try ui.setHovered("lifted", false);
    try expectRed(false, "lifted", 45, 20);

    // One is in the middle, when there is an odd number.
    try expectRed(true, "dots", 18, 18);
    try expectRed(true, "dots", 6, 6);
    try expectRed(false, "dots", 12, 12);

    // From the bottom up.
    try expectRed(true, "rows", 20, 38);
    try expectRed(false, "rows", 20, 32);
    try expectRed(true, "rows", 20, 28);
    // Up to the right, from the bottom right corner.
    try expectRed(true, "slanted", 37, 37);
    try expectRed(true, "slanted", 36, 38);
    try expectRed(false, "slanted", 29, 29);
    try expectRed(false, "slanted", 24, 34);

    const faded = try ui.frame("faded");
    const start = try ui.colorAt(faded.x + 1, faded.y + 20);
    const end = try ui.colorAt(faded.x + 38, faded.y + 20);
    try expect(start.r > 200 and start.b < 100);
    try expect(end.b > 200 and end.r < 100);

    // 8 on, 8 off, and a dash in each corner.
    try expectRed(true, "dashed", 2, 2);
    try expectRed(false, "dashed", 12, 2);
    try expectRed(true, "dashed", 20, 2);
    try expectRed(true, "dashed", 38, 38);
    try expectRed(false, "dashed", 20, 20);
}

fn longTextPage() void {
    Vapor.Box().id("scroller").width(.px(200)).height(.px(60)).scroll(.scrollY()).children({
        Text("one\ntwo\nthree\nfour\n\u{2588}\u{2588}\u{2588}").id("long").whiteSpace(.pre).width(.percent(100)).height(.percent(100)).font(20, 400, red).end();
    });
}

test "a text longer than its box is scrolled to and drawn to its end" {
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, longTextPage, null);
        }
    }.f });
    defer macos.stop();
    // Its box is as high as the scroller, whatever is in it.
    try expectEqual(60, (try ui.frame("long")).h);
    try ui.scroll("long", 500, 0);
    const scroller = try ui.frame("scroller");
    // The last line is solid, and in the lowest 30.
    const color = try ui.colorAt(scroller.x + 10, scroller.y + 45);
    try expect(color.r > 200 and color.g < 120 and color.a > 0.5);
}

const Sizes = struct {
    var width: f32 = 100;
    var calls: u32 = 0;
    var last: Vapor.Kit.ResizeEntry = undefined;

    fn page() void {
        Vapor.Box().id("sized").width(.px(width)).height(.px(40)).padding(.all(5)).onResize(told, .{@as(u32, 1)}).end();
        Vapor.Box().id("wide").width(.percent(100)).height(.px(10)).end();
    }

    fn told(by: u32, entry: Vapor.Kit.ResizeEntry) void {
        calls += by;
        last = entry;
    }
};

test "onResize is told the first size and every other" {
    Sizes.calls = 0;
    Sizes.width = 100;
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, Sizes.page, null);
        }
    }.f });
    defer macos.stop();
    try expectEqual(1, Sizes.calls);
    try expectEqual(100, Sizes.last.width);
    try expectEqual(90, Sizes.last.content_width);
    try expectEqual(30, Sizes.last.content_height);
    // A render that leaves its size says nothing.
    Vapor.cycle();
    try ui.settle();
    try expectEqual(1, Sizes.calls);
    Sizes.width = 160;
    Vapor.cycle();
    try ui.settle();
    try expectEqual(2, Sizes.calls);
    try expectEqual(160, Sizes.last.width);
}

fn ignore() void {}

fn plainButtonsPage() void {
    Vapor.Stack().width(.px(300)).children({
        Vapor.Button(ignore, .{}).id("plain").width(.px(300)).height(.px(60)).children({
            Vapor.Row().id("filling").height(.px(20)).children({
                Vapor.Box().id("first").size(.squarePx(20)).children({});
            });
        });
        Vapor.Button(ignore, .{}).id("drawn").width(.px(300)).height(.px(60)).children({
            Vapor.Svg(.{ .svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1 1\"></svg>" }).id("drawing").size(.squarePx(20)).end();
        });
    });
}

test "a block in a plain button fills it, a drawing is in its middle" {
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, plainButtonsPage, null);
        }
    }.f });
    defer macos.stop();
    const button = try ui.frame("plain");
    const filling = try ui.frame("filling");
    try expectEqual(300, filling.w);
    try expectEqual(button.y + 20, filling.y);
    try expectEqual(button.x, (try ui.frame("first")).x);
    try expectEqual((try ui.frame("drawn")).x + 140, (try ui.frame("drawing")).x);
}

fn adjustedPage() void {
    Vapor.Stack().layout(.top_left).children({
        Text("xxxxxxxxxxxxxxxxxxxx").id("text").font(20, 400, null).end();
        Vapor.Code("xxxxxxxxxxxxxxxxxxxx").id("span").fontFamily("sans-serif").font(20, 400, null).end();
        Vapor.Icon(.{ .web = "bi bi-house" }).id("small").font(20, null, null).background(blue).end();
        Vapor.Icon(.{ .web = "bi bi-house" }).id("middle").font(20, null, red).layout(.center).size(.squarePx(100)).end();
    });
}

/// The first and last row, or column, of `element` with something red.
fn redPart(element: []const u8, down: bool) ![2]f32 {
    const frame = try ui.frame(element);
    var first: ?f32 = null;
    var last: f32 = 0;
    var at: f32 = 0;
    while (at < 100) : (at += 2) {
        var across: f32 = 0;
        const is_red = while (across < 100) : (across += 2) {
            const color = try ui.colorAt(frame.x + if (down) across else at, frame.y + if (down) at else across);
            if (color.a > 0.5 and color.r > 200 and color.g < 120) break true;
        } else false;
        if (!is_red) continue;
        if (first == null) first = at;
        last = at;
    }
    return .{ first orelse return error.NothingRed, last };
}

test "texts are sized by their small letters, and an icon is in the middle of its box" {
    try macos.start(.{ .init = struct {
        fn f() void {
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, adjustedPage, null);
        }
    }.f, .icon_css = "@font-face{font-family:\"Menlo\"}.bi-house::before{content:\"\\48\"}" });
    defer macos.stop();
    // San Francisco's are a little over half its size.
    const text = try ui.frame("text");
    const span = try ui.frame("span");
    try expect(text.w < span.w * 0.98 and text.w > span.w * 0.85);
    // The page template gives texts a line height; others have their font's.
    try expectEqual(30, text.h);
    try expect(span.h > 20 and span.h < 28);

    for ([_]bool{ true, false }) |down| {
        const part = try redPart("middle", down);
        try std.testing.expectApproxEqAbs(50, (part[0] + part[1]) / 2, 6);
    }
}
