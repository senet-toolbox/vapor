//! Runs a vapor app in a Mac window, with AppKit views in place of the DOM:
//!
//! ```zig
//! const macos = @import("vapor-macos");
//! const app = @import("app.zig");
//!
//! pub fn main() !void {
//!     try macos.run(.{ .title = "Counter", .init = app.init });
//! }
//! ```
//!
//! `init` is the function the web build exports to the JS runtime. After each
//! render the node tree is laid out by layout.zig, and every element gets a
//! view of its own, found again by the element's id. What has no native
//! counterpart yet is reported once through `std.log` (scope `.vapor_macos`).

const std = @import("std");
const Vapor = @import("vapor");
const layout = @import("layout.zig");
const style = @import("style.zig");
const objc = @import("macos/objc.zig");
const services = @import("macos/services.zig");
const Icons = @import("icons.zig").Icons;
const svg = @import("svg.zig");

const lib = Vapor.lib;
const Native = lib.Native;
const UINode = Native.UINode;
const Rgba = style.Rgba;
const id = objc.id;
const send = objc.send;
const log = std.log.scoped(.vapor_macos);

pub const Options = struct {
    title: []const u8 = "Vapor",
    width: f64 = 960,
    height: f64 = 640,
    /// Calls `Vapor.init` and registers the pages.
    init: *const fn () void,
    /// The page shown first.
    path: []const u8 = "/",
    /// What `Vapor.fetch` of a path, such as "/api/users", is sent to.
    base_url: ?[]const u8 = null,
    /// Font files (TTF, OTF, WOFF or WOFF2), for `.fontFamily` and icons.
    fonts: []const []const u8 = &.{},
    /// The stylesheet of the icon font that `Icon` names classes of. The font
    /// itself goes in `fonts`.
    icon_css: ?[]const u8 = null,
    /// What `Graphic` finds under the path it names.
    files: []const File = &.{},
    /// Told the theme `run` starts with, saved or the system's.
    themeRestored: ?*const fn (name: []const u8) void = null,
};

pub const File = struct {
    /// As a site would serve it: "/assets/logo.svg".
    path: []const u8,
    data: []const u8,
};

/// Opens the window and runs the app until it quits.
///
/// The window opens where it was closed. With `VAPOR_BACKGROUND` set in the
/// environment it opens without taking the keyboard: `metal vapor run --mac`
/// restarts the app after each save, while you type in the editor.
pub fn run(options: Options) !void {
    try open(options, true);
    const app = send(id, objc.class("NSApplication"), "sharedApplication", .{});
    _ = send(objc.BOOL, host.window, "setFrameUsingName:", .{objc.string("main")});
    _ = send(objc.BOOL, host.window, "setFrameAutosaveName:", .{objc.string("main")});
    if (std.c.getenv("VAPOR_BACKGROUND") != null) {
        send(void, host.window, "orderFront:", .{@as(?id, null)});
    } else {
        send(void, host.window, "makeKeyAndOrderFront:", .{@as(?id, null)});
        send(void, app, "activateIgnoringOtherApps:", .{objc.yes});
    }
    send(void, app, "run", .{});
}

/// A view on screen and what it shows.
const Entry = struct {
    /// Its key in `host.entries`, owned.
    key: []const u8,
    node: *UINode,
    kind: style.Kind,
    /// The VaporView painting its box. Its children go in `inner`'s document
    /// when it scrolls.
    view: id,
    /// An NSScrollView, or a text field.
    inner: ?id = null,
    /// The scroll view's document, a VaporView without an entry.
    document: ?id = null,
    secure: bool = false,

    resolved: style.Resolved = undefined,
    box: layout.Node = .{},
    painted: ?Painted = null,
    /// Text on screen, or the value a field was last given. Owned.
    text: []const u8 = "",
    has_text: bool = false,
    attributed: ?id = null,
    attributes: ?style.Text = null,
    one_line: ?layout.Size = null,
    /// An NSImage of the SVG, made for `drawn_for`.
    image: ?id = null,
    drawing: ?svg.Drawing = null,
    drawn_for: ?u64 = null,
    scaled: bool = false,
    word_width: ?f32 = null,

    hovered: bool = false,
    /// The render that last had it.
    seen: u32 = 0,
    /// The mount hook it ran, and the hook for when it goes. 0 is none.
    mounted: u32 = 0,
    destroy: u32 = 0,

    const Painted = struct { box: style.Box, text: ?style.Text };

    fn container(self: *const Entry) id {
        return self.document orelse self.view;
    }
};

const Host = struct {
    window: id,
    delegate: id,
    /// Holds the page's scrolling root and, above it, the overlays.
    content: id,
    history: Native.History,
    entries: std.StringHashMapUnmanaged(*Entry) = .empty,
    /// Entries by their view, or by the text field inside it.
    by_view: std.AutoHashMapUnmanaged(usize, *Entry) = .empty,
    families: std.StringHashMapUnmanaged(void) = .empty,
    reported: std.StringHashMapUnmanaged(void) = .empty,
    /// Destroy hooks of the elements that went in this render.
    destroyed: std.ArrayList(u32) = .empty,
    icons: Icons = .{},
    files: []const File,
    icon_arena: std.heap.ArenaAllocator,
    scratch: std.heap.ArenaAllocator,
    generation: u32 = 0,
    /// Vapor was asked to render, and will be on the next turn of the loop.
    render_queued: std.atomic.Value(bool) = .init(false),
    pressed: ?id = null,
    /// Setting a field's text must not count as typing.
    setting_text: bool = false,
};

var host: Host = undefined;
const gpa = std.heap.c_allocator;

/// `run` without showing the window or waiting for events: builds the window
/// and renders the first page in it. For tests: it starts with the app's
/// default theme, and has a clipboard of its own.
pub fn start(options: Options) !void {
    try open(options, false);
}

fn open(options: Options, shown: bool) !void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);

    const app = send(id, objc.class("NSApplication"), "sharedApplication", .{});
    _ = send(objc.BOOL, app, "setActivationPolicy:", .{@as(isize, 0)});
    const delegate = send(id, makeDelegateClass(), "new", .{});
    send(void, app, "setDelegate:", .{delegate});
    addMenu(app, options.title);

    const titled_closable_miniaturizable_resizable: usize = 1 | 2 | 4 | 8;
    const buffered: usize = 2;
    const window = send(id, send(id, objc.class("NSWindow"), "alloc", .{}), "initWithContentRect:styleMask:backing:defer:", .{
        rectOf(0, 0, options.width, options.height), titled_closable_miniaturizable_resizable, buffered, objc.no,
    });
    send(void, window, "setReleasedWhenClosed:", .{objc.no});
    send(void, window, "setTitle:", .{objc.string(options.title)});
    send(void, window, "setDelegate:", .{delegate});
    send(void, window, "center", .{});
    const content = makeView();
    send(void, window, "setContentView:", .{content});

    host = .{
        .window = window,
        .delegate = delegate,
        .content = content,
        .history = .init(),
        .files = options.files,
        .icon_arena = .init(std.heap.page_allocator),
        .scratch = .init(std.heap.page_allocator),
    };
    for (options.fonts) |font| services.addFont(font);
    if (options.icon_css) |css| host.icons = try Icons.parse(host.icon_arena.allocator(), css);
    services.start(.{ .base_url = options.base_url, .system_clipboard = shown });
    Native.host = .{
        .requestRender = requestRender,
        .openUrl = openUrl,
        .now = services.now,
        .after = services.after,
        .fetch = services.fetch,
        .copyText = services.copyText,
        .save = services.save,
        .load = services.load,
        .clearSaved = services.clearSaved,
    };
    const size = contentSize();
    lib.browser_width = size.w;
    lib.browser_height = size.h;
    options.init();
    if (shown) {
        if (Native.restoreTheme(services.systemIsDark())) |name| if (options.themeRestored) |tell| tell(name);
    }
    try host.history.push(options.path);
    try render();
}

/// Closes the window `start` opened.
pub fn stop() void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    services.stop();
    Native.host = null;
    host.generation +%= 1;
    removeStale();
    send(void, host.window, "setDelegate:", .{@as(?id, null)});
    send(void, host.window, "close", .{});
    objc.release(host.window);
    host.entries.deinit(gpa);
    host.by_view.deinit(gpa);
    var families = host.families.keyIterator();
    while (families.next()) |name| gpa.free(name.*);
    host.families.deinit(gpa);
    host.reported.deinit(gpa);
    host.destroyed.deinit(gpa);
    host.icon_arena.deinit();
    host.scratch.deinit();
    host.history.deinit();
}

// ── Rendering ───────────────────────────────────────────────────────────────

extern "c" var _dispatch_main_q: anyopaque;
extern "c" fn dispatch_async_f(queue: *anyopaque, context: ?*anyopaque, work: *const fn (?*anyopaque) callconv(.c) void) void;

fn requestRender() void {
    if (host.render_queued.swap(true, .acq_rel)) return;
    dispatch_async_f(&_dispatch_main_q, null, renderQueued);
}

fn renderQueued(_: ?*anyopaque) callconv(.c) void {
    // `stop` may have come first.
    if (Native.host == null) return;
    if (!host.render_queued.load(.acquire)) return;
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    render() catch |err| log.err("could not render {s}: {t}", .{ host.history.current(), err });
}

/// Renders the app and shows the result, now.
fn render() !void {
    host.render_queued.store(false, .release);
    const size = contentSize();
    lib.browser_width = size.w;
    lib.browser_height = size.h;
    _ = try host.history.follow();
    try host.history.render();
    // Exit animations are the JS runtime's; here a removed element just goes.
    lib.Animation.removal_queue.clearRetainingCapacity();
    try show();

    // A page's hooks run even if the next one reuses its elements; those of an
    // element that went as well run once.
    const left = lib.left_page_destroy_hooks;
    for (left, 0..) |hook, i| {
        if (std.mem.indexOfScalar(u32, left[0..i], hook) == null) lib.invokeHooksErasedCallback(hook);
    }
    for (host.destroyed.items) |hook| {
        if (std.mem.indexOfScalar(u32, left, hook) == null) lib.invokeHooksErasedCallback(hook);
    }
    host.destroyed.clearRetainingCapacity();

    if (lib.hasLayoutFunctions()) lib.onLayoutCallback();
    // By key: a callback may render, and so change the table.
    var mounts: std.ArrayList(u32) = .empty;
    defer mounts.deinit(gpa);
    var entries = host.entries.valueIterator();
    while (entries.next()) |entry| {
        // Another page's element with the same id has another hook.
        const callback = entry.*.node.on_callbacks[0];
        if (callback != 0 and callback != entry.*.mounted) try mounts.append(gpa, callback);
        entry.*.mounted = callback;
    }
    for (mounts.items) |callback| lib.invokeHooksErasedCallback(callback);
}

/// Lays out the tree of the last render and updates the views.
fn show() !void {
    const root = lib.getRenderUINodeRootPtr() orelse return;
    _ = host.scratch.reset(.retain_capacity);
    const arena = host.scratch.allocator();
    host.generation +%= 1;

    const size = contentSize();
    const viewport: style.Viewport = .{ .w = size.w, .h = size.h };
    const colors = pageColors();
    send(void, host.window, "setBackgroundColor:", .{nsColor(colors.background)});
    // Scrollers, carets and the title bar follow the app's theme, not the
    // system's: dark mode drew white on a light theme.
    const appearance = if (isDark(colors.background)) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua";
    send(void, host.window, "setAppearance:", .{send(?id, objc.class("NSAppearance"), "appearanceNamed:", .{objc.string(appearance)})});

    const page = try build(root, .{ .text = .{ .color = colors.text } }, viewport);
    // The page itself scrolls, as a document does.
    page.box.style = .{ .clip_y = true };
    page.resolved.scroll_y = true;
    try layout.compute(arena, &page.box, size);

    var overlays: std.ArrayList(*Entry) = .empty;
    try place(arena, page, &overlays, .{ .x = 0, .y = 0 });
    // An overlay may hold others, which `place` adds to the end.
    var i: usize = 0;
    while (i < overlays.items.len) : (i += 1) {
        const entry = overlays.items[i];
        const at: layout.Rect = entry.box.frame;
        try place(arena, entry, &overlays, .{ .x = at.x, .y = at.y });
    }
    std.sort.insertion(*Entry, overlays.items, {}, below);
    const top = try arena.alloc(*Entry, overlays.items.len + 1);
    top[0] = page;
    @memcpy(top[1..], overlays.items);
    setSubviews(host.content, top);
    removeStale();
}

fn below(_: void, a: *Entry, b: *Entry) bool {
    return a.resolved.z_index < b.resolved.z_index;
}

fn contentSize() layout.Size {
    const bounds = send(objc.Rect, host.content, "bounds", .{});
    return .{ .w = @floatCast(bounds.size.width), .h = @floatCast(bounds.size.height) };
}

fn isDark(color: Rgba) bool {
    const r: f32 = @floatFromInt(color.r);
    const g: f32 = @floatFromInt(color.g);
    const b: f32 = @floatFromInt(color.b);
    return 0.299 * r + 0.587 * g + 0.114 * b < 128;
}

/// The window's own colours: the theme's `background` and `text`, which is
/// what the page template gives the body.
fn pageColors() struct { background: Rgba, text: Rgba } {
    var background: Rgba = .{ .r = 255, .g = 255, .b = 255, .a = 1 };
    var text: Rgba = .{ .a = 1 };
    if (Native.currentTheme()) |theme| {
        const Colors = @TypeOf(theme.theme);
        const names = .{ .{ "background", &background }, .{ "text_color", &text }, .{ "text", &text } };
        inline for (names) |name| {
            if (@hasField(Colors, name[0]) and @FieldType(Colors, name[0]) == Vapor.Types.Color) {
                switch (@field(theme.theme, name[0])) {
                    .Literal => |color| name[1].* = color,
                    .Thematic => {},
                }
            }
        }
    }
    return .{ .background = background, .text = text };
}

/// Finds or makes the entries of `node` and everything in it, resolves their
/// styles and links their layout boxes.
fn build(node: *UINode, parent: style.Parent, viewport: style.Viewport) !*Entry {
    if (!style.isSupported(node.type)) reportOnce(@tagName(node.type), "{s} elements are not supported yet; showing a plain box", .{@tagName(node.type)});
    if (node.inlineStyle) |css| {
        if (style.isLostInlineStyle(css)) reportOnce("inline style", "inline styles have no effect natively, e.g. \"{s}\" on {s}", .{ css, node.uuid });
    }

    // A probe without hover tells the kind; the entry knows if it is hovered.
    const kind = style.resolve(node, parent, viewport, false).kind;
    const entry = try entryFor(node, kind);
    entry.resolved = style.resolve(node, parent, viewport, entry.hovered);
    if (entry.resolved.text.family) |family| entry.resolved.text.family = try internFamily(family);
    entry.box = .{ .style = entry.resolved.layout };
    entry.destroy = node.on_callbacks[2];

    switch (kind) {
        .text => {
            try setText(entry, if (node.type == .Icon) iconLetter(entry) else try shownText(node.text orelse "", entry.resolved.text));
            entry.box.measure = .{ .context = entry, .size = measureText, .minWidth = narrowestText };
        },
        .field => {
            try updateField(entry);
            entry.box.measure = .{ .context = entry, .size = measureField, .minWidth = narrowestField };
        },
        .image => {
            try updateImage(entry);
            entry.box.measure = .{ .context = entry, .size = measureImage, .minWidth = narrowestImage };
        },
        .box => {
            const inherited: style.Parent = .{ .text = childText(entry.resolved.text), .is_flex = entry.resolved.is_flex };
            var children = node.children();
            while (children.next()) |child| {
                const made = try build(child, inherited, viewport);
                entry.box.append(&made.box);
            }
        },
    }
    return entry;
}

/// `text` as CSS shows it: its spaces and its case. Valid until the next
/// render.
fn shownText(text: []const u8, look: style.Text) ![]const u8 {
    const arena = host.scratch.allocator();
    const spaced = switch (look.spaces) {
        .keep => text,
        .collapse, .keep_lines => |spaces| try collapse(arena, text, spaces == .keep_lines),
    };
    return switch (look.transform) {
        .default, .none => spaced,
        .uppercase => objc.utf8Of(send(id, objc.string(spaced), "uppercaseString", .{})),
        .lowercase => objc.utf8Of(send(id, objc.string(spaced), "lowercaseString", .{})),
        .capitalize => capitalized: {
            var out: std.ArrayList(u8) = .empty;
            var starts_word = true;
            var letters = std.unicode.Utf8View.initUnchecked(if (std.unicode.utf8ValidateSlice(spaced)) spaced else return spaced).iterator();
            while (letters.nextCodepointSlice()) |letter| {
                const is_space = letter.len == 1 and std.ascii.isWhitespace(letter[0]);
                // Not `capitalizedString`, which makes the rest lowercase.
                const shown = if (starts_word and !is_space) objc.utf8Of(send(id, objc.string(letter), "uppercaseString", .{})) else letter;
                try out.appendSlice(arena, shown);
                starts_word = is_space;
            }
            break :capitalized out.items;
        },
    };
}

/// One space for any run of spaces and line breaks, and none at the ends.
fn collapse(arena: std.mem.Allocator, text: []const u8, keep_lines: bool) ![]const u8 {
    const needed = for (text, 0..) |c, i| {
        if (!std.ascii.isWhitespace(c)) continue;
        if (c != ' ' or i == 0 or i + 1 == text.len or text[i + 1] == ' ') break true;
    } else false;
    if (!needed) return text;
    var out: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var words = std.mem.tokenizeAny(u8, line, &std.ascii.whitespace);
        var first = true;
        while (words.next()) |word| {
            const separate = if (first and keep_lines) false else out.items.len > 0;
            if (separate) try out.append(arena, ' ');
            try out.appendSlice(arena, word);
            first = false;
        }
        if (keep_lines and lines.index != null) try out.append(arena, '\n');
    }
    return out.items;
}

/// What to write for an icon, in the icon font.
fn iconLetter(entry: *Entry) []const u8 {
    const classes = entry.node.href orelse "";
    const text = &entry.resolved.text;
    text.family = host.icons.family;
    text.weight = 400;
    text.italic = false;
    if (host.icons.find(classes)) |letter| return letter;
    if (host.icons.letters.count() == 0) {
        reportOnce("icons", "icons need the icon font's stylesheet and font file (icon_css and fonts), e.g. for \"{s}\"", .{classes});
    } else reportOnce("icon", "the icon stylesheet has no \"{s}\"", .{classes});
    return "";
}

/// Of a box's text style, what its children inherit.
fn childText(text: style.Text) style.Text {
    var out = text;
    out.ellipsis = false;
    return out;
}

fn entryFor(node: *UINode, kind: style.Kind) !*Entry {
    const secure = isSecure(node);
    var key = node.uuid;
    // Two elements with one id: the second gets a view of its own.
    var copy: usize = 1;
    while (host.entries.get(key)) |entry| : (copy += 1) {
        if (entry.seen != host.generation) {
            if (entry.kind == kind and entry.secure == secure) {
                entry.node = node;
                entry.seen = host.generation;
                return entry;
            }
            remove(entry);
            break;
        }
        reportOnce("duplicate id", "more than one element has the id \"{s}\"", .{node.uuid});
        key = try std.fmt.allocPrint(host.scratch.allocator(), "{s}#{d}", .{ node.uuid, copy });
    }

    const entry = try gpa.create(Entry);
    entry.* = .{
        .key = try gpa.dupe(u8, key),
        .node = node,
        .kind = kind,
        .view = makeView(),
        .secure = secure,
        .seen = host.generation,
    };
    try host.entries.put(gpa, entry.key, entry);
    try host.by_view.put(gpa, @intFromPtr(entry.view), entry);
    if (kind == .field) try makeField(entry);
    return entry;
}

fn remove(entry: *Entry) void {
    _ = host.entries.remove(entry.key);
    _ = host.by_view.remove(@intFromPtr(entry.view));
    if (host.pressed == entry.view) host.pressed = null;
    if (entry.inner) |inner| {
        _ = host.by_view.remove(@intFromPtr(inner));
        if (entry.kind == .field) send(void, inner, "setDelegate:", .{@as(?id, null)});
        send(void, inner, "removeFromSuperview", .{});
        objc.release(inner);
    }
    if (entry.document) |document| objc.release(document);
    if (entry.attributed) |attributed| objc.release(attributed);
    if (entry.image) |image| objc.release(image);
    send(void, entry.view, "removeFromSuperview", .{});
    objc.release(entry.view);
    gpa.free(entry.text);
    gpa.free(entry.key);
    gpa.destroy(entry);
}

fn removeStale() void {
    var stale: std.ArrayList(*Entry) = .empty;
    defer stale.deinit(gpa);
    var entries = host.entries.valueIterator();
    while (entries.next()) |entry| {
        if (entry.*.seen != host.generation) stale.append(gpa, entry.*) catch return;
    }
    for (stale.items) |entry| {
        if (entry.destroy != 0) host.destroyed.append(gpa, entry.destroy) catch {};
        remove(entry);
    }
}

/// Gives the views under `entry`, which is at `origin` in the window, their
/// frames and order. Overlays are collected for the window instead.
fn place(arena: std.mem.Allocator, entry: *Entry, overlays: *std.ArrayList(*Entry), origin: layout.Rect) std.mem.Allocator.Error!void {
    const frame = entry.box.frame;
    const transform = entry.resolved.transform;
    if (transform.turns) reportOnce("rotate", "elements are not rotated yet, e.g. {s}", .{entry.node.uuid});
    const shown = transform.apply(frame);
    setFrame(entry.view, shown);
    if (transform.scales() or entry.scaled) {
        // What is inside keeps its own measures and is drawn at the scale.
        entry.scaled = transform.scales();
        send(void, entry.view, "setBoundsSize:", .{objc.Size{ .width = frame.w, .height = frame.h }});
    }
    paint(entry);
    if (entry.kind == .field) placeField(entry);
    if (entry.kind != .box) return;
    updateScrolling(entry);

    var children: std.ArrayList(*Entry) = .empty;
    var next = entry.box.first_child;
    while (next) |box| : (next = box.next_sibling) {
        const child: *Entry = @fieldParentPtr("box", box);
        if (box.style.hidden) continue;
        const at: layout.Rect = .{ .x = origin.x + shown.x - frame.x + box.frame.x, .y = origin.y + shown.y - frame.y + box.frame.y };
        if (child.resolved.overlay) {
            box.frame.x = at.x;
            box.frame.y = at.y;
            try overlays.append(arena, child);
        } else {
            try children.append(arena, child);
            try place(arena, child, overlays, at);
        }
    }
    std.sort.insertion(*Entry, children.items, {}, below);
    setSubviews(entry.container(), children.items);
}

/// Makes `children` the subviews of `parent`, back to front, touching nothing
/// when they already are: a field being typed in keeps its focus.
fn setSubviews(parent: id, children: []const *Entry) void {
    const current = send(id, parent, "subviews", .{});
    const count = send(usize, current, "count", .{});
    // The scroll view of a scrolling box is not one of its children, and that
    // box's children are in the document.
    if (count == children.len) {
        for (children, 0..) |child, i| {
            if (send(id, current, "objectAtIndex:", .{i}) != child.view) break;
        } else return;
    }
    const views = send(id, objc.class("NSMutableArray"), "arrayWithCapacity:", .{children.len});
    for (children) |child| send(void, views, "addObject:", .{child.view});
    send(void, parent, "setSubviews:", .{views});
}

fn setFrame(view: id, frame: layout.Rect) void {
    const wanted = rectOf(frame.x, frame.y, frame.w, frame.h);
    const current = send(objc.Rect, view, "frame", .{});
    if (std.meta.eql(wanted, current)) return;
    send(void, view, "setFrame:", .{wanted});
    send(void, view, "setNeedsDisplay:", .{objc.yes});
}

/// Redraws the entry's view if it would look different.
fn paint(entry: *Entry) void {
    const wanted: Entry.Painted = .{
        .box = entry.resolved.box,
        .text = if (entry.kind == .text) entry.resolved.text else null,
    };
    if (entry.painted) |painted| if (std.meta.eql(painted, wanted)) return;
    entry.painted = wanted;
    const layer = send(?id, entry.view, "layer", .{});
    if (layer) |l| {
        send(void, l, "setMasksToBounds:", .{objc.boolean(wanted.box.clip)});
        send(void, l, "setCornerRadius:", .{@as(f64, if (wanted.box.clip) wanted.box.radius[0] else 0)});
    }
    send(void, entry.view, "setAlphaValue:", .{@as(f64, wanted.box.opacity)});
    send(void, entry.view, "setNeedsDisplay:", .{objc.yes});
    describe(entry);
}

/// Tells VoiceOver what the view is.
fn describe(entry: *Entry) void {
    const node = entry.node;
    const view = entry.view;
    const role: ?[]const u8 = if (style.isButton(node.type)) "AXButton" else if (style.isLink(node.type)) "AXLink" else if (entry.kind == .text) "AXStaticText" else if (entry.kind == .image and node.aria_label != null) "AXImage" else null;
    send(void, view, "setAccessibilityElement:", .{objc.boolean(role != null)});
    if (role) |name| send(void, view, "setAccessibilityRole:", .{objc.string(name)});
    if (node.aria_label) |label| {
        send(void, view, "setAccessibilityLabel:", .{objc.string(label)});
    } else if (entry.kind == .text) {
        send(void, view, "setAccessibilityValue:", .{objc.string(entry.text)});
    } else if (role != null) {
        var label: std.ArrayList(u8) = .empty;
        defer label.deinit(gpa);
        appendText(&label, node) catch return;
        send(void, view, "setAccessibilityLabel:", .{objc.string(label.items)});
    }
}

fn appendText(out: *std.ArrayList(u8), node: *UINode) !void {
    if (node.text) |text| if (node.type != .Svg) {
        if (out.items.len > 0) try out.append(gpa, ' ');
        try out.appendSlice(gpa, text);
    };
    var children = node.children();
    while (children.next()) |child| try appendText(out, child);
}

fn updateScrolling(entry: *Entry) void {
    const scrolls = entry.resolved.scroll_x or entry.resolved.scroll_y;
    if (scrolls and entry.document == null) {
        const scroll = objc.new("NSScrollView");
        // Or the page moves down by the title bar when the window is resized.
        send(void, scroll, "setAutomaticallyAdjustsContentInsets:", .{objc.no});
        const document = makeView();
        send(void, scroll, "setDrawsBackground:", .{objc.no});
        send(void, scroll, "setAutohidesScrollers:", .{objc.yes});
        // Overlay scrollers take no room, which layout.zig does not know of.
        send(void, scroll, "setScrollerStyle:", .{@as(isize, 1)});
        send(void, scroll, "setDocumentView:", .{document});
        const none = send(id, objc.class("NSArray"), "array", .{});
        send(void, entry.view, "setSubviews:", .{none});
        send(void, entry.view, "addSubview:", .{scroll});
        entry.inner = scroll;
        entry.document = document;
    } else if (!scrolls and entry.document != null) {
        send(void, entry.inner.?, "removeFromSuperview", .{});
        objc.release(entry.inner.?);
        objc.release(entry.document.?);
        entry.inner = null;
        entry.document = null;
    }
    const scroll = entry.inner orelse return;
    const frame = entry.box.frame;
    send(void, scroll, "setHasVerticalScroller:", .{objc.boolean(entry.resolved.scroll_y)});
    send(void, scroll, "setHasHorizontalScroller:", .{objc.boolean(entry.resolved.scroll_x)});
    setFrame(scroll, .{ .w = frame.w, .h = frame.h });
    setFrame(entry.document.?, .{
        .w = if (entry.resolved.scroll_x) @max(frame.w, entry.box.content.w) else frame.w,
        .h = if (entry.resolved.scroll_y) @max(frame.h, entry.box.content.h) else frame.h,
    });
}

// ── Text ────────────────────────────────────────────────────────────────────

extern "c" const NSFontAttributeName: id;
extern "c" const NSForegroundColorAttributeName: id;
extern "c" const NSParagraphStyleAttributeName: id;
extern "c" const NSUnderlineStyleAttributeName: id;
extern "c" const NSKernAttributeName: id;
extern "c" const NSStrikethroughStyleAttributeName: id;
extern "c" const NSBaselineOffsetAttributeName: id;

fn setText(entry: *Entry, text: []const u8) !void {
    const wanted = entry.resolved.text;
    const same_text = entry.has_text and std.mem.eql(u8, entry.text, text);
    if (same_text and entry.attributes != null and std.meta.eql(entry.attributes.?, wanted)) return;
    if (!same_text) {
        const copy = try gpa.dupe(u8, text);
        gpa.free(entry.text);
        entry.text = copy;
        entry.has_text = true;
    }
    if (entry.attributed) |old| objc.release(old);
    const made = send(id, objc.class("NSAttributedString"), "alloc", .{});
    entry.attributed = send(id, made, "initWithString:attributes:", .{ objc.string(text), attributesOf(wanted) });
    entry.attributes = wanted;
    entry.one_line = null;
    entry.word_width = null;
    // Redrawn, and described to VoiceOver again.
    entry.painted = null;
}

fn attributesOf(text: style.Text) id {
    const font = fontOf(text);
    const line_height: f64 = if (text.line_height) |height| height else @ceil(text.lineHeight());
    const paragraph = send(id, objc.new("NSMutableParagraphStyle"), "autorelease", .{});
    send(void, paragraph, "setMinimumLineHeight:", .{line_height});
    send(void, paragraph, "setMaximumLineHeight:", .{line_height});
    send(void, paragraph, "setAlignment:", .{@as(isize, switch (text.alignment) {
        .left => 0,
        .center => 1,
        .right => 2,
    })});
    const truncating_tail: usize = 4;
    if (text.ellipsis) send(void, paragraph, "setLineBreakMode:", .{truncating_tail});

    const attributes = send(id, objc.class("NSMutableDictionary"), "dictionary", .{});
    set(attributes, NSFontAttributeName, font);
    set(attributes, NSForegroundColorAttributeName, nsColor(text.color));
    set(attributes, NSParagraphStyleAttributeName, paragraph);
    if (text.letter_spacing != 0) set(attributes, NSKernAttributeName, number(text.letter_spacing));
    // CSS puts half of the extra line height above the text, AppKit all of it.
    // A line lower than the font is short of the same halves.
    const natural = send(f64, font, "ascender", .{}) - send(f64, font, "descender", .{});
    set(attributes, NSBaselineOffsetAttributeName, number((line_height - natural) / 2));
    if (text.underline) set(attributes, NSUnderlineStyleAttributeName, number(1));
    if (text.strike) set(attributes, NSStrikethroughStyleAttributeName, number(1));
    return attributes;
}

fn set(dictionary: id, key: id, value: id) void {
    send(void, dictionary, "setObject:forKey:", .{ value, key });
}

fn number(value: f64) id {
    return send(id, objc.class("NSNumber"), "numberWithDouble:", .{value});
}

/// The first installed font of the CSS family list, else the system's.
fn fontOf(text: style.Text) id {
    const NSFont = objc.class("NSFont");
    const size: f64 = text.size;
    const weight = systemWeight(text.weight);
    var font: ?id = null;
    if (text.family) |list| {
        var names = std.mem.tokenizeScalar(u8, list, ',');
        while (names.next()) |raw| {
            const name = std.mem.trim(u8, raw, " \"'");
            if (std.ascii.eqlIgnoreCase(name, "monospace") or std.ascii.eqlIgnoreCase(name, "ui-monospace")) {
                font = send(id, NSFont, "monospacedSystemFontOfSize:weight:", .{ size, weight });
                break;
            }
            if (isSystemFamily(name)) break;
            const manager = send(id, objc.class("NSFontManager"), "sharedFontManager", .{});
            const italic_trait: usize = if (text.italic) 1 else 0;
            font = send(?id, manager, "fontWithFamily:traits:weight:size:", .{ objc.string(name), italic_trait, managerWeight(text.weight), size });
            if (font != null) return font.?;
        }
    }
    const upright = font orelse send(id, NSFont, "systemFontOfSize:weight:", .{ size, weight });
    if (!text.italic) return upright;
    const manager = send(id, objc.class("NSFontManager"), "sharedFontManager", .{});
    return send(id, manager, "convertFont:toHaveTrait:", .{ upright, @as(usize, 1) });
}

fn isSystemFamily(name: []const u8) bool {
    const names = [_][]const u8{ "system-ui", "-apple-system", "BlinkMacSystemFont", "sans-serif", "inherit" };
    for (names) |system| if (std.ascii.eqlIgnoreCase(name, system)) return true;
    return false;
}

/// NSFontWeight values by hundreds, 100 to 900.
fn systemWeight(weight: u16) f64 {
    const weights = [_]f64{ -0.8, -0.6, -0.4, 0, 0.23, 0.3, 0.4, 0.56, 0.62 };
    return weights[std.math.clamp(weight / 100, 1, 9) - 1];
}

/// NSFontManager's scale, 0 to 15, by hundreds.
fn managerWeight(weight: u16) isize {
    const weights = [_]isize{ 2, 3, 4, 5, 6, 8, 9, 10, 12 };
    return weights[std.math.clamp(weight / 100, 1, 9) - 1];
}

fn internFamily(name: []const u8) ![]const u8 {
    if (host.families.getKey(name)) |kept| return kept;
    const copy = try gpa.dupe(u8, name);
    try host.families.put(gpa, copy, {});
    return copy;
}

const uses_line_fragment_origin: usize = 1 << 0;
const truncates_last_line: usize = 1 << 5;

fn textBounds(attributed: id, width: f64) layout.Size {
    const huge = 1e7;
    const bounds = send(objc.Rect, attributed, "boundingRectWithSize:options:context:", .{
        objc.Size{ .width = width, .height = huge }, uses_line_fragment_origin, @as(?id, null),
    });
    return .{ .w = @floatCast(@ceil(bounds.size.width)), .h = @floatCast(@ceil(bounds.size.height)) };
}

fn measureText(context: *anyopaque, max_width: ?f32) layout.Size {
    const entry: *Entry = @ptrCast(@alignCast(context));
    const attributed = entry.attributed orelse return .{};
    if (entry.text.len == 0) return .{};
    const one_line = entry.one_line orelse natural: {
        entry.one_line = textBounds(attributed, 1e7);
        break :natural entry.one_line.?;
    };
    const width = max_width orelse return one_line;
    if (width >= one_line.w or entry.resolved.text.nowrap) return one_line;
    return textBounds(attributed, wrapWidth(entry, width));
}

/// How wide the lines of a text `width` wide may be. AppKit breaks a word too
/// long for its line; unless `.overflowWrap` asks for it, CSS lets it stick
/// out.
fn wrapWidth(entry: *Entry, width: f32) f32 {
    return @max(1, if (entry.resolved.text.breaks_words) width else @max(width, longestWord(entry)));
}

/// The longest word's width.
fn narrowestText(context: *anyopaque) f32 {
    const entry: *Entry = @ptrCast(@alignCast(context));
    if (entry.resolved.text.ellipsis) return 0;
    if (entry.resolved.text.nowrap) return measureText(context, null).w;
    if (entry.resolved.text.narrower_than_words) return @min(entry.resolved.text.size, longestWord(entry));
    return longestWord(entry);
}

fn longestWord(entry: *Entry) f32 {
    if (entry.word_width) |width| return width;
    var widest: f32 = 0;
    const attributes = attributesOf(entry.resolved.text);
    var words = std.mem.tokenizeAny(u8, entry.text, " \n\t");
    while (words.next()) |word| {
        // A line may also break after a hyphen between letters.
        var from: usize = 0;
        for (word, 1..) |c, end| {
            const breaks = c == '-' and end > 1 and end < word.len and !std.ascii.isDigit(word[end]) and word[end] != '-';
            if (!breaks and end < word.len) continue;
            const size = send(objc.Size, objc.string(word[from..end]), "sizeWithAttributes:", .{attributes});
            widest = @max(widest, @as(f32, @floatCast(@ceil(size.width))));
            from = end;
        }
    }
    entry.word_width = widest;
    return widest;
}

// ── SVG ─────────────────────────────────────────────────────────────────────

/// Makes the entry's image, if what it shows or its colours changed.
fn updateImage(entry: *Entry) !void {
    const node = entry.node;
    const source = if (node.type == .Svg) node.text orelse "" else fileAt(node.href orelse "") orelse "";
    const look = entry.resolved;
    const theme = if (Native.currentTheme()) |current| current.name else "";

    var hasher: std.hash.Wyhash = .init(0);
    hasher.update(source);
    hasher.update(theme);
    for ([_]?Rgba{ look.text.color, look.fill, look.stroke }) |color| {
        if (color) |c| hasher.update(&std.mem.toBytes([4]f32{ @floatFromInt(c.r), @floatFromInt(c.g), @floatFromInt(c.b), c.a })) else hasher.update("none");
    }
    const wanted = hasher.final();
    if (entry.drawn_for == wanted) return;
    entry.drawn_for = wanted;
    entry.painted = null;
    if (entry.image) |old| objc.release(old);
    entry.image = null;
    entry.drawing = null;
    if (source.len == 0) return;

    const drawing = try svg.prepare(host.scratch.allocator(), source, .{
        .color = svgColor(look.text.color),
        .fill = if (look.fill) |color| svgColor(color) else null,
        .stroke = if (look.stroke) |color| svgColor(color) else null,
        .on_root = node.type == .Svg,
    }, .{ .find = themeVariable }) orelse return reportOnce("no svg", "{s} has no <svg> to show", .{node.uuid});
    const data = send(id, objc.class("NSData"), "dataWithBytes:length:", .{ drawing.markup.ptr, drawing.markup.len });
    const made = send(id, objc.class("NSImage"), "alloc", .{});
    entry.image = send(?id, made, "initWithData:", .{data}) orelse return reportOnce("bad svg", "the SVG of {s} cannot be read", .{node.uuid});
    entry.drawing = drawing;
    // Its markup goes with this render.
    entry.drawing.?.markup = "";
}

fn svgColor(color: Rgba) svg.Color {
    return .{ .r = color.r, .g = color.g, .b = color.b, .a = color.a };
}

fn fileAt(path: []const u8) ?[]const u8 {
    for (host.files) |file| if (std.mem.eql(u8, file.path, path)) return file.data;
    if (host.reported.contains(path)) return null;
    // The path is gone after this render.
    const key = host.icon_arena.allocator().dupe(u8, path) catch return null;
    reportOnce(key, "\"{s}\" is not in the app; add it to `files` of addMacApp in build.zig", .{path});
    return null;
}

/// What the page template's CSS would find for `--name`: a colour of the
/// theme is its three numbers.
fn themeVariable(_: *const anyopaque, name: []const u8) ?[]const u8 {
    const theme = Native.currentTheme() orelse return null;
    inline for (@typeInfo(@TypeOf(theme.theme)).@"struct".fields) |field| {
        if (std.mem.eql(u8, field.name, name)) switch (field.type) {
            []const u8 => return @field(theme.theme, field.name),
            Vapor.Types.Color => switch (@field(theme.theme, field.name)) {
                .Literal => |c| return std.fmt.allocPrint(host.scratch.allocator(), "{d},{d},{d}", .{ c.r, c.g, c.b }) catch null,
                .Thematic => return null,
            },
            else => return null,
        };
    }
    return null;
}

/// The size of the entry's SVG with `room` for it. An `Svg` is the drawing, so
/// the size it was given is the drawing's; a `Graphic` is a box around one.
fn drawingSize(entry: *const Entry, room: ?f32) svg.Drawing.Size {
    const drawing = entry.drawing orelse return .{ .w = 0, .h = 0 };
    if (entry.node.type == .Graphic) return drawing.size(null, null, room);
    const box = entry.resolved.layout;
    const width: ?f32 = switch (box.width) {
        // Decided before its content is measured.
        .px, .percent => room,
        else => null,
    };
    const height: ?f32 = switch (box.height) {
        .px => |h| @max(0, h - box.padding.top - box.padding.bottom - box.border.top - box.border.bottom),
        else => null,
    };
    return drawing.size(width, height, room);
}

fn measureImage(context: *anyopaque, room: ?f32) layout.Size {
    const size = drawingSize(@ptrCast(@alignCast(context)), room);
    return .{ .w = size.w, .h = size.h };
}

fn narrowestImage(context: *anyopaque) f32 {
    const entry: *const Entry = @ptrCast(@alignCast(context));
    if (entry.node.type == .Graphic) return 0;
    if (entry.resolved.layout.width == .px) return entry.resolved.layout.width.px;
    return if (entry.drawing) |drawing| drawing.width orelse 0 else 0;
}

fn drawImage(entry: *const Entry, area: layout.Rect) void {
    const image = entry.image orelse return;
    const drawing = entry.drawing orelse return;
    var into = area;
    if (entry.node.type == .Graphic) {
        // Aligned as the only child of its box.
        const size = drawingSize(entry, area.w);
        into.w = size.w;
        into.h = size.h;
        const box = entry.resolved.layout;
        if (entry.resolved.is_flex) {
            const row = box.direction == .row;
            const along: f32 = switch (box.justify) {
                .start, .between => 0,
                .center, .evenly => 0.5,
                .end => 1,
            };
            const across: f32 = switch (box.align_items) {
                .start, .stretch => 0,
                .center => 0.5,
                .end => 1,
            };
            into.x += (area.w - size.w) * (if (row) along else across);
            into.y += (area.h - size.h) * (if (row) across else along);
        }
    }
    const natural = send(objc.Size, image, "size", .{});
    const w: f32 = @floatCast(natural.width);
    const h: f32 = @floatCast(natural.height);
    if (w <= 0 or h <= 0) return;
    if (drawing.view_box == null) {
        // Nothing says how to scale it.
        into.w = w;
        into.h = h;
    } else if (!drawing.stretches) {
        const scale = @min(into.w / w, into.h / h);
        into.x += (into.w - w * scale) / 2;
        into.y += (into.h - h * scale) / 2;
        into.w = w * scale;
        into.h = h * scale;
    }
    const over: usize = 2;
    send(void, image, "drawInRect:fromRect:operation:fraction:respectFlipped:hints:", .{
        rectOf(into.x, into.y, into.w, into.h), objc.Rect{}, over, @as(f64, 1), objc.yes, @as(?id, null),
    });
}

// ── Text fields ─────────────────────────────────────────────────────────────

fn isSecure(node: *const UINode) bool {
    const params = node.text_field_params orelse return false;
    return params.* == .password;
}

fn makeField(entry: *Entry) !void {
    const methods = [_]objc.Method{
        .{ .name = "becomeFirstResponder", .implementation = if (entry.secure) &secureFieldFocused else &fieldFocused, .types = "B@:" },
    };
    const made = if (entry.secure)
        objc.subclass("VaporSecureTextField", "NSSecureTextField", &methods)
    else
        objc.subclass("VaporTextField", "NSTextField", &methods);
    const field = send(id, made, "new", .{});
    send(void, field, "setBezeled:", .{objc.no});
    send(void, field, "setBordered:", .{objc.no});
    send(void, field, "setDrawsBackground:", .{objc.no});
    send(void, field, "setFocusRingType:", .{@as(usize, 1)});
    const cell = send(id, field, "cell", .{});
    send(void, cell, "setUsesSingleLineMode:", .{objc.yes});
    send(void, cell, "setScrollable:", .{objc.yes});
    send(void, field, "setDelegate:", .{host.delegate});
    send(void, entry.view, "addSubview:", .{field});
    entry.inner = field;
    try host.by_view.put(gpa, @intFromPtr(field), entry);
}

/// The value the app gives the field, if it gives one, and the one it starts
/// with.
fn fieldValues(node: *const UINode, buffer: *[128]u8) struct { value: ?[]const u8, default: ?[]const u8 } {
    const params = node.text_field_params orelse return .{ .value = null, .default = null };
    switch (params.*) {
        inline .int, .float => |numeric| return .{
            .value = if (numeric.value) |value| std.fmt.bufPrint(buffer[0..64], "{d}", .{value}) catch null else null,
            .default = if (numeric.default) |default| std.fmt.bufPrint(buffer[64..], "{d}", .{default}) catch null else null,
        },
        inline else => |text| return .{
            .value = if (text.value_ptr) |pointer| pointer[0..text.value_len] else null,
            .default = if (text.default_ptr) |pointer| pointer[0..text.default_len] else null,
        },
    }
}

fn updateField(entry: *Entry) !void {
    const field = entry.inner.?;
    const text = entry.resolved.text;
    if (entry.attributes == null or !std.meta.eql(entry.attributes.?, text)) {
        send(void, field, "setFont:", .{fontOf(text)});
        send(void, field, "setTextColor:", .{nsColor(text.color)});
        entry.attributes = text;
    }
    var buffer: [128]u8 = undefined;
    const values = fieldValues(entry.node, &buffer);
    // In vapor the default is the field's placeholder.
    if (values.default) |placeholder| {
        // Browsers draw it in the field's own colour, half as strong.
        var faint = text;
        faint.color.a *= 0.5;
        const attributes = send(id, objc.class("NSMutableDictionary"), "dictionary", .{});
        set(attributes, NSFontAttributeName, fontOf(faint));
        set(attributes, NSForegroundColorAttributeName, nsColor(faint.color));
        const made = send(id, objc.class("NSAttributedString"), "alloc", .{});
        const string = send(id, made, "initWithString:attributes:", .{ objc.string(placeholder), attributes });
        defer objc.release(string);
        send(void, field, "setPlaceholderAttributedString:", .{string});
    }

    // Only a value the app changed is written, so typing is never undone by a
    // render that gives the same one again.
    const value = values.value orelse return;
    if (entry.has_text and std.mem.eql(u8, entry.text, value)) return;
    const copy = try gpa.dupe(u8, value);
    gpa.free(entry.text);
    entry.text = copy;
    entry.has_text = true;
    if (std.mem.eql(u8, fieldText(field), value)) return;
    host.setting_text = true;
    defer host.setting_text = false;
    send(void, field, "setStringValue:", .{objc.string(value)});
}

fn fieldText(field: id) []const u8 {
    return objc.utf8Of(send(id, field, "stringValue", .{}));
}

fn fieldHeight(entry: *Entry) f32 {
    const size = send(objc.Size, entry.inner.?, "intrinsicContentSize", .{});
    return @floatCast(@ceil(size.height));
}

fn measureField(context: *anyopaque, _: ?f32) layout.Size {
    const entry: *Entry = @ptrCast(@alignCast(context));
    // About the 20 characters a browser makes room for.
    return .{ .w = @ceil(entry.resolved.text.size * 10), .h = fieldHeight(entry) };
}

fn narrowestField(_: *anyopaque) f32 {
    return 0;
}

/// Puts the field inside its box's padding, in the middle of the height.
fn placeField(entry: *Entry) void {
    const frame = entry.box.frame;
    const box = entry.resolved.layout;
    const left = box.padding.left + box.border.left;
    const right = box.padding.right + box.border.right;
    const top = box.padding.top + box.border.top;
    const bottom = box.padding.bottom + box.border.bottom;
    const height = fieldHeight(entry);
    const room = @max(0, frame.h - top - bottom);
    // NSTextField keeps 2 points on each side of its text.
    setFrame(entry.inner.?, .{
        .x = left - 2,
        .y = top + @round((room - height) / 2),
        .w = @max(0, frame.w - left - right) + 4,
        .h = height,
    });
}

// ── Events ──────────────────────────────────────────────────────────────────

const EventType = Vapor.Types.EventType;
const EventData = lib.Event.NativeData;

fn entryOf(view: ?id) ?*Entry {
    return host.by_view.get(@intFromPtr(view orelse return null));
}

/// Sends an event to the element and then its ancestors.
fn bubble(node: *UINode, event_type: EventType, data: EventData) void {
    var target: ?*UINode = node;
    while (target) |current| : (target = current.parent) _ = Native.dispatch(current, event_type, data);
}

const MouseData = struct {
    numbers: [2]EventData.Number,

    fn read(event: id) MouseData {
        const in_window = send(objc.Point, event, "locationInWindow", .{});
        const at = send(objc.Point, host.content, "convertPoint:fromView:", .{ in_window, @as(?id, null) });
        return .{ .numbers = .{
            .{ .name = "clientX", .value = @floatCast(at.x) },
            .{ .name = "clientY", .value = @floatCast(at.y) },
        } };
    }

    fn data(self: *const MouseData, event: id) EventData {
        const flags = send(usize, event, "modifierFlags", .{});
        return .{
            .numbers = &self.numbers,
            .shift = flags & (1 << 17) != 0,
            .ctrl = flags & (1 << 18) != 0,
            .alt = flags & (1 << 19) != 0,
            .meta = flags & (1 << 20) != 0,
        };
    }
};

fn mouseDown(view: id, _: objc.Sel, event: id) callconv(.c) void {
    // A click beside a text field ends typing, as in a browser.
    _ = send(objc.BOOL, host.window, "makeFirstResponder:", .{@as(?id, null)});
    const entry = entryOf(view) orelse return;
    host.pressed = view;
    const mouse: MouseData = .read(event);
    bubble(entry.node, .mousedown, mouse.data(event));
    bubble(entry.node, .pointerdown, mouse.data(event));
}

fn mouseUp(view: id, _: objc.Sel, event: id) callconv(.c) void {
    const pressed = host.pressed;
    host.pressed = null;
    const entry = entryOf(view) orelse return;
    const mouse: MouseData = .read(event);
    bubble(entry.node, .mouseup, mouse.data(event));
    bubble(entry.node, .pointerup, mouse.data(event));
    if (pressed != view) return;

    const at = send(objc.Point, view, "convertPoint:fromView:", .{ send(objc.Point, event, "locationInWindow", .{}), @as(?id, null) });
    const size = send(objc.Rect, view, "bounds", .{}).size;
    if (at.x < 0 or at.y < 0 or at.x > size.width or at.y > size.height) return;
    _ = Native.click(entry.node, mouse.data(event));
    if (send(isize, event, "clickCount", .{}) == 2) bubble(entry.node, .dblclick, mouse.data(event));
}

fn mouseEntered(view: id, _: objc.Sel, event: id) callconv(.c) void {
    hover(view, event, true);
}

fn mouseExited(view: id, _: objc.Sel, event: id) callconv(.c) void {
    hover(view, event, false);
}

fn hover(view: id, event: id, inside: bool) void {
    const entry = entryOf(view) orelse return;
    if (entry.hovered == inside) return;
    entry.hovered = inside;
    const mouse: MouseData = .read(event);
    const types: []const EventType = if (inside)
        &.{ .pointerenter, .mouseenter, .pointerover, .mouseover }
    else
        &.{ .pointerleave, .mouseleave, .pointerout, .mouseout };
    for (types) |event_type| _ = Native.dispatch(entry.node, event_type, mouse.data(event));
    if (!entry.resolved.has_hover) return;
    show() catch |err| log.err("could not show the hover style: {t}", .{err});
}

fn wantsHover(entry: *const Entry) bool {
    if (entry.resolved.has_hover) return true;
    const handlers = entry.node.event_handlers orelse return false;
    for (handlers.handlers.items) |handler| switch (handler.event_type) {
        .pointerenter, .mouseenter, .pointerover, .mouseover, .pointerleave, .mouseleave, .pointerout, .mouseout => return true,
        else => {},
    };
    return false;
}

fn updateTrackingAreas(view: id, _: objc.Sel) callconv(.c) void {
    objc.sendSuper(void, view, "NSView", "updateTrackingAreas");
    const old = send(id, send(id, view, "trackingAreas", .{}), "copy", .{});
    defer objc.release(old);
    for (0..send(usize, old, "count", .{})) |i| {
        send(void, view, "removeTrackingArea:", .{send(id, old, "objectAtIndex:", .{i})});
    }
    const entry = entryOf(view) orelse return;
    if (!wantsHover(entry)) return;
    const entered_and_exited: usize = 0x01;
    const active_in_key_window: usize = 0x20;
    const in_visible_rect: usize = 0x200;
    const area = send(id, send(id, objc.class("NSTrackingArea"), "alloc", .{}), "initWithRect:options:owner:userInfo:", .{
        objc.Rect{}, entered_and_exited | active_in_key_window | in_visible_rect, view, @as(?id, null),
    });
    defer objc.release(area);
    send(void, view, "addTrackingArea:", .{area});
}

fn resetCursorRects(view: id, _: objc.Sel) callconv(.c) void {
    const entry = entryOf(view) orelse return;
    if (!entry.resolved.box.pointer) return;
    const hand = send(id, objc.class("NSCursor"), "pointingHandCursor", .{});
    send(void, view, "addCursorRect:cursor:", .{ send(objc.Rect, view, "bounds", .{}), hand });
}

/// The deepest view at `point`, which is in the superview's coordinates.
/// Unlike AppKit's, it finds children outside their parent's bounds, where
/// absolute boxes may be, and passes text to the element around it.
fn hitTest(view: id, _: objc.Sel, point: objc.Point) callconv(.c) ?id {
    if (objc.isYes(send(objc.BOOL, view, "isHidden", .{}))) return null;
    const parent = send(?id, view, "superview", .{});
    const at = send(objc.Point, view, "convertPoint:fromView:", .{ point, parent });
    const size = send(objc.Rect, view, "bounds", .{}).size;
    const inside = at.x >= 0 and at.y >= 0 and at.x < size.width and at.y < size.height;
    const entry = entryOf(view);
    if (!inside) if (entry) |e| if (e.resolved.box.clip) return null;

    const subviews = send(id, view, "subviews", .{});
    var i = send(usize, subviews, "count", .{});
    while (i > 0) {
        i -= 1;
        const subview = send(id, subviews, "objectAtIndex:", .{i});
        if (send(?id, subview, "hitTest:", .{at})) |found| return found;
    }
    if (!inside) return null;
    if (entry) |e| if (e.kind == .text and e.node.event_handlers == null) return null;
    return view;
}

fn isPressable(view: id) bool {
    const entry = entryOf(view) orelse return false;
    return style.isButton(entry.node.type) or style.isLink(entry.node.type);
}

fn acceptsFirstResponder(view: id, _: objc.Sel) callconv(.c) objc.BOOL {
    return objc.boolean(isPressable(view));
}

fn keyDown(view: id, _: objc.Sel, event: id) callconv(.c) void {
    const entry = entryOf(view) orelse return;
    const key = objc.utf8Of(send(id, event, "charactersIgnoringModifiers", .{}));
    if (std.mem.eql(u8, key, " ") or std.mem.eql(u8, key, "\r")) {
        _ = Native.click(entry.node, .{});
    } else if (send(?id, view, "nextResponder", .{})) |next| {
        send(void, next, "keyDown:", .{event});
    }
}

fn accessibilityPress(view: id, _: objc.Sel) callconv(.c) objc.BOOL {
    const entry = entryOf(view) orelse return objc.no;
    return objc.boolean(Native.click(entry.node, .{}));
}

fn focusRingBounds(view: id, _: objc.Sel) callconv(.c) objc.Rect {
    return send(objc.Rect, view, "bounds", .{});
}

fn drawFocusRing(view: id, _: objc.Sel) callconv(.c) void {
    const entry = entryOf(view) orelse return;
    const size = send(objc.Rect, view, "bounds", .{}).size;
    send(void, roundedPath(0, 0, size.width, size.height, entry.resolved.box.radius), "fill", .{});
}

fn fieldFocused(field: id, _: objc.Sel) callconv(.c) objc.BOOL {
    return focused(field, objc.sendSuper(objc.BOOL, field, "NSTextField", "becomeFirstResponder"));
}

fn secureFieldFocused(field: id, _: objc.Sel) callconv(.c) objc.BOOL {
    return focused(field, objc.sendSuper(objc.BOOL, field, "NSSecureTextField", "becomeFirstResponder"));
}

fn focused(field: id, accepted: objc.BOOL) objc.BOOL {
    if (objc.isYes(accepted)) if (entryOf(field)) |entry| {
        _ = Native.dispatch(entry.node, .focus, .{ .value = fieldText(field) });
    };
    return accepted;
}

// ── The delegate: the application's, the window's and the text fields' ──────

fn makeDelegateClass() objc.Class {
    return objc.subclass("VaporDelegate", "NSObject", &.{
        .{ .name = "applicationShouldTerminateAfterLastWindowClosed:", .implementation = &quitsWithWindow, .types = "B@:@" },
        .{ .name = "windowDidResize:", .implementation = &windowResized, .types = "v@:@" },
        .{ .name = "controlTextDidChange:", .implementation = &textChanged, .types = "v@:@" },
        .{ .name = "controlTextDidEndEditing:", .implementation = &textEnded, .types = "v@:@" },
        .{ .name = "control:textView:doCommandBySelector:", .implementation = &textCommand, .types = "B@:@@:" },
    });
}

fn quitsWithWindow(_: id, _: objc.Sel, _: id) callconv(.c) objc.BOOL {
    return objc.yes;
}

fn windowResized(_: id, _: objc.Sel, _: id) callconv(.c) void {
    // The first resize comes from making the window, before there is a page.
    if (Native.host == null or host.history.current().len == 0) return;
    render() catch |err| log.err("could not render {s}: {t}", .{ host.history.current(), err });
}

fn textChanged(_: id, _: objc.Sel, notification: id) callconv(.c) void {
    if (host.setting_text) return;
    const field = send(id, notification, "object", .{});
    const entry = entryOf(field) orelse return;
    const value = fieldText(field);
    // What was typed counts as given: only a different value replaces it.
    if (entry.has_text) {
        const copy = gpa.dupe(u8, value) catch return;
        gpa.free(entry.text);
        entry.text = copy;
    }
    _ = Native.dispatch(entry.node, .input, .{ .value = value });
}

fn textEnded(_: id, _: objc.Sel, notification: id) callconv(.c) void {
    const field = send(id, notification, "object", .{});
    const entry = entryOf(field) orelse return;
    const value = fieldText(field);
    _ = Native.dispatch(entry.node, .change, .{ .value = value });
    _ = Native.dispatch(entry.node, .blur, .{ .value = value });
}

/// The keys a field does not type: Enter, Escape, Tab, the arrows.
fn textCommand(_: id, _: objc.Sel, field: id, _: id, command: objc.Sel) callconv(.c) objc.BOOL {
    const keys = [_]struct { [:0]const u8, []const u8 }{
        .{ "insertNewline:", "Enter" },
        .{ "cancelOperation:", "Escape" },
        .{ "insertTab:", "Tab" },
        .{ "moveUp:", "ArrowUp" },
        .{ "moveDown:", "ArrowDown" },
        .{ "deleteBackward:", "Backspace" },
    };
    const entry = entryOf(field) orelse return objc.no;
    for (keys) |key| {
        if (objc.sel(key[0]) != command) continue;
        const node = entry.node;
        bubble(node, .keydown, .{ .key = key[1], .value = fieldText(field) });
        if (!std.mem.eql(u8, key[1], "Enter")) return objc.no;
        submit(node);
        return objc.yes;
    }
    return objc.no;
}

/// Enter in a field submits the form it is in. `Event.formData` reads nothing
/// natively yet; bind the form's fields instead.
fn submit(node: *UINode) void {
    var target = node.parent;
    while (target) |current| : (target = current.parent) {
        if (current.type != .Form) continue;
        _ = Native.dispatch(current, .submit, .{});
        return;
    }
}

fn openUrl(url: []const u8) void {
    const target = send(?id, objc.class("NSURL"), "URLWithString:", .{objc.string(url)}) orelse return;
    const workspace = send(id, objc.class("NSWorkspace"), "sharedWorkspace", .{});
    _ = send(objc.BOOL, workspace, "openURL:", .{target});
}

// ── Views and drawing ───────────────────────────────────────────────────────

fn makeView() id {
    const class = objc.subclass("VaporView", "NSView", &.{
        .{ .name = "isFlipped", .implementation = &alwaysYes, .types = "B@:" },
        .{ .name = "acceptsFirstMouse:", .implementation = &alwaysYesWith, .types = "B@:@" },
        .{ .name = "acceptsFirstResponder", .implementation = &acceptsFirstResponder, .types = "B@:" },
        .{ .name = "drawRect:", .implementation = &drawRect, .types = "v@:{CGRect={CGPoint=dd}{CGSize=dd}}" },
        .{ .name = "hitTest:", .implementation = &hitTest, .types = "@@:{CGPoint=dd}" },
        .{ .name = "mouseDown:", .implementation = &mouseDown, .types = "v@:@" },
        .{ .name = "mouseUp:", .implementation = &mouseUp, .types = "v@:@" },
        .{ .name = "mouseEntered:", .implementation = &mouseEntered, .types = "v@:@" },
        .{ .name = "mouseExited:", .implementation = &mouseExited, .types = "v@:@" },
        .{ .name = "keyDown:", .implementation = &keyDown, .types = "v@:@" },
        .{ .name = "updateTrackingAreas", .implementation = &updateTrackingAreas, .types = "v@:" },
        .{ .name = "resetCursorRects", .implementation = &resetCursorRects, .types = "v@:" },
        .{ .name = "accessibilityPerformPress", .implementation = &accessibilityPress, .types = "B@:" },
        .{ .name = "focusRingMaskBounds", .implementation = &focusRingBounds, .types = "{CGRect={CGPoint=dd}{CGSize=dd}}@:" },
        .{ .name = "drawFocusRingMask", .implementation = &drawFocusRing, .types = "v@:" },
    });
    const view = send(id, class, "new", .{});
    send(void, view, "setWantsLayer:", .{objc.yes});
    return view;
}

fn alwaysYes(_: id, _: objc.Sel) callconv(.c) objc.BOOL {
    return objc.yes;
}

fn alwaysYesWith(_: id, _: objc.Sel, _: ?id) callconv(.c) objc.BOOL {
    return objc.yes;
}

fn rectOf(x: f64, y: f64, w: f64, h: f64) objc.Rect {
    return .{ .origin = .{ .x = x, .y = y }, .size = .{ .width = w, .height = h } };
}

/// An alpha past 1 is 1, as in CSS: themes write `.rgba(0, 0, 0, 255)`, which
/// AppKit would draw almost clear.
fn nsColor(color: Rgba) id {
    return send(id, objc.class("NSColor"), "colorWithSRGBRed:green:blue:alpha:", .{
        @as(f64, @floatFromInt(color.r)) / 255, @as(f64, @floatFromInt(color.g)) / 255, @as(f64, @floatFromInt(color.b)) / 255, @as(f64, std.math.clamp(color.a, 0, 1)),
    });
}

/// A rectangle with rounded corners: top left, top right, bottom right,
/// bottom left.
fn roundedPath(x: f64, y: f64, w: f64, h: f64, radius: [4]f32) id {
    const path = send(id, objc.class("NSBezierPath"), "bezierPath", .{});
    // As in CSS, corners too large for the box shrink together.
    var fit: f64 = 1;
    const sides = [_]struct { f64, f64 }{
        .{ w, radius[0] + radius[1] }, .{ h, radius[1] + radius[2] },
        .{ w, radius[2] + radius[3] }, .{ h, radius[3] + radius[0] },
    };
    for (sides) |side| if (side[1] > side[0]) {
        fit = @min(fit, side[0] / side[1]);
    };
    const corners = [_]objc.Point{ .{ .x = x, .y = y }, .{ .x = x + w, .y = y }, .{ .x = x + w, .y = y + h }, .{ .x = x, .y = y + h } };
    send(void, path, "moveToPoint:", .{objc.Point{ .x = x + radius[0] * fit, .y = y }});
    for (1..5) |i| {
        const corner = corners[i % 4];
        const next = corners[(i + 1) % 4];
        send(void, path, "appendBezierPathWithArcFromPoint:toPoint:radius:", .{ corner, next, radius[i % 4] * fit });
    }
    send(void, path, "closePath", .{});
    return path;
}

fn drawRect(view: id, _: objc.Sel, _: objc.Rect) callconv(.c) void {
    const entry = entryOf(view) orelse return;
    const box = entry.resolved.box;
    const bounds = send(objc.Rect, view, "bounds", .{});
    const size = bounds.size;
    if (box.background) |color| if (color.a > 0) {
        send(void, nsColor(color), "set", .{});
        send(void, roundedPath(0, 0, size.width, size.height, box.radius), "fill", .{});
    };

    const border = box.border;
    if (border.top + border.right + border.bottom + border.left > 0 and box.border_color.a > 0) {
        // Between the outer edge and the same shape inside the border.
        const path = roundedPath(0, 0, size.width, size.height, box.radius);
        const inner_w = size.width - border.left - border.right;
        const inner_h = size.height - border.top - border.bottom;
        if (inner_w > 0 and inner_h > 0) {
            const inner_radius = [4]f32{
                @max(0, box.radius[0] - @max(border.left, border.top)),
                @max(0, box.radius[1] - @max(border.right, border.top)),
                @max(0, box.radius[2] - @max(border.right, border.bottom)),
                @max(0, box.radius[3] - @max(border.left, border.bottom)),
            };
            send(void, path, "appendBezierPath:", .{roundedPath(border.left, border.top, inner_w, inner_h, inner_radius)});
            send(void, path, "setWindingRule:", .{@as(usize, 1)});
        }
        send(void, nsColor(box.border_color), "set", .{});
        send(void, path, "fill", .{});
    }

    if (entry.kind == .image) {
        const padding = entry.resolved.layout.padding;
        const left = padding.left + border.left;
        const top = padding.top + border.top;
        return drawImage(entry, .{
            .x = left,
            .y = top,
            .w = @as(f32, @floatCast(size.width)) - left - padding.right - border.right,
            .h = @as(f32, @floatCast(size.height)) - top - padding.bottom - border.bottom,
        });
    }
    if (entry.kind != .text) return;
    const attributed = entry.attributed orelse return;
    const padding = entry.resolved.layout.padding;
    const width: f32 = @floatCast(size.width - padding.left - padding.right - border.left - border.right);
    const area = rectOf(
        padding.left + border.left,
        padding.top + border.top,
        // Not cut off when it may not wrap.
        if (entry.resolved.text.nowrap and !entry.resolved.text.ellipsis) 1e7 else if (entry.resolved.text.ellipsis) width else wrapWidth(entry, width),
        size.height - padding.top - padding.bottom - border.top - border.bottom,
    );
    const options = uses_line_fragment_origin | (if (entry.resolved.text.ellipsis) truncates_last_line else 0);
    send(void, attributed, "drawWithRect:options:context:", .{ area, options, @as(?id, null) });
}

/// The menu bar: Quit, and the editing commands text fields rely on.
fn addMenu(app: id, title: []const u8) void {
    const bar = send(id, objc.new("NSMenu"), "autorelease", .{});
    const application = addSubmenu(bar, "");
    var buffer: [256]u8 = undefined;
    addItem(application, std.fmt.bufPrint(&buffer, "Hide {s}", .{title}) catch "Hide", "hide:", "h");
    addItem(application, std.fmt.bufPrint(&buffer, "Quit {s}", .{title}) catch "Quit", "terminate:", "q");
    const edit = addSubmenu(bar, "Edit");
    addItem(edit, "Undo", "undo:", "z");
    addItem(edit, "Redo", "redo:", "Z");
    addItem(edit, "Cut", "cut:", "x");
    addItem(edit, "Copy", "copy:", "c");
    addItem(edit, "Paste", "paste:", "v");
    addItem(edit, "Select All", "selectAll:", "a");
    const window = addSubmenu(bar, "Window");
    addItem(window, "Minimize", "performMiniaturize:", "m");
    addItem(window, "Close", "performClose:", "w");
    send(void, app, "setMainMenu:", .{bar});
}

fn addSubmenu(bar: id, title: []const u8) id {
    const item = send(id, objc.new("NSMenuItem"), "autorelease", .{});
    const menu = send(id, send(id, send(id, objc.class("NSMenu"), "alloc", .{}), "initWithTitle:", .{objc.string(title)}), "autorelease", .{});
    send(void, item, "setSubmenu:", .{menu});
    send(void, bar, "addItem:", .{item});
    return menu;
}

fn addItem(menu: id, title: []const u8, action: [:0]const u8, key: []const u8) void {
    _ = send(id, menu, "addItemWithTitle:action:keyEquivalent:", .{ objc.string(title), objc.sel(action), objc.string(key) });
}

fn reportOnce(what: []const u8, comptime format: []const u8, args: anytype) void {
    const found = host.reported.getOrPut(gpa, what) catch return;
    if (!found.found_existing) log.warn(format, args);
}

// ── For tests ───────────────────────────────────────────────────────────────

/// Drives the window from a test: what a person would see and do, sent
/// through AppKit's own event path. Call `start` first and `stop` after.
pub const testing = struct {
    extern "c" const kCFRunLoopDefaultMode: *anyopaque;
    extern "c" fn CFRunLoopRunInMode(mode: *anyopaque, seconds: f64, return_after_source: u8) i32;

    /// Lets the main run loop do the renders events asked for, as it does in
    /// a running app.
    pub fn settle() !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        var turns: usize = 0;
        while (host.render_queued.load(.acquire)) : (turns += 1) {
            if (turns == 100) return error.NeverSettles;
            _ = CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, 1);
        }
    }

    /// Lets the main run loop work, for timers and requests, until `done`.
    pub fn waitUntil(done: *const fn () bool) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        var turns: usize = 0;
        while (!done()) : (turns += 1) {
            if (turns == 250) return error.NeverHappens;
            _ = CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, 1);
        }
        try settle();
    }

    /// What the app copied, if anything. Valid until the next call.
    pub fn copied() ?[]const u8 {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const S = struct {
            var buffer: [1024]u8 = undefined;
        };
        return std.fmt.bufPrint(&S.buffer, "{s}", .{services.copiedText() orelse return null}) catch null;
    }

    fn find(element: []const u8) !*Entry {
        return host.entries.get(element) orelse error.ElementNotFound;
    }

    pub fn exists(element: []const u8) bool {
        return host.entries.contains(element);
    }

    /// Whether the element is in the window; a hidden one exists, but is not.
    pub fn visible(element: []const u8) bool {
        const entry = host.entries.get(element) orelse return false;
        return objc.isYes(send(objc.BOOL, entry.view, "isDescendantOf:", .{host.content}));
    }

    /// The element's box in the window's coordinates, from the top left.
    pub fn frame(element: []const u8) !layout.Rect {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const entry = try find(element);
        const bounds = send(objc.Rect, entry.view, "bounds", .{});
        const at = send(objc.Rect, host.content, "convertRect:fromView:", .{ bounds, entry.view });
        return .{ .x = @floatCast(at.origin.x), .y = @floatCast(at.origin.y), .w = @floatCast(at.size.width), .h = @floatCast(at.size.height) };
    }

    /// The text on screen in a text element, or typed in a field. Valid until
    /// the next event.
    pub fn text(element: []const u8) ![]const u8 {
        const entry = try find(element);
        if (entry.kind != .field) return entry.text;
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const S = struct {
            var buffer: [1024]u8 = undefined;
        };
        return std.fmt.bufPrint(&S.buffer, "{s}", .{fieldText(entry.inner.?)});
    }

    /// Presses and releases the mouse in the middle of the element. What is
    /// on top there gets the click.
    pub fn click(element: []const u8) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const box = try frame(element);
        const center: objc.Point = .{ .x = box.x + box.w / 2, .y = box.y + box.h / 2 };
        const in_window = send(objc.Point, host.content, "convertPoint:toView:", .{ center, @as(?id, null) });
        const target = send(?id, host.content, "hitTest:", .{in_window}) orelse return error.NothingThere;
        const left_down: usize = 1;
        const left_up: usize = 2;
        for ([_]usize{ left_down, left_up }) |event_type| {
            const event = send(id, objc.class("NSEvent"), "mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:", .{
                event_type,     in_window,     @as(usize, 0), @as(f64, 0), send(isize, host.window, "windowNumber", .{}),
                @as(?id, null), @as(isize, 0), @as(isize, 1), @as(f32, 1),
            });
            if (event_type == left_down) send(void, target, "mouseDown:", .{event}) else send(void, target, "mouseUp:", .{event});
        }
        try settle();
    }

    /// Replaces what is in the field with `value`, as typing it would.
    pub fn enter(element: []const u8, value: []const u8) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const entry = try find(element);
        const field = entry.inner orelse return error.NotATextField;
        send(void, field, "selectText:", .{@as(?id, null)});
        const editor = send(?id, field, "currentEditor", .{}) orelse return error.NotEditing;
        send(void, editor, "insertText:", .{objc.string(value)});
        try settle();
    }

    /// Presses Enter in the field.
    pub fn pressEnter(element: []const u8) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const entry = try find(element);
        const editor = send(?id, entry.inner orelse return error.NotATextField, "currentEditor", .{}) orelse return error.NotEditing;
        send(void, editor, "doCommandBySelector:", .{objc.sel("insertNewline:")});
        try settle();
    }

    pub fn setHovered(element: []const u8, inside: bool) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const entry = try find(element);
        entry.hovered = inside;
        try show();
    }

    pub fn resize(width: f64, height: f64) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        send(void, host.window, "setContentSize:", .{objc.Size{ .width = width, .height = height }});
        try settle();
    }

    pub fn path() []const u8 {
        return host.history.current();
    }

    /// The colour drawn at a point of the window, from the top left.
    pub fn colorAt(x: f64, y: f64) !Rgba {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const bounds = send(objc.Rect, host.content, "bounds", .{});
        const image = send(?id, host.content, "bitmapImageRepForCachingDisplayInRect:", .{bounds}) orelse return error.NoImage;
        send(void, host.content, "cacheDisplayInRect:toBitmapImageRep:", .{ bounds, image });
        const scale = @as(f64, @floatFromInt(send(isize, image, "pixelsWide", .{}))) / bounds.size.width;
        const raw = send(?id, image, "colorAtX:y:", .{ @as(isize, @intFromFloat(x * scale)), @as(isize, @intFromFloat(y * scale)) }) orelse return error.OutsideTheWindow;
        const space = send(id, objc.class("NSColorSpace"), "sRGBColorSpace", .{});
        const color = send(?id, raw, "colorUsingColorSpace:", .{space}) orelse return error.NoColor;
        return .{ .r = byte(color, "redComponent"), .g = byte(color, "greenComponent"), .b = byte(color, "blueComponent"), .a = @floatCast(send(f64, color, "alphaComponent", .{})) };
    }

    fn byte(color: id, comptime part: [:0]const u8) u8 {
        return @intFromFloat(@round(std.math.clamp(send(f64, color, part, .{}), 0, 1) * 255));
    }

    /// How opaque AppKit draws `color`.
    pub fn opacityOf(color: Rgba) f64 {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        return send(f64, nsColor(color), "alphaComponent", .{});
    }

    /// Writes a PNG of the window's content to `file`.
    pub fn snapshot(file: []const u8) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const bounds = send(objc.Rect, host.content, "bounds", .{});
        const image = send(?id, host.content, "bitmapImageRepForCachingDisplayInRect:", .{bounds}) orelse return error.NoImage;
        send(void, host.content, "cacheDisplayInRect:toBitmapImageRep:", .{ bounds, image });
        const png: usize = 4;
        const empty = send(id, objc.class("NSDictionary"), "dictionary", .{});
        const data = send(?id, image, "representationUsingType:properties:", .{ png, empty }) orelse return error.NoImage;
        if (!objc.isYes(send(objc.BOOL, data, "writeToFile:atomically:", .{ objc.string(file), objc.yes }))) return error.CouldNotWrite;
    }
};
