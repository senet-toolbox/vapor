//! Running an app without a browser: what a native host (native/macos) gives
//! vapor, and what it and `Vapor.testing` share, i.e. sending events to nodes
//! and following navigation. Unused in the browser, where the JS runtime does
//! this.

const std = @import("std");
const Vapor = @import("vapor.zig");
pub const UINode = @import("UITree.zig").UINode;
const Event = @import("Event.zig");
const Navigation = @import("navigation.zig");
const Fetch = @import("fetch.zig");
const Timers = @import("timers.zig");
const types = @import("types.zig");
const Element = @import("element.zig").Element;
const Accessibility = @import("accessibility.zig");

/// What vapor asks of the platform it runs on. Everything is called on the
/// thread that renders, and the host calls back on it.
pub const Host = struct {
    /// Render again soon. Several requests before that render make one.
    requestRender: *const fn () void,
    /// Open `url` outside the app.
    openUrl: *const fn (url: []const u8) void,
    /// Milliseconds since the app started.
    now: *const fn () f64,
    /// Call `fireTimer(token)` once, after `ms` milliseconds.
    after: *const fn (ms: u32, token: usize) void,
    /// Send a request, and call `fetchDone(id, ...)` when it is over, never
    /// before this returns. `url` and `options` are only valid until then.
    fetch: *const fn (id: u32, url: []const u8, options: *const Fetch.Options) void,
    /// Put `text` on the clipboard.
    copyText: *const fn (text: []const u8) void,
    /// Keep `value` under `key` until after the app has quit.
    save: *const fn (key: []const u8, value: []const u8) void,
    /// What was saved under `key`; valid until the next call.
    load: *const fn (key: []const u8) ?[]const u8,
    /// Forget everything saved.
    clearSaved: *const fn () void,
    elements: Elements,
};

/// What an `Element` handle, `Vapor.focus` and the like do to what is on
/// screen. Elements go by their id; for one that is not there nothing happens.
pub const Elements = struct {
    /// A number the DOM has of an element, by its name there: "scrollHeight",
    /// "clientWidth", "selectionStart", ... Null for a name it does not know.
    number: *const fn (element: []const u8, name: []const u8) ?f32,
    /// Sets one of those: "scrollTop", "scrollLeft".
    setNumber: *const fn (element: []const u8, name: []const u8, value: f32) void,
    /// The box in the window, from its top left.
    bounds: *const fn (element: []const u8) ?Vapor.Bounds,
    /// Give the element the sizes and offsets in `style`, whatever a render
    /// says, until it goes.
    resize: *const fn (element: []const u8, style: *const Element.AttributesValues) void,
    /// Moves the element from where the page has it, until it goes.
    translate: *const fn (element: []const u8, x: f32, y: f32) void,
    /// Sets a CSS property, by its name there: "opacity", "visibility".
    setStyle: *const fn (element: []const u8, name: []const u8, value: []const u8) void,
    scrollIntoView: *const fn (element: []const u8) void,
    focus: *const fn (element: []const u8) void,
    focused: *const fn (element: []const u8) bool,
    /// What a text field holds; valid until the event being handled is over.
    value: *const fn (element: []const u8) ?[]const u8,
    /// Not typing: the field's `input` handlers are not called.
    setValue: *const fn (element: []const u8, value: []const u8) void,
    /// Offsets in a text are in UTF-16 units, as the DOM's.
    select: *const fn (element: []const u8, start: usize, end: usize) void,
    /// As if typed over `start` to `end`: it can be undone, and the field's
    /// `input` handlers are called.
    replaceRange: *const fn (element: []const u8, start: usize, end: usize, text: []const u8) void,
};

/// The host's `Elements`, when a host is running.
pub fn elements() ?*const Elements {
    return if (host) |*running| &running.elements else null;
}

/// The element whose `.onResize` hook is `callback` has another size, or is new
/// on the page. For the host to call after a render, never during one.
pub fn resized(callback: u32, entry: Vapor.Kit.ResizeEntry) void {
    const erased = Vapor.resize_callbacks.get(callback) orelse return;
    erased.callFn(erased.ctx, entry);
}

/// The value given to `node` with `.attribute(name, value)`.
pub fn attributeOf(node: *const UINode, name: []const u8) ?[]const u8 {
    const attributes = Accessibility.attribute_map.get(Vapor.hashKey(node.uuid)) orelse return null;
    // The last one set wins.
    var i = attributes.len;
    while (i > 0) {
        i -= 1;
        if (std.ascii.eqlIgnoreCase(attributes[i].name, name)) return attributes[i].value;
    }
    return null;
}

/// The running host; null in the browser, in tests and while prerendering.
pub var host: ?Host = null;

/// What the app gave `setFonts`.
pub var fonts: ?Vapor.Fonts.Fonts = null;

const max_themes = 8;
var themes: [max_themes]types.ThemeDefinition = undefined;
var theme_count: usize = 0;
var theme_index: usize = 0;

/// Keeps the themes given to `setGlobalStyleVariables`, whose CSS variables
/// only a browser can read. The default one is shown first.
pub fn setThemes(catalog: []const types.ThemeDefinition) void {
    theme_count = @min(catalog.len, max_themes);
    theme_index = 0;
    for (catalog[0..theme_count], 0..) |definition, i| {
        themes[i] = definition;
        if (definition.default) theme_index = i;
    }
}

/// The theme on screen, or null when the app set none.
pub fn currentTheme() ?*const types.ThemeDefinition {
    if (theme_index >= theme_count) return null;
    return &themes[theme_index];
}

/// Shows the next theme; with two, the other one. The choice is saved under
/// "theme", as the JS runtime does.
pub fn toggleTheme() void {
    if (theme_count == 0) return;
    theme_index = (theme_index + 1) % theme_count;
    const h = host orelse return;
    h.save("theme", themes[theme_index].name);
    h.requestRender();
}

/// Shows the theme saved by `toggleTheme`, or else, on a dark system, the one
/// named "dark". Returns the name of the theme on screen.
pub fn restoreTheme(system_is_dark: bool) ?[]const u8 {
    const saved = if (host) |h| h.load("theme") else null;
    const wanted = saved orelse if (system_is_dark) "dark" else "";
    for (themes[0..theme_count], 0..) |theme, i| {
        if (std.mem.eql(u8, theme.name, wanted)) theme_index = i;
    }
    return if (currentTheme()) |theme| theme.name else null;
}

// ── Timers ──────────────────────────────────────────────────────────────────

const Timer = struct {
    token: usize,
    kind: Kind,
    id: u32,
    ms: u32,

    /// Which of the functions in timers.zig started it.
    const Kind = enum { timeout, interval, plain, frame };
};

var timers: std.ArrayList(Timer) = .empty;
/// Never reused, so a timer that fires late finds nothing.
var last_token: usize = 0;

/// Internal: starts a timer whose callback is registered under `id`. One that
/// `cancelTimeout` could stop is replaced.
pub fn startTimer(kind: Timer.Kind, id: u32, ms: u32) void {
    const h = host orelse return;
    if (kind == .timeout or kind == .interval) stopTimer(id);
    last_token += 1;
    timers.append(std.heap.page_allocator, .{ .token = last_token, .kind = kind, .id = id, .ms = ms }) catch |err| {
        Vapor.report.err("timer not started: {any}", .{err});
        return;
    };
    h.after(ms, last_token);
}

/// Internal: stops the timeout or interval `id`.
pub fn stopTimer(id: u32) void {
    for (timers.items, 0..) |timer, i| {
        if (timer.id != id or timer.kind == .plain or timer.kind == .frame) continue;
        _ = timers.swapRemove(i);
        return;
    }
}

/// For the host: the time of the timer `token` has come.
pub fn fireTimer(token: usize) void {
    const h = host orelse return;
    const index = for (timers.items, 0..) |timer, i| {
        if (timer.token == token) break i;
    } else return;
    const timer = timers.items[index];
    // Before the callback, which may start or stop the same one.
    if (timer.kind == .interval) h.after(timer.ms, token) else _ = timers.swapRemove(index);
    switch (timer.kind) {
        .timeout => Vapor.timeoutCtxFired(timer.id),
        .interval => Vapor.invokeErasedCallback(timer.id),
        .plain => Timers.runPlainTimeout(timer.id),
        .frame => Timers.callAnimationFrameCallback(timer.id),
    }
}

/// For the host, when it stops: no timer fires any more.
pub fn stopTimers() void {
    timers.clearRetainingCapacity();
}

/// For the host: the request `id` is over. Strings are copied.
pub const fetchDone = Fetch.finish;
pub const Fetched = Fetch.Finished;

/// A packed colour as red, green, blue (0 to 255) and alpha (0 to 1), with a
/// theme token looked up in the theme on screen. Null when it has no colour.
pub fn resolveColor(color: types.PackedColor) ?types.Rgba {
    if (color.has_color) return color.color;
    if (!color.has_token) return null;
    const theme = currentTheme() orelse return null;
    const wanted = @tagName(color.token.token);
    const Colors = @TypeOf(theme.theme);
    const info = @typeInfo(Colors).@"struct";
    inline for (info.field_names, info.field_types) |field_name, FieldType| {
        if (FieldType == types.Color and std.mem.eql(u8, field_name, wanted)) {
            // As in the CSS variables, a theme's own colours are literals.
            const found = switch (@field(theme.theme, field_name)) {
                .Literal => |literal| literal,
                .Thematic => return null,
            };
            return adjust(found, color.token);
        }
    }
    return null;
}

fn adjust(color: types.Rgba, token: types.Thematic) types.Rgba {
    if (token.alpha < 0) return .{ .r = color.r, .g = color.g, .b = color.b, .a = 1 };
    if (!token.darken) return .{ .r = color.r, .g = color.g, .b = color.b, .a = token.alpha };
    // color-mix(in srgb, <color>, black <percentage>%)
    const keep = std.math.clamp(1 - token.alpha, 0, 1);
    return .{ .r = scale(color.r, keep), .g = scale(color.g, keep), .b = scale(color.b, keep), .a = 1 };
}

fn scale(channel: u8, by: f32) u8 {
    return @intFromFloat(@round(@as(f32, @floatFromInt(channel)) * by));
}

/// Calls `node`'s own handler for `event_type` with `data` as what its event
/// reads, and asks for a render as the JS runtime does. False when it has no
/// such handler.
pub fn dispatch(node: *UINode, event_type: types.EventType, data: Event.NativeData) bool {
    const handlers = node.event_handlers orelse return false;
    for (handlers.handlers.items) |handler| {
        if (handler.event_type != event_type) continue;
        Event.native_data = data;
        defer Event.native_data = .{};
        var event: Event = .{ .id = Vapor.hashKey(node.uuid) +% @backingInt(event_type), .type = event_type };
        handler.call(&event);
        if (Vapor.mode == .atomic and node.cycle and event_type != .pointermove and event_type != .scroll) Vapor.cycle();
        return true;
    }
    return false;
}

/// Clicks `node`. The click reaches its handlers and then its ancestors', as
/// in the DOM: a `Button`'s callback, an `.onEvent(.click, ...)`, a `Link`,
/// which navigates. False when none of them reacts.
pub fn click(node: *UINode, data: Event.NativeData) bool {
    var handled = false;
    var target: ?*UINode = node;
    while (target) |current| : (target = current.parent) {
        if (Vapor.button_callbacks.get(current.hash)) |callback| {
            callback.call();
            if (Vapor.mode == .atomic) Vapor.cycle();
            handled = true;
        }
        Event.native_outcome = .{};
        if (dispatch(current, .click, data)) handled = true;
        if (Event.native_outcome.stopped) return handled;
        if (current.type == .Link or current.type == .RedirectLink) {
            const href = current.href orelse continue;
            const in_app = href.len > 0 and href[0] == '/';
            if (in_app and (current.type == .Link or host != null)) {
                Navigation.navigate(href);
                handled = true;
            } else if (host) |h| {
                h.openUrl(href);
                handled = true;
            }
        }
    }
    return handled;
}

/// The pages visited, newest last, and the rendering of the newest.
pub const History = struct {
    arena: std.heap.ArenaAllocator,
    paths: std.ArrayList([]const u8) = .empty,

    pub fn init() History {
        return .{ .arena = .init(std.heap.page_allocator) };
    }

    pub fn deinit(self: *History) void {
        self.arena.deinit();
    }

    /// Goes to `path` without rendering it.
    pub fn push(self: *History, path: []const u8) !void {
        const allocator = self.arena.allocator();
        try self.paths.append(allocator, try allocator.dupe(u8, path));
    }

    /// The path of the page on screen; empty before the first.
    pub fn current(self: *const History) []const u8 {
        if (self.paths.items.len == 0) return "";
        return self.paths.items[self.paths.items.len - 1];
    }

    /// Applies a pending `navigate` or `back`; true if the page changed.
    pub fn follow(self: *History) !bool {
        const request = Navigation.native_request;
        Navigation.native_request = .none;
        switch (request) {
            .none => return false,
            .navigate => |to| {
                try self.push(to);
                return true;
            },
            .back => {
                if (self.paths.items.len < 2) return false;
                _ = self.paths.pop();
                return true;
            },
        }
    }

    /// Renders the current page. Navigation from inside a render is followed,
    /// a few hops at most, so a redirect loop fails instead of hanging.
    pub fn render(self: *History) !void {
        var hops: usize = 0;
        while (true) : (hops += 1) {
            if (hops == 8) return error.NavigationLoop;
            const path = self.current();
            if (path.len == 0) return error.NoPageVisited;
            const route = if (std.mem.eql(u8, path, "/"))
                try Vapor.allocator_global.dupeSentinel(u8, "/root", 0)
            else
                try std.fmt.allocPrintSentinel(Vapor.allocator_global, "/root{s}", .{path}, 0);
            // renderCycle owns the route from here and frees it later.
            try Vapor.renderCycle(route.ptr);
            if (!try self.follow()) return;
        }
    }
};
