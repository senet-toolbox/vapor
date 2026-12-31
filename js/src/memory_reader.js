/** Reading render commands, UINodes and strings out of wasm memory. */
import { COMPONENT_TYPES } from "./traversal.js";
import { uiNodeLayoutInfo, layoutInfo, wasmInstance } from "./runtime.js";
import { styleClassCache } from "./styling.js";

// Function to read a RenderCommand from memory
// Essentially we are just reading out a giant memory file and using alignment
// and ptr to access the data then we convert the values to readable js values
export function readRenderCommand(offset, layout) {
  const view = new DataView(
    wasmInstance.memory.buffer,
    offset,
    layoutInfo.renderCommandSize,
  );

  let css = "";
  let keyFrames = "";
  let styleId = "";
  let id = "";
  let btnId = 0;
  let hoverCss = "";
  let focusCss = "";
  let focusWithinCss = "";
  let tooltipCss = "";
  let tooltipTitle = "";
  let exitAnimationId = null;

  const elemType = view.getUint8(layoutInfo.elemTypeOffset);

  const nodePtr = view.getUint32(layoutInfo.nodePtrOffset, true);
  const isDirty = wasmInstance.getDirtyValue(nodePtr);

  // For text, you need to handle the string slice differently
  const textPtr = view.getUint32(layoutInfo.textPtrOffset, true);
  const textLen = view.getUint32(layoutInfo.textPtrOffset + 4, true);

  const hrefPtr = view.getUint32(layoutInfo.hrefPtrOffset, true);
  const hrefLen = view.getUint32(layoutInfo.hrefPtrOffset + 4, true);
  const hasChildren = view.getUint8(layoutInfo.hasChildrenOffset, true);

  const idPtr = view.getUint32(layoutInfo.idPtrOffset, true);
  const idLen = view.getUint32(layoutInfo.idPtrOffset + 4, true);
  id = idPtr ? readWasmString(idPtr, idLen) : "";
  const index = view.getUint32(layoutInfo.indexOffset, true);
  let hooks = {};
  let changedStyle = 0;
  let changedProps = 0;

  if (isDirty) {
    changedStyle = view.getUint8(layoutInfo.styleChangedOffset, true);
    changedProps = view.getUint8(layoutInfo.propsChangedOffset, true);
    hooks = {
      createdId: view.getUint32(layoutInfo.hooksOffset, true),
      mountedId: view.getUint32(layoutInfo.hooksOffset + 4, true),
      updatedId: view.getUint32(layoutInfo.hooksOffset + 8, true),
      destroyId: view.getUint32(layoutInfo.hooksOffset + 12, true),
    };

    // 1. Get the offset of the classname's POINTER from our new layout object.
    const classnamePtrOffset = layoutInfo.classnamePtrOffset;

    // 2. Read the actual pointer value from the RenderCommand struct.
    const classnamePtr = view.getUint32(classnamePtrOffset, true);

    // 3. If the pointer is not null, read the length and then the string.
    if (classnamePtr) {
      // The length is ALWAYS 4 bytes after the pointer for a slice.
      const classnameLen = view.getUint32(classnamePtrOffset + 4, true);

      const classname = readWasmString(classnamePtr, classnameLen);
      styleId = classname;
    }
  }

  const stateType = view.getUint32(layoutInfo.renderTypeOffset, true);

  const props = {
    css,
    hoverCss,
    focusCss,
    focusWithinCss,
    btnId,
    keyFrames,
    textPtr,
    textLen,
    tooltipCss,
    tooltipTitle,
    hasChildren,
    hrefPtr,
    hrefLen,
  };

  return {
    elemType,
    props,
    id,
    index,
    hooks,
    nodePtr,
    exitAnimationId,
    styleId,
    isDirty,
    stateType,
    changedStyle,
    changedProps,
    // ... other fields
  };
}

let memoryView = null;

let memoryBuffer = null;

function getMemoryView() {
  // Only recreate if buffer changed (after memory growth)
  if (memoryBuffer !== wasmInstance.memory.buffer) {
    memoryBuffer = wasmInstance.memory.buffer;
    memoryView = new DataView(memoryBuffer);
  }
  return memoryView;
}

/** Whether a node, or anything under it, is to be updated or placed. */
export function nodeChanged(offset) {
  const view = getMemoryView();
  return (
    view.getUint8(offset + uiNodeLayoutInfo.dirtyOffset) !== 0 ||
    view.getUint8(offset + uiNodeLayoutInfo.subtreeDirtyOffset) !== 0
  );
}

/** Whether children were added to a node, taken from it or moved in it. */
export function childrenChanged(offset) {
  return getMemoryView().getUint8(offset + uiNodeLayoutInfo.childrenChangedOffset) !== 0;
}

/** A node's id. */
export function readNodeId(offset) {
  const view = getMemoryView();
  const ptr = view.getUint32(offset + uiNodeLayoutInfo.idPtrOffset, true);
  return ptr ? readWasmString(ptr, view.getUint32(offset + uiNodeLayoutInfo.idPtrOffset + 4, true)) : "";
}

/**
 * Reads a node. One that isn't dirty has nothing to update, so only its
 * identity and its layer are read.
 */
export function readUINode(offset) {
  const view = getMemoryView();

  if (!view.getUint8(offset + uiNodeLayoutInfo.dirtyOffset)) {
    return {
      id: readNodeId(offset),
      isDirty: false,
      offset,
      layer: view.getUint8(offset + uiNodeLayoutInfo.layerOffset),
    };
  }

  const onCallbacksOffsetMount = view.getUint32(
    offset + uiNodeLayoutInfo.onCallbacksOffset,
    true,
  );

  const onCallbacksOffsetUpdate = view.getUint32(
    offset + uiNodeLayoutInfo.onCallbacksOffset + 4,
    true,
  );

  const onCallbacksOffsetDestroy = view.getUint32(
    offset + uiNodeLayoutInfo.onCallbacksOffset + 8,
    true,
  );

  // Full read for dirty nodes
  const elemType = view.getUint8(offset + uiNodeLayoutInfo.elemTypeOffset);
  const index = view.getUint32(offset + uiNodeLayoutInfo.indexOffset, true);
  const id = readNodeId(offset);
  // The key's two halves; see `KeyGenerator` in key.zig.
  const hash = view.getUint32(offset + uiNodeLayoutInfo.hashOffset, true);
  const hashHigh = view.getUint32(offset + uiNodeLayoutInfo.hashOffset + 4, true);

  let textPtr = 0,
    textLen = 0;
  let hrefPtr = 0,
    hrefLen = 0;
  let hooks = {};

  if (
    elemType === COMPONENT_TYPES.TEXT ||
    elemType === COMPONENT_TYPES.LABEL ||
    elemType === COMPONENT_TYPES.HEADING ||
    elemType === COMPONENT_TYPES.ALLOC_TEXT ||
    elemType === COMPONENT_TYPES.HEADER ||
    elemType === COMPONENT_TYPES.TEXT_AREA ||
    elemType === COMPONENT_TYPES.TEXT_FIELD ||
    elemType === COMPONENT_TYPES.CODE ||
    elemType === COMPONENT_TYPES.SVG ||
    elemType === COMPONENT_TYPES.HTML_TEXT ||
    elemType === COMPONENT_TYPES.TEXT_AREA
  ) {
    textPtr = view.getUint32(offset + uiNodeLayoutInfo.textPtrOffset, true);
    textLen = view.getUint32(offset + uiNodeLayoutInfo.textPtrOffset + 4, true);
  }

  if (
    elemType === COMPONENT_TYPES.LINK ||
    elemType === COMPONENT_TYPES.REDIRECT_LINK ||
    elemType === COMPONENT_TYPES.EMBEDLINK ||
    elemType === COMPONENT_TYPES.EMBEDICON ||
    elemType === COMPONENT_TYPES.IMAGE ||
    elemType === COMPONENT_TYPES.GRAPHIC ||
    elemType === COMPONENT_TYPES.ICON ||
    elemType === COMPONENT_TYPES.IFRAME
  ) {
    hrefPtr = view.getUint32(offset + uiNodeLayoutInfo.hrefPtrOffset, true);
    hrefLen = view.getUint32(offset + uiNodeLayoutInfo.hrefPtrOffset + 4, true);
  }

  if (
    elemType === COMPONENT_TYPES.HOOKS ||
    elemType === COMPONENT_TYPES.HOOKS_CTX
  ) {
    hooks = {
      createdId: view.getUint32(offset + uiNodeLayoutInfo.hooksOffset, true),
      mountedId: view.getUint32(
        offset + uiNodeLayoutInfo.hooksOffset + 4,
        true,
      ),
      updatedId: view.getUint32(
        offset + uiNodeLayoutInfo.hooksOffset + 8,
        true,
      ),
      destroyId: view.getUint32(
        offset + uiNodeLayoutInfo.hooksOffset + 12,
        true,
      ),
    };
  }

  const style_hash = view.getUint32(
    offset + uiNodeLayoutInfo.styleHashOffset,
    true,
  );

  const accessibility = view.getUint8(
    offset + uiNodeLayoutInfo.accessibilityOffset,
    true,
  );

  // In hot path
  let styleId = "";
  if (style_hash) {
    styleId = styleClassCache.get(style_hash);
    if (styleId === undefined) {
      const classnamePtr = view.getUint32(
        offset + uiNodeLayoutInfo.classnamePtrOffset,
        true,
      );
      if (classnamePtr) {
        const classnameLen = view.getUint32(
          offset + uiNodeLayoutInfo.classnamePtrOffset + 4,
          true,
        );
        styleId = readWasmString(classnamePtr, classnameLen);
        styleClassCache.set(style_hash, styleId);
      }
    }
  }

  return {
    id,
    elemType,
    index,
    textPtr,
    textLen,
    hrefPtr,
    hrefLen,
    offset,
    styleId,
    isDirty: true,
    changedStyle: view.getUint8(offset + uiNodeLayoutInfo.styleChangedOffset),
    changedProps: view.getUint8(offset + uiNodeLayoutInfo.propsChangedOffset),
    hooks,
    hash,
    hashHigh,
    accessibility,
    onCallbacks: [
      onCallbacksOffsetMount >>> 0,
      onCallbacksOffsetUpdate >>> 0,
      onCallbacksOffsetDestroy >>> 0,
    ],
    hooksChanged: view.getUint8(offset + uiNodeLayoutInfo.hooksChangedOffset),
    morph:
      view.getUint8(offset + uiNodeLayoutInfo.morphOffset) > 0 ? true : false,
    layer: view.getUint8(offset + uiNodeLayoutInfo.layerOffset),
  };
}

const textDecoder = new TextDecoder();
let memoryBytes = null;

export function readWasmString(ptr, len) {
  if (len === 0) return "";
  if (memoryBytes?.buffer !== wasmInstance.memory.buffer) {
    memoryBytes = new Uint8Array(wasmInstance.memory.buffer);
  }
  // Ids and labels, most of what is read, are a few ASCII characters: calling
  // the decoder takes longer than reading those here.
  if (len <= 24) {
    let text = "";
    for (let i = ptr >>> 0, end = i + len; i < end; i++) {
      const byte = memoryBytes[i];
      if (byte > 127) return textDecoder.decode(memoryBytes.subarray(ptr >>> 0, end));
      text += String.fromCharCode(byte);
    }
    return text;
  }
  return textDecoder.decode(memoryBytes.subarray(ptr >>> 0, (ptr >>> 0) + len));
}
