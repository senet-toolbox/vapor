/**
 * Walks the UINode tree after a render and creates, updates, places and
 * removes DOM elements to match it.
 */
import { debug } from "./debug.js";
import { safeUrl, setSafeHref } from "./url.js";
import {
  wasmInstance,
  readRenderCommand,
  readUINode,
  activeNodeIds,
  readWasmString,
  rerenderRoute,
  text_data,
  currentPath,
} from "./runtime.js";
import { updateComponentStyle, setRuleStyle } from "./styling.js";
import {
  domNodeRegistry,
  eventHandlers,
  hooksCtxCreated,
  hooksDestroyCtx,
  hooksMounted,
  hooksMountedCtx,
  invokedHooks,
  loadedSections,
  observedSections,
  pureNodeRegistry,
} from "./maps.js";
import { state } from "./state.js";
import { DynamicStructReader, elementCache } from "./env.js";
import {
  applyAccessibility,
  createElementByType,
} from "./create_element.js";

export { animateExit, clearIntervalsForRoute, recurseDestroy, runLeftPageDestroyHooks } from "./teardown.js";
export { attachElementListeners, createElementByType } from "./create_element.js";

// Component type constants
export const COMPONENT_TYPES = {
  RECTANGLE: 0,
  TEXT: 1,
  IMAGE: 2,
  FLEXBOX: 3,
  TEXT_FIELD: 4,
  BUTTON: 5,
  BLOCK: 6,
  BOX: 7,
  HEADER: 8,
  SVG: 9,
  LINK: 10,
  EMBEDLINK: 11,
  LIST: 12,
  LISTITEM: 13,
  IF: 14,
  HOOKS: 15,
  LAYOUT: 16,
  PAGE: 17,
  BIND: 18,
  DIALOG: 19,
  DIALOG_SHOW: 20,
  DIALOG_CLOSE: 21,
  DRAGGABLE: 22,
  REDIRECT_LINK: 23,
  SELECT: 24,
  SELECT_ITEM: 25,
  BUTTON_CTX: 26,
  EMBEDICON: 27,
  ICON: 28,
  LABEL: 29,
  FORM: 30,
  ALLOC_TEXT: 31,
  TABLE: 32,
  TABLE_ROW: 33,
  TABLE_CELL: 34,
  TABLE_HEADER: 35,
  TABLE_BODY: 36,
  TEXT_AREA: 37,
  CANVAS: 38,
  SUBMIT_BUTTON: 39,
  HOOKS_CTX: 40,
  JSON_EDITOR: 41,
  HTML_TEXT: 42,
  CODE: 43,
  SPAN: 44,
  LAZY_IMAGE: 45,
  INTERSECTION: 46,
  PRE_IMAGE: 47,
  TEXT_GRADIENT: 48,
  GRADIENT: 49,
  VIRTUALIZE: 50,
  BUTTON_CYCLE: 51,
  GRAPHIC: 52,
  HEADING: 53,
  VIDEO: 54,
  NOOP: 55,
  TABLE_HEAD: 56,
  ANCHOR: 57,
  SPACER: 58,
  IFRAME: 59,
  FIELDSET: 60,
};

const STATE_TYPES = {
  STATIC: 0,
  PURE: 1,
  DYNAMIC: 2,
  GRAIN: 3,
};

export let tStyle = 0,
  tRegistry = 0;

/**
 * Setup element with common properties and register it
 * @param {HTMLElement} element - The element to set up
 * @param {Object} renderCmd - The render command
 */
// Attributes vapor sets on an Svg element, which its markup does not own.
function keepsSvgAttribute(name) {
  return name === "id" || name === "class" || name === "style" || name === "role" || name === "tabindex" || name.startsWith("data-") || name.startsWith("aria-");
}

// Removes the element's style attribute. Chrome writes back an attribute
// changed through `element.style` lazily, so after a property set there,
// removing the attribute left `style=""` once the write caught up (more often
// the less else read the element). Reading it first flushes that write.
function removeStyleAttribute(element) {
  element.getAttribute("style");
  element.removeAttribute("style");
}

// Writes the element's inline style (`.inlineStyle`) as its node has it now.
// A node with none removes the one vapor wrote before: an element a new page
// reuses, or a state change that drops the style, keeps nothing of the old
// one. `element.vaporInline` is what vapor last wrote, so an unchanged style
// is not written again, and an element vapor never gave one keeps whatever
// the runtime set on it. Answers whether the node has one.
function syncInlineStyle(element, uinode) {
  const ptr = wasmInstance.getInlineStyle(uinode.offset);
  const next = ptr !== 0 ? readWasmString(ptr, wasmInstance.getInlineStyleLen(uinode.offset)) : null;
  if (next === null) {
    if (element.vaporInline !== undefined) {
      removeStyleAttribute(element);
      element.vaporInline = undefined;
      // The transition held for a navigation was the old style's.
      element.vaporHeldTransition = undefined;
    }
    return false;
  }
  if (next !== element.vaporInline) {
    element.setAttribute("style", next);
    element.vaporInline = next;
    element.vaporHeldTransition = undefined;
  }
  return true;
}

export function setupElement(element, uinode) {
  if (state.initial_render && uinode.styleId.length > 0) {
    syncInlineStyle(element, uinode);
    setRuleStyle(uinode.styleId, element);
  } else if (!state.initial_render && uinode.styleId.length > 0) {
    syncInlineStyle(element, uinode);

    // Update styling
    updateComponentStyle(uinode.offset, uinode.styleId, "", element);
  }

  // tStyle += performance.now() - s;

  // Register the element

  if (uinode.elemType === COMPONENT_TYPES.ICON) {
    const iconName = readWasmString(uinode.hrefPtr, uinode.hrefLen);
    element.className = iconName + " " + uinode.styleId;
  }

  domNodeRegistry.set(uinode.id, {
    elementType: uinode.elemType,
    node_ptr: uinode.offset,
    domNode: element,
    exitAnimationId: uinode.exitAnimationId,
    destroyId: uinode.hooks.destroyId > 0 ? uinode.hooks.destroyId : null,
    hash: uinode.hash,
    destroy_hash: uinode.onCallbacks[2],
  });
  // tRegistry += performance.now() - s;
}

/**
 * Update an existing element
 * @param {HTMLElement} element - The element to update
 * @param {Object} renderCmd - The render command
 */
export function updateElement(element, uinode, force = false) {
  // Update text content if needed
  if (uinode.changedProps > 0 || force) {
    if (
      (uinode.textLen >= 0 && uinode.elemType === COMPONENT_TYPES.TEXT) ||
      uinode.elemType === COMPONENT_TYPES.HEADER ||
      uinode.elemType === COMPONENT_TYPES.ALLOC_TEXT ||
      uinode.elemType === COMPONENT_TYPES.HEADING ||
      uinode.elemType === COMPONENT_TYPES.LABEL
    ) {
      const text = readWasmString(uinode.textPtr, uinode.textLen);
      element.textContent = text;
    } else if (
      uinode.elemType === COMPONENT_TYPES.TEXT_FIELD ||
      uinode.elemType === COMPONENT_TYPES.TEXT_AREA
    ) {
      const instancePtr = wasmInstance.getTextFieldParams(uinode.offset) >>> 0;
      if (instancePtr) {
        const fieldCount = wasmInstance.getTextFieldCount(uinode.offset);
        const reader = new DynamicStructReader(
          wasmInstance,
          wasmInstance.memory,
        );
        const fieldStruct = reader.readStruct(
          uinode.offset,
          instancePtr,
          fieldCount,
          "getTextFieldDescriptor",
        );
        // While someone types a number, "" and "4." already stand for the 0 and
        // the 4 they are bound to: writing those back would change the text.
        const typing =
          element.type === "number" &&
          element === document.activeElement &&
          Number(element.value) === (fieldStruct.value ?? 0);
        if (!typing) {
          element.value =
            fieldStruct.value !== null ? String(fieldStruct.value) : "";
        }
      }

    } else if (uinode.elemType === COMPONENT_TYPES.ICON) {
      const iconName = readWasmString(uinode.hrefPtr, uinode.hrefLen);
      element.className = iconName + " " + uinode.styleId;
    } else if (uinode.elemType === COMPONENT_TYPES.HTML_TEXT) {
      const text = readWasmString(uinode.textPtr, uinode.textLen);
      element.innerHTML = text;
    } else if (uinode.elemType === COMPONENT_TYPES.IMAGE) {
      const src = readWasmString(uinode.hrefPtr, uinode.hrefLen);
      element.src = src;
    } else if (uinode.elemType === COMPONENT_TYPES.SVG) {
      const svgString = readWasmString(uinode.textPtr, uinode.textLen);
      const cleanSvg = svgString.replace(/^\s+|\s+$/g, "");
      const parser = new DOMParser();
      const fresh = parser.parseFromString(cleanSvg, "image/svg+xml").documentElement;
      // The element is the <svg> itself: it takes the new markup's attributes
      // and children. Setting its innerHTML nested the new <svg> in the old
      // one, which kept the old viewBox and scaled the drawing.
      for (const name of element.getAttributeNames()) {
        if (!keepsSvgAttribute(name) && !fresh.hasAttribute(name)) element.removeAttribute(name);
      }
      for (const name of fresh.getAttributeNames()) {
        if (!keepsSvgAttribute(name)) element.setAttribute(name, fresh.getAttribute(name));
      }
      element.replaceChildren(...fresh.childNodes);
    } else if (
      uinode.elemType === COMPONENT_TYPES.LINK ||
      uinode.elemType === COMPONENT_TYPES.REDIRECT_LINK
    ) {
      const href = readWasmString(uinode.hrefPtr, uinode.hrefLen);
      setSafeHref(element, href);
    } else if (uinode.elemType === COMPONENT_TYPES.VIDEO) {
      const offset = wasmInstance.getVideo(uinode.offset);
      const videoView = new DataView(wasmInstance.memory.buffer, offset);
      const srcPtr = videoView.getUint32(0, true);
      if (srcPtr) {
        const srcLen = videoView.getUint32(4, true);
        element.src = readWasmString(srcPtr, srcLen);
      }
      element.autoplay = videoView.getUint8(8) === 1;
      element.muted = videoView.getUint8(9) === 1;
      element.loop = videoView.getUint8(10) === 1;
      element.controls = videoView.getUint8(11) === 1;
      element.setAttribute(
        "loading",
        videoView.getUint8(12) === 1 ? "lazy" : "eager",
      );
    }
    // Also when it has none now: attributes from an earlier render go.
    applyAccessibility(element, uinode.offset, uinode.accessibility);
    // A link's own label (Link's aria_label) goes too, unless set again;
    // an accessibility label, applied above, wins as on creation.
    if (
      (uinode.elemType === COMPONENT_TYPES.LINK ||
        uinode.elemType === COMPONENT_TYPES.REDIRECT_LINK) &&
      !element.hasAttribute("aria-label")
    ) {
      const label = wasmInstance.getAriaLabel(uinode.offset);
      if (label) element.ariaLabel = readWasmString(label, wasmInstance.getAriaLabelLen());
    }
  }

  // This means that the style hash has changed and we need to update
  if (uinode.changedStyle > 0 || force) {

    // Update styling

    const isReusedNode = !force; // force=true means freshly created/attached
    // A state change animates with the element's declared transition; a new
    // page reusing this element does not (see state.routeChanged).
    const suppress = state.routeChanged && !uinode.morph;
    // First, so the transition set below is not written over, and the one
    // kept to restore is the new inline style's.
    const hasInline = syncInlineStyle(element, uinode);
    if (isReusedNode) {
      if (suppress) {
        // The element's own transition, held until the next frame. A second
        // render before then (a navigation renders more than once) keeps the
        // first's: the "none" below is not the element's.
        if (element.vaporHeldTransition === undefined) element.vaporHeldTransition = element.style.transition;
        element.style.transition = "none";
      } else if (uinode.morph && element.style.transition === "") {
        element.style.transition = "all 0.3s ease-in-out";
      }

      updateComponentStyle(uinode.offset, uinode.styleId, "", element);

      if (!hasInline && uinode.elemType === COMPONENT_TYPES.ICON) {
        const iconName = readWasmString(uinode.hrefPtr, uinode.hrefLen);
        element.className = iconName + " " + uinode.styleId;
        uinode.styleId = iconName + " " + uinode.styleId;
      }

      if (suppress) {
        // Force style flush so the new width/etc commits with transition:none
        void element.offsetHeight;

        // Restore on next frame, once for however many renders held it.
        requestAnimationFrame(() => {
          const held = element.vaporHeldTransition;
          if (held === undefined) return;
          element.vaporHeldTransition = undefined;
          // Usually '' so class rules win. Setting it unchanged would leave
          // an empty style attribute on an element that has none.
          if (element.style.transition !== held) element.style.transition = held;
          if (element.style.length === 0) removeStyleAttribute(element);
        });
      }
    } else {
      updateComponentStyle(uinode.offset, uinode.styleId, "", element);
      if (!hasInline && uinode.elemType === COMPONENT_TYPES.ICON) {
        const iconName = readWasmString(uinode.hrefPtr, uinode.hrefLen);
        element.className = iconName + " " + uinode.styleId;
        uinode.styleId = iconName + " " + uinode.styleId;
      }
    }
  } else {
    // Its classes are the same, but its inline style may not be.
    syncInlineStyle(element, uinode);
  }
}

/**
 * Traverse and render the component tree
 * @param {HTMLElement} parent - The parent element html element
 * @param {HTMLElement} tree_node - The current tree node  *UINode
 * @param {Object} layout - The layout information
 */
export function generateSections(virtual, virtual_ptr, layout) {
  if (!virtual) return;

  const children_count = wasmInstance.getTreeNodeChildrenCount(virtual_ptr);

  for (let i = 0; i < children_count; i++) {
    const child_ptr = wasmInstance.getTreeNodeChild(virtual_ptr, i);
    const rndcmd_ptr = wasmInstance.getRenderCommandPtr(child_ptr);
    const renderCmd = readRenderCommand(rndcmd_ptr, layout);

    if (renderCmd.elemType !== COMPONENT_TYPES.INTERSECTION) {
      console.error(
        "Virtualized element must contain only intersection elements",
      );
      return;
    }

    activeNodeIds.add(renderCmd.id);

    let element = createElementByType(renderCmd);

    if (!element) continue; // Skip if element creation failed

    // Set up the element
    setupElement(element, renderCmd);

    // Append to parent
    virtual.appendChild(element);
    observedSections.set(renderCmd.id, {
      renderCmd,
      treeNodePtr: child_ptr,
    });
  }
}

export let t1 = 0,
  t2 = 0,
  t3 = 0,
  t4 = 0,
  t5 = 0,
  t6 = 0,
  t7 = 0,
  t8 = 0;

export function resetTimers() {
  t1 = 0;
  t2 = 0;
  t3 = 0;
  t4 = 0;
  t5 = 0;
  t6 = 0;
  t7 = 0;
  t8 = 0;
  tStyle = 0;
  tRegistry = 0;
}

function invokeCallback(callback_hash) {
  if (callback_hash === 0) return;
  wasmInstance.invokeHooksErasedCallback(callback_hash);
}

const LAYER_ROOTS = {
  0: null, // LAYER_NONE — normal placement
  1: "layer-tooltip",
  2: "layer-popover",
  3: "layer-modal",
  4: "layer-toast",
};

function getLayerRoot(layerKind) {
  if (!layerKind) return null;
  const id = LAYER_ROOTS[layerKind];
  return id ? document.getElementById(id) : null;
}

/**
 * The element to insert the sibling before `from` ahead of: the first sibling
 * from `from` on that has an element in `parent`. Siblings are placed last
 * to first, so those after are already in place; one with no element (a
 * `Null()` placeholder) or in another parent (a layer) is passed over, or
 * what comes before it would be put at the end.
 */
function getValidAnchor(parent, uinodes, from) {
  for (let j = from; j < uinodes.length; j++) {
    const nextId = uinodes[j][0]?.id;
    if (!nextId) continue;
    const candidate = document.getElementById(nextId);
    if (candidate && candidate.parentNode === parent) return candidate;
  }
  return null;
}

/**
 * Puts `fresh` where the prerendered element `prerendered` is, with the
 * prerendered element's vapor children (those still to be taken over), what
 * a visitor typed into it before the app loaded, and focus.
 * @param {HTMLElement} prerendered
 * @param {HTMLElement} fresh
 */
function adoptPrerendered(prerendered, fresh) {
  for (const child of Array.from(prerendered.children)) {
    if (child.hasAttribute("data-vp")) fresh.appendChild(child);
  }
  if ((prerendered.tagName === "INPUT" || prerendered.tagName === "TEXTAREA") && prerendered.value && !fresh.value) {
    fresh.value = prerendered.value;
  }
  const focused = document.activeElement === prerendered;
  prerendered.replaceWith(fresh);
  if (focused) fresh.focus();
}

function placeElement(element, parent, anchor, uinode) {
  if (uinode.layer && uinode.layer > 0) {
    const layerRoot = getLayerRoot(uinode.layer);
    if (layerRoot) {
      element.dataset.layer = uinode.layer;
      if (element.parentNode !== layerRoot) {
        layerRoot.appendChild(element);
      }
      return;
    }
  }

  // Defensive: if anchor isn't actually in parent, just append
  if (anchor && anchor.parentNode !== parent) {
    anchor = null;
  }
  parent.insertBefore(element, anchor);
}
/**
 * Traverse and render the component tree
 * @param {HTMLElement} parent - The parent element html element
 * @param {HTMLElement} tree_node - The current tree node  *UINode
 * @param {Object} layout - The layout information
 */
export function traverseUINodes(parent, parentUINode) {
  if (!parent) return;

  const uinodes = [];

  // Collect children by walking the linked list - O(n)
  let childPtr = wasmInstance.getUINodeFirstChild(parentUINode);

  while (childPtr) {
    const uiNode = readUINode(childPtr);
    uinodes.push([uiNode, childPtr]);
    childPtr = wasmInstance.getUINodeNextSibling(childPtr);
  }

  for (let i = uinodes.length - 1; i >= 0; i--) {
    const uinode = uinodes[i][0];
    const child_ptr = uinodes[i][1];
    activeNodeIds.add(uinode.id);
    let element = null;

    if (uinode.isDirty) {
      element = document.getElementById(uinode.id);

      // The hooks changed: a new onMount to run, or the old one is gone (0).
      if (uinode.hooksChanged && uinode.onCallbacks[0] > 0) {
        debug("Hooks Change", uinode.id, uinode.hooksChanged);
        invokedHooks.set(uinode.onCallbacks[0], true);
      }

      if (element && state.initial_render) {
        // A prerendered element. It is built again exactly as without
        // prerendering, so it gets everything the runtime sets on creation
        // (input types, labels, roles), and takes the prerendered one's
        // place; its prerendered children move across and are taken over
        // the same way below. All of it happens before the next paint.
        const prerendered = element;
        element = createElementByType(uinode);
        if (!element) continue;
        setupElement(element, uinode);
        adoptPrerendered(prerendered, element);

        // Append to parent
        const anchor = getValidAnchor(parent, uinodes, i + 1);
        placeElement(element, parent, anchor, uinode);

        traverseUINodes(element, child_ptr);

        if (uinode.onCallbacks[0] > 0) {
          invokedHooks.set(uinode.onCallbacks[0], true);
        }

        invokeCallback(uinode.onCallbacks[1]);
      } else if (!element || state.initial_render) {
        // Create new element
        element = createElementByType(uinode);
        // t6 += performance.now() - s;

        if (!element) continue; // Skip if element creation failed

        // Set up the element
        setupElement(element, uinode);
        // t5 += performance.now() - s;

        // Append to parent
        const anchor = getValidAnchor(parent, uinodes, i + 1);
        placeElement(element, parent, anchor, uinode);

        traverseUINodes(element, child_ptr);

        if (uinode.onCallbacks[0] > 0) {
          invokedHooks.set(uinode.onCallbacks[0], true);
        }

        invokeCallback(uinode.onCallbacks[1]);
      } else {
        // Update existing element
        updateElement(element, uinode);
        const node_info = domNodeRegistry.get(uinode.id);
        if (node_info !== undefined) {
          domNodeRegistry.set(uinode.id, {
            elementType: uinode.elemType,
            node_ptr: uinode.offset,
            domNode: element,
            exitAnimationId: uinode.exitAnimationId,
            destroyId:
              uinode.hooks.destroyId > 0 ? uinode.hooks.destroyId : null,
            hash: uinode.hash,
            destroy_hash: uinode.onCallbacks[2],
          });
        }

        if (uinode.layer && uinode.layer > 0) {
          // Layered node: make sure it's in the right layer root, skip sibling logic
          const layerRoot = getLayerRoot(uinode.layer);
          if (layerRoot && element.parentNode !== layerRoot) {
            element.dataset.layer = uinode.layer;
            layerRoot.appendChild(element);
          }
        } else {
          // Normal node: reposition within parent if needed
          const anchor = getValidAnchor(parent, uinodes, i + 1);

          let actualNextSibling = element.nextSibling;
          while (actualNextSibling?.dataset?.removing) {
            actualNextSibling = actualNextSibling.nextSibling;
          }

          if (element.parentNode !== parent || actualNextSibling !== anchor) {
            parent.insertBefore(element, anchor);
          }
        }

        // Process children
        traverseUINodes(element, child_ptr);

        invokeCallback(uinode.onCallbacks[1]);
      }
    } else {
      const node_info = domNodeRegistry.get(uinode.id);
      if (node_info !== undefined) {
        node_info.node_ptr = uinode.offset;
        node_info.destroy_hash = uinode.onCallbacks[2];
        domNodeRegistry.set(uinode.id, node_info);
      }

      // Element is not dirty, just process its children
      const element = document.getElementById(uinode.id);
      traverseUINodes(element, child_ptr);
    }
  }
}

// Every render builds new UINodes in a fresh frame arena, and the arena two
// renders back is reused. A render with nothing dirty skips traverseUINodes,
// so walk the tree anyway and point each registry entry at its current node;
// otherwise an event (a mouseover on load, say) hands wasm a freed node.
export function refreshNodePointers(parentUINode) {
  let childPtr = wasmInstance.getUINodeFirstChild(parentUINode);
  while (childPtr) {
    const uinode = readUINode(childPtr);
    const node_info = domNodeRegistry.get(uinode.id);
    if (node_info !== undefined) {
      node_info.node_ptr = uinode.offset;
      node_info.destroy_hash = uinode.onCallbacks[2];
    }
    refreshNodePointers(childPtr);
    childPtr = wasmInstance.getUINodeNextSibling(childPtr);
  }
}

export function traverseRemove(parent, tree_node, layout) {
  debug("traverseRemove", parent, tree_node, layout);
  if (!parent) return;

  const children_count = wasmInstance.getTreeNodeChildrenCount(tree_node);

  for (let i = 0; i < children_count; i++) {
    const child_ptr = wasmInstance.getTreeNodeChild(tree_node, i);
    const rndcmd_ptr = wasmInstance.getRenderCommandPtr(child_ptr);
    const renderCmd = readRenderCommand(rndcmd_ptr, layout);

    if (renderCmd.isDirty) {
      const node = domNodeRegistry.get(renderCmd.id);
      const el = node.domNode;
      domNodeRegistry.delete(renderCmd.id);
      pureNodeRegistry.delete(renderCmd.id);
      el.replaceWith(...Array.from(el.childNodes));
      wasmInstance.setDirtyToFalse(renderCmd.nodePtr);
    }
  }
}
