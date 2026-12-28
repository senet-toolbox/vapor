//! The app's fonts, said once for the browser and native windows. A browser
//! gets the CSS made here; a native host takes the files from the list.

const std = @import("std");
const Vapor = @import("vapor.zig");
const StyleCompiler = @import("style_compiler.zig");

/// One font file.
pub const Font = struct {
    /// What `.fontFamily` calls it.
    family: []const u8,
    /// Where the site has it: "/assets/fonts/Inter-Bold.woff2". A Mac app has it
    /// if `files` of `addMacApp` has it or its folder.
    src: []const u8,
    /// 100 to 900. Of a variable font, the lightest it has.
    weight: u16 = 400,
    /// The heaviest a variable font has.
    max_weight: ?u16 = null,
    italic: bool = false,
};

pub const Fonts = struct {
    files: []const Font,
    /// The `font-family` of the page, for texts that name none, such as
    /// "Inter, sans-serif".
    body: ?[]const u8 = null,
    /// The family icons with a `letter` are drawn in.
    icons: ?[]const u8 = null,
};

/// The attribute an icon's letter is in.
pub const icon_attribute = "data-icon";

/// Sets the app's fonts. Call it once, after `Vapor.init`; the strings must
/// last as long as the app, as literals do. There is then no need for
/// `@font-face` or an icon stylesheet in template.html.
pub fn setFonts(fonts: Fonts) void {
    if (!Vapor.isWasi) Vapor.Native.fonts = fonts;
    var css: std.Io.Writer.Allocating = .init(Vapor.persist.arena());
    writeCss(&css.writer, fonts) catch |err| {
        Vapor.report.err("setFonts: {t}", .{err});
        return;
    };
    StyleCompiler.setFontStyle(css.written());
}

fn writeCss(w: *std.Io.Writer, fonts: Fonts) !void {
    for (fonts.files) |font| {
        try w.print("@font-face{{font-family:\"{s}\";src:url(\"{s}\")", .{ font.family, font.src });
        if (formatOf(font.src)) |format| try w.print(" format(\"{s}\")", .{format});
        try w.print(";font-weight:{d}", .{font.weight});
        if (font.max_weight) |most| try w.print(" {d}", .{most});
        try w.print(";font-style:{s};font-display:swap}}\n", .{if (font.italic) "italic" else "normal"});
    }
    // Wins from a `body` rule in template.html, wherever that is.
    if (fonts.body) |family| try w.print("html body{{font-family:{s}}}\n", .{family});
    // As Bootstrap Icons draws its own.
    if (fonts.icons) |family| try w.print(
        "i[" ++ icon_attribute ++ "]::before{{content:attr(" ++ icon_attribute ++ ");display:inline-block;" ++
            "font-family:\"{s}\" !important;font-style:normal;font-weight:normal !important;font-variant:normal;" ++
            "text-transform:none;line-height:1;vertical-align:-0.125em;-webkit-font-smoothing:antialiased;" ++
            "-moz-osx-font-smoothing:grayscale}}\n",
        .{family},
    );
}

fn formatOf(src: []const u8) ?[]const u8 {
    const formats = [_][2][]const u8{ .{ ".woff2", "woff2" }, .{ ".woff", "woff" }, .{ ".ttf", "truetype" }, .{ ".otf", "opentype" } };
    for (formats) |format| if (std.ascii.endsWithIgnoreCase(src, format[0])) return format[1];
    return null;
}

test "the css of a font list" {
    var buffer: [2048]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try writeCss(&w, .{ .body = "Inter, sans-serif", .files = &.{
        .{ .family = "Inter", .src = "/assets/Inter.woff2", .weight = 100, .max_weight = 900 },
        .{ .family = "Old", .src = "/assets/Old.TTF", .weight = 700, .italic = true },
        .{ .family = "Odd", .src = "/fonts/1" },
    } });
    try std.testing.expectEqualStrings(
        \\@font-face{font-family:"Inter";src:url("/assets/Inter.woff2") format("woff2");font-weight:100 900;font-style:normal;font-display:swap}
        \\@font-face{font-family:"Old";src:url("/assets/Old.TTF") format("truetype");font-weight:700;font-style:italic;font-display:swap}
        \\@font-face{font-family:"Odd";src:url("/fonts/1");font-weight:400;font-style:normal;font-display:swap}
        \\html body{font-family:Inter, sans-serif}
        \\
    , w.buffered());
}
