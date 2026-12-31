//! Allocator-carrying wrappers around std's unmanaged MemoryPool and
//! AutoHashMap.

const std = @import("std");

/// The context for maps whose keys are hashes already. `AutoHashMap` hashes
/// them again with Wyhash, whose 128-bit multiplications wasm has no
/// instruction for, and a render does several lookups for every element.
pub fn HashedKeyContext(comptime K: type) type {
    return struct {
        pub fn hash(_: @This(), key: K) u64 {
            const mixed = @as(u64, key) *% 0x9E3779B97F4A7C15;
            return mixed ^ (mixed >> 32);
        }
        pub fn eql(_: @This(), a: K, b: K) bool {
            return a == b;
        }
    };
}

/// An `AutoHashMap` for keys that are hashes already.
pub fn HashedKeyMap(comptime K: type, comptime V: type) type {
    return std.HashMap(K, V, HashedKeyContext(K), std.hash_map.default_max_load_percentage);
}

// Wrapper that pairs an unmanaged MemoryPool with its allocator
/// A `std.heap.MemoryPool` that keeps its allocator.
pub fn ManagedMemoryPool(comptime T: type) type {
    return struct {
        pool: std.heap.MemoryPool(T) = .empty,
        allocator: std.mem.Allocator,

        const Self = @This();

        /// An empty pool using `allocator`.
        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        /// Frees every item.
        pub fn deinit(self: *Self) void {
            self.pool.deinit(self.allocator);
        }

        /// A new item.
        pub fn create(self: *Self) std.mem.Allocator.Error!*T {
            return self.pool.create(self.allocator);
        }

        /// Returns an item from `create` to the pool.
        pub fn destroy(self: *Self, ptr: *T) void {
            // The pool over-aligns its items; `ptr` came from `create`, so it
            // carries that alignment even though `*T` does not say so.
            self.pool.destroy(@alignCast(ptr));
        }
    };
}

// Wrapper that pairs an unmanaged AutoHashMap with its allocator
/// An unmanaged hash map, for keys that are hashes already, that keeps its allocator.
pub fn ManagedAutoHashMap(comptime K: type, comptime V: type) type {
    return struct {
        const Map = std.HashMapUnmanaged(K, V, HashedKeyContext(K), std.hash_map.default_max_load_percentage);

        map: Map = .empty,
        allocator: std.mem.Allocator,

        const Self = @This();

        /// An empty map using `allocator`.
        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        /// Frees the map.
        pub fn deinit(self: *Self) void {
            self.map.deinit(self.allocator);
        }

        /// Inserts or replaces `key`.
        pub fn put(self: *Self, key: K, value: V) std.mem.Allocator.Error!void {
            return self.map.put(self.allocator, key, value);
        }

        /// The value for `key`.
        pub fn get(self: *Self, key: K) ?V {
            return self.map.get(key);
        }

        /// Pointer to the value for `key`.
        pub fn getPtr(self: *Self, key: K) ?*V {
            return self.map.getPtr(key);
        }

        /// Removes `key`; returns whether it was there.
        pub fn remove(self: *Self, key: K) bool {
            return self.map.remove(key);
        }

        /// Removes `key` and returns its entry, if present.
        pub fn fetchRemove(self: *Self, key: K) ?Map.KV {
            return self.map.fetchRemove(key);
        }

        /// Whether `key` is present.
        pub fn contains(self: *Self, key: K) bool {
            return self.map.contains(key);
        }

        /// Number of entries.
        pub fn count(self: *Self) usize {
            return self.map.count();
        }
        /// Iterates over the entries.
        pub fn iterator(self: *Self) Map.Iterator {
            return self.map.iterator();
        }
        /// Removes every entry, keeping the memory.
        pub fn clearRetainingCapacity(self: *Self) void {
            self.map.clearRetainingCapacity();
        }
    };
}
