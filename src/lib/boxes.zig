//! Where a builder keeps the large parts of an element's style: its `Visual`,
//! its hover and focus styles, its per-screen-size overrides, its ARIA
//! attributes. Most elements set none of them, and every builder call copies
//! the builder, so it holds a pointer to a box instead of the values.
//!
//! A builder stands for one element, so its calls fill the same box in place.
//! Finishing the element (`.end()`, `.children()`) puts the box back, and the
//! next element takes it: a page needs only as many boxes as it has elements
//! open at once.

const std = @import("std");
const types = @import("types.zig");
const Vapor = @import("vapor.zig");
const Accessibility = @import("accessibility.zig").Accessibility;

/// Bumped whenever frame memory is reset, which takes the free boxes with it.
pub var generation: u32 = 0;

/// Boxes for values of `T`, in the current frame's memory.
fn Boxes(comptime T: type) type {
    return struct {
        const Self = @This();
        const Slot = union { value: T, next: ?*Slot };

        free: ?*Slot = null,
        generation: u32 = 0,

        /// A box holding `T`'s defaults.
        pub fn take(self: *Self) *T {
            if (self.generation != generation) {
                self.generation = generation;
                self.free = null;
            }
            const slot = self.free orelse Vapor.arena(.frame).create(Slot) catch
                @panic("vapor: out of memory for an element's style");
            if (self.free != null) self.free = slot.next;
            slot.* = .{ .value = .{} };
            return &slot.value;
        }

        /// Gives a box back.
        pub fn put(self: *Self, box: *T) void {
            if (self.generation != generation) return;
            const slot: *Slot = @alignCast(@fieldParentPtr("value", box));
            slot.* = .{ .next = self.free };
            self.free = slot;
        }
    };
}

pub var visuals: Boxes(types.Visual) = .{};
pub var interactives: Boxes(types.Interactive) = .{};
pub var responsives: Boxes(types.Responsive) = .{};
pub var accessibilities: Boxes(Accessibility) = .{};
