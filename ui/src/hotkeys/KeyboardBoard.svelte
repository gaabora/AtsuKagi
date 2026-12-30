<script lang="ts" module>
  /**
   * The look of one key.
   * idle: a normal key. on: chosen or turned on (the accent color). held: held now or still held from the entry hotkey (an accent ring).
   * action: a key that does something; its group gives the tint. muted: a key that does nothing here, flat and quiet.
   */
  export type BoardKeyState = "idle" | "on" | "held" | "action" | "muted";
  /** Lets the user pull a key to another key with the mouse. The parent also needs a way for the keyboard. */
  export interface BoardDrag { canStart(entry: PickerKey): boolean; canDrop(entry: PickerKey): boolean; onDrop(from: PickerKey, to: PickerKey): void }
</script>

<script lang="ts">
  // One keyboard for the mini keyboard of the hotkey editor (KeyPicker.svelte) and for the hotkey mode menu.
  // Every row is 15 key units on a grid of quarter units, so the rows have even edges and the keys fill their places with equal gaps.
  // The parent gives the look of each key and, for the menu, the text inside it (face). Arrow keys are the parent's work.
  import type { Snippet } from "svelte";
  import { unitsOf, type PickerKey } from "./keyboard";

  let { rows, label, size = "small", stateOf, groupOf, pressedOf, disabledOf, tabKey, titleOf, ariaLabelOf, face, drag, onPress }: {
    rows: PickerKey[][];
    label: string;
    /** small: the mini keyboard of the editor. large: the mode menu, with the action name inside the key. */
    size?: "small" | "large";
    stateOf(entry: PickerKey): BoardKeyState;
    /** A color name for an action key: accent, blue, purple, orange or green. */
    groupOf?(entry: PickerKey): string | undefined;
    /** aria-pressed of a key that toggles or that is chosen. Undefined leaves it out. */
    pressedOf?(entry: PickerKey): boolean | undefined;
    disabledOf?(entry: PickerKey): boolean;
    /** The one key that takes Tab. Without it every key takes Tab. */
    tabKey?: string;
    titleOf?(entry: PickerKey): string | undefined;
    ariaLabelOf?(entry: PickerKey): string;
    /** What the key shows. Without it the key shows its cap text. */
    face?: Snippet<[PickerKey]>;
    drag?: BoardDrag;
    onPress(entry: PickerKey): void;
  } = $props();

  /** A press moves a key only after this many pixels, so a click stays a click. */
  const DRAG_START = 6;
  let board: HTMLElement;
  /** The key that the user holds. `moving` is false before the first clear move; `over` is the key below the pointer that can take it. */
  let pull = $state<{ entry: PickerKey; startX: number; startY: number; moving: boolean; over: PickerKey | null; left: number; top: number } | null>(null);
  /** The release of a pull also makes a click on the first key. */
  let skipsClick = false;

  function startPull(event: PointerEvent & { currentTarget: HTMLElement }, entry: PickerKey): void {
    skipsClick = false;
    if (event.button !== 0 || !event.isPrimary || !drag?.canStart(entry)) return;
    event.currentTarget.setPointerCapture(event.pointerId);
    pull = { entry, startX: event.clientX, startY: event.clientY, moving: false, over: null, left: 0, top: 0 };
  }

  function followPull(event: PointerEvent): void {
    if (!pull || (!pull.moving && Math.hypot(event.clientX - pull.startX, event.clientY - pull.startY) < DRAG_START)) return;
    const found = document.elementFromPoint(event.clientX, event.clientY)?.closest<HTMLElement>("[data-key]");
    const over = found && board.contains(found) ? rows.flat().find(entry => entry.value === found.dataset.key) : undefined;
    // The page can be zoomed, so the place comes from the size of the board on the screen.
    const place = board.getBoundingClientRect();
    const zoom = board.offsetWidth ? place.width / board.offsetWidth : 1;
    pull = { ...pull, moving: true, over: over && over.value !== pull.entry.value && drag?.canDrop(over) ? over : null, left: (event.clientX - place.left) / zoom, top: (event.clientY - place.top) / zoom };
  }

  function endPull(isDrop: boolean): void {
    const last = pull;
    pull = null;
    if (!last) return;
    skipsClick = last.moving;
    if (isDrop && last.moving && last.over) drag?.onDrop(last.entry, last.over);
  }

  function cancelByKey(event: KeyboardEvent): void {
    if (!pull?.moving || event.key !== "Escape") return;
    event.preventDefault();
    event.stopImmediatePropagation();
    endPull(false);
  }

  function click(entry: PickerKey): void {
    if (skipsClick) { skipsClick = false; return; }
    onPress(entry);
  }
</script>

<svelte:window onkeydowncapture={cancelByKey} />

<div class="board" class:large={size === "large"} class:pulling={pull?.moving} role="group" aria-label={label} bind:this={board}>
  {#each rows as row, rowIdx (rowIdx)}
    <div class="board-row">
      {#each row as entry (entry.value)}
        {#if entry.gap}
          <span class="board-gap" style={`--span: ${unitsOf(entry) * 4}`} aria-hidden="true"></span>
        {:else}
          {@const state = stateOf(entry)}
          <button type="button" class="board-key" data-key={entry.value} data-state={state} data-group={state === "action" ? groupOf?.(entry) ?? "accent" : undefined} class:modifier={entry.modifier} class:pulled={pull?.moving && pull.entry.value === entry.value} class:drop-place={pull?.over?.value === entry.value} style={`--span: ${unitsOf(entry) * 4}`}
            disabled={disabledOf?.(entry) ?? false} tabindex={tabKey === undefined || tabKey === entry.value ? 0 : -1} aria-pressed={pressedOf?.(entry)} aria-label={ariaLabelOf?.(entry) ?? entry.name} title={titleOf?.(entry)} onclick={() => click(entry)}
            onpointerdown={drag ? event => startPull(event, entry) : undefined} onpointermove={drag ? followPull : undefined} onpointerup={drag ? () => endPull(true) : undefined} onpointercancel={drag ? () => endPull(false) : undefined}>
            {#if face}{@render face(entry)}{:else}<span class="board-cap">{entry.cap}</span>{/if}
          </button>
        {/if}
      {/each}
    </div>
  {/each}
  {#if pull?.moving}<span class="pull-label" class:can-drop={!!pull.over} style={`left: ${pull.left}px; top: ${pull.top}px`} aria-hidden="true">{pull.entry.cap}{#if pull.over}{` → ${pull.over.cap}`}{/if}</span>{/if}
</div>

<style>
  .board { position: relative; --board-gap: 4px; --board-key-height: 28px; --key-text: var(--karatala-color-text); --key-surface: color-mix(in srgb, var(--karatala-color-text) 11%, var(--karatala-color-surface)); --key-edge: color-mix(in srgb, var(--key-surface) 62%, #000); display: grid; gap: var(--board-gap); min-width: 0; }
  .board.large { --board-gap: 5px; --board-key-height: 50px; }
  /* 60 quarter units a row. The keys have no column gap; each key keeps half a gap on both sides, so the edges of all rows line up. */
  .board-row { display: grid; grid-template-columns: repeat(60, minmax(0, 1fr)); min-width: 0; }
  .board-gap, .board-key { grid-column: span var(--span); }
  .board-key { position: relative; display: flex; box-sizing: border-box; min-width: 0; height: var(--board-key-height); margin: 0 calc(var(--board-gap) / 2) 2px; padding: 0 4px; overflow: hidden; align-items: center; justify-content: center; border: 0; border-radius: 4px; color: var(--key-text); background: var(--key-surface); box-shadow: 0 2px 0 var(--key-edge); font: inherit; font-size: var(--ui-font-small, 11px); font-weight: var(--ui-weight-strong, 600); line-height: 1.15; cursor: pointer; transition: transform 90ms ease-out, box-shadow 90ms ease-out, background-color 90ms ease-out; }
  .large .board-key { align-items: stretch; justify-content: stretch; padding: 4px 5px 3px; text-align: left; }
  .board-cap { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
  .board-key.modifier { font-weight: var(--ui-weight-normal, 400); }
  .board-key:hover:where(:global([data-ui-hover="true"] *)):not(:disabled), .board-key:focus-visible { transform: translateY(1px); box-shadow: 0 1px 0 var(--key-edge); }
  .board-key:focus-visible { outline: 2px solid var(--karatala-color-focus, var(--karatala-color-accent)); outline-offset: 1px; }
  .board-key[data-state="on"] { --key-text: var(--karatala-color-on-accent); --key-surface: var(--karatala-color-accent); transform: translateY(2px); box-shadow: 0 0 0 var(--key-edge); }
  .board-key[data-state="held"] { --key-surface: color-mix(in srgb, var(--karatala-color-accent) 26%, var(--karatala-color-surface)); transform: translateY(2px); box-shadow: inset 0 0 0 1.5px var(--karatala-color-accent); }
  .board-key[data-state="muted"] { --key-text: color-mix(in srgb, var(--karatala-color-text) 52%, var(--karatala-color-surface)); --key-surface: color-mix(in srgb, var(--karatala-color-text) 5%, var(--karatala-color-surface)); box-shadow: none; font-weight: var(--ui-weight-normal, 400); }
  .board-key[data-state="action"] { --group: var(--karatala-color-accent); --key-surface: color-mix(in srgb, var(--group) 24%, var(--karatala-color-surface)); --key-edge: color-mix(in srgb, var(--group) 55%, var(--karatala-color-surface)); }
  /* The same theme colors as the category icons (icons.ts). */
  .board-key[data-group="blue"] { --group: var(--theme-status-left, var(--karatala-color-accent)); }
  .board-key[data-group="purple"] { --group: var(--theme-status-right, var(--karatala-color-accent)); }
  .board-key[data-group="orange"] { --group: var(--theme-status-changed, var(--karatala-color-accent)); }
  .board-key[data-group="green"] { --group: var(--theme-status-newer, var(--karatala-color-accent)); }
  .board.pulling, .board.pulling .board-key { cursor: grabbing; }
  .board-key.pulled { opacity: 0.45; }
  .board-key.drop-place { outline: 2px solid var(--karatala-color-accent); outline-offset: 1px; }
  .pull-label { position: absolute; z-index: 2; padding: 3px 8px; transform: translate(12px, 12px); border: 1px solid var(--karatala-color-border, var(--karatala-color-edge)); border-radius: 4px; color: var(--karatala-color-muted); background: var(--karatala-color-surface); box-shadow: 0 4px 12px rgb(0 0 0 / 35%); font-size: var(--ui-font-small, 11px); white-space: nowrap; pointer-events: none; }
  .pull-label.can-drop { border-color: var(--karatala-color-accent); color: var(--karatala-color-text); }
  .board-key:disabled { cursor: default; opacity: 0.45; transform: none; }
  @media (prefers-reduced-motion: reduce) { .board-key { transition: none; } }
</style>
