//! Turns an element's declared style into packed style data on its UINode and
//! the hashes the reconciler compares. The packers live in configure/.

const UINode = @import("UITree.zig").UINode;
const std = @import("std");
const UIContext = @import("UITree.zig").UIContext;
const types = @import("types.zig");
const ElemDecl = types.ElementDeclaration;
const Vapor = @import("vapor.zig");
const utils = @import("utils.zig");
const Shadow = @import("Shadow.zig");
const hashKey = utils.hashKey;
const Reconciler = @import("reconciler.zig");
pub var packed_layout: types.PackedLayout = .{};
pub var packed_position: types.PackedPosition = .{};
pub var packed_margins_paddings: types.PackedMarginsPaddings = .{};
pub var packed_visual: types.PackedVisual = .{};
pub var target_packed_visual: types.PackedVisual = .{};
pub var packed_animations: types.PackedAnimations = .{};
pub var packed_interactive: types.PackedInteractive = .{};
pub var packed_transition: types.PackedTransition = .{};
pub var packed_layer: types.PackedLayer = .{ .Grid = .{} };
pub var packed_transforms: types.PackedTransforms = .{};
pub var packed_responsive: types.PackedResponsive = .{};
const hashStyle = @import("hash_style.zig").hashStyle;
const StringTable = @import("string_table.zig").StringTable;

const PackedFieldPtrs = @import("UITree.zig").PackedFieldPtrs;
const Packer = @import("packer.zig");
const style_memo = @import("style_memo.zig");
const buildClassString = @import("UITree.zig").buildClassString;
const markStyleGroups = @import("UITree.zig").markStyleGroups;

const Accessibility = @import("accessibility.zig");

const VisualModule = @import("configure/visual.zig");
const configureVisual = VisualModule.configureVisual;
pub const checkVisual = VisualModule.checkVisual;

/// Stores `data` under `hash` in `cache`, reusing the existing slot or taking a
/// new one from `pool`; returns the stored pointer.
pub fn getOrPutAndUpdateHash(hash: u32, comptime T: type, data: T, cache: anytype, pool: anytype) !*const T {
    if (cache.get(hash)) |ptr| {
        // 1. The Logic: Value Identity vs. Memory Identity
        // Two things can be "Value Identical" but "Memory Distinct."
        //
        // Value Identity (The Hash): The definition of the style hasn't changed
        // (e.g., it's still "Red Button with 10px Padding"). The hash is the same.
        //
        // Memory Identity (The Pointers): The underlying data (e.g., the slice of transitions or the string name)
        // lives in the frame arena. Since the arena is wiped every frame, the address of that data changes every
        // single frame (e.g., from 0xAAAA in Frame 1 to 0xBBBB in Frame 2).
        //
        // If you returned the cached pointer without updating the data, your frameent ptr would point to 0xAAAA (Frame 1's memory), which is now garbage/overwritten.
        // "Stable Container, Volatile Content" (or "Flyweight with Frame-Local Backing").
        // We replace the current value with the new generated one, as during transition creation we only allcoate on the frame,
        // so if we create a new style with new transition, then the old one will be used if we do not update the data
        // Imagine we have frame 1, have a transition packed visual, then frame 2 deallocates this sicne it uses the frame arena,
        // then we check in the cache if the hash exists, it does since it's the same style, but we must update the ptr value data, with the new data
        // event though its the same since teh transition allocation is on this frame now.
        ptr.* = data;
        return ptr;
    }

    const new_ptr = try pool.create();
    new_ptr.* = data;
    try cache.put(hash, new_ptr);

    return new_ptr;
}

const LayoutModule = @import("configure/layout.zig");
const configureLayouts = LayoutModule.configureLayouts;
const configureResponsive = LayoutModule.configureResponsive;
const configurePositions = LayoutModule.configurePositions;
const configureMarginsPaddings = LayoutModule.configureMarginsPaddings;

const MotionModule = @import("configure/motion.zig");
const configureTransforms = MotionModule.configureTransforms;
const configureAnimations = MotionModule.configureAnimations;
const configureInteractive = MotionModule.configureInteractive;

pub var inherited_color: ?Vapor.Types.Color = null;

/// The style `elem_decl` was given, `storage` holding it if it was a `Style`.
fn resolvedStyle(elem_decl: ElemDecl, storage: *types.ResolvedStyle) ?*const types.ResolvedStyle {
    if (elem_decl.resolved_style) |style| return style;
    storage.* = .from(elem_decl.style orelse return null);
    return storage;
}

/// Packs `style` for `node`, and gives it its class attribute and style hash.
/// With `may_be_unstyled`, an element whose style is the empty one gets no
/// class attribute.
fn applyStyle(node: *UINode, style: *const types.ResolvedStyle, elem_decl: *const ElemDecl, may_be_unstyled: bool) void {
    // One with an `.inlineStyle`, or configured before, has its hash started.
    const key: ?u64 = if (node.style_hash == 0 and std.mem.allEqual(u32, &node.style_hashes, 0))
        style_memo.keyOf(node, style, elem_decl, may_be_unstyled)
    else
        null;
    if (key) |known| if (style_memo.get(known)) |result| {
        node.packed_field_ptrs = result.packed_field_ptrs;
        node.style_hashes = result.style_hashes;
        node.style_hash = result.style_hash;
        node.class = result.class;
        if (elem_decl.animation_exit) |animation_exit| node.animation_exit = animation_exit;
        if (style.visual) |visual| if (visual.background) |background| {
            inherited_color = background;
        };
        return;
    };
    packStyle(node, style, elem_decl, may_be_unstyled);
    if (key) |new| style_memo.put(new, .{
        .packed_field_ptrs = node.packed_field_ptrs.?,
        .style_hashes = node.style_hashes,
        .style_hash = node.style_hash,
        .class = node.class,
    });
}

/// The sum of the group hashes of a style that sets nothing.
const empty_style_hash = 2316552965;

fn packStyle(node: *UINode, style: *const types.ResolvedStyle, elem_decl: *const ElemDecl, may_be_unstyled: bool) void {
    node.packed_field_ptrs = PackedFieldPtrs{};

    const hash_l = configureLayouts(node, style);
    const hash_v = configureVisual(node, style);
    var hash_tv: u32 = 0;
    if (style.target_visual) |visual| {
        target_packed_visual = .{};
        checkVisual(visual, &target_packed_visual);
        hash_tv = std.hash.XxHash32.hash(0, std.mem.asBytes(&target_packed_visual));
    }
    const hash_p = configurePositions(node, style);
    const hash_mp = configureMarginsPaddings(node, style);
    const hash_i = configureInteractive(node, style);
    const hash_a = configureAnimations(node, elem_decl.*);
    const hash_t = configureTransforms(node, style);
    const hash_r = configureResponsive(node, style);

    for ([_]u32{ hash_l, hash_p, hash_mp, hash_v, hash_a, hash_i, hash_t, hash_r, hash_tv }) |hash| node.style_hash +%= hash;

    if (node.target) |target| {
        const class = Vapor.frame.fmt("t_vis-{s}", .{target});
        if (Vapor.class_cache.defineOnce(hashKey(class))) {
            Vapor.generator.writeTargetStyle(node, hash_tv, &target_packed_visual);
        }
    }

    // No style of its own and no `.class`: no class attribute. (The runtime
    // reads none for a style hash of 0.)
    if (may_be_unstyled and style.style_id == null and node.style_hash == empty_style_hash) {
        markStyleGroups(&node.packed_field_ptrs.?, .{ 0, hash_l, hash_p, hash_mp, hash_v, hash_a, hash_i, hash_t, hash_r, hash_tv });
        node.class = "";
        node.style_hash = 0;
        return;
    }
    const class_hash = buildClassString(
        &node.packed_field_ptrs.?,
        node,
        hash_l,
        hash_p,
        hash_mp,
        hash_v,
        hash_a,
        hash_i,
        hash_t,
        hash_r,
        hash_tv,
        style.style_id,
        if (style.visual) |visual| visual.edges else null,
    ) catch |err| blk: {
        Vapor.report.err("Could not build class string {any}", .{err});
        break :blk 0;
    };
    foldClass(node, class_hash);
}

/// Configures the node currently open in `ui_ctx` from `elem_decl`: assigns its
/// id, packs its style and computes the hashes the reconciler compares.
pub fn configure(ui_ctx: *UIContext, elem_decl: ElemDecl) *UINode {
    const stack = ui_ctx.stack orelse @panic("vapor: a component was created outside a render function");
    const current_open = stack.ptr orelse @panic("vapor: a component was created outside a render function");
    const parent = current_open.parent orelse @panic("vapor: element has no parent");
    var own_style: types.ResolvedStyle = undefined;
    const style = resolvedStyle(elem_decl, &own_style);

    // Early exit if style hasn't changed

    if (elem_decl.elem_type == .ListItem) {
        if (parent.type != .List) {
            Vapor.report.err("ListItem must be a child of a List, Otherwise reconciliation will fail", .{});
        }
    }

    if (style != null and style.?.id != null) {
        Vapor.renameNode(current_open, style.?.id.?);
    }
    current_open.finger_print +%= parent.finger_print;
    current_open.finger_print +%= @backingInt(current_open.type);
    if (elem_decl.elem_type == .Svg) {
        current_open.text = elem_decl.svg;
        current_open.finger_print +%= hashKey(elem_decl.svg);
    } else if (elem_decl.text) |text| {
        current_open.text = text;
        current_open.finger_print +%= hashKey(text);
    }

    if (elem_decl.hover_style_fields) |fields| {
        const hover_style_fields = Vapor.arena(.frame).create([]const types.StyleFields) catch |err| blk_hover: {
            Vapor.report.err("hover style: could not allocate, hover styles skipped: {any}", .{err});
            break :blk_hover null;
        } orelse return current_open;
        hover_style_fields.* = fields;
        current_open.hover_style_fields = hover_style_fields;
    }

    if (elem_decl.target) |target| {
        current_open.target = target;
        current_open.finger_print +%= hashKey(target);
    }

    if (elem_decl.text_field_params) |params| blk_tfp: {
        const text_field_params = Vapor.arena(.frame).create(types.TextFieldParams) catch |err| {
            Vapor.report.err("text field: could not allocate params, field renders without them: {any}", .{err});
            break :blk_tfp;
        };
        text_field_params.* = params;
        current_open.text_field_params = text_field_params;
        switch (params) {
            .string => |string| {
                var value: []const u8 = "";
                if (string.value_ptr) |ptr| {
                    value = ptr[0..string.value_len];
                }
                var default_value: []const u8 = "";
                if (string.default_ptr) |ptr| {
                    default_value = ptr[0..string.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                // current_open.finger_print +%= hashKey(string.default orelse "");
                current_open.finger_print +%= @backingInt(string.type);
            },
            else => {},
        }
    }

    recordAttributes(current_open, elem_decl);

    current_open.href = elem_decl.href;
    current_open.type = elem_decl.elem_type;
    current_open.name = elem_decl.name;
    current_open.morph = elem_decl.morph;

    if (current_open.href) |href| {
        current_open.finger_print +%= hashKey(href);
    }

    if (elem_decl.inlineStyle) |inlineStyle| {
        if (inlineStyle.len > 0) {
            current_open.inlineStyle = inlineStyle;
            current_open.style_hash +%= hashKey(inlineStyle);
        }
    }

    if (elem_decl.video) |video| {
        current_open.video = video;
        if (video.src) |src| {
            current_open.finger_print +%= hashKey(src);
        }
        current_open.finger_print +%= @intFromBool(video.autoplay);
        current_open.finger_print +%= @intFromBool(video.muted);
        current_open.finger_print +%= @intFromBool(video.loop);
        current_open.finger_print +%= @intFromBool(video.controls);
    }

    if (current_open.event_handlers) |handlers| {
        for (handlers.handlers.items) |handler| {
            current_open.finger_print +%= @backingInt(handler.event_type);
        }
    }

    current_open.props_hash = current_open.finger_print;
    // current_open.finger_print +%= hashKey(current_open.uuid);

    if (style) |s| {
        applyStyle(current_open, s, &elem_decl, true);
        Vapor.generator.writeInheritedHover(current_open);
    }

    current_open.state_type = elem_decl.state_type;
    current_open.aria_label = elem_decl.aria_label;
    current_open.alt = elem_decl.alt;

    current_open.hooks_hash +%= current_open.on_callbacks[0];

    current_open.finger_print +%= current_open.style_hash;
    current_open.finger_print +%= current_open.hooks_hash;

    current_open.identity_hash +%= current_open.props_hash;
    current_open.identity_hash +%= current_open.style_hash;
    current_open.identity_hash +%= @backingInt(current_open.type);

    return current_open;
}

/// Like `configure`, for a node the builder already holds.
pub fn configureByNode(ui_node: ?*UINode, elem_decl: ElemDecl) *UINode {
    const current_open = ui_node orelse @panic("vapor: configure called without a node");
    const parent = current_open.parent orelse @panic("vapor: element has no parent");
    var own_style: types.ResolvedStyle = undefined;
    const style = resolvedStyle(elem_decl, &own_style) orelse @panic("vapor: configureByNode called without a style");
    inherited_color = null;

    // Early exit if style hasn't changed
    if (elem_decl.elem_type == .ListItem) {
        if (parent.type != .List) {
            Vapor.report.err("ListItem must be a child of a List, Otherwise reconciliation will fail", .{});
        }
    }

    if (style.id != null) {
        Vapor.renameNode(current_open, style.id.?);
    }
    current_open.finger_print +%= parent.finger_print;
    current_open.finger_print +%= @backingInt(current_open.type);
    if (elem_decl.elem_type == .Svg) {
        current_open.text = elem_decl.svg;
        current_open.finger_print +%= hashKey(elem_decl.svg);
    } else if (elem_decl.text) |text| {
        current_open.text = text;
        current_open.finger_print +%= hashKey(text);
    }

    if (elem_decl.text_field_params) |params| blk_tfp: {
        const text_field_params = Vapor.arena(.frame).create(types.TextFieldParams) catch |err| {
            Vapor.report.err("text field: could not allocate params, field renders without them: {any}", .{err});
            break :blk_tfp;
        };
        text_field_params.* = params;
        current_open.text_field_params = text_field_params;
        switch (params) {
            .radio => |radio| {
                var value: []const u8 = "";
                if (radio.value_ptr) |ptr| {
                    value = ptr[0..radio.value_len];
                }
                var default_value: []const u8 = "";
                if (radio.default_ptr) |ptr| {
                    default_value = ptr[0..radio.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(radio.type);
            },

            .string => |string| {
                var value: []const u8 = "";
                if (string.value_ptr) |ptr| {
                    value = ptr[0..string.value_len];
                }
                var default_value: []const u8 = "";
                if (string.default_ptr) |ptr| {
                    default_value = ptr[0..string.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(string.type);
            },
            .email => |email| {
                var value: []const u8 = "";
                if (email.value_ptr) |ptr| {
                    value = ptr[0..email.value_len];
                }
                var default_value: []const u8 = "";
                if (email.default_ptr) |ptr| {
                    default_value = ptr[0..email.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(email.type);
            },
            .telephone => |telephone| {
                var value: []const u8 = "";
                if (telephone.value_ptr) |ptr| {
                    value = ptr[0..telephone.value_len];
                }
                var default_value: []const u8 = "";
                if (telephone.default_ptr) |ptr| {
                    default_value = ptr[0..telephone.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(telephone.type);
            },
            .file => |file| {
                var value: []const u8 = "";
                if (file.value_ptr) |ptr| {
                    value = ptr[0..file.value_len];
                }
                var default_value: []const u8 = "";
                if (file.default_ptr) |ptr| {
                    default_value = ptr[0..file.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(file.type);
            },
            .date => |date| {
                var value: []const u8 = "";
                if (date.value_ptr) |ptr| {
                    value = ptr[0..date.value_len];
                }
                var default_value: []const u8 = "";
                if (date.default_ptr) |ptr| {
                    default_value = ptr[0..date.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(date.type);
            },
            .password => |password| {
                var value: []const u8 = "";
                if (password.value_ptr) |ptr| {
                    value = ptr[0..password.value_len];
                }
                var default_value: []const u8 = "";
                if (password.default_ptr) |ptr| {
                    default_value = ptr[0..password.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(password.type);
            },
            .int => |number| {
                current_open.finger_print +%= @as(u32, @intCast(number.value orelse 0));
                current_open.finger_print +%= @as(u32, @intCast(number.default orelse 0));
                current_open.finger_print +%= @backingInt(number.type);
            },
            .float => |number| {
                current_open.finger_print +%= @as(u32, @intFromFloat(number.value orelse 0));
                current_open.finger_print +%= @as(u32, @intFromFloat(number.default orelse 0));
                current_open.finger_print +%= @backingInt(number.type);
            },
        }
    }

    if (elem_decl.hover_style_fields) |fields| {
        const hover_style_fields = Vapor.arena(.frame).create([]const types.StyleFields) catch |err| blk_hover: {
            Vapor.report.err("hover style: could not allocate, hover styles skipped: {any}", .{err});
            break :blk_hover null;
        } orelse return current_open;
        hover_style_fields.* = fields;
        current_open.hover_style_fields = hover_style_fields;
    }

    recordAttributes(current_open, elem_decl);

    current_open.href = elem_decl.href;
    current_open.src = elem_decl.src;
    current_open.type = elem_decl.elem_type;
    current_open.name = elem_decl.name;
    current_open.morph = elem_decl.morph;

    if (current_open.href) |href| {
        current_open.finger_print +%= hashKey(href);
    }

    if (elem_decl.inlineStyle) |inlineStyle| {
        if (inlineStyle.len > 0) {
            current_open.inlineStyle = inlineStyle;
            current_open.style_hash +%= hashKey(inlineStyle);
        }
    }

    if (elem_decl.video) |video| {
        current_open.video = video;
        if (video.src) |src| {
            current_open.finger_print +%= hashKey(src);
        }
        current_open.finger_print +%= @intFromBool(video.autoplay);
        current_open.finger_print +%= @intFromBool(video.muted);
        current_open.finger_print +%= @intFromBool(video.loop);
        current_open.finger_print +%= @intFromBool(video.controls);
    }

    current_open.props_hash = current_open.finger_print;

    applyStyle(current_open, style, &elem_decl, false);
    Vapor.generator.writeInheritedHover(current_open);

    current_open.state_type = elem_decl.state_type;
    current_open.aria_label = elem_decl.aria_label;
    current_open.alt = elem_decl.alt;

    current_open.hooks_hash +%= current_open.on_callbacks[0];
    current_open.finger_print +%= current_open.style_hash;
    current_open.finger_print +%= current_open.hooks_hash;

    current_open.identity_hash +%= current_open.props_hash;
    current_open.identity_hash +%= current_open.style_hash;
    current_open.identity_hash +%= @backingInt(current_open.type);

    return current_open;
}

/// Like `configureByNode`, without style packing (text field `.plain()`).
pub fn configurePlainByNode(ui_node: ?*UINode, elem_decl: ElemDecl) *UINode {
    const current_open = ui_node orelse @panic("vapor: configure called without a node");
    const parent = current_open.parent orelse @panic("vapor: element has no parent");
    inherited_color = null;

    // Early exit if style hasn't changed

    if (elem_decl.elem_type == .ListItem) {
        if (parent.type != .List) {
            Vapor.report.err("ListItem must be a child of a List, Otherwise reconciliation will fail", .{});
        }
    }

    current_open.finger_print +%= parent.finger_print;
    current_open.finger_print +%= @backingInt(current_open.type);
    if (elem_decl.elem_type == .Svg) {
        current_open.text = elem_decl.svg;
        current_open.finger_print +%= hashKey(elem_decl.svg);
    } else if (elem_decl.text) |text| {
        current_open.text = text;
        current_open.finger_print +%= hashKey(text);
    }

    if (elem_decl.text_field_params) |params| blk_tfp: {
        const text_field_params = Vapor.arena(.frame).create(types.TextFieldParams) catch |err| {
            Vapor.report.err("text field: could not allocate params, field renders without them: {any}", .{err});
            break :blk_tfp;
        };
        text_field_params.* = params;
        current_open.text_field_params = text_field_params;
        switch (params) {
            .string => |string| {
                var value: []const u8 = "";
                if (string.value_ptr) |ptr| {
                    value = ptr[0..string.value_len];
                }
                var default_value: []const u8 = "";
                if (string.default_ptr) |ptr| {
                    default_value = ptr[0..string.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(string.type);
            },
            .radio => |radio| {
                var value: []const u8 = "";
                if (radio.value_ptr) |ptr| {
                    value = ptr[0..radio.value_len];
                }
                var default_value: []const u8 = "";
                if (radio.default_ptr) |ptr| {
                    default_value = ptr[0..radio.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(radio.type);
            },
            .email => |email| {
                var value: []const u8 = "";
                if (email.value_ptr) |ptr| {
                    value = ptr[0..email.value_len];
                }
                var default_value: []const u8 = "";
                if (email.default_ptr) |ptr| {
                    default_value = ptr[0..email.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(email.type);
            },
            .telephone => |telephone| {
                var value: []const u8 = "";
                if (telephone.value_ptr) |ptr| {
                    value = ptr[0..telephone.value_len];
                }
                var default_value: []const u8 = "";
                if (telephone.default_ptr) |ptr| {
                    default_value = ptr[0..telephone.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(telephone.type);
            },
            .file => |file| {
                var value: []const u8 = "";
                if (file.value_ptr) |ptr| {
                    value = ptr[0..file.value_len];
                }
                var default_value: []const u8 = "";
                if (file.default_ptr) |ptr| {
                    default_value = ptr[0..file.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(file.type);
            },
            .date => |date| {
                var value: []const u8 = "";
                if (date.value_ptr) |ptr| {
                    value = ptr[0..date.value_len];
                }
                var default_value: []const u8 = "";
                if (date.default_ptr) |ptr| {
                    default_value = ptr[0..date.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(date.type);
            },
            .password => |password| {
                var value: []const u8 = "";
                if (password.value_ptr) |ptr| {
                    value = ptr[0..password.value_len];
                }
                var default_value: []const u8 = "";
                if (password.default_ptr) |ptr| {
                    default_value = ptr[0..password.default_len];
                }
                current_open.finger_print +%= hashKey(value);
                current_open.finger_print +%= hashKey(default_value);
                current_open.finger_print +%= @backingInt(password.type);
            },
            .int => |number| {
                current_open.finger_print +%= @as(u32, @intCast(number.value orelse 0));
                current_open.finger_print +%= @as(u32, @intCast(number.default orelse 0));
                current_open.finger_print +%= @backingInt(number.type);
            },
            .float => |number| {
                current_open.finger_print +%= @as(u32, @intFromFloat(number.value orelse 0));
                current_open.finger_print +%= @as(u32, @intFromFloat(number.default orelse 0));
                current_open.finger_print +%= @backingInt(number.type);
            },
        }
    }

    recordAttributes(current_open, elem_decl);

    current_open.href = elem_decl.href;
    current_open.src = elem_decl.src;
    current_open.type = elem_decl.elem_type;
    current_open.name = elem_decl.name;
    current_open.morph = elem_decl.morph;

    if (current_open.href) |href| {
        current_open.finger_print +%= hashKey(href);
    }

    if (elem_decl.inlineStyle) |inlineStyle| {
        if (inlineStyle.len > 0) {
            current_open.inlineStyle = inlineStyle;
            current_open.style_hash +%= hashKey(inlineStyle);
        }
    }

    if (elem_decl.video) |video| {
        current_open.video = video;
        if (video.src) |src| {
            current_open.finger_print +%= hashKey(src);
        }
        current_open.finger_print +%= @intFromBool(video.autoplay);
        current_open.finger_print +%= @intFromBool(video.muted);
        current_open.finger_print +%= @intFromBool(video.loop);
        current_open.finger_print +%= @intFromBool(video.controls);
    }

    current_open.props_hash = current_open.finger_print;

    // this adds 60ms
    current_open.state_type = elem_decl.state_type;
    current_open.aria_label = elem_decl.aria_label;
    current_open.alt = elem_decl.alt;

    current_open.finger_print +%= current_open.style_hash;

    return current_open;
}

/// The class attribute also carries `.class(...)`, a `style_id` and edge
/// classes, which the style group hashes leave out. The runtime caches class
/// attributes by `style_hash`, so without this two elements with the same
/// styles but different classes both got the first one's attribute.
/// `class_hash` is `buildClassString`'s.
fn foldClass(node: *UINode, class_hash: u32) void {
    if (node.style_hash == 0 or node.class == null) return;
    node.style_hash +%= class_hash;
}

/// Keeps the element's ARIA and `.attribute` attributes for the runtime and
/// the prerenderer to write, and folds them into its fingerprint so a change
/// to any of them, or one going away, updates the element.
fn recordAttributes(node: *UINode, elem_decl: ElemDecl) void {
    if (elem_decl.accessibility_ptr orelse if (elem_decl.accessibility) |*own| own else null) |aria| {
        if (Vapor.arena(.frame).create(Accessibility.Accessibility)) |copy| {
            copy.* = aria.*;
            node.aria = copy;
            node.accessibility = true;
        } else |err| {
            Vapor.report.err("Error adding accessibility {any}", .{err});
        }
        node.finger_print +%= hashKey(Accessibility.toAttributeString(aria.*));
    }
    if (elem_decl.attributes) |attributes| {
        node.attributes = attributes;
        node.accessibility = true;
        for (attributes) |attr| {
            node.finger_print = node.finger_print *% 31 +% hashKey(attr.name);
            node.finger_print = node.finger_print *% 31 +% hashKey(attr.value);
        }
    }
}
