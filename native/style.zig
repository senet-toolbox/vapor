//! Reads a rendered node's packed style as what a native host needs: a
//! `layout.Style`, and how to paint the box and its text. The counterpart of
//! src/lib/style_compiler.zig, which writes the same data as CSS; where CSS
//! has a rule for something unset, this follows it, together with the resets
//! vapor's page template makes (border-box, no margins, line-height 1.5).

const std = @import("std");
const Vapor = @import("vapor");
const layout = @import("layout.zig");

const Types = Vapor.Types;
const lib = Vapor.lib;
pub const Rgba = Types.Rgba;
pub const UINode = lib.Native.UINode;
pub const no_name = @TypeOf(lib.string_table).null_handle;

/// How a node is shown.
/// A `field` is one line of text to type in, an `area` any number.
pub const Kind = enum { box, text, field, area, image };

/// Where an element is shown, against where it is laid out. Its neighbours do
/// not notice.
pub const Transform = struct {
    /// In pixels, and in parts of its own size.
    x: f32 = 0,
    y: f32 = 0,
    x_share: f32 = 0,
    y_share: f32 = 0,
    scale_x: f32 = 1,
    scale_y: f32 = 1,
    /// The point that stays in place when scaling, in parts of its size.
    origin: [2]f32 = .{ 0.5, 0.5 },
    /// Clockwise.
    degrees: f32 = 0,
    /// It is also turned out of the screen's plane, which is not shown.
    leans: bool = false,

    /// Where it is, before it is turned around its middle.
    pub fn apply(self: Transform, frame: layout.Rect) layout.Rect {
        const w = frame.w * self.scale_x;
        const h = frame.h * self.scale_y;
        // From the point it turns around to its middle, before and after.
        const across = w * (0.5 - self.origin[0]);
        const down = h * (0.5 - self.origin[1]);
        const sin = @sin(std.math.degreesToRadians(self.degrees));
        const cos = @cos(std.math.degreesToRadians(self.degrees));
        return .{
            .x = frame.x + self.x + self.x_share * frame.w + (frame.w - w) * self.origin[0] + across * cos - down * sin - across,
            .y = frame.y + self.y + self.y_share * frame.h + (frame.h - h) * self.origin[1] + across * sin + down * cos - down,
            .w = w,
            .h = h,
        };
    }

    pub fn scales(self: Transform) bool {
        return self.scale_x != 1 or self.scale_y != 1;
    }

    /// As CSS does, each step happens within the ones before it.
    fn set(self: *Transform, from: Types.PackedTransform) void {
        self.* = .{ .origin = self.origin };
        if (!areNumbers(.{ from.trans_x, from.trans_y, from.scale_size })) return;
        for (lib.packed_transforms.get(from.type_ptr) orelse return) |step| switch (step) {
            .none => {},
            .translateX => switch (from.size_type) {
                .px => self.x += self.scale_x * from.trans_x,
                .percent => self.x_share += self.scale_x * from.trans_x / 100,
                else => {},
            },
            .translateY => switch (from.size_type) {
                .px => self.y += self.scale_y * from.trans_y,
                .percent => self.y_share += self.scale_y * from.trans_y / 100,
                else => {},
            },
            .scale => {
                self.scale_x *= from.scale_size;
                self.scale_y *= from.scale_size;
            },
            .scaleX => self.scale_x *= from.scale_size,
            .scaleY => self.scale_y *= from.scale_size,
            .rotate => self.degrees += numberOr0(from.deg),
            .rotateX, .rotateY => self.leans = self.leans or from.deg != 0,
            .rotateXYZ => {
                self.degrees += numberOr0(from.z);
                self.leans = self.leans or from.x != 0 or from.y != 0;
            },
        };
    }
};

fn numberOr0(value: f32) f32 {
    return if (std.math.isFinite(value)) value else 0;
}

/// What the text inside an element looks like. Children inherit it.
pub const Text = struct {
    size: f32 = 16,
    weight: u16 = 400,
    italic: bool = false,
    /// A CSS family list; null is the system font.
    family: ?[]const u8 = null,
    color: Rgba = .{ .a = 1 },
    alignment: Alignment = .left,
    /// Stays on one line.
    nowrap: bool = false,
    spaces: Spaces = .collapse,
    /// Whether a word too long for its line breaks, rather than stick out.
    breaks_words: bool = false,
    /// Whether the element may be narrower than its longest word.
    narrower_than_words: bool = false,
    transform: Vapor.Types.TextTransform = .none,
    letter_spacing: f32 = 0,
    /// In pixels; null is as `lineHeight` says.
    line_height: ?f32 = null,
    /// A `p`, a heading or a `textarea`, which the page template gives a line
    /// height and an adjusted size: that of its small letters, so fonts that
    /// look larger are drawn smaller. Labels, code, icons and fields have
    /// neither.
    is_paragraph: bool = false,
    /// Ends in "…" when it does not fit.
    ellipsis: bool = false,
    /// Ends in "…" on this line when there are more; 0 is no limit.
    max_lines: u8 = 0,
    underline: bool = false,
    strike: bool = false,

    pub const Alignment = enum { left, center, right };
    /// What becomes of spaces and line breaks in the text: one space for any
    /// number of them, the same but for line breaks, or all are kept.
    pub const Spaces = enum { collapse, keep_lines, keep };
    /// Of the font size, as the page template sets it.
    pub const default_line_height = 1.5;
    /// How high small letters are, of the font size, when it is adjusted.
    pub const adjusted_height = 0.5;

    /// Null is the font's own.
    pub fn lineHeight(self: Text) ?f32 {
        return self.line_height orelse if (self.is_paragraph) self.size * default_line_height else null;
    }
};

pub const Shadow = struct {
    inset: bool = false,
    x: f32 = 0,
    y: f32 = 0,
    blur: f32 = 0,
    spread: f32 = 0,
    color: Rgba = .{ .a = 0 },
};

/// A pattern or gradient over the background colour.
pub const Layer = union(enum) {
    none,
    dots: struct { radius: f32, spacing: f32, color: Rgba },
    grid: struct { size: f32, thickness: f32, color: Rgba },
    /// Across the direction of a CSS angle.
    lines: struct { angle: f32, thickness: f32, spacing: f32, color: Rgba },
    gradient: Gradient,
};

pub const Gradient = struct {
    radial: bool = false,
    towards: union(enum) {
        /// A CSS angle: 0 is up, 90 to the right.
        angle: f32,
        /// The top right corner, or else the top left.
        corner: bool,
    } = .{ .angle = 180 },
    colors: [8]Rgba = @splat(.{}),
    count: u8 = 0,
};

/// What is painted behind an element's children.
pub const Box = struct {
    background: ?Rgba = null,
    /// The first is on top.
    layers: [4]Layer = @splat(.none),
    shadows: [4]Shadow = @splat(.{}),
    border: layout.Edges = .{},
    border_color: Rgba = .{},
    dashed: bool = false,
    /// Top left, top right, bottom right, bottom left.
    radius: [4]f32 = @splat(0),
    opacity: f32 = 1,
    clip: bool = false,
    pointer: bool = false,
};

pub const Resolved = struct {
    kind: Kind,
    layout: layout.Style,
    box: Box,
    text: Text,
    transform: Transform = .{},
    /// Of an SVG.
    fill: ?Rgba = null,
    stroke: ?Rgba = null,
    /// Of the text cursor, when not the text's.
    caret: ?Rgba = null,
    scroll_x: bool = false,
    scroll_y: bool = false,
    z_index: i16 = 0,
    /// Placed in the window rather than in its parent, above the page.
    overlay: bool = false,
    has_hover: bool = false,
    /// The name others find it by to be placed beside it, and the one it is
    /// placed beside, in the string table.
    anchor_name: u32 = no_name,
    anchored_to: u32 = no_name,
    /// Whether its children are laid out by flexbox; if not it is a block.
    is_flex: bool = false,

    /// Whether a z-index inside it counts only inside it: whether it makes a
    /// CSS stacking context.
    pub fn isolates(self: *const Resolved) bool {
        return self.z_index != 0 or self.overlay or self.box.opacity < 1 or !std.meta.eql(self.transform, .{ .origin = self.transform.origin });
    }
};

/// What a node takes from the element around it.
pub const Parent = struct {
    text: Text,
    is_flex: bool = false,
};

pub const Viewport = struct { w: f32, h: f32 };

/// Whether the element is shown as declared. The others are laid out as plain
/// boxes.
pub fn isSupported(element: Types.ElementType) bool {
    return switch (element) {
        .FlexBox, .Block, .Box, .Rectangle, .Intersection, .Layout, .Page, ._If => true,
        .Hooks, .HooksCtx, .Bind, .Form, .FieldSet, .List, .ListItem => true,
        .Button, .CtxButton, .ButtonCycle, .SubmitButton, .Link, .RedirectLink => true,
        .Text, .TextFmt, .Heading, .Header, .Label, .Code, .Span, .Icon => true,
        .TextField, .TextArea, .Spacer, .Noop, .Svg, .Graphic, .Anchor => true,
        else => false,
    };
}

pub fn isButton(element: Types.ElementType) bool {
    return switch (element) {
        .Button, .CtxButton, .ButtonCycle, .SubmitButton => true,
        else => false,
    };
}

pub fn isLink(element: Types.ElementType) bool {
    return element == .Link or element == .RedirectLink;
}

/// `node`'s style inside `parent`; `hovered` applies its hover style on top.
pub fn resolve(node: *const UINode, parent: Parent, viewport: Viewport, hovered: bool) Resolved {
    var out: Resolved = .{
        .kind = switch (node.type) {
            // Some of these can hold elements in place of a text.
            .Text, .TextFmt, .Heading, .Header, .Label, .Code, .Span, .Icon => if (node.first_child != null) .box else .text,
            .TextField => .field,
            .TextArea => .area,
            .Svg, .Graphic => .image,
            else => .box,
        },
        .layout = .{},
        .box = .{},
        .text = parent.text,
    };
    elementDefaults(node, parent, &out);

    const groups = node.packed_field_ptrs orelse return out;
    if (groups.margins_paddings_ptr) |spacing| {
        out.layout.padding = edges(spacing.padding);
        out.layout.margin = edges(spacing.margin);
    }
    if (groups.visual_ptr) |visual| applyVisual(visual, &out);
    const screens: Screens = if (groups.responsive_ptr) |responsive| .of(responsive, viewport.w) else .{};
    for (screens.slice()) |screen| {
        if (screen.padding) |padding| out.layout.padding = edges(padding);
        if (screen.margin) |margin| out.layout.margin = edges(margin);
        if (screen.visual) |visual| applyVisual(visual, &out);
    }
    if (groups.transforms_ptr) |transforms| {
        out.transform.origin = originOf(transforms.transform_origin);
        if (transforms.has_transform) out.transform.set(transforms.transform);
    }
    if (groups.interactive_ptr) |interactive| {
        out.has_hover = interactive.has_hover;
        if (hovered and interactive.has_hover) applyVisual(&interactive.hover, &out);
        if (hovered and interactive.has_hover_transform) out.transform.set(interactive.hover_transform);
    }
    out.layout.border = out.box.border;
    if (groups.layout_ptr) |packed_layout| applyLayout(packed_layout, parent, viewport, false, &out);
    for (screens.slice()) |screen| applyLayout(screen.layout, parent, viewport, true, &out);
    if (groups.position_ptr) |position| {
        applyPosition(position, &out);
        out.anchor_name = position.anchor_name_handle;
        if (node.type == .Anchor) out.anchored_to = position.position_anchor_handle;
    }
    if (groups.layout_ptr) |packed_layout| if (packed_layout.placement != .none) {
        out.layout.placement = std.meta.stringToEnum(layout.Placement, @tagName(packed_layout.placement)).?;
        out.layout.position = .fixed;
        out.overlay = true;
        if (groups.position_ptr) |position| out.z_index = @max(0, position.z_index);
    };
    if (node.layer != .none) out.overlay = true;
    return out;
}

fn originOf(origin: Types.TransformOrigin) [2]f32 {
    return switch (origin) {
        .default => .{ 0.5, 0.5 },
        .top, .top_center => .{ 0.5, 0 },
        .bottom, .bottom_center => .{ 0.5, 1 },
        .right, .center_right => .{ 1, 0.5 },
        .left, .center_left => .{ 0, 0.5 },
    };
}

/// What `.responsive` sets for a window's width, in the order it applies. The
/// breakpoints are those of the @media rules in src/lib/CSSGenerator.zig.
const Screens = struct {
    items: [2]Screen = undefined,
    len: usize = 0,

    const Screen = struct {
        layout: *const Types.PackedLayout,
        visual: ?*const Types.PackedVisual,
        padding: ?Types.Padding,
        margin: ?Types.Margin,
    };

    fn of(from: *const Types.PackedResponsive, width: f32) Screens {
        var out: Screens = .{};
        if (width < 768) {
            out.add(from, 0, &from.mobile_layout, &from.mobile_visual);
        } else {
            out.add(from, 2, &from.tablet_layout, &from.tablet_visual);
            if (width >= 1024) out.add(from, 1, &from.desktop_layout, &from.desktop_visual);
        }
        return out;
    }

    fn add(self: *Screens, from: *const Types.PackedResponsive, i: usize, sizes: *const Types.PackedLayout, visual: *const Types.PackedVisual) void {
        if (!from.flags_layout[i]) return;
        self.items[self.len] = .{
            .layout = sizes,
            .visual = if (from.flags_visual[i]) visual else null,
            .padding = if (from.has_padding[i]) from.spacing[i].padding else null,
            .margin = if (from.has_margin[i]) from.spacing[i].margin else null,
        };
        self.len += 1;
    }

    fn slice(self: *const Screens) []const Screen {
        return self.items[0..self.len];
    }
};

/// What a browser's own stylesheet does.
fn elementDefaults(node: *const UINode, parent: Parent, out: *Resolved) void {
    if (isButton(node.type)) {
        // Blocks in it fill its width; `text-align` puts the rest in its middle.
        out.layout.align_items = .stretch;
        out.layout.justify = .center;
        out.text.alignment = .center;
        out.box.pointer = false;
    }
    if (isLink(node.type)) out.box.pointer = true;
    // Inline elements are as wide as their content; a flex parent makes
    // blocks of them, and then aligns them like the rest.
    const is_inline = switch (node.type) {
        .TextField, .TextArea, .Svg, .Image => true,
        else => isButton(node.type) or isLink(node.type),
    };
    if (!parent.is_flex and is_inline) out.layout.align_self = switch (parent.text.alignment) {
        .left => .start,
        .center => .center,
        .right => .end,
    };
    // The page template gives `min-width: 0` to divs only.
    out.layout.holds_width = switch (node.type) {
        .FlexBox, .Block, .Box, .Rectangle, .Layout, .Page, ._If, .Hooks, .HooksCtx, .Bind, .Graphic => false,
        else => true,
    };
    switch (node.type) {
        .Heading, .Header => {
            const scales = [_]f32{ 2, 1.5, 1.17, 1, 0.83, 0.67 };
            const level = std.math.clamp(node.level orelse 1, 1, scales.len);
            out.text.size = parent.text.size * scales[level - 1];
            out.text.is_paragraph = true;
            out.text.weight = 700;
        },
        .Code => out.text.family = "monospace",
        .Text, .TextFmt => out.text.is_paragraph = true,
        .TextArea => {
            out.text.is_paragraph = true;
            // Its text is as typed, whatever the text around it.
            out.text.spaces = .keep;
            out.text.nowrap = false;
            out.text.breaks_words = true;
            out.text.alignment = .left;
            out.text.transform = .none;
            out.text.letter_spacing = 0;
        },
        .Noop => out.layout.hidden = true,
        else => {},
    }
    // `Collapse` folds its content with CSS grid, which has no style data.
    if (node.inlineStyle) |css| {
        if (isClosedCollapse(css)) out.layout.hidden = true;
    }
}

fn isClosedCollapse(css: []const u8) bool {
    return std.mem.indexOf(u8, css, "grid-template-rows: 0fr") != null;
}

/// Whether `css`, an inline style, is lost natively.
pub fn isLostInlineStyle(css: []const u8) bool {
    if (std.mem.indexOf(u8, css, "grid-template-rows: ") != null) return false;
    return !std.mem.eql(u8, css, "min-height: 0; overflow: hidden;");
}

fn edges(sides: anytype) layout.Edges {
    return .{
        .top = @floatFromInt(sides.top),
        .right = @floatFromInt(sides.right),
        .bottom = @floatFromInt(sides.bottom),
        .left = @floatFromInt(sides.left),
    };
}

fn applyVisual(visual: *const Types.PackedVisual, out: *Resolved) void {
    if (lib.Native.resolveColor(visual.background)) |color| out.box.background = color;
    if (visual.background_layers.len > 0) applyLayers(visual.background_layers, &out.box);
    if (visual.packed_layers.items_ptr > 0) applyLayers(visual.packed_layers, &out.box);
    if (visual.new_shadow > 0) applyShadow(visual.new_shadow, &out.box);
    if (visual.border_style != .default) out.box.dashed = visual.border_style == .dashed;
    if (lib.Native.resolveColor(visual.text_color)) |color| out.text.color = color;
    if (lib.Native.resolveColor(visual.fill)) |color| out.fill = color;
    if (lib.Native.resolveColor(visual.stroke)) |color| out.stroke = color;
    if (visual.caret.type != .none) {
        if (lib.Native.resolveColor(visual.caret.color)) |color| out.caret = color;
    }
    if (visual.font_size > 0) out.text.size = @floatFromInt(visual.font_size);
    if (visual.font_weight > 0) out.text.weight = visual.font_weight;
    if (visual.font_style != .default) out.text.italic = visual.font_style == .italic;
    if (lib.string_table.get(visual.font_family_handle)) |family| {
        if (family.len > 0) out.text.family = family;
    }
    switch (visual.text_decoration.type) {
        .underline => out.text.underline = true,
        .line_through => out.text.strike = true,
        else => {},
    }
    if (visual.has_white_space) {
        switch (visual.white_space) {
            .default, .inherit, .unset => {},
            .normal, .nowrap, .initial, .revert => out.text.spaces = .collapse,
            .pre_line => out.text.spaces = .keep_lines,
            .pre, .pre_wrap, .break_spaces => out.text.spaces = .keep,
        }
        switch (visual.white_space) {
            .default, .inherit, .unset => {},
            else => out.text.nowrap = visual.white_space == .nowrap or visual.white_space == .pre,
        }
    }
    if (visual.overflow_wrap != .default) {
        out.text.breaks_words = visual.overflow_wrap != .normal;
        out.text.narrower_than_words = visual.overflow_wrap == .anywhere;
    }
    if (visual.text_transform != .default) out.text.transform = visual.text_transform;
    if (visual.has_letter_spacing and areNumbers(.{visual.letter_spacing})) out.text.letter_spacing = visual.letter_spacing;
    if (visual.has_line_height and areNumbers(.{visual.line_height})) out.text.line_height = visual.line_height;
    if (visual.ellipsis != .none) {
        out.text.ellipsis = true;
        out.text.nowrap = true;
    }

    if (visual.has_border_thickness) {
        out.box.border = edges(visual.border_thickness);
        if (!visual.has_border_color) out.box.border_color = out.text.color;
    }
    if (visual.has_border_color) {
        if (lib.Native.resolveColor(visual.border_color)) |color| out.box.border_color = color;
    }
    if (visual.has_border_radius) {
        const radius = visual.border_radius;
        out.box.radius = .{
            @floatFromInt(radius.top_left),
            @floatFromInt(radius.top_right),
            @floatFromInt(radius.bottom_right),
            @floatFromInt(radius.bottom_left),
        };
    }
    if (visual.has_opacity) out.box.opacity = visual.opacity;
    if (visual.cursor != .default) out.box.pointer = visual.cursor == .pointer;
}

fn applyShadow(handle: u32, box: *Box) void {
    const from = lib.shadows.get(handle) orelse return;
    box.shadows = @splat(.{});
    for (&box.shadows, from.layers) |*to, maybe| {
        const shadow = maybe orelse continue;
        to.* = .{
            .inset = shadow.inset,
            .x = @floatFromInt(shadow.x),
            .y = @floatFromInt(shadow.y),
            .blur = @floatFromInt(shadow.blur),
            // The style compiler leaves out a spread below 0.
            .spread = @floatFromInt(@max(0, shadow.spread)),
            .color = lib.Native.resolveColor(switch (shadow.color) {
                .Literal => |color| .{ .has_color = true, .color = color },
                .Thematic => |token| .{ .has_token = true, .token = token },
            }) orelse .{ .a = 0 },
        };
    }
}

fn applyLayers(handle: Types.PackedLayers, box: *Box) void {
    const from = lib.packed_layers.get(handle.items_ptr) orelse return;
    box.layers = @splat(.none);
    for (from[0..@min(from.len, box.layers.len)], 0..) |layer, i| box.layers[i] = layerOf(layer);
}

fn layerOf(layer: Types.PackedLayer) Layer {
    const none: Rgba = .{ .a = 0 };
    switch (layer) {
        .Dot => |dots| return .{ .dots = .{
            .radius = dots.radius,
            .spacing = @floatFromInt(dots.spacing),
            .color = lib.Native.resolveColor(dots.packed_color) orelse none,
        } },
        .Grid => |grid| return .{ .grid = .{
            .size = @floatFromInt(grid.size),
            .thickness = @floatFromInt(grid.thickness),
            .color = lib.Native.resolveColor(grid.packed_color) orelse none,
        } },
        .Lines => |lines| return .{ .lines = .{
            .angle = switch (lines.direction) {
                .horizontal => 0,
                .vertical => 90,
                .diagonal_up => -45,
                .diagonal_down => 45,
            },
            .thickness = @floatFromInt(lines.thickness),
            .spacing = @floatFromInt(lines.spacing),
            .color = lib.Native.resolveColor(lines.color) orelse none,
        } },
        .Gradient => |gradient| {
            if (gradient.type == .none) return .none;
            var out: Gradient = .{ .radial = gradient.type == .radial };
            out.towards = switch (gradient.direction.type) {
                .to_top => .{ .angle = 0 },
                .to_right => .{ .angle = 90 },
                .none, .to_bottom => .{ .angle = 180 },
                .to_left => .{ .angle = 270 },
                .to_top_right => .{ .corner = true },
                .to_top_left => .{ .corner = false },
                .angle => .{ .angle = if (areNumbers(.{gradient.direction.angle})) gradient.direction.angle else 180 },
            };
            const colors = lib.packed_colors.get(gradient.colors_ptr) orelse return .none;
            for (colors[0..@min(colors.len, out.colors.len)], 0..) |color, i| {
                out.colors[i] = lib.Native.resolveColor(color) orelse none;
                out.count += 1;
            }
            return .{ .gradient = out };
        },
    }
}

/// `is_override`: `from` changes a layout applied before, for a screen size,
/// and what it leaves unset stays.
fn applyLayout(from: *const Types.PackedLayout, parent: Parent, viewport: Viewport, is_override: bool, out: *Resolved) void {
    const style = &out.layout;
    if (from.flex != .default) {
        style.hidden = from.flex == .hidden;
        out.is_flex = !style.hidden;
    }
    const alignment = from.layout;
    if (from.flex != .default and out.is_flex) {
        style.direction = if (from.direction == .row) .row else .column;
        if (!is_override) {
            style.justify = .start;
            style.align_items = .stretch;
        }
    }
    if (out.is_flex) {
        if (from.spacing > 0) style.gap = @floatFromInt(from.spacing);
        if (from.flex_wrap != .none) style.wrap = from.flex_wrap == .wrap or from.flex_wrap == .wrap_reverse;
    }
    if (alignment.x != .none and alignment.y != .none) {
        const row = from.direction == .row;
        style.justify = justifyOf(if (row) alignment.x else alignment.y);
        style.align_items = alignOf(if (row) alignment.y else alignment.x);
    }
    switch (from.text_align.x) {
        .center => out.text.alignment = .center,
        .start => out.text.alignment = .left,
        .end => out.text.alignment = .right,
        else => {},
    }

    applySize(from.size.width, .row, from.parent_direction, parent, viewport.w, style);
    applySize(from.size.height, .column, from.parent_direction, parent, viewport.h, style);
    if (bound(from.size.min_width)) |min| style.min_width = min;
    if (bound(from.size.max_width)) |max| style.max_width = max;
    if (bound(from.size.min_height)) |min| style.min_height = min;
    if (bound(from.size.max_height)) |max| style.max_height = max;

    // The style compiler writes `flex-shrink: 0` beside a size of a flex box.
    // One that grows from a size along its parent shrinks from it too.
    const size = from.size;
    const along_parent: Types.Sizing = if (from.parent_direction == .row) size.width else size.height;
    const sized = isSet(size.width) or isSet(size.height) or
        size.min_width.isAbove0() or size.max_width.unit != .none or
        size.min_height.isAbove0() or size.max_height.unit != .none;
    if (from.flex != .default and sized and along_parent.grownFrom() == null) style.shrink = 0;
    switch (from.shrink) {
        .default => {},
        .no => style.shrink = 0,
        .yes => style.shrink = 1,
    }

    if (from.scroll.x != .default) {
        style.clip_x = true;
        out.scroll_x = from.scroll.x == .scroll;
    }
    if (from.scroll.y != .default) {
        style.clip_y = true;
        out.scroll_y = from.scroll.y == .scroll;
    }
    if (from.max_lines > 0) {
        out.text.max_lines = from.max_lines;
        style.clip_x = true;
        style.clip_y = true;
    }
    out.box.clip = style.clip_x or style.clip_y;
}

fn isSet(sizing: Types.Sizing) bool {
    return sizing.type != .none and sizing.type != .grow;
}

/// Whether none of `values` is NaN or infinite, as a width shared by 0 columns
/// is. CSS ignores a declaration with such a number, and AppKit traps on one.
pub fn areNumbers(values: anytype) bool {
    inline for (values) |value| {
        if (!std.math.isFinite(value)) return false;
    }
    return true;
}

fn bound(from: Types.Bound) ?layout.Length {
    if (!areNumbers(.{from.value})) return null;
    return switch (from.unit) {
        .none => null,
        .px => .{ .px = from.value },
        .percent => .{ .percent = from.value },
    };
}

fn applySize(
    sizing: Types.Sizing,
    axis: layout.Direction,
    parent_direction: Types.Direction,
    parent: Parent,
    viewport: f32,
    style: *layout.Style,
) void {
    const length = if (axis == .row) &style.width else &style.height;
    const min = if (axis == .row) &style.min_width else &style.min_height;
    const max = if (axis == .row) &style.max_width else &style.max_height;
    const from = sizing.size;
    if (!areNumbers(.{ from.min, from.max, from.preferred })) return;
    switch (sizing.type) {
        .none, .auto, .top, .bottom, .left, .right => {},
        .fit => length.* = .fit,
        .fixed => length.* = .{ .px = from.min },
        .percent => length.* = .{ .percent = from.min },
        .vp => length.* = .{ .px = viewport * from.min / 100 },
        .grow => {
            const is_main = (axis == .row) == (parent_direction == .row);
            if (parent.is_flex and is_main) {
                const start = sizing.grownFrom();
                style.grow = if (start) |s| s.share else 1;
                style.basis = if (start) |s| s.size else 0;
                // CSS `flex` sets all three.
                style.shrink = 1;
            } else if (axis == .row or parent.is_flex) {
                // Across the parent, and in a block, it is as wide as its parent.
                style.align_self = .stretch;
            }
        },
        .elastic => {
            min.* = .{ .px = from.min };
            max.* = .{ .px = from.max };
        },
        .elastic_percent => {
            min.* = .{ .percent = from.min };
            max.* = .{ .percent = from.max };
        },
        .clamp_px => {
            min.* = .{ .px = from.min };
            max.* = .{ .px = from.max };
            length.* = if (axis == .row) .fit else .{ .px = from.preferred };
        },
        .clamp_percent => {
            min.* = .{ .percent = from.min };
            max.* = .{ .percent = from.max };
            length.* = .{ .percent = from.preferred };
        },
        .min_max_vp => {
            min.* = .{ .px = viewport * from.min / 100 };
            max.* = .{ .px = viewport * from.max / 100 };
        },
        .min_px => min.* = .{ .px = from.min },
        .min_percent => min.* = .{ .percent = from.min },
        .max_px => max.* = .{ .px = from.max },
        .max_percent => max.* = .{ .percent = from.max },
    }
}

fn justifyOf(alignment: Types.Alignment) layout.Justify {
    return switch (alignment) {
        .center => .center,
        .bottom, .end => .end,
        .between => .between,
        .even => .evenly,
        else => .start,
    };
}

fn alignOf(alignment: Types.Alignment) layout.Align {
    return switch (alignment) {
        .center => .center,
        .bottom, .end => .end,
        .none => .stretch,
        else => .start,
    };
}

fn applyPosition(from: *const Types.PackedPosition, out: *Resolved) void {
    const style = &out.layout;
    style.position = switch (from.position_type) {
        .none => .static,
        // Sticky boxes scroll with the page.
        .relative, .sticky => .relative,
        .absolute => .absolute,
        .fixed => .fixed,
    };
    if (from.position_type != .sticky) {
        style.top = offset(from.top);
        style.right = offset(from.right);
        style.bottom = offset(from.bottom);
        style.left = offset(from.left);
    }
    if (from.position_type == .fixed) out.overlay = true;
    if (from.position_type != .none and from.z_index > 0) out.z_index = from.z_index;
}

fn offset(from: Types.Pos) layout.Length {
    if (!areNumbers(.{from.value})) return .auto;
    return switch (from.type) {
        .fixed => .{ .px = from.value },
        .percent => .{ .percent = from.value },
        else => .auto,
    };
}
