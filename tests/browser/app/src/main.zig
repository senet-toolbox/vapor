//! The app `zig build browser-test` drives in headless Chrome.
//!
//! Each page exercises one behaviour end to end: Zig state -> reconciler ->
//! JS runtime -> DOM, and DOM events back. Elements the runner inspects carry
//! an explicit `.id()`, which vapor also uses as the DOM id.

const std = @import("std");
const Vapor = @import("vapor");
const KeyStone = @import("keystone");
const Box = Vapor.Box;
const Button = Vapor.Button;
const Text = Vapor.Text;
const TextFmt = Vapor.TextFmt;
const TextField = Vapor.TextField;
const Link = Vapor.Link;

pub export fn init() void {
    Vapor.init(.{});
    // Two letters, both a square: "A" and U+F425.
    Vapor.setFonts(.{
        .files = &.{.{ .family = "Squares", .src = "/assets/fonts/squares.woff2" }},
        .body = "Squares, sans-serif",
        .icons = "Squares",
    });
    // The test server records what is posted here.
    Vapor.reportErrors(.{ .url = "/errors/report", .release = "browser-test", .environment = "test" });
    loadSaved();
    Vapor.Page(.{ .route = "/" }, home, null);
    Vapor.Page(.{ .route = "/crash" }, crashPage, null);
    Vapor.Page(.{ .route = "/list" }, list, null);
    Vapor.Page(.{ .route = "/cond" }, cond, null);
    Vapor.Page(.{ .route = "/input" }, input, null);
    Vapor.Page(.{ .route = "/form" }, form, null);
    Vapor.Page(.{ .route = "/numbers" }, numbers, null);
    Vapor.Page(.{ .route = "/escape" }, escape, null);
    Vapor.Page(.{ .route = "/a" }, pageA, null);
    Vapor.Page(.{ .route = "/b" }, pageB, null);
    Vapor.Page(.{ .route = "/fetch" }, fetchPage, null);
    Vapor.Page(.{ .route = "/storage" }, storagePage, null);
    Vapor.Page(.{ .route = "/urls" }, urls, null);
    Vapor.Page(.{ .route = "/users/:id" }, userPage, null);
    Vapor.Page(.{ .route = "/users/:id/edit" }, userEditPage, null);
    Vapor.Page(.{ .route = "/users/new" }, newUserPage, null);
    Vapor.Page(.{ .route = "/hide" }, hidePage, null);
    Vapor.Page(.{ .route = "/focus" }, focusPage, null);
    Vapor.Page(.{ .route = "/focus-ring" }, focusRingPage, null);
    Vapor.Page(.{ .route = "/hooks" }, hooksPage, null);
    Vapor.Page(.{ .route = "/leave" }, leavePage, null);
    Vapor.Page(.{ .route = "/left" }, leftPage, null);
    Vapor.Page(.{ .route = "/styles" }, stylesPage, null);
    Vapor.Page(.{ .route = "/classes" }, classesPage, null);
    Vapor.Page(.{ .route = "/section" }, sectionPage, null);
    Vapor.Page(.{ .route = "/sizes" }, sizesPage, null);
    Vapor.Page(.{ .route = "/listeners" }, listenersPage, null);
    Vapor.Page(.{ .route = "/resize" }, resizePage, null);
    Vapor.Page(.{ .route = "/responsive" }, responsivePage, null);
    Vapor.Page(.{ .route = "/svg" }, svgPage, null);
    Vapor.Page(.{ .route = "/layout" }, layoutPage, null);
    Vapor.Page(.{ .route = "/listen" }, listenPage, null);
    Vapor.Page(.{ .route = "/stale" }, stalePage, null);
    Vapor.Page(.{ .route = "/drag" }, dragPage, null);
    Vapor.Page(.{ .route = "/mount-off" }, mountOffPage, null);
    Vapor.Page(.{ .route = "/once" }, oncePage, null);
    Vapor.Page(.{ .route = "/aria" }, ariaPage, null);
    Vapor.Page(.{ .route = "/attrs" }, attrsPage, null);
    Vapor.Page(.{ .route = "/fonts" }, fontsPage, null);
    Vapor.Page(.{ .route = "/collapse" }, collapsePage, null);
    Vapor.Page(.{ .route = "/focus-any" }, focusAnyPage, null);
    Vapor.Page(.{ .route = "/timeout" }, timeoutPage, null);
    Vapor.Page(.{ .route = "/transition" }, transitionPage, null);
    Vapor.Page(.{ .route = "/transition-b" }, transitionPageB, null);
    Vapor.Page(.{ .route = "/inline-a" }, inlinePageA, null);
    Vapor.Page(.{ .route = "/measure-gone" }, measureGonePage, null);
    Vapor.Page(.{ .route = "/inline-b" }, inlinePageB, null);
    Vapor.Page(.{ .route = "/playground" }, playgroundPage, null);
    Vapor.Page(.{ .route = "/signin" }, signInPage, null);
    Vapor.Page(.{ .route = "/auth/callback" }, callbackPage, null);
    Vapor.Page(.{ .route = "/error" }, notFound, null);
    // The backend is this origin, where the test server answers the code
    // exchange.
    KeyStone.init(.{ .clients = .{ .google = .{ .client_id = "test-client" } }, .backend_url = "" });
}

pub const std_options = std.Options{
    .log_level = .info,
    .logFn = Vapor.lib.log,
};

// ── / : events update state, state updates the DOM ─────────────────────────

var count: u32 = 0;

fn increment() void {
    count += 1;
}

fn home() void {
    Box().id("home").children({
        Button(increment, .{}).id("inc").children({
            Text("Increment").end();
        });
        Text(count).id("count").end();
    });
}

// ── /crash : a panic and a trap, reported to the URL the app set ───────────

var crash_note: []const u8 = "";

fn panicNow() void {
    @panic("boom: the crash test panics");
}

fn trapNow() void {
    @trap();
}

fn crashPage() void {
    Box().id("crash-page").children({
        TextField(.string).id("crash-note").bind(&crash_note).end();
        Button(panicNow, .{}).id("crash-panic").children({
            Text("Panic").end();
        });
        Button(trapNow, .{}).id("crash-trap").children({
            Text("Trap").end();
        });
    });
}

// ── /list : keyed children keep their DOM nodes across reorders ────────────

var items_buf: [32]u32 = [_]u32{ 1, 2, 3, 4, 5 } ++ @as([27]u32, @splat(0));
var items_len: usize = 5;
var next_item: u32 = 6;

fn items() []u32 {
    return items_buf[0..items_len];
}

fn reverseItems() void {
    std.mem.reverse(u32, items());
}

fn prependItem() void {
    if (items_len == items_buf.len) return;
    std.mem.copyBackwards(u32, items_buf[1 .. items_len + 1], items_buf[0..items_len]);
    items_buf[0] = next_item;
    next_item += 1;
    items_len += 1;
}

fn removeFirst() void {
    if (items_len == 0) return;
    std.mem.copyForwards(u32, items_buf[0 .. items_len - 1], items_buf[1..items_len]);
    items_len -= 1;
}

fn list() void {
    Box().id("list-page").children({
        Button(reverseItems, .{}).id("reverse").children({
            Text("Reverse").end();
        });
        Button(prependItem, .{}).id("prepend").children({
            Text("Prepend").end();
        });
        Button(removeFirst, .{}).id("remove-first").children({
            Text("Remove first").end();
        });
        Box().id("items").children({
            for (items()) |item| {
                Box().id(Vapor.frame.fmt("item-{d}", .{item})).children({
                    TextFmt("Item {d}", .{item}).end();
                });
            }
        });
    });
}

// ── /cond : a conditional sibling must not disturb what follows it ─────────

var show_banner = false;

fn toggleBanner() void {
    show_banner = !show_banner;
}

fn cond() void {
    Box().id("cond-page").children({
        Button(toggleBanner, .{}).id("toggle").children({
            Text("Toggle").end();
        });
        if (show_banner) {
            Text("Banner").id("banner").end();
        }
        Text("Stable").id("stable").end();
        Text("Unkeyed after").end();
    });
    // A Null() placeholder holds the place of what isn't shown; what comes
    // before it must still stay before what comes after.
    Box().id("null-page").children({
        Text("Before").end();
        if (show_banner) Text("Shown").end() else Vapor.Null();
        Vapor.Null();
        Text("After").end();
    });
}

// ── /hide : .hidden(false) shows the element again ─────────────────────────

var panel_hidden = false;

fn toggleHidden() void {
    panel_hidden = !panel_hidden;
}

fn hidePage() void {
    Box().id("hide-page").children({
        Button(toggleHidden, .{}).id("toggle-hidden").children({
            Text("Toggle").end();
        });
        Text("Panel").id("panel").hidden(panel_hidden).end();
    });
}

// ── /styles : unused CSS rules are removed, responsive rules insert ───────

var style_step: f32 = 0;

fn restyle() void {
    style_step += 1;
}

fn stylesPage() void {
    Box().id("styles-page").children({
        Button(restyle, .{}).id("restyle").children({
            Text("Restyle").end();
        });
        // A new width each click, so a new class each render.
        Box().id("styled").width(.px(100 + style_step)).height(.px(20)).end();
        // Same styles, different classes: each keeps its own class.
        Box().id("hovered").hover(.{ .opacity = 0.5 }).width(.px(40 + style_step)).end();
        Box().id("class-a").class("user-a").width(.px(30)).end();
        Box().id("class-b").class("user-b").width(.px(30)).end();
        Text("Text styles").id("text-styles").textTransform(.uppercase).letterSpacing(0.5).lineHeight(30)
            .overflowWrap(.anywhere).end();
        Box().width(.px(60)).layout(.top_left).children({
            Text("one two three four five six seven eight nine ten").id("max-lines").lineHeight(20).maxLines(2).end();
            Text("one two").id("max-lines-hidden").maxLines(2).hidden(true).end();
        });
        Box().layout(.top_left).children({
            Box().id("grow-from").width(.growFrom(240)).height(.px(20)).children({});
            Box().id("grow-share").width(.growShare(2, 0)).children({});
            Text("Content").id("grow-content").width(.growFromContent).end();
            Box().id("keeps").shrink(false).children({});
            Box().id("gives").layout(.center).width(.px(20)).shrink(true).children({});
        });
        Box().id("responsive")
            .responsive(.mobile, .{ .child_gap = 4 })
            .responsive(.desktop, .{ .child_gap = 8 })
            .end();
    });
}

// ── /classes : a class is added beside the element's own styles ───────────

var bar_step: f32 = 0;

fn growBar() void {
    bar_step += 10;
}

fn classesPage() void {
    Box().id("classes-page").children({
        Button(growBar, .{}).id("grow-bar").children({
            Text("Grow").end();
        });
        // One class, three widths: each bar keeps its own.
        Box().id("bar-1").class("bar").width(.px(10 + bar_step)).height(.px(4)).end();
        Box().id("bar-2").class("bar").width(.px(20)).height(.px(4)).end();
        Box().id("bar-3").class("bar").width(.px(30)).height(.px(4)).end();
        // Several classes in one string, as for rules injected by hand.
        Box().id("multi").class("multi-a multi-b").width(.px(44)).height(.px(4)).end();
        // A class on an element with only the default style.
        Box().id("bare").class("only-class").end();
        // The app's rules for these are in the test.
        Box().id("app-box").class("app-box").children({
            Button(growBar, .{}).id("app-button").class("app-button").children({
                Text("Styled").id("app-text").class("app-text").end();
            });
        });
        Box().id("app-box-own").class("app-box").layout(.center).padding(.all(5)).margin(.all(6)).end();
        Button(growBar, .{}).id("app-button-own").class("app-button").background(.hex("#00ff00")).border(.{ .thickness = .all(1) }).children({
            Text("Own").end();
        });
        Vapor.Stack().id("app-stack").class("app-box").end();
        Button(growBar, .{}).id("plain-button").children({
            Text("Plain").end();
        });
        // A child's .inheritHover follows its parent's hover, by their classes.
        Box().id("ih-parent")
            .class("ih-parent")
            .size(.hw(.px(40), .px(120)))
            .hover(.{ .text_color = .hex("#ff0000") })
            .children({
            Text("hover").id("ih-child").class("ih-child").inheritHover(&.{.text_color}).end();
        });
    });
}

// ── /section : a Section lays out its children like a Stack ───────────────

fn sectionPage() void {
    Box().id("section-page").children({
        // No .layout: a column, with the spacing between its children.
        Vapor.Section().id("sec-column").spacing(10).children({
            Box().id("sec-a").size(.hw(.px(10), .px(40))).end();
            Box().id("sec-b").size(.hw(.px(10), .px(40))).end();
        });
        // A row when asked for one.
        Vapor.Section().id("sec-row").direction(.row).spacing(6).children({
            Box().id("sec-c").size(.hw(.px(10), .px(40))).end();
            Box().id("sec-d").size(.hw(.px(10), .px(40))).end();
        });
        // Also when its style asks for one; a chained direction goes first.
        Vapor.Section().id("sec-style-row").style(&.{ .direction = .row, .child_gap = 6 }).children({
            Box().id("sec-e").size(.hw(.px(10), .px(40))).end();
            Box().id("sec-f").size(.hw(.px(10), .px(40))).end();
        });
        Vapor.Section().id("sec-chained").direction(.column).style(&.{ .direction = .row }).children({
            Box().id("sec-g").size(.hw(.px(10), .px(40))).end();
            Box().id("sec-h").size(.hw(.px(10), .px(40))).end();
        });
    });
}

// ── /sizes : a min or max bound sits beside the width or height ───────────

fn sizesPage() void {
    // 400 by 400, so a percent is of something.
    Vapor.Stack().id("sizes-box").size(.hw(.px(400), .px(400))).children({
        Box().id("capped").width(.percent(100)).maxWidth(.px(200)).height(.px(4)).end();
        Box().id("capped-first").maxWidth(.px(150)).width(.percent(100)).height(.px(4)).end();
        Box().id("floored").width(.px(10)).minWidth(.px(60)).height(.px(4)).end();
        Box().id("max-only").maxWidth(.px(80)).height(.px(4)).end();
        Box().id("sized").maxWidth(.px(120)).size(.hw(.px(4), .percent(100))).end();
        Box().id("tall").width(.px(4)).height(.px(10)).minHeight(.px(30)).end();
        Box().id("short").width(.px(4)).height(.percent(100)).maxHeight(.px(50)).end();
    });
}

// ── /listeners : document listeners are added and removed one by one ──────

var key_a: u32 = 0;
var key_b: u32 = 0;
var listener_a: ?u32 = null;
var listener_b: ?u32 = null;

fn keyA(_: *Vapor.Event) void {
    key_a += 1;
}

fn keyB(_: *Vapor.Event) void {
    key_b += 1;
}

fn addListeners() void {
    listener_a = Vapor.addGlobalListener(.keydown, keyA);
    listener_b = Vapor.addGlobalListener(.keydown, keyB);
}

fn removeListenerA() void {
    if (listener_a) |id| _ = Vapor.removeGlobalListener(.keydown, id);
    listener_a = null;
}

fn listenersPage() void {
    Box().id("listeners-page").children({
        Button(addListeners, .{}).id("add-listeners").children({
            Text("Add").end();
        });
        Button(removeListenerA, .{}).id("remove-a").children({
            Text("Remove A").end();
        });
        Button(rerenderOnly, .{}).id("listeners-refresh").children({
            Text("Refresh").end();
        });
        TextFmt("{d}/{d}", .{ key_a, key_b }).id("key-count").end();
    });
}

// ── /listen : Element.listen outlives renders and does not rerender ───────

var listen_element: Vapor.Element = .{};
var listener: ?Vapor.Listener = null;
var listen_hits: u32 = 0;
var listen_renders: u32 = 0;
var listen_target_shown = true;

fn targetClicked(step: u32, _: *Vapor.Event) void {
    listen_hits += step;
}

fn startListening() void {
    listener = listen_element.listen(.click, targetClicked, .{@as(u32, 2)});
}

fn stopListening() void {
    if (listener) |l| l.remove();
    listener = null;
}

fn toggleListenTarget() void {
    listen_target_shown = !listen_target_shown;
    // The listener goes with its element; the handle is stale now.
    if (!listen_target_shown) listener = null;
}

fn listenPage() void {
    listen_renders += 1;
    Box().id("listen-page").children({
        if (listen_target_shown) {
            Box().id("listen-target").ref(&listen_element).children({
                Text("Target").end();
            });
        }
        Button(startListening, .{}).id("listen-start").children({
            Text("Listen").end();
        });
        Button(stopListening, .{}).id("listen-stop").children({
            Text("Stop").end();
        });
        Button(toggleListenTarget, .{}).id("listen-toggle").children({
            Text("Toggle").end();
        });
        Button(rerenderOnly, .{}).id("listen-refresh").children({
            Text("Refresh").end();
        });
        TextFmt("hits={d} listeners={d}", .{ listen_hits, Vapor.lib.element_listeners.count() }).id("listen-state").end();
        TextFmt("{d}", .{listen_renders}).id("listen-renders").end();
    });
}

// ── /focus : onFocus and onBlur on ordinary elements ───────────────────────

var focus_count: u32 = 0;
var blur_count: u32 = 0;

fn focused(_: *Vapor.Event) void {
    focus_count += 1;
}

fn blurred(_: *Vapor.Event) void {
    blur_count += 1;
}

var field_focus_count: u32 = 0;
var field_change_count: u32 = 0;

fn fieldFocused(_: *Vapor.Event) void {
    field_focus_count += 1;
}

fn fieldChanged(_: *Vapor.Event) void {
    field_change_count += 1;
}

fn focusPage() void {
    Box().id("focus-page").children({
        Button(toggleHidden, .{}).id("focus-target").onFocus(focused).onBlur(blurred).children({
            Text("Focus me").end();
        });
        TextField(.string).id("focus-field").onFocus(fieldFocused).onChange(fieldChanged, .{}).end();
        TextFmt("{d}/{d}", .{ focus_count, blur_count }).id("focus-count").end();
        TextFmt("{d}/{d}", .{ field_focus_count, field_change_count }).id("field-count").end();
    });
}

// ── /focus-ring : .focusRing shows under keyboard focus, not a click ───────

/// A style with a hover, which `.focusRing` on the builder adds to.
const hover_style = Vapor.Style{ .interactive = .{ .hover = .{ .opacity = 0.9 } } };

var late_ring = false;

fn showLateRing() void {
    late_ring = true;
}

fn focusRingPage() void {
    Box().id("focus-ring-page").children({
        Button(noop, .{}).id("ring-a").focusRing(.hex("#ff0000")).children({
            Text("A").end();
        });
        Button(noop, .{}).id("ring-b").style(&hover_style).focusRing(.hex("#0000ff")).children({
            Text("B").end();
        });
        TextField(.string).id("ring-field").focusVisible(.{ .outline = .dashed, .outline_width = 3, .outline_offset = -1 }).end();
        Button(showLateRing, .{}).id("show-late").children({
            Text("Show").end();
        });
        // Its class is new after the first render, so the runtime writes
        // its rules rather than the startup stylesheet.
        if (late_ring) {
            Button(noop, .{}).id("ring-late").focusRing(.hex("#00ff00")).children({
                Text("Late").end();
            });
        }
    });
}

// ── /hooks : Hooks(.{ .mounted, .destroy }) fire around a block ────────────

var hooked = false;
var hook_mounts: u32 = 0;
var hook_destroys: u32 = 0;

fn toggleHooked() void {
    hooked = !hooked;
}

fn rerenderOnly() void {}

fn hooksMounted() void {
    hook_mounts += 1;
}

fn hooksDestroyed() void {
    hook_destroys += 1;
}

fn hooksPage() void {
    Box().id("hooks-page").children({
        Button(toggleHooked, .{}).id("toggle-hooks").children({
            Text("Toggle").end();
        });
        Button(rerenderOnly, .{}).id("hooks-refresh").children({
            Text("Refresh").end();
        });
        if (hooked) {
            Vapor.Hooks(.{ .mounted = hooksMounted, .destroy = hooksDestroyed })({
                Text("inside").id("hooked").end();
            });
        }
        TextFmt("{d}/{d}", .{ hook_mounts, hook_destroys }).id("hooks-count").end();
    });
}

// ── /leave, /left : leaving a page runs its destroy hooks ──────────────────
// The two pages' roots have no id, so /left reuses /leave's root element,
// which is never removed. The child has one, so it is removed.

var page_destroys: u32 = 0;
var child_destroys: u32 = 0;

fn pageDestroyed() void {
    page_destroys += 1;
}

fn childDestroyed() void {
    child_destroys += 1;
}

fn leavePage() void {
    Box().onDestroy(pageDestroyed, .{}).children({
        Box().id("leave-child").onDestroy(childDestroyed, .{}).children({
            Text("Leaving").end();
        });
        Link(.{ .url = "/left" }).id("to-left").children({
            Text("Go").end();
        });
    });
}

fn leftPage() void {
    Box().children({
        TextFmt("{d}/{d}", .{ page_destroys, child_destroys }).id("left-count").end();
        Link(.{ .url = "/leave" }).id("to-leave").children({
            Text("Back").end();
        });
        // The hooks run after the render that left the page.
        Button(rerenderOnly, .{}).id("left-refresh").children({
            Text("Refresh").end();
        });
    });
}

// ── /input : typing flows back into Zig state ──────────────────────────────

var name: []const u8 = "";

fn nameChanged(evt: *Vapor.Event) void {
    name = Vapor.dupe(evt.text(), .persist);
}

var secret: []const u8 = "";

fn input() void {
    Box().id("input-page").children({
        TextField(.string).id("name").bind(&name).onChange(nameChanged, .{}).end();
        TextFmt("Hello, {s}!", .{name}).id("greeting").end();
        // What the runtime sets when it creates an element, which a
        // prerendered page has to end up with too.
        TextField(.password).id("secret").bind(&secret).end();
        // Its URL follows the name, so typing updates the link in place.
        Link(.{ .url = if (name.len > 0) "/b" else "/a", .aria_label = "Go to page A" }).id("labelled-link").children({
            Text("A").end();
        });
        Button(noop, .{}).id("labelled-button").ariaLabel("Do nothing").children({
            Text("Nothing").end();
        });
    });
}

// ── /form : a form and a table ────────────────────────────────────────────

var sent: u32 = 0;

fn send(evt: *Vapor.Event) void {
    // Or the browser loads the page again.
    evt.preventDefault();
    sent += 1;
    // A form's submit does not render by itself.
    Vapor.cycle();
}

fn form() void {
    Box().id("form-page").children({
        TextFmt("Sent: {d}", .{sent}).id("sent").end();
        Vapor.Form(send, .{}).id("the-form").children({
            // Without an id of its own: one with an id was found and moved.
            Text("Your name").end();
            Vapor.FieldSet().id("the-fieldset").children({
                TextField(.string).id("in-form").bind(&name).end();
            });
            Vapor.SubmitButton().id("the-submit").children({
                Text("Send").end();
            });
        });
        Vapor.Table().id("the-table").children({
            Vapor.TableBody().children({
                Vapor.TableRow().children({
                    Vapor.TableCell().id("the-cell").children({
                        Text("cell").end();
                    });
                });
            });
        });
    });
}

// ── /numbers : number fields bound to Zig values ──────────────────────────

var quantity: i32 = 3;
var price: f32 = 2.5;
var stock: i32 = 0;

fn numbers() void {
    Box().id("numbers-page").children({
        TextField(.int).id("quantity").bind(&quantity).end();
        TextField(.float).id("price").bind(&price).end();
        TextFmt("{d} at {d}", .{ quantity, price }).id("order").end();
        TextField(.int).id("stock").config(.{ .min = 0 }).bind(&stock).end();
        TextFmt("{d} left", .{stock}).id("stock-left").end();
        TextField(.int).id("no-value").end();
    });
}

// ── /signin and /auth/callback : KeyStone's OAuth state ────────────────────

fn signIn() void {
    KeyStone.signInWithOauth(.google);
}

fn signInPage() void {
    Box().id("signin-page").children({
        Button(signIn, .{}).id("sign-in").children({
            Text("Sign in with Google").end();
        });
    });
}

fn callbackPage() void {
    Box().id("callback-page").children({
        Text(KeyStone.getAuthState().err orelse "none").id("auth-error").end();
    });
}

// ── /escape : text is text, never markup ───────────────────────────────────

fn escape() void {
    Box().id("escape-page").children({
        Text("<img src=x onerror=\"window.__xss = 1\">").id("payload").end();
    });
}

// ── /a and /b : client-side navigation, and memory across route changes ───

fn pageA() void {
    Box().id("page-a").children({
        Text("Page A").end();
        Link(.{ .url = "/b" }).id("to-b").children({
            Text("Go to B").end();
        });
        for (0..50) |i| {
            TextFmt("A row {d}", .{i}).end();
        }
        // Reached by scrolling down: the page it opens starts at the top.
        Box().height(.px(2000)).children({});
        Link(.{ .url = "/b" }).id("to-b-bottom").children({
            Text("Go to B from the bottom").end();
        });
    });
}

fn pageB() void {
    Box().id("page-b").children({
        Text("Page B").end();
        Link(.{ .url = "/a" }).id("to-a").children({
            Text("Go to A").end();
        });
        for (0..50) |i| {
            TextFmt("B row {d}", .{i}).end();
        }
        // Tall enough that it could open scrolled down.
        Box().height(.px(2000)).children({});
    });
}

// ── /fetch : a request's lifecycle reaches the DOM ─────────────────────────

var request: ?*Vapor.Fetch.Request = null;
var fetched: []const u8 = "";

fn onFetched(result: Vapor.Fetch.Result) void {
    switch (result) {
        .ok => |response| fetched = Vapor.dupe(response.body, .persist),
        .err => |err| fetched = Vapor.dupe(err.message, .persist),
    }
}

fn fetchPage() void {
    if (request == null) {
        const req = Vapor.fetch("/api/greeting.txt", .{});
        req.handle(onFetched, .{});
        request = req;
    }
    Box().id("fetch-page").children({
        switch (request.?.state()) {
            .idle, .loading => Text("loading").id("fetch-state").end(),
            .ok => TextFmt("ok:{s}", .{fetched}).id("fetch-state").end(),
            .err => TextFmt("err:{s}", .{fetched}).id("fetch-state").end(),
        }
    });
}

// ── /storage : localStorage round trips, including floats ──────────────────

fn saveValues() void {
    Vapor.store("int", @as(u32, 42));
    Vapor.store("float", @as(f32, 2.5));
    Vapor.store("text", @as([]const u8, "zig"));
    Vapor.store("list", "[1,2,39]");
}

// What an app does with its data as it starts: there is no page yet, and so
// none whose memory `.frame` could be.
var saved_sum: ?u32 = null;

fn loadSaved() void {
    const text = Vapor.load([]const u8, "list") orelse return;
    const saved = std.json.parseFromSliceLeaky([]const u32, Vapor.arena(.frame), text, .{}) catch return;
    var sum: u32 = 0;
    for (saved) |n| sum += n;
    saved_sum = sum;
}

fn storagePage() void {
    Box().id("storage-page").children({
        Button(saveValues, .{}).id("save").children({
            Text("Save").end();
        });
        TextFmt("int={?d} float={?d} text={?s}", .{
            Vapor.load(u32, "int"),
            Vapor.load(f32, "float"),
            Vapor.load([]const u8, "text"),
        }).id("stored").end();
        TextFmt("at the start: {?d}", .{saved_sum}).id("saved-sum").end();
    });
}

// ── /urls : script URLs are blocked; other origins are not routed ──────────

fn urls() void {
    Box().id("urls-page").children({
        Link(.{ .url = "javascript:window.__pwned = 1" }).id("js-link").children({
            Text("script link").end();
        });
        Link(.{ .url = " JaVa\tScRiPt:window.__pwned = 2" }).id("js-link-obfuscated").children({
            Text("obfuscated script link").end();
        });
        Link(.{ .url = "https://example.com/elsewhere" }).id("external").children({
            Text("external").end();
        });
        Link(.{ .url = "/a" }).id("internal").children({
            Text("internal").end();
        });
    });
}

// ── /stale : renders that change nothing keep event targets current ─────

var stale_hovers: u32 = 0;

fn staleHovered(_: *Vapor.Event) void {
    stale_hovers += 1;
}

// Each render builds its nodes in a fresh frame arena, and resetting the
// arena from two renders back hands its buffers back to the allocator. In an
// app, other allocations (fetched data, say) soon reuse them; here every
// size class is filled with junk, so a node pointer kept from an older render
// reads garbage rather than a look-alike node.
fn staleRefresh() void {
    var size: usize = 1024;
    while (size <= 1024 * 1024) : (size *= 2) {
        const junk = Vapor.lib.allocator_global.alloc(u8, size) catch return;
        @memset(junk, 0xAA);
        Vapor.lib.allocator_global.free(junk);
    }
}

fn stalePage() void {
    Box().id("stale-page").children({
        Box().id("stale-target").onEvent(.mouseover, staleHovered, .{}).children({
            Text("Hover me").end();
        });
        TextFmt("hovers={d}", .{stale_hovers}).id("stale-hovers").end();
        Button(staleRefresh, .{}).id("stale-refresh").children({
            Text("Refresh").end();
        });
    });
}

// ── /drag : .createDraggable moves its element with the pointer ────────────

var drag: Vapor.Draggable = .{};
var drag_first_render = true;

fn dragPage() void {
    const d = &drag;
    if (drag_first_render) {
        drag_first_render = false;
        // A Draggable made without an element holds junk there (Debug fills
        // undefined memory with 0xAA); zero would hide the bug, since wasm
        // can write to address 0.
        d.element = @ptrFromInt(0xAAAA_AAA8);
    }
    Box().id("drag-page").children({
        Box()
            .id("drag-target")
            .width(.px(40))
            .height(.px(40))
            .background(.black)
            .createDraggable(d)
            .children({});
    });
}

// ── /mount-off : an element that stops having an onMount hook ─────────────

var mount_on = true;

fn mounted() void {}

fn toggleMount() void {
    mount_on = !mount_on;
}

fn mountOffPage() void {
    Box().id("mount-off-page").children({
        // The same element in the same place, with and without the hook.
        const target = Box().id("mount-off-target");
        if (mount_on) {
            target.onMount(mounted, .{}).children({});
        } else {
            target.children({});
        }
        Button(toggleMount, .{}).id("mount-off-toggle").children({
            Text("Toggle").end();
        });
    });
}

// ── /once : one event, one handler call ──────────────────────────────────

var once_keys: u32 = 0;
var once_overs: u32 = 0;

fn onceKey(_: *Vapor.Event) void {
    once_keys += 1;
}

fn onceOver(_: *Vapor.Event) void {
    once_overs += 1;
}

fn oncePage() void {
    Box().id("once-page").children({
        Box()
            .id("once-target")
            .tabIndex(0)
            .onEvent(.keydown, onceKey, .{})
            .onEvent(.mouseover, onceOver, .{})
            .children({
            Text("Target").end();
        });
        TextFmt("keys={d} overs={d}", .{ once_keys, once_overs }).id("once-count").end();
    });
}

// ── /aria : accessibility attributes follow state both ways ─────────────────

var aria_off = true;

fn toggleAria() void {
    aria_off = !aria_off;
}

fn ariaPage() void {
    Box().id("aria-page").children({
        // aria-disabled is written only while true.
        Box()
            .id("aria-target")
            .a11y(Vapor.Accessibility.init().setDisabled(aria_off))
            .children({
            Text("Target").end();
        });
        Button(toggleAria, .{}).id("aria-toggle").children({
            Text("Toggle").end();
        });
    });
}

// ── /attrs : .attribute sets any attribute, and follows state ─────────────

var attrs_on = true;

fn toggleAttrs() void {
    attrs_on = !attrs_on;
}

var other_icon = false;

fn swapIcon() void {
    other_icon = !other_icon;
}

fn fontsPage() void {
    Vapor.Stack().layout(.top_left).children({
        Text("AAAA").id("fonts-body").fontSize(20).end();
        Text("AAAA").id("fonts-other").fontSize(20).fontFamily("monospace").end();
        Vapor.Icon(if (other_icon) .none else .square).id("fonts-icon").font(20, 700, null).end();
        Button(swapIcon, .{}).id("fonts-swap").children({
            Text("Swap").end();
        });
    });
}

fn attrsPage() void {
    Box().id("attrs-page").children({
        var target = Box()
            .id("attrs-target")
            .attribute("data-kind", "box")
            .attribute("title", if (attrs_on) "on" else "off")
            .attribute("data-quote", "say \"hi\" & <bye>");
        // Written only while on: it goes away when a render leaves it out.
        if (attrs_on) target = target.attribute("data-only-on", "yes");
        target.children({
            Text("Target").end();
        });
        Button(toggleAttrs, .{}).id("attrs-toggle").children({
            Text("Toggle").end();
        });
        TextField(.string)
            .id("attrs-field")
            .attribute("inputmode", "numeric")
            .attribute("autocomplete", if (attrs_on) "one-time-code" else "off")
            .end();
    });
}

// ── /collapse : Collapse animates to its content's height ─────────────────

var collapse_open = false;

fn toggleCollapse() void {
    collapse_open = !collapse_open;
}

fn collapsePage() void {
    Vapor.Stack().id("collapse-page").children({
        Button(toggleCollapse, .{}).id("collapse-toggle").children({
            Text("Toggle").end();
        });
        Vapor.Collapse(collapse_open).id("collapse-content").padding(.all(16)).spacing(8).direction(.column).children({
            Text("First line of the panel").id("collapse-first").end();
            Text("Second line").end();
            Text("Third line").end();
            Button(noop, .{}).id("collapse-inner-button").children({
                Text("Inside").end();
            });
        });
        Text("After the panel").id("collapse-after").end();
    });
}

// ── /focus-any : Element.focus works on any focusable element ─────────────

var focus_any_target: Vapor.Element = .{};

fn focusTheTarget() void {
    focus_any_target.focus();
}

fn noop() void {}

fn focusAnyPage() void {
    Box().id("focus-any-page").children({
        Button(noop, .{}).id("focus-any-target").ref(&focus_any_target).children({
            Text("Target").end();
        });
        Button(focusTheTarget, .{}).id("focus-any-go").children({
            Text("Focus it").end();
        });
    });
}

// ── /timeout : named timeouts replace, fire once, re-arm and free ──────────

var timeout_arms: u32 = 0;
var timeout_fires: u32 = 0;
var timeout_last: u32 = 0;
var timeout_chain_left: u32 = 0;

fn timeoutFired(arm: u32) void {
    timeout_fires += 1;
    timeout_last = arm;
}

/// Arms the same named timeout again: the pending one is replaced.
fn armTimeout() void {
    timeout_arms += 1;
    Vapor.timeout("browser-test-timeout", 150, timeoutFired, .{timeout_arms});
}

/// Runs three times: each run arms the next one under its own name.
fn chainStep() void {
    timeout_fires += 1;
    timeout_chain_left -= 1;
    if (timeout_chain_left > 0) Vapor.timeout("browser-test-chain", 30, chainStep, .{});
}

fn startChain() void {
    timeout_chain_left = 3;
    Vapor.timeout("browser-test-chain", 30, chainStep, .{});
}

fn timeoutPage() void {
    Box().id("timeout-page").children({
        Button(armTimeout, .{}).id("timeout-arm").children({
            Text("Arm").end();
        });
        Button(startChain, .{}).id("timeout-chain").children({
            Text("Chain").end();
        });
        TextFmt("fires={d} last={d} pending={d}", .{
            timeout_fires,
            timeout_last,
            Vapor.lib.ctx_callback_registry.count(),
        }).id("timeout-state").end();
    });
}

// ── /transition : a declared transition runs when state changes the style ──

var transition_wide = false;

fn toggleTransition() void {
    transition_wide = !transition_wide;
}

/// The same tree on both pages, so navigating reuses the box (ids are
/// positional) with another width.
fn transitionBox(width: f32) void {
    Box()
        .id("transition-box")
        .width(.px(width))
        .height(.px(20))
        .background(.hex("#336699"))
        .transition(.{ .properties = &.{.width}, .duration = 300, .timing = .linear })
        .end();
}

/// The same with a delay, which must not play on the next page either.
fn delayBox(width: f32) void {
    Box()
        .id("delay-box")
        .width(.px(width))
        .height(.px(20))
        .background(.hex("#339966"))
        .transition(.{ .properties = &.{.width}, .duration = 100, .timing = .linear, .delay = 400 })
        .end();
}

/// Opts in to animating across pages too.
fn morphBox(width: f32) void {
    Box()
        .id("morph-box")
        .width(.px(width))
        .height(.px(20))
        .background(.hex("#993366"))
        .morph(true)
        .end();
}

fn transitionPage() void {
    Box().id("transition-page").children({
        Button(toggleTransition, .{}).id("transition-toggle").children({
            Text("Toggle").end();
        });
        Link(.{ .url = "/transition-b" }).id("transition-to-b").children({
            Text("To B").end();
        });
        transitionBox(if (transition_wide) 300 else 60);
        morphBox(60);
        delayBox(if (transition_wide) 300 else 60);
        // `.duration` alone animates how it looks, not its size.
        Box()
            .id("duration-box")
            .width(.px(if (transition_wide) 300 else 60))
            .height(.px(20))
            .background(if (transition_wide) .hex("#000000") else .hex("#ffffff"))
            .radius(.all(if (transition_wide) 10 else 0))
            .duration(300)
            .end();
        Box().id("named-box").transition(.{ .properties = &.{.background_color}, .duration = 120 }).end();
        Box().id("all-box").transition(.{ .properties = &.{.all}, .duration = 120 }).end();
        Box().id("look-width-box").transition(.{ .properties = &.{ .look, .transform, .width }, .duration = 120 }).end();
        Box().id("layout-box").transition(.{ .properties = &.{.layout}, .duration = 120 }).end();
    });
}

// Two pages whose boxes are one element to the diff. On A each has an
// inline style; on B none does, or another one. `same-box` keeps its
// classes across the pages, `wider-box` changes them.
var inline_swapped = false;

fn swapInline() void {
    inline_swapped = !inline_swapped;
}

fn inlinePageA() void {
    Box().id("inline-page").children({
        Link(.{ .url = "/inline-b" }).id("inline-to-b").children({
            Text("To B").end();
        });
        Button(swapInline, .{}).id("inline-swap").children({
            Text("Swap").end();
        });
        Box().id("same-box").width(.px(100))
            .inlineStyle("{s}", .{if (inline_swapped) "outline: 2px solid blue;" else "flex: 1 1 420px; outline: 3px solid red;"})
            .children({
            Text("same").end();
        });
        Box().id("wider-box").width(.px(100)).inlineStyle("flex: 1 1 420px;", .{}).children({
            Text("wider").end();
        });
    });
}

fn inlinePageB() void {
    Box().id("inline-page").children({
        Link(.{ .url = "/inline-a" }).id("inline-to-b").children({
            Text("To A").end();
        });
        Button(swapInline, .{}).id("inline-swap").children({
            Text("Swap").end();
        });
        Box().id("same-box").width(.px(100)).children({
            Text("same").end();
        });
        Box().id("wider-box").width(.px(200)).children({
            Text("wider").end();
        });
    });
}

// ── /measure-gone : a layout callback measures an element just removed ──────

var measured_shown = true;
var measured: Vapor.Element = .{};
var measured_height: f32 = -1;

/// Removes the box, and measures it on the next layout, as a component
/// fitting its height to its text does after a keystroke a tab switch
/// follows within two frames.
fn removeAndMeasure() void {
    measured_shown = false;
    Vapor.onLayout(measureGone, .{});
}

fn measureGone() void {
    measured_height = measured.scrollHeight();
    Vapor.cycle();
}

fn measureGonePage() void {
    Box().id("measure-page").children({
        Button(removeAndMeasure, .{}).id("measure-remove").children({
            Text("Remove and measure").end();
        });
        if (measured_shown) Box().id("measured-box").ref(&measured).height(.px(40)).children({
            Text("measured").end();
        });
        Text(Vapor.fmtln("height {d:.0}", .{measured_height})).id("measured-height").end();
    });
}

fn transitionPageB() void {
    Box().id("transition-page").children({
        Button(toggleTransition, .{}).id("transition-toggle").children({
            Text("Toggle").end();
        });
        Link(.{ .url = "/transition" }).id("transition-to-b").children({
            Text("To A").end();
        });
        transitionBox(400);
        morphBox(400);
        delayBox(400);
    });
}

// ── /playground : an iframe runs wasm the page hands it ────────────────────

/// The wasm to run is this app's own: in the iframe it renders "/", so the
/// counter on the home page shows that it booted and handles events. The
/// binding exists only in the browser, not in the prerendering generator.
fn runPlayground() void {
    const url = "/zig-out/bin/vapor.wasm";
    if (Vapor.lib.isWasi) Vapor.Wasm.runPlaygroundWasm(url.ptr, url.len);
}

fn playgroundPage() void {
    Box().id("playground-page").children({
        Button(runPlayground, .{}).id("playground-run").children({
            Text("Run").end();
        });
        Vapor.Iframe("/playground.html").id("playground-frame").end();
    });
}

// ── /users/:id : dynamic segments ──────────────────────────────────────────

fn userPage() void {
    Box().id("user-page").children({
        TextFmt("user={?s}", .{Vapor.routeParam("id")}).id("user-id").end();
        Link(.{ .url = "/users/42/edit" }).id("to-edit").children({
            Text("Edit").end();
        });
    });
}

fn userEditPage() void {
    Box().id("user-edit-page").children({
        TextFmt("editing={?s}", .{Vapor.routeParam("id")}).id("user-edit-id").end();
    });
}

fn newUserPage() void {
    Text("New user form").id("new-user").end();
}

// Registered as /error: what vapor renders for a path no page matches.
fn notFound() void {
    Text("Not found").id("not-found").end();
}

// ── /resize : .onResize across removal and an element rebuilt under a new id

var resize_shown = true;
var resize_wide = false;
var resize_alt_id = false;
var resize_renders: u32 = 0;
var resized_width: f32 = 0;

fn sized(entry: Vapor.Kit.ResizeEntry) void {
    resized_width = entry.width;
    Vapor.cycle();
}

fn widenResized() void {
    resize_wide = !resize_wide;
}

fn toggleResized() void {
    resize_shown = !resize_shown;
}

fn swapResizedId() void {
    resize_alt_id = !resize_alt_id;
}

fn rerenderResize() void {
    resize_renders += 1;
}

fn resizePage() void {
    Box().id("resize-page").children({
        if (resize_shown) {
            Box().id(if (resize_alt_id) "resized-b" else "resized-a")
                .onResize(sized, .{})
                .width(.px(if (resize_wide) 300 else 200))
                .height(.px(20))
                .end();
        }
        TextFmt("{d}", .{resized_width}).id("resized-width").end();
        TextFmt("{d}", .{resize_renders}).id("resize-renders").end();
        Button(widenResized, .{}).id("widen").children({
            Text("Widen").end();
        });
        Button(toggleResized, .{}).id("toggle-resized").children({
            Text("Toggle").end();
        });
        Button(swapResizedId, .{}).id("swap-resized").children({
            Text("Swap").end();
        });
        Button(rerenderResize, .{}).id("rerender-resize").children({
            Text("Render").end();
        });
    });
}

// ── /responsive : .hideOn and .showOn per screen size ─────────────────────

var late_shown = false;

fn showLate() void {
    late_shown = true;
}

fn responsivePage() void {
    Box().id("responsive-page").children({
        // Appears after a render, with base classes no element had before:
        // its screen-size rules must still win over them.
        Button(showLate, .{}).id("show-late").children({
            Text("Show").end();
        });
        if (late_shown) {
            Box().id("late-hidden").width(.px(123)).padding(.all(11)).hideOn(.mobile).children({
                Text("late").end();
            });
            Box().id("late-padded").width(.px(124)).padding(.all(21)).responsive(.mobile, .{ .padding = .all(3) }).children({
                Text("late padded").end();
            });
        }
        Box().id("mobile-only").showOn(.mobile).children({
            Text("mobile").end();
        });
        Box().id("tablet-up").showOn(.tablet).children({
            Text("tablet and up").end();
        });
        Box().id("desktop-only").showOn(.desktop).children({
            Text("desktop").end();
        });
        // .hideOn and .responsive on the same screen size, in both orders.
        Box().id("hidden-then-padded").hideOn(.mobile).responsive(.mobile, .{ .padding = .all(4) }).children({
            Text("not on phones").end();
        });
        Box().id("padded-then-hidden").responsive(.mobile, .{ .padding = .all(4) }).hideOn(.mobile).children({
            Text("not on phones either").end();
        });
        // Spacing and direction per screen size; a margin-only override keeps
        // the padding.
        Vapor.Stack().id("spaced").padding(.all(20)).responsive(.mobile, .{ .padding = .all(4), .direction = .row }).children({
            Text("a").end();
            Text("b").end();
        });
        Box().id("margined").padding(.all(20)).responsive(.mobile, .{ .margin = .all(6) }).children({
            Text("m").end();
        });
    });
}

// ── /svg : an Svg whose markup changes ─────────────────────────────────────

var svg_wide = false;

fn widenSvg() void {
    svg_wide = !svg_wide;
}

fn svgPage() void {
    Box().id("svg-page").children({
        Vapor.Svg(.{ .svg = if (svg_wide)
            \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 100"><rect id="wide-rect" width="400" height="100"/></svg>
        else
            \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100" preserveAspectRatio="none"><circle id="dot" r="10"/></svg>
        }).id("drawing").end();
        Button(widenSvg, .{}).id("widen-svg").children({
            Text("Widen").end();
        });
    });
}

// ── /layout : onLayout runs when the render it waits for changes nothing ──

var layout_shown = false;
var layout_runs: u32 = 0;

/// Asks for another render that changes nothing, as a chart does when it
/// measures the size it already had.
fn rerenderOnMount() void {
    Vapor.cycle();
}

fn layoutRan() void {
    layout_runs += 1;
    Vapor.cycle();
}

fn showLayoutBox() void {
    layout_shown = true;
    Vapor.onLayout(layoutRan, .{});
}

fn layoutPage() void {
    Box().id("layout-page").children({
        Button(showLayoutBox, .{}).id("show-layout").children({
            Text("Show").end();
        });
        if (layout_shown) {
            Box().id("layout-box").children({
                Vapor.onMount(rerenderOnMount, .{});
                Text("box").end();
            });
        }
        TextFmt("{d}", .{layout_runs}).id("layout-runs").end();
    });
}
