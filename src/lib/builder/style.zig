//! ComponentBuilder methods for visual style: colour, font, border,
//! background, hover, animation, ...
//! Declared and documented as inline methods on ComponentBuilder
//! (components.zig), so editors complete their arguments; those call these.

const Components = @import("../components.zig");
const Self = Components.ComponentBuilder;
const std = @import("std");
const types = @import("../types.zig");
const Vapor = @import("../vapor.zig");
const Color = types.Color;
const Shadow = @import("../Shadow.zig");
const Boxes = @import("../boxes.zig");

pub fn fontStyle(self: *const Self, font_style: types.FontStyle) Self {
    var n = self.*;
    const v = n.editVisual();
    v.font_style = font_style;
    return n;
}

pub fn ellipsis(self: *const Self, value: types.Ellipsis) Self {
    if (self._elem_type != .Text and self._elem_type != .TextArea and self._elem_type != .TextField and self._elem_type != .TextFmt) {
        Vapor.report.warn("Ellipsis can only be used on Text, not {any}", .{self._elem_type});
        return self.*;
    }
    var n = self.*;
    const v = n.editVisual();
    v.ellipsis = value;
    return n;
}

pub fn maxLines(self: *const Self, lines: u8) Self {
    if (self._elem_type != .Text and self._elem_type != .TextFmt) {
        Vapor.report.warn("maxLines can only be used on Text, not {any}", .{self._elem_type});
        return self.*;
    }
    var n = self.*;
    n._max_lines = lines;
    return n;
}

pub fn fill(self: *const Self, value: types.Color) Self {
    var n = self.*;
    const v = n.editVisual();
    v.fill = value;
    return n;
}

pub fn stroke(self: *const Self, value: types.Color) Self {
    var n = self.*;
    const v = n.editVisual();
    v.stroke = value;
    return n;
}

pub fn inherit(self: *const Self, fields: []const types.StyleFields) Self {
    var n = self.*;
    n._style_fields = fields;
    return n;
}

pub fn inheritHover(self: *const Self, fields: []const types.StyleFields) Self {
    var n = self.*;
    n._hover_style_fields = fields;
    return n;
}

pub fn bold(self: *const Self) Self {
    var n = self.*;
    const v = n.editVisual();
    v.font_weight = 700;
    return n;
}

pub fn whiteSpace(self: *const Self, value: types.WhiteSpace) Self {
    var n = self.*;
    const v = n.editVisual();
    v.white_space = value;
    return n;
}

pub fn overflowWrap(self: *const Self, value: types.OverflowWrap) Self {
    var n = self.*;
    const v = n.editVisual();
    v.overflow_wrap = value;
    return n;
}

pub fn textTransform(self: *const Self, value: types.TextTransform) Self {
    var n = self.*;
    const v = n.editVisual();
    v.text_transform = value;
    return n;
}

pub fn letterSpacing(self: *const Self, px: f32) Self {
    var n = self.*;
    const v = n.editVisual();
    v.letter_spacing = px;
    return n;
}

pub fn lineHeight(self: *const Self, px: f32) Self {
    var n = self.*;
    const v = n.editVisual();
    v.line_height = px;
    return n;
}

pub fn inlineStyle(self: *const Self, comptime fmt: []const u8, args: anytype) Self {
    var n = self.*;
    const text = Vapor.frame.fmt(fmt, args);
    n._inlineStyle = text;
    return n;
}

pub fn morph(self: *const Self, m: bool) Self {
    var n = self.*;
    n._morph = m;
    return n;
}

pub fn fontSize(self: *const Self, font_size: u8) Self {
    var n = self.*;
    const v = n.editVisual();
    v.font_size = font_size;
    return n;
}

pub fn fontWeight(self: *const Self, value: u16) Self {
    var n = self.*;
    const v = n.editVisual();
    v.font_weight = value;
    return n;
}

pub fn fontFamily(self: *const Self, font_family: []const u8) Self {
    var n = self.*;
    n._font_family = font_family;
    return n;
}

pub fn animationEnter(self: *const Self, animation_tag: ?[]const u8) Self {
    if (animation_tag) |a| {
        var n = self.*;
        n._animation_enter = a;
        return n;
    }
    return self.*;
}

pub fn animation(self: *const Self, animation_tag: ?[]const u8) Self {
    if (animation_tag) |a| {
        var n = self.*;
        const v = n.editVisual();
        v.animation = a;
        return n;
    }
    return self.*;
}

pub fn animationExit(self: *const Self, animation_tag: ?[]const u8) Self {
    var n = self.*;
    n._animation_exit = animation_tag;
    return n;
}

pub fn class(self: *const Self, class_name: []const u8) Self {
    var n = self.*;
    n._class = class_name;
    return n;
}

pub fn classFmt(self: *const Self, comptime fmt: []const u8, args: anytype) Self {
    var n = self.*;
    const allocator = Vapor.arena(.frame);
    const text = std.fmt.allocPrint(allocator, fmt, args) catch |err| {
        Vapor.report.err("classFmt: could not format, class skipped: {any}", .{err});
        return n;
    };
    Vapor.frame_arena.addBytesUsed(text.len);
    n._class = text;
    return n;
}

pub fn transition(self: *const Self, _transition: types.Transition) Self {
    var n = self.*;
    n._transition = _transition;
    return n;
}

pub fn transform(self: *const Self, value: ?types.Transform) Self {
    var n = self.*;
    const v = n.editVisual();
    v.transform = value;
    return n;
}

pub fn scale(self: *const Self, value: f16) Self {
    var n = self.*;
    const v = n.editVisual();
    v.transform = .scaleDecimal(value);
    return n;
}

pub fn textColor(self: *const Self, color: ?Color) Self {
    var n = self.*;
    const v = n.editVisual();
    v.text_color = color;
    return n;
}

pub fn font(self: *const Self, font_size_val: u8, font_weight: ?u16, color: ?Color) Self {
    var n = self.*;
    const v = n.editVisual();
    v.font_size = font_size_val;
    v.font_weight = font_weight;
    v.text_color = color;
    return n;
}

pub fn blur(self: *const Self, value: ?u8) Self {
    var n = self.*;
    const v = n.editVisual();
    v.blur = value;
    return n;
}

pub fn background(self: *const Self, value: types.Color) Self {
    var n = self.*;
    const v = n.editVisual();
    v.background = value;
    return n;
}

pub fn outline(self: *const Self, value: types.Outline, color: ?Color) Self {
    var new_self: Self = self.*;
    const visual = new_self.editVisual();
    visual.outline = value;
    visual.outline_color = color;
    return new_self;
}

pub fn shadow(self: *const Self, value: ?Shadow) Self {
    if (value == null) return self.*;
    var n = self.*;
    const v = n.editVisual();
    if (self._elem_type == .Text or self._elem_type == .TextFmt) {
        v.text_shadow = value.?;
    } else {
        v.new_shadow = value.?;
    }
    return n;
}

pub fn layer(self: *const Self, value: ?types.BackgroundLayer) Self {
    if (value == null) return self.*;
    var n = self.*;
    const v = n.editVisual();
    v.layer = value;
    return n;
}

pub fn layers(self: *const Self, value: ?[]const types.BackgroundLayer) Self {
    if (value == null) return self.*;
    var n = self.*;
    const v = n.editVisual();
    v.layers = value;
    return n;
}

pub fn textDecoration(self: *const Self, value: types.TextDecoration) Self {
    var n = self.*;
    const v = n.editVisual();
    v.text_decoration = value;
    return n;
}

pub fn hoverScale(self: *const Self) Self {
    var n = self.*;
    const h = n.editHover();
    h.transform = .scale();
    return n;
}

pub fn hover(self: *const Self, value: types.Visual) Self {
    var n = self.*;
    const i = n.editInteractive();
    i.hover = value;
    return n;
}

pub fn focusVisible(self: *const Self, value: types.Visual) Self {
    var n = self.*;
    const i = n.editInteractive();
    i.focus_visible = value;
    return n;
}

pub fn focusRing(self: *const Self, color: types.Color) Self {
    return focusVisible(self, .ring(color));
}

pub fn hoverTarget(self: *const Self, target: []const u8, value: types.Visual) Self {
    var n = self.*;
    n._target = target;
    if (n._target_visual == null) n._target_visual = Boxes.visuals.take();
    n._target_visual.?.* = value;
    return n;
}

pub fn hoverBackground(self: *const Self, color: types.Color) Self {
    var n = self.*;
    const h = n.editHover();
    h.background = color;
    return n;
}

pub fn pointer(self: *const Self) Self {
    var n = self.*;
    const v = n.editVisual();
    v.cursor = .pointer;
    return n;
}

pub fn noDecoration(self: *const Self) Self {
    var n = self.*;
    const v = n.editVisual();
    v.text_decoration = .none;
    return n;
}

pub fn opacity(self: *const Self, value: f16) Self {
    var n = self.*;
    const v = n.editVisual();
    v.opacity = value;
    return n;
}

pub fn hoverText(self: *const Self, color: Color) Self {
    var n = self.*;
    const h = n.editHover();
    h.text_color = color;
    return n;
}

pub fn transformOrigin(self: *const Self, value: types.TransformOrigin) Self {
    var n = self.*;
    n._transform_origin = value;
    return n;
}

pub fn cursor(self: *const Self, value: types.Cursor) Self {
    var n = self.*;
    const v = n.editVisual();
    v.cursor = value;
    return n;
}

pub fn border(self: *const Self, value: types.Border) Self {
    var n = self.*;
    const v = n.editVisual();
    v.border = value;
    return n;
}

pub fn borderStyle(self: *const Self, value: types.BorderStyle) Self {
    var n = self.*;
    const v = n.editVisual();
    var b = v.border orelse Components.borderFromStyle(self) orelse types.Border{};
    b.style = value;
    v.border = b;
    return n;
}

pub fn radius(self: *const Self, value: types.BorderRadius) Self {
    var n = self.*;
    const v = n.editVisual();
    var b = v.border orelse Components.borderFromStyle(self) orelse types.Border{};
    b.radius = value;
    v.border = b;
    return n;
}

pub fn colorMix(self: *const Self, value: types.ColorMix) Self {
    var n = self.*;
    const v = n.editVisual();
    v.color_mix = value;
    return n;
}

pub fn duration(self: *const Self, value: u32) Self {
    var n = self.*;
    var t = n._transition orelse Components.fromStyle(self, "transition") orelse types.Transition{};
    t.duration = value;
    n._transition = t;
    return n;
}

pub fn listStyle(self: *const Self, value: types.ListStyle) Self {
    var n = self.*;
    n._list_style = value;
    return n;
}

pub fn style(self: *const Self, style_ptr: *const Vapor.Style) Self {
    var n = self.*;
    n._style = style_ptr;
    if (n._direction_is_default) {
        if (style_ptr.direction) |value| return n.direction(value);
    }
    return n;
}
