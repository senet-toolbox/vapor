/** Reading UINodes and strings out of wasm memory. */
import { COMPONENT_TYPES } from "./traversal.js";
import { wasmInstance } from "./runtime.js";
import { styleClassCache } from "./styling.js";

// Where each field is in a UINode, in the order of `ui_node_layout_info` in
// vapor.zig.
const layoutFields = [
  "size",
  "type",
  "text",
  "href",
  "id",
  "index",
  "className",
  "key",
  "styleChanged",
  "propsChanged",
  "dirty",
  "hooks",
  "styleHash",
  "accessibility",
  "onCallbacks",
  "hooksChanged",
  "morph",
  "layer",
  "subtreeDirty",
  "childrenChanged",
  "firstChild",
  "nextSibling",
  "inlineStyle",
  "ariaLabel",
  "aria",
  "attributes",
  "attributeSize",
  "attributeName",
  "attributeValue",
];
const at = Object.fromEntries(layoutFields.map((name) => [name, 0]));

/** Takes in `ui_node_layout_info`, once, before anything is read. */
export function readNodeLayout(ptr) {
  refreshMemory();
  for (const [i, name] of layoutFields.entries()) at[name] = words[(ptr >>> 2) + i];
}

// Memory as bytes and as u32s. Growing it detaches these, which makes them
// empty, so every function here looks (`refreshMemory`) before it reads.
let bytes = new Uint8Array(0);
let words = new Uint32Array(0);

function refreshMemory() {
  if (bytes.length !== 0) return;
  bytes = new Uint8Array(wasmInstance.memory.buffer);
  words = new Uint32Array(wasmInstance.memory.buffer);
}

/** Whether a node, or anything under it, is to be updated or placed. */
export function nodeChanged(node) {
  refreshMemory();
  return bytes[node + at.dirty] !== 0 || bytes[node + at.subtreeDirty] !== 0;
}

/** Whether children were added to a node, taken from it or moved in it. */
export function childrenChanged(node) {
  refreshMemory();
  return bytes[node + at.childrenChanged] !== 0;
}

/** The children of a node, first to last. */
export function readChildren(node) {
  refreshMemory();
  const children = [];
  for (let child = words[(node + at.firstChild) >>> 2]; child !== 0; child = words[(child + at.nextSibling) >>> 2]) {
    children.push(child);
  }
  return children;
}

/** The slice (`[]const u8`, or an optional one) at `ptr`, or null. */
function readSlice(ptr) {
  refreshMemory();
  const start = words[ptr >>> 2];
  return start === 0 ? null : readWasmString(start, words[(ptr >>> 2) + 1]);
}

/** A node's id. */
export function readNodeId(node) {
  return readSlice(node + at.id) ?? "";
}

/** A node's `.inlineStyle`, or null. */
export function readInlineStyle(node) {
  return readSlice(node + at.inlineStyle);
}

/** A node's own label (a button's or link's `aria_label`), or null. */
export function readAriaLabel(node) {
  return readSlice(node + at.ariaLabel);
}

/** Whether a node has ARIA attributes, which wasm has to write out. */
export function hasAria(node) {
  refreshMemory();
  return words[(node + at.aria) >>> 2] !== 0;
}

// Attribute names by where they are, for the traversal going on: an app has a
// few, each in one place, and elements by the thousand that carry them.
const attributeNames = new Map();

export function forgetAttributeNames() {
  attributeNames.clear();
}

/** Calls `use(name, value)` with each `.attribute` of a node. */
export function readAttributes(node, use) {
  refreshMemory();
  const list = words[(node + at.attributes) >>> 2];
  if (list === 0) return;
  const count = words[(node + at.attributes + 4) >>> 2];
  for (let i = 0; i < count; i++) {
    const attribute = list + i * at.attributeSize;
    const start = words[(attribute + at.attributeName) >>> 2];
    const length = words[((attribute + at.attributeName) >>> 2) + 1];
    let name = attributeNames.get(start);
    if (name === undefined || name.length !== length) {
      name = readWasmString(start, length);
      attributeNames.set(start, name);
    }
    use(name, readSlice(attribute + at.attributeValue) ?? "");
  }
}

function typeTable(...types) {
  const table = new Uint8Array(256);
  for (const type of types) table[type] = 1;
  return table;
}

// Which types have a text, and which a link; made on first use, since
// `COMPONENT_TYPES` is in a module that imports this one.
let withText = null;
let withHref = null;

/**
 * Reads a node. One that isn't dirty has nothing to update, so only its
 * identity and its layer are read.
 */
export function readUINode(offset) {
  refreshMemory();

  if (bytes[offset + at.dirty] === 0) {
    return { id: readNodeId(offset), isDirty: false, offset, layer: bytes[offset + at.layer] };
  }

  withText ??= typeTable(
    COMPONENT_TYPES.TEXT, COMPONENT_TYPES.LABEL, COMPONENT_TYPES.HEADING, COMPONENT_TYPES.ALLOC_TEXT,
    COMPONENT_TYPES.HEADER, COMPONENT_TYPES.TEXT_AREA, COMPONENT_TYPES.TEXT_FIELD, COMPONENT_TYPES.CODE,
    COMPONENT_TYPES.SVG, COMPONENT_TYPES.HTML_TEXT,
  );
  withHref ??= typeTable(
    COMPONENT_TYPES.LINK, COMPONENT_TYPES.REDIRECT_LINK, COMPONENT_TYPES.EMBEDLINK, COMPONENT_TYPES.EMBEDICON,
    COMPONENT_TYPES.IMAGE, COMPONENT_TYPES.GRAPHIC, COMPONENT_TYPES.ICON, COMPONENT_TYPES.IFRAME,
  );

  const elemType = bytes[offset + at.type];
  const text = withText[elemType] === 1 ? (offset + at.text) >>> 2 : 0;
  const href = withHref[elemType] === 1 ? (offset + at.href) >>> 2 : 0;
  const textPtr = text === 0 ? 0 : words[text];
  const hrefPtr = href === 0 ? 0 : words[href];
  const key = (offset + at.key) >>> 2;
  const callbacks = (offset + at.onCallbacks) >>> 2;

  let styleId = "";
  const styleHash = words[(offset + at.styleHash) >>> 2];
  if (styleHash !== 0) {
    styleId = styleClassCache.get(styleHash);
    if (styleId === undefined) {
      styleId = readSlice(offset + at.className) ?? "";
      styleClassCache.set(styleHash, styleId);
    }
  }

  return {
    id: readNodeId(offset),
    elemType,
    textPtr,
    textLen: textPtr === 0 ? 0 : words[text + 1],
    hrefPtr,
    hrefLen: hrefPtr === 0 ? 0 : words[href + 1],
    offset,
    styleId,
    isDirty: true,
    changedStyle: bytes[offset + at.styleChanged],
    changedProps: bytes[offset + at.propsChanged],
    // The key's two halves; see `KeyGenerator` in key.zig.
    hash: words[key],
    hashHigh: words[key + 1],
    accessibility: bytes[offset + at.accessibility],
    onMount: words[callbacks],
    onUpdate: words[callbacks + 1],
    onDestroy: words[callbacks + 2],
    hooksChanged: bytes[offset + at.hooksChanged],
    morph: bytes[offset + at.morph] !== 0,
    layer: bytes[offset + at.layer],
  };
}

const textDecoder = new TextDecoder();

export function readWasmString(ptr, len) {
  if (len === 0) return "";
  refreshMemory();
  // Ids and labels, most of what is read, are a few ASCII characters: calling
  // the decoder takes longer than reading those here.
  if (len <= 24) {
    let text = "";
    for (let i = ptr >>> 0, end = i + len; i < end; i++) {
      const byte = bytes[i];
      if (byte > 127) return textDecoder.decode(bytes.subarray(ptr >>> 0, end));
      text += String.fromCharCode(byte);
    }
    return text;
  }
  return textDecoder.decode(bytes.subarray(ptr >>> 0, (ptr >>> 0) + len));
}
