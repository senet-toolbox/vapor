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
const motion = @import("motion.zig");
const objc = @import("macos/objc.zig");
const services = @import("macos/services.zig");
const Icons = @import("icons.zig").Icons;
const fonts = @import("macos/fonts.zig");
const painting = @import("macos/paint.zig");
const rectOf = painting.rectOf;
const nsColor = painting.nsColor;
const roundedPath = painting.roundedPath;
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
    /// What `Vapor.fetch` of a path, such as "/api/users", is sent to. The app's
    /// requests carry the `Origin` of a page there, as a browser's would.
    base_url: ?[]const u8 = null,
    /// Font files (TTF, OTF, WOFF or WOFF2), for `.fontFamily` and icons.
    fonts: []const []const u8 = &.{},
    /// The `font-family` of texts that name none; null is the system font.
    font_family: ?[]const u8 = null,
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
pub fn run(given: Options) !void {
    var options = given;
    if (std.c.getenv(restart_path)) |path| if (path[0] != 0) {
        options.path = try gpa.dupe(u8, std.mem.span(path));
        _ = setenv(restart_path, "", 1);
    };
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
    /// Where it was last placed in the window, before any scrolling.
    origin: objc.Point = .{ .x = 0, .y = 0 },
    /// The size of its box, when its text sticks out of it: the view is as
    /// large as the text, or the rest would not be drawn.
    boxed: ?objc.Size = null,
    /// A view behind it with the shadows around the box.
    shadow: ?id = null,
    shadowed: ?Shadowed = null,
    /// An NSScrollView, or a text field.
    inner: ?id = null,
    /// The scroll view's document: a VaporView without an entry, or the
    /// NSTextView of a text area.
    document: ?id = null,
    secure: bool = false,

    resolved: style.Resolved = undefined,
    box: layout.Node = .{},
    painted: ?Painted = null,
    /// What the app set through its `Element`, over the style.
    forced: ?Forced = null,
    live: ?Live = null,
    /// Made once it has a transition or an animation.
    motion: ?*Motion = null,
    /// The exit animation's name in the string table.
    exit: u32 = no_name,
    parent: ?*Entry = null,
    /// `resolved` is from a render before this one.
    styled: bool = false,
    /// Its opacity in the last render, without `live`.
    rendered_opacity: f32 = 1,
    /// Text on screen, or the value the app last gave a field. Owned.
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
    /// Whether its view was last shown turned.
    turned: bool = false,
    word_width: ?f32 = null,
    /// Of a text area.
    caret: ?Rgba = null,
    undo: ?id = null,

    hovered: bool = false,
    /// The render that last had it.
    seen: u32 = 0,
    /// The mount hook it ran, and the hook for when it goes. 0 is none.
    mounted: u32 = 0,
    destroy: u32 = 0,
    /// The size its `.onResize` hook was last told, and which hook.
    told: ?struct { callback: u32, w: f32, h: f32 } = null,

    const Painted = struct { box: style.Box, text: ?style.Text };
    const Shadowed = struct { shadows: [4]style.Shadow, radius: [4]f32, w: f32, h: f32 };

    fn container(self: *const Entry) id {
        return self.document orelse self.view;
    }
};

/// Sizes and offsets an app set on an `Element`; what is null is the style's.
const Forced = struct {
    width: ?Size = null,
    height: ?Size = null,
    top: ?Size = null,
    right: ?Size = null,
    bottom: ?Size = null,
    left: ?Size = null,
    hidden: ?bool = null,

    const Values = Vapor.lib.Element.AttributesValues;
    const Size = @typeInfo(@FieldType(Values, "width")).optional.child;

    fn of(from: *const Values) Forced {
        return .{
            .width = from.width,
            .height = from.height,
            .top = from.top,
            .right = from.right,
            .bottom = from.bottom,
            .left = from.left,
            .hidden = if (from.flex_type) |display| display == .hidden else null,
        };
    }

    fn apply(self: *const Forced, to: *layout.Style, viewport: style.Viewport) void {
        inline for (.{ "width", "height", "top", "right", "bottom", "left" }) |side| {
            if (@field(self, side)) |size| {
                if (length(size, viewport)) |set_to| @field(to, side) = set_to;
            }
        }
        if (self.hidden) |hidden| to.hidden = hidden;
    }

    fn length(size: Size, viewport: style.Viewport) ?layout.Length {
        if (!style.areNumbers(.{size.value})) return null;
        return switch (size.unit) {
            .px => .{ .px = size.value },
            .percent => .{ .percent = size.value },
            .em, .rem => .{ .px = size.value * 16 },
            .vw => .{ .px = viewport.w * size.value / 100 },
            .vh => .{ .px = viewport.h * size.value / 100 },
            .deg, .none => null,
        };
    }
};

/// Where an app put an element, and how visible it made it, between renders.
const Live = struct {
    moved: ?[2]f32 = null,
    opacity: ?f32 = null,
    hidden: ?bool = null,
    /// In place of the style's `transition`.
    transition: ?motion.Timings = null,

    fn apply(self: *const Live, to: *style.Resolved) void {
        if (self.moved) |by| to.transform = .{ .x = by[0], .y = by[1], .origin = to.transform.origin };
        if (self.opacity) |opacity| to.box.opacity = opacity;
        if (self.hidden == true) to.box.opacity = 0;
    }
};

const no_name = style.no_name;

/// What of an entry changes over time.
const Motion = struct {
    transitions: motion.Transitions,
    /// What the app asked for, which the transitions go to.
    goal: style.Resolved,
    /// The element was not there or hidden, so it has nothing to come from.
    fresh: bool,
    /// The running animation's name in the string table, and when it began.
    animation: u32 = no_name,
    began: f64 = 0,
};

/// A picture of an element that is gone, while its exit animation plays. It is
/// above the page, and what was around the element closes up at once.
const Ghost = struct {
    entry: *Entry,
    animation: u32,
    began: f64 = 0,
    /// The shadow behind it, and itself.
    pictures: [2]?Picture = .{ null, null },
    /// Where it was in the window, whole.
    at: layout.Rect,
    was: style.Resolved,
    /// Where it was in its parent, before its transform.
    frame: layout.Rect,

    const Picture = struct { view: id, at: layout.Rect };

    fn drop(self: *const Ghost) void {
        for (self.pictures) |maybe| if (maybe) |picture| {
            send(void, picture.view, "removeFromSuperview", .{});
            objc.release(picture.view);
        };
    }
};

const Host = struct {
    window: id,
    /// See `lowestCover`. Null when nothing covers the window.
    cover: ?i16 = null,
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
    font_family: ?[]const u8,
    files: []const File,
    icon_arena: std.heap.ArenaAllocator,
    scratch: std.heap.ArenaAllocator,
    generation: u32 = 0,
    /// Vapor was asked to render, and will be on the next turn of the loop.
    render_queued: std.atomic.Value(bool) = .init(false),
    pressed: ?id = null,
    /// Where the mouse is in the window; null when it is not in it.
    pointer: ?objc.Point = null,
    /// The elements under the mouse, the innermost first.
    under_pointer: std.ArrayList(*Entry) = .empty,
    /// Text counts as something to point at, not only what is around it.
    pointing: bool = false,
    /// What is under the mouse may have changed without it moving.
    scrolled: bool = false,
    /// The scroll view a swipe on the trackpad moves; may be gone.
    scrolling: ?id = null,
    /// An `Element` changed a size, which is not on screen yet.
    resized: bool = false,
    showing: bool = false,
    /// When the last key event happened that the app was told of.
    told: f64 = 0,
    /// Setting a field's text must not count as typing.
    setting_text: bool = false,
    /// The entries the next frame changes.
    moving: std.ArrayList(*Entry) = .empty,
    /// Elements with an exit animation that may go in this render.
    leaving: std.ArrayList(Ghost) = .empty,
    ghosts: std.ArrayList(Ghost) = .empty,
    /// Nothing moves over time: it is there at once.
    still: bool = false,
    /// The path of the last render. Elements that the next page has as well do
    /// not move or fade to what they are there.
    shown_path: u64 = 0,
    new_page: bool = false,
    /// Of this render: elements placed beside another, and the others by the
    /// name in the string table.
    anchored: std.ArrayList(*Entry) = .empty,
    anchors: std.AutoHashMapUnmanaged(u32, *Entry) = .empty,
    /// Colours and opacity still change over time, but nothing moves or grows:
    /// Reduce motion is on in System Settings.
    calm: bool = false,
    /// A test's clock, in milliseconds; null for the real one.
    clock: ?f64 = null,
    /// A CADisplayLink, which calls `nextFrame` as often as the screen shows
    /// one, but not while the window is out of sight.
    link: ?id = null,
    frame_queued: bool = false,
};

var host: Host = undefined;
const gpa = std.heap.c_allocator;

/// `run` without showing the window or waiting for events: builds the window
/// and renders the first page in it. For tests: it starts with the app's
/// default theme, and has a clipboard and saved values of its own.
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
        .font_family = options.font_family,
        .still = !shown,
        .icon_arena = .init(std.heap.page_allocator),
        .scratch = .init(std.heap.page_allocator),
    };
    for (options.fonts) |font| _ = services.addFont(font);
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
        .elements = elements,
    };
    const size = contentSize();
    lib.browser_width = size.w;
    lib.browser_height = size.h;
    Native.fonts = null;
    options.init();
    if (Native.fonts) |*list| addFonts(list);
    if (shown) {
        if (Native.restoreTheme(services.systemIsDark())) |name| if (options.themeRestored) |tell| tell(name);
    }
    trackPointer(content);
    try host.history.push(options.path);
    try render();
}

/// Makes the files of the app's `setFonts` available.
fn addFonts(list: *const Vapor.lib.Fonts.Fonts) void {
    if (list.body) |family| host.font_family = family;
    for (list.files) |font| {
        const file = for (host.files) |file| {
            if (std.mem.eql(u8, file.path, font.src)) break file;
        } else {
            log.err("the font \"{s}\" is not in the app; add it or its folder to `files` of addMacApp in build.zig", .{font.src});
            continue;
        };
        const own = services.addFont(file.data) orelse continue;
        fonts.addFamily(gpa, font.family, own.family) catch {};
        if (font.max_weight == null) fonts.setWeight(gpa, own.face, font.weight) catch {};
    }
}

/// Closes the window `start` opened.
pub fn stop() void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    services.stop();
    Native.host = null;
    if (host.link) |link| {
        send(void, link, "invalidate", .{});
        objc.release(link);
    }
    for (host.ghosts.items) |ghost| ghost.drop();
    host.generation +%= 1;
    removeStale();
    send(void, send(id, objc.class("NSNotificationCenter"), "defaultCenter", .{}), "removeObserver:", .{host.delegate});
    send(void, host.window, "setDelegate:", .{@as(?id, null)});
    send(void, host.window, "close", .{});
    objc.release(host.window);
    host.entries.deinit(gpa);
    host.by_view.deinit(gpa);
    fonts.reset(gpa);
    var families = host.families.keyIterator();
    while (families.next()) |name| gpa.free(name.*);
    host.families.deinit(gpa);
    host.reported.deinit(gpa);
    host.destroyed.deinit(gpa);
    host.under_pointer.deinit(gpa);
    host.moving.deinit(gpa);
    host.leaving.deinit(gpa);
    host.anchored.deinit(gpa);
    host.anchors.deinit(gpa);
    host.ghosts.deinit(gpa);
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
    const path = std.hash.Wyhash.hash(0, host.history.current());
    host.new_page = path != host.shown_path;
    host.shown_path = path;
    defer host.new_page = false;
    pictureLeaving() catch |err| log.err("could not play the exit animations: {t}", .{err});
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
    // Sizes those callbacks set are shown with this render, not after it.
    if (host.resized) try show();
    try tellSizes();
    updateHover(null);
}

/// Calls the `.onResize` hooks of the elements that are new or whose content
/// box has another size, as a ResizeObserver does.
fn tellSizes() !void {
    const Told = struct { callback: u32, entry: Vapor.Kit.ResizeEntry };
    // Listed first: a hook may change the table.
    var changed: std.ArrayList(Told) = .empty;
    defer changed.deinit(gpa);
    var entries = host.entries.valueIterator();
    while (entries.next()) |item| {
        const entry = item.*;
        const callback = entry.node.on_callbacks[4];
        if (callback == 0) {
            entry.told = null;
            continue;
        }
        const frame = entry.box.frame;
        const inset = entry.box.style.inset();
        const w = @max(0, frame.w - inset.along(.row));
        const h = @max(0, frame.h - inset.along(.column));
        if (entry.told) |told| if (told.callback == callback and told.w == w and told.h == h) continue;
        entry.told = .{ .callback = callback, .w = w, .h = h };
        try changed.append(gpa, .{ .callback = callback, .entry = .{ .width = frame.w, .height = frame.h, .content_width = w, .content_height = h, .index = 0 } });
    }
    for (changed.items) |item| Native.resized(item.callback, item.entry);
}

fn showResized(_: ?*anyopaque) callconv(.c) void {
    if (Native.host == null or !host.resized) return;
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    show() catch |err| log.err("could not show the new sizes: {t}", .{err});
    tellSizes() catch |err| log.err("could not tell the new sizes: {t}", .{err});
}

/// Lays out the tree of the last render and updates the views.
fn show() !void {
    const root = lib.getRenderUINodeRootPtr() orelse return;
    host.showing = true;
    defer host.showing = false;
    host.resized = false;
    _ = host.scratch.reset(.retain_capacity);
    const arena = host.scratch.allocator();
    host.generation +%= 1;
    host.moving.clearRetainingCapacity();
    host.anchored.clearRetainingCapacity();
    host.anchors.clearRetainingCapacity();
    if (host.clock == null) host.calm = wantsLessMotion();

    const size = contentSize();
    const viewport: style.Viewport = .{ .w = size.w, .h = size.h };
    const colors = pageColors();
    send(void, host.window, "setBackgroundColor:", .{nsColor(colors.background)});
    // Scrollers, carets and the title bar follow the app's theme, not the
    // system's: dark mode drew white on a light theme.
    const appearance = if (isDark(colors.background)) "NSAppearanceNameDarkAqua" else "NSAppearanceNameAqua";
    send(void, host.window, "setAppearance:", .{send(?id, objc.class("NSAppearance"), "appearanceNamed:", .{objc.string(appearance)})});

    const page = try build(root, .{ .text = .{ .color = colors.text, .family = host.font_family } }, viewport);
    for (host.anchored.items) |entry| {
        entry.box.anchor = if (host.anchors.get(entry.resolved.anchored_to)) |anchor| &anchor.box else null;
    }
    // The page itself scrolls, as a document does.
    page.box.style = .{ .clip_y = true };
    page.resolved.scroll_y = true;
    try layout.compute(arena, &page.box, size);

    host.cover = lowestCover(page, .{ .x = 0, .y = 0 }, size);
    var overlays: std.ArrayList(*Entry) = .empty;
    try place(arena, page, &overlays, null, .{ .x = 0, .y = 0 });
    // One may hold others, which `place` adds to the end.
    var i: usize = 0;
    while (i < overlays.items.len) : (i += 1) {
        const entry = overlays.items[i];
        const at: layout.Rect = entry.box.frame;
        try place(arena, entry, &overlays, null, .{ .x = at.x, .y = at.y });
    }
    std.sort.insertion(*Entry, overlays.items, {}, below);
    const top = try arena.alloc(*Entry, overlays.items.len + 1);
    top[0] = page;
    @memcpy(top[1..], overlays.items);
    startLeaving();
    setSubviews(host.content, top, host.ghosts.items);
    removeStale();
    if (host.moving.items.len + host.ghosts.items.len > 0) queueFrame();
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
    try prepareMotion(entry);
    entry.resolved = style.resolve(node, parent, viewport, entry.hovered);
    if (entry.forced) |*forced| forced.apply(&entry.resolved.layout, viewport);
    const opacity = entry.resolved.box.opacity;
    if (entry.live) |*live| {
        // A render that says something new wins, as in the browser.
        if (opacity != entry.rendered_opacity) live.* = .{ .moved = live.moved, .transition = live.transition };
        live.apply(&entry.resolved);
    }
    entry.rendered_opacity = opacity;
    if (entry.resolved.text.family) |family| entry.resolved.text.family = try internFamily(family);
    if (entry.motion) |moves| {
        aimMotion(entry, moves);
        if (stepMotion(entry, moves, &entry.resolved, now()).moving) try host.moving.append(gpa, entry);
    }
    entry.styled = true;
    entry.box = .{ .style = entry.resolved.layout };
    if (entry.kind == .box) if (entry.inner) |scroll| {
        const to = send(objc.Rect, send(id, scroll, "contentView", .{}), "bounds", .{}).origin;
        entry.box.scrolled = .{ .x = @floatCast(to.x), .y = @floatCast(to.y) };
    };
    if (entry.resolved.anchored_to != no_name) try host.anchored.append(gpa, entry);
    if (entry.resolved.anchor_name != no_name) try host.anchors.put(gpa, entry.resolved.anchor_name, entry);
    entry.destroy = node.on_callbacks[2];

    switch (kind) {
        .text => {
            try setText(entry, if (node.type == .Icon) iconLetter(entry) else try shownText(node.text orelse "", entry.resolved.text));
            entry.box.measure = .{ .context = entry, .size = measureText, .minWidth = narrowestText, .sticks_out = !entry.resolved.text.ellipsis };
        },
        .field => {
            try updateField(entry);
            entry.box.measure = .{ .context = entry, .size = measureField, .minWidth = narrowestField };
        },
        .area => {
            try updateArea(entry);
            entry.box.measure = .{ .context = entry, .size = measureArea, .minWidth = narrowestField };
        },
        .image => {
            try updateImage(entry);
            entry.box.measure = .{ .context = entry, .size = measureImage, .minWidth = narrowestImage, .fills = fillsRoom(entry) };
        },
        .box => {
            const inherited: style.Parent = .{ .text = childText(entry.resolved.text), .is_flex = entry.resolved.is_flex };
            var children = node.children();
            while (children.next()) |child| {
                const made = try build(child, inherited, viewport);
                made.parent = entry;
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
    // Its line is one of the text around it.
    text.line_height = lineHeightOf(text.*);
    text.family = host.icons.family;
    text.weight = 400;
    text.italic = false;
    if (Native.attributeOf(entry.node, Vapor.lib.Fonts.icon_attribute)) |letter| {
        text.family = if (Native.fonts) |list| list.icons else null;
        if (text.family == null) reportOnce("icons", "icons with a letter need `icons` in Vapor.setFonts", .{});
        return letter;
    }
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
    out.max_lines = 0;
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
            var others = host.entries.valueIterator();
            while (others.next()) |other| {
                if (other.*.parent == entry) other.*.parent = null;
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
    if (kind == .area) try makeArea(entry);
    return entry;
}

fn remove(entry: *Entry) void {
    _ = host.entries.remove(entry.key);
    _ = host.by_view.remove(@intFromPtr(entry.view));
    if (host.pressed == entry.view) host.pressed = null;
    if (std.mem.indexOfScalar(*Entry, host.under_pointer.items, entry)) |i| _ = host.under_pointer.orderedRemove(i);
    if (entry.inner) |inner| {
        _ = host.by_view.remove(@intFromPtr(inner));
        if (entry.kind == .field) send(void, inner, "setDelegate:", .{@as(?id, null)});
        send(void, inner, "removeFromSuperview", .{});
        objc.release(inner);
    }
    if (entry.document) |document| {
        _ = host.by_view.remove(@intFromPtr(document));
        if (entry.kind == .area) send(void, document, "setDelegate:", .{@as(?id, null)});
        objc.release(document);
    }
    if (std.mem.indexOfScalar(*Entry, host.moving.items, entry)) |i| _ = host.moving.swapRemove(i);
    // Another kind of element took its id, so it is not shown going.
    var i: usize = 0;
    while (i < host.leaving.items.len) {
        if (host.leaving.items[i].entry == entry) host.leaving.swapRemove(i).drop() else i += 1;
    }
    if (entry.motion) |moves| gpa.destroy(moves);
    if (entry.undo) |undo| objc.release(undo);
    if (entry.attributed) |attributed| objc.release(attributed);
    if (entry.image) |image| objc.release(image);
    dropShadow(entry);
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

/// A box whose view also holds the elements with a z-index from the boxes in
/// it: a menu goes over what comes after its parent, and the parent does not.
/// CSS calls it a stacking context. A box that clips is one here too, as what
/// is in it has to scroll with it.
const Layer = struct {
    /// Where it is in the window, before any scrolling.
    x: f32,
    y: f32,
    /// How far it and the boxes around it are scrolled.
    scrolled: objc.Point = .{ .x = 0, .y = 0 },
    /// Whether CSS compares a z-index in it with those of the page's overlays:
    /// nothing around it is a stacking context.
    in_page: bool = false,
    /// The overlay it is in, or is.
    overlay: ?*Layer = null,
    raised: std.ArrayList(*Entry) = .empty,
};

/// The lowest z-index of the overlays in `entry` that cover the whole window,
/// such as what closes a menu when it is clicked. Overlays are above the page,
/// so what the page has above one of these has to go up with it.
fn lowestCover(entry: *const Entry, origin: layout.Rect, window: layout.Size) ?i16 {
    var lowest: ?i16 = null;
    var next = entry.box.first_child;
    while (next) |box| : (next = box.next_sibling) {
        if (box.style.hidden) continue;
        const child: *const Entry = @fieldParentPtr("box", box);
        const at: layout.Rect = .{ .x = origin.x + box.frame.x, .y = origin.y + box.frame.y, .w = box.frame.w, .h = box.frame.h };
        const found: ?i16 = if (!child.resolved.overlay)
            lowestCover(child, at, window)
        else if (at.x <= 0 and at.y <= 0 and at.x + at.w >= window.w and at.y + at.h >= window.h)
            child.resolved.z_index
        else
            null;
        if (found) |z| lowest = @min(z, lowest orelse z);
    }
    return lowest;
}

/// Gives the views under `entry`, which is at `origin` in the window, their
/// frames and order. Overlays are collected for the window instead, and
/// elements with a z-index for the layer around `entry`, if it is not one.
fn place(arena: std.mem.Allocator, entry: *Entry, overlays: *std.ArrayList(*Entry), around: ?*Layer, origin: layout.Rect) std.mem.Allocator.Error!void {
    const frame = entry.box.frame;
    entry.origin = .{ .x = origin.x, .y = origin.y };
    const shown = showEntry(entry);
    if (entry.kind == .field) placeField(entry);
    if (entry.kind == .area) placeArea(entry);
    if (entry.kind != .box) return;
    updateScrolling(entry);

    var own: Layer = .{ .x = origin.x + shown.x - frame.x, .y = origin.y + shown.y - frame.y };
    const clips = entry.box.style.clip_x or entry.box.style.clip_y;
    const isolates = entry.resolved.isolates();
    const layer = if (clips or isolates) &own else around orelse &own;
    if (around) |outer| {
        own.scrolled = outer.scrolled;
        own.in_page = outer.in_page and !isolates;
        own.overlay = outer.overlay;
    } else own.in_page = !isolates;
    if (entry.resolved.overlay) own.overlay = &own;
    if (entry.inner) |scroll| {
        const to = send(objc.Rect, send(id, scroll, "contentView", .{}), "bounds", .{}).origin;
        own.scrolled.x += to.x;
        own.scrolled.y += to.y;
    }

    var children: std.ArrayList(*Entry) = .empty;
    var next = entry.box.first_child;
    while (next) |box| : (next = box.next_sibling) {
        const child: *Entry = @fieldParentPtr("box", box);
        if (box.style.hidden) continue;
        const at: layout.Rect = .{ .x = own.x + box.frame.x, .y = own.y + box.frame.y };
        if (child.resolved.overlay) if (layer.overlay) |outer| {
            box.frame.x = at.x - outer.x;
            box.frame.y = at.y - outer.y;
            try outer.raised.append(arena, child);
            try place(arena, child, overlays, outer, at);
            continue;
        };
        // Under an overlay over the whole window nothing can be scrolled, so
        // what is above it may leave the box it scrolls with.
        const above_cover = layer.in_page and child.resolved.z_index > host.cover orelse std.math.maxInt(i16);
        if (child.resolved.overlay or above_cover) {
            box.frame.x = at.x;
            box.frame.y = at.y;
            if (!child.resolved.overlay) {
                box.frame.x -= @floatCast(layer.scrolled.x);
                box.frame.y -= @floatCast(layer.scrolled.y);
            }
            try overlays.append(arena, child);
            continue;
        }
        if (child.resolved.z_index != 0) {
            if (layer != &own) {
                box.frame.x = at.x - layer.x;
                box.frame.y = at.y - layer.y;
            }
            try layer.raised.append(arena, child);
        } else try children.append(arena, child);
        try place(arena, child, overlays, layer, at);
    }
    try children.appendSlice(arena, own.raised.items);
    std.sort.insertion(*Entry, children.items, {}, below);
    setSubviews(entry.container(), children.items, &.{});
}

/// Shows the entry's own box where it is laid out, moved by its transform,
/// which it returns.
fn showEntry(entry: *Entry) layout.Rect {
    const frame = entry.box.frame;
    const transform = entry.resolved.transform;
    if (transform.leans) reportOnce("rotate", "elements are only rotated in the plane of the screen, not e.g. {s}", .{entry.key});
    const plain = std.meta.eql(transform.apply(frame), frame) and transform.degrees == 0;
    const shown = if (plain) onPixels(frame, entry.origin) else transform.apply(frame);
    const turned = transform.degrees != 0;
    // The frame of a turned view is not where it was before.
    if (entry.turned) setTurn(entry, 0);
    const all = if (plain and entry.kind == .text) withOverflow(shown, entry.box.overflow) else shown;
    entry.boxed = if (std.meta.eql(all, shown)) null else .{ .width = shown.w, .height = shown.h };
    setFrame(entry.view, all);
    if (transform.scales() or entry.scaled) {
        // What is inside keeps its own measures and is drawn at the scale.
        entry.scaled = transform.scales();
        send(void, entry.view, "setBoundsSize:", .{objc.Size{ .width = frame.w, .height = frame.h }});
    }
    placeShadow(entry, shown);
    if (turned) setTurn(entry, transform.degrees);
    entry.turned = turned;
    paint(entry);
    return shown;
}

fn withOverflow(box: layout.Rect, overflow: layout.Size) layout.Rect {
    var all = box;
    // Less is only what the box lost on its way to whole pixels.
    if (overflow.w > box.w + 1) all.w = @ceil(overflow.w);
    if (overflow.h > box.h + 1) all.h = @ceil(overflow.h);
    return all;
}

/// The box of the element `view` shows, in the view.
fn boxIn(view: id) objc.Rect {
    if (entryOf(view)) |entry| if (entry.boxed) |size| return .{ .size = size };
    return send(objc.Rect, view, "bounds", .{});
}

/// Turns the entry's view around its middle, clockwise.
fn setTurn(entry: *const Entry, degrees: f32) void {
    send(void, entry.view, "setFrameCenterRotation:", .{@as(f64, degrees)});
    if (entry.shadow) |shadow| send(void, shadow, "setFrameCenterRotation:", .{@as(f64, degrees)});
}

/// Makes `children`, each over its shadow, the subviews of `parent`, back to
/// front, touching nothing when they already are: a field being typed in keeps
/// its focus.
fn setSubviews(parent: id, children: []const *Entry, ghosts: []const Ghost) void {
    const current = send(id, parent, "subviews", .{});
    const count = send(usize, current, "count", .{});
    const views = send(id, objc.class("NSMutableArray"), "arrayWithCapacity:", .{children.len});
    for (children) |child| {
        if (child.shadow) |shadow| send(void, views, "addObject:", .{shadow});
        send(void, views, "addObject:", .{child.view});
    }
    for (ghosts) |ghost| for (ghost.pictures) |maybe| {
        if (maybe) |picture| send(void, views, "addObject:", .{picture.view});
    };
    // The scroll view of a scrolling box is not one of its children, and that
    // box's children are in the document.
    const wanted = send(usize, views, "count", .{});
    if (count == wanted) {
        for (0..wanted) |i| {
            if (send(id, current, "objectAtIndex:", .{i}) != send(id, views, "objectAtIndex:", .{i})) break;
        } else return;
    }
    send(void, parent, "setSubviews:", .{views});
}

/// Gives the entry, shown at `at`, the view its outer shadows are drawn in. Its
/// own would cut them off at its edges.
fn placeShadow(entry: *Entry, at: layout.Rect) void {
    const box = &entry.resolved.box;
    const reach = painting.shadowReach(box) orelse return dropShadow(entry);
    const view = entry.shadow orelse made: {
        const class = objc.subclass("VaporShadowView", "NSView", &.{
            .{ .name = "isFlipped", .implementation = &alwaysYes, .types = "B@:" },
            .{ .name = "hitTest:", .implementation = &hitNothing, .types = "@@:{CGPoint=dd}" },
            .{ .name = "drawRect:", .implementation = &drawShadowView, .types = "v@:{CGRect={CGPoint=dd}{CGSize=dd}}" },
        });
        const view = send(id, class, "new", .{});
        host.by_view.put(gpa, @intFromPtr(view), entry) catch {
            objc.release(view);
            return;
        };
        send(void, view, "setWantsLayer:", .{objc.yes});
        send(void, view, "setAccessibilityElement:", .{objc.no});
        entry.shadow = view;
        entry.shadowed = null;
        break :made view;
    };
    const frame = entry.box.frame;
    const scale_x = entry.resolved.transform.scale_x;
    const scale_y = entry.resolved.transform.scale_y;
    const x = reach * scale_x;
    const y = reach * scale_y;
    const w = if (scale_x == 0) frame.w else at.w / scale_x;
    const h = if (scale_y == 0) frame.h else at.h / scale_y;
    setFrame(view, .{ .x = at.x - x, .y = at.y - y, .w = at.w + 2 * x, .h = at.h + 2 * y });
    send(void, view, "setBoundsSize:", .{objc.Size{ .width = w + 2 * reach, .height = h + 2 * reach }});
    send(void, view, "setAlphaValue:", .{@as(f64, box.opacity)});
    const wanted: Entry.Shadowed = .{ .shadows = box.shadows, .radius = box.radius, .w = w, .h = h };
    if (entry.shadowed) |shadowed| if (std.meta.eql(shadowed, wanted)) return;
    entry.shadowed = wanted;
    send(void, view, "setNeedsDisplay:", .{objc.yes});
}

fn dropShadow(entry: *Entry) void {
    const view = entry.shadow orelse return;
    entry.shadow = null;
    entry.shadowed = null;
    _ = host.by_view.remove(@intFromPtr(view));
    send(void, view, "removeFromSuperview", .{});
    objc.release(view);
}

fn hitNothing(_: id, _: objc.Sel, _: objc.Point) callconv(.c) ?id {
    return null;
}

fn drawShadowView(view: id, _: objc.Sel, _: objc.Rect) callconv(.c) void {
    const entry = entryOf(view) orelse return;
    const reach = painting.shadowReach(&entry.resolved.box) orelse return;
    const of = entry.shadowed orelse return;
    painting.drawShadows(view, &entry.resolved.box, reach, of.w, of.h);
}

/// `frame`, which is at `origin` in the window, with its edges on the screen's
/// pixels, or they are blurred. What it is in is on them already.
fn onPixels(frame: layout.Rect, origin: objc.Point) layout.Rect {
    const scale = send(f64, host.window, "backingScaleFactor", .{});
    const across = snapped(origin.x, frame.x, frame.w, scale);
    const down = snapped(origin.y, frame.y, frame.h, scale);
    return .{ .x = across[0], .y = down[0], .w = across[1], .h = down[1] };
}

fn snapped(origin: f64, offset: f64, size: f64, scale: f64) [2]f32 {
    const parent = @round((origin - offset) * scale);
    const from = @round(origin * scale);
    const to = @round((origin + size) * scale);
    return .{ @floatCast((from - parent) / scale), @floatCast((to - from) / scale) };
}

fn setFrame(view: id, frame: layout.Rect) void {
    const wanted = rectOf(frame.x, frame.y, frame.w, frame.h);
    const current = send(objc.Rect, view, "frame", .{});
    if (std.meta.eql(wanted, current)) return;
    send(void, view, "setFrame:", .{wanted});
    // Moved, it still looks the same.
    if (std.meta.eql(wanted.size, current.size)) return;
    send(void, view, "setNeedsDisplay:", .{objc.yes});
}

/// Redraws the entry's view if it would look different.
fn paint(entry: *Entry) void {
    const wanted: Entry.Painted = .{
        .box = entry.resolved.box,
        .text = if (entry.kind == .text) entry.resolved.text else null,
    };
    if (entry.painted) |painted| {
        if (std.meta.eql(painted, wanted)) return;
        var faded = painted;
        faded.box.opacity = wanted.box.opacity;
        if (std.meta.eql(faded, wanted)) {
            // The view as it is, only lighter.
            entry.painted = wanted;
            return send(void, entry.view, "setAlphaValue:", .{@as(f64, wanted.box.opacity)});
        }
    }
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
    if (entry.kind == .field or entry.kind == .area) {
        // The text view inside says what it is and holds, but not its name.
        send(void, view, "setAccessibilityElement:", .{objc.no});
        const control = if (entry.kind == .area) entry.document.? else entry.inner.?;
        if (node.aria_label) |label| send(void, control, "setAccessibilityLabel:", .{objc.string(label)});
        return;
    }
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
        // The page has nothing around it to scroll.
        const scroll = if (entry.parent == null) objc.new("NSScrollView") else send(id, objc.subclass("VaporScroll", "NSScrollView", &.{
            .{ .name = "scrollWheel:", .implementation = &boxScrolled, .types = "v@:@" },
        }), "new", .{});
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
    // The box as shown, on whole pixels.
    const shown = send(objc.Rect, entry.view, "bounds", .{}).size;
    const w: f32 = @floatCast(shown.width);
    const h: f32 = @floatCast(shown.height);
    const content = entry.box.content;
    setFrame(scroll, .{ .w = w, .h = h });
    setFrame(entry.document.?, .{
        .w = if (entry.resolved.scroll_x and content.w > frame.w + rounding) content.w else w,
        .h = if (entry.resolved.scroll_y and content.h > frame.h + rounding) content.h else h,
    });
}

/// As in a browser: a box that cannot go further that way, or has nothing to
/// scroll, leaves it to the one around it. A swipe on a trackpad stays with
/// the box it began on.
fn boxScrolled(scroll: id, _: objc.Sel, event: id) callconv(.c) void {
    const began: usize = 1 << 0;
    const may_begin: usize = 1 << 5;
    const phase = send(usize, event, "phase", .{});
    const goes_on = (phase | send(usize, event, "momentumPhase", .{})) != 0 and phase & (began | may_begin) == 0;
    const target = kept: {
        // It may be gone since.
        if (goes_on) if (host.scrolling) |last| {
            var around: ?id = scroll;
            while (around) |box| : (around = scrollAround(box)) if (box == last) break :kept last;
        };
        break :kept scrollFor(scroll, event) orelse return;
    };
    host.scrolling = target;
    // Not through `scrollWheel:`, where it would look for one again.
    objc.sendSuperWith(void, target, "NSScrollView", "scrollWheel:", event);
}

/// The scroll view that moves: the first that can go that way, or else the
/// first with more than it shows, which bounces.
fn scrollFor(inner: id, event: id) ?id {
    const dx = send(f64, event, "scrollingDeltaX", .{});
    const dy = send(f64, event, "scrollingDeltaY", .{});
    const sideways = @abs(dx) > @abs(dy);
    const by = if (sideways) dx else dy;
    var bounces: ?id = null;
    var around: ?id = inner;
    while (around) |box| : (around = scrollAround(box)) {
        const shown = send(objc.Rect, send(id, box, "contentView", .{}), "bounds", .{});
        const all = send(objc.Rect, send(id, box, "documentView", .{}), "frame", .{}).size;
        const before = if (sideways) shown.origin.x else shown.origin.y;
        const after = if (sideways) all.width - before - shown.size.width else all.height - before - shown.size.height;
        const slack = 0.5;
        if (before <= slack and after <= slack) continue;
        // A finger put down, which has not moved yet.
        if (by == 0 or (by > 0 and before > slack) or (by < 0 and after > slack)) return box;
        if (bounces == null) bounces = box;
    }
    return bounces;
}

fn scrollAround(view: id) ?id {
    const outer = send(?id, view, "superview", .{}) orelse return null;
    return send(?id, outer, "enclosingScrollView", .{});
}

// ── Motion ──────────────────────────────────────────────────────────────────

fn now() f64 {
    return host.clock orelse services.now();
}

/// Whether the user turned on Reduce motion in System Settings.
fn wantsLessMotion() bool {
    const workspace = send(id, objc.class("NSWorkspace"), "sharedWorkspace", .{});
    return objc.isYes(send(objc.BOOL, workspace, "accessibilityDisplayShouldReduceMotion", .{}));
}

/// Makes the entry's motion if its style now has any, before the style of the
/// last render goes.
fn prepareMotion(entry: *Entry) !void {
    entry.exit = no_name;
    const animation = animationOf(entry);
    if (entry.motion == null) {
        if (animation == no_name and !hasTransition(entry)) return;
        const moves = try gpa.create(Motion);
        moves.* = .{ .transitions = undefined, .goal = undefined, .fresh = !entry.styled };
        if (entry.styled) moves.transitions = .init(&entry.resolved);
        entry.motion = moves;
    }
    const moves = entry.motion.?;
    if (moves.animation == animation) return;
    moves.animation = animation;
    moves.began = now();
}

fn hasTransition(entry: *const Entry) bool {
    if (entry.live) |live| if (live.transition != null) return true;
    const groups = entry.node.packed_field_ptrs orelse return false;
    const visual = groups.visual_ptr orelse return false;
    return visual.has_transitions;
}

/// The name of the animation the element plays, and notes the one for when it
/// goes.
fn animationOf(entry: *Entry) u32 {
    const groups = entry.node.packed_field_ptrs orelse return no_name;
    if (groups.animations_ptr) |animations| {
        if (animations.has_animation_exit) entry.exit = animations.animation_exit;
        if (animations.has_animation_enter) return animations.animation_enter;
    }
    return if (groups.visual_ptr) |visual| visual.animation else no_name;
}

fn animationNamed(name: u32) ?*const lib.Animation {
    if (name == no_name) return null;
    const animations = if (lib.animations) |*all| all else return null;
    return animations.getPtr(lib.string_table.get(name) orelse return null);
}

/// Starts the transitions to what the entry was just given.
fn aimMotion(entry: *Entry, moves: *Motion) void {
    moves.goal = entry.resolved;
    const hidden = entry.resolved.layout.hidden;
    const page_changed = host.new_page and !entry.node.morph;
    if (moves.fresh or hidden or host.still or page_changed) {
        moves.transitions = .init(&entry.resolved);
    } else {
        var timings: motion.Timings = given: {
            if (entry.live) |live| if (live.transition) |timings| break :given timings;
            if (!hasTransition(entry)) break :given .{};
            break :given .from(entry.node.packed_field_ptrs.?.visual_ptr.?.transitions);
        };
        if (host.calm) timings.keepOnly(motion.look);
        moves.transitions.aim(&entry.resolved, &timings, now());
    }
    // Shown again, its animation starts over, as in CSS.
    if (hidden) moves.began = now();
    moves.fresh = hidden;
}

const Step = struct { moving: bool = false, changes: motion.Channels = .empty };

/// Puts in `out`, which has the goal, what is seen at `time`.
fn stepMotion(entry: *const Entry, moves: *Motion, out: *style.Resolved, time: f64) Step {
    if (host.still or out.layout.hidden) return .{};
    const running = moves.transitions.apply(out, time);
    var made: Step = .{ .moving = running.count() > 0, .changes = running };
    if (animationNamed(moves.animation)) |animation| {
        const played = playNamed(animation, entry.key, time - moves.began, out);
        made.moving = made.moving or played.moving;
        made.changes.setUnion(played.changes);
    }
    return made;
}

fn playNamed(animation: *const lib.Animation, element: []const u8, elapsed: f64, out: *style.Resolved) motion.Played {
    const own = out.*;
    const size = contentSize();
    var played = motion.play(animation, elapsed, .{ .w = size.w, .h = size.h }, out);
    if (host.calm) motion.withoutMovement(&played, own, out);
    if (played.unsupported) |property| reportOnce(@tagName(property), "animations do not change {t} yet, e.g. of {s}", .{ property, element });
    return played;
}

/// Has `nextFrame` called when the screen shows the next one.
fn queueFrame() void {
    // A test moves its own clock.
    if (host.still or host.clock != null) return;
    if (host.link) |link| return send(void, link, "setPaused:", .{objc.no});
    // New in macOS 14.
    if (objc.isYes(send(objc.BOOL, host.content, "respondsToSelector:", .{objc.sel("displayLinkWithTarget:selector:")}))) {
        const link = send(id, host.content, "displayLinkWithTarget:selector:", .{ host.delegate, objc.sel("nextFrame:") });
        host.link = send(id, link, "retain", .{});
        // Also while a scroller or a menu is held.
        const loop = send(id, objc.class("NSRunLoop"), "mainRunLoop", .{});
        return send(void, link, "addToRunLoop:forMode:", .{ loop, NSRunLoopCommonModes });
    }
    if (host.frame_queued) return;
    host.frame_queued = true;
    services.later(16, frameCame);
}

extern "c" const NSRunLoopCommonModes: id;

fn linkFired(_: id, _: objc.Sel, link: id) callconv(.c) void {
    if (Native.host == null) return;
    nextFrame();
    if (host.moving.items.len + host.ghosts.items.len == 0) send(void, link, "setPaused:", .{objc.yes});
}

fn frameCame(_: ?*anyopaque) callconv(.c) void {
    if (Native.host == null or !host.frame_queued) return;
    host.frame_queued = false;
    nextFrame();
    if (host.moving.items.len + host.ghosts.items.len > 0) queueFrame();
}

/// Moves everything on to where it is now.
fn nextFrame() void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const time = now();
    moveGhosts(time);
    for (host.moving.items) |entry| {
        if (moveAlone(entry, time)) continue;
        // It moves others, or has come to its end.
        show() catch |err| log.err("could not show the next frame: {t}", .{err});
        return;
    }
}

/// Shows the entry as it is at `time`, unless that changes more than its own
/// view.
fn moveAlone(entry: *Entry, time: f64) bool {
    const moves = entry.motion orelse return false;
    var seen = moves.goal;
    const made = stepMotion(entry, moves, &seen, time);
    if (!made.moving) return false;
    var alone: motion.Channels = .initMany(&.{ .background_color, .border_color, .border_radius, .opacity, .box_shadow, .transform });
    if (entry.kind == .text) alone.insert(.color);
    if (!made.changes.subsetOf(alone)) return false;
    // Its z-index, or those in it, would count for others.
    if (seen.isolates() != entry.resolved.isolates()) return false;
    entry.resolved.box = seen.box;
    entry.resolved.transform = seen.transform;
    if (made.changes.contains(.color)) {
        entry.resolved.text.color = seen.text.color;
        setText(entry, entry.text) catch return false;
    }
    _ = showEntry(entry);
    return true;
}

/// Takes pictures of the elements of the last render that may be gone in this
/// one, while they are still in the window.
fn pictureLeaving() !void {
    if (host.still) return;
    for (lib.Animation.removal_queue.items.items) |item| {
        const entry = host.entries.get(item.uuid) orelse continue;
        if (animationNamed(entry.exit) == null or entry.resolved.layout.hidden) continue;
        if (!objc.isYes(send(objc.BOOL, entry.view, "isDescendantOf:", .{host.content}))) continue;
        var ghost: Ghost = .{
            .entry = entry,
            .animation = entry.exit,
            .at = inWindow(entry.view, boxIn(entry.view)),
            .was = entry.resolved,
            .frame = entry.box.frame,
        };
        if (entry.shadow) |shadow| ghost.pictures[0] = pictureOf(shadow);
        ghost.pictures[1] = pictureOf(entry.view);
        try host.leaving.append(gpa, ghost);
    }
}

fn inWindow(view: id, rect: objc.Rect) layout.Rect {
    const to = send(objc.Rect, view, "convertRect:toView:", .{ rect, host.content });
    return .{ .x = @floatCast(to.origin.x), .y = @floatCast(to.origin.y), .w = @floatCast(to.size.width), .h = @floatCast(to.size.height) };
}

/// A view with a picture of what is seen of `view`, if anything is.
fn pictureOf(view: id) ?Ghost.Picture {
    const rect = send(objc.Rect, view, "visibleRect", .{});
    if (rect.size.width < 1 or rect.size.height < 1) return null;
    const drawn = send(?id, view, "bitmapImageRepForCachingDisplayInRect:", .{rect}) orelse return null;
    send(void, view, "cacheDisplayInRect:toBitmapImageRep:", .{ rect, drawn });
    const image = send(id, send(id, objc.class("NSImage"), "alloc", .{}), "initWithSize:", .{rect.size});
    defer objc.release(image);
    send(void, image, "addRepresentation:", .{drawn});
    const class = objc.subclass("VaporPictureView", "NSImageView", &.{
        .{ .name = "hitTest:", .implementation = &hitNothing, .types = "@@:{CGPoint=dd}" },
    });
    const made = send(id, class, "new", .{});
    const stretched: usize = 1;
    send(void, made, "setImageScaling:", .{stretched});
    send(void, made, "setImage:", .{image});
    send(void, made, "setWantsLayer:", .{objc.yes});
    send(void, made, "setAccessibilityElement:", .{objc.no});
    return .{ .view = made, .at = inWindow(view, rect) };
}

/// Lets those go that are not in this render. One in an element that goes as
/// well goes with it.
fn startLeaving() void {
    const time = now();
    for (host.leaving.items) |*ghost| {
        var above: ?*Entry = ghost.entry.parent;
        const alone = while (above) |entry| : (above = entry.parent) {
            if (entry.seen != host.generation) break false;
        } else true;
        ghost.began = time;
        if (ghost.entry.seen == host.generation or !alone) {
            ghost.drop();
        } else host.ghosts.append(gpa, ghost.*) catch ghost.drop();
    }
    host.leaving.clearRetainingCapacity();
    std.sort.insertion(Ghost, host.ghosts.items, {}, struct {
        fn below_(_: void, a: Ghost, b: Ghost) bool {
            return a.was.z_index < b.was.z_index;
        }
    }.below_);
    moveGhosts(time);
}

fn moveGhosts(time: f64) void {
    var i: usize = 0;
    while (i < host.ghosts.items.len) {
        if (moveGhost(&host.ghosts.items[i], time)) {
            i += 1;
        } else host.ghosts.orderedRemove(i).drop();
    }
}

/// Whether it is still there.
fn moveGhost(ghost: *const Ghost, time: f64) bool {
    const animation = animationNamed(ghost.animation) orelse return false;
    var seen = ghost.was;
    if (!playNamed(animation, "an element that goes", time - ghost.began, &seen).moving) return false;
    const from = ghost.was.transform.apply(ghost.frame);
    var to = seen.transform.apply(ghost.frame);
    const size = contentSize();
    to.x += offsetBetween(ghost.was.layout.left, seen.layout.left, size.w) - offsetBetween(ghost.was.layout.right, seen.layout.right, size.w);
    to.y += offsetBetween(ghost.was.layout.top, seen.layout.top, size.h) - offsetBetween(ghost.was.layout.bottom, seen.layout.bottom, size.h);
    const scale_x = if (from.w > 0) to.w / from.w else 1;
    const scale_y = if (from.h > 0) to.h / from.h else 1;
    for (ghost.pictures) |maybe| if (maybe) |picture| {
        send(void, picture.view, "setFrame:", .{rectOf(
            ghost.at.x + to.x - from.x + (picture.at.x - ghost.at.x) * scale_x,
            ghost.at.y + to.y - from.y + (picture.at.y - ghost.at.y) * scale_y,
            picture.at.w * scale_x,
            picture.at.h * scale_y,
        )});
        send(void, picture.view, "setAlphaValue:", .{@as(f64, seen.box.opacity)});
    };
    return true;
}

/// How far an element moves whose offset goes from `a` to `b`. `of` is what a
/// share is of: the window, where elements with an offset mostly are.
fn offsetBetween(a: layout.Length, b: layout.Length, of: f32) f32 {
    return (b.resolve(of) orelse return 0) - (a.resolve(of) orelse 0);
}

// ── Text ────────────────────────────────────────────────────────────────────

extern "c" const NSFontAttributeName: id;
extern "c" const NSForegroundColorAttributeName: id;
extern "c" const NSParagraphStyleAttributeName: id;
extern "c" const NSUnderlineStyleAttributeName: id;
extern "c" const NSKernAttributeName: id;
extern "c" const NSStrikethroughStyleAttributeName: id;
extern "c" const NSBaselineOffsetAttributeName: id;
extern "c" fn CGContextSetShouldSmoothFonts(context: *anyopaque, smooth: bool) void;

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

/// How high its lines are drawn.
fn lineHeightOf(text: style.Text) f32 {
    if (text.lineHeight()) |height| return height;
    // As browsers do, in whole pixels.
    const font = fontOf(text);
    return @floatCast(@round(send(f64, font, "ascender", .{})) + @round(-send(f64, font, "descender", .{})) + @round(send(f64, font, "leading", .{})));
}

fn attributesOf(text: style.Text) id {
    const font = fontOf(text);
    const line_height: f64 = lineHeightOf(text);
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

/// The text's font, in the size it is drawn at.
fn fontOf(text: style.Text) id {
    const font = familyFont(text);
    if (!text.is_paragraph) return font;
    const height = smallLetterHeight(font) / @max(1, text.size);
    if (height <= 0) return font;
    return send(id, font, "fontWithSize:", .{text.size * style.Text.adjusted_height / height});
}

/// How high an "x" is drawn, which is what browsers go by. What the font says
/// of itself, NSFont's `xHeight`, is wrong in some.
fn smallLetterHeight(font: id) f64 {
    const letter = [_]u16{'x'};
    var glyph = [_]u16{0};
    if (CTFontGetGlyphsForCharacters(font, &letter, &glyph, 1)) {
        const default_orientation: u32 = 0;
        const box = CTFontGetBoundingRectsForGlyphs(font, default_orientation, &glyph, null, 1);
        if (box.size.height > 0) return box.origin.y + box.size.height;
    }
    return send(f64, font, "xHeight", .{});
}

extern "c" fn CTFontGetGlyphsForCharacters(font: id, characters: [*]const u16, glyphs: [*]u16, count: isize) bool;
extern "c" fn CTFontGetBoundingRectsForGlyphs(font: id, orientation: u32, glyphs: [*]const u16, boxes: ?[*]objc.Rect, count: isize) objc.Rect;

/// The first installed font of the CSS family list, else the system's.
fn familyFont(text: style.Text) id {
    const NSFont = objc.class("NSFont");
    const size: f64 = text.size;
    const weight = systemWeight(text.weight);
    var font: ?id = null;
    if (text.family) |list| {
        var names = std.mem.tokenizeScalar(u8, list, ',');
        while (names.next()) |raw| {
            const name = std.mem.trim(u8, raw, " \"'");
            // What browsers on a Mac show for it.
            if (std.ascii.eqlIgnoreCase(name, "monospace")) if (fonts.find(gpa, "Menlo", text.weight, text.italic, size)) |menlo| return menlo;
            if (std.ascii.eqlIgnoreCase(name, "monospace") or std.ascii.eqlIgnoreCase(name, "ui-monospace")) {
                font = send(id, NSFont, "monospacedSystemFontOfSize:weight:", .{ size, weight });
                break;
            }
            if (isSystemFamily(name)) break;
            if (fonts.find(gpa, name, text.weight, text.italic, size)) |own| return own;
        } else reportOnce(list, "no font for \"{s}\" on this Mac: put its files in .fonts", .{list});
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

fn internFamily(name: []const u8) ![]const u8 {
    if (host.families.getKey(name)) |kept| return kept;
    const copy = try gpa.dupe(u8, name);
    try host.families.put(gpa, copy, {});
    return copy;
}

const uses_line_fragment_origin: usize = 1 << 0;
const truncates_last_line: usize = 1 << 5;

/// What adding up widths may lose. Without it a text can wrap in the very room
/// it asked for.
const rounding = 0.05;

/// As exact as browsers are, and never too little.
fn roomFor(size: f64) f32 {
    return @floatCast(@ceil(size * 64) / 64);
}

fn textBounds(attributed: id, width: f64) layout.Size {
    const huge = 1e7;
    const bounds = send(objc.Rect, attributed, "boundingRectWithSize:options:context:", .{
        objc.Size{ .width = width, .height = huge }, uses_line_fragment_origin, @as(?id, null),
    });
    return .{ .w = roomFor(bounds.size.width), .h = roomFor(bounds.size.height) };
}

fn measureText(context: *anyopaque, max_width: ?f32) layout.Size {
    const entry: *Entry = @ptrCast(@alignCast(context));
    const attributed = entry.attributed orelse return .{};
    if (entry.text.len == 0) return .{};
    const one_line = entry.one_line orelse natural: {
        entry.one_line = withoutHiddenLines(entry, textBounds(attributed, 1e7));
        break :natural entry.one_line.?;
    };
    const width = max_width orelse return one_line;
    if (width + rounding >= one_line.w or entry.resolved.text.nowrap) return one_line;
    return withoutHiddenLines(entry, textBounds(attributed, wrapWidth(entry, width)));
}

/// `size` without the lines `.maxLines` cuts off.
fn withoutHiddenLines(entry: *Entry, size: layout.Size) layout.Size {
    const text = entry.resolved.text;
    if (text.max_lines == 0) return size;
    return .{ .w = size.w, .h = @min(size.h, lineHeightOf(text) * @as(f32, @floatFromInt(text.max_lines))) };
}

/// How wide the lines of a text `width` wide may be. AppKit breaks a word too
/// long for its line; unless `.overflowWrap` asks for it, CSS lets it stick
/// out.
fn wrapWidth(entry: *Entry, width: f32) f32 {
    return @max(1, rounding + if (entry.resolved.text.breaks_words) width else @max(width, longestWord(entry)));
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
            widest = @max(widest, roomFor(size.width));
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
    const family = objc.utf8Of(send(id, fontOf(look.text), "familyName", .{}));
    hasher.update(family);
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
        // A file is a page of its own, and inherits no font.
        .font = if (node.type == .Svg) family else null,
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
    const info = @typeInfo(@TypeOf(theme.theme)).@"struct";
    inline for (info.field_names, info.field_types) |field_name, FieldType| {
        if (std.mem.eql(u8, field_name, name)) switch (FieldType) {
            []const u8 => return @field(theme.theme, field_name),
            Vapor.Types.Color => switch (@field(theme.theme, field_name)) {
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

fn fillsRoom(entry: *const Entry) bool {
    const drawing = entry.drawing orelse return false;
    const box = entry.resolved.layout;
    return entry.node.type == .Svg and drawing.fills() and box.width == .auto and box.height == .auto;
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

/// Where the only child of a flex box is, in shares of the room it leaves.
fn alignmentOf(entry: *const Entry) [2]f32 {
    if (!entry.resolved.is_flex) return .{ 0, 0 };
    const box = entry.resolved.layout;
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
    return if (box.direction == .row) .{ along, across } else .{ across, along };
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
        const share = alignmentOf(entry);
        into.x += (area.w - size.w) * share[0];
        into.y += (area.h - size.h) * share[1];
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

/// Chrome's, whatever the field's own colour.
const placeholder_color: Rgba = .{ .r = 117, .g = 117, .b = 117, .a = 1 };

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
        var faint = text;
        faint.color = placeholder_color;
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
    if (try isGiven(entry, value)) setFieldText(field, value);
}

/// Remembers `value` as what the app gave the field. False when it was
/// already.
fn isGiven(entry: *Entry, value: []const u8) !bool {
    if (entry.has_text and std.mem.eql(u8, entry.text, value)) return false;
    const copy = try gpa.dupe(u8, value);
    gpa.free(entry.text);
    entry.text = copy;
    entry.has_text = true;
    return true;
}

fn setFieldText(field: id, value: []const u8) void {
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
    // The 20 characters a browser makes room for.
    const look = entry.resolved.text;
    const letter: f32 = @floatCast(fonts.averageWidth(fontOf(look)) orelse look.size / 2);
    return .{ .w = @ceil(letter * 20), .h = fieldHeight(entry) };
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

// ── Text areas ──────────────────────────────────────────────────────────────

fn makeArea(entry: *Entry) !void {
    const TextView = objc.subclass("VaporTextView", "NSTextView", &.{
        .{ .name = "keyDown:", .implementation = &areaKeyDown, .types = "v@:@" },
        .{ .name = "keyUp:", .implementation = &areaKeyUp, .types = "v@:@" },
        .{ .name = "flagsChanged:", .implementation = &areaFlagsChanged, .types = "v@:@" },
        .{ .name = "performKeyEquivalent:", .implementation = &areaKeyEquivalent, .types = "B@:@" },
        .{ .name = "textContainerOrigin", .implementation = &areaOrigin, .types = "{CGPoint=dd}@:" },
        .{ .name = "becomeFirstResponder", .implementation = &areaFocused, .types = "B@:" },
        .{ .name = "resignFirstResponder", .implementation = &areaLeft, .types = "B@:" },
    });
    const Scroll = objc.subclass("VaporTextScroll", "NSScrollView", &.{
        .{ .name = "scrollWheel:", .implementation = &areaScrolled, .types = "v@:@" },
    });
    const view = send(id, send(id, TextView, "alloc", .{}), "initWithFrame:", .{rectOf(0, 0, 100, 100)});
    // Asking for the layout manager also makes it use that one, rather than
    // TextKit 2, which has none to measure with.
    _ = send(?id, view, "layoutManager", .{});
    const off = [_][:0]const u8{
        "setRichText:",
        "setImportsGraphics:",
        "setDrawsBackground:",
        "setUsesFontPanel:",
        "setVerticallyResizable:",
        "setHorizontallyResizable:",
        // The text is what is typed, as in a browser.
        "setSmartInsertDeleteEnabled:",
        "setAutomaticQuoteSubstitutionEnabled:",
        "setAutomaticDashSubstitutionEnabled:",
        "setAutomaticTextReplacementEnabled:",
        "setAutomaticSpellingCorrectionEnabled:",
        "setAutomaticLinkDetectionEnabled:",
        "setAutomaticDataDetectionEnabled:",
    };
    for (off) |setting| send(void, view, setting, .{objc.no});
    send(void, view, "setAllowsUndo:", .{objc.yes});
    send(void, view, "setAutoresizingMask:", .{@as(usize, 0)});
    // Only a background: the selected letters keep their colour, and those
    // of an editor that draws its own text over them stay clear.
    const selected = send(id, objc.class("NSMutableDictionary"), "dictionary", .{});
    set(selected, NSBackgroundColorAttributeName, send(id, objc.class("NSColor"), "selectedTextBackgroundColor", .{}));
    send(void, view, "setSelectedTextAttributes:", .{selected});
    const container = send(id, view, "textContainer", .{});
    send(void, container, "setWidthTracksTextView:", .{objc.no});
    send(void, container, "setHeightTracksTextView:", .{objc.no});
    send(void, container, "setLineFragmentPadding:", .{@as(f64, 0)});

    const scroll = send(id, Scroll, "new", .{});
    send(void, scroll, "setAutomaticallyAdjustsContentInsets:", .{objc.no});
    send(void, scroll, "setDrawsBackground:", .{objc.no});
    send(void, scroll, "setAutohidesScrollers:", .{objc.yes});
    send(void, scroll, "setScrollerStyle:", .{@as(isize, 1)});
    send(void, scroll, "setDocumentView:", .{view});
    send(void, entry.view, "addSubview:", .{scroll});
    entry.inner = scroll;
    entry.document = view;
    // Its own, so that what is undone is this text and nothing else.
    entry.undo = objc.new("NSUndoManager");
    try host.by_view.put(gpa, @intFromPtr(view), entry);
    send(void, view, "setDelegate:", .{host.delegate});
}

extern "c" const NSBackgroundColorAttributeName: id;

fn updateArea(entry: *Entry) !void {
    const view = entry.document.?;
    // Not rounded, as the lines of other texts are: an editor draws its text
    // again on lines of this height, and over many the two would part.
    entry.resolved.text.line_height = lineHeightOf(entry.resolved.text);
    const look = entry.resolved.text;
    if (entry.attributes == null or !std.meta.eql(entry.attributes.?, look)) {
        entry.attributes = look;
        styleArea(entry);
    }
    const caret = entry.resolved.caret orelse look.color;
    if (entry.caret == null or !std.meta.eql(entry.caret.?, caret)) {
        entry.caret = caret;
        send(void, view, "setInsertionPointColor:", .{nsColor(caret)});
    }
    const node = entry.node;
    const checks_spelling = if (Native.attributeOf(node, "spellcheck")) |value| !std.ascii.eqlIgnoreCase(value, "false") else true;
    if (objc.isYes(send(objc.BOOL, view, "isContinuousSpellCheckingEnabled", .{})) != checks_spelling)
        send(void, view, "setContinuousSpellCheckingEnabled:", .{objc.boolean(checks_spelling)});
    const disabled = Native.attributeOf(node, "disabled") != null;
    send(void, view, "setEditable:", .{objc.boolean(!disabled and Native.attributeOf(node, "readonly") == null)});
    send(void, view, "setSelectable:", .{objc.boolean(!disabled)});

    var buffer: [128]u8 = undefined;
    if (fieldValues(node, &buffer).value) |value| {
        const is_first = !entry.has_text;
        if (try isGiven(entry, value)) setAreaText(entry, value, is_first);
    }
    // The placeholder may have changed.
    if (areaText(entry).len == 0) send(void, entry.view, "setNeedsDisplay:", .{objc.yes});
}

/// Gives all of the text, and what is typed next, the entry's look.
fn styleArea(entry: *Entry) void {
    const view = entry.document.?;
    const attributes = attributesOf(entry.resolved.text);
    // The line after a last line break has only this to go by.
    send(void, view, "setDefaultParagraphStyle:", .{send(id, attributes, "objectForKey:", .{NSParagraphStyleAttributeName})});
    const storage = send(id, view, "textStorage", .{});
    const all: objc.Range = .{ .length = send(usize, storage, "length", .{}) };
    send(void, storage, "setAttributes:range:", .{ attributes, all });
    send(void, view, "setTypingAttributes:", .{attributes});
}

fn areaText(entry: *const Entry) []const u8 {
    return objc.utf8Of(send(id, entry.document.?, "string", .{}));
}

/// Sets the text from the app. `is_first`: there is nothing to go back to.
/// Else the change can be undone, as the typing it often answers can, and
/// only what differs is replaced, so the cursor stays where it was.
fn setAreaText(entry: *Entry, value: []const u8, is_first: bool) void {
    const view = entry.document.?;
    const old = areaText(entry);
    if (std.mem.eql(u8, old, value)) return;
    host.setting_text = true;
    defer host.setting_text = false;
    defer styleArea(entry);

    const change: Change = .between(old, value);
    const range: objc.Range = .{ .location = utf16Length(old[0..change.start]), .length = utf16Length(old[change.start..change.old_end]) };
    const put = objc.string(value[change.start..change.new_end]);
    if (!is_first) {
        send(void, view, "breakUndoCoalescing", .{});
        // False also when the area is read-only.
        if (objc.isYes(send(objc.BOOL, view, "shouldChangeTextInRange:replacementString:", .{ range, put }))) {
            send(void, send(id, view, "textStorage", .{}), "replaceCharactersInRange:withString:", .{ range, put });
            send(void, view, "didChangeText", .{});
            return;
        }
    }
    send(void, view, "setString:", .{objc.string(value)});
}

/// The part in which two texts differ, on whole letters.
const Change = struct {
    start: usize,
    old_end: usize,
    new_end: usize,

    fn between(old: []const u8, new: []const u8) Change {
        const shortest = @min(old.len, new.len);
        var from: usize = 0;
        while (from < shortest and old[from] == new[from]) from += 1;
        while (from > 0 and (isInside(old, from) or isInside(new, from))) from -= 1;
        var same: usize = 0;
        while (same < shortest - from and old[old.len - 1 - same] == new[new.len - 1 - same]) same += 1;
        while (same > 0 and (isInside(old, old.len - same) or isInside(new, new.len - same))) same -= 1;
        return .{ .start = from, .old_end = old.len - same, .new_end = new.len - same };
    }

    /// Whether `at` is between two bytes of one letter.
    fn isInside(text: []const u8, at: usize) bool {
        return at < text.len and text[at] & 0xC0 == 0x80;
    }
};

/// How long `text` is to AppKit, and to a browser.
fn utf16Length(text: []const u8) usize {
    return std.unicode.calcUtf16LeLen(text) catch text.len;
}

/// How many `rows` or `cols` the page asks for.
fn areaCount(entry: *const Entry, name: []const u8, default: f32) f32 {
    const text = Native.attributeOf(entry.node, name) orelse return default;
    const count = std.fmt.parseInt(u16, text, 10) catch return default;
    return if (count == 0) default else @floatFromInt(count);
}

fn measureArea(context: *anyopaque, _: ?f32) layout.Size {
    const entry: *Entry = @ptrCast(@alignCast(context));
    const look = entry.resolved.text;
    const letter = send(objc.Size, objc.string("0"), "sizeWithAttributes:", .{attributesOf(look)});
    return .{
        .w = @ceil(@as(f32, @floatCast(letter.width)) * areaCount(entry, "cols", 20)),
        .h = lineHeightOf(look) * areaCount(entry, "rows", 2),
    };
}

/// Its padding and border.
fn insetOf(entry: *const Entry) layout.Edges {
    const padding = entry.resolved.layout.padding;
    const border = entry.resolved.layout.border;
    return .{
        .top = padding.top + border.top,
        .right = padding.right + border.right,
        .bottom = padding.bottom + border.bottom,
        .left = padding.left + border.left,
    };
}

/// How large the area's text is, with the padding around it.
fn areaContent(entry: *const Entry) layout.Size {
    const view = entry.document.?;
    const manager = send(id, view, "layoutManager", .{});
    const container = send(id, view, "textContainer", .{});
    send(void, manager, "ensureLayoutForTextContainer:", .{container});
    const used = send(objc.Rect, manager, "usedRectForTextContainer:", .{container});
    // The empty line after a last line break.
    const extra = send(objc.Rect, manager, "extraLineFragmentRect", .{});
    const height = @max(used.origin.y + used.size.height, extra.origin.y + extra.size.height, lineHeightOf(entry.resolved.text));
    const padding = entry.resolved.layout.padding;
    return .{
        .w = @as(f32, @floatCast(@ceil(used.size.width))) + padding.left + padding.right,
        .h = @as(f32, @floatCast(@ceil(height))) + padding.top + padding.bottom,
    };
}

/// Puts the text view inside the border. The padding scrolls with the text.
fn placeArea(entry: *Entry) void {
    const border = entry.resolved.layout.border;
    const padding = entry.resolved.layout.padding;
    const w = @max(0, entry.box.frame.w - border.left - border.right);
    const h = @max(0, entry.box.frame.h - border.top - border.bottom);
    const scroll = entry.inner.?;
    const view = entry.document.?;
    const one_line = entry.resolved.text.nowrap;
    const room: objc.Size = .{ .width = if (one_line) 1e7 else @max(1, w - padding.left - padding.right), .height = 1e7 };
    const container = send(id, view, "textContainer", .{});
    if (!std.meta.eql(room, send(objc.Size, container, "containerSize", .{}))) send(void, container, "setContainerSize:", .{room});

    const may_scroll = scrollsItself(entry);
    send(void, scroll, "setHasVerticalScroller:", .{objc.boolean(may_scroll)});
    send(void, scroll, "setHasHorizontalScroller:", .{objc.boolean(may_scroll and one_line)});
    setFrame(scroll, .{ .x = border.left, .y = border.top, .w = w, .h = h });
    const content = areaContent(entry);
    setFrame(view, .{ .w = if (one_line) @max(w, content.w) else w, .h = @max(h, content.h) });
}

/// Unless the app hides what does not fit.
fn scrollsItself(entry: *const Entry) bool {
    return !entry.resolved.layout.clip_y or entry.resolved.scroll_y;
}

fn drawPlaceholder(entry: *const Entry) void {
    if (areaText(entry).len > 0) return;
    var buffer: [128]u8 = undefined;
    const text = fieldValues(entry.node, &buffer).default orelse Native.attributeOf(entry.node, "placeholder") orelse return;
    // Browsers draw it in the area's own colour, half as strong.
    var faint = entry.resolved.text;
    faint.color = placeholder_color;
    const inset = insetOf(entry);
    const area = rectOf(inset.left, inset.top, @max(0, entry.box.frame.w - inset.left - inset.right), @max(0, entry.box.frame.h - inset.top - inset.bottom));
    send(void, objc.string(text), "drawInRect:withAttributes:", .{ area, attributesOf(faint) });
}

fn areaOrigin(view: id, _: objc.Sel) callconv(.c) objc.Point {
    const entry = entryOf(view) orelse return .{};
    const padding = entry.resolved.layout.padding;
    return .{ .x = padding.left, .y = padding.top };
}

/// What fits scrolls the page around it.
fn areaScrolled(scroll: id, _: objc.Sel, event: id) callconv(.c) void {
    if (entryOf(send(?id, scroll, "documentView", .{}))) |entry| {
        const content = areaContent(entry);
        const room = send(objc.Rect, scroll, "bounds", .{}).size;
        const fits = content.h <= room.height and (content.w <= room.width or !entry.resolved.text.nowrap);
        if (fits or !scrollsItself(entry)) {
            if (send(?id, scroll, "nextResponder", .{})) |next| send(void, next, "scrollWheel:", .{event});
            return;
        }
    }
    objc.sendSuperWith(void, scroll, "NSScrollView", "scrollWheel:", event);
}

fn areaChanged(_: id, _: objc.Sel, notification: id) callconv(.c) void {
    const view = send(id, notification, "object", .{});
    const entry = entryOf(view) orelse return;
    // Before AppKit scrolls to the cursor, which may be on a new line.
    placeArea(entry);
    send(void, entry.view, "setNeedsDisplay:", .{objc.yes});
    if (host.setting_text) return;
    _ = Native.dispatch(entry.node, .input, .{ .value = areaText(entry) });
}

fn areaUndo(_: id, _: objc.Sel, view: id) callconv(.c) ?id {
    const entry = entryOf(view) orelse return null;
    return entry.undo;
}

fn areaFocused(view: id, _: objc.Sel) callconv(.c) objc.BOOL {
    const accepted = objc.sendSuper(objc.BOOL, view, "NSTextView", "becomeFirstResponder");
    if (objc.isYes(accepted)) if (entryOf(view)) |entry| {
        _ = Native.dispatch(entry.node, .focus, .{ .value = areaText(entry) });
    };
    return accepted;
}

fn areaLeft(view: id, _: objc.Sel) callconv(.c) objc.BOOL {
    const accepted = objc.sendSuper(objc.BOOL, view, "NSTextView", "resignFirstResponder");
    if (objc.isYes(accepted)) if (entryOf(view)) |entry| {
        _ = Native.dispatch(entry.node, .change, .{ .value = areaText(entry) });
        _ = Native.dispatch(entry.node, .blur, .{ .value = areaText(entry) });
    };
    return accepted;
}

/// Tells the app of a key before anything is done with it. False when the app
/// takes care of it (`preventDefault`).
fn mayPress(view: id, event: id) bool {
    // Part of a letter still being put together, as in Japanese.
    if (objc.isYes(send(objc.BOOL, view, "hasMarkedText", .{}))) return true;
    // A key with Command comes as a possible menu item, then as a key.
    const at = send(f64, event, "timestamp", .{});
    if (at == host.told) return true;
    host.told = at;
    const entry = entryOf(view) orelse return true;
    return !bubble(entry.node, .keydown, withModifiers(event, .{ .key = keyName(event), .value = areaText(entry) })).prevented;
}

fn areaKeyDown(view: id, _: objc.Sel, event: id) callconv(.c) void {
    const composing = objc.isYes(send(objc.BOOL, view, "hasMarkedText", .{}));
    if (!mayPress(view, event)) return;
    const flags = send(usize, event, "modifierFlags", .{});
    if (!composing and flags & (Modifier.command | Modifier.control | Modifier.option) == 0) {
        const key = keyName(event);
        // In a browser Tab goes to the next field, and Escape does nothing;
        // AppKit would type a tab and offer to complete the word.
        if (std.mem.eql(u8, key, "Escape")) return;
        if (std.mem.eql(u8, key, "Tab")) {
            const way: [:0]const u8 = if (flags & Modifier.shift != 0) "selectKeyViewPrecedingView:" else "selectKeyViewFollowingView:";
            return send(void, host.window, way, .{view});
        }
    }
    objc.sendSuperWith(void, view, "NSTextView", "keyDown:", event);
}

fn areaKeyEquivalent(view: id, _: objc.Sel, event: id) callconv(.c) objc.BOOL {
    // Every view in the window is asked, not only the one with the cursor.
    if (send(?id, host.window, "firstResponder", .{}) != view) return objc.no;
    if (!mayPress(view, event)) return objc.yes;
    return objc.sendSuperWith(objc.BOOL, view, "NSTextView", "performKeyEquivalent:", event);
}

fn areaKeyUp(view: id, _: objc.Sel, event: id) callconv(.c) void {
    if (entryOf(view)) |entry| _ = bubble(entry.node, .keyup, withModifiers(event, .{ .key = keyName(event), .value = areaText(entry) }));
    objc.sendSuperWith(void, view, "NSTextView", "keyUp:", event);
}

/// Shift, Command and the like, which AppKit does not send as keys.
fn areaFlagsChanged(view: id, _: objc.Sel, event: id) callconv(.c) void {
    defer objc.sendSuperWith(void, view, "NSTextView", "flagsChanged:", event);
    const entry = entryOf(view) orelse return;
    const key: struct { []const u8, usize } = switch (send(c_ushort, event, "keyCode", .{})) {
        54, 55 => .{ "Meta", Modifier.command },
        56, 60 => .{ "Shift", Modifier.shift },
        58, 61 => .{ "Alt", Modifier.option },
        59, 62 => .{ "Control", Modifier.control },
        57 => .{ "CapsLock", Modifier.caps_lock },
        else => return,
    };
    const is_down = send(usize, event, "modifierFlags", .{}) & key[1] != 0;
    _ = bubble(entry.node, if (is_down) .keydown else .keyup, withModifiers(event, .{ .key = key[0], .value = areaText(entry) }));
}

/// The key of a key event by its name in a browser (`KeyboardEvent.key`).
fn keyName(event: id) []const u8 {
    const flags = send(usize, event, "modifierFlags", .{});
    // With Command or Control the letter on the key, not a control character.
    const plain = flags & (Modifier.command | Modifier.control) != 0;
    const letters = objc.utf8Of(send(?id, event, if (plain) "charactersIgnoringModifiers" else "characters", .{}) orelse return "Dead");
    if (letters.len == 0) return "Dead";
    const length = std.unicode.utf8ByteSequenceLength(letters[0]) catch return letters;
    if (length > letters.len) return letters;
    return switch (std.unicode.utf8Decode(letters[0..length]) catch return letters) {
        '\r', '\n', 0x03 => "Enter",
        '\t', 0x19 => "Tab",
        0x1B => "Escape",
        0x7F, 0x08 => "Backspace",
        0xF700 => "ArrowUp",
        0xF701 => "ArrowDown",
        0xF702 => "ArrowLeft",
        0xF703 => "ArrowRight",
        0xF728 => "Delete",
        0xF729 => "Home",
        0xF72B => "End",
        0xF72C => "PageUp",
        0xF72D => "PageDown",
        inline 0xF704...0xF70F => |f| std.fmt.comptimePrint("F{d}", .{f - 0xF703}),
        else => letters,
    };
}

// ── What an `Element` asks for ──────────────────────────────────────────────

const elements: Native.Elements = .{
    .number = elementNumber,
    .setNumber = setElementNumber,
    .bounds = elementBounds,
    .resize = resizeElement,
    .translate = translateElement,
    .setStyle = setElementStyle,
    .scrollIntoView = scrollIntoView,
    .focus = focusElement,
    .focused = isElementFocused,
    .value = elementValue,
    .setValue = setElementValue,
    .select = selectText,
    .replaceRange = replaceText,
};

/// The element's entry, with the sizes set before it was asked for in place.
fn entryNamed(element: []const u8) ?*Entry {
    if (host.resized and !host.showing) show() catch |err| log.err("could not show the new sizes: {t}", .{err});
    return host.entries.get(element);
}

fn elementNumber(element: []const u8, name: []const u8) ?f32 {
    const Name = enum {
        offsetWidth,
        offsetHeight,
        offsetTop,
        offsetLeft,
        clientWidth,
        clientHeight,
        clientTop,
        clientLeft,
        scrollWidth,
        scrollHeight,
        scrollTop,
        scrollLeft,
        selectionStart,
        selectionEnd,
    };
    const wanted = std.meta.stringToEnum(Name, name) orelse return null;
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const entry = entryNamed(element) orelse return null;
    const frame = entry.box.frame;
    const border = entry.resolved.layout.border;
    const client: layout.Size = .{ .w = frame.w - border.left - border.right, .h = frame.h - border.top - border.bottom };
    switch (wanted) {
        .offsetWidth => return frame.w,
        .offsetHeight => return frame.h,
        .offsetTop, .offsetLeft => {
            const at = boundsOf(entry.view);
            const from = offsetOrigin(entry);
            return if (wanted == .offsetTop) at.y - from.y else at.x - from.x;
        },
        .clientWidth => return client.w,
        .clientHeight => return client.h,
        .clientTop => return border.top,
        .clientLeft => return border.left,
        .scrollWidth, .scrollHeight => {
            const content: layout.Size = switch (entry.kind) {
                .area => areaContent(entry),
                // From the outer corner to where the content ends.
                .box => .{ .w = entry.box.content.w - border.left, .h = entry.box.content.h - border.top },
                else => .{},
            };
            // Text that wraps is never wider than its area.
            if (entry.kind == .area and !entry.resolved.text.nowrap and wanted == .scrollWidth) return client.w;
            return if (wanted == .scrollWidth) @max(client.w, content.w) else @max(client.h, content.h);
        },
        .scrollTop, .scrollLeft => {
            if (entry.document == null) return 0;
            const shown = send(objc.Rect, send(id, entry.inner.?, "contentView", .{}), "bounds", .{});
            return @floatCast(if (wanted == .scrollTop) shown.origin.y else shown.origin.x);
        },
        .selectionStart, .selectionEnd => {
            const range = send(objc.Range, editorOf(entry) orelse return 0, "selectedRange", .{});
            return @floatFromInt(range.location + if (wanted == .selectionEnd) range.length else 0);
        },
    }
}

/// Where the offsets of `entry` count from: inside the border of the nearest
/// element around it that has a position, or the window.
fn offsetOrigin(entry: *const Entry) Point {
    var target = entry.node.parent;
    while (target) |node| : (target = node.parent) {
        const around = host.entries.get(node.uuid) orelse continue;
        if (around.resolved.layout.position == .static) continue;
        const at = boundsOf(around.view);
        const border = around.resolved.layout.border;
        return .{ .x = at.x + border.left, .y = at.y + border.top };
    }
    return .{ .x = 0, .y = 0 };
}

const Point = struct { x: f32, y: f32 };

/// The view's box in the window, from the top left.
fn boundsOf(view: id) layout.Rect {
    const at = send(objc.Rect, host.content, "convertRect:fromView:", .{ boxIn(view), view });
    return .{ .x = @floatCast(at.origin.x), .y = @floatCast(at.origin.y), .w = @floatCast(at.size.width), .h = @floatCast(at.size.height) };
}

fn elementBounds(element: []const u8) ?Vapor.lib.Bounds {
    const entry = entryNamed(element) orelse return null;
    const at = boundsOf(entry.view);
    return .{ .top = at.y, .left = at.x, .right = at.x + at.w, .bottom = at.y + at.h, .width = at.w, .height = at.h };
}

fn setElementNumber(element: []const u8, name: []const u8, value: f32) void {
    const down = std.mem.eql(u8, name, "scrollTop");
    if (!down and !std.mem.eql(u8, name, "scrollLeft")) return;
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const entry = entryNamed(element) orelse return;
    const document = entry.document orelse return;
    const scroll = entry.inner.?;
    const clip = send(id, scroll, "contentView", .{});
    const shown = send(objc.Rect, clip, "bounds", .{});
    const all = send(objc.Rect, document, "frame", .{}).size;
    var to = shown.origin;
    if (down) {
        to.y = std.math.clamp(value, 0, @max(0, all.height - shown.size.height));
    } else {
        to.x = std.math.clamp(value, 0, @max(0, all.width - shown.size.width));
    }
    send(void, clip, "scrollToPoint:", .{to});
    send(void, scroll, "reflectScrolledClipView:", .{clip});
}

fn scrollIntoView(element: []const u8) void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const entry = entryNamed(element) orelse return;
    _ = send(objc.BOOL, entry.view, "scrollRectToVisible:", .{boxIn(entry.view)});
}

fn resizeElement(element: []const u8, changed: *const Forced.Values) void {
    const entry = host.entries.get(element) orelse return;
    if (entry.forced) |forced| if (std.meta.eql(forced, .of(changed))) return;
    entry.forced = .of(changed);
    showSoon();
}

/// Shows what an app set on its elements once the event is handled.
fn showSoon() void {
    if (host.resized) return;
    host.resized = true;
    dispatch_async_f(&_dispatch_main_q, null, showResized);
}

fn translateElement(element: []const u8, x: f32, y: f32) void {
    if (!style.areNumbers(.{ x, y })) return;
    var live = (host.entries.get(element) orelse return).live orelse Live{};
    live.moved = .{ x, y };
    setLive(element, live);
}

fn setElementStyle(element: []const u8, name: []const u8, value: []const u8) void {
    var live = (host.entries.get(element) orelse return).live orelse Live{};
    if (std.mem.eql(u8, name, "opacity")) {
        const opacity = std.fmt.parseFloat(f32, value) catch return;
        if (!style.areNumbers(.{opacity})) return;
        live.opacity = std.math.clamp(opacity, 0, 1);
    } else if (std.mem.eql(u8, name, "visibility")) {
        live.hidden = !std.mem.eql(u8, value, "visible");
    } else if (std.mem.eql(u8, name, "transition")) {
        live.transition = if (value.len > 0) .parse(value) else null;
    } else return reportOnce("element style", "only opacity, visibility and transition can be set on an Element natively, not e.g. {s}", .{name});
    setLive(element, live);
}

fn setLive(element: []const u8, live: Live) void {
    const entry = host.entries.get(element).?;
    if (entry.live) |old| if (std.meta.eql(old, live)) return;
    entry.live = live;
    showSoon();
}

/// The control in which the element's text is, or the element's own view.
fn focusTarget(entry: *const Entry) id {
    return switch (entry.kind) {
        .area => entry.document.?,
        .field => entry.inner.?,
        else => entry.view,
    };
}

fn focusElement(element: []const u8) void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const entry = entryNamed(element) orelse return;
    if (isFocused(entry)) return;
    const target = focusTarget(entry);
    if (!objc.isYes(send(objc.BOOL, target, "acceptsFirstResponder", .{}))) return;
    _ = send(objc.BOOL, host.window, "makeFirstResponder:", .{target});
}

fn isFocused(entry: *const Entry) bool {
    // The one typing in a field is its editor.
    if (entry.kind == .field) return editorOf(entry) != null;
    return send(?id, host.window, "firstResponder", .{}) == focusTarget(entry);
}

fn isElementFocused(element: []const u8) bool {
    return isFocused(host.entries.get(element) orelse return false);
}

/// The NSTextView with the element's text; a field has one while typed in.
fn editorOf(entry: *const Entry) ?id {
    return switch (entry.kind) {
        .area => entry.document,
        .field => send(?id, entry.inner.?, "currentEditor", .{}),
        else => null,
    };
}

/// What is in the text field or area.
fn typedText(entry: *const Entry) ?[]const u8 {
    return switch (entry.kind) {
        .area => areaText(entry),
        .field => fieldText(entry.inner.?),
        else => null,
    };
}

fn elementValue(element: []const u8) ?[]const u8 {
    return typedText(host.entries.get(element) orelse return null);
}

fn setElementValue(element: []const u8, value: []const u8) void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const entry = host.entries.get(element) orelse return;
    switch (entry.kind) {
        .area => setAreaText(entry, value, false),
        .field => setFieldText(entry.inner.?, value),
        else => {},
    }
}

/// `first` to `end` within the text, which AppKit insists on.
fn rangeIn(editor: id, first: usize, end: usize) objc.Range {
    const length = send(usize, send(id, editor, "string", .{}), "length", .{});
    const from = @min(first, length);
    return .{ .location = from, .length = @max(from, @min(end, length)) - from };
}

fn selectText(element: []const u8, first: usize, end: usize) void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const editor = editorOf(host.entries.get(element) orelse return) orelse return;
    const range = rangeIn(editor, first, end);
    send(void, editor, "setSelectedRange:", .{range});
    send(void, editor, "scrollRangeToVisible:", .{range});
}

fn replaceText(element: []const u8, first: usize, end: usize, text: []const u8) void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    focusElement(element);
    const editor = editorOf(host.entries.get(element) orelse return) orelse return;
    send(void, editor, "insertText:replacementRange:", .{ objc.string(text), rangeIn(editor, first, end) });
}

// ── Events ──────────────────────────────────────────────────────────────────

const EventType = Vapor.Types.EventType;
const EventData = lib.Event.NativeData;

fn entryOf(view: ?id) ?*Entry {
    // Views go when the autorelease pool is emptied, which may be after `stop`.
    if (Native.host == null) return null;
    return host.by_view.get(@intFromPtr(view orelse return null));
}

/// Sends an event to the element and then its ancestors. Returns what they
/// asked for.
fn bubble(node: *UINode, event_type: EventType, data: EventData) @TypeOf(lib.Event.native_outcome) {
    lib.Event.native_outcome = .{};
    var target: ?*UINode = node;
    while (target) |current| : (target = current.parent) {
        _ = Native.dispatch(current, event_type, data);
        if (lib.Event.native_outcome.stopped) break;
    }
    return lib.Event.native_outcome;
}

/// `data` with the modifier keys held during `event`.
fn withModifiers(event: id, data: EventData) EventData {
    const flags = send(usize, event, "modifierFlags", .{});
    var out = data;
    out.shift = flags & Modifier.shift != 0;
    out.ctrl = flags & Modifier.control != 0;
    out.alt = flags & Modifier.option != 0;
    out.meta = flags & Modifier.command != 0;
    return out;
}

const Modifier = struct {
    const caps_lock: usize = 1 << 16;
    const shift: usize = 1 << 17;
    const control: usize = 1 << 18;
    const option: usize = 1 << 19;
    const command: usize = 1 << 20;
};

const MouseData = struct {
    numbers: [2]EventData.Number,

    fn read(event: id) MouseData {
        return .at(send(objc.Point, event, "locationInWindow", .{}));
    }

    fn at(in_window: objc.Point) MouseData {
        const point = send(objc.Point, host.content, "convertPoint:fromView:", .{ in_window, @as(?id, null) });
        return .{ .numbers = .{
            .{ .name = "clientX", .value = @floatCast(point.x) },
            .{ .name = "clientY", .value = @floatCast(point.y) },
        } };
    }

    fn data(self: *const MouseData, event: id) EventData {
        return withModifiers(event, .{ .numbers = &self.numbers });
    }
};

fn mouseDown(view: id, _: objc.Sel, event: id) callconv(.c) void {
    // A click beside a text field ends typing, as in a browser.
    _ = send(objc.BOOL, host.window, "makeFirstResponder:", .{@as(?id, null)});
    const entry = entryOf(view) orelse return;
    host.pressed = view;
    const mouse: MouseData = .read(event);
    _ = bubble(entry.node, .mousedown, mouse.data(event));
    _ = bubble(entry.node, .pointerdown, mouse.data(event));
}

fn mouseUp(view: id, _: objc.Sel, event: id) callconv(.c) void {
    const pressed = host.pressed;
    host.pressed = null;
    const entry = entryOf(view) orelse return;
    const mouse: MouseData = .read(event);
    _ = bubble(entry.node, .mouseup, mouse.data(event));
    _ = bubble(entry.node, .pointerup, mouse.data(event));
    if (pressed != view) return;

    const at = send(objc.Point, view, "convertPoint:fromView:", .{ send(objc.Point, event, "locationInWindow", .{}), @as(?id, null) });
    const size = send(objc.Rect, view, "bounds", .{}).size;
    if (at.x < 0 or at.y < 0 or at.x > size.width or at.y > size.height) return;
    _ = Native.click(entry.node, mouse.data(event));
    if (send(isize, event, "clickCount", .{}) == 2) _ = bubble(entry.node, .dblclick, mouse.data(event));
}

/// Watches the mouse over the whole window. What it is over is looked up each
/// time: with an area for each element, macOS lost the exit of one that was
/// left while a render replaced its area, and it stayed hovered.
fn trackPointer(content: id) void {
    const entered_and_exited: usize = 0x01;
    const moved: usize = 0x02;
    const active_in_key_window: usize = 0x20;
    const in_visible_rect: usize = 0x200;
    const area = send(id, send(id, objc.class("NSTrackingArea"), "alloc", .{}), "initWithRect:options:owner:userInfo:", .{
        objc.Rect{}, entered_and_exited | moved | active_in_key_window | in_visible_rect, content, @as(?id, null),
    });
    defer objc.release(area);
    send(void, content, "addTrackingArea:", .{area});
    send(void, send(id, objc.class("NSNotificationCenter"), "defaultCenter", .{}), "addObserver:selector:name:object:", .{
        host.delegate, objc.sel("viewScrolled:"), objc.string("NSViewBoundsDidChangeNotification"), @as(?id, null),
    });
}

fn mouseMoved(view: id, _: objc.Sel, event: id) callconv(.c) void {
    // Views inside pass on what their own areas tell them.
    if (Native.host == null or view != host.content) return;
    host.pointer = send(objc.Point, event, "locationInWindow", .{});
    updateHover(event);
    if (host.under_pointer.items.len == 0) return;
    const mouse: MouseData = .read(event);
    const node = host.under_pointer.items[0].node;
    _ = bubble(node, .pointermove, mouse.data(event));
    _ = bubble(node, .mousemove, mouse.data(event));
}

fn mouseExited(view: id, _: objc.Sel, event: id) callconv(.c) void {
    if (Native.host == null or view != host.content) return;
    host.pointer = send(objc.Point, event, "locationInWindow", .{});
    leaveWindow(event);
}

/// Another window took over: this one is not told of the mouse until it is
/// back in front.
fn windowResigned(_: id, _: objc.Sel, _: id) callconv(.c) void {
    if (Native.host != null) leaveWindow(null);
}

fn leaveWindow(event: ?id) void {
    if (host.pointer == null) return;
    setHovered(&.{}, event);
    host.pointer = null;
}

fn viewScrolled(_: id, _: objc.Sel, _: id) callconv(.c) void {
    if (Native.host == null or host.pointer == null or host.scrolled) return;
    host.scrolled = true;
    dispatch_async_f(&_dispatch_main_q, null, hoverScrolled);
}

fn hoverScrolled(_: ?*anyopaque) callconv(.c) void {
    if (Native.host == null or !host.scrolled) return;
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    host.scrolled = false;
    updateHover(null);
}

/// Finds what is under the mouse, and tells what it left and entered. `event`
/// is null when the page moved and not the mouse.
fn updateHover(event: ?id) void {
    const at = host.pointer orelse return;
    host.pointing = true;
    var view = send(?id, host.content, "hitTest:", .{at});
    host.pointing = false;
    // A text field has views of its own.
    const innermost = while (view) |v| : (view = send(?id, v, "superview", .{})) {
        if (entryOf(v)) |entry| break entry;
    } else null;

    var under: std.ArrayList(*Entry) = .empty;
    defer under.deinit(gpa);
    var target: ?*UINode = if (innermost) |entry| entry.node else null;
    while (target) |node| : (target = node.parent) {
        under.append(gpa, host.entries.get(node.uuid) orelse continue) catch return;
    }
    setHovered(under.items, event);
}

/// Makes `under`, the innermost first, the elements under the mouse.
fn setHovered(under: []const *Entry, event: ?id) void {
    if (std.mem.eql(*Entry, under, host.under_pointer.items)) return;
    const before = host.under_pointer;
    host.under_pointer = .empty;
    host.under_pointer.appendSlice(gpa, under) catch {};
    var left = before;
    defer left.deinit(gpa);

    var restyled = false;
    for (left.items) |entry| if (std.mem.indexOfScalar(*Entry, under, entry) == null) {
        hover(entry, event, false);
        restyled = restyled or entry.resolved.has_hover;
    };
    var i = under.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.indexOfScalar(*Entry, left.items, under[i]) != null) continue;
        hover(under[i], event, true);
        restyled = restyled or under[i].resolved.has_hover;
    }
    if (restyled) show() catch |err| log.err("could not show the hover style: {t}", .{err});
}

fn hover(entry: *Entry, event: ?id, inside: bool) void {
    entry.hovered = inside;
    const types: []const EventType = if (inside)
        &.{ .pointerenter, .mouseenter, .pointerover, .mouseover }
    else
        &.{ .pointerleave, .mouseleave, .pointerout, .mouseout };
    const mouse: MouseData = .at(host.pointer.?);
    const data: EventData = if (event) |e| mouse.data(e) else .{ .numbers = &mouse.numbers };
    for (types) |event_type| _ = Native.dispatch(entry.node, event_type, data);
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
    if (entry) |e| if (e.live) |live| if (live.hidden == true) return null;

    const subviews = send(id, view, "subviews", .{});
    var i = send(usize, subviews, "count", .{});
    while (i > 0) {
        i -= 1;
        const subview = send(id, subviews, "objectAtIndex:", .{i});
        if (send(?id, subview, "hitTest:", .{at})) |found| return found;
    }
    if (!inside) return null;
    if (entry) |e| if (e.kind == .text and e.node.event_handlers == null and !host.pointing) return null;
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
        .{ .name = "windowDidResignKey:", .implementation = &windowResigned, .types = "v@:@" },
        .{ .name = "viewScrolled:", .implementation = &viewScrolled, .types = "v@:@" },
        .{ .name = "nextFrame:", .implementation = &linkFired, .types = "v@:@" },
        .{ .name = "textDidChange:", .implementation = &areaChanged, .types = "v@:@" },
        .{ .name = "undoManagerForTextView:", .implementation = &areaUndo, .types = "@@:@" },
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
        if (bubble(node, .keydown, .{ .key = key[1], .value = fieldText(field) }).prevented) return objc.yes;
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

/// Emptied once read, not removed: Zig holds on to the list of variables it
/// started with, which must not get shorter.
const restart_path = "VAPOR_RESTART_PATH";
extern "c" fn setenv(name: [*:0]const u8, value: [*:0]const u8, overwrite: c_int) c_int;

/// What loading a page is in a browser: the app starts over, at `path`, with
/// nothing left in memory. The process stays the same one.
fn restart(path: []const u8) void {
    startOver(path) catch |err| log.err("could not start over at {s}: {t}", .{ path, err });
}

fn startOver(path: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const arguments = send(id, send(id, objc.class("NSProcessInfo"), "processInfo", .{}), "arguments", .{});
    const argv = try arena.allocSentinel(?[*:0]const u8, send(usize, arguments, "count", .{}), null);
    for (argv, 0..) |*argument, i| argument.* = try arena.dupeSentinel(u8, objc.utf8Of(send(id, arguments, "objectAtIndex:", .{i})), 0);
    const program = send(id, send(id, objc.class("NSBundle"), "mainBundle", .{}), "executablePath", .{});
    if (setenv(restart_path, try arena.dupeSentinel(u8, path, 0), 1) != 0) return error.OutOfMemory;
    services.finishSaving();
    _ = std.c.execve(try arena.dupeSentinel(u8, objc.utf8Of(program), 0), argv, std.c.environ);
    _ = setenv(restart_path, "", 1);
    return error.CannotRestart;
}

fn openUrl(url: []const u8) void {
    // A page of the app's own.
    if (std.mem.startsWith(u8, url, "/") and !std.mem.startsWith(u8, url, "//")) return restart(url);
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
        .{ .name = "mouseExited:", .implementation = &mouseExited, .types = "v@:@" },
        .{ .name = "mouseMoved:", .implementation = &mouseMoved, .types = "v@:@" },
        .{ .name = "keyDown:", .implementation = &keyDown, .types = "v@:@" },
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

fn drawRect(view: id, _: objc.Sel, _: objc.Rect) callconv(.c) void {
    const entry = entryOf(view) orelse return;
    const box = entry.resolved.box;
    const size = boxIn(view).size;
    painting.drawBox(view, &box, size.width, size.height);
    const border = box.border;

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
    if (entry.kind == .area) return drawPlaceholder(entry);
    if (entry.kind != .text) return;
    const attributed = entry.attributed orelse return;
    const padding = entry.resolved.layout.padding;
    // As laid out; the view's own size is in whole pixels.
    const frame = entry.box.frame;
    const width = frame.w - padding.left - padding.right - border.left - border.right;
    const height = frame.h - padding.top - padding.bottom - border.top - border.bottom;
    const share = alignmentOf(entry);
    const taken: layout.Size = if (share[0] + share[1] > 0) measureText(entry, width) else .{};
    const shortens = entry.resolved.text.ellipsis or entry.resolved.text.max_lines > 0;
    const area = rectOf(
        padding.left + border.left + (width - taken.w) * share[0],
        padding.top + border.top + (height - taken.h) * share[1],
        // Not cut off when it may not wrap.
        if (entry.resolved.text.nowrap and !entry.resolved.text.ellipsis) 1e7 else if (entry.resolved.text.ellipsis) width + rounding else wrapWidth(entry, width),
        // Lines that do not fit this are left out.
        if (shortens) withoutHiddenLines(entry, .{ .w = width, .h = height }).h else 1e7,
    );
    const options = uses_line_fragment_origin | (if (shortens) truncates_last_line else 0);
    // Icons are drawn thin, as icon fonts ask browsers to with
    // `-webkit-font-smoothing: antialiased`.
    const context = if (entry.node.type == .Icon) send(?id, objc.class("NSGraphicsContext"), "currentContext", .{}) else null;
    if (context) |graphics| {
        send(void, graphics, "saveGraphicsState", .{});
        CGContextSetShouldSmoothFonts(send(*anyopaque, graphics, "CGContext", .{}), false);
    }
    defer if (context) |graphics| send(void, graphics, "restoreGraphicsState", .{});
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
        while (host.render_queued.load(.acquire) or host.resized or host.scrolled) : (turns += 1) {
            if (turns == 100) return error.NeverSettles;
            _ = CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, 1);
        }
    }

    /// Lets transitions and animations take their time from here on, by a clock
    /// only `advance` moves. Until then they are at their end at once.
    pub fn play() void {
        host.still = false;
        host.calm = false;
        // Long after what was there began.
        host.clock = services.now() + 1_000_000;
    }

    /// The same with Reduce motion on.
    pub fn playCalmly() void {
        play();
        host.calm = true;
    }

    /// Moves the clock and shows the frame of that moment.
    pub fn advance(ms: f64) !void {
        host.clock.? += ms;
        nextFrame();
        try settle();
    }

    /// Whether anything still moves.
    pub fn isMoving() bool {
        return host.moving.items.len + host.ghosts.items.len > 0;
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
        return boundsOf((try find(element)).view);
    }

    /// The font an element's text is drawn in.
    pub fn fontName(element: []const u8) ![]const u8 {
        const entry = try find(element);
        return objc.utf8Of(send(id, fontOf(entry.resolved.text), "fontName", .{}));
    }

    /// The text on screen in a text element, or typed in a field. Valid until
    /// the next event.
    pub fn text(element: []const u8) ![]const u8 {
        const entry = try find(element);
        if (entry.kind != .field and entry.kind != .area) return entry.text;
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const S = struct {
            var buffer: [4096]u8 = undefined;
        };
        return std.fmt.bufPrint(&S.buffer, "{s}", .{typedText(entry).?});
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

    /// Puts the cursor in the text field or area.
    pub fn focus(element: []const u8) !void {
        _ = try find(element);
        focusElement(element);
        try settle();
    }

    pub const Held = struct { shift: bool = false, control: bool = false, option: bool = false, command: bool = false };

    /// Presses and releases a key in the text area with the cursor: the
    /// letter it types, or its code in AppKit, such as "\u{F700}" for up.
    pub fn press(key: []const u8, held: Held) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const S = struct {
            var at: f64 = 1;
        };
        S.at += 1;
        const view = send(?id, host.window, "firstResponder", .{}) orelse return error.NothingFocused;
        var flags: usize = 0;
        if (held.shift) flags |= Modifier.shift;
        if (held.control) flags |= Modifier.control;
        if (held.option) flags |= Modifier.option;
        if (held.command) flags |= Modifier.command;
        const down: usize = 10;
        const up: usize = 11;
        for ([_]usize{ down, up }) |event_type| {
            const event = send(id, objc.class("NSEvent"), "keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:", .{
                event_type,       objc.Point{},     flags,   S.at,             send(isize, host.window, "windowNumber", .{}), @as(?id, null),
                objc.string(key), objc.string(key), objc.no, @as(c_ushort, 0),
            });
            if (event_type == up) {
                send(void, view, "keyUp:", .{event});
            } else if (!held.command or !objc.isYes(send(objc.BOOL, host.window, "performKeyEquivalent:", .{event}))) {
                send(void, view, "keyDown:", .{event});
            }
        }
        try settle();
    }

    /// Edit > Undo.
    pub fn undo() !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const view = send(?id, host.window, "firstResponder", .{}) orelse return error.NothingFocused;
        send(void, send(id, view, "undoManager", .{}), "undo", .{});
        try settle();
    }

    /// Turns the mouse wheel over the element, down by `by`. With a `phase` it
    /// is a swipe on a trackpad: 1 begins it, 2 goes on, 4 ends it.
    pub fn scroll(element: []const u8, by: i32, phase: i64) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const pixels: u32 = 0;
        const wheel = CGEventCreateScrollWheelEvent(null, pixels, 1, -by) orelse return error.NoEvent;
        defer CFRelease(wheel);
        const scroll_phase: u32 = 99;
        CGEventSetIntegerValueField(wheel, scroll_phase, phase);
        const view = (try find(element)).view;
        send(void, view, "scrollWheel:", .{send(id, objc.class("NSEvent"), "eventWithCGEvent:", .{wheel})});
        // AppKit moves it over the next few frames.
        const until = services.now() + 250;
        while (services.now() < until) _ = CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, 0);
        try settle();
    }

    extern "c" fn CGEventCreateScrollWheelEvent(source: ?*anyopaque, unit: u32, wheels: u32, by: i32, ...) ?*anyopaque;
    extern "c" fn CGEventSetIntegerValueField(event: *anyopaque, field: u32, value: i64) void;
    extern "c" fn CFRelease(object: *anyopaque) void;

    /// Moves the mouse to a point in the element, from its top left. Null
    /// takes it out of the window.
    pub fn moveMouse(element: []const u8, to: ?[2]f32) !void {
        const pool = objc.poolPush();
        defer objc.poolPop(pool);
        const box = try frame(element);
        const by = to orelse .{ -1, -1 };
        const at: objc.Point = .{ .x = box.x + by[0], .y = box.y + by[1] };
        const moved: usize = 5;
        const event = send(id, objc.class("NSEvent"), "mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:", .{
            moved,          send(objc.Point, host.content, "convertPoint:toView:", .{ at, @as(?id, null) }), @as(usize, 0), @as(f64, 0), send(isize, host.window, "windowNumber", .{}),
            @as(?id, null), @as(isize, 0),                                                                   @as(isize, 0), @as(f32, 0),
        });
        if (to == null) send(void, host.content, "mouseExited:", .{event}) else send(void, host.content, "mouseMoved:", .{event});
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
