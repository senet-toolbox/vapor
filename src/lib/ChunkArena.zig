//! The memory of one frame: allocated by moving a pointer, all given back at
//! once, and kept for the next frame.
//!
//! `std.heap.ArenaAllocator` keeps its memory too, but as one block: whenever
//! a frame needed more than the last, it frees what it has and takes a larger
//! block, which `wasm_allocator` rounds up to a power of two and never splits
//! for something else. A page of 4,000 rows had 100 MB that way. Chunks stay
//! where they are, and a frame that needs more takes one more.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;
const ChunkArena = @This();

const Chunk = struct {
    next: ?*Chunk = null,
    /// Of the whole chunk, this header included.
    size: usize,

    fn bytes(self: *Chunk) []u8 {
        return @as([*]u8, @ptrCast(self))[0..self.size];
    }
};

const chunk_alignment: Alignment = .@"16";
const header = std.mem.alignForward(usize, @sizeOf(Chunk), 16);
/// `wasm_allocator` puts a word of its own beside each allocation and rounds
/// up to a power of two, so a chunk leaves room for it.
const margin = 16;
const smallest_chunk = 64 * 1024;
const largest_chunk = 1024 * 1024;

backing: Allocator,
first: ?*Chunk = null,
current: ?*Chunk = null,
/// How much of the current chunk is taken.
used: usize = 0,

pub fn init(backing: Allocator) ChunkArena {
    return .{ .backing = backing };
}

/// Frees every chunk.
pub fn deinit(self: *ChunkArena) void {
    var next = self.first;
    while (next) |chunk| {
        next = chunk.next;
        self.backing.rawFree(chunk.bytes(), chunk_alignment, @returnAddress());
    }
    self.* = .init(self.backing);
}

/// Takes back everything allocated, keeping the chunks.
pub fn reset(self: *ChunkArena) void {
    self.current = self.first;
    self.used = header;
}

/// The size of all chunks.
pub fn capacity(self: *const ChunkArena) usize {
    var total: usize = 0;
    var next = self.first;
    while (next) |chunk| : (next = chunk.next) total += chunk.size;
    return total;
}

pub fn allocator(self: *ChunkArena) Allocator {
    return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
}

fn take(self: *ChunkArena, chunk: *Chunk, len: usize, alignment: Alignment) ?[*]u8 {
    const base = @intFromPtr(chunk);
    const start = alignment.forward(base + self.used) - base;
    if (start > chunk.size or len > chunk.size - start) return null;
    self.used = start + len;
    return chunk.bytes().ptr + start;
}

fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, return_address: usize) ?[*]u8 {
    const self: *ChunkArena = @ptrCast(@alignCast(ctx));
    if (self.current) |chunk| {
        if (self.take(chunk, len, alignment)) |ptr| return ptr;
        // The chunks after this one are free: it goes into the first of them
        // it fits. One it doesn't fit is passed over until the next reset.
        while (self.current.?.next) |next| {
            self.current = next;
            self.used = header;
            if (self.take(next, len, alignment)) |ptr| return ptr;
        }
    }
    const last = self.current;
    const least = std.math.add(usize, len, header + alignment.toByteUnits() + margin) catch return null;
    const wanted = @max(least, if (last) |chunk| @min((chunk.size + margin) * 2, largest_chunk) else smallest_chunk);
    const size = (std.math.ceilPowerOfTwo(usize, wanted) catch return null) - margin;
    const memory = self.backing.rawAlloc(size, chunk_alignment, return_address) orelse return null;
    const chunk: *Chunk = @ptrCast(@alignCast(memory));
    chunk.* = .{ .size = size };
    if (last) |previous| previous.next = chunk else self.first = chunk;
    self.current = chunk;
    self.used = header;
    return self.take(chunk, len, alignment);
}

/// Grows or shrinks the last allocation in place, as a list being filled asks.
fn resize(ctx: *anyopaque, memory: []u8, _: Alignment, new_len: usize, _: usize) bool {
    const self: *ChunkArena = @ptrCast(@alignCast(ctx));
    const chunk = self.current orelse return false;
    const start = @intFromPtr(memory.ptr) -% @intFromPtr(chunk);
    if (start >= chunk.size or start + memory.len != self.used) return new_len <= memory.len;
    if (new_len > chunk.size - start) return false;
    self.used = start + new_len;
    return true;
}

fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, return_address: usize) ?[*]u8 {
    return if (resize(ctx, memory, alignment, new_len, return_address)) memory.ptr else null;
}

fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, return_address: usize) void {
    _ = resize(ctx, memory, alignment, 0, return_address);
}

test "a frame's memory is kept, and used again from the start" {
    var arena: ChunkArena = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const first = try a.alloc(u8, 100);
    for (0..2000) |i| @memset(try a.alloc(u8, 100 + i % 7), 1);
    const grown = arena.capacity();
    try std.testing.expect(grown > 200_000);

    for (0..3) |_| {
        arena.reset();
        try std.testing.expectEqual(first.ptr, (try a.alloc(u8, 100)).ptr);
        for (0..2000) |i| @memset(try a.alloc(u8, 100 + i % 7), 2);
        try std.testing.expectEqual(grown, arena.capacity());
    }
}

test "allocations are aligned, apart, and as large as asked" {
    var arena: ChunkArena = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    for (0..2) |_| {
        arena.reset();
        const byte = try a.create(u8);
        const wide = try a.alignedAlloc(u8, .@"64", 10);
        const huge = try a.alloc(u64, 400_000);
        const after = try a.create(u32);
        byte.* = 7;
        after.* = 9;
        @memset(wide, 1);
        @memset(huge, 0);
        try std.testing.expect(std.mem.isAligned(@intFromPtr(wide.ptr), 64));
        try std.testing.expectEqual(7, byte.*);
        try std.testing.expectEqual(9, after.*);
        try std.testing.expectEqual(1, wide[9]);
    }
}

test "a list being filled grows in place" {
    var arena: ChunkArena = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var list: std.ArrayList(u32) = .empty;
    try list.append(a, 0);
    const start = list.items.ptr;
    for (1..5000) |i| try list.append(a, @intCast(i));
    try std.testing.expectEqual(start, list.items.ptr);
    for (list.items, 0..) |value, i| try std.testing.expectEqual(i, value);

    // Something else after it: now it has to move, and keeps what it holds.
    _ = try a.create(u32);
    for (5000..20000) |i| try list.append(a, @intCast(i));
    for (list.items, 0..) |value, i| try std.testing.expectEqual(i, value);
}
