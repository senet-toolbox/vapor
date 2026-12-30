//! Prepares SVG markup for a renderer that knows nothing of the page it is in:
//! puts in the colours it would inherit and the theme's CSS variables, and
//! finds the size it asks for. Drawing is the platform's.

const std = @import("std");

pub const Color = struct { r: u8 = 0, g: u8 = 0, b: u8 = 0, a: f32 = 1 };

/// What the page says about the drawing.
pub const Look = struct {
    /// `currentColor`.
    color: Color = .{},
    fill: ?Color = null,
    stroke: ?Color = null,
    /// The family its texts inherit.
    font: ?[]const u8 = null,
    /// `fill` and `stroke` are set on the `<svg>` itself, so win from its
    /// attributes. Otherwise it inherits them, and its attributes win.
    on_root: bool = false,
};

pub const Drawing = struct {
    markup: []const u8,
    /// In pixels, if its attributes say.
    width: ?f32 = null,
    height: ?f32 = null,
    /// It scales to the size it is given. Without one it is drawn as it is.
    view_box: ?struct { w: f32, h: f32 } = null,
    /// Fills its box without keeping its proportions.
    stretches: bool = false,

    /// Of its width.
    fn proportion(self: Drawing) ?f32 {
        if (self.view_box) |box| return box.h / box.w;
        const w = self.width orelse return null;
        const h = self.height orelse return null;
        return if (w > 0) h / w else null;
    }

    /// Has proportions, but no size of its own.
    pub fn fills(self: Drawing) bool {
        return self.view_box != null and self.width == null and self.height == null;
    }

    pub const Size = struct { w: f32, h: f32 };

    /// How large it is when the page gives it `width`, `height` or neither,
    /// and has `room` for it.
    pub fn size(self: Drawing, width: ?f32, height: ?f32, room: ?f32) Size {
        const ratio = self.proportion();
        const h = height orelse if (width == null) self.height else null;
        const w = width orelse
            (if (height == null) self.width else null) orelse
            (if (h) |known| (if (ratio) |r| known / r else null) else null) orelse
            room orelse 300;
        return .{ .w = w, .h = h orelse (if (ratio) |r| w * r else 150) };
    }
};

/// Finds the value of a CSS variable, without the `--` of its name.
pub const Variables = struct {
    context: *const anyopaque = undefined,
    find: *const fn (context: *const anyopaque, name: []const u8) ?[]const u8,
};

/// Null when there is no `<svg>` in `source`.
pub fn prepare(arena: std.mem.Allocator, source: []const u8, look: Look, variables: Variables) !?Drawing {
    const text = try fixTexts(arena, try fixAlphas(arena, try expandVariables(arena, source, variables)));
    const start = findRoot(text) orelse return null;
    var rest = text[start + "<svg".len ..];

    var out: Drawing = .{ .markup = "" };
    var kept: std.ArrayList(u8) = .empty;
    var has: struct { xmlns: bool = false, color: bool = false, fill: bool = false, stroke: bool = false, font: bool = false } = .{};
    var size: std.ArrayList(u8) = .empty;
    while (nextAttribute(&rest)) |attribute| {
        const name = attribute.name;
        const value = attribute.value;
        if (is(name, "width")) {
            out.width = pixels(value);
        } else if (is(name, "height")) {
            out.height = pixels(value);
        } else if (is(name, "viewBox")) {
            var numbers = std.mem.tokenizeAny(u8, value, ", \t\r\n");
            var box: [4]f32 = undefined;
            const complete = for (&box) |*number| {
                number.* = std.fmt.parseFloat(f32, numbers.next() orelse break false) catch break false;
            } else true;
            if (complete and box[2] > 0 and box[3] > 0) out.view_box = .{ .w = box[2], .h = box[3] };
        } else if (is(name, "preserveAspectRatio")) {
            out.stretches = std.mem.startsWith(u8, std.mem.trimStart(u8, value, " "), "none");
        } else if (is(name, "xmlns")) {
            has.xmlns = true;
        } else if (is(name, "font-family")) {
            has.font = true;
        } else if (is(name, "color")) {
            has.color = true;
        } else if (is(name, "fill")) {
            if (look.on_root and look.fill != null) continue;
            has.fill = true;
        } else if (is(name, "stroke")) {
            if (look.on_root and look.stroke != null) continue;
            has.stroke = true;
        }
        // The view box is its size here; the page's size is `Drawing.size`.
        const into = if (is(name, "width") or is(name, "height")) &size else &kept;
        try into.appendSlice(arena, " ");
        try into.appendSlice(arena, attribute.source);
    }
    if (out.view_box == null) try kept.appendSlice(arena, size.items);
    if (!has.xmlns) try kept.appendSlice(arena, " xmlns=\"http://www.w3.org/2000/svg\"");
    if (!has.color) try appendColor(arena, &kept, "color", look.color);
    if (!has.fill) if (look.fill) |color| try appendColor(arena, &kept, "fill", color);
    if (!has.stroke) if (look.stroke) |color| try appendColor(arena, &kept, "stroke", color);
    if (!has.font) if (look.font) |family| {
        if (std.mem.indexOfAny(u8, family, "\"<&") == null) try kept.print(arena, " font-family=\"{s}\"", .{family});
    };

    out.markup = try std.mem.concat(arena, u8, &.{ text[0..start], "<svg", kept.items, rest });
    return out;
}

fn is(name: []const u8, wanted: []const u8) bool {
    return std.mem.eql(u8, name, wanted);
}

fn findRoot(text: []const u8) ?usize {
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, "<svg")) |found| : (at = found + 1) {
        const after = found + "<svg".len;
        if (after < text.len and (std.ascii.isWhitespace(text[after]) or text[after] == '>' or text[after] == '/')) return found;
    }
    return null;
}

const Attribute = struct { name: []const u8, value: []const u8, source: []const u8 };

/// Takes the next attribute off `rest`. At the end of the tag, `rest` starts
/// with its `>` or `/>`.
fn nextAttribute(rest: *[]const u8) ?Attribute {
    const text = std.mem.trimStart(u8, rest.*, &std.ascii.whitespace);
    rest.* = text;
    const equals = std.mem.indexOfAny(u8, text, "=>/") orelse return null;
    if (text[equals] != '=') return null;
    const quoted = std.mem.trimStart(u8, text[equals + 1 ..], &std.ascii.whitespace);
    if (quoted.len == 0 or (quoted[0] != '"' and quoted[0] != '\'')) return null;
    const end = std.mem.indexOfScalarPos(u8, quoted, 1, quoted[0]) orelse return null;
    const used = text.len - quoted.len + end + 1;
    rest.* = text[used..];
    return .{
        .name = std.mem.trim(u8, text[0..equals], &std.ascii.whitespace),
        .value = quoted[1..end],
        .source = text[0..used],
    };
}

/// A length in pixels; null for a percentage or another unit.
fn pixels(value: []const u8) ?f32 {
    const text = std.mem.trim(u8, value, &std.ascii.whitespace);
    const number = if (std.mem.endsWith(u8, text, "px")) text[0 .. text.len - 2] else text;
    return std.fmt.parseFloat(f32, number) catch null;
}

fn appendColor(arena: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8, color: Color) !void {
    try out.print(arena, " {s}=\"rgba({d},{d},{d},{d:.3})\"", .{ name, color.r, color.g, color.b, std.math.clamp(color.a, 0, 1) });
}

/// Replaces each `var(--name)`, or `var(--name, instead)`, by its value.
fn expandVariables(arena: std.mem.Allocator, source: []const u8, variables: Variables) ![]const u8 {
    if (std.mem.indexOf(u8, source, "var(") == null) return source;
    var out: std.ArrayList(u8) = .empty;
    var rest = source;
    while (std.mem.indexOf(u8, rest, "var(")) |at| {
        const inside = rest[at + "var(".len ..];
        const end = closing(inside) orelse break;
        const comma = std.mem.indexOfScalar(u8, inside[0..end], ',');
        const name = std.mem.trim(u8, inside[0 .. comma orelse end], &std.ascii.whitespace);
        const instead = if (comma) |c| std.mem.trim(u8, inside[c + 1 .. end], &std.ascii.whitespace) else "";
        try out.appendSlice(arena, rest[0..at]);
        rest = inside[end + 1 ..];

        const value = (if (std.mem.startsWith(u8, name, "--")) variables.find(variables.context, name[2..]) else null) orelse
            try expandVariables(arena, instead, variables);
        try out.appendSlice(arena, value);
    }
    try out.appendSlice(arena, rest);
    return out.items;
}

/// macOS reads the 1 of `rgba(0, 0, 0, 1)` as 1 of 255, and 1.0 as CSS does.
fn fixAlphas(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var rest = source;
    while (std.mem.indexOf(u8, rest, "rgba(")) |at| {
        const end = std.mem.indexOfScalarPos(u8, rest, at, ')') orelse break;
        const comma = std.mem.lastIndexOfScalar(u8, rest[at..end], ',');
        const alpha = if (comma) |c| std.mem.trim(u8, rest[at + c + 1 .. end], &std.ascii.whitespace) else "";
        // The third number of `rgba(0, 0, 1)` is not one.
        const is_alpha = std.mem.count(u8, rest[at..end], ",") == 3;
        try out.appendSlice(arena, rest[0..end]);
        if (is_alpha and std.mem.eql(u8, alpha, "1")) try out.appendSlice(arena, ".0");
        rest = rest[end..];
    }
    if (out.items.len == 0) return source;
    try out.appendSlice(arena, rest);
    return out.items;
}

/// AppKit draws a text's `fill` but neither its `fill-opacity` nor its
/// `dominant-baseline`: puts the first in the colour, when one style rule has
/// both, and moves the text down for the second, as it ignores `dy` too.
fn fixTexts(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var rest = source;
    while (std.mem.indexOfScalar(u8, rest, '{')) |open| {
        const end = std.mem.indexOfScalarPos(u8, rest, open, '}') orelse break;
        try out.appendSlice(arena, rest[0 .. open + 1]);
        try appendRule(arena, &out, rest[open + 1 .. end]);
        rest = rest[end..];
    }
    try out.appendSlice(arena, rest);

    return placeBaselines(arena, out.items);
}

/// Moves each text with a `dominant-baseline` down by what that asks for.
fn placeBaselines(arena: std.mem.Allocator, source: []const u8) ![]const u8 {
    const tag = "<text";
    var out: std.ArrayList(u8) = .empty;
    var rest = source;
    while (std.mem.indexOf(u8, rest, tag)) |at| {
        try out.appendSlice(arena, rest[0 .. at + tag.len]);
        rest = rest[at + tag.len ..];

        var kept: std.ArrayList(u8) = .empty;
        var transform: []const u8 = "";
        var class: []const u8 = "";
        var font_size: ?f32 = null;
        var share: f32 = 0;
        var after = rest;
        while (nextAttribute(&after)) |attribute| {
            if (is(attribute.name, "transform")) {
                transform = attribute.value;
                continue;
            }
            // By half the height of a small letter, or of a large one.
            if (is(attribute.name, "dominant-baseline")) {
                share = if (is(attribute.value, "middle")) 0.25 else if (is(attribute.value, "central")) 0.35 else if (is(attribute.value, "hanging")) 0.7 else 0;
            }
            if (is(attribute.name, "class")) class = attribute.value;
            if (is(attribute.name, "font-size")) font_size = pixels(attribute.value);
            try kept.append(arena, ' ');
            try kept.appendSlice(arena, attribute.source);
        }
        if (share == 0) continue;
        // A rule wins from an attribute.
        const size = classSize(source, class) orelse font_size orelse 16;
        try out.print(arena, "{s} transform=\"{s}{s}translate(0 {d:.2})\"", .{ kept.items, transform, if (transform.len > 0) " " else "", size * share });
        rest = after;
    }
    try out.appendSlice(arena, rest);
    return out.items;
}

/// The font size a style rule gives `class`.
fn classSize(source: []const u8, class: []const u8) ?f32 {
    if (class.len == 0) return null;
    var found: ?f32 = null;
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, source, at, class)) |start| {
        at = start + class.len;
        if (start == 0 or source[start - 1] != '.') continue;
        const rest = std.mem.trimStart(u8, source[at..], &std.ascii.whitespace);
        if (rest.len == 0 or rest[0] != '{') continue;
        const rule = rest[1 .. std.mem.indexOfScalar(u8, rest, '}') orelse return found];
        if (declaration(rule, "font-size")) |size| found = pixels(size.value) orelse found;
    }
    return found;
}

fn appendRule(arena: std.mem.Allocator, out: *std.ArrayList(u8), rule: []const u8) !void {
    const opacity = declaration(rule, "fill-opacity") orelse return out.appendSlice(arena, rule);
    const fill = declaration(rule, "fill") orelse return out.appendSlice(arena, rule);
    const share = std.fmt.parseFloat(f32, opacity.value) catch return out.appendSlice(arena, rule);
    const color = rgb(fill.value) orelse return out.appendSlice(arena, rule);
    var parts = std.mem.splitScalar(u8, rule, ';');
    while (parts.next()) |part| {
        if (part.ptr == opacity.source.ptr) continue;
        if (part.ptr == fill.source.ptr) {
            try out.print(arena, " fill: rgba({d},{d},{d},{d:.3})", .{ color.r, color.g, color.b, std.math.clamp(color.a * share, 0, 1) });
        } else try out.appendSlice(arena, part);
        if (parts.peek() != null) try out.append(arena, ';');
    }
}

const Declaration = struct { value: []const u8, source: []const u8 };

fn declaration(rule: []const u8, name: []const u8) ?Declaration {
    var parts = std.mem.splitScalar(u8, rule, ';');
    while (parts.next()) |part| {
        const colon = std.mem.indexOfScalar(u8, part, ':') orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, part[0..colon], &std.ascii.whitespace), name)) continue;
        return .{ .value = std.mem.trim(u8, part[colon + 1 ..], &std.ascii.whitespace), .source = part };
    }
    return null;
}

/// `rgb(1, 2, 3)`, `rgba(1, 2, 3, 0.4)`, also without commas, or `#rrggbb`.
fn rgb(value: []const u8) ?Color {
    if (value.len == 7 and value[0] == '#') {
        const all = std.fmt.parseInt(u24, value[1..], 16) catch return null;
        return .{ .r = @intCast(all >> 16), .g = @intCast(all >> 8 & 0xff), .b = @intCast(all & 0xff) };
    }
    if (!std.mem.startsWith(u8, value, "rgb") or !std.mem.endsWith(u8, value, ")")) return null;
    const open = std.mem.indexOfScalar(u8, value, '(') orelse return null;
    var parts = std.mem.tokenizeAny(u8, value[open + 1 .. value.len - 1], ", /");
    var out: Color = .{};
    inline for (.{ "r", "g", "b" }) |part| {
        @field(out, part) = std.fmt.parseInt(u8, parts.next() orelse return null, 10) catch return null;
    }
    if (parts.next()) |alpha| out.a = std.fmt.parseFloat(f32, alpha) catch return null;
    return out;
}

/// Where the bracket opened before `text` closes.
fn closing(text: []const u8) ?usize {
    var depth: usize = 1;
    for (text, 0..) |c, i| switch (c) {
        '(' => depth += 1,
        ')' => {
            depth -= 1;
            if (depth == 0) return i;
        },
        else => {},
    };
    return null;
}

// ── Tests ───────────────────────────────────────────────────────────────────

const testing = std.testing;

const theme: Variables = .{ .find = struct {
    fn find(_: *const anyopaque, name: []const u8) ?[]const u8 {
        return if (std.mem.eql(u8, name, "tint")) "255,85,0" else null;
    }
}.find };

fn expectPrepared(expected: []const u8, source: []const u8, look: Look) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings(expected, (try prepare(arena.allocator(), source, look, theme)).?.markup);
}

test "an svg gets the colours of the page" {
    const red: Color = .{ .r = 255 };
    // Inherited: the drawing's own fill stays.
    try expectPrepared(
        "<svg xmlns=\"x\" fill='none' color=\"rgba(0,0,0,1.000)\"><path/></svg>",
        "<svg xmlns=\"x\" fill='none'><path/></svg>",
        .{ .fill = red },
    );
    try expectPrepared(
        "<svg xmlns=\"x\" color=\"rgba(0,0,0,1.000)\" fill=\"rgba(255,0,0,1.000)\"/>",
        "<svg xmlns=\"x\" />",
        .{ .fill = red },
    );
    // On the element itself, as a class would be.
    try expectPrepared(
        "<svg xmlns=\"x\" color=\"rgba(0,0,0,0.500)\" fill=\"rgba(255,0,0,1.000)\" stroke=\"rgba(255,0,0,1.000)\">",
        "<svg fill=\"none\" xmlns=\"x\" stroke=\"blue\">",
        .{ .fill = red, .stroke = red, .on_root = true, .color = .{ .a = 0.5 } },
    );
    // Its texts have the page's font, unless it says another.
    try expectPrepared(
        "<svg xmlns=\"x\" color=\"rgba(0,0,0,1.000)\" font-family=\"Barlow\"/>",
        "<svg xmlns=\"x\"/>",
        .{ .font = "Barlow" },
    );
    try expectPrepared(
        "<svg xmlns=\"x\" font-family=\"Menlo\" color=\"rgba(0,0,0,1.000)\"/>",
        "<svg xmlns=\"x\" font-family=\"Menlo\"/>",
        .{ .font = "Barlow" },
    );
    // A page needs no namespace; a file does. What comes first stays.
    try expectPrepared(
        "<?xml?><!-- <svgs> --><svg xmlns=\"http://www.w3.org/2000/svg\" color=\"rgba(0,0,0,1.000)\"></svg>",
        "<?xml?><!-- <svgs> --><svg></svg>",
        .{},
    );
}

test "css variables become the theme's values" {
    try expectPrepared(
        "<svg xmlns=\"x\" color=\"rgba(0,0,0,1.000)\"><a stroke=\"rgba(255,85,0)\" style=\"fill:rgb(255,85,0)\" b=\"rgba(255,85,0, 0.5)\" c=\"red\" d=\"rgb(255,85,0)\" e=\"\"/></svg>",
        "<svg xmlns=\"x\"><a stroke=\"rgba(var(--tint))\" style=\"fill:rgb(var(--tint))\" b=\"rgba(var( --tint ), 0.5)\" c=\"var(--none, red)\" d=\"var(--none, rgb(var(--tint)))\" e=\"var(--none)\"/></svg>",
        .{},
    );
}

test "a text's opacity goes in its colour, its baseline in its place" {
    try expectPrepared(
        "<svg xmlns=\"x\" color=\"rgba(0,0,0,1.000)\"><style>.a { fill: rgba(255,85,0,0.600); } .b { stroke: red; font-size: 10px; }</style><text class=\"a\" dominant-baseline=\"middle\" transform=\"translate(0 4.00)\">1</text><text class=\"b\" dominant-baseline=\"middle\" transform=\"rotate(90) translate(0 2.50)\">2</text><text x=\"1\">3</text></svg>",
        "<svg xmlns=\"x\"><style>.a { fill: rgba(var(--tint), 1); fill-opacity: 0.6; } .b { stroke: red; font-size: 10px; }</style><text class=\"a\" dominant-baseline=\"middle\">1</text><text class=\"b\" transform=\"rotate(90)\" dominant-baseline=\"middle\">2</text><text x=\"1\">3</text></svg>",
        .{},
    );
}

test "an alpha of 1 is opaque" {
    try expectPrepared(
        "<svg xmlns=\"x\" color=\"rgba(0,0,0,1.000)\"><a fill=\"rgba(0, 0, 0, 1.0)\" b=\"rgba(0,0,1)\" c=\"rgba(0,0,0,0.1)\" d=\"rgba(255,85,0,1.0)\" e=\"rgba(0 0 0 / 1)\"/></svg>",
        "<svg xmlns=\"x\"><a fill=\"rgba(0, 0, 0, 1)\" b=\"rgba(0,0,1)\" c=\"rgba(0,0,0,0.1)\" d=\"rgba(var(--tint),1)\" e=\"rgba(0 0 0 / 1)\"/></svg>",
        .{},
    );
}

test "the size an svg takes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Case = struct { svg: []const u8, w: ?f32 = null, h: ?f32 = null, room: ?f32 = null, size: Drawing.Size };
    for ([_]Case{
        // Only a view box: as wide as there is room, in its proportions.
        .{ .svg = "<svg viewBox=\"0 0 200 100\">", .room = 60, .size = .{ .w = 60, .h = 30 } },
        .{ .svg = "<svg viewBox=\"0 0 200 100\">", .size = .{ .w = 300, .h = 150 } },
        .{ .svg = "<svg viewBox=\"-5,-5 200 100\">", .h = 40, .room = 600, .size = .{ .w = 80, .h = 40 } },
        .{ .svg = "<svg viewBox=\"0 0 200 100\">", .w = 42, .h = 42, .size = .{ .w = 42, .h = 42 } },
        // Its own size, which the page's replaces.
        .{ .svg = "<svg width=\"20\" height='10px'>", .room = 600, .size = .{ .w = 20, .h = 10 } },
        .{ .svg = "<svg width=\"20\" height=\"10\">", .w = 40, .size = .{ .w = 40, .h = 20 } },
        .{ .svg = "<svg width=\"20\" viewBox=\"0 0 10 10\">", .room = 600, .size = .{ .w = 20, .h = 20 } },
        .{ .svg = "<svg height=\"20\" viewBox=\"0 0 20 10\">", .room = 600, .size = .{ .w = 40, .h = 20 } },
        .{ .svg = "<svg width=\"100%\" viewBox=\"0 0 20 10\">", .room = 600, .size = .{ .w = 600, .h = 300 } },
        .{ .svg = "<svg>", .size = .{ .w = 300, .h = 150 } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case.svg});
        const drawing = (try prepare(arena.allocator(), case.svg, .{}, theme)).?;
        try testing.expectEqual(case.size, drawing.size(case.w, case.h, case.room));
    }
    // With a view box the renderer's size is the view box.
    const both = (try prepare(arena.allocator(), "<svg width=\"9\" viewBox=\"0 0 1 1\" preserveAspectRatio=\"none\">", .{}, theme)).?;
    try testing.expect(std.mem.indexOf(u8, both.markup, "width") == null);
    try testing.expect(both.stretches);
    try testing.expectEqual(null, try prepare(arena.allocator(), "<svgs/> no drawing", .{}, theme));
    try testing.expectEqual(null, try prepare(arena.allocator(), "", .{}, theme));
}
