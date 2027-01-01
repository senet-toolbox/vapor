# Vapor

A UI framework for Zig that compiles to WebAssembly.

Vapor gives you a declarative component API, a keyed reconciler, and a CSS
compiler, with a memory model built for the browser: per-route arenas, interned
strings, and style data packed behind pointer groups so the node tree stays
small. You write pages and components in Zig; Vapor produces the DOM operations
and the stylesheet.

> **Status: alpha.** The API is still moving. Breaking changes bump the major
> version and are documented with migration notes in
> [CHANGELOG.md](CHANGELOG.md), but there is no deprecation cycle yet. It is
> used in production by one site ([senet.run](https://senet.run)).

## Requirements

- **Zig 0.17.0** — Vapor tracks Zig closely and will not build on older versions.
- A WebAssembly host. The shipping target is `wasm32-wasi`.

## Installation

```bash
zig fetch --save git+https://github.com/senet-toolbox/vapor
```

Or, while developing against a local checkout:

```zig
// build.zig.zon
.dependencies = .{
    .vapor = .{ .path = "../vapor" },
},
```

## Setup

Vapor requires two modules from your application. It will not compile without
them — they are how the framework learns your icon set and your theme.

| Module   | Provides                                        |
| -------- | ----------------------------------------------- |
| `config` | `IconTokens` — the icons your app can reference  |
| `theme`  | `ThemeTokens` and `Colors` — your design tokens  |

```zig
// build.zig
const config_module = b.addModule("config", .{
    .root_source_file = b.path("src/config.zig"),
    .optimize = optimize,
});

const vapor_dep = b.dependency("vapor", .{ .target = target, .optimize = optimize });
const vapor_module = vapor_dep.module("vapor");
vapor_module.addImport("config", config_module);

// theme depends on vapor, and vapor depends on theme — a deliberate cycle,
// which Zig resolves at the module level.
const theme_module = b.addModule("theme", .{
    .root_source_file = b.path("src/Theme.zig"),
    .target = target,
    .optimize = optimize,
    .imports = &.{.{ .name = "vapor", .module = vapor_module }},
});
vapor_module.addImport("theme", theme_module);
```

Vapor also ships the JavaScript runtime that loads the wasm and applies its
DOM operations. Install it next to your wasm so the two always come from the
same Vapor version:

```zig
// build.zig, after b.installArtifact(exe)
b.getInstallStep().dependOn(&b.addInstallBinFile(
    vapor_dep.namedLazyPath("runtime"),
    "bundle.min.js",
).step);
```

and load it from your HTML with `<script type="module" src="/bundle.min.js">`
(served from `zig-out/bin/`). Install `browser.min.js` beside it as well; the
runtime fetches it only for apps that use a browser API (see below):

```zig
b.getInstallStep().dependOn(&b.addInstallBinFile(
    vapor_dep.namedLazyPath("runtime-browser"),
    "browser.min.js",
).step);
```

`metal vapor create` sets all of this up.

The two modules are small:

```zig
// src/config.zig
pub const IconTokens = struct {
    web: ?[]const u8 = null,
    svg: ?[]const u8 = null,
    letter: ?[]const u8 = null,

    // The icon's letter in the icon font given to `Vapor.setFonts`.
    pub const search = IconTokens{ .letter = "\u{f52a}" };
    // Or the class the icon font's own stylesheet, in template.html, has for it.
    pub const house = IconTokens{ .web = "bi bi-house" };
};
```

```zig
// src/Theme.zig
const Vapor = @import("vapor");
const Color = Vapor.Types.Color;

pub const ThemeTokens = enum(u8) { none, text, background, primary };

pub const Colors = struct {
    text: Color = .black,
    background: Color = .white,
    primary: Color = .vapor_blue,
};

pub const Light = Colors{};
pub const Dark = Colors{ .text = .white, .background = .black };
```

## A minimal app

```zig
const std = @import("std");
const Vapor = @import("vapor");
const Theme = @import("theme");

fn HomePage() void {
    Vapor.Center().size(.full).children({
        Vapor.Text("Hello, world!").end();
    });
}

fn initPages() void {
    Vapor.Page(.{ .route = "/" }, HomePage, null);
}

// Called from JavaScript once the module is instantiated.
pub export fn init() void {
    Vapor.init(.{});
    Vapor.Animation.new();

    Vapor.setGlobalStyleVariables(.{
        .themes = &.{
            .{ .name = "light", .theme = Theme.Light, .default = true },
            .{ .name = "dark", .theme = Theme.Dark },
        },
    });

    initPages();
}
```

## Core concepts

### Components

Components are built with a fluent builder. Containers take a `children` block;
leaves end with `.end()`.

```zig
Vapor.Box()
    .size(.full)
    .padding(.all(16))
    .children({
        Vapor.Heading(1, "Title").end();
        Vapor.Text("Body copy").end();
        Vapor.Button(onClick, .{}).children({
            Vapor.Text("Click me").end();
        });
    });
```

The full set is re-exported from the root: `Box`, `Row`, `Stack`, `Center`,
`Text`, `TextFmt`, `Heading`, `Button`, `Link`, `Image`, `Svg`, `Icon`, `List`,
`Table`, `Form`, `TextField`, `TextArea`, and others.

### Stable identity — `.id()`

Vapor names each element automatically, from its type and its position among
its siblings. That is fine for static layout, but it means **an element that
moves gets a new name**, and the reconciler — which matches old to new by name —
sees a delete and an insert rather than a move.

Give anything that can move an explicit id:

```zig
for (todos.items) |todo| {
    Vapor.Row().id(todo.id).children({      // survives reordering
        Vapor.Text(todo.title).end();
    });
}
```

Reach for it when a list can reorder, when items are inserted or removed
anywhere but the end, or when an element sits after a sibling that renders
conditionally. The symptom of a missing id is an element that appears twice for
a moment, or that loses its DOM state (scroll position, focus, an in-progress
CSS transition) when something above it changes.

The value also becomes the element's DOM id, so it must be unique in the
document.

The same goes for **branches that render different content in one place**,
such as a tab's panel or a page's step. Unnamed, the second branch's elements
take the first's names, so the reconciler restyles the old elements into the
new content instead of building it, and any transition on them animates the
change. Name each branch's root and its content is built fresh, while
renders of the same branch keep reusing their elements:

```zig
Vapor.Stack().id(panel_ids[tab]).children({   // a name per tab
    switch (tab) { ... }
});
```

### Transitions

`.duration(ms)`, or a `.transition(...)` that names no property, animates how
an element looks: colours, opacity, shadow, corners, transform and filters
(`.look`). It does not animate size, position or spacing, which would otherwise
animate whenever an element is reused for other content or the window crosses a
breakpoint. Name what should animate instead:

```zig
.transition(.{ .properties = &.{ .look, .width }, .duration = 200 }) // looks, and width
.transition(.{ .properties = &.{ .opacity, .border_radius }, .duration = 200 })
.transition(.{ .properties = &.{.layout}, .duration = 200 }) // size, spacing and place
.transition(.{ .properties = &.{.all}, .duration = 200 }) // everything
```

Each property is its CSS name in snake_case: `.border_radius` animates
`border-radius`, `.stroke_dashoffset` animates `stroke-dashoffset`. `.look`,
`.layout` and `.all` are groups; a property in two of the ones you list is
animated once.

### Opening and closing — `Collapse`

`Vapor.Collapse(open)` is a box that slides open to its content's height,
whatever that is, and shut to nothing, over 150ms. Shut, its content is out of
the tab order and hidden from screen readers. Style it like a `Box`: the calls
apply to the content, so its padding folds away too.

```zig
Vapor.Collapse(item.is_open)
    .padding(.all(12))
    .children({
        Vapor.Text(item.answer).end();
    });
```

### Other attributes — `.attribute()`

For an HTML attribute vapor has no call for, such as `data-*`, `title` or
`inputmode`. It is written in prerendered pages too, follows state, and goes
away when a render leaves it out. Roles and `aria-*` belong in `.a11y`, which
checks them; event handlers (`on*`), `id`, `class`, `style`, `href` and `src`
are refused, as they have their own calls.

```zig
Vapor.Box()
    .attribute("data-state", if (open) "open" else "closed")
    .attribute("title", "Drag to reorder")
    .children({ ... });
```

### Events

Attach handlers where the element is built. They are part of the render:
every render attaches them again, and after a handler runs vapor rerenders the
page, so state it changed shows up.

```zig
Vapor.Box().onEvent(.click, select, .{item.id}).children({
    Vapor.Text(item.name).end();
});
// fn select(id: u32, event: *Vapor.Event) void { ... }
```

For document-wide events use `Vapor.addGlobalListener(.keydown, onKey)` (and
`removeGlobalListener`).

`Element.listen` is for listeners that should not be tied to rendering, such as
`scroll` or `pointermove` on one element. It stays across renders until you
remove it or the element leaves the page, and its events do not rerender; call
`Vapor.cycle()` from the handler when the page should change. The element has
to be on the page, so bind it with `.ref()` and call `listen` from `onMount` or
an event handler:

```zig
var panel: Vapor.Element = .{};
var scroll_listener: ?Vapor.Listener = null;

fn mounted() void {
    scroll_listener = panel.listen(.scroll, onScroll, .{});
}
// later: if (scroll_listener) |l| l.remove();
```

### Pages, layouts and hooks

```zig
Vapor.Page(.{ .route = "/docs" }, DocsPage, null);

// Dynamic segments. Static routes win over dynamic ones at the same position
// (/users/new before /users/:id), and routes can nest under a dynamic segment.
Vapor.Page(.{ .route = "/users/:id" }, UserPage, null);
Vapor.Page(.{ .route = "/users/:id/edit" }, EditUserPage, null);
// in UserPage's render: Vapor.routeParam("id") -> "42" on /users/42

// Rendered for any path no page matches. Without one, Vapor shows a built-in
// "Page not found" page with Go back and Home.
Vapor.Page(.{ .route = "/error" }, NotFoundPage, null);

// Wrap a route subtree in shared chrome.
try Vapor.registerLayout("/docs", docsLayout, .{ .reset = true });

// Run before or after navigation.
_ = Vapor.registerHook("/docs", beforeNavigate, .before);
```

Move between pages with `Vapor.navigate("/docs")` (no page load) and
`Vapor.back()`; read the location with `Vapor.currentPath()`,
`Vapor.queryParams()` and `Vapor.origin()`. `Vapor.redirect(url)` leaves the
app with a full page load and `Vapor.openTab(url)` opens a new tab.

### Memory

Vapor never asks you for an allocator. It exposes three arenas with different
lifetimes, and you choose which one a value belongs to:

| Arena      | Lives for                                     |
| ---------- | --------------------------------------------- |
| `.frame`   | two renders — the default for UI strings       |
| `.view`    | the page on screen; freed when you leave it    |
| `.persist` | the life of the application                    |

```zig
const label = Vapor.frame.fmt("{d} items", .{count}); // freed after this frame
const name  = Vapor.dupe(user.name, .persist);        // survives navigation
```

### Data fetching

```zig
var users: ?*Vapor.Fetch.Request = null;

fn load() void {
    const req = Vapor.fetch("/api/users", .{}); // GET unless .method says otherwise
    req.handle(onUsers, .{});
    users = req;
}

fn onUsers(result: Vapor.Fetch.Result) void {
    switch (result) {
        .ok => |response| std.log.info("{d}: {s}", .{ response.status, response.body }),
        .err => |err| std.log.err("{s}", .{err.message}),
    }
}

fn render() void {
    switch (users.?.state()) {
        .idle, .loading => Vapor.Text("Loading...").end(),
        .ok => Vapor.Text("Loaded").end(),
        .err => Vapor.Text("Failed").end(),
    }
}
```

`handle(cb, args)` calls `cb(result, args...)`. Requests coalesce, so several
components can ask for the same resource: `GET` and `OPTIONS` share one
`Request` per URL; other methods get their own unless you give them a `key`.

```zig
_ = Vapor.fetch("/api/sync", .{
    .method = .POST,
    .key = "account-sync", // two POSTs with this key share one Request
    .headers = .{ .content_type = "application/json" },
    .body = "{\"full\":true}",
    .body_type = .json,
    .use_credentials = true, // send cookies cross-origin
});
```

`Vapor.Fetch` holds the types: `Request`, `Result`, `Response`,
`ErrorResponse`, `Options`, `Headers`, `Method`, `State`.

### Browser APIs

`Vapor.Browser` binds browser APIs beyond rendering: canvas, audio,
geolocation, IndexedDB, websockets, drag and drop, session storage,
notifications, fullscreen, selection, mutation observers, performance timing,
pointer lock, vibration, screen orientation, battery and Web Share.

```zig
if (Vapor.Browser.geolocationAvailableWasm() == 1) { ... }
```

Their JavaScript is not in the main runtime. When an app's wasm imports any of
them, the runtime fetches `browser.min.js` first; apps that use none never
download it.

### Screen sizes

Styles for one screen size go in `.responsive(platform, ...)`: `.mobile` is
narrower than 768px, `.tablet` 768px and wider, `.desktop` 1024px and wider,
and a wider size's rule wins where they overlap. `.hideOn(platform)` and
`.showOn(platform)` show or hide an element by screen size:

```zig
Vapor.Button(openMenu, .{}).showOn(.mobile).children({ ... }); // phones only
Vapor.Row().showOn(.tablet).children({ ... });                // the full nav
Vapor.Stack()
    .width(.percent(50))
    .responsive(.mobile, .{ .size = .w(.percent(100)) })     // full width on phones
    .children({ ... });
```

An override can change size, padding, margin, direction, gap, wrapping,
scrolling and visual styles such as font size; it writes only what it sets.
These are CSS, so they follow rotation and resizing, and a prerendered page
is right on every screen before the app loads. Branching with
`Vapor.isMobile()` works in the browser, but the static generator always
answers false, so prerendered pages get the desktop branch.

### Knowing when the page is live

Prerendered pages (`-Dgenerate`) are visible before the wasm has loaded, and a
click on them before hydration goes nowhere. After the first render the runtime
marks the page:

```js
document.documentElement.hasAttribute("data-vapor-ready"); // true once live
window.addEventListener("vapor:ready", () => { /* ... */ });
```

End-to-end tests should wait for it before interacting.

### Running a build in an iframe

A page can run another vapor build, such as a playground's, in an iframe.
The frame is a page that marks itself as a playground and loads the
runtime:

```html
<html data-vapor-boot="playground">
  <head><script type="module" src="/bundle.min.js"></script></head>
  <body><main id="contents" style="display: contents"></main></body>
</html>
```

The host renders it with `Vapor.Iframe("/playground.html").id("playground-frame")`
and calls `Vapor.Wasm.runPlaygroundWasm(url.ptr, url.len)` to run a build in
a fresh frame. The frame renders the build's `/` page, whatever its own URL,
and tells its parent `{type: "playground-loaded"}` or
`{type: "playground-error", error}`. The build must use the same vapor
version as the runtime the frame loads.

### Authentication

KeyStone wraps OAuth sign-in, session storage, token refresh and
authenticated fetch for Google, GitHub, Apple and Azure. It expects a backend
that exchanges the OAuth code — tokens are never minted in the browser.

It is a separate module in the vapor package, so apps that do not sign users
in never compile it. Add it in `build.zig`:

```zig
exe.root_module.addImport("keystone", vapor_dep.module("keystone"));
```

and import it with `const KeyStone = @import("keystone");`.

## Testing your app

`Vapor.testing.App` renders your pages natively inside `zig build test`, so
you can check what they show and fire events at them without a browser:

```zig
const Vapor = @import("vapor");
const app_main = @import("main.zig");

test "the counter counts" {
    var app = try Vapor.testing.App.start(app_main.init);
    defer app.deinit();

    try app.visit("/");
    try app.expectText("count", "0");
    try app.click("increment");          // reaches the Button through its label too
    try app.expectText("count", "1");

    try app.input("name", "Ziggy");      // fires the field's input event
    try app.fire("editor", .keydown, .{ .key = "Enter", .ctrl = true });

    try app.click("about-link");         // links, Vapor.navigate and back are followed
    try std.testing.expectEqualStrings("/about", app.path());
}
```

Elements are found by `.id()`. After each event the page renders again, as in
the browser. `app.find(id)` walks the tree and `app.html(allocator)` writes the
page as HTML for snapshots. The test module needs `link_libc = true`. Layout,
CSS, `fetch`, timers and the hooks the runtime runs on the DOM (`onMount`,
`onDestroy`, `onLayout`) need a browser and are not simulated.

## Fonts and icons

List the app's fonts once, in `init`, after `Vapor.init`. The site and a Mac
window both use the list, so template.html needs no `@font-face`, Google Fonts or
icon stylesheet:

```zig
Vapor.setFonts(.{
    // For texts without a `.fontFamily`.
    .body = "Inter, sans-serif",
    // The font of icons with a `letter`.
    .icons = "bootstrap-icons",
    .files = &.{
        // A variable font has all its weights in one file.
        .{ .family = "Inter", .src = "/assets/fonts/Inter.woff2", .weight = 100, .max_weight = 900 },
        .{ .family = "Barlow", .src = "/assets/fonts/Barlow-Bold.woff2", .weight = 700 },
        .{ .family = "bootstrap-icons", .src = "/assets/fonts/bootstrap-icons.woff2" },
    },
});
```

A browser loads a file when a text first uses it, and shows the next font of
the family until then. To have one from the start, add `<link rel="preload"
as="font" type="font/woff2" href="/assets/fonts/Inter.woff2" crossorigin>` to
template.html.

An app that keeps its icon font's stylesheet, with `.web` classes, gives a Mac
window that and the font as `icon_css` and `fonts` of `addMacApp`.

## Running in a Mac window

Experimental. The module `vapor-macos` shows your pages with AppKit views
instead of the DOM; there is no browser or JavaScript in it. The app stays the
same, down to its `init`. Add this to its `build.zig`:

```zig
_ = @import("vapor").addMacApp(b, .{
    .name = "my_app",
    .root_source_file = b.path("src/main.zig"),
    .config = b.path("src/config.zig"),
    .theme = b.path("src/Theme.zig"),
    .optimize = optimize,
});
```

`zig build` still builds the site. `zig build macos` builds
`zig-out/macos/my_app`, and `zig build run-macos` runs it. `zig build
macos-example` in this repository runs `native/example`.

If the app imports more than vapor, theme and config, list it. The modules of
the web build are made for wasm, so the Mac app gets its own:

```zig
    .imports = &.{
        // A package in build.zig.zon. It gets the app's vapor, theme and config.
        .{ .name = "opaque-ui", .from = .{ .package = "opaque_ui" } },
        .{ .name = "keystone", .from = .{ .package = "vapor" } },
        // A file of the app's, which can import those three too.
        .{ .name = "components", .from = .{ .file = b.path("src/components.zig") } },
        // Any other module, used as it is.
        .{ .name = "build_options", .from = .{ .module = build_options.createModule() } },
    },
```

What a page gets from `template.html` and the server, a window needs to be told:

```zig
    // Files and folders to build in: the fonts of `Vapor.setFonts` (see "Fonts
    // and icons"), and what `Graphic(.{ .src = "/assets/logo.svg" })` shows.
    .files = &.{ "assets/fonts", "assets/logo.svg" },
    // Where `Vapor.fetch("/api/users", ...)` goes. The app's requests carry the
    // `Origin` of a page there, which a server may ask for.
    .base_url = "https://example.com",
```

A release build also makes an app to open from Finder and keep in the Dock,
`zig-out/macos/My App.app`, if you say what it is:

```zig
    .title = "My App",
    .bundle = .{
        // Never change it: macOS keeps the app's settings under this name.
        .id = "com.example.my-app",
        .version = "1.2.0",
        // Square, 1024 pixels or more, with the rounded shape and the margin that
        // Mac icons have.
        .icon = b.path("macos/icon.png"),
        // Programs of its own that the app starts, such as a server. They go to
        // Contents/Helpers.
        .helpers = &.{.{ .name = "my-server", .program = server.getEmittedBin() }},
    },
```

`metal vapor release --mac`, or `zig build macos --release=safe`, makes it. It
runs on the kind of Mac it was built on, with the same macOS or a newer one. What
the app stored under `metal vapor run --mac` is not in it: that is a program of
its own to macOS.

Another Mac only opens it without a warning if a developer signed it and Apple
approved it. metal does both, if this Mac has a "Developer ID Application"
certificate; see "Mac apps" in metal's readme. Without metal,
`zig build macos --release=safe "-Dmac-sign=Developer ID Application: …"` signs it,
and `xcrun notarytool` and `xcrun stapler` are for the approval.

`Vapor.redirect` to a path, a page load in a browser, starts the app over at that
page, with nothing left in memory but what `Vapor.store` kept.

Covered: boxes, rows and stacks, text and headings, icons, buttons, links and
routes, SVG (`Svg` and `Graphic`), text fields and `TextArea` with `.bind`,
forms, scrolling, hover, flex sizes, responsive and text styles, borders,
shadows, `.layer` patterns and gradients, `.transform` that moves, scales or
turns, `Anchor` beside its `.anchorSource`,
transitions, animations and themes; `fetch` with cookies, timers and intervals,
`Vapor.store` and `Vapor.load` (kept in the app's preferences), the clipboard,
`onMount` and `onDestroy`; `Vapor.focus`, and an `Element`'s sizes, scrolling,
cursor, selection, text and `mutateAttribute`, `translate3d`, and
`mutateStyleString` with `opacity`, `visibility` or `transition`.

An element with an `.animationExit` leaves the page at once, and what was around
it closes up; a picture of it plays the animation above the page. In a browser it
keeps its place until the animation ends. With Reduce motion on in System
Settings colours and opacity still fade, but nothing slides, grows or scales.

`TextArea` tells the app of every key before it types it, so an editor's
`preventDefault` works; a `TextField` only of Enter, Escape, Tab, Backspace and
the up and down arrows.

Not covered yet:

- Elements: images, `Html`, tables, video, canvas.
- Styles: anything written as CSS (`.inlineStyle`, rules for a `.class`),
  text shadows, blur, and rotation out of the screen's plane (`rotateX`,
  `rotateY`), also in animations. An SVG is drawn still,
  and colours in it with an alpha are to be written `rgba(...)`, not `#rrggbbaa`.
- Browser features: `document.cookie`, global listeners, `Element.listen`,
  dragging, `Event.formData`, and your own JS `extern fn`s.

Unsupported elements and inline styles are logged once when a page uses them; the rest has no effect without a message.

## Static generation

`zig build -Dgenerate=true` prerenders every static route to
`release/<route>/index.html`. Dynamic routes cannot be prerendered without
their values, so they render on the client from `release/app.html`, a copy of
`template.html`. Configure the host to serve `app.html` for paths with no
file (e.g. Netlify `/* /app.html 200`); unknown paths then render your
`/error` page, or the built-in not-found page if you have none.

## Releasing

`addRelease` builds the site to deploy into `release/`. An app made with
`metal vapor create` (metal 3.4.0 or later) has it: run `metal vapor release`. In
another app, call it from your `build.zig`, where `@import("vapor")` is vapor's
build script:

```zig
const vapor = @import("vapor");

const release = b.step("release", "Build the site to deploy");
release.dependOn(vapor.addRelease(b, vapor_dep, .{
    .wasm = release_exe, // your app built with .optimize = .small
    // Prerendered pages, only when asked for (zig build release -Dgenerate=true):
    .generate = if (generate) b.addRunArtifact(generator_exe) else null,
    .copy = &.{"robots.txt"},
}));
```

It empties `release/`, so pages of routes you removed do not linger, then
writes the pages, runs `wasm-opt` and `brotli` on the wasm when they are
installed, and moves the wasm, the JS runtime and the generated CSS to
`release/_vapor/` under names that hash their contents
(`vapor.1b5450ba33.wasm`). Every page is rewritten to load those names, and
`<html data-vapor-wasm>` tells the runtime where the wasm is. A file only gets
a new name when it changes, so the host can cache `_vapor/` forever and only
revalidate the HTML:

| Path            | Cache-Control                         |
| --------------- | ------------------------------------- |
| `/_vapor/*`     | `public, max-age=31536000, immutable` |
| `*.html`        | `no-cache`                            |

Without `.generate` the site is client-rendered: `template.html` becomes its
one page, `index.html`, so point the host's fallback for paths with no file
at `index.html`. With it, every static route is prerendered as well (see
below) and the fallback is `app.html`. The template must load the runtime as
`"/bundle.min.js"`.

## Quick rebuilds

Zig can make wasm without LLVM, which is far quicker, and then rebuild only what
changed. Give the app the option `-Ddev`:

```zig
// build.zig, after exe is made
@import("vapor").addDevOption(b, exe);
```

and leave this running while you work:

```sh
zig build -Ddev -fincremental --watch
```

It is for development: the wasm is larger, and a crash names functions but no
lines. `-Ddev` does nothing in a release build. `-fincremental` is new in Zig;
if something looks wrong, restart without it.

## Build options

| Option     | Default | Effect                                    |
| ---------- | ------- | ----------------------------------------- |
| `-Dstatic` | `false` | Static-render mode                        |
| `-Datomic` | `true`  | Atomic render cycle                       |

## Logging

Route `std.log` to the browser console by making `Vapor.lib.log` your
`logFn`:

```zig
pub const std_options = std.Options{
    .logFn = Vapor.lib.log,
};
```

Vapor reports its own problems — a failed allocation, an animation that was
never registered, an `Element` used before `.ref()` — the same way, with the
scope `.vapor`, so they show up as `[vapor] ...`. Debug and safe builds
include them; small and fast ones leave them out.

## Bundle size

Size depends almost entirely on what your application pulls in — icon sets and
component libraries dominate. Build with `-Doptimize=small` for the
smallest output, and measure your own binary rather than trusting a headline
number.

## Upgrading

`zig build migrate` rewrites an app's source for renamed and removed APIs.
Run it from a vapor checkout; it lists what it would change, and `--write`
applies it:

```sh
zig build migrate -- ../my-app/src            # dry run
zig build migrate -- ../my-app/src --write
zig fmt ../my-app/src
```

It renames (`Binded` → `Element`, `.square_px(` → `.squarePx(`, …), turns
side constructors into literals (`.padding(.tb(8, 4))` →
`.padding(.{ .top = 8, .bottom = 4 })`), merges a `Visual`'s old
`border_*` fields into `.border`, and lists anything it cannot rewrite
safely, with a hint, as "fix by hand". Strings and comments are left alone.
See `CHANGELOG.md` for every change.

## Development

```bash
zig build          # build, and type-check the whole library
zig build check    # type-check only, for wasm32-wasi and the host
zig build test     # run the test suite (also runs check)
```

Browser tests drive `tests/browser/app` in headless Chrome (needs Node 22+):

```bash
zig build browser-test                                   # client-rendered, debug
zig build browser-test -Dbrowser-optimize=small          # what apps ship
zig build browser-test -Dbrowser-dev=true                # Zig's own wasm backend
zig build browser-test -Dbrowser-static=true             # prerendered pages, i.e. hydration
node tests/browser/run.mjs --serve                       # serve the app on :8090 to poke at
```

Set `globalThis.__VAPOR_DEBUG__ = true` before the runtime loads to see its
internal diagnostics in the console.

`zig build check` is worth explaining. Zig analyses declarations lazily, so a
function nothing references is parsed but never type-checked — which means a
library can compile clean while parts of its public API are broken, and users
discover it one API at a time. `src/check.zig` references every public
declaration in every module, so compiling it forces full semantic analysis.
`build.zig` additionally fails the step if a new file under `src/` is not listed
there, so nothing can silently opt out.

It runs against three targets: `wasm32-wasi` (what ships), your host, and
`x86_64-linux` explicitly — the last so that a macOS developer sees the same
result CI does. Native hosts need libc and position-independent code where wasm
does not, and macOS supplies both implicitly, so a Linux-only failure is
otherwise invisible until CI.

### The JS runtime

The runtime source lives in `js/src/`; `js/dist/bundle.min.js` is the built
copy that apps install, committed so that apps need no Node toolchain. After
editing `js/src`, rebuild it (needs `npx`; esbuild is pinned):

```bash
zig build runtime
```

`zig build test` runs `check-abi`, which fails if any `extern fn` in `src/`
has no implementation in the bundle — the browser refuses to instantiate a
module with a missing import, so this would otherwise surface as a LinkError
in every app that reaches the function. CI also rebuilds the bundle and fails
if it differs from the committed one.

## Security notes

- Text and attribute values are HTML-escaped in the SSR path.
- `Vapor.Html(...)` and `Svg` emit raw markup **by design** and are not escaped.
  Treat them like `dangerouslySetInnerHTML`: never pass user input.

## License

MIT — see [LICENSE](LICENSE).
