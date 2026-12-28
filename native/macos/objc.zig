//! Calling AppKit from Zig: messages, strings and runtime-made classes.

const std = @import("std");
const builtin = @import("builtin");

pub const id = *anyopaque;
pub const Class = *anyopaque;
pub const Sel = *anyopaque;
/// Objective-C's `BOOL`: a real bool on arm64, a signed char on x86_64.
pub const BOOL = if (builtin.cpu.arch == .aarch64) bool else i8;
pub const yes: BOOL = if (BOOL == bool) true else 1;
pub const no: BOOL = if (BOOL == bool) false else 0;

pub const Point = extern struct { x: f64 = 0, y: f64 = 0 };
pub const Size = extern struct { width: f64 = 0, height: f64 = 0 };
/// An NSRange.
pub const Range = extern struct { location: usize = 0, length: usize = 0 };
pub const Rect = extern struct { origin: Point = .{}, size: Size = .{} };

extern "c" fn objc_msgSend() void;
extern "c" fn objc_msgSend_stret() void;
extern "c" fn objc_getClass(name: [*:0]const u8) ?Class;
extern "c" fn sel_registerName(name: [*:0]const u8) Sel;
extern "c" fn objc_allocateClassPair(superclass: Class, name: [*:0]const u8, extra: usize) ?Class;
extern "c" fn objc_registerClassPair(class: Class) void;
extern "c" fn class_addMethod(class: Class, name: Sel, implementation: *const anyopaque, types: [*:0]const u8) BOOL;
extern "c" fn objc_autoreleasePoolPush() *anyopaque;
extern "c" fn objc_autoreleasePoolPop(pool: *anyopaque) void;

pub const poolPush = objc_autoreleasePoolPush;
pub const poolPop = objc_autoreleasePoolPop;

pub fn boolean(value: bool) BOOL {
    return if (BOOL == bool) value else @intFromBool(value);
}

pub fn isYes(value: BOOL) bool {
    return if (BOOL == bool) value else value != 0;
}

pub fn class(name: [:0]const u8) Class {
    return objc_getClass(name.ptr) orelse std.debug.panic("vapor: Objective-C class {s} is missing", .{name});
}

pub fn sel(name: [:0]const u8) Sel {
    return sel_registerName(name.ptr);
}

/// Sends `selector` to `target`. `args` must have the exact C types of the
/// method's parameters.
pub fn send(comptime R: type, target: id, selector: [:0]const u8, args: anytype) R {
    // x86_64 returns large structs, i.e. rectangles, through another entry point.
    const uses_stret = builtin.cpu.arch != .aarch64 and @sizeOf(R) > 16;
    const f: *const fn () callconv(.c) void = if (uses_stret) &objc_msgSend_stret else &objc_msgSend;
    const s = sel(selector);
    const A = @TypeOf(args);
    const fields = @typeInfo(A).@"struct".fields;
    return switch (fields.len) {
        0 => @as(*const fn (id, Sel) callconv(.c) R, @ptrCast(f))(target, s),
        1 => @as(*const fn (id, Sel, fields[0].type) callconv(.c) R, @ptrCast(f))(target, s, args[0]),
        2 => @as(*const fn (id, Sel, fields[0].type, fields[1].type) callconv(.c) R, @ptrCast(f))(target, s, args[0], args[1]),
        3 => @as(*const fn (id, Sel, fields[0].type, fields[1].type, fields[2].type) callconv(.c) R, @ptrCast(f))(target, s, args[0], args[1], args[2]),
        4 => @as(*const fn (id, Sel, fields[0].type, fields[1].type, fields[2].type, fields[3].type) callconv(.c) R, @ptrCast(f))(target, s, args[0], args[1], args[2], args[3]),
        5 => @as(*const fn (id, Sel, fields[0].type, fields[1].type, fields[2].type, fields[3].type, fields[4].type) callconv(.c) R, @ptrCast(f))(target, s, args[0], args[1], args[2], args[3], args[4]),
        6 => @as(*const fn (id, Sel, fields[0].type, fields[1].type, fields[2].type, fields[3].type, fields[4].type, fields[5].type) callconv(.c) R, @ptrCast(f))(target, s, args[0], args[1], args[2], args[3], args[4], args[5]),
        9 => @as(*const fn (id, Sel, fields[0].type, fields[1].type, fields[2].type, fields[3].type, fields[4].type, fields[5].type, fields[6].type, fields[7].type, fields[8].type) callconv(.c) R, @ptrCast(f))(target, s, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8]),
        10 => @as(*const fn (id, Sel, fields[0].type, fields[1].type, fields[2].type, fields[3].type, fields[4].type, fields[5].type, fields[6].type, fields[7].type, fields[8].type, fields[9].type) callconv(.c) R, @ptrCast(f))(target, s, args[0], args[1], args[2], args[3], args[4], args[5], args[6], args[7], args[8], args[9]),
        else => @compileError("send: unsupported number of arguments"),
    };
}

/// `[[name alloc] init]`; the caller owns it.
pub fn new(name: [:0]const u8) id {
    return send(id, class(name), "new", .{});
}

pub fn release(object: id) void {
    send(void, object, "release", .{});
}

pub fn retain(object: id) id {
    return send(id, object, "retain", .{});
}

/// An autoreleased NSString. Bytes that are not UTF-8 give an empty one.
pub fn string(text: []const u8) id {
    const NSString = class("NSString");
    const utf8: usize = 4;
    const made = send(id, NSString, "alloc", .{});
    const result = send(?id, made, "initWithBytes:length:encoding:", .{ @as(*const anyopaque, @ptrCast(text.ptr)), text.len, utf8 }) orelse
        return send(id, NSString, "string", .{});
    return send(id, result, "autorelease", .{});
}

/// The UTF-8 of an NSString, valid until the autorelease pool is emptied.
pub fn utf8Of(text: id) []const u8 {
    const pointer = send(?[*:0]const u8, text, "UTF8String", .{}) orelse return "";
    return std.mem.span(pointer);
}

pub const Method = struct { name: [:0]const u8, implementation: *const anyopaque, types: [:0]const u8 };

/// Makes the class `name`, a subclass of `superclass`, once.
pub fn subclass(name: [:0]const u8, superclass: [:0]const u8, methods: []const Method) Class {
    if (objc_getClass(name.ptr)) |existing| return existing;
    const made = objc_allocateClassPair(class(superclass), name.ptr, 0) orelse
        std.debug.panic("vapor: could not make the class {s}", .{name});
    for (methods) |method| _ = class_addMethod(made, sel(method.name), method.implementation, method.types.ptr);
    objc_registerClassPair(made);
    return made;
}

const Super = extern struct { receiver: id, class: Class };
extern "c" fn objc_msgSendSuper() void;

/// Calls the implementation `superclass` has of a method without arguments.
pub fn sendSuper(comptime R: type, target: id, superclass: [:0]const u8, selector: [:0]const u8) R {
    var super: Super = .{ .receiver = target, .class = class(superclass) };
    const f: *const fn (*Super, Sel) callconv(.c) R = @ptrCast(&objc_msgSendSuper);
    return f(&super, sel(selector));
}

/// The same for a method with one argument, an object.
pub fn sendSuperWith(comptime R: type, target: id, superclass: [:0]const u8, selector: [:0]const u8, argument: ?id) R {
    var super: Super = .{ .receiver = target, .class = class(superclass) };
    const f: *const fn (*Super, Sel, ?id) callconv(.c) R = @ptrCast(&objc_msgSendSuper);
    return f(&super, sel(selector), argument);
}
