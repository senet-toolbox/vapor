//! Generates the ids (keys) the reconciler uses to match nodes across renders.

const std = @import("std");
const Vapor = @import("vapor.zig");
const ElementType = @import("types.zig").ElementType;
const Writer = @import("Writer.zig");
const utils = @import("utils.zig");

var buf_128: [128]u8 = undefined;
var writer: Writer = undefined;
pub const KeyGenerator = struct {
    /// Prepares the shared key buffer.
    pub fn initWriter() void {
        writer.init(&buf_128);
    }

    /// A class name from a style hash and a prefix, e.g. "vis_a8Kx3".
    pub fn generateHashKey(
        buf: []u8,
        hash: u32,
        tag: []const u8,
    ) []const u8 {
        var buf_short: [6]u8 = undefined;
        const class_name = utils.hashToBase62(hash, &buf_short);

        writer.reset();
        writer.write(tag) catch {};
        writer.writeByte('_') catch {};
        writer.write(class_name) catch {};
        const key = writer.buffer[0..writer.pos];
        @memcpy(buf[0..key.len], key);
        return buf[0..key.len];
    }

    /// A node's key from its type, its parent's key and its index among its
    /// siblings. Position-based, so a moved node gets a new one.
    pub fn generateKey(elem_type: ElementType, parent_key: u64, index: usize) u64 {
        const own = @as(u64, @backingInt(elem_type)) << 32 | @as(u32, @intCast(index));
        var h = (parent_key ^ own) *% 0x9E3779B97F4A7C15;
        h = (h ^ (h >> 30)) *% 0xBF58476D1CE4E5B9;
        h = (h ^ (h >> 27)) *% 0x94D049BB133111EB;
        h ^= h >> 31;
        return if (h == 0) 1 else h;
    }

    /// The id of an element with a generated `key`, such as
    /// "Text_4fGk2Lm9x_Q-gk", which says the key: see `keyOf`.
    pub fn generateId(out: *[32]u8, elem_type: ElementType, key: u64) []const u8 {
        const tag_name = @tagName(elem_type);
        const prefix_len = @min(4, tag_name.len);
        @memcpy(out[0..prefix_len], tag_name[0..prefix_len]);
        out[prefix_len] = '_';
        const digits = out[prefix_len + 1 ..][0..digit_count];
        var rest = key;
        for (digits) |*digit| {
            digit.* = alphabet[@as(u6, @truncate(rest))];
            rest >>= 6;
        }
        const end = prefix_len + 1 + digit_count;
        @memcpy(out[end..][0..suffix.len], suffix);
        return out[0 .. end + suffix.len];
    }

    /// The key of the element with this id: what the id says, for a generated
    /// one, and its hash for one the app chose. 64 bits, since a page of
    /// 20,000 elements has two with the same 32-bit hash one time in twenty,
    /// and each would get the other's text or its button's callback.
    pub fn keyOf(id: []const u8) u64 {
        if (generatedKey(id)) |key| return key;
        const h = std.hash.XxHash64.hash(0, id);
        return if (h == 0) 1 else h;
    }

    fn generatedKey(id: []const u8) ?u64 {
        const tail = digit_count + suffix.len;
        if (id.len <= tail or id.len > tail + 5 or !std.mem.endsWith(u8, id, suffix)) return null;
        if (id[id.len - tail - 1] != '_') return null;
        var key: u64 = 0;
        for (id[id.len - tail ..][0..digit_count], 0..) |c, i| {
            const digit = std.mem.indexOfScalar(u8, alphabet, c) orelse return null;
            key |= @as(u64, digit) << @intCast(i * 6);
        }
        return key;
    }
};

const suffix = "-gk";
const alphabet = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_-";
/// 64 bits, six at a time.
const digit_count: usize = 11;

test "a generated id says its key" {
    var buf: [32]u8 = undefined;
    for ([_]u64{ 1, 0xFFFF_FFFF_FFFF_FFFF, 0x0123_4567_89AB_CDEF }) |key| {
        for ([_]ElementType{ .Text, .Svg, .FlexBox }) |elem_type| {
            try std.testing.expectEqual(key, KeyGenerator.keyOf(KeyGenerator.generateId(&buf, elem_type, key)));
        }
    }
    // An app's own id is hashed, also one that looks a little like it.
    try std.testing.expectEqual(std.hash.XxHash64.hash(0, "row-gk"), KeyGenerator.keyOf("row-gk"));
    try std.testing.expectEqual(std.hash.XxHash64.hash(0, "Text_123456 8901-gk"), KeyGenerator.keyOf("Text_123456 8901-gk"));
}

test "keys differ where the elements do" {
    var seen: std.AutoHashMap(u64, void) = .init(std.testing.allocator);
    defer seen.deinit();
    for (0..300) |parent| {
        const parent_key = KeyGenerator.generateKey(.FlexBox, KeyGenerator.keyOf("root"), parent);
        for (0..300) |index| {
            for ([_]ElementType{ .Text, .CtxButton }) |elem_type| {
                const entry = try seen.getOrPut(KeyGenerator.generateKey(elem_type, parent_key, index));
                try std.testing.expect(!entry.found_existing);
            }
        }
    }
}

test "two ids with the same 32-bit hash have keys of their own" {
    const hash32 = @import("utils.zig").hashKey;
    try std.testing.expectEqual(hash32("row-49830"), hash32("row-203500"));
    try std.testing.expect(KeyGenerator.keyOf("row-49830") != KeyGenerator.keyOf("row-203500"));
}
