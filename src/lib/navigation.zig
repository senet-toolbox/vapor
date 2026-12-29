//! Navigation and the window's location: moving between pages, reading the
//! current path and query, opening other URLs, scrolling the window.
//!
//! Outside the browser (prerendering, tests) the location is the route being
//! rendered, and `navigate`/`back` are recorded for `Vapor.testing` to follow.

const std = @import("std");
const Vapor = @import("vapor.zig");
const Wasm = Vapor.Wasm;
const isWasi = Vapor.isWasi;

extern fn navigateWasm(path_ptr: [*]const u8, path_len: usize) void;
extern fn backWasm() void;
extern fn routePushWASM(path_ptr: [*]const u8, path_len: usize) void;
extern fn setWindowLocationWasm(url_ptr: [*]const u8, url_len: usize) void;

/// Natively, the last navigation an app asked for, until `Vapor.testing`
/// follows it.
pub const NativeRequest = union(enum) { none, navigate: []const u8, back };
pub var native_request: NativeRequest = .none;
var native_path_buf: [1024]u8 = undefined;

/// Navigates within the app to `path`, without a page load.
pub fn navigate(path: []const u8) void {
    if (isWasi) {
        navigateWasm(path.ptr, path.len);
    } else {
        const len = @min(path.len, native_path_buf.len);
        @memcpy(native_path_buf[0..len], path[0..len]);
        native_request = .{ .navigate = native_path_buf[0..len] };
        if (Vapor.Native.host) |host| host.requestRender();
    }
}

/// Goes back one entry in the browser history.
pub fn back() void {
    if (isWasi) {
        backWasm();
    } else {
        native_request = .back;
        if (Vapor.Native.host) |host| host.requestRender();
    }
}

/// Adds `path` to the browser history without navigating.
pub fn pushPath(path: []const u8) void {
    if (isWasi) routePushWASM(path.ptr, path.len);
}

/// Leaves the app for `url`, with a full page load. In a Mac window, a path
/// starts the app over at that page, and another URL opens in the browser.
pub fn redirect(url: []const u8) void {
    if (isWasi) {
        setWindowLocationWasm(url.ptr, url.len);
    } else if (Vapor.Native.host) |host| host.openUrl(url);
}

/// Opens `url` in a new tab.
pub fn openTab(url: []const u8) void {
    if (isWasi) {
        Wasm.windowOpenWasm(url.ptr, url.len);
    } else if (Vapor.Native.host) |host| host.openUrl(url);
}

/// The current URL path, e.g. "/users/42", without a trailing slash: a
/// server that adds one ("/users/42/") reaches the same page, and the path
/// compares equal to the route's. `getWindowPath()` is the URL's as it is.
pub fn currentPath() []const u8 {
    if (isWasi) return withoutTrailingSlash(std.mem.span(Wasm.getWindowInformationWasm()));
    const prefix = "/root";
    if (!std.mem.startsWith(u8, Vapor.current_route, prefix)) return Vapor.current_route;
    const rest = Vapor.current_route[prefix.len..];
    return if (rest.len == 0) "/" else rest;
}

fn withoutTrailingSlash(path: []const u8) []const u8 {
    var end = path.len;
    while (end > 1 and path[end - 1] == '/') end -= 1;
    return path[0..end];
}

test "currentPath drops a trailing slash but keeps the root" {
    try std.testing.expectEqualStrings("/ui/components/menu", withoutTrailingSlash("/ui/components/menu/"));
    try std.testing.expectEqualStrings("/ui/components/menu", withoutTrailingSlash("/ui/components/menu"));
    try std.testing.expectEqualStrings("/", withoutTrailingSlash("/"));
    try std.testing.expectEqualStrings("/a", withoutTrailingSlash("/a//"));
}

/// The URL's query string with its leading "?", or `null` if it has none.
pub fn queryString() ?[]const u8 {
    if (!isWasi) return null;
    const query = std.mem.span(Wasm.getWindowParamsWasm());
    return if (query.len == 0) null else query;
}

/// The URL's query parameters, decoded, in frame memory; `null` if there are
/// none.
pub fn queryParams() ?std.StringHashMap([]const u8) {
    const query = queryString() orelse return null;
    return Vapor.Kit.parseParams(query, Vapor.arena(.frame)) catch null;
}

/// The page's origin, e.g. "https://example.com"; empty outside the browser.
pub fn origin() []const u8 {
    if (!isWasi) return "";
    return std.mem.span(Wasm.getWindowOriginWasm());
}

/// Scrolls the window to `x`, `y` pixels.
pub fn scrollTo(x: f32, y: f32) void {
    if (isWasi) Wasm.scrollToWasm(x, y);
}
