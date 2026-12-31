//! Diffs a render's tree against the previous one and marks nodes added,
//! changed or removed.

const std = @import("std");
const UIContext = @import("UITree.zig");
const Vapor = @import("vapor.zig");
const UINode = @import("UITree.zig").UINode;
const KeyGenerator = @import("key.zig").KeyGenerator;
const HashedKeyMap = @import("abstractions.zig").HashedKeyMap;

/// Diffs the new render tree against the old one, marking nodes dirty, added or
/// removed for the runtime.
pub fn reconcile(old_ctx: *UIContext, new_ctx: *UIContext) void {
    if (old_ctx.root == null or new_ctx.root == null) {
        return;
    }

    traverseNodes(old_ctx.root.?, new_ctx.root.?);
}

/// What `node` is matched by.
fn identity(node: *const UINode) u64 {
    return if (node.key != 0) node.key else KeyGenerator.keyOf(node.uuid);
}

fn same(a: *const UINode, b: *const UINode) bool {
    return identity(a) == identity(b);
}

/// Has the runtime check the places of `node`'s children.
fn markChildrenChanged(node: *UINode) void {
    node.children_changed = true;
    Vapor.has_dirty = true;
    var next: ?*UINode = node;
    while (next) |ancestor| : (next = ancestor.parent) {
        if (ancestor.subtree_dirty) return;
        ancestor.subtree_dirty = true;
    }
}

fn add(node: *UINode) void {
    node.state_type = .added;
    Vapor.markChildrenDirty(node);
}

fn remove(node: *UINode, index: usize) void {
    Vapor.Animation.removal_queue.enqueue(node, index) catch |err| {
        Vapor.report.err("Could not remove element {s}: {any}", .{ node.uuid, err });
    };
}

/// Matches the children of a node with those it had, by identity.
fn reconcileChildren(old_node: *UINode, new_node: *UINode) void {
    var old = old_node.first_child;
    var new = new_node.first_child;

    // Most renders: the same children in the same order.
    var index: usize = 0;
    while (old != null and new != null and same(old.?, new.?)) : (index += 1) {
        traverseNodes(old.?, new.?);
        old = old.?.next_sibling;
        new = new.?.next_sibling;
    }
    if (old == null and new == null) return;

    markChildrenChanged(new_node);
    if (old == null) {
        while (new) |node| : (new = node.next_sibling) {
            if (index == 0) Vapor.markChildrenDirty(node) else add(node);
        }
        return;
    }
    if (new == null) {
        while (old) |node| : ({
            old = node.next_sibling;
            index += 1;
        }) remove(node, index);
        return;
    }
    reconcileRest(old.?, old_node.children_count - index, new.?, new_node.children_count - index, index);
}

/// Matches the children from the first that differs on.
fn reconcileRest(first_old: *UINode, old_count: usize, first_new: *UINode, new_count: usize, first_index: usize) void {
    const allocator = Vapor.arena(.frame);
    const old_items = childArray(allocator, first_old, old_count);
    const new_items = childArray(allocator, first_new, new_count);

    var old_end = old_items.len;
    var new_end = new_items.len;
    while (old_end > 0 and new_end > 0 and same(old_items[old_end - 1], new_items[new_end - 1])) {
        old_end -= 1;
        new_end -= 1;
        traverseNodes(old_items[old_end], new_items[new_end]);
    }

    // The old ones not found again yet.
    var left: HashedKeyMap(u64, *UINode) = .init(allocator);
    left.ensureTotalCapacity(@intCast(old_end)) catch @panic("vapor: out of memory comparing renders");
    for (old_items[0..old_end]) |node| left.putAssumeCapacity(identity(node), node);

    for (new_items[0..new_end]) |node| {
        if (left.fetchRemove(identity(node))) |found| traverseNodes(found.value, node) else add(node);
    }
    if (left.count() == 0) return;
    for (old_items[0..old_end], first_index..) |node, index| {
        if (left.get(identity(node)) == node) remove(node, index);
    }
}

fn childArray(allocator: std.mem.Allocator, first: *UINode, count: usize) []*UINode {
    const items = allocator.alloc(*UINode, count) catch @panic("vapor: out of memory comparing renders");
    var child: ?*UINode = first;
    for (items) |*item| {
        item.* = child.?;
        child = child.?.next_sibling;
    }
    return items;
}

// --- Main Reconciler Function ---
/// Compares one old/new node pair and recurses into their children.
pub fn traverseNodes(old_node: *UINode, new_node: *UINode) void {
    // --- 1. Reconcile current node properties ---
    const changed = (new_node.finger_print != old_node.finger_print);
    new_node.style_changed = (new_node.style_hash != old_node.style_hash);
    new_node.props_changed = (new_node.props_hash != old_node.props_hash);
    new_node.hooks_changed = (new_node.hooks_hash != old_node.hooks_hash);
    if (new_node.props_changed) {
        const old_handlers = old_node.event_handlers;
        const new_handlers = new_node.event_handlers;
        if (old_handlers) |old_h| {
            if (new_handlers) |new_h| {
                // Remove old handlers whose type isn't in the new set
                for (old_h.handlers.items) |old_handler| {
                    const still_exists = for (new_h.handlers.items) |new_handler| {
                        if (old_handler.event_type == new_handler.event_type) break true;
                    } else false;
                    if (!still_exists) {
                        _ = Vapor.removeElementEventListener(old_node, old_handler.event_type);
                    }
                }
            } else {
                // No new handlers at all, remove everything
                for (old_h.handlers.items) |old_handler| {
                    _ = Vapor.removeElementEventListener(old_node, old_handler.event_type);
                }
            }
        }
    }

    // The runtime runs these hooks by the id it has for the element.
    const hooks_moved = new_node.on_callbacks[1] != old_node.on_callbacks[1] or new_node.on_callbacks[2] != old_node.on_callbacks[2];

    // A place among its siblings is not the node's own: `children_changed`
    // on its parent covers it.
    if (changed or hooks_moved or new_node.layer != old_node.layer or !same(old_node, new_node) or Vapor.rerender_everything) {
        new_node.markDirty();
        Vapor.has_dirty = true;
    }
    if (Vapor.rerender_everything) markChildrenChanged(new_node);

    // --- 2. Reconcile children ---
    //
    // Children are matched on their key. For a child that never called
    // `.id()`, `KeyGenerator.generateKey` derives that key from the node's
    // position, so moving it changes its identity and the diff sees a
    // delete plus an insert rather than a move. Since removals are deferred
    // through the animation queue while additions apply immediately, both
    // copies are briefly live — the "duplicated button on switch toggle".
    //
    // `.id()` fixes this: the key is the id's, so identity survives the move.
    // Callers with reorderable lists are expected to use it. See the two
    // tests "keyed diff cannot recognise a node that moved" and "a caller-set
    // id survives a move".
    reconcileChildren(old_node, new_node);
}
