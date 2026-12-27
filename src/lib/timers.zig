//! Timeouts, intervals, animation frames and view transitions.

const Vapor = @import("vapor.zig");
const Wasm = @import("wasm.zig");
const std = @import("std");

pub var animation_frame_callback: ?*Vapor.Node = null;

/// Calls `callback` with `args` before the browser's next repaint
/// (requestAnimationFrame). Returns the frame request id.
pub fn runOnAnimationFrame(callback: anytype, args: anytype) u32 {
    const Args = @TypeOf(args);
    const Closure = struct {
        arguments: Args,
        run_node: Vapor.Node = .{ .data = .{ .runFn = runFn, .deinitFn = deinitFn } },
        //
        fn runFn(action: *Vapor.Action) void {
            const run_node: *Vapor.Node = @fieldParentPtr("data", action);
            const closure: *@This() = @alignCast(@fieldParentPtr("run_node", run_node));
            @call(.auto, callback, closure.arguments);
        }
        //
        fn deinitFn(node: *Vapor.Node) void {
            const closure: *@This() = @alignCast(@fieldParentPtr("run_node", node));
            Vapor.allocator_global.destroy(closure);
        }
    };

    const closure = Vapor.arena(.frame).create(Closure) catch |err| {
        Vapor.report.err("runOnAnimationFrame: could not allocate closure, frame not scheduled: {any}", .{err});
        return 0;
    };
    closure.* = .{
        .arguments = args,
    };

    animation_frame_callback = &closure.run_node;
    // The registry is keyed by u32: wasm32 pointers fit as-is; the native
    // static generator never fires the frame, so truncating there is harmless.
    const callback_id: u32 = @truncate(@intFromPtr(animation_frame_callback));
    Vapor.ctx_callback_registry.put(callback_id, &closure.run_node) catch |err| {
        Vapor.report.err("runOnAnimationFrame: could not register callback, frame not scheduled: {any}", .{err});
        return 0;
    };

    if (Vapor.isWasi) {
        return Wasm.requestAnimationFrameWasm(callback_id);
    }
    Vapor.Native.startTimer(.frame, callback_id, 16);
    return 0;
}

pub export fn callAnimationFrameCallback(callback_ptr: u32) void {
    const node = Vapor.ctx_callback_registry.get(callback_ptr) orelse {
        Vapor.report.err("Ctx Callback Not found {any}", .{callback_ptr});
        return;
    };
    @call(.auto, node.data.runFn, .{&node.data});
    if (Vapor.mode == .atomic) {
        Vapor.cycle();
    }
}

/// Milliseconds since the page loaded (`performance.now()`) or the native app
/// started; 0 in tests and while prerendering.
pub fn nowMs() f64 {
    if (Vapor.isWasi) return Vapor.performance_now();
    const host = Vapor.Native.host orelse return 0;
    return host.now();
}

/// Calls `callback` with `args` every `delay_ms` milliseconds. `name`
/// identifies the interval.
pub fn loopInterval(name: []const u8, delay_ms: u32, callback: anytype, args: anytype) void {
    // The interval outlives the render that starts it, so the closure cannot
    // live in the frame arena, which is recycled two renders later.
    const erased = Vapor.ErasedCallback.make(Vapor.arena(.persist), callback, args) catch |err| {
        Vapor.report.err("loopInterval '{s}': could not allocate closure, interval not started: {any}", .{ name, err });
        return;
    };

    const callback_id: u32 = Vapor.hashKey(name);
    // Store just the ErasedCallback instead of *Node
    Vapor.erased_registry.put(callback_id, erased) catch |err| {
        Vapor.report.err("loopInterval '{s}': could not register, interval not started: {any}", .{ name, err });
        return;
    };

    if (Vapor.isWasi) {
        Wasm.createInterval(callback_id, delay_ms);
    } else Vapor.Native.startTimer(.interval, callback_id, delay_ms);
}

/// Calls `cb` with `args` once, after `ms` milliseconds. `callback_name`
/// identifies it, so `cancelTimeout` can stop it.
pub fn timeout(callback_name: []const u8, ms: u32, cb: anytype, args: anytype) void {
    const Args = @TypeOf(args);
    const Closure = struct {
        arguments: Args,
        run_node: Vapor.Node = .{ .data = .{ .runFn = runFn, .deinitFn = deinitFn } },
        //
        fn runFn(action: *Vapor.Action) void {
            const run_node: *Vapor.Node = @fieldParentPtr("data", action);
            const closure: *@This() = @alignCast(@fieldParentPtr("run_node", run_node));
            @call(.auto, cb, closure.arguments);
        }
        //
        fn deinitFn(node: *Vapor.Node) void {
            const closure: *@This() = @alignCast(@fieldParentPtr("run_node", node));
            Vapor.allocator_global.destroy(closure);
        }
    };

    const closure = Vapor.allocator_global.create(Closure) catch |err| {
        Vapor.report.err("timeout: could not allocate closure, callback not scheduled: {any}", .{err});
        return;
    };
    closure.* = .{
        .arguments = args,
    };

    const callback_id = Vapor.hashKey(callback_name);
    // A pending timeout under the same name is replaced (the runtime clears
    // its timer); free its closure.
    const replaced = Vapor.ctx_callback_registry.fetchPut(callback_id, &closure.run_node) catch |err| {
        Vapor.report.err("timeout: could not register the callback: {any}", .{err});
        Vapor.allocator_global.destroy(closure);
        return;
    };
    if (replaced) |old| old.value.data.deinitFn(old.value);

    if (Vapor.isWasi) {
        Wasm.timeoutCtx(ms, callback_id);
    } else Vapor.Native.startTimer(.timeout, callback_id, ms);
}

/// Stops the timeout started under `callback_name`, if it has not fired.
pub fn cancelTimeout(callback_name: []const u8) void {
    const callback_id = Vapor.hashKey(callback_name);
    if (Vapor.isWasi) {
        Wasm.cancelTimeoutWasm(callback_id);
    } else Vapor.Native.stopTimer(callback_id);
    if (Vapor.ctx_callback_registry.fetchRemove(callback_id)) |kv| kv.value.data.deinitFn(kv.value);
}

/// Internal: runs the timeout registered under `callback_id` (the runtime
/// calls this when its timer fires), then frees its closure. It is taken out
/// of the registry first, so a callback may schedule itself again under the
/// same name.
pub fn runTimeout(callback_id: u32) void {
    const kv = Vapor.ctx_callback_registry.fetchRemove(callback_id) orelse return;
    const node = kv.value;
    defer node.data.deinitFn(node);
    @call(.auto, node.data.runFn, .{&node.data});
}

/// Calls `cb` once, after `ms` milliseconds.
pub fn registerTimeout(ms: u32, cb: *const fn () void) void {
    const id = Vapor.callback_registry.count() + 1;
    Vapor.callback_registry.put(id, cb) catch |err| {
        Vapor.report.err("Button Function Registry {any}", .{err});
    };
    if (Vapor.isWasi) {
        Wasm.timeout(ms, id);
    } else Vapor.Native.startTimer(.plain, id, ms);
}

/// Internal: runs the callback `registerTimeout` registered, once.
pub fn runPlainTimeout(id: u32) void {
    const kv = Vapor.callback_registry.fetchRemove(id) orelse return;
    kv.value();
    if (Vapor.mode == .atomic) Vapor.cycle();
}

/// Runs `callback` with `args` inside a view transition
/// (`document.startViewTransition`), so the browser animates the change.
pub fn startViewTransition(callback: anytype, args: anytype) void {
    const erased = Vapor.ErasedCallback.make(Vapor.arena(.frame), callback, args) catch |err| {
        Vapor.report.err("view transition: could not allocate closure, transition skipped: {any}", .{err});
        return;
    };

    const callback_id: u32 = Vapor.hashKey("view-transition");
    // Store just the ErasedCallback instead of *Node
    Vapor.erased_registry.put(callback_id, erased) catch |err| {
        Vapor.report.err("view transition: could not register callback, transition skipped: {any}", .{err});
        return;
    };

    if (Vapor.isWasi) {
        Wasm.startViewTransitionWasm(callback_id);
    }
}
