//! Packs layout, responsive, position and spacing style for a node.

const Configuration = @import("../configuration.zig");
const UINode = @import("../UITree.zig").UINode;
const std = @import("std");
const types = @import("../types.zig");
const Vapor = @import("../vapor.zig");
const utils = @import("../utils.zig");
const hashKey = utils.hashKey;
const StringTable = @import("../string_table.zig").StringTable;
const Packer = @import("../packer.zig");

var default_layouts: [4]Configuration.Default(types.PackedLayout) = @splat(.{});

/// Where the layout of a node that sets none is remembered; null if it sets
/// one. It still depends on the parent's direction and on whether it is a box.
fn defaultLayout(ui_node: *const UINode, style: *const types.ResolvedStyle) ?*Configuration.Default(types.PackedLayout) {
    if (style.flex_type != null or style.layout != null or style.placement != null or style.size != null or
        style.child_gap != null or style.spacing != null or style.direction != null or style.flex_wrap != null or
        style.shrink != null or style.max_lines != null or style.scroll != null or style.aspect_ratio != null) return null;
    var index: usize = if (ui_node.type == .FlexBox or ui_node.type == .Intersection) 1 else 0;
    if (ui_node.parent) |parent| {
        if (parent.column_count != null) return null;
        if (parent.direction == .column) index += 2;
    }
    return &default_layouts[index];
}

/// Packs a node's layout style and returns its hash.
pub fn configureLayouts(ui_node: *UINode, style: *const types.ResolvedStyle) u32 {
    var hash_l: u32 = 0;

    const default = defaultLayout(ui_node, style);
    if (default) |stored| if (stored.get()) |ptr| {
        ui_node.packed_field_ptrs.?.layout_ptr = ptr;
        return stored.hash;
    };
    Configuration.packed_layout = .{};

    if (ui_node.parent) |parent| {
        if (parent.direction == .column) {
            Configuration.packed_layout.parent_direction = .column;
        }
        if (parent.column_count) |count| {
            if (parent.spacing) |spacing| {
                Configuration.packed_layout.column_count = count;
                if (spacing > count) {
                    Configuration.packed_layout.column_spacing = @as(f32, @floatFromInt(spacing)) / @as(f32, @floatFromInt(count));
                } else {}
            }
        }
    }

    if (style.flex_type == .hidden) {
        Configuration.packed_layout.flex = .hidden;
    } else if (style.layout) |layout| {
        if (layout.x == .in_line and layout.y == .in_line) {
            Configuration.packed_layout.flex = .flow;
            Configuration.packed_layout.layout = layout;
        } else if (ui_node.text != null) {
            Configuration.packed_layout.text_align = layout;
        } else {
            Configuration.packed_layout.flex = .flex;
            Configuration.packed_layout.layout = layout;
        }
    } else if (ui_node.type == .FlexBox or ui_node.type == .Intersection) {
        // A Box, Stack or Section is flex without a .layout.
        Configuration.packed_layout.flex = .flex;
    }

    if (style.placement) |placement| Configuration.packed_layout.placement = placement;
    if (style.size) |size| Configuration.packed_layout.size = size;
    if (style.child_gap) |child_gap| Configuration.packed_layout.spacing = child_gap;
    if (style.spacing) |spacing| Configuration.packed_layout.spacing = spacing;
    if (style.direction) |direction| Configuration.packed_layout.direction = direction;
    if (style.flex_wrap) |flex_wrap| Configuration.packed_layout.flex_wrap = flex_wrap;
    if (style.shrink) |shrinks| Configuration.packed_layout.shrink = if (shrinks) .yes else .no;
    // Its display would undo a box's layout.
    if (ui_node.text != null) Configuration.packed_layout.max_lines = style.max_lines orelse 0;
    if (style.scroll) |scroll| Configuration.packed_layout.scroll = scroll;
    if (style.aspect_ratio) |aspect_ratio| Configuration.packed_layout.aspect_ratio = aspect_ratio;

    hash_l = std.hash.XxHash32.hash(0, std.mem.asBytes(&Configuration.packed_layout));

    if (Configuration.getOrPutAndUpdateHash(
        hash_l,
        types.PackedLayout,
        Configuration.packed_layout,
        &Packer.layouts,
        &Packer.layouts_pool,
    )) |ptr| {
        ui_node.packed_field_ptrs.?.layout_ptr = ptr;
        if (default) |stored| stored.set(hash_l, ptr);
    } else |err| {
        Vapor.report.err("style: could not cache, node renders without this group: {any}", .{err});
    }
    return hash_l;
}

/// Packs a node's responsive overrides and returns their hash.
pub fn configureResponsive(ui_node: *UINode, style: *const types.ResolvedStyle) u32 {
    var hash_r: u32 = 0;

    const responsive = style.responsive orelse return hash_r;
    Configuration.packed_responsive = .{};
    const r = &Configuration.packed_responsive;
    // A Stack's column direction is in its style.
    const direction = style.direction orelse ui_node.direction;
    if (responsive.mobile) |*s| packResponsive(ui_node, s, direction, &r.mobile_layout, &r.mobile_visual, r, 0);
    if (responsive.desktop) |*s| packResponsive(ui_node, s, direction, &r.desktop_layout, &r.desktop_visual, r, 1);
    if (responsive.tablet) |*s| packResponsive(ui_node, s, direction, &r.tablet_layout, &r.tablet_visual, r, 2);

    hash_r = std.hash.XxHash32.hash(0, std.mem.asBytes(&Configuration.packed_responsive));

    if (Configuration.getOrPutAndUpdateHash(
        hash_r,
        types.PackedResponsive,
        Configuration.packed_responsive,
        &Packer.responsives,
        &Packer.responsive_pool,
    )) |ptr| {
        ui_node.packed_field_ptrs.?.responsive_ptr = ptr;
    } else |err| {
        Vapor.report.err("style: could not cache, node renders without this group: {any}", .{err});
    }

    return hash_r;
}

/// Packs one screen size's overrides (`s`) into its layout and visual groups.
fn packResponsive(
    ui_node: *UINode,
    s: *const types.ResponsiveStyle,
    base_direction: types.Direction,
    layout: *types.PackedLayout,
    visual: *types.PackedVisual,
    r: *types.PackedResponsive,
    /// 0 mobile, 1 desktop, 2 tablet: the index of this size's flags.
    i: usize,
) void {
    if (ui_node.parent) |parent| {
        if (parent.direction == .column) {
            layout.parent_direction = .column;
        }
        if (parent.column_count) |count| {
            if (parent.spacing) |spacing| {
                layout.column_count = count;
                if (spacing > count) {
                    layout.column_spacing = @as(f32, @floatFromInt(spacing)) / @as(f32, @floatFromInt(count));
                }
            }
        }
    }

    // A display written here comes with a flex-direction, which is the
    // element's own unless this screen size changes it below; it used to be
    // `row`, so a Stack given any override lay out its children in a row.
    layout.direction = base_direction;
    if (s.layout) |l| {
        if (l.x == .in_line and l.y == .in_line) {
            layout.flex = .flow;
            layout.layout = l;
        } else if (ui_node.text != null) {
            layout.text_align = l;
        } else {
            layout.flex = .flex;
            layout.layout = l;
        }
    }
    // A new direction is only written with a display.
    if (s.direction != null and layout.flex == .default) layout.flex = .flex;
    // An explicit display wins: `.hidden` hides on this screen size, any
    // other shows the element again where a narrower size hid it.
    if (s.flex_type) |flex_type| layout.flex = flex_type;

    if (s.placement) |placement| layout.placement = placement;
    if (s.size) |size| layout.size = size;
    if (s.child_gap) |child_gap| layout.spacing = child_gap;
    if (s.spacing) |spacing| layout.spacing = spacing;
    if (s.direction) |direction| layout.direction = direction;
    if (s.flex_wrap) |flex_wrap| layout.flex_wrap = flex_wrap;
    if (s.shrink) |shrinks| layout.shrink = if (shrinks) .yes else .no;
    if (s.scroll) |scroll| layout.scroll = scroll;
    if (s.aspect_ratio) |aspect_ratio| layout.aspect_ratio = aspect_ratio;
    r.flags_layout[i] = true;

    if (s.padding) |padding| {
        r.spacing[i].padding = padding;
        r.has_padding[i] = true;
    }
    if (s.margin) |margin| {
        r.spacing[i].margin = margin;
        r.has_margin[i] = true;
    }

    if (s.visual) |*v| {
        if (ui_node.type == .Button or ui_node.type == .ButtonCycle or ui_node.type == .CtxButton) {
            if (!visual.has_border_thickness) {
                visual.has_border_thickness = true;
                visual.border_thickness = .all(0);
                visual.background = .{ .color = .{ .a = 0, .r = 0, .g = 0, .b = 0 }, .has_color = true };
            }
        }
        Configuration.checkVisual(v, visual);
        r.flags_visual[i] = true;
    }
}

var default_position: Configuration.Default(types.PackedPosition) = .{};

/// Packs a node's position and anchor style and returns its hash.
pub fn configurePositions(ui_node: *UINode, style: *const types.ResolvedStyle) u32 {
    var hash_p: u32 = 0;
    const is_default = style.anchor == null and style.position == null;
    if (is_default) if (default_position.get()) |ptr| {
        ui_node.packed_field_ptrs.?.position_ptr = ptr;
        return default_position.hash;
    };
    Configuration.packed_position = .{};
    if (style.anchor) |anchor| {
        if (ui_node.type == .Anchor) {
            Configuration.packed_position.position_anchor_handle = Vapor.string_table.intern(anchor) catch StringTable.null_handle;
            hash_p +%= hashKey(anchor);
        } else {
            Configuration.packed_position.anchor_name_handle = Vapor.string_table.intern(anchor) catch StringTable.null_handle;
            hash_p +%= hashKey(anchor);
        }
    }

    if (style.position) |position| {
        // ** Packed Position **
        Configuration.packed_position.position_type = position.type;
        if (position.top) |top| Configuration.packed_position.top = .{ .type = top.type, .value = top.value };
        if (position.right) |right| Configuration.packed_position.right = .{ .type = right.type, .value = right.value };
        if (position.bottom) |bottom| Configuration.packed_position.bottom = .{ .type = bottom.type, .value = bottom.value };
        if (position.left) |left| Configuration.packed_position.left = .{ .type = left.type, .value = left.value };
        if (position.z_index) |z_index| Configuration.packed_position.z_index = z_index;
    }

    hash_p = std.hash.XxHash32.hash(0, std.mem.asBytes(&Configuration.packed_position));

    if (Configuration.getOrPutAndUpdateHash(
        hash_p,
        types.PackedPosition,
        Configuration.packed_position,
        &Packer.positions,
        &Packer.positions_pool,
    )) |ptr| {
        ui_node.packed_field_ptrs.?.position_ptr = ptr;
        if (is_default) default_position.set(hash_p, ptr);
    } else |err| {
        Vapor.report.err("style: could not cache, node renders without this group: {any}", .{err});
    }
    return hash_p;
}

var default_margins_paddings: Configuration.Default(types.PackedMarginsPaddings) = .{};

/// Packs a node's padding and margin and returns their hash.
pub fn configureMarginsPaddings(ui_node: *UINode, style: *const types.ResolvedStyle) u32 {
    var hash_mp: u32 = 0;
    const is_default = style.padding == null and style.margin == null;
    if (is_default) if (default_margins_paddings.get()) |ptr| {
        ui_node.packed_field_ptrs.?.margins_paddings_ptr = ptr;
        return default_margins_paddings.hash;
    };
    Configuration.packed_margins_paddings = .{};
    // ** Packed Margins and Padding **
    if (style.padding) |padding| Configuration.packed_margins_paddings.padding = padding;
    if (style.margin) |margin| Configuration.packed_margins_paddings.margin = margin;

    // This is an expensive operation, since the the visual hash is quite large
    hash_mp = std.hash.XxHash32.hash(0, std.mem.asBytes(&Configuration.packed_margins_paddings));
    if (Configuration.getOrPutAndUpdateHash(
        hash_mp,
        types.PackedMarginsPaddings,
        Configuration.packed_margins_paddings,
        &Packer.margins_paddings,
        &Packer.margins_paddings_pool,
    )) |ptr| {
        ui_node.packed_field_ptrs.?.margins_paddings_ptr = ptr;
        if (is_default) default_margins_paddings.set(hash_mp, ptr);
    } else |err| {
        Vapor.report.err("style: could not cache, node renders without this group: {any}", .{err});
    }
    return hash_mp;
}
