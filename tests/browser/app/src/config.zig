pub const IconTokens = struct {
    web: ?[]const u8 = null,
    svg: ?[]const u8 = null,
    letter: ?[]const u8 = null,
    pub const motherboard = &IconTokens{ .web = "bi bi-motherboard", .svg = "\u{f0e8}" };
    pub const square = IconTokens{ .letter = "\u{f425}" };
    pub const none = IconTokens{ .letter = "A" };
};
