/** Removing elements: exit animations, interval cleanup and registry teardown. */
import {
  domNodeRegistry,
  eventHandlers,
  loadedSections,
  pureNodeRegistry,
} from "./maps.js";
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

export async function animateExit(el, index = -1, skipAnimation = false) {
  if (!el || el.dataset.removing === "true") return;
  el.dataset.removing = "true";

  // Destroy hooks run now, while the closures wasm registered for them are
  // still alive; after an exit animation, later renders may have dropped them.
  let leaving = withDescendants(el);
  for (const element of leaving) runDestroyHook(element.id);

  // Run exit animation on the ROOT element only
  if (!skipAnimation && index > -1) {
    const animPtr = wasmInstance.getRemovalAnimationPtr(index);
    if (animPtr > 0) {
      const animLen = wasmInstance.getRemovalAnimationLen(index);
      const css = readWasmString(animPtr, animLen);
      if (css) {
        el.style.animation = css;
        void el.offsetWidth;
        await new Promise((resolve) => {
          el.addEventListener("animationend", resolve, { once: true });
          // Timeout fallback in case animation doesn't fire
          setTimeout(resolve, 1000);
        });
        leaving = withDescendants(el);
      }
    }
  }

  // Remove from DOM (children go with it)
  el.remove();

  for (const element of leaving) cleanupRegistryEntry(element);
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
  const entry = domNodeRegistry.get(id);
  if (entry?.destroy_hash > 0 && !leftPageHooks.has(entry.destroy_hash)) {
    wasmInstance.invokeHooksErasedCallback(entry.destroy_hash);
  }
}

function cleanupRegistryEntry(element) {
  const id = element.id;
  const entry = domNodeRegistry.get(id);
  // An element that came back while this one's exit animation ran has the
  // same id, and everything recorded under it is the new one's.
  if (entry && entry.domNode !== element) return;
  dropElementListeners(id);
  const eventData = eventHandlers.get(id);
  if (eventData) {
    for (const [eventType, handler] of Object.entries(eventData)) {
      element.removeEventListener(eventType, handler);
    }
    eventHandlers.delete(id);
  }

  domNodeRegistry.delete(id);
  pureNodeRegistry.delete(id);
  loadedSections.delete(id);
  elementCache.delete(id);
}
