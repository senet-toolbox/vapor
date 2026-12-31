//! Styles worked out earlier in the same render. A page has thousands of
//! elements but few styles, and packing one, hashing its parts and finding the
//! class name costs far more than telling that it was done before.

const std = @import("std");
const types = @import("types.zig");
const UINode = @import("UITree.zig").UINode;
const PackedFieldPtrs = @import("UITree.zig").PackedFieldPtrs;
const class_cache = @import("class_cache.zig");

/// What `configuration.applyStyle` gives an element.
pub const Result = struct {
    packed_field_ptrs: PackedFieldPtrs,
    style_hashes: [10]u32,
    style_hash: u32,
    class: ?[]const u8,
};

const Slot = struct {
    /// The render it is from: later ones may have evicted the style's data.
    epoch: u32 = 0,
    key: u64 = 0,
    result: Result = undefined,
};

var slots: [256]Slot = @splat(.{});

pub fn get(key: u64) ?*const Result {
    const slot = &slots[@as(u8, @truncate(key))];
    return if (slot.key == key and slot.epoch == class_cache.epoch) &slot.result else null;
}

pub fn put(key: u64, result: Result) void {
    slots[@as(u8, @truncate(key))] = .{ .epoch = class_cache.epoch, .key = key, .result = result };
}

/// Stands for everything the style of `node` is worked out from: its `style`,
/// and what is read from the element and its parent. Null for a style that
/// also depends on the element before it.
pub fn keyOf(node: *const UINode, style: *const types.ResolvedStyle, elem_decl: *const types.ElementDeclaration, may_be_unstyled: bool) ?u64 {
    // `.colorMix` takes the last background there was, and `.hoverTarget`
    // writes a rule of its own.
    if (style.target_visual != null or node.target != null) return null;
    if (style.visual) |visual| if (visual.color_mix != null) return null;
    if (style.interactive) |interactive| {
        if (interactive.hover) |*hover| if (hover.color_mix != null) return null;
        if (interactive.focus_visible) |*focus| if (focus.color_mix != null) return null;
    }
    if (style.responsive) |responsive| {
        inline for (.{ &responsive.mobile, &responsive.tablet, &responsive.desktop }) |size| {
            if (size.*) |*s| if (s.visual) |*visual| if (visual.color_mix != null) return null;
        }
    }

    var h: u64 = 0x9E3779B97F4A7C15;
    h = mix(h, @as(u64, @backingInt(node.type)) << 1 | @intFromBool(may_be_unstyled));
    h = mix(h, @as(u64, @backingInt(node.direction)) << 1 | @intFromBool(node.text != null));
    if (node.parent) |parent| {
        h = mix(h, @backingInt(parent.direction));
        h = hashValue(h, parent.column_count);
        h = hashValue(h, parent.spacing);
    }
    h = hashValue(h, elem_decl.animation_enter);
    h = hashValue(h, elem_decl.animation_exit);
    inline for (@typeInfo(types.ResolvedStyle).@"struct".field_names, 0..) |name, i| {
        // The id is the element's own, and no part of its style.
        if (comptime std.mem.eql(u8, name, "id")) continue;
        if (@field(style, name)) |value| h = hashValue(mix(h, i), value);
    }
    return h;
}

inline fn mix(h: u64, value: u64) u64 {
    const product = (h ^ value) *% 0xD6E8FEB86659FD93;
    return product ^ (product >> 32);
}

/// Hashes what `value` says rather than its bytes: those between fields are
/// whatever was there before. A new kind of field that isn't handled here does
/// not compile.
fn hashValue(h: u64, value: anytype) u64 {
    const T = @TypeOf(value);
    return switch (@typeInfo(T)) {
        .bool => mix(h, @intFromBool(value)),
        .int => hashBits(h, value),
        .float => hashBits(h, @as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(value))),
        .@"enum" => mix(h, @backingInt(value)),
        .void => h,
        .optional => if (value) |some| hashValue(mix(h, 1), some) else mix(h, 0),
        .array => blk: {
            var next = h;
            for (value) |item| next = hashValue(next, item);
            break :blk next;
        },
        .pointer => |pointer| switch (pointer.size) {
            .one => hashValue(h, value.*),
            .slice => if (pointer.child == u8) hashText(h, value) else blk: {
                var next = mix(h, value.len);
                for (value) |item| next = hashValue(next, item);
                break :blk next;
            },
            else => @compileError("style_memo: " ++ @typeName(T)),
        },
        .@"union" => switch (value) {
            inline else => |some, tag| hashValue(mix(h, @backingInt(tag)), some),
        },
        .@"struct" => |info| if (info.layout == .@"packed")
            hashBits(h, @as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(value)))
        else blk: {
            var next = h;
            inline for (info.field_names, 0..) |name, i| {
                const field = @field(value, name);
                if (@typeInfo(@TypeOf(field)) == .optional) {
                    // Most are null: the ones that aren't say which they are.
                    if (field) |some| next = hashValue(mix(next, i + 1), some);
                } else next = hashValue(next, field);
            }
            // Where it ends, so the fields after it are not taken for its own.
            break :blk mix(next, info.field_names.len + 1);
        },
        else => @compileError("style_memo: " ++ @typeName(T)),
    };
}

fn hashBits(h: u64, value: anytype) u64 {
    const bits = @bitSizeOf(@TypeOf(value));
    const Unsigned = @Int(.unsigned, bits);
    var rest: Unsigned = @bitCast(value);
    if (bits <= 64) return mix(h, rest);
    var next = h;
    inline for (0..(bits + 63) / 64) |_| {
        next = mix(next, @as(u64, @truncate(rest)));
        rest = if (bits > 64) rest >> 64 else 0;
    }
    return next;
}

fn hashText(h: u64, text: []const u8) u64 {
    var next = mix(h, text.len);
    var rest = text;
    while (rest.len >= 8) : (rest = rest[8..]) next = mix(next, std.mem.readInt(u64, rest[0..8], .little));
    if (rest.len > 0) {
        var last: [8]u8 = @splat(0);
        @memcpy(last[0..rest.len], rest);
        next = mix(next, std.mem.readInt(u64, &last, .little));
    }
    return next;
}

test "a style's key says what the style says" {
    const base: types.Visual = .{ .font_size = 14, .background = .hex("#ff0000") };
    const of = struct {
        fn key(node: *const UINode, style: types.ResolvedStyle) ?u64 {
            return keyOf(node, &style, &.{ .elem_type = node.type }, false);
        }
    }.key;
    const node: UINode = .{ .type = .Text };
    const key = of(&node, .{ .visual = &base }).?;

    // Another element of the same kind, with an equal style somewhere else.
    var copy: types.Visual = undefined;
    @memset(std.mem.asBytes(&copy), 0xAA);
    copy = base;
    try std.testing.expectEqual(key, of(&.{ .type = .Text }, .{ .visual = &copy, .id = "other" }).?);

    var seen: std.AutoHashMap(u64, void) = .init(std.testing.allocator);
    defer seen.deinit();
    try seen.put(key, {});
    const visuals = [_]types.Visual{
        .{},
        .{ .font_size = 14 },
        .{ .font_weight = 14 },
        .{ .font_size = 15, .background = .hex("#ff0000") },
        .{ .font_size = 14, .background = .hex("#ff0001") },
        .{ .font_size = 14, .text_color = .hex("#ff0000") },
        .{ .font_size = 14, .border = .{ .color = .hex("#ff0000") } },
        .{ .letter_spacing = 1 },
        .{ .line_height = 1 },
        .{ .animation_name = "spin" },
        .{ .animation = "spin" },
        .{ .transform = .{ .deg = 1 } },
    };
    for (&visuals) |*visual| try seen.putNoClobber(of(&node, .{ .visual = visual }).?, {});
    const styles = [_]types.ResolvedStyle{
        .{},
        .{ .style_id = "a" },
        .{ .style_id = "b" },
        .{ .font_family = "a" },
        .{ .padding = .all(4) },
        .{ .margin = .all(4) },
        .{ .child_gap = 4 },
        .{ .spacing = 4 },
        .{ .direction = .column },
        .{ .interactive = &.{ .hover = base } },
        .{ .interactive = &.{ .focus_visible = base } },
        .{ .responsive = &.{ .mobile = .{ .visual = base } } },
        .{ .responsive = &.{ .tablet = .{ .visual = base } } },
        .{ .transition = .{ .duration = 1 } },
        .{ .transition = .{ .delay = 1 } },
    };
    for (styles) |style| try seen.putNoClobber(of(&node, style).?, {});
    // What is read from the element and its parent counts too.
    var column: UINode = .{ .direction = .column };
    var row: UINode = .{};
    for (&[_]UINode{ .{ .type = .Button }, .{ .type = .Text, .text = "" }, .{ .type = .Text, .parent = &column }, .{ .type = .Text, .parent = &row } }) |*other| {
        try seen.putNoClobber(of(other, .{}).?, {});
    }

    // It takes the background of the element before it.
    try std.testing.expectEqual(null, of(&node, .{ .visual = &.{ .color_mix = .{} } }));
}
