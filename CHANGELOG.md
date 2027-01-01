# Changelog

All notable changes to this project are documented here. This project follows
[Semantic Versioning](https://semver.org/): breaking changes bump the major
version and are listed with a migration note.

## [Unreleased]

## [4.7.1] — 2027-01-01

### Fixed

- In prerendered pages, a `Form`, `FieldSet`, `SubmitButton`, table, `Video` and
  some others were left out, with only their children written. The app then made
  them anew below those, so a form was on the page twice. A prerendered form does
  nothing when it is submitted before the app has loaded.

## [4.7.0] — 2027-01-01

### Changed

- Calls chained on an element now override its `.style(...)` for everything, as
  documented. `.padding`, `.margin`, `.spacing`, `.width`, `.pos`, `.transition`,
  `.scroll`, `.fontFamily` and a few others used to lose to the style, and with a
  `.visual` in the style `.fontStyle`, `.textDecoration`, `.shadow`, `.outline`,
  `.transform`, `.blur` and `.animation` did nothing. A call that sets one part
  (`.pl`, `.width`, `.zIndex`, `.radius`, `.duration`) keeps the rest of the style's
  value. If an element has both and looked right, check it: the chained call now
  takes effect.

### Fixed

- `.hover` and `.focusVisible` on a `Text` whose `.style` also has an `.interactive`
  were ignored.
- In a Mac window, `Vapor.setFonts` used one weight for all of a family whose files
  each name a family of their own ("Barlow Light", "Barlow Medium"), as the files of
  Google Fonts do.

## [4.6.0] — 2026-12-31

### Changed

- On an element with a `.class`, your class's own rules now override vapor's
  defaults: `display: flex` on a box, no padding or margin, and a button without
  background or border. Generated rules used to win over them, so a class could
  not give a box padding. What the element sets itself (`.padding(...)`) still wins
  over the class. If a class has rules that had no effect until now, they take
  effect.

### Fixed

- `Vapor.arena(.frame)` and `Vapor.frame` work in the app's `init`, before its first
  `Vapor.Page`. An app that parsed what it had saved there crashed for everyone who
  came back ("No route set").

## [4.5.1] — 2026-12-31

### Changed

- Rendering is faster again. On the board of 2,000 rows (20,000 elements):
  - Moving or deleting a row takes 15-17 ms instead of 21-22 when the page is
    styled with vapor's own styles, and 12-13 instead of 15-16 with a stylesheet.
    A style is worked out once a render, however many elements have it.
  - Adding 1,000 rows takes 59-66 ms instead of 66-82. The runtime reads elements
    straight from memory, without a call into wasm for each part of them.
- A large page needs less memory: 53 MB instead of 104 for 4,000 rows. Memory for
  a render is taken in pieces that are kept, not in one block that is replaced by
  one twice its size.

## [4.5.0] — 2026-12-31

### Changed

- Rendering is several times faster on large pages. On a board of 2,000 rows
  (20,000 elements), moving or deleting one takes about 15 ms instead of 90, and
  adding 1,000 rows 66-70 ms instead of 117-139:
  - Setting something on an element no longer copies all of its styles, about
    8 KB each time.
  - Elements that set no style share one, worked out once a render.
  - The runtime passes over the parts of the page a render left alone, and builds
    new parts before putting them in the page.
- A click, a typed character or a form's submit is shown as soon as its handlers
  are done, instead of in the next frame.
- Generated ids look different (`Text_4fGk2Lm9x_Q-gk`), and say the element's key.

### Fixed

- Two elements whose ids had the same 32-bit hash were taken for one, so one of
  them was missing from the page, or a button ran the other's callback. A page of
  a few thousand rows could have such a pair. Elements now have 64-bit keys.
- An element that came back while its exit animation ran lost its callbacks when
  the animation ended.
- An element with its own label and an `.attribute` lost the label.
- Swapping the values of two `.attribute`s did not update the element.
- Setting focus, a style or a dialog from a callback could reach another element
  if two renders ran before the next frame.

## [4.4.0] — 2026-12-31

### Added

- `-Dmac-sign=<certificate>`, in the build of every app with `addMacApp`: signs
  the release `.app` with a "Developer ID Application" certificate, the way Apple
  asks for before it approves an app for other Macs.

## [4.3.3] — 2026-12-30

### Fixed

- `.onResize` was never called in a Mac window. It is now, as in a browser: when
  the element is new on the page and when its size changes.
- In a Mac window, a box could not be scrolled to what is in it with
  `.pos(.absolute)`.

## [4.3.2] — 2026-12-29

### Fixed

- In a Mac window, texts in some fonts were larger than in a browser, which goes
  by how high their small letters are drawn, not by what the font says; and
  `monospace` is now Menlo there too.
- In a Mac window, sizes are as exact as a browser's: texts are no longer rounded
  up to whole points, which moved what follows them by a point or two a line, and
  boxes are placed on the screen's pixels, so their edges stay sharp.
- In a Mac window, only texts, headings and text areas get the page's line height
  of 1.5. Icons, labels, code and fields take their font's, as on the web.
- In a Mac window, a scrolling box counts what sticks out of its children, texts
  too, so its end can be reached, and the lines of a wrapping box share the height
  it has left.
- In a Mac window, the lines of a text that did not fit in its box were not drawn.
- In a Mac window, icons are drawn as thin as on the web, placeholders in the same
  grey, and a field without a width is as wide as 20 letters of its font.
- In a Mac window, what is in a button without a `.layout` was as narrow as its
  content, in the middle. A box in it now fills the button, as on the web.
- In a Mac window, the texts of an SVG follow `fill-opacity` in a style rule and
  `dominant-baseline`, so a chart's labels are beside their lines.

## [4.3.1] — 2026-12-29

### Fixed

- In a Mac window, the wheel over a scrolling box that had nothing to scroll, or
  was at its end, moved nothing. The box around it now goes on, as in a browser.

## [4.3.0] — 2026-12-29

### Added

- Transitions and animations in a Mac window: `.transition`, `.duration`,
  `.animation`, `.animationEnter` and `.animationExit`. With Reduce motion on in
  System Settings, only colours and opacity change over time.
- `Vapor.Anchor` in a Mac window: placed beside its `.anchorSource`, on the
  other side when there is no room.
- `.transform(.rotate(..))` in a Mac window, and in its animations.

### Fixed

- A transition's `delay` was ignored on the web.
- In a Mac window, a floating box was no wider than its parent, which cut menus
  wider than what opens them.

## [4.2.0] — 2026-12-29

### Added

- `addMacApp`'s `bundle` takes `helpers`: programs the app starts itself, which go
  to its `Contents/Helpers`, signed.

### Fixed

- In a Mac window, `Vapor.redirect` to a path of the app did nothing. It now
  starts the app over at that page, as a page load does in a browser.

## [4.1.0] — 2026-12-29

### Added

- `addMacApp` takes `bundle`, and a release build then also makes an app to open
  from Finder, `zig-out/macos/<title>.app`, with a name, version and icon. The
  icon is a PNG of 1024 pixels, or an .icns file.

## [4.0.0] — 2026-12-28

### Breaking

- Needs Zig 0.17.0. In an app's build.zig:

  | Before | After |
  | --- | --- |
  | `.optimize = .Debug`, `.ReleaseSmall`, … | `.debug`, `.small`, `.safe`, `.fast` |
  | `if (b.args) \|args\| run.addArgs(args);` | `run.addPassthruArgs();` |
  | `b.addModule("config", …)` in the static generator too | `b.createModule(…)`: a name can be added once |

  In its code, `x ** n` is gone (`@splat`), and `@typeInfo(T).@"struct".fields`
  is `field_names` and `field_types`. `zig fmt` renames `@intFromEnum`.
- The style fields `letter_spacing` and `line_height` are `f32`, and
  `direction` is optional: null leaves it to the element.

### Added

- `addDevOption` in build.zig gives an app `-Ddev`, which makes the wasm with
  Zig's own backend instead of LLVM. With `-fincremental --watch` only what
  changed is rebuilt. See "Quick rebuilds" in the README.
- Apps can run in a Mac window without a browser (experimental): the module
  `vapor-macos` shows the same pages with AppKit views, laid out by a flexbox
  engine in Zig. `addMacApp` in vapor's build.zig adds `zig build macos` to
  an app. See "Running in a Mac window" in the README for what it covers.
- In that window, `fetch`, `timeout`, `loopInterval`, `store` and `load`, the
  clipboard, icons, responsive styles, `onMount` and `onDestroy` work as in
  the browser. `addMacApp` takes `fonts`, `icon_css`, `base_url`, and in
  `imports` the packages, files and modules the app uses.
- `.textTransform`, `.letterSpacing`, `.lineHeight` and `.overflowWrap`, for
  what needed `.inlineStyle`, which has no effect in a Mac window.
- `.maxLines(3)` cuts a text off with "…" after three lines (CSS
  `-webkit-line-clamp`), in the browser and in a Mac window.
- In that window, `Svg` and `Graphic` are drawn, with the page's `fill`,
  `stroke`, `currentColor` and theme variables. `addMacApp` takes `files`, what
  `Graphic` loads from the site in a browser. `.transform` and
  `.hover(.{ .transform = ... })` move and scale.
- In that window, `TextArea`, with `.caret`, `rows`, `cols`, `readonly` and
  `disabled`, undo, and key events the app can `preventDefault`. An `Element`
  measures, scrolls, focuses, moves the cursor and sets sizes there.
- In that window, requests carry the `Origin` a browser would send from a page
  at `base_url`, and a size that is NaN or infinite is ignored, as in CSS.
  `.zIndex` lifts a menu over what comes after its parent too.
- In that window, `.shadow`, `.layer` (dots, grids, lines and gradients) and
  dashed borders are drawn, `.layout` places an icon in its box, and texts have
  the size the page template's `font-size-adjust` gives them.
- In that window, a text gets the font a browser would pick for its weight,
  variable fonts included, and `addMacApp` takes `font_family`, the body's.
  A family that is not there is logged once.
- In that window, `.pointermove` and `.mousemove` reach their element, and
  `Element.translate3d` and `mutateStyleString` with `opacity` and
  `visibility` change it without a render, as a tooltip that follows the mouse
  does. An `Svg` with only a `viewBox` fills its parent, and its texts have the
  page's font.
- `Vapor.setFonts` lists the app's fonts, the body's and the icons', once for the
  site and the Mac window: no `@font-face`, Google Fonts or icon stylesheet in
  template.html. An `IconTokens` with a field `letter` names an icon by its
  letter in the icon font. `files` of `addMacApp` takes folders.
- In that window, the element under the mouse is looked up at each move, as in a
  browser. One left quickly could stay hovered, and one under another was
  hovered too.
- Sizes for rows and columns that needed `.inlineStyle` too:
  `.width(.growFrom(240))` (CSS `flex: 1 1 240px`), `.growShare(2, 220)`
  (`flex: 2 1 220px`) and `.growFromContent` (`flex: 1 1 auto`), with
  `min-width: 0` as `.grow` has; and `.shrink(false)` (`flex-shrink: 0`).

### Fixed

- A `Section` given `.direction = .row` in its `.style` was laid out as a column
  since 3.12.5, so the fields of vaporize's forms were stacked, 150px apart.
- A number field bound to 0 was shown empty, and a least or greatest value of 0
  was ignored: the JS runtime took an optional holding 0 for none.
- The style fields `letter_spacing` and `line_height` were never written, so
  setting them did nothing. They now take fractions of a pixel, and
  `letter_spacing` negative values.
- `.minWidth(.px(0))` and `.minHeight(.px(0))` came with `flex-shrink: 0`,
  which undid them: they are there to let an element shrink.
- `.whiteSpace` was lost on an element that also had a `.style` with visual
  styles.
- Outside the browser, an event's text was cut to 256 bytes, and
  `milliTimestamp`, so `throttle`, counted only the time the thread worked.
- The class name of an element with a `.transform` was made from a byte that
  was never set, so it could differ between builds.
- `.caret` without a colour dropped the element's `.whiteSpace`, `.resize` and
  shadows.
- Outside the browser, reading a second thing from an event, such as
  `evt.shiftKey()`, changed the text `evt.key()` had returned.
- A second `setGlobalStyleVariables` reported its default theme as a
  duplicate and wrote no variables.

## [3.12.7] — 2026-12-15

### Fixed

- An element the next page reused could keep an empty `style=""` where it
  should have no style attribute, so the browser test for 3.12.2's fix
  failed on CI and most local runs. Chrome writes back a style attribute
  changed through `element.style` lazily: after the transition held over
  a navigation was cleared, removing the attribute left `""` once that
  write caught up, unless something had read the attribute in between.
  The runtime now reads it before removing it.

## [3.12.6] — 2026-12-15

### Fixed

- `.minWidth`, `.maxWidth`, `.minHeight` and `.maxHeight` took the place
  of the width or height instead of bounding it, so of
  `.width(.percent(100)).maxWidth(.px(1200))` only the call made last
  counted: a column meant to fill a phone shrank to its content, and
  ryven's overview cards lost their `width: 100%`. A bound is now kept
  beside the size (`Size.min_width` and the like) and written as its own
  `min-`/`max-` property; `.size(...)` keeps a bound set before it. A
  bound with no width or height beside it still keeps the element from
  shrinking, as before.

## [3.12.5] — 2026-12-15

### Fixed

- A `Section()` was a block until it had a `.layout`, so its `.spacing`,
  `.direction` and alignment did nothing: ryven's router panels set
  `.direction(.column).spacing(16)` and got no gap. A `Section` is now
  laid out like a `Stack`: flex, a column unless given a direction.

## [3.12.4] — 2026-12-15

### Fixed

- `.class("x")` named the element's whole style instead of adding a class:
  vapor wrote the style under `.x`, and the runtime rewrote that rule
  whenever another element with the class rendered, so every element
  given `x` took one element's style. Three bars with one class and three
  widths showed one width. The class is now added before the generated
  ones, and vapor writes no rule for it. A class string with spaces adds
  each class.
- `.inheritHover` relied on that named rule. Its rule now selects the
  parent and the child by their whole class lists, so it works with or
  without a `.class`.

## [3.12.3] — 2026-11-17

### Fixed

- Measuring an element that was no longer on the page threw: the runtime
  read `scrollHeight` (any `getAttributeNumber`) of a missing element
  unchecked. A layout callback a render had outrun hit it: an editor that
  fits its height to its text after a keystroke, when a tab switch within
  two frames removed it. It answers 0 now. So do reading an input's value
  (an empty string), setting it, and `getClientPos`, for an element gone.

## [3.12.2] — 2026-11-16

### Fixed

- An element the next page reused kept the last page's `.inlineStyle`
  when its new node had none: the runtime wrote an inline style but never
  removed one, and did not look at it at all when the element's classes
  were unchanged. A page whose root set `flex: 1 1 420px` inline left it
  on the next page's root. The inline style is now synced on every
  render: written when it changes, removed when the node has none. A
  style the runtime set itself on an element vapor gave none is left
  alone.

## [3.12.1] — 2026-11-12

### Fixed

- Leaving a page did not run the destroy hooks (`.onDestroy`, `Hooks`'
  `.destroy`) of the elements the next page reused. Two pages' roots
  without an `.id` are the same element to the diff, so it is updated, not
  removed, and only removed elements ran their hooks: a page that stopped
  a timer in its root's `.onDestroy` kept it running after it was left.
  Every destroy hook the page registered now runs when another page is
  shown, once each; a layout's do not, and neither do the page's when only
  a route parameter changes, as that is the same page.

## [3.12.0] — 2026-11-10

### Removed

- `VaporConfig.mode = .immediate`. It was meant to render every frame, but
  no 3.x runtime ran that loop: an app in it reconciled only when it called
  `Vapor.cycle()`. Use the default, `.atomic`. `zig build migrate` rewrites
  `.mode = .immediate` to `.mode = .atomic`. It never did what it named, so
  this is not counted a breaking change.

## [3.11.0] — 2026-11-10

### Added

- `TextField(...).attribute(name, value)`, as on the element builders: for
  `inputmode`, `autocomplete`, `enterkeyhint` and the like, in the page and
  in a prerendered page.

## [3.10.0] — 2026-11-10

### Added

- `.focusVisible(visual)`: a style for while the element has keyboard
  focus, written as CSS `:focus-visible`. Tabbing to a button shows it; a
  mouse click on one does not. A text field shows it however it gets
  focus. On every element builder and `TextField`.
- `.focusRing(color)`, short for `.focusVisible(.ring(color))`, and
  `Visual.ring(color)`: a 2px solid outline, 2px out from the element.
- `Visual.outline_width` and `Visual.outline_offset`, in pixels.

### Fixed

- A `.hover(...)` on the builder was dropped when `.style(&s)` gave an
  interactive style with no hover.

## [3.9.2] — 2026-11-06

### Fixed

- A link to another page opened it where the last one was scrolled to. It
  now opens at the top, as a page load does; a link to a `#hash` still
  goes to its element.
- The back button added a history entry for the page it went back to, so
  Forward did nothing. Going back, and rerendering on a screen-size
  change, no longer push an entry.
- `currentPath()` kept a trailing slash: on a server that redirects
  `/docs/intro` to `/docs/intro/`, it matched no route path, so a menu
  that marks the current page marked nothing. It now drops it.
  `getWindowPath()` still gives the URL's path as it is.
- A `Link`'s `aria_label` was removed the first time the link was updated,
  such as a link reused by the next page: the accessibility attributes,
  written on every update, took it out. It is now written again.

## [3.9.1] — 2026-11-05

### Fixed

- An element followed by a `Vapor.Null()` placeholder was put after all
  its siblings: it was placed before the next sibling's element, and a
  placeholder has none. It now goes before the next sibling that has one.
  A menu or drawer that rendered `Null()` while shut moved the elements
  before it to the end of their parent.
- An `Anchor` with no room on its side, such as a dropdown near the bottom
  of the window, was slid back into view over the element it hangs from.
  It now flips to the other side.

## [3.9.0] — 2026-11-05

### Removed

- `.interaction(...)` on elements and text fields. Its hover styles are
  what `.hover(...)`, `.hoverScale()`, `.hoverBackground(...)` and
  `.hoverText(...)` set; its focus styles never reached the page.
- `Interactive.focus` and `Interactive.focus_within`, which wrote no CSS:
  the runtime only ever asked for the hover styles. A `Style` with
  `.interactive = .{ .hover = ... }` works as before.

## [3.8.0] — 2026-11-02

### Added

- `Vapor.Collapse(open)`: a box that animates open to its content's height,
  whatever it is, and shut to nothing, without moving its content. Shut, its
  content leaves the tab order and screen readers. Builder calls style the
  content, so padding folds away too.

### Fixed

- `.attribute(name, value)` set nothing: it scheduled a DOM call by an
  internal id the element didn't have. Attributes are now kept on the element
  and written with its ARIA attributes: in prerendered pages, on creation,
  and on every update, where one a render leaves out is removed. It returns
  the builder, like the other calls, so several chain. Event handlers (`on*`)
  and `id`, `class`, `style`, `href` and `src` are refused.
- Prerendered pages carry every ARIA attribute, not only `aria-label`; roles
  and states used to arrive only once the app started.
- ARIA values with quotes or `<` (`aria-label`, `aria-valuetext`, the id
  references) are escaped; a quote in one cut it short.

## [3.7.1] — 2026-10-27

### Fixed

- Editors (ZLS) completed no arguments of the builder's methods since 3.0
  (`.width(.`, `.pos(.{ .`, `.layout(.`, `.transition(.{ .timing = .`): the
  methods were aliases of functions in `builder/` and `text_field/`, which
  ZLS does not treat as methods. Each is now an inline method on
  `ComponentBuilder` / `TextFieldBuilder` that calls its body there, with
  its documentation; the compiled app is unchanged. A test checks every
  body has its method.

## [3.7.0] — 2026-10-27

### Added

- Transition groups: `.look` (what `.duration(ms)` animates), `.layout`
  (width and height and their limits, padding, margin, gap, border width,
  top/right/bottom/left) and `.all`. Combine them with single properties:
  `&.{ .look, .width }`.
- Transition properties named after their CSS property in snake_case,
  among them `.border_radius`, `.box_shadow`, `.outline_width`, `.translate`,
  `.rotate`, `.filter`, `.clip_path`, `.margin`, `.gap`, `.min_width`,
  `.font_size`, `.stroke_dashoffset` and `.r`.
- `TransitionProperty.names()`, the CSS properties one animates.

### Changed

- A property listed twice, directly or through a group, is written once.

### Deprecated

- `.none` (use `.look`), `.linear` (use `.all`), `.x_position` and
  `.y_position` (use `.translate`), `.rotation` (use `.rotate`), and
  `TransitionProperty.css()` (use `names()`). They work as before.

## [3.6.1] — 2026-10-27

### Fixed

- `.duration(ms)` stopped animating rounded corners in 3.6.0: `border-radius`
  (and `outline-width`, `outline-offset`) are back among what it animates.
  They change how an element looks, not its size.

## [3.6.0] — 2026-10-27

### Changed

- `.duration(ms)`, and a `.transition(...)` that names no property, now
  animate how an element looks (colours, opacity, shadow, transform,
  filters) instead of every property. Size, position and spacing no longer
  animate by default: they did whenever an element was reused for other
  content (switching tabs animated the old tab's sizes into the new one's)
  or the window crossed a breakpoint. To keep the old behaviour, name the
  properties, or use `.transition(.{ .properties = &.{.all}, .duration = ms })`.
  See "Transitions" in the README.

### Added

- `TransitionProperty.all`, to animate every property.
- README: give each branch that renders different content in one place
  (a tab's panel) an `.id()`, so its content is built rather than restyled.

### Fixed

- A transition naming `.background_color`, `.border_color`, `.rotation` or
  the position properties wrote an invalid CSS name, and the browser
  dropped the whole transition.
- `onLayout` callbacks were lost when a mount hook asked for another render
  that changed nothing (as a chart does when it measures the size it already
  had): they waited for that render, which never ran them. Keyboard focus
  that tabs move with `onLayout` stayed behind.

## [3.5.2] — 2026-10-27

### Fixed

- Screen-size styles (`.responsive`, `.hideOn`, `.showOn`) did not apply to
  an element that first appeared after a render, such as a tab's content
  opened by a click, when its base classes were new to the page: their
  rules were added after its @media rules and won. @media rules now live in
  a stylesheet of their own after the others.
- Such elements also lost their screen-size `padding` and `margin`: the
  runtime's copy of the responsive CSS did not write them.

## [3.5.1] — 2026-10-27

### Fixed

- An `Svg` whose markup changed was redrawn inside the old `<svg>`, which
  kept the old `viewBox` and scaled the new drawing to fit it. Charts that
  measure their box and redraw (opaque's Chart) were drawn too small. The
  element now takes the new markup's attributes and children in place.

## [3.5.0] — 2026-10-26

Pages that work on phones: show and hide by screen size, and responsive
styles that do what they say.

### Added

- `.hideOn(platform)` and `.showOn(platform)` hide or show an element by
  screen size, in CSS, so prerendered pages are right on phones too. See
  "Screen sizes" in the README.

### Fixed

- `.responsive(.tablet, ...)` did nothing: tablet overrides were never
  packed. They now apply from 768px.
- A responsive style could hide an element but not show it again; any
  explicit `flex_type` now applies on its screen size.
- Any responsive override on a Stack also wrote `display: flex;
  flex-direction: row`, so on that screen size the column became a row
  (a phone override of a column's width laid its sections side by side).
  An override now writes only what it sets, keeping the element's
  direction, and `.direction` alone takes effect.
- Responsive `padding` and `margin` were accepted and ignored. They now
  apply, each only when the screen size sets it.
- `.maxWidth(.percent(n))` and `.maxHeight(.percent(n))` wrote nothing. They
  now write `max-width`/`max-height`. Note that `width`, `minWidth` and
  `maxWidth` share one slot (the last call wins); for a fixed width that
  never overflows use `.inlineStyle("max-width: 100%", .{})`.
- `.onResize` kept observing elements after they left the page, and wasm
  logged "Resize Ctx Callback Not found" for them (e.g. after crossing the
  768px breakpoint). The runtime now stops observing them.
- `.onResize` on a prerendered page never fired: it observed the prerendered
  element, which the app replaces when it takes the page over. Elements are
  now observed once the render is on the page, and only once each.
- `.onResize` recorded its element again on every render, in memory that is
  never freed.
- The shared observer behind `.onResize` was declared `undefined` instead of
  `null`, so depending on the build it could count as already created and
  never be made: no resize callback fired and the runtime warned
  "ResizeObserver ... not found" (seen in ReleaseSmall builds).

## [3.4.1] — 2026-10-26

### Fixed

- The package left out tools/release.zig, so `addRelease` failed in apps
  that fetch vapor ("tools/release.zig file_hash FileNotFound"). It is now
  part of the package.

## [3.4.0] — 2026-10-26

A release build for deploying, with files named by their contents; and
prerendered pages come up with everything the runtime gives an element.

### Added

- `addRelease` in vapor's build.zig builds the site to deploy into
  `release/` (see "Releasing" in the README). The wasm, the runtime and the
  generated CSS get names that hash their contents under `release/_vapor/`,
  so a host can cache them forever and a new build is never mixed with a
  visitor's cached files. The release is client-rendered unless the app
  passes its generator, and `release/` is emptied first. The work is done by
  tools/release.zig.
- The runtime loads the wasm from `<html data-vapor-wasm>` and the browser
  bindings from `<html data-vapor-browser>` when the page sets them, which a
  release does. Without them it uses `/zig-out/bin/vapor.wasm` and
  `browser.min.js` beside the bundle, as before.

### Fixed

- When the runtime took over a prerendered page it only updated each
  element's styles and text, so what it sets when it creates an element was
  missing: a password field had no `type="password"` and showed what was
  typed, link and button labels and other accessibility attributes were
  absent, and buttons were `type="submit"`. A prerendered element is now
  built as it would be without prerendering and takes the prerendered one's
  place before the next paint, keeping its children, any text typed into
  it and focus.

## [3.3.0] — 2026-10-26

Unknown paths show a not-found page instead of an empty one.

### Added

- A path no page matches now renders a built-in not-found page — "Page not
  found", the path, and Go back and Home — instead of an empty page. It
  renders inside the app's layouts and takes their text colour. An app's
  `/error` page still replaces it. Its elements have ids
  (`vapor-not-found`, `-back`, `-home`, ...) for tests.

### Changed

- An unmatched path logs a warning ("No page matches ...") instead of two
  errors; a missing `/error` page is logged as info, since the built-in page
  covers it.

## [3.2.2] — 2026-10-23

The static generator compiles apps that use animation frames or text-field
editing.

### Fixed

- `runOnAnimationFrame` keyed the callback registry with a `usize` pointer,
  which does not fit the registry's `u32` key on a 64-bit host, so the
  native static generator failed to compile any app that used it. The key
  is now the pointer truncated to `u32` (unchanged on wasm32).
- `Element.cursorPosition` and `Element.replaceRange` called the browser
  without checking for wasm, so the generator failed to link
  (`undefined symbol: _getAttributeWasmNumber`, `_replaceRangeWasm`). They
  now return early outside the browser, like the other `Element` reads.

## [3.2.1] — 2026-10-23

Static pages build on x86_64 Linux again.

### Fixed

- Prerendering a page with an element that had a hover style but no hover
  position read the position from memory nothing had set. On x86_64 Linux
  that crashed the static build (an index out of bounds in `values.zig`);
  elsewhere it could write a wrong `position` into the hover CSS. The
  static generator now checks `has_hover` and `has_hover_position`, as the
  browser does.
- An element's interactive styles (`PackedInteractive`) and transform
  started `undefined`, and their bytes are hashed into the CSS class name,
  so two equal elements could get different classes. They start empty.
- `ref()`'s doc now says an element bound to it must start as `.{}`; an
  `undefined` one renders garbage styles.

## [3.2.0] — 2026-10-22

Crash reports: an app can have its panics and traps posted to its own
backend, and what Zig prints reaches the console.

### Added

- `Vapor.reportErrors(.{ .url, .release, .environment })`: when the app
  panics or traps, the runtime posts a crash report to `url` as JSON, in the
  shape [reverb-errors](https://github.com/senet-toolbox/reverb-errors)
  records: the error and its stack, a panic's message, the element whose
  callback crashed, the route and URL, the last 20 clicks, inputs and key
  presses (types and element ids only), and a session id per page load.
  The JS runtime builds and sends it, never the wasm that crashed; each
  crash is sent once, and a page sends at most 10. The body is
  `text/plain`, so a backend on another origin needs no preflight. Off
  until called.

### Fixed

- What Zig wrote to stdout and stderr was dropped, a panic's message
  included: the WASI `fd_write` shim wrote nothing (and reported nothing
  written). It now logs it to the console.
- A panic's crash site, in the stack the runtime parses, was Zig 0.16's
  `process.abort` rather than the function that panicked.

### Removed

- The `recordState` wasm export, which did nothing. Crash reports replace
  it.

## [3.1.3] — 2026-10-21

KeyStone sign-in can no longer be forged from another site, and
`TextField(.float).bind` works.

### Fixed

- KeyStone's OAuth `state` and `nonce` are 128 random bits
  (`crypto.getRandomValues`); they were the provider's name and the time,
  which anyone could guess. A callback is now exchanged only when this
  browser holds a pending sign-in with that `state`. With none stored, the
  code used to be sent to the backend, so another site could sign the
  browser into an account of its choosing.
- `TextField(.float).bind(&value)` did not compile: the field parsed what
  was typed as an integer. It now reads a float, and shows the bound value
  when it renders, as `.int` fields already did.

## [3.1.2] — 2026-10-20

Playground frames run on vapor's own runtime.

### Added

- `<html data-vapor-boot="playground">`: a page that runs the wasm its
  parent window posts instead of fetching `/zig-out/bin/vapor.wasm`. It is
  the frame side of `Vapor.Wasm.runPlaygroundWasm`, which until now had no
  3.x counterpart, so a playground needed a forked runtime. The build is
  rendered at `/`, and the frame reports `playground-loaded` or
  `playground-error` to its parent.

## [3.1.1] — 2026-10-19

Fixes found while moving ryven and assembler-chat to 3.x. One visible
change: a `.transition(...)` that never ran now animates when state changes
an element's style, as declared.

### Fixed

- A `Vapor.timeout` that fired was never freed in the browser. 3.1.0 fixed
  this in an export the runtime never called, so only the unit tests saw
  the fix; the runtime now runs fired timeouts through `timeoutCtxFired`.
- Arming a timeout name that is still pending printed "Interval … already
  exists, replacing it". Replacing it is the documented behaviour, so it no
  longer warns.
- `zig build migrate` renamed an app's own `menu.hide()` to `.hidden()`; it
  now renames only the builder's `.hide(bool)`.
- `.transition(...)` never ran when a render changed an element's style
  (a sidebar widening on hover jumped to its new width): the runtime turned
  transitions off for every restyle. It now does so only on a render that
  changes the route, where ids, being positional, let the new page reuse
  the old page's elements. Restyles also no longer force a layout each.
- `.morph(true)` did nothing: the builders' configure paths never copied it
  onto the node, so a morphing element jumped like any other. It now
  animates its style changes, across pages too.

### Added

- `zig build migrate` rewrites 2.x `Vapor.print("...", args)` to
  `Vapor.print(.info, "...", args)`.

## [3.1.0] — 2026-10-16

New API (`Shadow.dropShadow`) and two behaviour changes, plus fixes found by
the interaction tests of the opaque-ui showcase. Run `zig build migrate`
over an app to find the shadow calls to check.

### Added

- `Shadow.dropShadow(x, y, blur, spread, color)`: a drop shadow with offset,
  blur and spread, usable as a decl literal (`.shadow(.dropShadow(...))`).

### Changed

- `Shadow.insetGlow` and `Shadow.insetSpread` draw inside the element, as
  their names say; they drew drop shadows. For the old look use
  `.dropShadow(x, y, blur, spread, color)` (`insetGlow(x, y, size, c)` was
  `.dropShadow(x, y, size, size / 2, c)`). `zig build migrate` points at
  every call.
- `Element.focus()` focuses any element (a button, a link, anything with a
  tab index), not only text fields.

### Fixed

- `.createDraggable(&d)` wrote through `d.element`, which nothing had set
  for a Draggable made with `.{}`: wasm memory at address 0 was overwritten,
  or, with junk left in the field, the page crashed with "memory access out
  of bounds". A Draggable now carries the element `.createDraggable` points
  it at.
- Timeouts leaked their closures: one that fired, was cancelled with
  `cancelTimeout`, or was replaced by another under the same name stayed
  allocated. A timeout that scheduled itself again under its own name also
  lost the new one. All three free it now, and re-arming works.
- An accessibility attribute that a later render left out (`aria-disabled`
  once it was false, `aria-expanded`, a role) stayed on the element: the
  runtime only ever set attributes. It now removes the ones that went away,
  on prerendered pages too.
- A `.onEvent(.keydown, ...)` (or `.keyup`) handler on an element other than
  a button, text field or form ran twice per key press: once from the
  element's own listener and again from the runtime's delegated one.
- An element that lost its `onMount` hook between renders (the same spot on
  the next page, say) made the runtime look up hook 0 and report "Hooks
  Callback not found 0".
- Every interval printed a leftover debug warning to the console.
- `zig build migrate` rewrites `Vapor.CtxButton` to `Vapor.Button` and
  `.newShadow(` to `.shadow(`, which took them over in 2.x.

## [3.0.1] — 2026-10-13

### Fixed

- An event on load could crash with "memory access out of bounds" in
  `dispatchNodeEvent`. Every render builds its nodes in a fresh frame arena,
  but the runtime only refreshed its element-to-node pointers on renders that
  changed the DOM; after two renders that changed nothing (a fetch
  completing, say), a `mouseover` or other event handed wasm a node from a
  freed arena. The runtime now repoints them on every render.
- `zig build migrate` no longer flags `Position.tl/tr/bl/br(a, b, kind)` as
  removed side constructors.

## [3.0.0] — 2026-10-13

A major version: the names deprecated during the API cleanup are removed,
along with APIs that did nothing. Run `zig build migrate -- <app src>` from
this checkout to rewrite an app (see "Renamed" and the README's Upgrading
section); the compiler points at anything it leaves.

### Breaking

- The print helpers that printed nothing are removed: `printErr`,
  `printlnErr`, `printlnSrc`, `printWarn`, `printInfo`, `printDebug`,
  `printlnColor`, `printlnWithColor` and `printlnAllocation`, as is
  `printSrcErr` (a second name for `printlnSrcErr`). Use
  `Vapor.print(.err, ...)` (or `.warn`, `.info`, `.debug`),
  `Vapor.println`, or `std.log` routed through `Vapor.lib.log`.
- `Padding`, `Margin` and `BorderThickness` (was `Border`) share one shape:
  plain `top`/`bottom`/`left`/`right` fields, set with a literal
  (`.padding(.{ .left = 12, .top = 4 })`), plus `all`, `xy`, `vertical`
  and `horizontal` for one value on several sides. On a builder,
  `.pl/.pr/.pt/.pb`, `.padX/.padY` and `.mt/.mb/.ml/.mr/.mx/.my` change
  one side (or axis) and keep the rest. `BorderGrouped` is now `Border`.
  Migration, all caught by the compiler:
  - `Padding`/`BorderThickness` `.top(n)` / `.left(n)` / ... → a literal
    `.{ .top = n }`, or `.pt(n)` / `.pl(n)` on the builder.
  - `BorderThickness` `.tb(n)` / `.lr(n)` → `.vertical(n)` /
    `.horizontal(n)`.
  - `Types.Border` used as a thickness → `Types.BorderThickness`.
- `Visual.border_radius`, `border_thickness` and `border_color` are
  removed; they never reached the CSS. Use `border`, whose parts are now
  all optional: `.border = .{ .radius = .all(8) }` rounds corners without
  a border, and a hover of `.border = .{ .color = c }` changes only the
  colour. A border with a thickness is solid unless `.style` says
  otherwise.
- Removed APIs that did nothing: `Style.checkmark_style`,
  `child_styles`, `will_change`, `btn_id` and `dialog_id` (merged and
  hashed, never written as CSS), the unused `Types.Hover`, `Types.Focus`,
  `Types.CheckMark` and `Types.ChildStyle`, `Vapor.onPushState` (its
  callbacks were never called) and `Null2` (use `Null`). The `.request`
  arena is gone: nothing freed it, so it was `.persist` under another name.
- `Element.addListener`, `removeListener` and `removeInstListener` are
  removed. `addListener` registered a callback nothing ever called, and an
  element's handlers are rebuilt on every render, so a listener added
  after the fact could only last until the next one. Attach handlers with
  `.onEvent(event, cb)` where the element is built; for the document, use
  `Vapor.addGlobalListener`, and for a listener that outlives renders,
  the new `Element.listen` (see Added). `Vapor.lib.eventListener` (whose
  callback was never called either) is gone too: `Vapor.addGlobalListener`
  does the same.
- `Vapor.KeyStone` is its own module, `keystone`, in the same package.
  Apps that sign users in add
  `exe.root_module.addImport("keystone", vapor_dep.module("keystone"))`
  and `@import("keystone")`; the rest never compile it. Its log messages
  use the scope `.keystone`.
- Kit drops what `std` already does or nothing used: `Kit.split`,
  `contains` and `startsWith` (use `std.mem`), `Kit.String` and `fastJson`
  (use `std.ArrayList(u8)` / `std.json`), and the unused `StructSchema`,
  `FieldDescriptor` and `FieldType`.
- Navigation moves from `Vapor.Kit` to the root: `Kit.navigate` →
  `Vapor.navigate`, `back` → `Vapor.back`, `routePush` → `Vapor.pushPath`,
  `setWindowLocation` → `Vapor.redirect`, `scrollTo` → `Vapor.scrollTo`,
  `getWindowPath` / `Window.path` → `Vapor.currentPath` (no longer
  optional), `getWindowParams` / `Window.paramsStr` → `Vapor.queryString`,
  `Window.params` → `Vapor.queryParams`, `Window.origin` → `Vapor.origin`,
  `Window.openTab` → `Vapor.openTab`. `Kit.Window` is gone.
- `.view` memory is now freed when the app leaves the page (see Fixed). A
  global that points into it must be reset in the page's deinit or
  reallocated on the next visit.

### Renamed

The old names are gone. `zig build migrate` rewrites nearly all of them,
and the compiler points at the rest:

- `BorderGrouped` → `Border`; `Border.simple` → `thin`, `.t/.b/.l/.r` →
  `.top/.bottom/.left/.right`, `.tb(color)`/`.lr(color)` →
  `.vertical(1, color)`/`.horizontal(1, color)`.
- The letter constructors on `Padding`, `Margin` and `BorderThickness`
  (`t`, `b`, `l`, `r`, `tb`, `lr`, `tblr`, `tl`, `tr`, `bl`, `br`, and
  `top_left` etc.) → a literal: `.tb(8, 4)` is `.{ .top = 8, .bottom = 4 }`.
  `tblr` took top, bottom, left, right, not CSS's top, right, bottom,
  left, which made it easy to get wrong.
- `Binded` → `Element`.
- Pairs that did the same thing keep one name: `PureComponentClose` →
  `PureComponent`, `BuilderClose` → `Builder`, `TextAreaBuilder` →
  `TextFieldBuilder`, `transparentizeHex` → `Color.transparentize`,
  `IconType` → `IconTokens`; builder methods `fontColor` → `textColor`,
  `weight` → `fontWeight`, `baseStyle` → `style`, `anchorPlacement` →
  `placement`, `onMountCtx` → `onMount`, `onEventCtx` → `onEvent`,
  `gradient` → `background`, `FormButton` → `SubmitButton`, and on text
  fields `whitespace` → `whiteSpace`, `childGap` → `spacing`; `Size.px`/
  `Size.percent` → `squarePx`/`squarePercent`, `Sizing.at` →
  `mobileDesktopPercent`, `Transform.distAndScale` → `directionScale`,
  `Shadow.toCss` → `writeCss`, `persist.allocator` → `persist.arena`,
  `{persist,view,frame}.Array` → `array`, `KeyStone.signIn` →
  `signInWithOauth`, `restoreSession` → `bootstrap`, `getSession` →
  `getAccessToken`, `signout` → `signOut`, `KeyStone.Config` →
  `ClientConfig`, `draggable` → `Draggable.init`, `Vapor.batch` →
  `cycle`, `Pool.initGlobalPool` → `Pool.init`, `utils.hash` →
  `hashKey`, `Vapor.Fetch.Fetch` → `Vapor.Fetch.Request`,
  `clearPersitantStorage` → `clearPersistentStorage`.
- The HTTP names `Vapor.Kit` kept when fetch moved in 2.2.0:
  `Kit.Response` → `Vapor.Fetch.Result`, `Kit.HttpReq` → `Fetch.Options`,
  `Kit.Headers` → `Fetch.Headers`, `Kit.HttpHeader` → `Fetch.Header`,
  `Kit.Methods` → `Fetch.Method`.
- `BorderThickness.solid` → `.all(1)`; `BorderRadius.toplr(a, b)` →
  `.{ .top_left = a, .top_right = b }`.
- `.hide(bool)` → `.hidden(bool)`. `.hide` set the DOM attribute after the
  fact and did nothing on the first render; `.hidden` always applies.
- snake_case functions → camelCase: `square_px` → `squarePx`,
  `square_percent`, `hw_px`, `hw_percent`, `min_max_vp`,
  `mobile_desktop`, `mobile_desktop_percent`, `none_x`/`none_y`,
  `scroll_x`/`scroll_y`, `top_bottom`, `left_right`, `direction_scale`,
  `left_percent`, `top_percent`, `size_weight`, `size_color`,
  `String.append_str`, `Padding.top_left` (→ `tl`) and the other corners.

### Added

- `zig build migrate -- <app src> [--write]` rewrites an app for the
  renames and removals below and lists what it cannot change itself (see
  `tools/migrate.zig`). It also covers older removals: `Vapor.onEnd(f)` →
  `Vapor.onLayout(f, .{})`, `onEndCtx` → `onLayout`,
  `.inlineStyleStr("css")` → `.inlineStyle("css", .{})`, and drops
  `Vapor.Kit.init()`; `Kit.Fetch`, `Kit.ErrResponse` and `HooksCtx` are
  reported. Removed side constructors are rewritten wherever they appear
  (`.top => .b(2)` in a switch becomes `.top => .{ .bottom = 2 }`).
- `Vapor.setCookie`, `Vapor.getCookie` and `Vapor.clearPersistentStorage`
  at the root; they were only reachable through `Vapor.lib`.
- `Vapor.testing.App`: test an app natively in `zig build test`. It renders
  pages (`visit`), reads them (`text`, `expectText`, `exists`, `find`,
  `html`), and fires events (`click`, which bubbles like the browser's,
  `input`, `fire` with the key, value, modifiers or coordinates the handler
  should read), rerendering after each and following links,
  `Vapor.navigate` and `Vapor.back`. Event handlers are now attached
  natively too, which also makes the test suite type-check callbacks it
  skipped before.
- `Element.listen(event, cb, args)` attaches a listener that is not part of
  the render, for frequent events such as `scroll` or `pointermove`: it stays
  across renders until `.remove()` on the returned `Vapor.Listener` or until
  the element leaves the page, and its events do not rerender the page.
- `.padX(n)` / `.padY(n)` on elements and text fields: padding on one
  axis, keeping the other.
- Text fields get the margin shorthands elements had: `.mt`, `.mb`, `.ml`,
  `.mr`, `.mx`, `.my`.
- vapor reports its own problems through `std.log` with scope `.vapor`
  (shown as `[vapor] ...` by `Vapor.lib.log`). About 150 of these reports
  printed nothing before, and the rest went through four different
  functions. ReleaseSmall and ReleaseFast builds leave them out, which made
  the browser-test app 9% smaller.

### Fixed

Found while documenting the API; each has a unit or browser test unless
noted.

- Element event handlers (`onEvent`, `onHover`, `onLeave`, `onFocus`, ...)
  were only attached after the first rerender.
- `Box().onFocus`/`onBlur` never fired and did not compile once called;
  `Box().onChange`, `onMount` with arguments, the text field's `onFocus`/`onBlur`/
  `onKeyDown`/`onHover`/`onLeave` and `onDragStart` did not compile either.
  Every callback-taking public function is now compiled by the test suite.
- Text fields received focus, blur and input events twice once a page had
  rerendered.
- `TextField.onScroll` replaced the field's `onChange` handler and never saw
  a scroll.
- `onCommit` never called its callback.
- `Vapor.Hooks` could not compile (it returned a function type and used
  registries removed earlier); it is rebuilt on the per-node lifecycle
  callbacks.
- `Vapor.onMount` did not compile on 64-bit hosts, which broke prerendering
  for apps that used it.
- A `Page`'s deinit callback never ran, and passing one did not compile.
- `Box().items(.{ Text("a") })` and `.child(Text(...))` dropped the text.
- An `Svg` over the 2 KB debug limit panicked on `.end()`.
- `Types.Layers.modal` rendered into the popover layer; the enum now matches
  the runtime (tooltip, popover, modal, toast).
- `min_max_vp` and `elastic_percent` widths wrote `min-width` from the max.
- `Animation.setAll(.{ .strokeDashoffset = ... })` animated
  `backgroundColor`; `shake`, `shakeY` and `tada` lost their 100% keyframe.
- `loopInterval` kept calling a closure in recycled frame memory.
- `Element.mutateAttribute` wrote percent sizes as `50percent`.
- `KeyStone.authFetch` called a removed function.
- `BoundedArray.orderedRemove` did not compile; `ManagedMemoryPool.destroy`
  rejected pointers it had handed out for small types (no test; compiled by
  `zig build check`).
- `Margin.xy` took `u8`, so it could not express a negative margin.
- `isMobile()` switched at 786px while responsive styles switch at 768px.
- Prerendered (static) pages closed headings with `</h>` instead of `</h2>`
  etc., so the browser put what followed inside the heading; list items
  carried a stray quote.
- `hashToBase62(0)` returned an uninitialized byte; `firstLetterToUpper("")`
  sliced out of bounds.
- `.view` memory was never freed: `arena(.view)` handed out an arena
  nothing reset. It is now freed when the app leaves the page, after the
  page's deinit runs.
- Unused CSS rules were never removed, so the stylesheet grew with every
  new style (a drag that changes a width each frame added a rule per
  frame). The class reference counts this relied on never worked; classes
  are now marked by each render and a rule unused for 3 seconds is
  deleted.
- Style data grew for the life of the app. Every unique style group kept a
  packed copy in a pool and every class combination a string, never freed;
  each navigation cleared the lookup tables without returning their pool
  slots; and an element with its own class (`style_id`) took new slots on
  every render. The class sweep now frees a group's data and cached strings
  together with its CSS rule, an element with its own class keeps its data
  in frame memory, and navigation no longer clears the tables. Removed
  `prev_style_hashes` and `element_style_hash_map`, which stored an entry
  per element and were never read.
- The whole stylesheet was regenerated on every route change; only the
  first render's is used.
- `TextField(...).radius(...)` did nothing.
- Two elements with the same styles but different `.class(...)`, `style_id`
  or edge classes got the first one's class attribute: both vapor's and the
  runtime's caches keyed class attributes by a hash that left those classes
  out.
- After unused CSS rules were removed, every hover style still in use was
  inserted again each time its element changed, since the runtime looked it
  up under a different name than the one it was stored under.
- The tables vapor keeps per element (ARIA attributes, the persisted copy
  of each text, `.ref()` handles) kept an entry for every element id ever
  rendered, so a page whose rows changed grew them for the life of the app.
  An element's entries are now dropped one render after it leaves the page.
- Every render leaked the route string and its split segments. When a route
  had no page, its string was instead freed while vapor still compared the
  next route against it.
- The same per-element growth in the callback tables: `Button` click
  callbacks, `onMount`/`onUpdate`/`onDestroy` hooks and `.onResize`
  callbacks are now dropped with their element. Their closures live in
  frame memory, so a stale entry also pointed at recycled memory.
- Destroy hooks ran after the element's exit animation, by when later
  renders could have recycled the hook's closure. They now run as the
  element starts leaving, while it is still in the DOM.
- `Vapor.onMount` called from two elements with the same function ran both
  with the last element's arguments.
- Two document listeners for the same event (`addGlobalListener`) could not
  be removed separately: removing one removed whichever was added last and
  left the other attached. `removeGlobalListener` now also frees the
  listener.
- A border's line style was left out of its class hash, so changing only
  the style kept the old rule.
- A responsive style with two breakpoints wrote its first `@media` rule
  twice, and after the first render the runtime overwrote it with a plain
  rule, so the mobile style applied at every width.
- `error.SeperatorNotFound` is spelled `error.SeparatorNotFound`.

### Documentation

- `src/root.zig` (was `src/comptime.zig`) groups the public API by task and
  opens with an overview and an example the test suite compiles.
- Every public function an app calls has a doc comment, and every source
  file has a module header. Docs state current behaviour, including the
  no-op `.inherit()`, which records fields nothing reads yet.

### Internal

- Source files follow Zig's naming convention: snake_case for namespaces,
  TitleCase for files that are a struct (`Fetch.zig` -> `fetch.zig`,
  `convertStyleCustomWriter.zig` -> `style_compiler.zig`, ...). The JS
  runtime files are named for what they do (`wasi_obj.js` -> `runtime.js`,
  ...). Apps import the `vapor` module, so nothing changes for them.
- The empty `src/main.zig` and the `vapor` executable it built are gone.

### Internal cleanup (no API change)

- `js/src/styling.js` goes from 491 to 185 lines: one table of generated
  class prefixes instead of eight copied branches, and six unused functions
  are gone (`checkMarkStyling`, `applyHoverClass`, `applyFocusClass`,
  `applyFocusWithinClass`, `applyTooltipClass`, `addKeyframesToStylesheet`).
  The runtime's class-attribute cache is cleared with each CSS sweep instead
  of growing for the life of the page.
- The remaining oversized files are split by concern, each re-exporting what
  it moved so every public name still resolves at its old path (checked
  mechanically, along with the wasm's export and import tables):
  - `convertStyleCustomWriter.zig` (2,242 lines): `css/` (values,
    background, keyframes, exports).
  - `Components.zig` (2,182): `ComponentBuilder`'s methods live in
    `builder/` (elements, attributes, events, layout, style, tree) and the
    struct aliases them, so `Box().padding(...)` is unchanged.
  - `TextField.zig` (1,641): the same, under `text_field/`.
  - `Configuration.zig` (1,631): the style packers move to `configure/`.
  - `Animation.zig` (1,498): presets and the removal queue move to
    `animation/`.
  - JS runtime: `wasi.js` (2,422) becomes `env/` (one module per binding
    domain) plus `instance.js`, `struct_bridge.js` and `event_type.js`;
    `traversal.js` and `wasi_obj.js` lose element construction, teardown and
    the memory readers to their own modules.
- `TextField.BuilderClose(state_type)` now returns one builder type,
  `TextFieldBuilder`, for every state type, as `Components.Builder` already
  did. Only `.pure` was ever instantiated.
- Removed the remaining commented-out code and two dead runtime bindings.

## [2.2.0] — 2026-10-09

### Fetch API

`Vapor.fetch(url, .{})` starts a request (GET unless `.method` says
otherwise); `Vapor.Fetch` holds the types: `Request` (was `Fetch.Fetch`),
`Result`, `Response`, `Options` (was `Kit.HttpReq`), `Headers`, `Method`
(was `Kit.Methods`), `State`. The old names still compile as deprecated
aliases.

Requests are now serialized with JSON escaping (a header value containing a
quote produced invalid JSON and the request failed), and `mode`, `redirect`,
`referrer_policy`, `integrity` and `use_credentials`, which were accepted but
never sent, now reach the browser's fetch. Removed the unused
`fetchWithAbortWasm`, `abortFetchWasm`, `fetchWithProgressWasm` and
`fetchJsonWasm` bindings (1.3 KB of runtime).

### Internal cleanup (no API change)

- Removed ~2,250 lines: dead private declarations, exports no runtime called,
  and commented-out code (an old Transition implementation alone was 354).
- `Vapor.zig` (3,082 lines) is split by responsibility into Storage, Log,
  Hex, Query, Memory, Timers, Events, Hooks, Exports and StaticGenerator;
  `types.zig` (2,859) into `types/` (color, sizing, box, background, packed,
  input, style). Both re-export everything they moved: every previously
  public name still resolves at its old path (checked mechanically).

### Browser APIs load on demand, and work

Bindings for canvas, audio, geolocation, IndexedDB, websockets, drag and drop,
session storage, notifications, fullscreen, selection, mutation observers,
performance timing, pointer lock, vibration, screen orientation, battery and
Web Share were implemented in the runtime but never added to the wasm's
import object, so an app calling any of them failed to load with a LinkError.

They now live in a second runtime file, `browser.min.js`, which the core
runtime fetches from beside itself only when the app's wasm imports one of
them. Apps that use none never download it; the core runtime is 23% smaller
(78.8 KB to 60.5 KB). On the Zig side they moved from `Vapor.Wasm` to
`Vapor.Browser`.

**Migration:** call them as `Vapor.Browser.audioPlayWasm(...)` etc., and
install the second file next to the first:

```zig
b.getInstallStep().dependOn(&b.addInstallBinFile(
    vapor_dep.namedLazyPath("runtime-browser"),
    "browser.min.js",
).step);
```

The runtime bundles are ES modules now (load them with
`<script type="module">`, as metal's template always has).

A browser test loads an app that imports every binding vapor declares, so a
binding that exists in the runtime but is not wired in fails CI; the text
check `check-abi` could not catch that.

## [2.1.0] — 2026-10-08

A correctness release, driven by new end-to-end tests that run apps in
headless Chrome (`zig build browser-test`), in Debug and ReleaseSmall, both
client-rendered and from prerendered pages.

### Security

- **`javascript:` URLs ran.** Link hrefs, iframe sources and
  `setWindowLocation` used app strings as-is, so a link built from user input
  could run script in the app's origin. `javascript:`/`vbscript:` URLs are now
  blocked (case and embedded whitespace normalised as browsers do); a blocked
  link has no href and is reported with `console.error`.

### Fixed

- **Buttons with `.id()` all ran the last button's handler.** `.id()` gave the
  node a new uuid but kept the hash JS reports clicks by, and handed the old
  uuid to the next sibling, which overwrote the callback. An `.id()`'d
  TextField threw in JS for the same reason.
- **Removing any node trapped unless the app called `Animation.new()`**, so
  keyed-list changes and navigation failed with `RuntimeError: null function`.
  `Vapor.init` now creates the Animation, Edges and Polygons registries;
  calling `Animation.new()` and friends yourself is harmless but unnecessary.
- **Links:** every click was routed internally, so links to other sites could
  not leave the app and cmd/ctrl-click could not open a tab. Only plain clicks
  on same-origin links are routed now, and each adds exactly one history entry.
- **Router:** `/users/:id/edit` could not be registered next to `/users/:id`;
  `/users/new` was routed to `/users/:id`. Fixed, see below.
- **`load(u32, key)` on a missing key returned 0** instead of null; negative,
  64-bit and float values could not round-trip. All numbers and bools now go
  through the string binding.
- **`.hex("#fff")` was black** and alpha digits were ignored: only `#rrggbb`
  was parsed. `#rgb`, `#rgba` and `#rrggbbaa` work.
- `minWidth`/`maxWidth`/`minHeight`/`maxHeight` with an unsupported sizing, and
  `.animationEnter` with an unregistered name, were undefined behaviour in
  release builds; they are now logged and ignored. 105 other `unreachable`s on
  error paths are `@panic`s with a message, so release builds fail the same
  way Debug does.
- Static generation wrote dynamic routes to literal `release/users/:id/`
  directories. They are skipped, and `release/app.html` is written as the
  client-rendered fallback for static hosts.
- The runtime no longer logs internal debugging to production consoles.

### Added

- `Vapor.routeParam("id")`: the value of a dynamic segment during render.
- `<html data-vapor-ready>` and a `vapor:ready` window event once the first
  render (or hydration) is done.
- `globalThis.__VAPOR_DEBUG__ = true` shows the runtime's diagnostics.

### Behaviour changes

| Before | After |
| --- | --- |
| `/users` rendered the `/users/:id` page with no id | it renders `/error`, unless `/users` is registered |
| `load(u32, missing)` returned `0` | returns `null` |
| values stored with `store(int)` were written by a `u32` binding | written as decimal text; old values still parse |

## [2.0.2] — 2026-10-08

### The JS runtime ships with vapor

The runtime that loads the wasm and applies its DOM operations used to live in
the docs site and reach apps as a frozen copy inside metal, while metal fetched
vapor's latest commit — so any change to the Zig↔JS boundary broke new apps.
It now lives in `js/src`, ships prebuilt as `js/dist/bundle.min.js`, and is
exposed as the named lazy path `runtime`. `zig build test` checks that every
`extern fn` has a JS implementation (`check-abi`).

**Migration:** install the runtime from the dependency instead of keeping your
own copy, and serve it as `/bundle.min.js`:

```zig
b.getInstallStep().dependOn(&b.addInstallBinFile(
    vapor_dep.namedLazyPath("runtime"),
    "bundle.min.js",
).step);
```

### Fixed

- **`Fetch` without a manual `Fetch.init()` trapped.** `Vapor.init` did not
  initialize it, so an app's first `fetch()` read an undefined hashmap
  (`RuntimeError: null function`). `Vapor.init` now does; an extra
  `Fetch.init()` before any request is harmless.
- **`Kit.routePush` failed to link.** Its JS side, `routePushWASM`, did not
  exist; any app reaching it failed to instantiate. Added.
- **`store`/`load` with `f32`.** `store` passed a float to a `u32` binding (a
  compile error) and `load` used a binding that did not exist. Both now go
  through the string binding.
- The static generator looked for `bundle.min.js` only in the project root and
  printed `Copy error: error.FileNotFound` for metal-scaffolded apps.

### Breaking changes

| Removed | Why |
| --- | --- |
| `Wasm.trackAllocWasm`, `Wasm.runOnAnimationFrameWasm`, `Wasm.tick`, `Wasm.getLocalStorageF32Wasm`, `Wasm.getLocalStorageUIntWasm` | no JS implementation ever existed, so calling any of them made the module fail to load |

## [2.0.0] — 2026-08-11

A correctness and hardening release. Four memory-safety bugs are fixed, a
type-checking gate was added that surfaced 68 latent compile errors across 22
modules, and the public API changed in several places as a result.

### Security

- **`Writer` performed no bounds checking.** Every write was a raw `@memcpy`
  into a fixed 4096/8192-byte buffer, and the `!void` return type never actually
  produced an error. In `ReleaseFast`/`ReleaseSmall` — the modes used to ship
  wasm — an oversized style silently wrote past the end of the buffer. Writes
  are now bounds-checked and truncate cleanly, reporting the first overflow.
- **JWT signature lengths were unchecked.** `verify` copied the decoded
  signature into a fixed-size array with `@memcpy` without comparing lengths.
  The decoded length is attacker-controlled, so a crafted token caused a panic
  under ReleaseSafe and a buffer overflow under ReleaseFast/ReleaseSmall. A
  wrong-length signature is now `error.InvalidSignature`.
- **The SSR path did not escape HTML.** Text nodes and attribute values were
  written into the served document verbatim, so any value containing markup
  became markup. Text and attributes are now escaped. `Vapor.Html(...)` and
  `Svg` remain raw by design — treat them like `dangerouslySetInnerHTML`.

### Breaking changes

| Before | After | Why |
| --- | --- | --- |
| `JWT.DecodingKey.fromEs256Bytes([N]u8)` | `fromEs256Sec1([]const u8)` | ECDSA public keys are SEC1-encoded and accept compressed or uncompressed forms; the old fixed-array signature could not express either |
| `JWT.DecodingKey.fromEs384Bytes([N]u8)` | `fromEs384Sec1([]const u8)` | as above |
| `DateTime.addDays(...) DateTime` | `addDays(...) !DateTime` | negative day counts can land before the epoch, which `fromTimestamp` rejects |
| `.gradient(types.Background)` | `.gradient(types.Color)` | `types.Background` no longer exists; the field it assigns is `?Color` |
| `.hoverBackground(types.Background)` | `.hoverBackground(types.Color)` | as above |
| `Draggable.element: Binded` | `element: *Binded` | `init` always took a pointer; the value field could never be constructed |
| `printUIRouteTree(u32)` | `printUIRouteTree([]const u8)` | routes are string paths everywhere else |
| `Writer.write(...) !void` | `... error{OutOfSpace}!void` | the old error set was empty, so `catch` branches were dead code that silently type-checked |

**Removed** — `.key()` on the component builders, along with `UINode.key`. It
assigned a field that nothing in the library ever read, so it silently did
nothing. `.id()` is the real keying mechanism: it writes the uuid directly, so
identity survives a move. Anything using `.key()` should use `.id()`.

Also removed — each of these referenced types, fields or functions that no
longer existed and could not compile if called:

- `Vapor.ThemeType`, `Vapor.SrcComponent` — dangling re-exports pointing at nothing
- `lib/helpers.zig` (`generateUUID`, `UUID`) — needed a time and entropy source
  that Zig 0.16 no longer provides ambiently on freestanding wasm
- `Element.removeFromParent` — called `Vapor.removeFromParent`, which never existed
- `Vapor.addRoute`, `Vapor.end` — superseded, and referencing removed APIs
- `UIContext.endContext`, `createStack`, `traverse`, `traverseChildren` — a dead
  `RenderCommand` tree layer calling allocator methods that no longer exist

**Behavioural notes:**

- `Writer.size` is now `buffer.len - 1`. The last byte is reserved so callers
  can always write their NUL terminator at `pos`; these buffers are handed to JS
  as C strings.
- `types.TextDecorationType` gained a `blink` member. Exhaustive switches over
  it need a new prong.
- `types.color_theme` is now `var`, not `const`. `switchColorTheme()` mutates
  it, which previously could not compile.

### Added

- **`zig build check`** — a type-checking gate. Zig analyses declarations
  lazily, so unreferenced code is parsed but never type-checked; this is how 68
  errors accumulated unnoticed across 22 modules. `src/check.zig` references
  every public declaration in every module, and `build.zig` fails if a new file
  under `src/` is not listed. Runs against `wasm32-wasi` and the host. Wired
  into both `zig build` and `zig build test`. Runs against three targets:
  `wasm32-wasi`, the host, and `x86_64-linux` explicitly, so a macOS developer
  sees what CI sees.
- `StringTable.handleOf` — look up an interned string's handle without
  interning it. Lets `Vapor.unpin([]const u8)` work.
- `Kit.Fetch` and `Kit.Response` — aliases into `Fetch.zig`, where the HTTP
  layer now lives.
- `Vapor.StateType` — re-export that `comptime.zig` already claimed to provide.
- MIT `LICENSE` file, which the README had referenced without it existing.
- Test suite grew from 28 to 51 tests, covering `Writer` bounds, JWT signature
  lengths, HTML escaping, the style compiler's truncation boundary, keyed
  reconciliation, and compile-checking every example in the README.

### Fixed

- **`TextField.id()` did not key the node.** It set `_id`, which reached the
  uuid later through the style, but never returned the node's unkeyed slot — so
  a conditionally-rendered field with an id renumbered all of its unkeyed
  siblings. It now behaves exactly like `.id()` on the element builders. The
  shared logic lives on `UINode.refundUnkeyedSlot`.
- **`.id()` and `.src()` could corrupt sibling naming, or panic.** Both refund
  the "unkeyed slot" that automatic naming took for the node, but nothing
  tracked whether the refund had already happened. `.src(...).id(...)`, or two
  `.id()` calls, decremented twice for one slot — renumbering every later
  sibling, and overflowing the `usize` when the count was already zero. A
  `uuid_is_user_set` flag now makes the refund happen exactly once.

- `Animation.RemovalQueue.release` freed memory it did not own — `uuid` is
  borrowed from the `UINode`.
- `HashStyle` hashed `v.animation` by pointer address. It is frame-arena
  allocated, so identical styles hashed differently on every frame.
- Bridge's timeout dispatch pointed at three registries that no longer existed,
  and nine of its wasm exports lacked a calling convention, so they could not be
  exported at all.
- `Configuration.configurePlainByNode` was missing the `.radio` prong that
  `configureByNode` already had.
- `Kit.Window.params` and `Element.selection` fell off the end of non-void
  functions on their non-wasm paths.
