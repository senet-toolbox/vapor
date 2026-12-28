//! Painting a box as CSS does: its background with patterns and gradients,
//! its border and its shadows.

const std = @import("std");
const objc = @import("objc.zig");
const style = @import("../style.zig");

const id = objc.id;
const send = objc.send;
const Rgba = style.Rgba;
const Box = style.Box;

pub fn rectOf(x: f64, y: f64, w: f64, h: f64) objc.Rect {
    return .{ .origin = .{ .x = x, .y = y }, .size = .{ .width = w, .height = h } };
}

/// An alpha past 1 is 1, as in CSS: themes write `.rgba(0, 0, 0, 255)`, which
/// AppKit would draw almost clear.
pub fn nsColor(color: Rgba) id {
    return send(id, objc.class("NSColor"), "colorWithSRGBRed:green:blue:alpha:", .{
        @as(f64, @floatFromInt(color.r)) / 255, @as(f64, @floatFromInt(color.g)) / 255, @as(f64, @floatFromInt(color.b)) / 255, @as(f64, std.math.clamp(color.a, 0, 1)),
    });
}

/// A rectangle with rounded corners: top left, top right, bottom right,
/// bottom left.
pub fn roundedPath(x: f64, y: f64, w: f64, h: f64, radius: [4]f32) id {
    const path = send(id, objc.class("NSBezierPath"), "bezierPath", .{});
    // As in CSS, corners too large for the box shrink together.
    var fit: f64 = 1;
    const sides = [_]struct { f64, f64 }{
        .{ w, radius[0] + radius[1] }, .{ h, radius[1] + radius[2] },
        .{ w, radius[2] + radius[3] }, .{ h, radius[3] + radius[0] },
    };
    for (sides) |side| if (side[1] > side[0]) {
        fit = @min(fit, side[0] / side[1]);
    };
    const corners = [_]objc.Point{ .{ .x = x, .y = y }, .{ .x = x + w, .y = y }, .{ .x = x + w, .y = y + h }, .{ .x = x, .y = y + h } };
    send(void, path, "moveToPoint:", .{objc.Point{ .x = x + radius[0] * fit, .y = y }});
    for (1..5) |i| {
        const corner = corners[i % 4];
        const next = corners[(i + 1) % 4];
        send(void, path, "appendBezierPathWithArcFromPoint:toPoint:radius:", .{ corner, next, radius[i % 4] * fit });
    }
    send(void, path, "closePath", .{});
    return path;
}

/// The box, `w` by `h`, without its outer shadows.
pub fn drawBox(view: id, box: *const Box, w: f64, h: f64) void {
    if (box.background) |color| if (color.a > 0) {
        fill(roundedPath(0, 0, w, h, box.radius), color);
    };
    const border = box.border;
    const inside = rectOf(border.left, border.top, w - border.left - border.right, h - border.top - border.bottom);
    // The first is on top.
    var i = box.layers.len;
    while (i > 0) {
        i -= 1;
        if (box.layers[i] == .none) continue;
        save();
        defer restore();
        send(void, roundedPath(0, 0, w, h, box.radius), "addClip", .{});
        drawLayer(&box.layers[i], inside, w, h);
    }
    for (box.shadows) |shadow| {
        if (shadow.inset and shadow.color.a > 0) drawInset(view, shadow, inside, innerRadius(box));
    }
    drawBorder(box, inside, w, h);
}

fn save() void {
    send(void, objc.class("NSGraphicsContext"), "saveGraphicsState", .{});
}

fn restore() void {
    send(void, objc.class("NSGraphicsContext"), "restoreGraphicsState", .{});
}

fn fill(path: id, color: Rgba) void {
    send(void, nsColor(color), "set", .{});
    send(void, path, "fill", .{});
}

/// What of `path` is not in `hole`.
fn cutOut(path: id, hole: id) void {
    const even_odd: usize = 1;
    send(void, path, "appendBezierPath:", .{hole});
    send(void, path, "setWindingRule:", .{even_odd});
}

fn innerRadius(box: *const Box) [4]f32 {
    const border = box.border;
    return .{
        @max(0, box.radius[0] - @max(border.left, border.top)),
        @max(0, box.radius[1] - @max(border.right, border.top)),
        @max(0, box.radius[2] - @max(border.right, border.bottom)),
        @max(0, box.radius[3] - @max(border.left, border.bottom)),
    };
}

// ── Borders ─────────────────────────────────────────────────────────────────

fn drawBorder(box: *const Box, inside: objc.Rect, w: f64, h: f64) void {
    const border = box.border;
    if (border.top + border.right + border.bottom + border.left <= 0 or box.border_color.a <= 0) return;
    // Between the outer edge and the same shape inside the border.
    const path = roundedPath(0, 0, w, h, box.radius);
    if (inside.size.width > 0 and inside.size.height > 0) {
        cutOut(path, roundedPath(inside.origin.x, inside.origin.y, inside.size.width, inside.size.height, innerRadius(box)));
    }
    if (!box.dashed) return fill(path, box.border_color);

    send(void, nsColor(box.border_color), "set", .{});
    if (@reduce(.Max, @as(@Vector(4, f32), box.radius)) > 0 and border.top == border.right and border.top == border.bottom and border.top == border.left) {
        const t: f64 = border.top;
        var radius = box.radius;
        for (&radius) |*r| r.* = @max(0, r.* - border.top / 2);
        const middle = roundedPath(t / 2, t / 2, w - t, h - t, radius);
        return stroke(middle, 2 * (w + h - 2 * t), t, true);
    }
    // Each side begins and ends with a dash.
    save();
    defer restore();
    send(void, path, "addClip", .{});
    const sides = [_]struct { t: f64, from: objc.Point, to: objc.Point }{
        .{ .t = border.top, .from = .{ .x = 0, .y = border.top / 2 }, .to = .{ .x = w, .y = border.top / 2 } },
        .{ .t = border.bottom, .from = .{ .x = 0, .y = h - border.bottom / 2 }, .to = .{ .x = w, .y = h - border.bottom / 2 } },
        .{ .t = border.left, .from = .{ .x = border.left / 2, .y = 0 }, .to = .{ .x = border.left / 2, .y = h } },
        .{ .t = border.right, .from = .{ .x = w - border.right / 2, .y = 0 }, .to = .{ .x = w - border.right / 2, .y = h } },
    };
    for (sides) |side| {
        if (side.t <= 0) continue;
        const line = send(id, objc.class("NSBezierPath"), "bezierPath", .{});
        send(void, line, "moveToPoint:", .{side.from});
        send(void, line, "lineToPoint:", .{side.to});
        stroke(line, side.to.x - side.from.x + side.to.y - side.from.y, side.t, false);
    }
}

/// Dashes along `path`, which is about `length` long, as long as Chrome's.
/// Around a closed one a gap follows the last.
fn stroke(path: id, length: f64, thickness: f64, closed: bool) void {
    const dash = thickness * @as(f64, if (thickness >= 3) 2 else 3);
    const count = @max(1, @round((length + @as(f64, if (closed) 0 else dash)) / (2 * dash)));
    const gaps = if (closed) count else count - 1;
    if (gaps > 0 and length > count * dash) {
        const pattern = [2]f64{ dash, (length - count * dash) / gaps };
        send(void, path, "setLineDash:count:phase:", .{ @as(*const [2]f64, &pattern), @as(isize, 2), @as(f64, 0) });
    }
    send(void, path, "setLineWidth:", .{thickness});
    send(void, path, "stroke", .{});
}

// ── Shadows ─────────────────────────────────────────────────────────────────

/// How far the outer shadows reach past the box on any side, or null when it
/// has none.
pub fn shadowReach(box: *const Box) ?f32 {
    var reach: ?f32 = null;
    for (box.shadows) |shadow| {
        if (shadow.inset or shadow.color.a <= 0) continue;
        reach = @max(reach orelse 0, @max(@abs(shadow.x), @abs(shadow.y)) + shadow.blur * 1.5 + shadow.spread + 1);
    }
    return if (reach) |r| @max(1, @ceil(r)) else null;
}

/// The outer shadows of a `w` by `h` box at `at`, in `at`. As in CSS nothing of
/// them is under the box: one that is seen through does not show them.
pub fn drawShadows(view: id, box: *const Box, at: f64, w: f64, h: f64) void {
    const reach = 2 * at + 10;
    const around = roundedPath(at - reach, at - reach, w + 2 * reach, h + 2 * reach, @splat(0));
    cutOut(around, roundedPath(at, at, w, h, box.radius));
    save();
    defer restore();
    send(void, around, "addClip", .{});
    var i = box.shadows.len;
    while (i > 0) {
        i -= 1;
        const shadow = box.shadows[i];
        if (shadow.inset or shadow.color.a <= 0) continue;
        const wide = w + 2 * shadow.spread;
        const high = h + 2 * shadow.spread;
        if (wide <= 0 or high <= 0) continue;
        var radius = box.radius;
        for (&radius) |*r| if (r.* > 0) {
            r.* = @max(0, r.* + shadow.spread);
        };
        const away = if (shadow.blur > 0) w + 2 * reach + wide else 0;
        const shape = roundedPath(at + shadow.x - shadow.spread - away, at + shadow.y - shadow.spread, wide, high, radius);
        drawShadow(view, shape, shadow, away);
    }
}

/// An inner shadow: that of a frame around `inside`, falling into it.
fn drawInset(view: id, shadow: style.Shadow, inside: objc.Rect, radius: [4]f32) void {
    const x = inside.origin.x;
    const y = inside.origin.y;
    const w = inside.size.width;
    const h = inside.size.height;
    if (w <= 0 or h <= 0) return;
    save();
    defer restore();
    send(void, roundedPath(x, y, w, h, radius), "addClip", .{});
    const reach: f64 = @max(@abs(shadow.x), @abs(shadow.y)) + shadow.blur * 2 + @abs(shadow.spread) + 10;
    const away = if (shadow.blur > 0) 2 * w + 4 * reach else 0;
    const frame = roundedPath(x - reach - away, y - reach, w + 2 * reach, h + 2 * reach, @splat(0));
    const open_w = w - 2 * shadow.spread;
    const open_h = h - 2 * shadow.spread;
    if (open_w > 0 and open_h > 0) {
        var inner = radius;
        for (&inner) |*r| r.* = @max(0, r.* - shadow.spread);
        cutOut(frame, roundedPath(x + shadow.x + shadow.spread - away, y + shadow.y + shadow.spread, open_w, open_h, inner));
    }
    drawShadow(view, frame, shadow, away);
}

/// Fills `shape`, or when blurred the shadow it throws `away` to the right of
/// it: the shape itself is out of sight.
fn drawShadow(view: id, shape: id, shadow: style.Shadow, away: f64) void {
    if (shadow.blur <= 0) return fill(shape, shadow.color);
    // AppKit takes a shadow's measures without the scale a view is drawn at.
    const unit = send(objc.Size, view, "convertSize:toView:", .{ objc.Size{ .width = 100, .height = 100 }, @as(?id, null) });
    const scale = @abs(unit.width) / 100;
    const made = send(id, objc.new("NSShadow"), "autorelease", .{});
    send(void, made, "setShadowColor:", .{nsColor(shadow.color)});
    send(void, made, "setShadowBlurRadius:", .{shadow.blur * scale});
    send(void, made, "setShadowOffset:", .{objc.Size{ .width = away * scale, .height = 0 }});
    save();
    defer restore();
    send(void, made, "set", .{});
    fill(shape, .{ .a = 1 });
}

// ── Patterns and gradients ──────────────────────────────────────────────────

/// Fills the box, `w` by `h`. A pattern starts from `inside` its border.
fn drawLayer(layer: *const style.Layer, inside: objc.Rect, w: f64, h: f64) void {
    const middle: objc.Point = .{ .x = inside.origin.x + inside.size.width / 2, .y = inside.origin.y + inside.size.height / 2 };
    switch (layer.*) {
        .none => {},
        .dots => |dots| {
            if (dots.spacing <= 0 or dots.radius <= 0) return;
            const path = send(id, objc.class("NSBezierPath"), "bezierPath", .{});
            const step: f64 = dots.spacing;
            // Past half a tile CSS cuts the dot off at its tile.
            const r: f64 = @min(dots.radius, step / 2);
            var y = firstTile(middle.y, step) + step / 2;
            while (y - r < h) : (y += step) {
                var x = firstTile(middle.x, step) + step / 2;
                while (x - r < w) : (x += step) {
                    send(void, path, "appendBezierPathWithOvalInRect:", .{rectOf(x - r, y - r, 2 * r, 2 * r)});
                }
            }
            fill(path, dots.color);
        },
        .grid => |grid| {
            if (grid.size <= 0 or grid.thickness <= 0) return;
            const path = send(id, objc.class("NSBezierPath"), "bezierPath", .{});
            var x = firstTile(middle.x, grid.size);
            while (x < w) : (x += grid.size) send(void, path, "appendBezierPathWithRect:", .{rectOf(x, 0, grid.thickness, h)});
            var y = firstTile(middle.y, grid.size);
            while (y < h) : (y += grid.size) send(void, path, "appendBezierPathWithRect:", .{rectOf(0, y, w, grid.thickness)});
            fill(path, grid.color);
        },
        .lines => |lines| {
            if (lines.spacing <= 0 or lines.thickness <= 0) return;
            const along = directionOf(lines.angle);
            const half = lengthAlong(along, inside.size) / 2;
            const reach = w + h;
            const path = send(id, objc.class("NSBezierPath"), "bezierPath", .{});
            // It repeats both ways from its start, under the border too.
            var at = -half - @ceil(reach / lines.spacing) * lines.spacing;
            while (at < half + reach) : (at += lines.spacing) {
                const from: objc.Point = .{ .x = middle.x + along.x * at, .y = middle.y + along.y * at };
                const end = at + @min(lines.thickness, lines.spacing);
                const to: objc.Point = .{ .x = middle.x + along.x * end, .y = middle.y + along.y * end };
                send(void, path, "moveToPoint:", .{objc.Point{ .x = from.x - along.y * reach, .y = from.y + along.x * reach }});
                send(void, path, "lineToPoint:", .{objc.Point{ .x = from.x + along.y * reach, .y = from.y - along.x * reach }});
                send(void, path, "lineToPoint:", .{objc.Point{ .x = to.x + along.y * reach, .y = to.y - along.x * reach }});
                send(void, path, "lineToPoint:", .{objc.Point{ .x = to.x - along.y * reach, .y = to.y + along.x * reach }});
                send(void, path, "closePath", .{});
            }
            fill(path, lines.color);
        },
        .gradient => |gradient| drawGradient(gradient, middle, inside.size),
    }
}

/// Where the first tile that shows begins, when one is centred on `middle`.
fn firstTile(middle: f64, size: f64) f64 {
    const start = middle - size / 2;
    return start - @ceil(start / size) * size;
}

/// The direction of a CSS angle: 0 is up, 90 to the right.
fn directionOf(degrees: f64) objc.Point {
    const angle = std.math.degreesToRadians(degrees);
    return .{ .x = @sin(angle), .y = -@cos(angle) };
}

/// How long a gradient that way is in a box, from corner to corner.
fn lengthAlong(along: objc.Point, size: objc.Size) f64 {
    return @abs(along.x) * size.width + @abs(along.y) * size.height;
}

fn drawGradient(gradient: style.Gradient, middle: objc.Point, size: objc.Size) void {
    if (gradient.count == 0 or size.width <= 0 or size.height <= 0) return;
    const colors = send(id, objc.class("NSMutableArray"), "arrayWithCapacity:", .{@as(usize, gradient.count)});
    for (gradient.colors[0..gradient.count]) |color| send(void, colors, "addObject:", .{nsColor(color)});
    if (gradient.count == 1) send(void, colors, "addObject:", .{nsColor(gradient.colors[0])});
    const made = send(?id, send(id, objc.class("NSGradient"), "alloc", .{}), "initWithColors:", .{colors}) orelse return;
    defer objc.release(made);
    const past_both_ends: usize = 1 | 2;
    if (gradient.radial) {
        // Through the corners, and as wide against its height as the box.
        const stretch = send(id, objc.class("NSAffineTransform"), "transform", .{});
        send(void, stretch, "translateXBy:yBy:", .{ middle.x, middle.y });
        send(void, stretch, "scaleXBy:yBy:", .{ size.width / 2, size.height / 2 });
        send(void, stretch, "concat", .{});
        const centre: objc.Point = .{};
        send(void, made, "drawFromCenter:radius:toCenter:radius:options:", .{ centre, @as(f64, 0), centre, @as(f64, @sqrt(2.0)), past_both_ends });
        return;
    }
    const along = switch (gradient.towards) {
        .angle => |degrees| directionOf(degrees),
        // So that the middle colour runs through the other two corners.
        .corner => |right| corner: {
            const length = std.math.hypot(size.width, size.height);
            break :corner objc.Point{ .x = (if (right) size.height else -size.height) / length, .y = -size.width / length };
        },
    };
    const half = lengthAlong(along, size) / 2;
    send(void, made, "drawFromPoint:toPoint:options:", .{
        objc.Point{ .x = middle.x - along.x * half, .y = middle.y - along.y * half },
        objc.Point{ .x = middle.x + along.x * half, .y = middle.y + along.y * half },
        past_both_ends,
    });
}
