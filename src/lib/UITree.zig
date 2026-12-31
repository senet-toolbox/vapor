//! The UINode tree a render builds: node layout, child iteration, the open
//! node stack the builders push to, and the per-route UI context.

const std = @import("std");
const Vapor = @import("vapor.zig");
const KeyGenerator = @import("key.zig").KeyGenerator;
const utils = @import("utils.zig");
const hashKey = utils.hashKey;
const Writer = @import("Writer.zig");
const Packer = @import("packer.zig");
const ClassType = @import("class_cache.zig").ClassType;
const Configuration = @import("configuration.zig");
const Accessibility = @import("accessibility.zig").Accessibility;
const Abstractions = @import("abstractions.zig");

const ManagedMemoryPool = Abstractions.ManagedMemoryPool;

const types = @import("types.zig");

pub const Item = struct {
    ptr: ?*UINode,
    next: ?*Item = null,
};

const Style = types.Style;
const EType = types.ElementType;
const RenderCommand = types.RenderCommand;
const ElemDecl = types.ElementDeclaration;
const Direction = types.Direction;
const HooksIds = types.HooksIds;
const InputParams = types.InputParams;

pub const PackedFieldPtrs = struct {
    visual_ptr: ?*const types.PackedVisual = null,
    layout_ptr: ?*const types.PackedLayout = null,
    position_ptr: ?*const types.PackedPosition = null,
    margins_paddings_ptr: ?*const types.PackedMarginsPaddings = null,
    animations_ptr: ?*const types.PackedAnimations = null,
    interactive_ptr: ?*const types.PackedInteractive = null,
    transforms_ptr: ?*const types.PackedTransforms = null,
    responsive_ptr: ?*const types.PackedResponsive = null,
    target_ptr: ?*const types.PackedVisual = null,
};

pub var ui_nodes: []UINode = undefined;
pub const UIContext = @This();
root: ?*UINode = null,
current_parent: ?*UINode = null,
stack: ?*Item = null,
root_stack_ptr: ?*Item = null,
node_pool: ManagedMemoryPool(UINode),
memory_pool: ManagedMemoryPool(Item),
current_offset: f32 = 0,
ui_tree: ?*CommandsTree = null,

pub const CommandsTree = struct {
    node: *RenderCommand,
    children: std.ArrayListUnmanaged(*CommandsTree) = undefined,
};

pub const UINode = struct {
    dirty: bool = false,
    parent: ?*UINode = null,
    type: EType = EType.FlexBox,
    text: ?[]const u8 = null,
    uuid: []const u8 = "",
    uuid_buf: [32]u8 = undefined,
    href: ?[]const u8 = null,
    src: ?[]const u8 = null,
    index: usize = 0,
    hooks: HooksIds = .{},
    text_field_params: ?*types.TextFieldParams = null,
    event_type: ?types.EventType = null,
    state_type: types.StateType = .pure,
    aria_label: ?[]const u8 = null,
    alt: ?[]const u8 = null,
    class: ?[]const u8 = null,
    animation_exit: ?[]const u8 = null,
    packed_field_ptrs: ?PackedFieldPtrs = null, // TODO: This is 28 bytes
    children_count: usize = 0,
    finger_print: u32 = 0,
    subtree_hash: u32 = 0,
    style_hash: u32 = 0,
    style_changed: bool = false,
    props_hash: u32 = 0,
    props_changed: bool = false,
    hooks_hash: u32 = 0,
    hooks_changed: bool = false,
    /// The element's identity: what the reconciler matches it by, and what its
    /// callbacks are stored under. See `KeyGenerator`; 0 before it has an id.
    key: u64 = 0,
    /// Set on every ancestor of a dirty node, so the runtime can pass over the
    /// parts of the page a render left alone.
    subtree_dirty: bool = false,
    /// Children were added, removed or moved: their places need checking.
    children_changed: bool = false,
    level: ?u8 = null,
    video: ?*const types.Video = null,
    event_handlers: ?*Vapor.EventHandlers = null,
    on_hover: bool = false,
    on_leave: bool = false,
    name: ?[]const u8 = null,
    /// Whether either of the two below is set, for the runtime.
    accessibility: bool = false,
    aria: ?*const Accessibility = null,
    /// `.attribute` pairs, written beside the ARIA attributes.
    attributes: ?[]const types.Attribute = null,
    direction: Direction = .row,
    column_count: ?u8 = null,
    spacing: ?u8 = null,

    first_child: ?*UINode = null, // "child" in React terms
    next_sibling: ?*UINode = null, // "sibling" in React terms
    last_child: ?*UINode = null, // +4 bytes, but O(1) append
    hover_style_fields: ?*[]const types.StyleFields = null,
    inlineStyle: ?[]const u8 = null,
    style_hashes: [10]u32 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, // Direct access, no hashmap
    can_have_children: bool = true,
    // mount, update, destroy, unknown, resizer,
    on_callbacks: [5]u32 = [5]u32{ 0, 0, 0, 0, 0 },
    morph: bool = false,
    prev_uuid: []const u8 = "", // the uuid this node had in the DOM before this frame
    uuid_changed: bool = false, // DOM needs a rename / re-id
    unkeyed_child_count: usize = 0,
    /// True once `.id()` or `.src()` has replaced the generated uuid. The
    /// unkeyed slot taken by `setUUID` is refunded on the first override only;
    /// refunding twice would renumber every later sibling, or underflow.
    uuid_is_user_set: bool = false,

    // uuid
    identity_hash: u32 = 0,
    content_hash: u32 = 0,
    structural_hash: u32 = 0,
    layer: Vapor.Types.Layers = .none,
    target: ?[]const u8 = null,
    cycle: bool = true,

    /// Marks this node as one the runtime has to update.
    pub fn markDirty(self: *UINode) void {
        self.dirty = true;
        var ancestor = self.parent;
        while (ancestor) |node| : (ancestor = node.parent) {
            if (node.subtree_dirty) return;
            node.subtree_dirty = true;
        }
    }

    /// Add a child to this node (prepends - O(1))
    /// Note: Children will be in reverse order of insertion
    pub fn addChild(parent: *UINode, child: *UINode) void {
        child.parent = parent;
        child.next_sibling = parent.first_child;
        parent.first_child = child;
        parent.children_count += 1;
    }

    /// Appends `child` as the last child of `parent`.
    pub fn appendChild(parent: *UINode, child: *UINode) void {
        child.parent = parent;
        child.next_sibling = null;
        parent.children_count += 1;

        if (parent.last_child) |last| {
            last.next_sibling = child;
        } else {
            parent.first_child = child;
        }
        parent.last_child = child;
    }

    /// Get the next child (for iteration)
    /// Usage:
    ///   var child = node.first_child;
    ///   while (child) |c| {
    ///       // process c
    ///       child = c.nextChild();
    ///   }
    pub fn nextChild(self: *UINode) ?*UINode {
        return self.next_sibling;
    }

    /// Get child by index - O(n)
    /// Returns null if index is out of bounds
    pub fn childAt(self: *UINode, target_index: usize) ?*UINode {
        var current = self.first_child;
        var i: usize = 0;

        while (current) |child| {
            if (i == target_index) {
                return child;
            }
            i += 1;
            current = child.next_sibling;
        }

        return null;
    }

    /// Returns the unkeyed numbering slot that `setUUID` took for this node.
    ///
    /// Children without an explicit id are named from a running count of their
    /// unkeyed siblings. When a caller overrides the uuid with `.id()` or
    /// `.src()` the node stops being unkeyed, so its slot goes back and later
    /// siblings keep the names they already had.
    ///
    /// Only the first override refunds. `.src(...).id(...)`, or two `.id()`
    /// calls, would otherwise decrement twice for one slot — renumbering every
    /// later sibling, and underflowing the usize once the count reaches zero.
    pub fn refundUnkeyedSlot(self: *UINode) void {
        if (self.uuid_is_user_set) return;
        self.uuid_is_user_set = true;
        if (self.uuid.len == 0) return; // setUUID has not run; nothing was taken
        const parent = self.parent orelse return;
        if (parent.unkeyed_child_count == 0) return;
        parent.unkeyed_child_count -= 1;
    }

    /// Iterator for convenient for-loop syntax
    /// Usage:
    ///   for (node.children()) |child| {
    ///       // process child
    ///   }
    pub fn children(self: *UINode) ChildIterator {
        return .{ .current = self.first_child };
    }

    pub const ChildIterator = struct {
        current: ?*UINode,

        /// The next child, or `null` after the last.
        pub fn next(self: *ChildIterator) ?*UINode {
            const node = self.current orelse return null;
            self.current = node.next_sibling;
            return node;
        }
    };
};

/// A new node allocated from the frame arena, attached to `parent`.
pub fn init(_: *UIContext, parent: ?*UINode, etype: EType) !*UINode {
    const node = Vapor.frame_arena.nodeAlloc() orelse return error.NodeAllocFailed;
    Vapor.frame_arena.incrementNodeCount();
    node.* = .{
        .parent = parent,
        .type = etype,
    };
    return node;
}

/// initContext initializes the UIContext and its associated memory pools
pub fn initContext(ui_ctx: *UIContext) !void {
    const allocator = Vapor.arena(.frame);
    ui_ctx.* = .{
        .node_pool = ManagedMemoryPool(UINode).init(allocator),
        .memory_pool = ManagedMemoryPool(Item).init(allocator),
    };

    // Either change the init function to return a pointer directly
    const node_ptr = try ui_ctx.init(null, EType.Block);
    node_ptr.uuid = "fabric_root_id";
    node_ptr.key = KeyGenerator.keyOf(node_ptr.uuid);
    node_ptr.dirty = false;
    ui_ctx.root = node_ptr;
    const item: *Item = try ui_ctx.memory_pool.create();
    item.* = .{
        .ptr = node_ptr,
    };
    ui_ctx.root_stack_ptr = item;
    ui_ctx.stack = item;
}

/// Does nothing: nodes live in the frame arena.
pub fn deinit(_: *UIContext) void {}

/// Pushes `ui_node` as the node the next elements are created inside.
pub fn stackRegister(ui_ctx: *UIContext, ui_node: *UINode) !void {
    uuid_depth += 1;
    Vapor.frame_arena.incrementItemCount();
    const item: *Item = try ui_ctx.memory_pool.create();
    const current_stack = ui_ctx.stack;
    item.* = .{
        .ptr = ui_node,
    };

    if (current_stack) |stack| {
        item.next = stack;
    }

    ui_ctx.stack = item;
}

/// Pops the innermost open node.
pub fn stackPop(ui_ctx: *UIContext) void {
    const current_stack = ui_ctx.stack orelse return;
    ui_ctx.stack = current_stack.next;
}

pub var uuid_depth: usize = 0;
fn setUUID(parent: *UINode, child: *UINode) void {
    child.index = parent.children_count - 1; // positional index for layout/whatever

    if (child.uuid.len > 0) {
        child.key = KeyGenerator.keyOf(child.uuid);
        return;
    }
    const unkeyed_index = parent.unkeyed_child_count;
    parent.unkeyed_child_count += 1;
    child.key = KeyGenerator.generateKey(child.type, parent.key, unkeyed_index);
    child.uuid = KeyGenerator.generateId(&child.uuid_buf, child.type, child.key);
}

pub var cache_count: u32 = 0;

// Open takes a current stack and adds the elements depth first search
// Open and close get called in sequence
// depth first search
/// The innermost open node.
pub fn currentNode(ui_ctx: *UIContext) ?*UINode {
    const stack = ui_ctx.stack.?;
    return stack.ptr;
}

/// Opens a child node of the current node and pushes it.
pub fn open(ui_ctx: *UIContext, elem_decl: ElemDecl) !*UINode {
    const stack = ui_ctx.stack.?;
    // Parent node
    const current_open = stack.ptr orelse @panic("vapor: a component was created outside a render function");
    var node = try ui_ctx.init(current_open, elem_decl.elem_type);
    node.level = elem_decl.level;
    node.can_have_children = elem_decl.can_have_children;

    current_open.appendChild(node);
    ui_ctx.stackRegister(node) catch |err| {
        Vapor.report.err("Could not register node {any}", .{err});
        return err;
    };

    const style = elem_decl.style;
    if (style != null and style.?.id != null) {
        node.uuid = style.?.id.?;
    }

    setUUID(current_open, node);

    if (!node.can_have_children) {
        ui_ctx.close();
    }

    return node;
}

/// Opens a node that is not linked into the tree.
pub fn openUnattached(ui_ctx: *UIContext, elem_decl: ElemDecl) !*UINode {
    const stack = ui_ctx.stack.?;
    // Parent node
    const current_open = stack.ptr orelse @panic("vapor: a component was created outside a render function");
    var node = try ui_ctx.init(current_open, elem_decl.elem_type);
    node.level = elem_decl.level;

    current_open.appendChild(node);
    uuid_depth += 1;

    const style = elem_decl.style;
    if (style != null and style.?.id != null) {
        node.uuid = style.?.id.?;
    }

    setUUID(current_open, node);

    uuid_depth -= 1;

    return node;
}

// -----------------------------------------------------------------------------
// NEW HELPER FUNCTIONS
// -----------------------------------------------------------------------------

/// Helper to pack a color union (`.Literal` or `.Thematic`) into a PackedColor struct.
fn packColor(source_color: types.Color, packed_color: *types.PackedColor) void {
    switch (source_color) {
        .Literal => |color| {
            packed_color.* = .{ .has_color = true, .color = color };
        },
        .Thematic => |token| {
            packed_color.* = .{ .has_token = true, .token = token };
        },
    }
}

pub var packed_layout: types.PackedLayout = .{};
pub var packed_position: types.PackedPosition = .{};
pub var packed_margins_paddings: types.PackedMarginsPaddings = .{};
pub var packed_visual: types.PackedVisual = .{};
pub var packed_animations: types.PackedAnimations = .{};
pub var packed_interactive: types.PackedInteractive = .{};
pub var packed_transition: types.PackedTransition = .{};
pub var packed_layer: types.PackedLayer = .{ .Grid = .{} };
pub var packed_transforms: types.PackedTransforms = .{};

var buf: [128]u8 = undefined;

const class_types = [10]ClassType{ .defined, .layout, .position, .margin_padding, .visual, .animation, .interactive, .transform, .responsive, .target_visual };

/// The style groups a node was configured with, by class index (see
/// `class_types`); unconfigured groups are 0.
fn usedGroups(field_ptrs: *const PackedFieldPtrs, hashes: [10]u32) [10]u32 {
    var used: [10]u32 = @splat(0);
    if (field_ptrs.layout_ptr != null) used[1] = hashes[1];
    if (field_ptrs.position_ptr != null) used[2] = hashes[2];
    if (field_ptrs.margins_paddings_ptr != null) used[3] = hashes[3];
    if (field_ptrs.visual_ptr != null) used[4] = hashes[4];
    if (field_ptrs.animations_ptr != null) used[5] = hashes[5];
    if (field_ptrs.interactive_ptr != null) used[6] = hashes[6];
    if (field_ptrs.transforms_ptr != null) used[7] = hashes[7];
    if (field_ptrs.responsive_ptr != null) used[8] = hashes[8];
    used[9] = hashes[9];
    return used;
}

/// Marks a node's style groups as used by this render even though it gets no
/// class (its style is the empty one), so their shared data is not evicted
/// while the node points at it.
pub fn markStyleGroups(field_ptrs: *const PackedFieldPtrs, hashes: [10]u32) void {
    markClasses(usedGroups(field_ptrs, hashes));
}

/// Marks the node's generated classes as used by this render (see ClassCache).
fn markClasses(hashes: [10]u32) void {
    for (hashes[1..], class_types[1..]) |hash, class_type| {
        if (hash == 0) continue;
        Vapor.class_cache.markUsed(hash, class_type) catch |err| {
            Vapor.report.err("class cache: could not mark a class, its rule may be removed early: {any}", .{err});
        };
    }
}

/// Sets the node's class attribute, built from its style group hashes, and
/// returns the hash of everything that went into it.
pub fn buildClassString(
    field_ptrs: *const PackedFieldPtrs,
    current_open: *UINode,
    hash_l: u32,
    hash_p: u32,
    hash_m: u32,
    hash_v: u32,
    hash_a: u32,
    hash_i: u32,
    hash_t: u32,
    hash_r: u32,
    hash_tv: u32,
    /// `.class(...)`: written first, then the generated classes.
    user_class: ?[]const u8,
    additional_classes: ?[]const u8,
) !u32 {
    const hashes = [10]u32{ 0, hash_l, hash_p, hash_m, hash_v, hash_a, hash_i, hash_t, hash_r, hash_tv };

    // The class string is cached by everything that goes into it: the group
    // hashes, the node's own classes and the edge classes.
    var combined: u32 = 0;
    inline for (hashes) |h| combined = combined *% 31 +% h;
    if (user_class) |class| combined = combined *% 31 +% std.hash.XxHash32.hash(1, class);
    if (additional_classes) |extra| combined = combined *% 31 +% std.hash.XxHash32.hash(2, extra);

    const used = usedGroups(field_ptrs, hashes);
    markClasses(used);
    // Configured again with the same style: the class string is already set.
    if (std.mem.eql(u32, &current_open.style_hashes, &used)) return combined;
    current_open.style_hashes = used;

    if (Vapor.class_cache.getClassString(combined)) |cached| {
        current_open.class = cached;
        return combined;
    }

    var writer: Writer = undefined;
    var writer_buf: [512]u8 = undefined;
    writer.init(&writer_buf);

    if (user_class) |class| {
        writer.write(class) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (field_ptrs.responsive_ptr != null and hash_r > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_r, "resp");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (field_ptrs.layout_ptr != null and hash_l > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_l, "lay");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (field_ptrs.position_ptr != null and hash_p > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_p, "pos");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (field_ptrs.margins_paddings_ptr != null and hash_m > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_m, "mapa");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (field_ptrs.visual_ptr != null and hash_v > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_v, "vis");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (field_ptrs.animations_ptr != null and hash_a > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_a, "anim");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (field_ptrs.interactive_ptr != null and hash_i > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_i, "intr");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (field_ptrs.transforms_ptr != null and hash_t > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_t, "tran");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (hash_tv > 0) {
        const common = KeyGenerator.generateHashKey(&buf, hash_tv, "t_vis");
        writer.write(common) catch return error.CouldNotAllocate;
        writer.writeByte(' ') catch return error.CouldNotAllocate;
    }

    if (writer.buffer[0..writer.pos].len == 0) return combined;

    const full_class = std.fmt.allocPrint(Vapor.arena(.frame), "{s}{s}", .{ writer.buffer[0..writer.pos], additional_classes orelse "" }) catch |err| {
        Vapor.report.err("Could not create string {any} To many classes have been created", .{err});
        return err;
    };
    // Cached for later renders; without the cache this render still works.
    current_open.class = Vapor.class_cache.putClassString(combined, full_class) catch full_class;
    return combined;
}

// TODO: Hashing the value is slow, we need to create a better hashmap system
// running a comparison on each st.mem.bytes is expensive
////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
/// NOTE: creating pointers to anyhting and then hashing will corrupt the memory, sicne the pointers are not static,
/// they will appear different during runtime, for  hashing it should always be a static pointer
pub fn configureByNode(_: *UIContext, node: ?*UINode, elem_decl: ElemDecl) *UINode {
    const ui_node = Configuration.configureByNode(node, elem_decl);
    return ui_node;
}

/// Configures `node` without style; see Configuration.configurePlainByNode.
pub fn configurePlainByNode(_: *UIContext, node: ?*UINode, elem_decl: ElemDecl) *UINode {
    const ui_node = Configuration.configurePlainByNode(node, elem_decl);
    return ui_node;
}

/// Configures the open node.
pub fn configure(ui_ctx: *UIContext, elem_decl: ElemDecl) *UINode {
    const ui_node = Configuration.configure(ui_ctx, elem_decl);
    return ui_node;
}

// close is breadth post order first
/// Closes the innermost open node.
pub fn close(ui_ctx: *UIContext) void {
    if (uuid_depth > 0) {
        uuid_depth -= 1;
    } else {
        Vapor.report.err("Depth is negative {}", .{uuid_depth});
    }
    ui_ctx.stackPop();
}

/// Finds the first index of a `needle` within a `haystack` using SIMD acceleration.
/// Returns the starting byte index of the `needle` if found, otherwise `null`.
pub fn indexOf(haystack: []const u8, needle: []const u8) ?usize {
    // Basic edge cases
    if (needle.len == 0) return 0;
    if (haystack.len < needle.len) return null;

    const first_char = needle[0];
    const last_possible_start = haystack.len - needle.len;

    // SIMD setup for 16-byte vectors (128-bit)
    const vec_len = 16;
    const Vec16 = @Vector(vec_len, u8);

    // Create a vector where every element is the first character of the needle.
    // This will be used to compare against 16 bytes of the haystack at once.
    const first_char_vec: Vec16 = @splat(first_char);

    var i: usize = 0;

    // Main SIMD loop. It processes the haystack in 16-byte chunks.
    // The loop condition ensures we don't read past the end of the haystack.
    while (i + vec_len <= haystack.len) : (i += vec_len) {
        // Load a 16-byte chunk from the haystack into a vector.
        const chunk = haystack[i..][0..vec_len].*;
        const haystack_vec: Vec16 = @bitCast(chunk);

        // Perform 16 parallel comparisons. The result is a mask vector.
        const eq_mask = haystack_vec == first_char_vec;

        // Convert the mask vector into a single u16 integer. Each bit in this
        // integer corresponds to a match for the first character in the chunk.
        var bits: u16 = @bitCast(eq_mask);

        // If bits is 0, no potential matches were found in this chunk, so we continue.
        if (bits == 0) continue;

        // If there are potential matches, iterate through each of them.
        while (bits != 0) {
            // `@ctz` (count trailing zeros) finds the index of the first match in our 16-byte chunk.uituint
            const offset = @ctz(bits);
            const potential_idx = i + offset;

            // Ensure the potential match is not too close to the end of the haystack
            // for the full needle to fit.
            if (potential_idx > last_possible_start) {
                // Since offsets are processed in increasing order, no further
                // matches in this chunk can be valid.
                break;
            }

            // Now, verify if the full substring matches at this position.
            if (std.mem.eql(u8, haystack[potential_idx..][0..needle.len], needle)) {
                // We found it!
                return potential_idx;
            }

            // Clear the bit we just checked so we can find the next one.
            // This is a common trick to iterate over set bits.
            bits &= (bits - 1);
        }
    }

    // Scalar fallback loop for the remaining part of the haystack that didn't
    // fit into a full 16-byte chunk.
    while (i <= last_possible_start) : (i += 1) {
        // A simple check is sufficient here.
        if (haystack[i] == first_char and std.mem.eql(u8, haystack[i..][0..needle.len], needle)) {
            return i;
        }
    }

    return null;
}
