//! Sizes and positions: `Size`, `Sizing`, `Pos`.

const types = @import("../types.zig");
const isMobile = @import("../utils.zig").isMobile;

pub const Direction = enum(u8) {
    column = 0,
    row = 1,
};

pub const SizingType = enum(u8) {
    none,
    fit,
    grow,
    percent,
    fixed,
    elastic,
    elastic_percent,
    clamp_px,
    clamp_percent,
    min_max_vp,
    auto,
    top,
    bottom,
    left,
    right,
    min_px,
    min_percent,
    max_px,
    max_percent,
    vp,
};

// Make it a tagged union by adding an enum
pub const SizingConstraint = packed struct {
    min: f32 = 0,
    max: f32 = 0,
    preferred: f32 = 0,
};

/// A `min-` or `max-` bound on a width or height, beside the size itself.
pub const Bound = packed struct {
    value: f32 = 0,
    unit: Unit = .none,

    pub const Unit = enum(u2) { none, px, percent };

    /// Whether it is set, and not to 0.
    pub fn isAbove0(self: Bound) bool {
        return self.unit != .none and self.value > 0;
    }

    /// `.px(n)` or `.percent(n)` as a bound; null for any other sizing.
    pub fn from(sizing: Sizing) ?Bound {
        return switch (sizing.type) {
            .fixed => .{ .value = sizing.size.min, .unit = .px },
            .percent => .{ .value = sizing.size.min, .unit = .percent },
            else => null,
        };
    }
};

pub const Size = packed struct {
    width: Sizing = .{},
    height: Sizing = .{},
    /// Set by `.minWidth`, `.maxWidth`, `.minHeight` and `.maxHeight`, and
    /// kept beside `width` and `height` rather than in place of them.
    min_width: Bound = .{},
    max_width: Bound = .{},
    min_height: Bound = .{},
    max_height: Bound = .{},
    pub const full = Size{ .width = .percent(100), .height = .percent(100) };
    pub const expand = Size{ .width = .expand, .height = .expand };
    /// `size` pixels wide and high.
    pub fn squarePx(size: f32) Size {
        return .{
            .width = .px(size),
            .height = .px(size),
        };
    }
    /// `size` percent of the parent's width and height.
    pub fn squarePercent(size: f32) Size {
        return .{
            .width = .percent(size),
            .height = .percent(size),
        };
    }

    /// Creates a height sizing
    pub fn h(size: Sizing) Size {
        return .{
            .height = size,
        };
    }
    /// Creates a width sizing
    pub fn w(size: Sizing) Size {
        return .{
            .width = size,
        };
    }
    /// Creates a height and width sizing
    pub fn hw(height: Sizing, width: Sizing) Size {
        return .{
            .width = width,
            .height = height,
        };
    }
    /// Creates a height and width sizing with pixel values
    pub fn hwPx(height: f32, width: f32) Size {
        return .{
            .width = .px(width),
            .height = .px(height),
        };
    }
    /// Creates a height and width sizing with percent values
    pub fn hwPercent(height: f32, width: f32) Size {
        return .{
            .width = .percent(width),
            .height = .percent(height),
        };
    }
};

pub const Sizing = packed struct {
    size: SizingConstraint = .{},
    type: SizingType = .none,

    pub const grow = Sizing{ .type = .grow, .size = .{ .min = 0, .max = 0 } };
    pub const expand = Sizing{ .type = .grow, .size = .{ .min = 0, .max = 0 } };
    pub const auto = Sizing{ .type = .auto, .size = .{ .min = 0, .max = 0 } };
    pub const fit = Sizing{ .type = .fit, .size = .{ .min = 0, .max = 0 } };
    pub const full = percent(100);

    /// `size` pixels, and a share of the room left over; less when there is
    /// not enough. In a row with `.wrap(.wrap)`, an element that does not fit
    /// at this size goes to the next line. CSS `flex: 1 1 <size>px`.
    ///
    /// It is for the direction the parent lays out in: a width in a row, a
    /// height in a column. In the other one it fills the parent, as `.grow`
    /// does.
    pub fn growFrom(size: f32) Sizing {
        return growShare(1, size);
    }

    /// `growFrom`, with `share` parts of the room left over: beside an element
    /// with one, `growShare(2, 220)` gets twice as much of it.
    pub fn growShare(share: f32, size: f32) Sizing {
        return .{ .type = .grow, .size = .{ .min = size, .max = size, .preferred = share } };
    }

    /// The size of its content, and a share of the room left over; less when
    /// there is not enough. CSS `flex: 1 1 auto`.
    pub const growFromContent = growFrom(from_content);
    /// No size is negative.
    const from_content = -1;

    /// Internal: what `growFrom` and `growShare` were given. The size is null
    /// for the content's.
    pub const Start = struct { size: ?f32, share: f32 };

    /// Internal: null for every other sizing, `.grow` included.
    pub fn grownFrom(self: Sizing) ?Start {
        if (self.type != .grow or self.size.preferred == 0) return null;
        return .{ .size = if (self.size.min < 0) null else self.size.min, .share = self.size.preferred };
    }

    /// A fixed length in pixels.
    pub fn px(size: f32) Sizing {
        return .{ .type = .fixed, .size = .{
            .min = size,
            .max = size,
        } };
    }

    /// A length in viewport units (`vw` for widths, `vh` for heights).
    pub fn vp(size: f32) Sizing {
        return .{ .type = .vp, .size = .{
            .min = size,
            .max = size,
        } };
    }

    /// Free to size itself between `min` and `max` pixels.
    pub fn elastic(min: f32, max: f32) Sizing {
        return .{ .type = .elastic, .size = .{
            .min = min,
            .max = max,
        } };
    }

    /// A percentage of the parent's size.
    pub fn percent(size: f32) Sizing {
        return .{ .type = .percent, .size = .{
            .min = size,
            .max = size,
        } };
    }

    /// Between `min` and `max` viewport units.
    pub fn minMaxVp(min: f32, max: f32) Sizing {
        return .{ .type = .min_max_vp, .size = .{
            .min = min,
            .max = max,
        } };
    }

    /// `mobile` percent below 768px, `desktop` percent above.
    pub fn mobileDesktopPercent(mobile: f32, desktop: f32) Sizing {
        if (isMobile()) {
            return .{ .type = .percent, .size = .{
                .min = mobile,
                .max = mobile,
            } };
        }
        return .{ .type = .percent, .size = .{
            .min = desktop,
            .max = desktop,
        } };
    }
    //
    /// `mobile` on mobile, `desktop` otherwise, decided when the style is built.
    pub fn mobileDesktop(mobile: Sizing, desktop: Sizing) Sizing {
        if (isMobile()) {
            return mobile;
        } else {
            return desktop;
        }
    }

    /// Between `min` and `max` in `unit`. With `.percent` this is CSS
    /// `clamp(min, preferred, max)`; with `.px` the element sizes to its
    /// content between the bounds and `preferred` is ignored.
    pub fn clamp(min: f32, preferred: f32, max: f32, unit: types.SizingUnit) Sizing {
        switch (unit) {
            .px => return .{ .type = .clamp_px, .size = .{ .min = min, .max = max, .preferred = preferred } },
            .percent => return .{ .type = .clamp_percent, .size = .{ .min = min, .max = max, .preferred = preferred } },
        }
    }
};

pub const PosType = enum(u8) {
    fit = 0,
    grow = 1,
    percent = 2,
    fixed = 3,
};

pub const Pos = packed struct {
    type: SizingType = .none,
    value: f32 = 0,

    pub const grow = Pos{ .type = .grow, .value = 0 };
    /// An offset in pixels.
    pub fn px(pos: f32) Pos {
        return .{ .type = .fixed, .value = pos };
    }

    /// An offset as a percentage of the containing block.
    pub fn percent(pos: f32) Pos {
        return .{ .type = .percent, .value = pos };
    }

    /// `mobile` percent on mobile, `desktop` percent otherwise.
    pub fn mobileDesktopPercent(mobile: f32, desktop: f32) Pos {
        if (isMobile()) {
            return .{ .type = .percent, .value = mobile };
        }
        return .{ .type = .percent, .value = desktop };
    }
    //
    /// `mobile` on mobile, `desktop` otherwise.
    pub fn mobileDesktop(mobile: Pos, desktop: Pos) Pos {
        if (isMobile()) {
            return mobile;
        } else {
            return desktop;
        }
    }
};

pub const SizeType = enum(u8) {
    percent,
    deg,
    px,
    scale,
    none,
};
