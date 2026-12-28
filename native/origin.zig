//! The `Origin` header, which a browser adds to requests and macOS does not.

const std = @import("std");

/// The origin of a page at `url`, as a browser writes it in the `Origin` header:
/// in lower case, without a user, a path or the scheme's own port.
pub fn originOf(buffer: []u8, url: []const u8) ?[]const u8 {
    const scheme_end = std.mem.indexOf(u8, url, "://") orelse return null;
    const rest = url[scheme_end + 3 ..];
    var host = rest[0 .. std.mem.indexOfAny(u8, rest, "/?#") orelse rest.len];
    if (std.mem.lastIndexOfScalar(u8, host, '@')) |at| host = host[at + 1 ..];
    const scheme = url[0..scheme_end];
    const port = if (std.ascii.eqlIgnoreCase(scheme, "https")) ":443" else ":80";
    if (std.mem.endsWith(u8, host, port)) host = host[0 .. host.len - port.len];
    if (host.len == 0) return null;
    const written = std.fmt.bufPrint(buffer, "{s}://{s}", .{ scheme, host }) catch return null;
    return std.ascii.lowerString(buffer, written);
}

test originOf {
    var buffer: [64]u8 = undefined;
    const equal = std.testing.expectEqualStrings;
    try equal("https://example.com", originOf(&buffer, "https://Example.com/api?q=a@b").?);
    try equal("https://example.com", originOf(&buffer, "HTTPS://me:pass@example.com:443").?);
    try equal("http://localhost:8080", originOf(&buffer, "http://localhost:8080/").?);
    try equal("http://[::1]:8080", originOf(&buffer, "http://[::1]:8080/x").?);
    try equal("https://example.com:80", originOf(&buffer, "https://example.com:80").?);
    try std.testing.expectEqual(null, originOf(&buffer, "/api"));
    try std.testing.expectEqual(null, originOf(&buffer, "http:///api"));
}
