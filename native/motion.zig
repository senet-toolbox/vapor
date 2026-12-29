//! What moves: CSS transitions and keyframe animations, computed in numbers.
//! It knows no clock and no views; `now` is in milliseconds.

const std = @import("std");
const Vapor = @import("vapor");
const layout = @import("layout.zig");
const style = @import("style.zig");

const Types = Vapor.Types;
const Animation = Vapor.lib.Animation;
const Easing = Animation.Easing;
const Resolved = style.Resolved;
const Rgba = style.Rgba;

// ── Easing ──────────────────────────────────────────────────────────────────

/// The two middle points of a CSS cubic-bezier.
pub const Curve = struct {
    x1: f32 = 0,
    y1: f32 = 0,
    x2: f32 = 1,
    y2: f32 = 1,

    pub fn of(easing: Easing) Curve {
        // The numbers are in the CSS, or behind its names.
        return parse(easing.toCss()) orelse .{};
    }

    pub fn parse(css: []const u8) ?Curve {
        const named = .{
            .{ "linear", Curve{} },
            .{ "ease", Curve{ .x1 = 0.25, .y1 = 0.1, .x2 = 0.25, .y2 = 1 } },
            .{ "ease-in", Curve{ .x1 = 0.42, .y1 = 0, .x2 = 1, .y2 = 1 } },
            .{ "ease-out", Curve{ .x1 = 0, .y1 = 0, .x2 = 0.58, .y2 = 1 } },
            .{ "ease-in-out", Curve{ .x1 = 0.42, .y1 = 0, .x2 = 0.58, .y2 = 1 } },
        };
        inline for (named) |name| if (std.mem.eql(u8, css, name[0])) return name[1];
        const start = "cubic-bezier(";
        if (!std.mem.startsWith(u8, css, start) or css[css.len - 1] != ')') return null;
        var numbers: [4]f32 = undefined;
        var parts = std.mem.splitScalar(u8, css[start.len .. css.len - 1], ',');
        for (&numbers) |*n| n.* = std.fmt.parseFloat(f32, std.mem.trim(u8, parts.next() orelse return null, " ")) catch return null;
        return .{ .x1 = numbers[0], .y1 = numbers[1], .x2 = numbers[2], .y2 = numbers[3] };
    }

    /// How far the value is when `part` of the time is over.
    pub fn at(self: Curve, part: f32) f32 {
        if (part <= 0) return 0;
        if (part >= 1) return 1;
        if (self.x1 == self.y1 and self.x2 == self.y2) return part;
        // x only grows with t, so halving finds it.
        var low: f32 = 0;
        var high: f32 = 1;
        for (0..20) |_| {
            const t = (low + high) / 2;
            if (point(self.x1, self.x2, t) < part) low = t else high = t;
        }
        return point(self.y1, self.y2, (low + high) / 2);
    }

    fn point(a: f32, b: f32, t: f32) f32 {
        const s = 1 - t;
        return 3 * s * s * t * a + 3 * s * t * t * b + t * t * t;
    }
};

// ── Values between two others ───────────────────────────────────────────────

/// `part` of the way from `a` to `b`, which may be past either; null when CSS
/// has nothing between them, such as between a size and `auto`.
fn mix(comptime T: type, a: T, b: T, part: f32) ?T {
    switch (T) {
        f32 => return a + (b - a) * part,
        ?f32 => return mix(f32, a orelse return null, b orelse return null, part).?,
        Rgba => {
            // By what is seen of them, or colours turn grey on the way to clear.
            const from = std.math.clamp(a.a, 0, 1);
            const to = std.math.clamp(b.a, 0, 1);
            const alpha = std.math.clamp(from + (to - from) * part, 0, 1);
            var out: Rgba = .{ .a = alpha };
            if (alpha == 0) return out;
            inline for (.{ "r", "g", "b" }) |c| {
                const x = @as(f32, @floatFromInt(@field(a, c))) * from;
                const y = @as(f32, @floatFromInt(@field(b, c))) * to;
                @field(out, c) = @intFromFloat(@round(std.math.clamp((x + (y - x) * part) / alpha, 0, 255)));
            }
            return out;
        },
        ?Rgba => return mix(Rgba, a orelse return null, b orelse return null, part).?,
        layout.Length => {
            const x = a.number() orelse return null;
            const y = b.number() orelse return null;
            const value = x + (y - x) * part;
            // 0 is the same in either.
            if (a == .px and b == .px) return .{ .px = value };
            if ((a == .percent or x == 0) and (b == .percent or y == 0)) return .{ .percent = value };
            return null;
        },
        [4]f32 => {
            var out: T = undefined;
            for (&out, a, b) |*o, x, y| o.* = x + (y - x) * part;
            return out;
        },
        layout.Edges => {
            var out: T = undefined;
            inline for (.{ "top", "right", "bottom", "left" }) |side| @field(out, side) = mix(f32, @field(a, side), @field(b, side), part).?;
            return out;
        },
        [4]style.Shadow => {
            var out: T = undefined;
            for (&out, a, b) |*o, x, y| {
                const inset = if (x.color.a > 0 and y.color.a > 0) both: {
                    if (x.inset != y.inset) return null;
                    break :both x.inset;
                } else if (x.color.a > 0) x.inset else y.inset;
                o.* = .{
                    .inset = inset,
                    .x = mix(f32, x.x, y.x, part).?,
                    .y = mix(f32, x.y, y.y, part).?,
                    .blur = @max(0, mix(f32, x.blur, y.blur, part).?),
                    .spread = mix(f32, x.spread, y.spread, part).?,
                    .color = mix(Rgba, x.color, y.color, part).?,
                };
            }
            return out;
        },
        style.Transform => {
            var out = b;
            inline for (.{ "x", "y", "x_share", "y_share", "scale_x", "scale_y", "degrees" }) |name| @field(out, name) = mix(f32, @field(a, name), @field(b, name), part).?;
            return out;
        },
        else => comptime unreachable,
    }
}

// ── Transitions ─────────────────────────────────────────────────────────────

/// What a transition can change here, by the names of `TransitionProperty`.
const Values = struct {
    color: Rgba,
    background_color: Rgba,
    border_color: Rgba,
    border_radius: [4]f32,
    opacity: f32,
    box_shadow: [4]style.Shadow,
    transform: style.Transform,
    fill: ?Rgba,
    stroke: ?Rgba,
    width: layout.Length,
    height: layout.Length,
    min_width: layout.Length,
    max_width: layout.Length,
    min_height: layout.Length,
    max_height: layout.Length,
    padding: layout.Edges,
    margin: layout.Edges,
    gap: f32,
    border_width: layout.Edges,
    top: layout.Length,
    right: layout.Length,
    bottom: layout.Length,
    left: layout.Length,
    font_size: f32,
    line_height: ?f32,
    letter_spacing: f32,

    fn of(from: *const Resolved) Values {
        const l = &from.layout;
        return .{
            .color = from.text.color,
            .background_color = from.box.background orelse .{ .a = 0 },
            .border_color = from.box.border_color,
            .border_radius = from.box.radius,
            .opacity = from.box.opacity,
            .box_shadow = from.box.shadows,
            .transform = from.transform,
            .fill = from.fill,
            .stroke = from.stroke,
            .width = l.width,
            .height = l.height,
            .min_width = l.min_width,
            .max_width = l.max_width,
            .min_height = l.min_height,
            .max_height = l.max_height,
            .padding = l.padding,
            .margin = l.margin,
            .gap = l.gap,
            .border_width = l.border,
            .top = l.top,
            .right = l.right,
            .bottom = l.bottom,
            .left = l.left,
            .font_size = from.text.size,
            .line_height = from.text.line_height,
            .letter_spacing = from.text.letter_spacing,
        };
    }

    fn put(to: *Resolved, comptime channel: Channel, value: @FieldType(Values, @tagName(channel))) void {
        switch (channel) {
            .color => to.text.color = value,
            .background_color => to.box.background = value,
            .border_color => to.box.border_color = value,
            .border_radius => for (&to.box.radius, value) |*r, v| {
                r.* = @max(0, v);
            },
            .opacity => to.box.opacity = std.math.clamp(value, 0, 1),
            .box_shadow => to.box.shadows = value,
            .transform => to.transform = value,
            .fill => to.fill = value,
            .stroke => to.stroke = value,
            .border_width => {
                to.layout.border = notNegative(value);
                to.box.border = to.layout.border;
            },
            .padding => to.layout.padding = notNegative(value),
            .font_size => to.text.size = @max(0, value),
            .line_height => to.text.line_height = value,
            .letter_spacing => to.text.letter_spacing = value,
            .margin, .top, .right, .bottom, .left => @field(to.layout, @tagName(channel)) = value,
            .gap => to.layout.gap = @max(0, value),
            .width, .height, .min_width, .max_width, .min_height, .max_height => @field(to.layout, @tagName(channel)) = switch (value) {
                .px => |v| .{ .px = @max(0, v) },
                .percent => |v| .{ .percent = @max(0, v) },
                else => value,
            },
        }
    }

    fn notNegative(edges: layout.Edges) layout.Edges {
        return .{ .top = @max(0, edges.top), .right = @max(0, edges.right), .bottom = @max(0, edges.bottom), .left = @max(0, edges.left) };
    }
};

pub const Channel = std.meta.FieldEnum(Values);
const channels = std.enums.values(Channel);
pub const Channels = std.EnumSet(Channel);

/// What changes without anything moving or growing.
pub const look: Channels = .initMany(&.{ .color, .background_color, .border_color, .border_radius, .opacity, .box_shadow, .fill, .stroke });

pub const Timing = struct { duration: f32 = 0, delay: f32 = 0, curve: Curve = .{} };

/// How each property changes; at once when null.
pub const Timings = struct {
    of: std.EnumArray(Channel, ?Timing) = .initFill(null),

    pub fn from(transition: Types.PackedTransition) Timings {
        var out: Timings = .{};
        const timing: Timing = .{
            .duration = @floatFromInt(transition.duration),
            .delay = @floatFromInt(transition.delay),
            .curve = .of(transition.timing),
        };
        for (Vapor.lib.packed_transitions.get(transition.properties_ptr) orelse return out) |property| {
            for (property.names()) |name| out.set(name, timing);
        }
        return out;
    }

    /// The others change at once.
    pub fn keepOnly(self: *Timings, kept: Channels) void {
        for (channels) |channel| if (!kept.contains(channel)) self.of.set(channel, null);
    }

    /// A CSS `transition`: "opacity 100ms ease, transform 0.2s".
    pub fn parse(css: []const u8) Timings {
        var out: Timings = .{};
        var from_: usize = 0;
        var depth: usize = 0;
        for (css, 0..) |c, i| switch (c) {
            '(' => depth += 1,
            ')' => depth -|= 1,
            ',' => if (depth == 0) {
                out.parseOne(css[from_..i]);
                from_ = i + 1;
            },
            else => {},
        };
        out.parseOne(css[from_..]);
        return out;
    }

    fn parseOne(self: *Timings, css: []const u8) void {
        var name: []const u8 = "all";
        var timing: Timing = .{ .curve = Curve.parse("ease").? };
        var times: usize = 0;
        var rest = std.mem.trim(u8, css, " \n\t;");
        while (rest.len > 0) {
            const end = if (std.mem.startsWith(u8, rest, "cubic-bezier("))
                (std.mem.indexOfScalar(u8, rest, ')') orelse return) + 1
            else
                std.mem.indexOfScalar(u8, rest, ' ') orelse rest.len;
            const word = rest[0..end];
            rest = std.mem.trimStart(u8, rest[end..], " \n\t");
            if (Curve.parse(word)) |curve| {
                timing.curve = curve;
            } else if (milliseconds(word)) |ms| {
                if (times == 0) timing.duration = ms else timing.delay = ms;
                times += 1;
            } else name = word;
        }
        self.set(name, timing);
    }

    fn milliseconds(word: []const u8) ?f32 {
        const factor: f32, const digits = if (std.mem.cutSuffix(u8, word, "ms")) |d| .{ 1, d } else if (std.mem.cutSuffix(u8, word, "s")) |d| .{ 1000, d } else return null;
        const value = std.fmt.parseFloat(f32, digits) catch return null;
        return if (std.math.isFinite(value)) value * factor else null;
    }

    fn set(self: *Timings, css_name: []const u8, timing: Timing) void {
        const wanted: ?Timing = if (timing.duration + timing.delay > 0) timing else null;
        inline for (channels) |channel| {
            const is_part = std.mem.eql(u8, css_name, "border") and (channel == .border_color or channel == .border_width) or
                std.mem.eql(u8, css_name, "background") and channel == .background_color;
            if (is_part or std.mem.eql(u8, css_name, "all") or sameName(css_name, @tagName(channel))) self.of.set(channel, wanted);
        }
    }

    fn sameName(css_name: []const u8, tag: []const u8) bool {
        if (css_name.len != tag.len) return false;
        for (css_name, tag) |a, b| if (a != b and !(a == '-' and b == '_')) return false;
        return true;
    }
};

/// The transitions of one element.
pub const Transitions = struct {
    from: Values,
    to: Values,
    /// Where a transition that is turned around came from. Back takes as long
    /// as it took so far, not the whole duration.
    origin: Values,
    running: Channels = .empty,
    timing: std.EnumArray(Channel, Timing) = .initFill(.{}),
    started: std.EnumArray(Channel, f64) = .initFill(0),
    share: std.EnumArray(Channel, f32) = .initFill(1),

    /// The element looks like `now` and nothing moves.
    pub fn init(now: *const Resolved) Transitions {
        const values: Values = .of(now);
        return .{ .from = values, .to = values, .origin = values };
    }

    /// The element is to look like `goal`: starts what changes over time, by
    /// `timings`, and the rest is there at once.
    pub fn aim(self: *Transitions, goal: *const Resolved, timings: *const Timings, now: f64) void {
        const goals: Values = .of(goal);
        inline for (channels) |channel| {
            const name = @tagName(channel);
            const to = @field(goals, name);
            if (!std.meta.eql(to, @field(self.to, name))) {
                const running = self.running.contains(channel);
                const current = if (running) self.value(channel, now) else @field(self.to, name);
                const T = @TypeOf(to);
                const wanted = timings.of.get(channel);
                if (wanted == null or mix(T, current, to, 0.5) == null) {
                    self.running.remove(channel);
                } else {
                    var timing = wanted.?;
                    if (running and std.meta.eql(to, @field(self.origin, name))) {
                        const share = self.share.get(channel);
                        const done = std.math.clamp(@abs(self.progress(channel, now)) * share + 1 - share, 0, 1);
                        self.share.set(channel, done);
                        timing.duration *= done;
                        @field(self.origin, name) = @field(self.to, name);
                    } else {
                        self.share.set(channel, 1);
                        @field(self.origin, name) = current;
                    }
                    self.timing.set(channel, timing);
                    self.started.set(channel, now);
                    self.running.insert(channel);
                    @field(self.from, name) = current;
                }
                @field(self.to, name) = to;
            }
        }
    }

    /// Puts in `out`, which has the goal, what is seen now. Returns what still
    /// moves.
    pub fn apply(self: *Transitions, out: *Resolved, now: f64) Channels {
        inline for (channels) |channel| {
            if (self.running.contains(channel)) {
                if (now - self.started.get(channel) >= self.timing.get(channel).delay + self.timing.get(channel).duration) {
                    self.running.remove(channel);
                } else Values.put(out, channel, self.value(channel, now));
            }
        }
        return self.running;
    }

    fn progress(self: *const Transitions, channel: Channel, now: f64) f32 {
        const timing = self.timing.get(channel);
        const past: f32 = @floatCast(now - self.started.get(channel) - timing.delay);
        if (past <= 0) return 0;
        return if (past >= timing.duration) 1 else timing.curve.at(past / timing.duration);
    }

    fn value(self: *const Transitions, comptime channel: Channel, now: f64) @FieldType(Values, @tagName(channel)) {
        const name = @tagName(channel);
        return mix(@FieldType(Values, name), @field(self.from, name), @field(self.to, name), self.progress(channel, now)) orelse @field(self.to, name);
    }
};

// ── Keyframe animations ─────────────────────────────────────────────────────

pub const Played = struct {
    /// It goes on, so the next frame differs.
    moving: bool,
    /// What it changes.
    changes: Channels = .empty,
    /// The first property that is not shown.
    unsupported: ?Animation.AnimationType = null,
};

/// Puts in `out`, which has the element's own style, what `animation` shows
/// `elapsed` milliseconds after it was given to the element.
pub fn play(animation: *const Animation, elapsed: f64, viewport: style.Viewport, out: *Resolved) Played {
    const duration: f64 = @floatFromInt(animation.duration_ms);
    const past = elapsed - @as(f64, @floatFromInt(animation.delay_ms));
    const holds_start = animation.fill_mode == .backwards or animation.fill_mode == .both;
    const holds_end = animation.fill_mode == .forwards or animation.fill_mode == .both;
    if (past < 0) {
        var played: Played = if (holds_start) showAt(animation, turned(animation.direction, 0, 0), viewport, out) else .{ .moving = true };
        played.moving = true;
        return played;
    }
    const count: ?f64 = if (animation.iteration_count) |n| @floatFromInt(n) else null;
    const over = duration == 0 or if (count) |n| past >= n * duration else false;
    if (over) {
        if (!holds_end or count == 0) return .{ .moving = false };
        const final = (animation.iteration_count orelse 1) - 1;
        var played = showAt(animation, turned(animation.direction, final, 1), viewport, out);
        played.moving = false;
        return played;
    }
    const round = @floor(past / duration);
    return showAt(animation, turned(animation.direction, @intFromFloat(@mod(round, 2)), @floatCast(past / duration - round)), viewport, out);
}

/// Takes back from `out` what moved the element, which has the style `own`. An
/// animation that does nothing else is over.
pub fn withoutMovement(played: *Played, own: Resolved, out: *Resolved) void {
    out.layout = own.layout;
    out.box.border = own.box.border;
    out.transform = own.transform;
    const moved = played.changes.differenceWith(look).count() > 0;
    played.changes.setIntersection(look);
    if (moved and played.changes.count() == 0) played.moving = false;
}

fn turned(direction: Animation.Direction, round: u32, part: f32) f32 {
    const back = switch (direction) {
        .normal => false,
        .reverse => true,
        .alternate => round % 2 == 1,
        .alternateReverse => round % 2 == 0,
    };
    return if (back) 1 - part else part;
}

const Stop = struct { at: f32, props: [8]?Animation.PropValue };

fn showAt(animation: *const Animation, part: f32, viewport: style.Viewport, out: *Resolved) Played {
    var stops_buffer: [12]Stop = undefined;
    const stops = stopsOf(animation, &stops_buffer);
    var played: Played = .{ .moving = true };
    const curve: Curve = .of(animation.easing_fn);
    const base = out.*;

    var seen: std.EnumSet(Animation.AnimationType) = .empty;
    var transforms = false;
    for (stops) |stop| for (stop.props) |maybe| if (maybe) |prop| {
        if (prop.type.isTransform()) transforms = true else seen.insert(prop.type);
        if (played.unsupported == null and !isShown(prop.type)) played.unsupported = prop.type;
    };

    if (transforms) {
        // All of an element's transforms are one property.
        const Of = struct {
            fn find(stop: Stop, own: *const Resolved) ?style.Transform {
                var made: style.Transform = .{ .origin = own.transform.origin };
                var any = false;
                for (stop.props) |maybe| if (maybe) |prop| if (prop.type.isTransform()) {
                    any = true;
                    step(&made, prop);
                };
                return if (any) made else null;
            }
        };
        const between = around(style.Transform, stops, part, Of.find, &base, base.transform, curve);
        out.transform = mix(style.Transform, between.from, between.to, between.part).?;
        played.changes.insert(.transform);
    }

    inline for (.{ .opacity, .width, .height, .top, .right, .bottom, .left, .backgroundColor }) |kind| {
        const property: Animation.AnimationType = kind;
        const channel: Channel = if (property == .backgroundColor) .background_color else @field(Channel, @tagName(property));
        if (seen.contains(property)) {
            const T = @FieldType(Values, @tagName(channel));
            const own = @field(Values.of(&base), @tagName(channel));
            const Of = struct {
                var window: style.Viewport = undefined;
                fn find(stop: Stop, _: *const Resolved) ?T {
                    const prop = last(stop, property) orelse return null;
                    return switch (T) {
                        f32 => if (prop.value == .number) prop.value.number else null,
                        Rgba => if (prop.value == .color) colorOf(prop.value.color) else null,
                        layout.Length => lengthOf(prop, window),
                        else => comptime unreachable,
                    };
                }
            };
            Of.window = viewport;
            const between = around(T, stops, part, Of.find, &base, own, curve);
            // Halfway, as CSS does with what has nothing between.
            Values.put(out, channel, mix(T, between.from, between.to, between.part) orelse if (between.part < 0.5) between.from else between.to);
            played.changes.insert(channel);
        }
    }

    const edges = .{
        .{ .paddingTop, .padding, "top" },         .{ .paddingRight, .padding, "right" }, .{ .paddingBottom, .padding, "bottom" },
        .{ .paddingLeft, .padding, "left" },       .{ .marginTop, .margin, "top" },       .{ .marginRight, .margin, "right" },
        .{ .marginBottom, .margin, "bottom" },     .{ .marginLeft, .margin, "left" },     .{ .borderWidth, .border_width, "top" },
        .{ .borderRadius, .border_radius, "top" },
    };
    inline for (edges) |edge| {
        const property: Animation.AnimationType = edge[0];
        const channel: Channel = edge[1];
        if (seen.contains(property)) {
            var values = @field(Values.of(out), @tagName(channel));
            const own = if (channel == .border_radius) values[0] else @field(values, edge[2]);
            const Of = struct {
                var window: style.Viewport = undefined;
                fn find(stop: Stop, _: *const Resolved) ?f32 {
                    const length = lengthOf(last(stop, property) orelse return null, window) orelse return null;
                    return if (length == .px) length.px else null;
                }
            };
            Of.window = viewport;
            const between = around(f32, stops, part, Of.find, &base, own, curve);
            const value = mix(f32, between.from, between.to, between.part).?;
            if (channel == .border_radius) {
                values = @splat(value);
            } else if (channel == .border_width) {
                values = .{ .top = value, .right = value, .bottom = value, .left = value };
            } else @field(values, edge[2]) = value;
            Values.put(out, channel, values);
            played.changes.insert(channel);
        }
    }
    return played;
}

fn isShown(property: Animation.AnimationType) bool {
    return switch (property) {
        .rotateX, .rotateY, .skewX, .skewY => false,
        .blur, .brightness, .saturate, .textShadow, .strokeDashoffset => false,
        else => true,
    };
}

/// The keyframes, from the first to the last.
fn stopsOf(animation: *const Animation, buffer: *[12]Stop) []const Stop {
    var len: usize = 0;
    if (animation.frame_count > 0) {
        for (animation.frames) |maybe| if (maybe) |frame| {
            buffer[len] = .{ .at = frame.percent / 100, .props = frame.props };
            len += 1;
        };
        std.sort.insertion(Stop, buffer[0..len], {}, struct {
            fn before(_: void, a: Stop, b: Stop) bool {
                return a.at < b.at;
            }
        }.before);
    } else {
        buffer[0] = .{ .at = 0, .props = @splat(null) };
        buffer[1] = .{ .at = 1, .props = @splat(null) };
        len = 2;
        for (animation.properties, 0..) |maybe, i| if (maybe) |property| {
            buffer[0].props[i] = .initUnit(property.prop_type, property.from_value, property.unit);
            buffer[1].props[i] = .initUnit(property.prop_type, property.to_value, property.unit);
        };
    }
    return buffer[0..len];
}

/// The last `property` of the keyframe, which wins.
fn last(stop: Stop, property: Animation.AnimationType) ?Animation.PropValue {
    var i = stop.props.len;
    while (i > 0) {
        i -= 1;
        if (stop.props[i]) |prop| if (prop.type == property) return prop;
    }
    return null;
}

fn Between(comptime T: type) type {
    return struct { from: T, to: T, part: f32 };
}

/// The keyframes with the property around `part` of the way. Before the first
/// one and after the last one is the element's `own`.
fn around(comptime T: type, stops: []const Stop, part: f32, find: *const fn (Stop, *const Resolved) ?T, base: *const Resolved, own: T, curve: Curve) Between(T) {
    var from: T = own;
    var from_at: f32 = 0;
    for (stops) |stop| {
        const value = find(stop, base) orelse continue;
        if (stop.at > part) return .{ .from = from, .to = value, .part = curve.at((part - from_at) / (stop.at - from_at)) };
        from = value;
        from_at = stop.at;
    }
    if (from_at >= 1) return .{ .from = from, .to = from, .part = 0 };
    return .{ .from = from, .to = own, .part = curve.at((part - from_at) / (1 - from_at)) };
}

/// One function of a CSS `transform`, within those before it.
fn step(transform: *style.Transform, prop: Animation.PropValue) void {
    if (prop.value != .number or !std.math.isFinite(prop.value.number)) return;
    const value = prop.value.number;
    switch (prop.type) {
        .translateX => if (prop.unit == .percent) {
            transform.x_share += transform.scale_x * value / 100;
        } else {
            transform.x += transform.scale_x * value;
        },
        .translateY => if (prop.unit == .percent) {
            transform.y_share += transform.scale_y * value / 100;
        } else {
            transform.y += transform.scale_y * value;
        },
        .scale => {
            transform.scale_x *= value;
            transform.scale_y *= value;
        },
        .rotate, .rotateZ => transform.degrees += value,
        .scaleX => transform.scale_x *= value,
        .scaleY => transform.scale_y *= value,
        else => {},
    }
}

fn lengthOf(prop: Animation.PropValue, viewport: style.Viewport) ?layout.Length {
    if (prop.value != .number or !std.math.isFinite(prop.value.number)) return null;
    const value = prop.value.number;
    return switch (prop.unit) {
        .px => .{ .px = value },
        .percent => .{ .percent = value },
        .em, .rem => .{ .px = value * 16 },
        .vw => .{ .px = viewport.w * value / 100 },
        .vh => .{ .px = viewport.h * value / 100 },
        .deg, .none => if (value == 0) .{ .px = 0 } else null,
    };
}

fn colorOf(color: Types.Color) ?Rgba {
    return Vapor.lib.Native.resolveColor(switch (color) {
        .Literal => |c| .{ .has_color = true, .color = c },
        .Thematic => |token| .{ .has_token = true, .token = token },
    });
}

// ── Tests ───────────────────────────────────────────────────────────────────

const expect = std.testing.expect;
const near = std.testing.expectApproxEqAbs;

fn plain() Resolved {
    return .{ .kind = .box, .layout = .{}, .box = .{}, .text = .{} };
}

test "easing follows the CSS curves" {
    try near(@as(f32, 0.5), Curve.of(.linear).at(0.5), 0.001);
    try near(@as(f32, 0.8024), Curve.of(.ease).at(0.5), 0.001);
    try near(@as(f32, 0.5), Curve.of(.easeInOut).at(0.5), 0.001);
    try near(@as(f32, 0.3154), Curve.of(.easeIn).at(0.5), 0.001);
    // One that goes past its end.
    try expect(Curve.of(.easeOutBack).at(0.7) > 1);
    try std.testing.expectEqual(1, Curve.of(.easeOutBack).at(1));
}

test "a transition goes over the time it has, and only what it names" {
    var a = plain();
    a.box.background = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
    a.layout.width = .{ .px = 100 };
    var b = a;
    b.box.background = .{ .r = 200, .g = 100, .b = 0, .a = 1 };
    b.layout.width = .{ .px = 200 };
    var timings: Timings = .{};
    timings.set("background-color", .{ .duration = 100 });

    var moves: Transitions = .init(&a);
    moves.aim(&b, &timings, 1000);
    var seen = b;
    try expect(moves.apply(&seen, 1050).contains(.background_color));
    try std.testing.expectEqual(Rgba{ .r = 100, .g = 50, .b = 0, .a = 1 }, seen.box.background.?);
    try std.testing.expectEqual(200, seen.layout.width.px);
    seen = b;
    try expect(moves.apply(&seen, 1100).eql(.empty));
    try std.testing.expectEqual(b, seen);
}

test "turning around takes as long as it took so far" {
    var a = plain();
    a.box.opacity = 0;
    var b = a;
    b.box.opacity = 1;
    var timings: Timings = .{};
    timings.set("opacity", .{ .duration = 100 });
    var moves: Transitions = .init(&a);
    moves.aim(&b, &timings, 0);
    moves.aim(&a, &timings, 25);
    var seen = a;
    try expect(moves.apply(&seen, 37.5).contains(.opacity));
    try near(@as(f32, 0.125), seen.box.opacity, 0.001);
    seen = a;
    try expect(!moves.apply(&seen, 51).contains(.opacity));
    // The same goal again starts nothing.
    moves.aim(&a, &timings, 60);
    try expect(!moves.apply(&seen, 61).contains(.opacity));
}

test "nothing lies between a size and none, but between 0 and a share it does" {
    try std.testing.expectEqual(null, mix(layout.Length, .auto, .{ .px = 10 }, 0.5));
    try std.testing.expectEqual(null, mix(layout.Length, .{ .percent = 10 }, .{ .px = 10 }, 0.5));
    try std.testing.expectEqual(layout.Length{ .percent = 50 }, mix(layout.Length, .{ .px = 0 }, .{ .percent = 100 }, 0.5).?);
    // To clear without turning black.
    try std.testing.expectEqual(Rgba{ .r = 255, .g = 100, .b = 0, .a = 0.5 }, mix(Rgba, .{ .r = 255, .g = 100, .b = 0, .a = 1 }, .{ .a = 0 }, 0.5).?);
}

test "a transition written as CSS" {
    const timings: Timings = .parse("opacity 0.2s cubic-bezier(0.1, 0.2, 0.3, 0.4) 50ms, transform 100ms ease-out");
    const opacity = timings.of.get(.opacity).?;
    try near(@as(f32, 200), opacity.duration, 0.01);
    try near(@as(f32, 50), opacity.delay, 0.01);
    try std.testing.expectEqual(0.3, opacity.curve.x2);
    try std.testing.expectEqual(100, timings.of.get(.transform).?.duration);
    try std.testing.expectEqual(null, timings.of.get(.width));
    const none: Timings = .parse("none");
    try std.testing.expectEqual(null, none.of.get(.opacity));
}

test "keyframes" {
    const window: style.Viewport = .{ .w = 1000, .h = 500 };
    const own = plain();
    const enter = Animation.init("enter").prop(.opacity, 0, 1).prop(.scale, 0.5, 1).propUnit(.right, -100, 0, .px).duration(100);
    var seen = own;
    var played = play(&enter, 50, window, &seen);
    try expect(played.moving and played.changes.contains(.right));
    try near(@as(f32, 0.5), seen.box.opacity, 0.001);
    try near(@as(f32, 0.75), seen.transform.scale_x, 0.001);
    try near(@as(f32, -50), seen.layout.right.px, 0.001);
    seen = own;
    played = play(&enter, 100, window, &seen);
    try expect(!played.moving);
    try std.testing.expectEqual(own, seen);

    // Keyframes that leave out a property, and one that repeats.
    const pulse = Animation.init("pulse").at(50).set(.opacity, 0).duration(100).infinite();
    seen = own;
    try expect(play(&pulse, 1025, window, &seen).moving);
    try near(@as(f32, 0.5), seen.box.opacity, 0.001);
    const kept = Animation.init("kept").prop(.translateX, 0, 40).duration(100).fill(.forwards);
    seen = own;
    try expect(!play(&kept, 500, window, &seen).moving);
    try near(@as(f32, 40), seen.transform.x, 0.001);
    const back = Animation.init("back").prop(.opacity, 0, 1).duration(100).dir(.alternate).iterations(2);
    seen = own;
    try expect(play(&back, 175, window, &seen).moving);
    try near(@as(f32, 0.25), seen.box.opacity, 0.001);
    const spin = Animation.init("spin").prop(.rotate, 0, 360).duration(100);
    seen = own;
    try std.testing.expectEqual(null, play(&spin, 25, window, &seen).unsupported);
    try near(@as(f32, 90), seen.transform.degrees, 0.01);
    const lean = Animation.init("lean").prop(.rotateX, 0, 360);
    try std.testing.expectEqual(.rotateX, play(&lean, 5, window, &seen).unsupported.?);
}
