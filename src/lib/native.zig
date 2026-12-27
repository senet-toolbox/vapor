//! Running an app without a browser: what a native host (native/macos) gives
//! vapor, and what it and `Vapor.testing` share, i.e. sending events to nodes
//! and following navigation. Unused in the browser, where the JS runtime does
//! this.

const std = @import("std");
const Vapor = @import("vapor.zig");
pub const UINode = @import("UITree.zig").UINode;
const Event = @import("Event.zig");
const Navigation = @import("navigation.zig");
const types = @import("types.zig");

/// What vapor asks of the platform it runs on.
pub const Host = struct {
    /// Render again soon. Several requests before that render make one.
    requestRender: *const fn () void,
    /// Open `url` outside the app.
    openUrl: *const fn (url: []const u8) void,
};

/// The running host; null in the browser, in tests and while prerendering.
pub var host: ?Host = null;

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

/// Shows the next theme; with two, the other one.
pub fn toggleTheme() void {
    if (theme_count == 0) return;
    theme_index = (theme_index + 1) % theme_count;
    if (host) |h| h.requestRender();
}

/// A packed colour as red, green, blue (0 to 255) and alpha (0 to 1), with a
/// theme token looked up in the theme on screen. Null when it has no colour.
pub fn resolveColor(color: types.PackedColor) ?types.Rgba {
    if (color.has_color) return color.color;
    if (!color.has_token) return null;
    const theme = currentTheme() orelse return null;
    const wanted = @tagName(color.token.token);
    const Colors = @TypeOf(theme.theme);
    inline for (@typeInfo(Colors).@"struct".fields) |field| {
        if (field.type == types.Color and std.mem.eql(u8, field.name, wanted)) {
            // As in the CSS variables, a theme's own colours are literals.
            const found = switch (@field(theme.theme, field.name)) {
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
        var event: Event = .{ .id = Vapor.hashKey(node.uuid) +% @intFromEnum(event_type), .type = event_type };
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
        if (dispatch(current, .click, data)) handled = true;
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
                try Vapor.allocator_global.dupeZ(u8, "/root")
            else
                try std.fmt.allocPrintSentinel(Vapor.allocator_global, "/root{s}", .{path}, 0);
            // renderCycle owns the route from here and frees it later.
            try Vapor.renderCycle(route.ptr);
            if (!try self.follow()) return;
        }
    }
};
