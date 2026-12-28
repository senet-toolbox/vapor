//! `TextArea` in a Mac window, and what an editor made with one does through
//! its `Element` and events.

const std = @import("std");
const Vapor = @import("vapor");
const macos = @import("vapor-macos");

const TextArea = Vapor.TextArea;
const ui = macos.testing;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const up = "\u{F700}";
const escape = "\x1b";

fn open(comptime page: fn () void) !void {
    try macos.start(.{ .init = struct {
        fn f() void {
            note = "";
            code = "";
            keys = .empty;
            changes = 0;
            blurs = 0;
            mounts = 0;
            element = .{};
            box = .{};
            Vapor.init(.{});
            Vapor.Page(.{ .route = "/" }, page, null);
        }
    }.f });
}

var note: []const u8 = "";
var code: []const u8 = "";
var changes: usize = 0;
var blurs: usize = 0;
var mounts: usize = 0;
var element: Vapor.Element = .{};
var box: Vapor.Element = .{};
var keys: std.ArrayList(u8) = .empty;

fn blurred(_: *Vapor.Event) void {
    blurs += 1;
}

fn notesPage() void {
    TextArea().id("note").bind(&note).placeholder("Write something").width(.px(200)).padding(.all(10))
        .border(.thin(.hex("#000000"))).font(16, 400, null).onEvent(.blur, onBlur, .{}).end();
    TextArea().id("tall").attribute("rows", "5").attribute("cols", "10").font(16, 400, null).end();
    TextArea().id("lines").valStr("1\n2\n3\n4\n5\n6\n7\n8").font(15, 400, null).fontFamily("monospace").end();
    TextArea().id("one-line").valStr("far too long to fit on one line of it").width(.px(100)).font(16, 400, null)
        .caret(.{ .type = .line }).whiteSpace(.pre).end();
    TextArea().id("fixed").valStr("as given").attribute("readonly", "").end();
    Vapor.Text(note).id("copy").whiteSpace(.pre).end();
}

fn onBlur(event: *Vapor.Event) void {
    blurred(event);
}

test "typing in a text area" {
    try open(notesPage);
    defer macos.stop();
    // Two lines of 24 when the page does not say, or its `rows`.
    try expectEqual(2 * 24 + 22, (try ui.frame("note")).h);
    try expectEqual(5 * 24, (try ui.frame("tall")).h);

    try ui.focus("note");
    for ([_][]const u8{ "O", "n", "e", "\r", "\"", "2", "\"" }) |key| try ui.press(key, .{});
    // Straight quotes, and Enter is a new line.
    try expectEqualStrings("One\n\"2\"", try ui.text("note"));
    try expectEqualStrings("One\n\"2\"", note);
    try expectEqualStrings("One\n\"2\"", try ui.text("copy"));

    try ui.undo();
    try expectEqualStrings(try ui.text("note"), note);
    try expect(note.len < 7);

    // Only a new value of the app's replaces what is there.
    note = "from the app";
    Vapor.cycle();
    try ui.settle();
    try expectEqualStrings("from the app", try ui.text("note"));

    try expectEqual(0, blurs);
    try ui.focus("tall");
    try expectEqual(1, blurs);
    // Escape and Tab type nothing.
    try ui.press("x", .{});
    try ui.press(escape, .{});
    try expectEqualStrings("x", try ui.text("tall"));

    try ui.focus("fixed");
    try ui.press("x", .{});
    try expectEqualStrings("as given", try ui.text("fixed"));
}

test "a text area as wide as its box wraps, and has a placeholder" {
    try open(notesPage);
    defer macos.stop();
    const at = try ui.frame("note");
    var inked: usize = 0;
    var x: f32 = at.x + 11;
    while (x < at.x + 100) : (x += 1) {
        var y: f32 = at.y + 11;
        while (y < at.y + 33) : (y += 2) {
            if ((try ui.colorAt(x, y)).a > 0.1) inked += 1;
        }
    }
    try expect(inked > 20);

    note = "enough words to need a good many lines in an area this narrow, and then a few more of them";
    Vapor.cycle();
    try ui.settle();
    element.id = "note";
    const all = element.scrollHeight();
    try expect(all > 2 * 24 + 20);
    try expectEqual(@as(f32, 20), @mod(all, 24));
    try expectEqual(2 * 24 + 20, element.getAttributeNumber("clientHeight"));
    // A caret without a colour leaves the styles after it alone.
    var one_line: Vapor.Element = .{ .id = "one-line" };
    try expect(one_line.scrollWidth() > 200);
    try expectEqual(48, one_line.scrollHeight());
    // Lines of 22.5 stay 22.5.
    var lines: Vapor.Element = .{ .id = "lines" };
    try expectEqual(180, lines.scrollHeight());
    element.scrollToTop(30);
    try expectEqual(30, element.scrollTop());
    element.scrollToTop(9999);
    try expectEqual(all - (2 * 24 + 20), element.scrollTop());
}

// An editor as ryven's: it takes some keys over, writes the text itself and
// is as high as its text.

fn fit() void {
    element.mutateAttribute(.{ .height = .{ .value = element.scrollHeight(), .unit = .px } });
}

fn mount() void {
    mounts += 1;
    fit();
}

fn setCode(text: []const u8, cursor: usize) void {
    code = Vapor.persist.dupe(text);
    Vapor.onLayout(struct {
        fn f(to: usize) void {
            element.setCursorPosition(to);
            fit();
        }
    }.f, .{cursor});
}

fn typed(event: *Vapor.Event) void {
    changes += 1;
    code = Vapor.persist.dupe(event.text());
    Vapor.onLayout(fit, .{});
}

fn keyDown(event: *Vapor.Event) void {
    const key = event.key();
    keys.print(Vapor.arena(.persist), "{s}{s}{s} ", .{ if (event.metaKey()) "cmd+" else "", if (event.shiftKey()) "shift+" else "", key }) catch {};
    const at = element.cursorPosition();
    if (std.mem.eql(u8, key, "Tab")) {
        event.preventDefault();
        setCode(Vapor.fmtln("{s}  {s}", .{ code[0..at], code[at..] }), at + 2);
    } else if (std.mem.eql(u8, key, "(")) {
        event.preventDefault();
        element.replaceRange(at, at, "()");
        element.setCursorPosition(at + 1);
    } else if (std.mem.eql(u8, key, "d") and event.metaKey()) {
        event.preventDefault();
        setCode(Vapor.fmtln("{s}\n{s}", .{ code, code }), code.len);
    }
}

fn ignore(event: *Vapor.Event) void {
    event.stopPropagation();
}

fn editorPage() void {
    Vapor.Box().id("scroller").ref(&box).width(.px(300)).height(.px(100)).scroll(.scrollY()).pos(.relative).children({
        TextArea().id("code").ref(&element).val(&code).onMount(mount, .{}).width(.percent(100)).scroll(.none())
            .whiteSpace(.pre).padding(.all(4)).font(16, 400, null).textColor(.transparent).caret(.{ .type = .line, .color = .hex("#00aaff") })
            .attribute("spellcheck", "false").onEvent(.input, onInput, .{}).onEvent(.keydown, onKey, .{}).end();
    });
}

fn onInput(event: *Vapor.Event) void {
    typed(event);
}

fn onKey(event: *Vapor.Event) void {
    keyDown(event);
}

test "an editor takes keys over and moves the cursor" {
    try open(editorPage);
    defer macos.stop();
    try expectEqual(1, mounts);
    try expect(!element.focused());
    element.focus();
    try expect(element.focused());

    for ([_][]const u8{ "a", "\t", "b" }) |key| try ui.press(key, .{});
    try expectEqualStrings("a  b", code);
    try expectEqualStrings("a  b", try ui.text("code"));
    try expectEqual(4, element.cursorPosition());

    // Replacing a part counts as typing.
    const before = changes;
    try ui.press("(", .{});
    try expectEqual(before + 1, changes);
    try expectEqualStrings("a  b()", code);
    try expectEqual(5, element.cursorPosition());
    try ui.press("c", .{});
    try expectEqualStrings("a  b(c)", code);

    // A key with Command is told once, though AppKit asks twice.
    keys.clearRetainingCapacity();
    try ui.press("d", .{ .command = true });
    try ui.press("y", .{ .command = true });
    try ui.press(up, .{ .shift = true });
    try expectEqualStrings("cmd+d cmd+y shift+ArrowUp ", keys.items);
    try expectEqualStrings("a  b(c)\na  b(c)", code);
    const selected = element.selection().?;
    try expectEqual(0, selected.start);
    try expectEqual(7, selected.end);

    // What the app wrote can be undone, and the app is told.
    try ui.undo();
    try expectEqualStrings("a  b(c)", try ui.text("code"));
    try expectEqualStrings("a  b(c)", code);
}

test "an area as high as its text, in a box that scrolls" {
    try open(editorPage);
    defer macos.stop();
    element.focus();
    try ui.press("é", .{});
    // Offsets are a browser's: letters, for the most part, and not bytes.
    try expectEqual(1, element.cursorPosition());
    for (0..9) |_| try ui.press("\r", .{});
    // The last line is empty, and counts.
    try expectEqual(10 * 24 + 8, (try ui.frame("code")).h);
    try expectEqual(10 * 24 + 8, box.scrollHeight());
    box.scrollTo(.{ .top = 60 });
    try expectEqual(60, box.scrollTop());
    const at = element.getBoundingClientRect().?;
    try expectEqual(-60, at.top);
    try expectEqual(300, at.width);
    try expectEqual(0, element.getOffsets().?.offset_left);

    element.setText("short");
    try expectEqualStrings("short", element.getInputValue().?);
    element.clear();
    try expectEqualStrings("", element.getInputValue().?);
}
