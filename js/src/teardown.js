/** Removing elements: exit animations, interval cleanup and registry teardown. */
import { destroyHooks, domNodeRegistry, eventHandlers } from "./maps.js";
import { elementCache } from "./env.js";
import { readWasmString, wasmInstance } from "./runtime.js";
import { dropElementListeners } from "./env/events.js";

// Store intervals by route for cleanup
const routeIntervals = new Map();

/**
 * Clear all intervals for a specific route
 * @param {string} path - The route path to clear intervals for
 */
export function clearIntervalsForRoute(path) {
  if (routeIntervals.has(path)) {
    routeIntervals.get(path).forEach((intervalId) => {
      clearInterval(intervalId);
    });
    routeIntervals.delete(path);
  }
}

/**
 * Takes an element that left the tree out of the page, after its exit
 * animation if it has one: `index` is its place in wasm's removal queue.
 */
export function removeElement(el, index) {
  if (el.dataset.removing === "true") return;

  // Destroy hooks run now, while the closures wasm registered for them are
  // still alive; after an exit animation, later renders may have dropped them.
  const leaving = withDescendants(el);
  if (destroyHooks.size > 0) {
    for (const element of leaving) runDestroyHook(element.id);
  }

  const animPtr = wasmInstance.getRemovalAnimationPtr(index);
  const css = animPtr === 0 ? "" : readWasmString(animPtr, wasmInstance.getRemovalAnimationLen(index));
  if (css === "") {
    el.remove();
    leaving.forEach(forget);
    return;
  }

  // Only the root of what leaves is animated.
  el.dataset.removing = "true";
  el.style.animation = css;
  void el.offsetWidth;
  let gone = false;
  const finish = () => {
    if (gone) return;
    gone = true;
    const left = withDescendants(el);
    el.remove();
    left.forEach(forget);
  };
  el.addEventListener("animationend", finish, { once: true });
  // In case the animation doesn't run
  setTimeout(finish, 1000);
}

/** `el` and the elements in it that have an id. */
function withDescendants(el) {
  return [el, ...el.querySelectorAll("[id]")];
}

// The hooks run for the page this render left, so an element of it that
// is also removed does not run its hook twice.
const leftPageHooks = new Set();

/**
 * Runs the destroy hooks of the page a render left, right after it, while
 * their closures are alive. The next page may reuse the page's elements,
 * and a reused element is never removed, so its own hook would not run.
 */
export function runLeftPageDestroyHooks() {
  leftPageHooks.clear();
  const count = wasmInstance.leftPageDestroyCount();
  for (let i = 0; i < count; i++) {
    // A u32 from wasm reads as signed; the registry has it unsigned.
    const hash = wasmInstance.leftPageDestroyId(i) >>> 0;
    if (hash === 0 || leftPageHooks.has(hash)) continue;
    leftPageHooks.add(hash);
    wasmInstance.invokeHooksErasedCallback(hash);
  }
}

function runDestroyHook(id) {
  const hash = destroyHooks.get(id);
  if (hash !== undefined && !leftPageHooks.has(hash)) {
    wasmInstance.invokeHooksErasedCallback(hash);
  }
}

/** Drops what is recorded about an element that left the page. */
function forget(element) {
  const id = element.id;
  const entry = domNodeRegistry.get(id);
  // An element that came back while this one's exit animation ran has the
  // same id, and everything recorded under it is the new one's.
  if (entry !== undefined && entry.domNode !== element) return;
  domNodeRegistry.delete(id);

  // Few elements have any of these, and thousands can leave at once.
  if (destroyHooks.size > 0) destroyHooks.delete(id);
  if (elementCache.size > 0) elementCache.delete(id);
  dropElementListeners(id);
  const eventData = eventHandlers.size > 0 ? eventHandlers.get(id) : undefined;
  if (eventData !== undefined) {
    for (const [eventType, handler] of Object.entries(eventData)) {
      element.removeEventListener(eventType, handler);
    }
    eventHandlers.delete(id);
  }
}
