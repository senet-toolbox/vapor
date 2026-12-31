//! Vapor: build web apps in Zig. Pages and components are Zig functions that
//! describe UI with element builders; Vapor compiles to WebAssembly, diffs
//! each render against the last, and applies the changes to the DOM.
//!
//! ```zig
//! const Vapor = @import("vapor");
//! const Box = Vapor.Box;
//! const Text = Vapor.Text;
//!
//! pub fn init() void {
//!     Vapor.Page(.{ .route = "/" }, render, null);
//! }
//!
//! fn render() void {
//!     Box().padding(.all(16)).children({
//!         Text("Hello from Zig").fontSize(24).end();
//!     });
//! }
//! ```
//!
//! Containers (`Box`, `Row`, `Stack`, ...) take their children in
//! `.children({ ... })`; leaves (`Text`, `Image`, `Icon`, ...) finish with
//! `.end()`. Every builder method returns the builder, so styling chains.
//!
//! The sections below group the API by task. Everything under "Internals" is
//! reachable for advanced use but may change between minor versions.

const std = @import("std");
const builtin = @import("builtin");
const types = @import("lib/types.zig");
const components = @import("lib/components.zig");
const text_field = @import("lib/text_field.zig");

/// The core runtime. Most of what it offers is re-exported below under a
/// stable name; reach into `lib` only for what is not.
pub const lib = @import("lib/vapor.zig");

// ── App and pages ───────────────────────────────────────────────────────────

pub const init = lib.init;
pub const reportErrors = lib.reportErrors;
pub const ErrorReports = lib.ErrorReports;
pub const Page = lib.Page;
pub const PageFn = lib.PageFn;
pub const registerLayout = lib.registerLayout;
pub const routeParam = lib.routeParam;

// ── Navigation ──────────────────────────────────────────────────────────────

const Navigation = lib.Navigation;
/// Navigates within the app to `path`, without a page load.
pub const navigate = Navigation.navigate;
/// Goes back one entry in the browser history.
pub const back = Navigation.back;
/// Adds `path` to the browser history without navigating.
pub const pushPath = Navigation.pushPath;
/// Leaves the app for `url`, with a full page load.
pub const redirect = Navigation.redirect;
/// Opens `url` in a new tab.
pub const openTab = Navigation.openTab;
/// The current URL path, e.g. "/users/42".
pub const currentPath = Navigation.currentPath;
/// The URL's query string with its leading "?", or `null`.
pub const queryString = Navigation.queryString;
/// The URL's query parameters, decoded, or `null`.
pub const queryParams = Navigation.queryParams;
/// The page's origin, e.g. "https://example.com".
pub const origin = Navigation.origin;
/// Scrolls the window to `x`, `y` pixels.
pub const scrollTo = Navigation.scrollTo;
pub const getStatus = lib.getStatus;
pub const cycle = lib.cycle;

// ── Elements ────────────────────────────────────────────────────────────────
// Containers: finish with `.children({ ... })`.

pub const Box = PureComponent.Box;
pub const Collapse = PureComponent.Collapse;
pub const Row = PureComponent.Row;
pub const Stack = PureComponent.Stack;
pub const Center = PureComponent.Center;
pub const Section = PureComponent.Section;
pub const Layer = PureComponent.Layer;
pub const List = PureComponent.List;
pub const ListItem = PureComponent.ListItem;
pub const Link = PureComponent.Link;
pub const RedirectLink = PureComponent.RedirectLink;
pub const Button = PureComponent.Button;
pub const Form = PureComponent.Form;
/// A `<button type="submit">` for a `Form`.
pub const SubmitButton = PureComponent.SubmitButton;
pub const FieldSet = PureComponent.FieldSet;
pub const Table = PureComponent.Table;
pub const TableHead = PureComponent.TableHead;
pub const TableHeader = PureComponent.TableHeader;
pub const TableBody = PureComponent.TableBody;
pub const TableRow = PureComponent.TableRow;
pub const TableCell = PureComponent.TableCell;
pub const Anchor = PureComponent.Anchor;

// Leaves: finish with `.end()`.

pub const Text = PureComponent.Text;
pub const TextFmt = PureComponent.TextFmt;
pub const Heading = PureComponent.Heading;
pub const Label = PureComponent.Label;
pub const Code = PureComponent.Code;
pub const Number = PureComponent.Number;
pub const Html = PureComponent.Html;
pub const Image = PureComponent.Image;
pub const Icon = PureComponent.Icon;
pub const Svg = PureComponent.Svg;
pub const Graphic = PureComponent.Graphic;
pub const Video = PureComponent.Video;
pub const Iframe = PureComponent.Iframe;
pub const Spacer = PureComponent.Spacer;
pub const Divider = PureComponent.Divider;
pub const TextField = text_field.TextFieldBuilder.TextField;
pub const TextArea = text_field.TextFieldBuilder.TextArea;
pub const Null = PureComponent.Null;

/// The type every element builder above returns (`Box()`, `Text(...)`, ...).
/// Name it to write helpers that take or return a builder.
pub const PureComponent = components.ComponentBuilder;
/// `Builder(state)` returns `PureComponent` for every state.
pub const Builder = components.Builder;
/// The builder `TextField(...)` and `TextArea()` return.
/// `TextFieldBuilder(state)` returns the same type for every state.
pub const TextFieldBuilder = text_field.Builder;

// ── Styling ─────────────────────────────────────────────────────────────────

pub const Style = types.Style;
/// Every style value type: `Color`, `Padding`, `Size`, `Layout`, ...
pub const Types = types;
pub const ThemeDefinition = Types.ThemeDefinition;
pub const setGlobalStyleVariables = lib.setGlobalStyleVariables;
pub const setFonts = lib.Fonts.setFonts;
pub const Font = lib.Fonts.Font;
/// Adds raw CSS to the page's stylesheet.
pub const injectCSS = @import("lib/CSSGenerator.zig").injectCSS;
pub const hexToRgba = lib.hexToRgba;
/// The icon set your app's `config` module declares.
pub const IconTokens = @import("config").IconTokens;
/// ARIA attributes for an element; pass to `.a11y(...)`.
pub const Accessibility = @import("lib/accessibility.zig").Accessibility;
/// Decorative lines along an element's sides, drawn with ::before/::after.
pub const Edges = @import("lib/Edges.zig").Edges;
/// Polygon shapes (triangle, hexagon, star, custom points) for elements.
pub const Polygons = @import("lib/Polygon.zig").Polygons;

// ── Animation ───────────────────────────────────────────────────────────────

/// Keyframe animations: build one with `Animation.init("name")` or a preset
/// such as `Animation.fadeIn("name")`, register it with `.build()`, and
/// attach it with an element's `.animation(...)`.
pub const Animation = @import("lib/Animation.zig");
/// CSS transitions between style states.
pub const Transition = @import("lib/transition.zig");

// ── Events and hooks ────────────────────────────────────────────────────────

/// The event passed to handlers: key and modifiers, input text or number,
/// pointer position, form data, `preventDefault`.
pub const Event = lib.Event;
/// Declarative lifecycle hooks: `Hooks(.{ .mounted = f, .destroy = g })({ … })`.
pub const Hooks = components.Hooks;
/// The callbacks `Hooks` accepts.
pub const HooksFuncs = lib.HooksFuncs;
pub const onMount = lib.onMount;
pub const onLayout = lib.onLayout;
pub const onCommit = lib.onCommit;
pub const onPopState = lib.onPopState;
pub const registerHook = lib.registerHook;
pub const addGlobalListener = lib.addGlobalListener;
pub const addGlobalListenerCtx = lib.addGlobalListenerCtx;
pub const removeGlobalListener = lib.removeGlobalListener;
/// A listener `Element.listen` added; `.remove()` detaches it.
pub const Listener = lib.Listener;
pub const timeout = lib.timeout;
pub const registerTimeout = lib.registerTimeout;
pub const scrollIntoView = Event.scrollIntoView;
/// Drag state for an element; attach it with the element's `.createDraggable(&d)`.
pub const Draggable = @import("lib/draggable.zig").Draggable;

// ── Reading and changing the DOM ────────────────────────────────────────────

pub const queryComponentIds = lib.queryComponentIds;
pub const queryByUUID = lib.queryByUUID;
pub const getComponentBounds = lib.getComponentBounds;
pub const getComponentOffsets = lib.getComponentOffsets;
/// A rendered element's box, in CSS pixels.
pub const Bounds = lib.Bounds;
pub const mutateById = lib.mutateById;
/// A handle to a rendered element, filled in by a builder's `.ref(&element)`.
pub const Element = @import("lib/element.zig").Element;

// ── Data ────────────────────────────────────────────────────────────────────

/// HTTP requests: `Vapor.fetch(url, .{})` starts one; `Vapor.Fetch` holds its
/// types (`Request`, `Result`, `Response`, `Options`, `State`).
pub const Fetch = @import("lib/fetch.zig");
pub const fetch = Fetch.fetch;
/// Saves a string, number, bool or enum in localStorage under `key`.
pub const store = lib.store;
/// Reads back what `store` saved: `load([]const u8, "key")`, `load(u32, "key")`.
pub const load = lib.getStore;
/// Clears everything `store` saved.
pub const clearPersistentStorage = lib.clearPersistentStorage;
/// Sets a cookie: `setCookie("name=value; Path=/; SameSite=Lax")`.
pub const setCookie = lib.setCookie;
/// The value of the cookie `name`, if set.
pub const getCookie = lib.getCookie;
/// Copies text to the system clipboard: `Clipboard.copy("...")`.
pub const Clipboard = lib.Clipboard;
/// Reads files the user picked in a file input.
pub const FileReader = @import("lib/File.zig").FileReader;
/// Calendar dates and times.
pub const DateTime = @import("lib/DateTime.zig");
/// Browser helpers: navigation, window, timestamps, cookies, URL parsing.
pub const Kit = @import("lib/kit/kit.zig");

// ── Memory ──────────────────────────────────────────────────────────────────
// `frame`: until two renders later, for values used while rendering.
// `view`: until the app leaves the page on screen. `persist`: until you free
// it. See `arena`.

/// Allocate for the current render.
pub const frame = lib.frame;
/// Allocate for the page on screen; freed when the app leaves it. See `arena`.
pub const view = lib.view;
/// Allocate for the life of the app.
pub const persist = lib.persist;
/// The allocator for a lifetime: `arena(.frame)`, `arena(.persist)`, ...
pub const arena = lib.arena;
/// The lifetimes `arena`, `array` and `dupe` accept.
pub const Arena = lib.Arena;
pub const array = lib.array;
/// `std.array_list.Managed`, the list type `array` returns.
pub const Array = lib.Array;
/// A growable array backed by one of the arenas.
pub const ArrayArena = @import("lib/array.zig").Array;
pub const dupe = lib.dupe;
pub const fmtln = lib.fmtln;
pub const fmtArena = lib.fmtArena;
pub const cloneFrame = lib.cloneFrame;
pub const pin = lib.pin;
pub const unpin = lib.unpin;
pub const compact = lib.compact;

// ── Logging ─────────────────────────────────────────────────────────────────
// Output goes to the browser console, and to stderr natively. Use `std.log`
// with `Vapor.lib.log` as the app's `logFn` (see `std_options` in the app
// template), or the helpers below. vapor reports its own problems (a failed
// allocation, an animation that was never registered, an `Element` used
// before `.ref()`) through `std.log` with scope `.vapor`, shown as
// `[vapor] ...`; ReleaseSmall and ReleaseFast builds leave those out.
// `Vapor.lib.build_options.enable_debug = false` silences the console.

pub const println = lib.println;
pub const print = lib.print;
pub const printErrSrc = lib.printlnSrcErr;
pub const alert = lib.alert;

// ── Platform ────────────────────────────────────────────────────────────────

pub const isMobile = utils.isMobile;
pub const isDesktop = utils.isDesktop;
/// Browser APIs beyond rendering (canvas, audio, geolocation, IndexedDB,
/// websockets, ...). Their JS loads on demand, only for apps that use them.
pub const Browser = @import("lib/browser.zig");
/// Every core binding to the JS runtime. Prefer the wrappers above.
pub const Wasm = lib.Wasm;

// ── Utilities ───────────────────────────────────────────────────────────────

/// Small helpers: hashing, casting, type introspection.
pub const utils = @import("lib/utils.zig");
pub const cast = utils.cast;
/// A fixed-buffer writer that truncates instead of overflowing.
pub const Writer = @import("lib/Writer.zig");

/// Gets the pointer of the parent Struct, given a pointer to one of its fields, the parent struct type, and the field name.
/// Example:
///   ```zig
///   const Parent = struct {
///      name: []const u8,
///      child: i32,
///   };
///
///   var parent = Parent{
///       .name = "example",
///       .child = 42,
///   };
///
///   fn logNameViaChild(x: *i32) void {
///       const parent_ptr = parentPtr(Parent, "child", x);
///       std.log.info("Parent name: {s}\n", .{parent_ptr.name});
///   }
///
///   logNameViaChild(&parent.child);
///```
pub fn parentPtr(comptime Parent: type, comptime field_name: []const u8, field_ptr: anytype) *Parent {
    return @alignCast(@fieldParentPtr(field_name, field_ptr));
}

// ── Internals ───────────────────────────────────────────────────────────────
// The node lifecycle the element builders drive, and the JS ABI. Public for
// custom elements and tooling; may change between minor versions.

pub const LifeCycle = lib.LifeCycle;
pub const ElementType = lib.ElementType;
pub const ElementDecl = lib.ElementDecl;
pub const StateType = lib.StateType;
/// Functions the JS runtime calls to walk the render tree.
pub const Bridge = @import("lib/bridge.zig");

/// Testing an app without a browser: `Vapor.testing.App` renders its pages
/// natively, reads what they show and fires events at them. Native only.
pub const testing = if (lib.isWasi) struct {} else @import("lib/testing.zig");

/// Internal modules, exposed to vapor's own test suite only.
pub const Testing = if (builtin.is_test) struct {
    pub const Reconciler = @import("lib/reconciler.zig");
    pub const UIContext = @import("lib/UITree.zig");
    pub const FrameAllocator = @import("lib/FrameAllocator.zig");
    pub const HtmlGenerator = @import("lib/html_generator.zig");
    pub const StyleCompiler = @import("lib/style_compiler.zig");
    pub const ConfigureVisual = @import("lib/configure/visual.zig");
    pub const Packer = @import("lib/packer.zig");
    pub const Accessibility = @import("lib/accessibility.zig");
    pub const Components = @import("lib/components.zig");
    pub const KeyGenerator = @import("lib/key.zig").KeyGenerator;
} else struct {};

// A test binary only collects test blocks from its own root module, so the
// ones inside src/lib run from the `vapor-lib-tests` step, which is rooted
// here. Each file with tests has to be referenced from this block.
test {
    _ = lib; // lib/vapor.zig
    _ = Animation;
    _ = types.NewShadow;
    _ = @import("lib/Router.zig");
    _ = @import("lib/class_cache.zig");
    _ = @import("lib/node_table.zig");
    _ = @import("lib/key.zig");
    _ = @import("lib/style_memo.zig");
    _ = @import("lib/ChunkArena.zig");
    _ = Fetch;
    _ = @import("lib/storage.zig");
    _ = @import("lib/element.zig");
    _ = @import("lib/utils.zig");
    _ = @import("lib/components.zig");
    _ = @import("lib/text_field.zig");
    _ = @import("lib/navigation.zig");
    _ = lib.Fonts;
}
