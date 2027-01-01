//! Finds the font of a family that a browser would take for a weight.
//!
//! AppKit can choose one itself, but by weights of its own: it calls Barlow's
//! Light and Thin the same, and draws a variable font, which has every weight
//! in one file, in the one it starts at.

const std = @import("std");
const objc = @import("objc.zig");

const id = objc.id;
const send = objc.send;

extern "c" fn CTFontCopyTable(font: id, tag: u32, options: u32) ?id;
extern "c" fn CTFontGetUnitsPerEm(font: id) u32;
extern "c" fn CTFontCopyVariationAxes(font: id) ?id;
extern "c" fn CTFontDescriptorCreateCopyWithVariation(descriptor: id, axis: id, value: f64) ?id;
extern "c" const kCTFontVariationAxisIdentifierKey: id;
extern "c" const kCTFontVariationAxisMinimumValueKey: id;
extern "c" const kCTFontVariationAxisMaximumValueKey: id;

const Face = struct {
    /// Its PostScript name, an NSString.
    name: id,
    /// The weight to set, if it is variable.
    weight: ?f64,
};

/// What was found for "family/weight", null for a family that is not there.
var found: std.StringHashMapUnmanaged(?Face) = .empty;

/// The families that the files of an app's family are in, by their own names.
/// More than one when each weight says it is a family, such as "Barlow Light".
var families: std.StringHashMapUnmanaged(std.ArrayList([]const u8)) = .empty;

/// Has `find` look for `family` in the one its file calls `own` too.
pub fn addFamily(gpa: std.mem.Allocator, family: []const u8, own: []const u8) !void {
    const entry = try families.getOrPut(gpa, family);
    if (!entry.found_existing) {
        entry.value_ptr.* = .empty;
        entry.key_ptr.* = gpa.dupe(u8, family) catch |err| {
            families.removeByPtr(entry.key_ptr);
            return err;
        };
    }
    for (entry.value_ptr.items) |name| if (std.ascii.eqlIgnoreCase(name, own)) return;
    const name = try gpa.dupe(u8, own);
    errdefer gpa.free(name);
    try entry.value_ptr.append(gpa, name);
}

/// The weights the app gives its files, by their PostScript names. As in a
/// browser these count, not the file's own: Barlow's Thin says it is 250.
var weights: std.StringHashMapUnmanaged(u16) = .empty;

pub fn setWeight(gpa: std.mem.Allocator, face: []const u8, weight: u16) !void {
    if (weights.contains(face)) return;
    const key = try gpa.dupe(u8, face);
    errdefer gpa.free(key);
    try weights.put(gpa, key, weight);
}

/// The font of `family` nearest to a CSS weight; null if there is no such
/// family.
pub fn find(gpa: std.mem.Allocator, family: []const u8, weight: u16, italic: bool, size: f64) ?id {
    var buffer: [256]u8 = undefined;
    const face = cached: {
        const key = std.fmt.bufPrint(&buffer, "{s}/{d}{s}", .{ family, weight, if (italic) "i" else "" }) catch break :cached choose(family, weight, italic);
        if (found.get(key)) |face| break :cached face;
        const face = choose(family, weight, italic);
        if (face) |new| _ = send(id, new.name, "retain", .{});
        remember(gpa, key, face) catch {};
        break :cached face;
    } orelse return null;
    const font = named(face.name, size) orelse return null;
    const exact = face.weight orelse return font;
    const varied = CTFontDescriptorCreateCopyWithVariation(send(id, font, "fontDescriptor", .{}), number(wght), exact) orelse return font;
    defer objc.release(varied);
    return send(?id, objc.class("NSFont"), "fontWithDescriptor:size:", .{ varied, size }) orelse font;
}

fn remember(gpa: std.mem.Allocator, key: []const u8, face: ?Face) !void {
    const copy = try gpa.dupe(u8, key);
    errdefer gpa.free(copy);
    try found.put(gpa, copy, face);
}

/// Forgets what was found: another window may bring other fonts.
pub fn reset(gpa: std.mem.Allocator) void {
    var entries = found.iterator();
    while (entries.next()) |entry| {
        gpa.free(entry.key_ptr.*);
        if (entry.value_ptr.*) |face| objc.release(face.name);
    }
    found.deinit(gpa);
    found = .empty;
    var lists = families.iterator();
    while (lists.next()) |entry| {
        gpa.free(entry.key_ptr.*);
        for (entry.value_ptr.items) |name| gpa.free(name);
        entry.value_ptr.deinit(gpa);
    }
    families.deinit(gpa);
    families = .empty;
    var faces = weights.keyIterator();
    while (faces.next()) |key| gpa.free(key.*);
    weights.deinit(gpa);
    weights = .empty;
}

fn choose(family: []const u8, weight: u16, italic: bool) ?Face {
    var best: ?Face = null;
    var best_rank: u32 = std.math.maxInt(u32);
    const names: []const []const u8 = if (families.get(family)) |own| own.items else &.{family};
    for (names) |name| chooseFrom(name, weight, italic, &best, &best_rank);
    return best;
}

/// Puts the best font of the family `name` in `best`, if it beats the one there.
fn chooseFrom(family: []const u8, weight: u16, italic: bool, best: *?Face, best_rank: *u32) void {
    const manager = send(id, objc.class("NSFontManager"), "sharedFontManager", .{});
    // For each: its name, its style, AppKit's weight, its traits.
    const members = send(?id, manager, "availableMembersOfFontFamily:", .{objc.string(family)}) orelse return;
    for (0..send(usize, members, "count", .{})) |i| {
        const member = at(members, i);
        const name = at(member, 0);
        const font = named(name, 12) orelse continue;
        const traits = send(usize, at(member, 3), "unsignedIntegerValue", .{});
        const range = weightsOf(font) orelse fixed: {
            if (weights.get(objc.utf8Of(name))) |given| break :fixed [2]f64{ @floatFromInt(given), @floatFromInt(given) };
            const own: f64 = cssWeight(font) orelse if (traits & is_bold != 0) 700 else 400;
            break :fixed [2]f64{ own, own };
        };
        const wanted: f64 = @floatFromInt(weight);
        // The width counts before the slant, and the slant before the weight.
        var rank = distance(wanted, range);
        if ((traits & is_italic != 0) != italic) rank += 10_000;
        if (traits & has_other_width != 0) rank += 20_000;
        if (rank >= best_rank.*) continue;
        best_rank.* = rank;
        best.* = .{ .name = name, .weight = if (range[0] < range[1]) std.math.clamp(wanted, range[0], range[1]) else null };
    }
}

const is_italic: usize = 1 << 0;
const is_bold: usize = 1 << 1;
/// Narrow, expanded, condensed or compressed.
const has_other_width: usize = 1 << 4 | 1 << 5 | 1 << 6 | 1 << 9;

/// How far a font with the weights of `range` is from `wanted`, in the order CSS
/// tries them: a light text takes a lighter font before a heavier one, a bold
/// text a heavier one, and 400 and 500 each other first.
fn distance(wanted: f64, range: [2]f64) u32 {
    const nearest = std.math.clamp(wanted, range[0], range[1]);
    const apart: u32 = @intFromFloat(@abs(nearest - wanted));
    if (apart == 0) return 0;
    const heavier = nearest > wanted;
    if (wanted >= 400 and wanted <= 500) {
        if (heavier and nearest <= 500) return apart;
        return apart + @as(u32, if (heavier) 2000 else 1000);
    }
    return apart + @as(u32, if (heavier == (wanted > 500)) 0 else 1000);
}

/// The weights a variable font can have.
fn weightsOf(font: id) ?[2]f64 {
    const axes = CTFontCopyVariationAxes(font) orelse return null;
    defer objc.release(axes);
    for (0..send(usize, axes, "count", .{})) |i| {
        const axis = at(axes, i);
        if (send(i64, get(axis, kCTFontVariationAxisIdentifierKey) orelse continue, "longLongValue", .{}) != wght) continue;
        const least = send(f64, get(axis, kCTFontVariationAxisMinimumValueKey) orelse return null, "doubleValue", .{});
        const most = send(f64, get(axis, kCTFontVariationAxisMaximumValueKey) orelse return null, "doubleValue", .{});
        // Apple's Skia counts from 0.48 to 3.2.
        return if (most >= 100) .{ least, most } else null;
    }
    return null;
}

const wght: i64 = 0x77676874;

/// The font's weight as its file has it, in the table "OS/2".
fn cssWeight(font: id) ?f64 {
    const weight = metric(font, 4) orelse return null;
    return if (weight >= 1 and weight <= 1000) @floatFromInt(weight) else null;
}

/// How wide the font's letters are on average, as its file has it.
pub fn averageWidth(font: id) ?f64 {
    const width = metric(font, 2) orelse return null;
    const units = CTFontGetUnitsPerEm(font);
    if (width == 0 or width > std.math.maxInt(i16) or units == 0) return null;
    return @as(f64, @floatFromInt(width)) / @as(f64, @floatFromInt(units)) * send(f64, font, "pointSize", .{});
}

/// The number at `offset` in the font's table "OS/2".
fn metric(font: id, comptime offset: usize) ?u16 {
    const table = CTFontCopyTable(font, 0x4F532F32, 0) orelse return null;
    defer objc.release(table);
    if (send(usize, table, "length", .{}) < offset + 2) return null;
    const bytes = send(?[*]const u8, table, "bytes", .{}) orelse return null;
    return std.mem.readInt(u16, bytes[offset..][0..2], .big);
}

fn named(name: id, size: f64) ?id {
    return send(?id, objc.class("NSFont"), "fontWithName:size:", .{ name, size });
}

fn at(array: id, index: usize) id {
    return send(id, array, "objectAtIndex:", .{index});
}

fn get(dictionary: id, key: id) ?id {
    return send(?id, dictionary, "objectForKey:", .{key});
}

fn number(value: i64) id {
    return send(id, objc.class("NSNumber"), "numberWithLongLong:", .{value});
}

test distance {
    const expect = std.testing.expect;
    const one = struct {
        fn f(wanted: f64, weight: f64) u32 {
            return distance(wanted, .{ weight, weight });
        }
    }.f;
    try expect(one(300, 300) == 0);
    try expect(one(300, 100) < one(300, 400));
    try expect(one(600, 900) < one(600, 500));
    try expect(one(400, 500) < one(400, 300));
    try expect(one(400, 100) < one(400, 600));
    try expect(one(500, 400) < one(500, 600));
    try expect(distance(350, .{ 100, 900 }) == 0);
}
