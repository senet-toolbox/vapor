//! What an app uses of the browser besides the page, done by macOS: timers,
//! HTTP requests, what it saves, the clipboard and fonts. Everything here runs
//! on the main thread, and calls back on it.

const std = @import("std");
const Vapor = @import("vapor");
const objc = @import("objc.zig");
const originOf = @import("../origin.zig").originOf;

const lib = Vapor.lib;
const Native = lib.Native;
const Fetch = Vapor.Fetch;
const id = objc.id;
const send = objc.send;
const log = std.log.scoped(.vapor_macos);
const gpa = std.heap.c_allocator;

pub const Options = struct {
    /// What a request for a path, such as "/api/users", is sent to.
    base_url: ?[]const u8 = null,
    /// False in tests, which leave the clipboard and what is saved alone.
    system_clipboard: bool = false,
};

var options: Options = .{};
var running = false;
var started_at: f64 = 0;
var pasteboard: id = undefined;
/// The text `load` returned last.
var loaded: []u8 = &.{};

pub fn start(with: Options) void {
    options = with;
    running = true;
    started_at = uptime();
    if (!with.system_clipboard and own_prefix.len == 0) {
        own_prefix = std.fmt.bufPrint(&own_prefix_buffer, "vapor-test-{d}.", .{std.c.getpid()}) catch unreachable;
        _ = atexit(clearAtExit);
    }
    const NSPasteboard = objc.class("NSPasteboard");
    // `pasteboardWithUniqueName` names it after the time alone, which two test
    // runs can share.
    var buffer: [64]u8 = undefined;
    const name = std.fmt.bufPrint(&buffer, "vapor-{d}-{d}", .{ std.c.getpid(), @as(u64, @intFromFloat(started_at * 1e6)) }) catch unreachable;
    pasteboard = objc.retain(if (with.system_clipboard)
        send(id, NSPasteboard, "generalPasteboard", .{})
    else
        send(id, NSPasteboard, "pasteboardWithName:", .{objc.string(name)}));
}

pub fn stop() void {
    running = false;
    Native.stopTimers();
    if (session) |current| {
        send(void, current, "invalidateAndCancel", .{});
        objc.release(current);
        session = null;
    }
    var each = requests.valueIterator();
    while (each.next()) |request| request.body.deinit(gpa);
    requests.clearAndFree(gpa);
    if (!options.system_clipboard) send(void, pasteboard, "releaseGlobally", .{});
    objc.release(pasteboard);
}

// ── Timers ──────────────────────────────────────────────────────────────────

extern "c" var _dispatch_main_q: anyopaque;
extern "c" fn dispatch_time(when: u64, nanoseconds: i64) u64;
extern "c" fn dispatch_after_f(when: u64, queue: *anyopaque, context: ?*anyopaque, work: *const fn (?*anyopaque) callconv(.c) void) void;

fn uptime() f64 {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const info = send(id, objc.class("NSProcessInfo"), "processInfo", .{});
    return send(f64, info, "systemUptime", .{}) * 1000;
}

pub fn now() f64 {
    return uptime() - started_at;
}

pub fn after(ms: u32, token: usize) void {
    const when = dispatch_time(0, @as(i64, ms) * std.time.ns_per_ms);
    dispatch_after_f(when, &_dispatch_main_q, @ptrFromInt(token), timeCame);
}

/// Calls `work` on the main thread in `ms` milliseconds.
pub fn later(ms: u32, work: *const fn (?*anyopaque) callconv(.c) void) void {
    dispatch_after_f(dispatch_time(0, @as(i64, ms) * std.time.ns_per_ms), &_dispatch_main_q, null, work);
}

fn timeCame(context: ?*anyopaque) callconv(.c) void {
    if (!running) return;
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    Native.fireTimer(@intFromPtr(context));
}

// ── The clipboard, and what the app saves ───────────────────────────────────

extern "c" const NSPasteboardTypeString: id;

pub fn copyText(text: []const u8) void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    _ = send(isize, pasteboard, "clearContents", .{});
    _ = send(objc.BOOL, pasteboard, "setString:forType:", .{ objc.string(text), NSPasteboardTypeString });
}

/// The text on the clipboard, for tests; valid until the pool is emptied.
pub fn copiedText() ?[]const u8 {
    const text = send(?id, pasteboard, "stringForType:", .{NSPasteboardTypeString}) orelse return null;
    return objc.utf8Of(text);
}

/// In the app's preferences, beside AppKit's own, such as the window's place.
fn savedPrefix() []const u8 {
    return if (options.system_clipboard) "vapor." else own_prefix;
}

/// Of a test's process: others may run at the same time, under the same name
/// and so with the same preferences.
var own_prefix: []const u8 = "";
var own_prefix_buffer: [32]u8 = undefined;

extern "c" fn atexit(call: *const fn () callconv(.c) void) c_int;

fn clearAtExit() callconv(.c) void {
    clearSaved();
}

fn defaults() id {
    return send(id, objc.class("NSUserDefaults"), "standardUserDefaults", .{});
}

/// Null, which nothing is saved under, if out of memory.
fn savedKey(key: []const u8) ?id {
    const name = std.mem.concat(gpa, u8, &.{ savedPrefix(), key }) catch return null;
    defer gpa.free(name);
    return objc.string(name);
}

pub fn save(key: []const u8, value: []const u8) void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    send(void, defaults(), "setObject:forKey:", .{ objc.string(value), savedKey(key) orelse return });
}

/// Writes what was saved, which macOS otherwise does a little later.
pub fn finishSaving() void {
    _ = send(objc.BOOL, defaults(), "synchronize", .{});
}

pub fn load(key: []const u8) ?[]const u8 {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const value = send(?id, defaults(), "stringForKey:", .{savedKey(key) orelse return null}) orelse return null;
    const copy = gpa.dupe(u8, objc.utf8Of(value)) catch return null;
    gpa.free(loaded);
    loaded = copy;
    return copy;
}

pub fn clearSaved() void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const all = send(id, defaults(), "dictionaryRepresentation", .{});
    const keys = send(id, all, "allKeys", .{});
    for (0..send(usize, keys, "count", .{})) |i| {
        const key = send(id, keys, "objectAtIndex:", .{i});
        if (std.mem.startsWith(u8, objc.utf8Of(key), savedPrefix())) send(void, defaults(), "removeObjectForKey:", .{key});
    }
}

pub fn systemIsDark() bool {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const appearance = send(?id, defaults(), "stringForKey:", .{objc.string("AppleInterfaceStyle")}) orelse return false;
    return std.mem.eql(u8, objc.utf8Of(appearance), "Dark");
}

// ── Fonts ───────────────────────────────────────────────────────────────────

extern "c" fn CGDataProviderCreateWithCFData(data: id) ?id;
extern "c" fn CGFontCreateWithDataProvider(provider: id) ?id;
extern "c" fn CTFontManagerRegisterGraphicsFont(font: id, failure: ?*?id) bool;
extern "c" fn CTFontCreateWithGraphicsFont(font: id, size: f64, matrix: ?*const anyopaque, attributes: ?id) ?id;

/// Makes the font in `file` (TTF, OTF, WOFF or WOFF2) available to this app
/// by its family name. Null for one that cannot be read.
/// `file` must live as long as the app, and the caller has the pool the names
/// are in.
pub fn addFont(file: []const u8) ?FontNames {
    const data = send(id, objc.class("NSData"), "dataWithBytesNoCopy:length:freeWhenDone:", .{ @as(*const anyopaque, file.ptr), file.len, objc.no });
    const provider = CGDataProviderCreateWithCFData(data) orelse return null;
    defer objc.release(provider);
    const font = CGFontCreateWithDataProvider(provider) orelse {
        log.err("one of the app's fonts cannot be read", .{});
        return null;
    };
    defer objc.release(font);
    // Fails for a font that is there already, which is fine.
    _ = CTFontManagerRegisterGraphicsFont(font, null);
    const made = CTFontCreateWithGraphicsFont(font, 12, null, null) orelse return null;
    defer objc.release(made);
    return .{
        .family = objc.utf8Of(send(?id, made, "familyName", .{}) orelse return null),
        .face = objc.utf8Of(send(?id, made, "fontName", .{}) orelse return null),
    };
}

/// What a font file calls itself; `face` is the PostScript name.
pub const FontNames = struct { family: []const u8, face: []const u8 };

// ── HTTP ────────────────────────────────────────────────────────────────────

const Request = struct {
    id: u32,
    sent_at: f64,
    body: std.ArrayList(u8) = .empty,
};

/// Made for the first request.
var session: ?id = null;
/// By the task's identifier, which is unique in `session`.
var requests: std.AutoHashMapUnmanaged(usize, Request) = .empty;

/// A browser waits this long too, or longer; the default is a minute.
const timeout_seconds: f64 = 300;

fn currentSession() id {
    if (session) |current| return current;
    // Remembers cookies between runs, as a browser does.
    const configuration = send(id, objc.class("NSURLSessionConfiguration"), "defaultSessionConfiguration", .{});
    const delegate = send(id, objc.subclass("VaporSessionDelegate", "NSObject", &.{
        .{ .name = "URLSession:dataTask:didReceiveData:", .implementation = &received, .types = "v@:@@@" },
        .{ .name = "URLSession:task:didCompleteWithError:", .implementation = &completed, .types = "v@:@@@" },
    }), "new", .{});
    // The session keeps it.
    defer objc.release(delegate);
    const queue = send(id, objc.class("NSOperationQueue"), "mainQueue", .{});
    session = objc.retain(send(id, objc.class("NSURLSession"), "sessionWithConfiguration:delegate:delegateQueue:", .{ configuration, delegate, queue }));
    return session.?;
}

pub fn fetch(request_id: u32, url: []const u8, request: *const Fetch.Options) void {
    const pool = objc.poolPush();
    defer objc.poolPop(pool);
    const target = urlOf(url) orelse {
        log.err("cannot request \"{s}\": {s}", .{ url, unreachable_url });
        // Not from in here: the caller is still setting the request up.
        dispatch_after_f(0, &_dispatch_main_q, @ptrFromInt(request_id), cannotReach);
        return;
    };
    const made = send(id, objc.class("NSMutableURLRequest"), "requestWithURL:", .{target});
    send(void, made, "setTimeoutInterval:", .{timeout_seconds});
    send(void, made, "setHTTPMethod:", .{objc.string(@tagName(request.method))});
    if (request.body) |body| {
        send(void, made, "setHTTPBody:", .{send(id, objc.class("NSData"), "dataWithBytes:length:", .{ @as(*const anyopaque, body.ptr), body.len })});
        // What a browser says of a string; macOS would call it a form.
        setHeader(made, "Content-Type", "text/plain;charset=UTF-8");
    }
    if (options.base_url) |base| {
        var ours: [512]u8 = undefined;
        var theirs: [512]u8 = undefined;
        if (originOf(&ours, base)) |origin| {
            const asked = originOf(&theirs, objc.utf8Of(send(id, target, "absoluteString", .{})));
            const same = asked != null and std.mem.eql(u8, origin, asked.?);
            if (request.method != .GET or !same) setHeader(made, "Origin", origin);
        }
    }
    if (request.headers) |*headers| {
        var each = headers.iterator();
        while (each.next()) |header| setHeader(made, header.name, header.value);
    }
    for (request.extra_headers) |header| setHeader(made, header.name, header.value);
    if (request.credentials) |credentials| {
        if (std.mem.eql(u8, credentials, "omit")) send(void, made, "setHTTPShouldHandleCookies:", .{objc.no});
    }

    const task = send(id, currentSession(), "dataTaskWithRequest:", .{made});
    requests.put(gpa, send(usize, task, "taskIdentifier", .{}), .{ .id = request_id, .sent_at = now() }) catch {
        dispatch_after_f(0, &_dispatch_main_q, @ptrFromInt(request_id), cannotReach);
        return;
    };
    send(void, task, "resume", .{});
}

const unreachable_url = "it is not an http(s) URL, and a path needs a base_url";

fn urlOf(url: []const u8) ?id {
    const NSURL = objc.class("NSURL");
    const made = if (options.base_url) |base| relative: {
        const root = send(?id, NSURL, "URLWithString:", .{objc.string(base)}) orelse return null;
        break :relative send(?id, NSURL, "URLWithString:relativeToURL:", .{ objc.string(url), root }) orelse return null;
    } else send(?id, NSURL, "URLWithString:", .{objc.string(url)}) orelse return null;
    const absolute = send(id, made, "absoluteURL", .{});
    const scheme = objc.utf8Of(send(?id, absolute, "scheme", .{}) orelse return null);
    if (!std.ascii.eqlIgnoreCase(scheme, "http") and !std.ascii.eqlIgnoreCase(scheme, "https")) return null;
    return absolute;
}

fn setHeader(request: id, name: []const u8, value: []const u8) void {
    send(void, request, "setValue:forHTTPHeaderField:", .{ objc.string(value), objc.string(name) });
}

fn cannotReach(context: ?*anyopaque) callconv(.c) void {
    if (!running) return;
    Native.fetchDone(@intCast(@intFromPtr(context)), .{ .message = unreachable_url });
}

fn received(_: id, _: objc.Sel, from: id, task: id, data: id) callconv(.c) void {
    if (from != session) return;
    const request = requests.getPtr(send(usize, task, "taskIdentifier", .{})) orelse return;
    const length = send(usize, data, "length", .{});
    const bytes = send(?[*]const u8, data, "bytes", .{}) orelse return;
    request.body.appendSlice(gpa, bytes[0..length]) catch {
        send(void, task, "cancel", .{});
    };
}

fn completed(_: id, _: objc.Sel, from: id, task: id, failure: ?id) callconv(.c) void {
    // A task of a session that has stopped.
    if (from != session) return;
    var request = (requests.fetchRemove(send(usize, task, "taskIdentifier", .{})) orelse return).value;
    defer request.body.deinit(gpa);
    const pool = objc.poolPush();
    defer objc.poolPop(pool);

    var out: Native.Fetched = .{ .elapsed_ms = std.math.lossyCast(u32, now() - request.sent_at) };
    if (failure) |err| {
        out.message = objc.utf8Of(send(id, err, "localizedDescription", .{}));
        out.kind = switch (send(isize, err, "code", .{})) {
            -1001 => .timeout,
            -999 => .aborted,
            else => .network,
        };
    } else if (send(?id, task, "response", .{})) |response| {
        out.status = std.math.lossyCast(u16, send(isize, response, "statusCode", .{}));
        out.body = request.body.items;
        out.url = addressOf(response, "URL");
        const asked = send(?id, task, "originalRequest", .{});
        out.redirected = if (asked) |a| !std.mem.eql(u8, addressOf(a, "URL"), out.url) else false;
        if (send(?id, response, "valueForHTTPHeaderField:", .{objc.string("Content-Type")})) |content_type| {
            out.content_type = objc.utf8Of(content_type);
        }
    }
    Native.fetchDone(request.id, out);
}

fn addressOf(object: id, selector: [:0]const u8) []const u8 {
    const url = send(?id, object, selector, .{}) orelse return "";
    return objc.utf8Of(send(id, url, "absoluteString", .{}));
}
