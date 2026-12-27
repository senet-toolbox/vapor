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
    // Three of 240 fit in 800 with their gaps; each gets a third of the rest.
    for (0..3) |i| {
        const card = try ui.frame(Vapor.fmtln("card-{d}", .{i}));
        try std.testing.expectApproxEqAbs(@as(f32, 760.0 / 3.0), card.w, 0.51);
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

const long_word = "a_word_without_any_place_to_break_that_is_wider_than_its_box";

fn textPage() void {
    Vapor.Stack().id("text-page").width(.px(120)).layout(.top_left).textTransform(.uppercase).children({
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
            for ([_][]const u8{ "content-type", "x-trace", "cookie" }) |name| {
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
