const Vapor = @import("vapor");
const Color = Vapor.Types.Color;

pub const ThemeTokens = enum(u8) { none, text, muted, background, card, border, accent };

pub const Colors = struct {
    text: Color,
    muted: Color,
    background: Color,
    card: Color,
    border: Color,
    accent: Color,
};

pub const Light: Colors = .{
    .text = .hex("#141414"),
    .muted = .hex("#6B6B6B"),
    .background = .hex("#F4F3EF"),
    .card = .white,
    .border = .hex("#D8D6CF"),
    .accent = .hex("#D9391E"),
};

pub const Dark: Colors = .{
    .text = .hex("#ECECEC"),
    .muted = .hex("#8C8C8C"),
    .background = .hex("#121212"),
    .card = .hex("#1C1C1C"),
    .border = .hex("#333333"),
    .accent = .hex("#FF5A3C"),
};
