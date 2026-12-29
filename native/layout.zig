//! Flexbox layout for native hosts: the part of CSS vapor's styles use, with
//! boxes sized border-box. Knows nothing of vapor or of a platform; text is
//! measured by a callback.
//!
//! Build a tree of `Node`s, call `compute` on the root, read each node's
//! `frame` (relative to its parent's border box) and `content`.
//!
//! Not here: `aspect-ratio`, `position: sticky`, `wrap-reverse`, inline flow.

const std = @import("std");

pub const Direction = enum { row, column };
pub const Justify = enum { start, center, end, between, evenly };
pub const Align = enum { stretch, start, center, end };
pub const Position = enum { static, relative, absolute, fixed };

/// A width, height or offset. `auto` leaves it to the layout, `fit` is as
/// large as the content and never stretched.
pub const Length = union(enum) {
    auto,
    fit,
    px: f32,
    percent: f32,

    /// In pixels, or null when it is not fixed: percentages of an unknown
    /// size are automatic, as in CSS.
    pub fn resolve(self: Length, of: ?f32) ?f32 {
        return switch (self) {
            .auto, .fit => null,
            .px => |value| value,
            .percent => |value| if (of) |size| size * value / 100 else null,
        };
    }

    pub fn number(self: Length) ?f32 {
        return switch (self) {
            .auto, .fit => null,
            .px, .percent => |value| value,
        };
    }
};

pub const Edges = struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    fn along(self: Edges, direction: Direction) f32 {
        return if (direction == .row) self.left + self.right else self.top + self.bottom;
    }

    fn before(self: Edges, direction: Direction) f32 {
        return if (direction == .row) self.left else self.top;
    }
};

pub const Size = struct { w: f32 = 0, h: f32 = 0 };
pub const Rect = struct { x: f32 = 0, y: f32 = 0, w: f32 = 0, h: f32 = 0 };

pub const Style = struct {
    hidden: bool = false,
    direction: Direction = .column,
    justify: Justify = .start,
    align_items: Align = .stretch,
    align_self: ?Align = null,
    wrap: bool = false,
    gap: f32 = 0,
    width: Length = .auto,
    height: Length = .auto,
    min_width: Length = .auto,
    max_width: Length = .auto,
    min_height: Length = .auto,
    max_height: Length = .auto,
    /// How many shares of the free space it takes, starting from `basis`
    /// whatever its content, or from its content when null; 0 for none.
    grow: f32 = 0,
    basis: ?f32 = 0,
    shrink: f32 = 1,
    padding: Edges = .{},
    border: Edges = .{},
    margin: Edges = .{},
    position: Position = .static,
    top: Length = .auto,
    right: Length = .auto,
    bottom: Length = .auto,
    left: Length = .auto,
    /// Content larger than the box is clipped or scrolled, not made room for.
    clip_x: bool = false,
    clip_y: bool = false,
    /// In a row it keeps the width of its content, as every element does that
    /// has no `min-width`. Off, it can be squeezed to nothing.
    holds_width: bool = false,

    fn inset(self: Style) Edges {
        return .{
            .top = self.padding.top + self.border.top,
            .right = self.padding.right + self.border.right,
            .bottom = self.padding.bottom + self.border.bottom,
            .left = self.padding.left + self.border.left,
        };
    }

    fn isFlowed(self: Style) bool {
        return !self.hidden and self.position != .absolute and self.position != .fixed;
    }
};

/// Measures a leaf's content.
pub const Measure = struct {
    context: *anyopaque,
    /// As wide as a parent of a known width, as an image in CSS that has only
    /// proportions.
    fills: bool = false,
    /// The content's size when at most `max_width` wide, on one line if null.
    size: *const fn (context: *anyopaque, max_width: ?f32) Size,
    /// The narrowest it goes without breaking inside a word.
    minWidth: *const fn (context: *anyopaque) f32,
};

pub const Node = struct {
    style: Style = .{},
    measure: ?Measure = null,
    first_child: ?*Node = null,
    last_child: ?*Node = null,
    next_sibling: ?*Node = null,

    /// Result: where the border box is in the parent's.
    frame: Rect = .{},
    /// Result: how far the content reaches from the border box's corner,
    /// which is what a scrolling box scrolls over.
    content: Size = .{},

    cache: [cache_size]CacheEntry = undefined,
    cache_len: u8 = 0,
    narrowest: ?f32 = null,

    pub fn append(self: *Node, child: *Node) void {
        if (self.last_child) |last| last.next_sibling = child else self.first_child = child;
        self.last_child = child;
    }
};

const cache_size = 6;
const CacheEntry = struct { known: Known, available: ?f32, size: Size };

/// A border box's sides where they are already decided.
const Known = struct {
    w: ?f32 = null,
    h: ?f32 = null,

    fn get(self: Known, direction: Direction) ?f32 {
        return if (direction == .row) self.w else self.h;
    }

    fn of(direction: Direction, main: ?f32, cross: ?f32) Known {
        return if (direction == .row) .{ .w = main, .h = cross } else .{ .w = cross, .h = main };
    }
};

/// Lays out `root` in a box of `size`. `arena` holds scratch memory.
pub fn compute(arena: std.mem.Allocator, root: *Node, size: Size) !void {
    root.frame = .{ .w = size.w, .h = size.h };
    _ = try flex(arena, root, .{ .w = size.w, .h = size.h }, size.w, true);
    const viewport: Rect = .{ .w = size.w, .h = size.h };
    try placeOutOfFlow(arena, root, .{ .x = 0, .y = 0 }, viewport, viewport);
}

const Item = struct {
    node: *Node,
    main: f32 = 0,
    cross: f32 = 0,
    base: f32 = 0,
    min: f32 = 0,
    max: f32 = std.math.inf(f32),
    frozen: bool = false,
    grow: f32 = 0,

    fn clamp(self: Item, value: f32) f32 {
        return @max(@min(value, self.max), self.min);
    }
};

fn crossOf(direction: Direction) Direction {
    return if (direction == .row) .column else .row;
}

fn along(size: Size, direction: Direction) f32 {
    return if (direction == .row) size.w else size.h;
}

/// The size `node` takes, with the sides in `known` decided and at most
/// `available` wide. Nothing is placed.
fn measured(arena: std.mem.Allocator, node: *Node, known: Known, available: ?f32) std.mem.Allocator.Error!Size {
    if (known.w != null and known.h != null) return .{ .w = known.w.?, .h = known.h.? };
    for (node.cache[0..node.cache_len]) |entry| {
        if (std.meta.eql(entry.known, known) and std.meta.eql(entry.available, available)) return entry.size;
    }
    const size = try flex(arena, node, known, available, false);
    if (node.cache_len < cache_size) {
        node.cache[node.cache_len] = .{ .known = known, .available = available, .size = size };
        node.cache_len += 1;
    }
    return size;
}

fn minOf(style: Style, direction: Direction, parent: ?f32) ?f32 {
    return (if (direction == .row) style.min_width else style.min_height).resolve(parent);
}

fn maxOf(style: Style, direction: Direction, parent: ?f32) f32 {
    return (if (direction == .row) style.max_width else style.max_height).resolve(parent) orelse std.math.inf(f32);
}

fn lengthOf(style: Style, direction: Direction) Length {
    return if (direction == .row) style.width else style.height;
}

fn clampTo(value: f32, style: Style, direction: Direction, parent: ?f32) f32 {
    // A box is never smaller than its own padding and border.
    const floor = style.inset().along(direction);
    return @max(@min(value, maxOf(style, direction, parent)), minOf(style, direction, parent) orelse 0, floor);
}

fn alignmentOf(parent: Style, child: Style) Align {
    return child.align_self orelse parent.align_items;
}

/// The width a box in a column, or out of flow, takes when nothing fixes it:
/// its content's, but no more than there is.
fn fitWidth(arena: std.mem.Allocator, node: *Node, height: ?f32, available: ?f32) !f32 {
    const widest = (try measured(arena, node, .{ .h = height }, null)).w;
    const room = available orelse return widest;
    if (widest <= room) return widest;
    return @max(room, if (node.measure != null) narrowestWidth(node) else 0);
}

fn flex(arena: std.mem.Allocator, node: *Node, known: Known, available: ?f32, place: bool) std.mem.Allocator.Error!Size {
    const style = node.style;
    const inset = style.inset();
    const inset_w = inset.along(.row);
    const inset_h = inset.along(.column);
    const inner: Known = .{
        .w = if (known.w) |w| @max(0, w - inset_w) else null,
        .h = if (known.h) |h| @max(0, h - inset_h) else null,
    };
    const room: ?f32 = inner.w orelse if (available) |a| @max(0, a - inset_w) else null;

    if (node.measure) |measure| {
        const size = measure.size(measure.context, room);
        node.content = .{ .w = size.w + inset_w, .h = size.h + inset_h };
        return .{ .w = known.w orelse node.content.w, .h = known.h orelse node.content.h };
    }

    const main = style.direction;
    const cross = crossOf(main);
    const inner_main = inner.get(main);
    const inner_cross = inner.get(cross);

    var items: std.ArrayList(Item) = .empty;
    var next = node.first_child;
    while (next) |child| : (next = child.next_sibling) {
        if (!child.style.isFlowed()) continue;
        try items.append(arena, try startItem(arena, node, child, inner, room));
    }

    // Lines. Only a wrapping box has more than one.
    const main_room: ?f32 = if (main == .row) room else inner_main;
    var lines: std.ArrayList([]Item) = .empty;
    {
        var start: usize = 0;
        var used: f32 = 0;
        for (items.items, 0..) |item, i| {
            const outer = item.main + item.node.style.margin.along(main);
            const gap = if (i > start) style.gap else 0;
            if (style.wrap and i > start and main_room != null and used + gap + outer > main_room.? + 0.01) {
                try lines.append(arena, items.items[start..i]);
                start = i;
                used = outer;
            } else used += gap + outer;
        }
        if (start < items.items.len) try lines.append(arena, items.items[start..]);
    }

    var content_main: f32 = 0;
    var content_cross: f32 = 0;
    const line_cross = try arena.alloc(f32, lines.items.len);
    for (lines.items, line_cross) |line, *cross_size| {
        const gaps = style.gap * @as(f32, @floatFromInt(line.len - 1));
        if (inner_main) |size| distribute(line, size - gaps, main);

        cross_size.* = 0;
        var used = gaps;
        for (line) |*item| {
            const child = item.node;
            const margin = child.style.margin;
            item.cross = try crossSize(arena, item.*, style, inner_cross, room);
            cross_size.* = @max(cross_size.*, item.cross + margin.along(cross));
            used += item.main + margin.along(main);
        }
        content_main = @max(content_main, used);
        content_cross += cross_size.*;
    }
    if (lines.items.len > 1) content_cross += style.gap * @as(f32, @floatFromInt(lines.items.len - 1));
    // One line fills the box, so its items stretch to the box.
    if (lines.items.len == 1) if (inner_cross) |size| {
        line_cross[0] = size;
    };

    const box_main = inner_main orelse content_main;
    const box_cross = inner_cross orelse content_cross;
    const size: Size = if (main == .row)
        .{ .w = known.w orelse box_main + inset_w, .h = known.h orelse box_cross + inset_h }
    else
        .{ .w = known.w orelse box_cross + inset_w, .h = known.h orelse box_main + inset_h };
    if (!place) return size;

    var reach: Size = .{};
    var line_start: f32 = inset.before(cross);
    for (lines.items, line_cross) |line, cross_size| {
        var used = style.gap * @as(f32, @floatFromInt(line.len - 1));
        for (line) |item| used += item.main + item.node.style.margin.along(main);
        const free = box_main - used;
        const count: f32 = @floatFromInt(line.len);
        var between = style.gap;
        var at = inset.before(main);
        switch (style.justify) {
            .start => {},
            .center => at += free / 2,
            .end => at += free,
            .between => if (line.len > 1 and free > 0) {
                between += free / (count - 1);
            },
            .evenly => if (free > 0) {
                between += free / (count + 1);
                at += free / (count + 1);
            } else {
                at += free / 2;
            },
        }

        for (line) |item| {
            const child = item.node;
            const margin = child.style.margin;
            const alignment = alignmentOf(style, child.style);
            var item_cross = item.cross;
            const outer = margin.along(cross);
            if (alignment == .stretch and lengthOf(child.style, cross) == .auto) {
                item_cross = clampTo(cross_size - outer, child.style, cross, inner_cross);
            }
            const slack = cross_size - item_cross - outer;
            const cross_at = line_start + margin.before(cross) + switch (alignment) {
                .stretch, .start => 0,
                .center => slack / 2,
                .end => slack,
            };
            const main_at = at + margin.before(main);
            child.frame = if (main == .row)
                .{ .x = main_at, .y = cross_at, .w = item.main, .h = item_cross }
            else
                .{ .x = cross_at, .y = main_at, .w = item_cross, .h = item.main };
            _ = try flex(arena, child, .{ .w = child.frame.w, .h = child.frame.h }, child.frame.w, true);
            reach.w = @max(reach.w, child.frame.x + child.frame.w + margin.right);
            reach.h = @max(reach.h, child.frame.y + child.frame.h + margin.bottom);
            if (child.style.position == .relative) shift(child, inner);
            at += item.main + margin.along(main) + between;
        }
        line_start += cross_size + style.gap;
    }
    node.content = .{
        .w = @max(size.w, reach.w + inset.right),
        .h = @max(size.h, reach.h + inset.bottom),
    };
    return size;
}

/// `child`'s size along `parent`'s main axis before free space is shared out.
fn startItem(arena: std.mem.Allocator, parent: *Node, child: *Node, inner: Known, room: ?f32) !Item {
    const style = child.style;
    const main = parent.style.direction;
    const inner_main = inner.get(main);
    var item: Item = .{ .node = child };
    item.max = maxOf(style, main, inner_main);
    // `basis` is where it starts, unless the parent takes its size from its
    // children.
    item.grow = if (inner_main != null) style.grow else 0;

    const fixed = lengthOf(style, main).resolve(inner_main);
    var content: ?f32 = null;
    // A column as tall as its children still has them start from a size
    // given in pixels.
    const starts = item.grow > 0 or (main == .column and style.grow > 0 and (style.basis orelse 0) > 0);
    const basis = if (starts) style.basis else null;
    if (basis == null and fixed == null) content = try contentSize(arena, parent, child, inner, room);
    item.base = basis orelse fixed orelse content.?;

    const floor = style.inset().along(main);
    item.min = @max(floor, minOf(style, main, inner_main) orelse automatic: {
        // The automatic minimum size. Boxes have `min-width: 0` in vapor's
        // page template, so in a row only words hold their width.
        if (style.grow > 0) break :automatic 0;
        if (main == .row) {
            if (child.measure == null and !style.holds_width) break :automatic 0;
            if (style.clip_x) break :automatic 0;
            const least = narrowestWidth(child);
            break :automatic @min(least, fixed orelse least);
        }
        if (style.clip_y) break :automatic 0;
        const least = content orelse try contentSize(arena, parent, child, inner, room);
        break :automatic @min(least, fixed orelse least);
    });
    if (item.max < item.min) item.max = item.min;
    item.main = item.clamp(item.base);
    return item;
}

/// The narrowest `node` gets without cutting through its content (CSS
/// `min-content`).
fn narrowestWidth(node: *Node) f32 {
    if (node.narrowest) |width| return width;
    const style = node.style;
    var content: f32 = 0;
    if (node.measure) |measure| {
        content = measure.minWidth(measure.context);
    } else {
        const in_line = style.direction == .row and !style.wrap;
        var count: f32 = 0;
        var next = node.first_child;
        while (next) |child| : (next = child.next_sibling) {
            if (!child.style.isFlowed()) continue;
            const own = child.style.width.resolve(null) orelse narrowestWidth(child);
            const outer = clampTo(own, child.style, .row, null) + child.style.margin.along(.row);
            content = if (in_line) content + outer else @max(content, outer);
            count += 1;
        }
        if (in_line and count > 1) content += style.gap * (count - 1);
    }
    node.narrowest = content + style.inset().along(.row);
    return node.narrowest.?;
}

fn fills(node: *const Node) bool {
    return if (node.measure) |measure| measure.fills else false;
}

/// How long `child`'s content makes it along `parent`'s main axis.
fn contentSize(arena: std.mem.Allocator, parent: *Node, child: *Node, inner: Known, room: ?f32) !f32 {
    if (parent.style.direction == .row) {
        if (fills(child)) if (inner.w) |w| return @max(0, w - child.style.margin.along(.row));
        const height = child.style.height.resolve(inner.h);
        return (try measured(arena, child, .{ .h = height }, null)).w;
    }
    const width = try widthInColumn(arena, parent.style, child, inner.w, room);
    return (try measured(arena, child, .{ .w = width }, width)).h;
}

/// The width of `child` in a column.
fn widthInColumn(arena: std.mem.Allocator, parent: Style, child: *Node, inner_width: ?f32, room: ?f32) !f32 {
    const style = child.style;
    const margin = style.margin.along(.row);
    const width = style.width.resolve(inner_width) orelse stretched: {
        if (style.width == .auto and alignmentOf(parent, style) == .stretch) {
            if (inner_width) |w| break :stretched w - margin;
        }
        if (fills(child)) if (inner_width) |w| break :stretched @max(0, w - margin);
        break :stretched try fitWidth(arena, child, style.height.resolve(null), if (room) |r| @max(0, r - margin) else null);
    };
    return clampTo(width, style, .row, inner_width);
}

/// The size of `item` across its line, before stretching.
fn crossSize(arena: std.mem.Allocator, item: Item, parent: Style, inner_cross: ?f32, room: ?f32) !f32 {
    const child = item.node;
    const cross = crossOf(parent.direction);
    if (cross == .row) return widthInColumn(arena, parent, child, inner_cross, room);
    const height = child.style.height.resolve(inner_cross) orelse
        (try measured(arena, child, .{ .w = item.main }, item.main)).h;
    return clampTo(height, child.style, .column, inner_cross);
}

/// Shares `size` among the items of one line (CSS "Resolving Flexible
/// Lengths"): an item that hits a limit keeps it, and the rest share again.
fn distribute(line: []Item, size: f32, main: Direction) void {
    var hypothetical: f32 = 0;
    for (line) |item| hypothetical += item.main + item.node.style.margin.along(main);
    const growing = hypothetical < size;

    for (line) |*item| {
        const flexible = if (growing) item.grow > 0 and item.base <= item.main else item.node.style.shrink > 0 and item.base >= item.main;
        item.frozen = !flexible;
    }

    while (true) {
        var free = size;
        var weight: f32 = 0;
        for (line) |item| {
            free -= item.node.style.margin.along(main);
            if (item.frozen) {
                free -= item.main;
            } else {
                free -= item.base;
                weight += if (growing) item.grow else item.node.style.shrink * item.base;
            }
        }
        if (weight <= 0) return;

        var violation: f32 = 0;
        for (line) |*item| {
            if (item.frozen) continue;
            const share = if (growing) item.grow / weight else item.node.style.shrink * item.base / weight;
            const wanted = item.base + free * share;
            item.main = item.clamp(wanted);
            violation += item.main - wanted;
        }
        var left = false;
        for (line) |*item| {
            if (item.frozen) continue;
            const share = if (growing) item.grow / weight else item.node.style.shrink * item.base / weight;
            const difference = item.main - (item.base + free * share);
            if (@abs(violation) < 0.001 or (violation > 0 and difference > 0) or (violation < 0 and difference < 0)) {
                item.frozen = true;
            } else left = true;
        }
        if (!left) return;
    }
}

/// `position: relative` moves the box without moving its neighbours.
fn shift(node: *Node, parent: Known) void {
    const style = node.style;
    if (style.left.resolve(parent.w)) |x| {
        node.frame.x += x;
    } else if (style.right.resolve(parent.w)) |x| node.frame.x -= x;
    if (style.top.resolve(parent.h)) |y| {
        node.frame.y += y;
    } else if (style.bottom.resolve(parent.h)) |y| node.frame.y -= y;
}

const Point = struct { x: f32, y: f32 };

/// Places the absolute and fixed boxes under `node`, whose border box is at
/// `origin`. Rectangles are in the root's coordinates; `containing` is the
/// padding box of the nearest positioned ancestor.
fn placeOutOfFlow(arena: std.mem.Allocator, node: *Node, origin: Point, containing: Rect, viewport: Rect) !void {
    const border = node.style.border;
    const own: Rect = if (node.style.position == .static) containing else .{
        .x = origin.x + border.left,
        .y = origin.y + border.top,
        .w = @max(0, node.frame.w - border.left - border.right),
        .h = @max(0, node.frame.h - border.top - border.bottom),
    };
    var next = node.first_child;
    while (next) |child| : (next = child.next_sibling) {
        const style = child.style;
        if (style.hidden) continue;
        if (!style.isFlowed()) {
            const box = if (style.position == .fixed) viewport else own;
            const margin = style.margin;
            const left = style.left.resolve(box.w);
            const right = style.right.resolve(box.w);
            const top = style.top.resolve(box.h);
            const bottom = style.bottom.resolve(box.h);

            const height: ?f32 = style.height.resolve(box.h) orelse
                if (style.height == .auto and top != null and bottom != null) box.h - top.? - bottom.? - margin.along(.column) else null;
            const width = clampTo(style.width.resolve(box.w) orelse
                if (style.width == .auto and left != null and right != null)
                    box.w - left.? - right.? - margin.along(.row)
                else
                    try fitWidth(arena, child, height, @max(0, box.w - (left orelse 0) - (right orelse 0) - margin.along(.row))), style, .row, box.w);
            const tall = clampTo(height orelse (try measured(arena, child, .{ .w = width }, width)).h, style, .column, box.h);

            // Without an offset it stays at the start of its parent's content.
            const inset = node.style.inset();
            child.frame = .{
                .x = if (left) |l| box.x + l + margin.left - origin.x else if (right) |r| box.x + box.w - r - margin.right - width - origin.x else inset.left + margin.left,
                .y = if (top) |t| box.y + t + margin.top - origin.y else if (bottom) |b| box.y + box.h - b - margin.bottom - tall - origin.y else inset.top + margin.top,
                .w = width,
                .h = tall,
            };
            _ = try flex(arena, child, .{ .w = width, .h = tall }, width, true);
        }
        try placeOutOfFlow(arena, child, .{ .x = origin.x + child.frame.x, .y = origin.y + child.frame.y }, own, viewport);
    }
}

// ── Tests ───────────────────────────────────────────────────────────────────

const testing = std.testing;

/// Text of `words` words of 40 by 20 pixels, with no space between them.
fn words(count: *f32) Measure {
    const S = struct {
        fn size(context: *anyopaque, max: ?f32) Size {
            const n = @as(*f32, @ptrCast(@alignCast(context))).*;
            const per_line = if (max) |w| std.math.clamp(@floor(w / 40), 1, n) else n;
            return .{ .w = per_line * 40, .h = @ceil(n / per_line) * 20 };
        }
        fn min(_: *anyopaque) f32 {
            return 40;
        }
    };
    return .{ .context = count, .size = S.size, .minWidth = S.min };
}

fn expectFrame(node: Node, x: f32, y: f32, w: f32, h: f32) !void {
    const f = node.frame;
    errdefer std.debug.print("got x={d} y={d} w={d} h={d}\n", .{ f.x, f.y, f.w, f.h });
    try testing.expectApproxEqAbs(x, f.x, 0.01);
    try testing.expectApproxEqAbs(y, f.y, 0.01);
    try testing.expectApproxEqAbs(w, f.w, 0.01);
    try testing.expectApproxEqAbs(h, f.h, 0.01);
}

fn run(root: *Node, children: []const *Node, w: f32, h: f32) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (children) |child| root.append(child);
    try compute(arena.allocator(), root, .{ .w = w, .h = h });
}

test "a column stretches its children and keeps their gap" {
    var root: Node = .{ .style = .{ .gap = 10, .padding = .{ .top = 5, .left = 5, .right = 5, .bottom = 5 } } };
    var a: Node = .{ .style = .{ .height = .{ .px = 30 } } };
    var b: Node = .{ .style = .{ .height = .{ .px = 40 }, .width = .{ .percent = 50 } } };
    try run(&root, &.{ &a, &b }, 210, 200);
    try expectFrame(a, 5, 5, 200, 30);
    try expectFrame(b, 5, 45, 100, 40);
}

test "grow shares what fixed siblings leave" {
    var root: Node = .{ .style = .{ .direction = .row, .gap = 10 } };
    var a: Node = .{ .style = .{ .width = .{ .px = 80 }, .shrink = 0 } };
    var b: Node = .{ .style = .{ .grow = 1 } };
    var c: Node = .{ .style = .{ .grow = 1, .max_width = .{ .px = 50 } } };
    try run(&root, &.{ &a, &b, &c }, 300, 100);
    try expectFrame(a, 0, 0, 80, 100);
    try expectFrame(b, 90, 0, 150, 100);
    try expectFrame(c, 250, 0, 50, 100);
}

test "growing from a size: shares, wrapping, shrinking and a maximum" {
    {
        // 600 - 100 - 200 leaves 300, in three shares.
        var root: Node = .{ .style = .{ .direction = .row } };
        var a: Node = .{ .style = .{ .grow = 1, .basis = 100 } };
        var b: Node = .{ .style = .{ .grow = 2, .basis = 200 } };
        try run(&root, &.{ &a, &b }, 600, 100);
        try expectFrame(a, 0, 0, 200, 100);
        try expectFrame(b, 200, 0, 400, 100);
    }
    {
        // Two fit on a line at 240, and the third has the next one.
        var root: Node = .{ .style = .{ .direction = .row, .wrap = true, .gap = 20 } };
        var boxes: [3]Node = @splat(.{ .style = .{ .grow = 1, .basis = 240, .height = .{ .px = 10 } } });
        try run(&root, &.{ &boxes[0], &boxes[1], &boxes[2] }, 600, 100);
        try testing.expectEqual(290, boxes[0].frame.w);
        try testing.expectEqual(310, boxes[1].frame.x);
        try expectFrame(boxes[2], 0, 30, 600, 10);
    }
    {
        // Too wide even alone, it shrinks to the line.
        var root: Node = .{ .style = .{ .direction = .row, .wrap = true } };
        var a: Node = .{ .style = .{ .grow = 1, .basis = 240 } };
        try run(&root, &.{&a}, 100, 100);
        try expectFrame(a, 0, 0, 100, 100);
    }
    {
        // A column without a height is as tall as they start.
        var root: Node = .{ .style = .{ .direction = .row, .align_items = .start } };
        var column: Node = .{ .style = .{ .direction = .column } };
        var a: Node = .{ .style = .{ .grow = 1, .basis = 240, .height = .{ .px = 10 } } };
        column.append(&a);
        try run(&root, &.{&column}, 600, 500);
        try testing.expectEqual(240, column.frame.h);
        try testing.expectEqual(240, a.frame.h);
    }
    {
        // From the content, 80 wide, beside 40 fixed.
        var count: f32 = 2;
        var root: Node = .{ .style = .{ .direction = .row } };
        var a: Node = .{ .style = .{ .grow = 1, .basis = null }, .measure = words(&count) };
        var b: Node = .{ .style = .{ .width = .{ .px = 40 }, .shrink = 0 } };
        try run(&root, &.{ &a, &b }, 200, 100);
        try expectFrame(a, 0, 0, 160, 100);
        try expectFrame(b, 160, 0, 40, 100);
    }
    {
        var root: Node = .{ .style = .{ .direction = .row } };
        var a: Node = .{ .style = .{ .grow = 1, .basis = 200, .max_width = .{ .px = 150 } } };
        var b: Node = .{ .style = .{ .grow = 1, .basis = 200 } };
        try run(&root, &.{ &a, &b }, 600, 100);
        try expectFrame(a, 0, 0, 150, 100);
        try expectFrame(b, 150, 0, 450, 100);
    }
}

test "grow is held up by its minimum" {
    var root: Node = .{ .style = .{ .direction = .row } };
    var a: Node = .{ .style = .{ .grow = 1, .min_width = .{ .px = 200 } } };
    var b: Node = .{ .style = .{ .grow = 1 } };
    try run(&root, &.{ &a, &b }, 300, 10);
    try expectFrame(a, 0, 0, 200, 10);
    try expectFrame(b, 200, 0, 100, 10);
}

test "justify and align" {
    var root: Node = .{ .style = .{ .direction = .row, .justify = .center, .align_items = .center } };
    var a: Node = .{ .style = .{ .width = .{ .px = 50 }, .height = .{ .px = 20 } } };
    var b: Node = .{ .style = .{ .width = .{ .px = 50 }, .height = .{ .px = 40 } } };
    try run(&root, &.{ &a, &b }, 200, 100);
    try expectFrame(a, 50, 40, 50, 20);
    try expectFrame(b, 100, 30, 50, 40);

    root = .{ .style = .{ .direction = .row, .justify = .between, .align_items = .end } };
    a.next_sibling = null;
    try run(&root, &.{ &a, &b }, 200, 100);
    try expectFrame(a, 0, 80, 50, 20);
    try expectFrame(b, 150, 60, 50, 40);

    root = .{ .style = .{ .direction = .row, .justify = .evenly, .align_items = .start } };
    a.next_sibling = null;
    try run(&root, &.{ &a, &b }, 220, 100);
    try expectFrame(a, 40, 0, 50, 20);
    try expectFrame(b, 130, 0, 50, 40);
}

test "text wraps in a row that is too narrow, and the row grows taller" {
    var root: Node = .{ .style = .{ .align_items = .start } };
    var row: Node = .{ .style = .{ .direction = .row, .width = .{ .percent = 100 } } };
    var icon: Node = .{ .style = .{ .width = .{ .px = 20 }, .height = .{ .px = 20 }, .shrink = 0 } };
    var count: f32 = 5;
    var text: Node = .{ .measure = words(&count) };
    row.append(&icon);
    row.append(&text);
    var after: Node = .{ .style = .{ .height = .{ .px = 10 }, .width = .{ .px = 10 } } };
    try run(&root, &.{ &row, &after }, 140, 300);
    try expectFrame(text, 20, 0, 120, 40);
    try expectFrame(row, 0, 0, 140, 40);
    try expectFrame(after, 0, 40, 10, 10);
}

test "a long text gives way to a button, a plain box does not hold" {
    var root: Node = .{ .style = .{ .direction = .row, .align_items = .start } };
    var long_count: f32 = 10;
    var long: Node = .{ .measure = words(&long_count) };
    var button: Node = .{ .style = .{ .holds_width = true, .padding = .{ .left = 5, .right = 5 } } };
    var count: f32 = 1;
    var label: Node = .{ .measure = words(&count) };
    button.append(&label);
    try run(&root, &.{ &long, &button }, 200, 300);
    try expectFrame(button, 150, 0, 50, 20);
    try expectFrame(long, 0, 0, 150, 80);
}

test "a drawing without a size fills a parent of a known width" {
    var count: f32 = 2;
    for ([_]Direction{ .row, .column }) |direction| {
        var root: Node = .{ .style = .{ .direction = direction, .align_items = .center } };
        var drawing: Node = .{ .measure = words(&count) };
        drawing.measure.?.fills = true;
        try run(&root, &.{&drawing}, 600, 100);
        try testing.expectEqual(600, drawing.frame.w);
    }
    {
        // It gives way to what stands beside it.
        var root: Node = .{ .style = .{ .direction = .row } };
        var drawing: Node = .{ .measure = words(&count) };
        drawing.measure.?.fills = true;
        var beside: Node = .{ .style = .{ .width = .{ .px = 100 }, .shrink = 0 } };
        try run(&root, &.{ &drawing, &beside }, 600, 100);
        try testing.expectEqual(500, drawing.frame.w);
    }
    {
        // A box that fits its content does not grow for it.
        var root: Node = .{ .style = .{ .align_items = .start } };
        var box: Node = .{};
        var drawing: Node = .{ .measure = words(&count) };
        drawing.measure.?.fills = true;
        box.append(&drawing);
        try run(&root, &.{&box}, 600, 100);
        try testing.expectEqual(80, box.frame.w);
    }
}

test "a box fits its text unless stretched" {
    var root: Node = .{ .style = .{ .align_items = .center } };
    var button: Node = .{ .style = .{ .padding = .{ .left = 10, .right = 10, .top = 5, .bottom = 5 } } };
    var count: f32 = 2;
    var text: Node = .{ .measure = words(&count) };
    button.append(&text);
    try run(&root, &.{&button}, 300, 300);
    try expectFrame(button, 100, 0, 100, 30);
    try expectFrame(text, 10, 5, 80, 20);
}

test "a column does not squeeze its content, a clipping child gives way" {
    var root: Node = .{};
    var tall: Node = .{};
    var inside: Node = .{ .style = .{ .height = .{ .px = 150 }, .shrink = 0 } };
    tall.append(&inside);
    var scroller: Node = .{ .style = .{ .clip_y = true } };
    var long: Node = .{ .style = .{ .height = .{ .px = 500 }, .shrink = 0 } };
    scroller.append(&long);
    try run(&root, &.{ &tall, &scroller }, 100, 200);
    try expectFrame(tall, 0, 0, 100, 150);
    try expectFrame(scroller, 0, 150, 100, 50);
    try testing.expectApproxEqAbs(500, scroller.content.h, 0.01);
}

test "wrap starts a new line" {
    var root: Node = .{ .style = .{ .direction = .row, .wrap = true, .gap = 10, .align_items = .start } };
    var boxes: [3]Node = @splat(.{ .style = .{ .width = .{ .px = 60 }, .height = .{ .px = 20 }, .shrink = 0 } });
    try run(&root, &.{ &boxes[0], &boxes[1], &boxes[2] }, 140, 200);
    try expectFrame(boxes[1], 70, 0, 60, 20);
    try expectFrame(boxes[2], 0, 30, 60, 20);
}

test "absolute boxes are placed in the nearest positioned ancestor" {
    var root: Node = .{};
    var card: Node = .{ .style = .{ .position = .relative, .height = .{ .px = 100 }, .margin = .{ .top = 20, .left = 20 } } };
    var middle: Node = .{ .style = .{ .margin = .{ .top = 30 } } };
    var badge: Node = .{ .style = .{ .position = .absolute, .top = .{ .px = 4 }, .right = .{ .px = 6 }, .width = .{ .px = 10 }, .height = .{ .px = 10 } } };
    var overlay: Node = .{ .style = .{ .position = .fixed, .top = .{ .px = 0 }, .bottom = .{ .px = 0 }, .left = .{ .px = 0 }, .right = .{ .px = 0 } } };
    middle.append(&badge);
    middle.append(&overlay);
    card.append(&middle);
    try run(&root, &.{&card}, 220, 300);
    try expectFrame(card, 20, 20, 200, 100);
    // Relative to `middle`, which is 30 below the card's top.
    try expectFrame(badge, 184, -26, 10, 10);
    try expectFrame(overlay, -20, -50, 220, 300);
}

test "hidden boxes take no room, not even a gap" {
    var root: Node = .{ .style = .{ .gap = 10 } };
    var a: Node = .{ .style = .{ .height = .{ .px = 10 } } };
    var hidden: Node = .{ .style = .{ .height = .{ .px = 10 }, .hidden = true } };
    var b: Node = .{ .style = .{ .height = .{ .px = 10 } } };
    try run(&root, &.{ &a, &hidden, &b }, 100, 100);
    try expectFrame(b, 0, 20, 100, 10);
}

test "deep nesting stays fast" {
    // Every level measures its child more than once; without the cache this
    // would take 2^60 steps.
    var nodes: [60]Node = @splat(.{ .style = .{ .align_items = .center } });
    for (nodes[0 .. nodes.len - 1], nodes[1..]) |*parent, *child| parent.append(child);
    var count: f32 = 3;
    var text: Node = .{ .measure = words(&count) };
    nodes[nodes.len - 1].append(&text);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try compute(arena.allocator(), &nodes[0], .{ .w = 400, .h = 400 });
    try testing.expectApproxEqAbs(120, text.frame.w, 0.01);
}
