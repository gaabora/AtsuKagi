<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { onMount } from "svelte";
  import { listen, send, sendResult, type ResultUse } from "./host.ts";
  import { icons, lineIcons } from "./icons.ts";
  import { cropFor, modeOf, modesOf, type AreaMode, type Frame } from "./model/frame.ts";
  import { pushed, redone, startHistory, undone } from "./model/history.ts";
  import { shortcutKey } from "./model/keys.ts";
  import { emptyPicture, exportArea, fitZoom, withChanged, withoutShape, withShape, zoomStep, type Picture } from "./model/picture.ts";
  import { colors, defaultStyle, fontSizeFor, moved, restyled, sizes, type Point, type Style, type TextShape, type Tool } from "./model/shapes.ts";
  import { newId, PictureView, renderPicture, TEXT_FONT, TEXT_LINE_HEIGHT } from "./view.ts";

  // The screenshot editor: a toolbar, the picture with its shapes (view.ts), and a line with the size and the zoom.
  // Haribol! sends one picture ("picture"). The result goes back as a PNG at the full size of the picture.
  type TextEdit = { token: number; id: string | null; x: number; y: number; fontSize: number; color: string; value: string };
  const tools: { value: Tool; label: string; path: string }[] = [
    { value: "select", label: "Select, move, resize (V)", path: icons.select },
    { value: "arrow", label: "Arrow (A)", path: icons.arrow },
    { value: "rect", label: "Frame (R)", path: icons.rect },
    { value: "text", label: "Text (T)", path: icons.text },
    { value: "step", label: "Step number (N)", path: icons.step },
    { value: "marker", label: "Highlighter (M). Shift: a straight line", path: icons.marker },
    { value: "cover", label: "Cover block for passwords (B)", path: icons.cover },
    { value: "crop", label: "Crop (C)", path: icons.crop },
  ];
  const toolKeys: Record<string, Tool> = { v: "select", a: "arrow", r: "rect", t: "text", n: "step", m: "marker", b: "cover", c: "crop" };
  const sizeOptions = sizes.map((size, idx) => ({ value: `${size}`, label: ["Thin", "Medium", "Thick"][idx], path: lineIcons[idx] }));
  const zoomOptions = [{ value: "fit", label: "Fit the window (Ctrl+0)", path: icons.fit }, { value: "actual", label: "100 % (Ctrl+1)", text: "1:1" }];
  const areaLooks: Record<AreaMode, { label: string; path: string }> = {
    chosen: { label: "The part of the screenshot", path: icons.areaChosen },
    window: { label: "The window", path: icons.areaWindow },
    monitor: { label: "The monitor", path: icons.areaMonitor },
    screen: { label: "The whole screen. The crop tool (C) then takes a new region", path: icons.areaScreen },
  };
  const colorNames: Record<string, string> = { "#e5484d": "Red", "#f76b15": "Orange", "#ffc53d": "Yellow", "#30a46c": "Green", "#3e63dd": "Blue", "#ffffff": "White", "#111111": "Black" };

  let history = $state.raw(startHistory<Picture>(emptyPicture));
  let tool = $state<Tool>("arrow");
  let style = $state.raw<Style>(defaultStyle);
  let selectedId = $state<string | null>(null);
  let image = $state.raw<HTMLImageElement | null>(null);
  /** The id of the clipboard entry of the picture. */
  let entryId = $state("");
  /** Set while Haribol! still has the full picture of the screen: the picture is that full picture, and the screenshot is a crop of it. */
  let frame = $state.raw<Frame | null>(null);
  let zoomMode = $state<"fit" | "actual" | "custom">("fit");
  let customZoom = $state(1);
  let room = $state({ width: 0, height: 0 });
  let textEdit = $state<TextEdit | null>(null);
  let notice = $state("");
  let viewport = $state<HTMLDivElement>();
  let canvasHolder = $state<HTMLDivElement>();
  let view: PictureView | undefined;
  let shownImage: HTMLImageElement | null = null;
  let noticeTimer = 0;
  let tokens = 0;

  const picture = $derived(history.present);
  const imageSize = $derived({ width: image?.naturalWidth ?? 0, height: image?.naturalHeight ?? 0 });
  const area = $derived(exportArea(picture, imageSize));
  const zoom = $derived(zoomMode === "fit" ? fitZoom(room, area) : zoomMode === "actual" ? 1 : customZoom);
  const selected = $derived(picture.shapes.find(shape => shape.id === selectedId));
  const areaOptions = $derived(frame && image ? modesOf(frame, imageSize).map(mode => ({ value: mode, ...areaLooks[mode] })) : []);
  const areaMode = $derived(frame && image ? modeOf(picture.crop, frame, imageSize) : null);

  onMount(() => {
    view = new PictureView(canvasHolder!, { change: apply, select, editText: startText });
    const observer = new ResizeObserver(() => room = { width: viewport!.clientWidth - 32, height: viewport!.clientHeight - 32 });
    observer.observe(viewport!);
    // A listener of Svelte for the wheel cannot stop the scroll.
    viewport!.addEventListener("wheel", onWheel, { passive: false });
    listen(message => {
      if (message.type === "picture") loadPicture(message.id, message.url, message.frame);
      else if (message.type === "clear") reset();
      else if (message.type === "notice") showNotice(message.text);
    });
    send({ type: "ready" });
    return () => { observer.disconnect(); view?.destroy(); };
  });

  $effect(() => {
    const state = { picture, tool, style, selectedId, zoom, hiddenId: textEdit?.id ?? null };
    if (!view) return;
    if (shownImage !== image) { shownImage = image; view.setImage(image); }
    view.update(state);
  });

  /** The same entry again keeps the shapes: the user closed the window and opened it again. */
  function loadPicture(id: string, url: string, nextFrame?: Frame): void {
    if (image && id === entryId) return;
    const next = new Image();
    next.onload = () => {
      reset(); entryId = id; image = next; frame = nextFrame ?? null;
      // The full picture of the screen starts with the screenshot as its crop. This first crop is not a step of the undo history.
      if (nextFrame) history = startHistory<Picture>({ shapes: [], crop: cropFor("chosen", nextFrame, { width: next.naturalWidth, height: next.naturalHeight }) ?? null });
    };
    next.src = url;
  }

  /** Changes the part of the screen that the result has. The shapes stay at their places on the screen. */
  function setArea(mode: AreaMode): void {
    if (!frame || !image) return;
    commitText();
    const crop = cropFor(mode, frame, imageSize);
    if (crop !== undefined) apply({ ...picture, crop });
  }

  function reset(): void {
    history = startHistory<Picture>(emptyPicture);
    image = null; entryId = ""; frame = null; selectedId = null; textEdit = null; zoomMode = "fit"; tool = "arrow";
  }

  function showNotice(text: string): void {
    notice = text;
    clearTimeout(noticeTimer);
    noticeTimer = window.setTimeout(() => notice = "", 3000);
  }

  function apply(next: Picture, selectId?: string | null, nextTool?: Tool): void {
    history = pushed(history, next);
    if (selectId !== undefined) selectedId = selectId;
    if (nextTool) tool = nextTool;
  }

  /** The toolbar shows the color and the line width of the selected shape. */
  function select(id: string | null): void {
    selectedId = id;
    const shape = picture.shapes.find(entry => entry.id === id);
    if (shape) style = { color: shape.color, size: shape.size };
  }

  function setStyle(change: Partial<Style>): void {
    style = { ...style, ...change };
    if (textEdit) textEdit = { ...textEdit, color: style.color, fontSize: fontSizeFor(style.size) };
    else if (selected) apply(withChanged(picture, restyled(selected, change)));
  }

  function setTool(next: Tool): void {
    commitText();
    tool = next;
    if (next !== "select") selectedId = null;
  }

  function undo(): void { commitText(); history = undone(history); }
  function redo(): void { commitText(); history = redone(history); }
  function removeSelected(): void { if (selected) apply(withoutShape(picture, selected.id), null); }

  function startText(shape: TextShape | null, at: Point): void {
    commitText();
    tokens += 1;
    const fontSize = shape?.fontSize ?? fontSizeFor(style.size);
    // A new text starts with its first line at the pointer.
    textEdit = shape ? { token: tokens, id: shape.id, x: shape.x, y: shape.y, fontSize, color: shape.color, value: shape.text } : { token: tokens, id: null, x: at.x, y: at.y - fontSize * TEXT_LINE_HEIGHT / 2, fontSize, color: style.color, value: "" };
    selectedId = null;
  }

  /** Stores the text that the user types. An empty text removes its shape. */
  function commitText(): void {
    const edit = textEdit;
    if (!edit) return;
    textEdit = null;
    const value = edit.value.trimEnd();
    const old = picture.shapes.find(shape => shape.id === edit.id);
    if (old?.kind === "text") {
      if (value !== old.text) apply(value ? withChanged(picture, { ...old, text: value }) : withoutShape(picture, old.id), value ? old.id : null);
    } else if (value) {
      const shape: TextShape = { id: newId(), kind: "text", color: edit.color, size: style.size, x: edit.x, y: edit.y, text: value, fontSize: edit.fontSize };
      apply(withShape(picture, shape), shape.id);
    }
  }

  function setZoom(next: number): void { customZoom = next; zoomMode = "custom"; }

  function onWheel(event: WheelEvent): void {
    if (!event.ctrlKey || !image) return;
    event.preventDefault();
    setZoom(zoomStep(zoom, event.deltaY < 0));
  }

  function finish(use: ResultUse): void {
    if (!image) return;
    commitText();
    sendResult(use, renderPicture(history.present, image).toDataURL("image/png"));
    // Haribol! stores the result and closes the window. The next picture starts new.
    if (use === "done") reset();
  }

  function onKey(event: KeyboardEvent): void {
    if (event.target instanceof HTMLTextAreaElement) return;
    const ctrl = event.ctrlKey || event.metaKey, key = shortcutKey(event.key, event.code);
    const used = () => event.preventDefault();
    if (ctrl && key === "z") { if (event.shiftKey) redo(); else undo(); return used(); }
    if (ctrl && key === "y") { redo(); return used(); }
    if (ctrl && key === "c") { finish("copy"); return used(); }
    if (ctrl && key === "s") { finish("saveAs"); return used(); }
    if (ctrl && key === "enter") { finish("done"); return used(); }
    if (ctrl && key === "0") { zoomMode = "fit"; return used(); }
    if (ctrl && key === "1") { zoomMode = "actual"; return used(); }
    if (ctrl || event.altKey) return;
    if (key === "delete" || key === "backspace") { removeSelected(); return used(); }
    if (key === "escape") { if (selectedId) selectedId = null; else if (tool !== "select") tool = "select"; else send({ type: "close" }); return used(); }
    if (selected && key.startsWith("arrow")) {
      const step = event.shiftKey ? 10 : 1;
      apply(withChanged(picture, moved(selected, key === "arrowleft" ? -step : key === "arrowright" ? step : 0, key === "arrowup" ? -step : key === "arrowdown" ? step : 0)));
      return used();
    }
    if (toolKeys[key]) { setTool(toolKeys[key]); used(); }
  }

  function onTextKey(event: KeyboardEvent): void {
    if (event.key === "Escape") { textEdit = null; event.preventDefault(); }
    else if (event.key === "Enter" && (event.ctrlKey || event.metaKey)) { commitText(); event.preventDefault(); }
  }

  /** The browser moves the focus after a pointer press, so the text box takes it one frame later. */
  function focusLater(element: HTMLTextAreaElement): void {
    requestAnimationFrame(() => element.focus());
  }
</script>

<svelte:window onkeydown={onKey} />

<div class="editor">
  <div class="toolbar" role="toolbar" aria-label="Editor tools">
    <SegmentedControl label="Tool" options={tools} value={tool} toolbar arrowKeys={false} onChange={setTool} />
    <div class="colors" role="group" aria-label="Color">
      {#each colors as color (color)}
        <button type="button" class="swatch" title={colorNames[color]} aria-label={colorNames[color]} aria-pressed={style.color === color} style:--swatch={color} onclick={() => setStyle({ color })}></button>
      {/each}
    </div>
    <SegmentedControl label="Line width" options={sizeOptions} value={`${style.size}`} toolbar arrowKeys={false} onChange={value => setStyle({ size: Number(value) })} />
    <span class="group">
      <Button variant="icon" filled={false} label="Undo (Ctrl+Z)" disabled={!history.past.length} onclick={undo}><Icon path={icons.undo} size={18} /></Button>
      <Button variant="icon" filled={false} label="Redo (Ctrl+Y)" disabled={!history.future.length} onclick={redo}><Icon path={icons.redo} size={18} /></Button>
      <Button variant="icon" filled={false} label="Delete the selected shape (Del)" disabled={!selected} onclick={removeSelected}><Icon path={icons.remove} size={18} /></Button>
      {#if picture.crop}<Button variant="icon" filled={false} label="Remove the crop" onclick={() => apply({ ...picture, crop: null })}><Icon path={icons.noCrop} size={18} /></Button>{/if}
    </span>
    {#if areaOptions.length > 1}<SegmentedControl label="Part of the screen" options={areaOptions} value={areaMode} toolbar arrowKeys={false} onChange={setArea} />{/if}
    <span class="space"></span>
    <SegmentedControl label="Zoom" options={zoomOptions} value={zoomMode === "custom" ? null : zoomMode} toolbar arrowKeys={false} onChange={value => zoomMode = value === "actual" ? "actual" : "fit"} />
    <span class="group">
      <Button variant="icon" filled={false} label="Copy the result (Ctrl+C)" disabled={!image} onclick={() => finish("copy")}><Icon path={icons.copy} size={18} /></Button>
      <Button variant="icon" filled={false} label="Save as a file (Ctrl+S)" disabled={!image} onclick={() => finish("saveAs")}><Icon path={icons.save} size={18} /></Button>
    </span>
    <Button tone="primary" title="Store the result in the clipboard history and close (Ctrl+Enter)" disabled={!image} onclick={() => finish("done")}><Icon path={icons.done} size={16} />Done</Button>
  </div>

  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="viewport" bind:this={viewport} onpointerdown={event => { if (event.target === viewport) { commitText(); selectedId = null; } }}>
    <div class="sheet" class:empty={!image}>
      <!-- Konva empties its holder, so the text box is next to it, not in it. -->
      <div bind:this={canvasHolder}></div>
      <!-- The values are read through "edit", because the text box can still read them in the moment it goes away. -->
      {#if textEdit}
        {@const edit = textEdit}
        {#key edit.token}
          <textarea class="text-box" spellcheck="false" aria-label="Text on the picture" value={edit.value} oninput={event => { if (textEdit?.token === edit.token) textEdit.value = event.currentTarget.value; }} use:focusLater onkeydown={onTextKey} onblur={() => { if (textEdit?.token === edit.token) commitText(); }} onpointerdown={event => event.stopPropagation()}
            style:left={`${(edit.x - area.x) * zoom}px`} style:top={`${(edit.y - area.y) * zoom}px`} style:font={`bold ${edit.fontSize * zoom}px/${TEXT_LINE_HEIGHT} ${TEXT_FONT}`} style:color={edit.color}></textarea>
        {/key}
      {/if}
    </div>
    {#if !image}<p class="hint">Choose Edit for a picture in the clipboard panel, or take a screenshot.</p>{/if}
  </div>

  <div class="status">
    {#if image}<span>{area.width} x {area.height}</span><span>{Math.round(zoom * 100)} %</span>{/if}
    {#if textEdit}<span>Ctrl+Enter or a click outside stores the text, Esc cancels</span>{/if}
    <span class="space"></span>
    <span class="notice" role="status">{notice}</span>
  </div>
</div>

<style>
  .editor { display: flex; flex-direction: column; height: 100vh; background: var(--karatala-color-background); }
  .toolbar { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 12px; padding: 8px 10px; background: var(--karatala-color-surface); }
  .group { display: inline-flex; align-items: center; gap: 2px; }
  .space { flex: 1; }
  .colors { display: inline-flex; align-items: center; gap: 4px; }
  .swatch { width: 20px; height: 20px; padding: 0; border: 0; border-radius: 50%; background: var(--swatch); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--karatala-color-text) 35%, transparent); cursor: pointer; }
  .swatch[aria-pressed="true"] { box-shadow: 0 0 0 2px var(--karatala-color-surface), 0 0 0 4px var(--karatala-color-accent); }
  .swatch:focus-visible { outline: 2px solid var(--karatala-color-accent); outline-offset: 3px; }
  /* margin: auto keeps a small picture in the middle and lets a large one scroll from its first pixel. */
  .viewport { position: relative; display: flex; flex: 1; min-height: 0; overflow: auto; padding: 16px; }
  .sheet { position: relative; flex: none; margin: auto; box-shadow: 0 2px 12px rgb(0 0 0 / 0.5); line-height: 0; }
  .sheet.empty { visibility: hidden; }
  .hint { position: absolute; inset: 0; display: grid; place-items: center; margin: 0; color: var(--karatala-color-muted); pointer-events: none; }
  /* The doubled class wins over the text field look of the shared controls: the picture stays visible under the text. */
  .sheet .text-box.text-box { position: absolute; box-shadow: none; min-height: 0; height: auto; z-index: 1; min-width: 2ch; margin: -3px 0 0 -3px; padding: 2px; border: 1px dashed var(--karatala-color-accent); border-radius: 2px; outline: 0; background: rgb(0 0 0 / 0.25); resize: none; overflow: hidden; white-space: pre; field-sizing: content; }
  .status { display: flex; align-items: center; gap: 14px; padding: 3px 10px; background: var(--karatala-color-surface); color: var(--karatala-color-muted); font-size: var(--ui-font-small); min-height: 22px; }
  .notice { color: var(--karatala-color-text); }
</style>
