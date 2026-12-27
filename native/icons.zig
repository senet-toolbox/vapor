//! Icon fonts. On the web an icon is an empty element with a class, such as
//! "bi bi-house", and the icon font's stylesheet says which letter of which
//! font to show there. This reads the same stylesheet.

const std = @import("std");

pub const Icons = struct {
    /// Class name, without the dot, to the letter, in UTF-8.
    letters: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// The font the stylesheet declares; null without one.
    family: ?[]const u8 = null,

    /// Reads rules like `.bi-house::before { content: "\f425"; }`. `css` must
    /// outlive the result, as must `arena`.
    pub fn parse(arena: std.mem.Allocator, css: []const u8) !Icons {
        var out: Icons = .{};
        var rest = css;
        while (std.mem.indexOfScalar(u8, rest, '{')) |open| {
            const selectors = rest[0..open];
            const close = std.mem.indexOfScalarPos(u8, rest, open, '}') orelse break;
            const body = rest[open + 1 .. close];
            rest = rest[close + 1 ..];
            if (std.mem.indexOf(u8, selectors, "@font-face") != null) {
                if (out.family == null) {
                    if (valueOf(body, "font-family")) |family| out.family = std.mem.trim(u8, family, " \"'");
                }
                continue;
            }
            const letter = try letterOf(arena, valueOf(body, "content") orelse continue) orelse continue;
            var each = std.mem.splitScalar(u8, selectors, ',');
            while (each.next()) |selector| {
                const name = classOf(selector) orelse continue;
                try out.letters.put(arena, name, letter);
            }
        }
        return out;
    }

    /// The letter for an element's class attribute.
    pub fn find(self: *const Icons, classes: []const u8) ?[]const u8 {
        var each = std.mem.tokenizeScalar(u8, classes, ' ');
        while (each.next()) |class| if (self.letters.get(class)) |letter| return letter;
        return null;
    }
};

/// The class in ".name::before" or ".name:before".
fn classOf(selector: []const u8) ?[]const u8 {
    const colon = std.mem.indexOfScalar(u8, selector, ':') orelse return null;
    if (!std.mem.eql(u8, std.mem.trim(u8, selector[colon..], ": \t\r\n"), "before")) return null;
    const dot = std.mem.lastIndexOfScalar(u8, selector[0..colon], '.') orelse return null;
    const name = selector[dot + 1 .. colon];
    return if (name.len > 0 and std.mem.indexOfAny(u8, name, " []>") == null) name else null;
}

fn valueOf(body: []const u8, property: []const u8) ?[]const u8 {
    var declarations = std.mem.splitScalar(u8, body, ';');
    while (declarations.next()) |declaration| {
        const colon = std.mem.indexOfScalar(u8, declaration, ':') orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, declaration[0..colon], " \t\r\n"), property)) continue;
        return std.mem.trim(u8, declaration[colon + 1 ..], " \t\r\n");
    }
    return null;
}

/// `"\f425"`, or the letter itself in quotes.
fn letterOf(arena: std.mem.Allocator, content: []const u8) !?[]const u8 {
    const inside = std.mem.trim(u8, content, "\"'");
    if (inside.len == 0) return null;
    if (inside[0] != '\\') return inside;
    const code = std.fmt.parseInt(u21, std.mem.trim(u8, inside[1..], " "), 16) catch return null;
    var buffer: [4]u8 = undefined;
    const length = std.unicode.utf8Encode(code, &buffer) catch return null;
    return try arena.dupe(u8, buffer[0..length]);
}

test "Bootstrap Icons, one rule a line and minified" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{
        \\/*! Bootstrap Icons */
        \\@font-face {
        \\  font-family: "bootstrap-icons";
        \\  src: url("/a.woff2") format("woff2");
        \\}
        \\.bi::before,
        \\[class^="bi-"]::before {
        \\  display: inline-block;
        \\  font-family: "bootstrap-icons" !important;
        \\}
        \\.bi-house::before {
        \\  content: "\f425";
        \\}
        ,
        \\@font-face{font-family:bootstrap-icons;src:url(a.woff2)}.bi::before{display:inline-block}.bi-house::before{content:"\f425"}
    }) |css| {
        const icons = try Icons.parse(arena.allocator(), css);
        try std.testing.expectEqualStrings("bootstrap-icons", icons.family.?);
        try std.testing.expectEqualStrings("\u{f425}", icons.find("bi bi-house").?);
        try std.testing.expectEqual(null, icons.find("bi bi-nothing"));
        try std.testing.expectEqual(1, icons.letters.count());
    }
}

test "Font Awesome shares a letter between names" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const icons = try Icons.parse(arena.allocator(), ".fa-home:before,.fa-house:before{content:\"\\f015\"}.x:hover{content:\"a\"}");
    try std.testing.expectEqualStrings("\u{f015}", icons.find("fa fa-home").?);
    try std.testing.expectEqualStrings("\u{f015}", icons.find("fa-house").?);
    try std.testing.expectEqual(null, icons.find("x"));
}
