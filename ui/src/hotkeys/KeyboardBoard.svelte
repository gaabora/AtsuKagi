<script lang="ts" module>
  /**
   * The look of one key.
   * idle: a normal key. on: chosen or turned on (the accent color). held: held now or still held from the entry hotkey (an accent ring).
   * action: a key that does something; its group gives the tint. muted: a key that does nothing here, flat and quiet.
   */
  export type BoardKeyState = "idle" | "on" | "held" | "action" | "muted";
</script>

<script lang="ts">
  // One keyboard for the mini keyboard of the hotkey editor (KeyPicker.svelte) and for the hotkey mode menu.
  // Every row is 15 key units on a grid of quarter units, so the rows have even edges and the keys fill their places with equal gaps.
  // The parent gives the look of each key and, for the menu, the text inside it (face). Arrow keys are the parent's work.
  import type { Snippet } from "svelte";
  import { unitsOf, type PickerKey } from "./keyboard";

  let { rows, label, size = "small", stateOf, groupOf, pressedOf, disabledOf, tabKey, titleOf, ariaLabelOf, face, onPress }: {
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
    onPress(entry: PickerKey): void;
  } = $props();
</script>

<div class="board" class:large={size === "large"} role="group" aria-label={label}>
  {#each rows as row, rowIdx (rowIdx)}
    <div class="board-row">
      {#each row as entry (entry.value)}
        {#if entry.gap}
          <span class="board-gap" style={`--span: ${unitsOf(entry) * 4}`} aria-hidden="true"></span>
        {:else}
          {@const state = stateOf(entry)}
          <button type="button" class="board-key" data-key={entry.value} data-state={state} data-group={state === "action" ? groupOf?.(entry) ?? "accent" : undefined} class:modifier={entry.modifier} style={`--span: ${unitsOf(entry) * 4}`}
            disabled={disabledOf?.(entry) ?? false} tabindex={tabKey === undefined || tabKey === entry.value ? 0 : -1} aria-pressed={pressedOf?.(entry)} aria-label={ariaLabelOf?.(entry) ?? entry.name} title={titleOf?.(entry)} onclick={() => onPress(entry)}>
            {#if face}{@render face(entry)}{:else}<span class="board-cap">{entry.cap}</span>{/if}
          </button>
        {/if}
      {/each}
    </div>
  {/each}
</div>

<style>
  .board { --board-gap: 4px; --board-key-height: 28px; --key-text: var(--karatala-color-text); --key-surface: color-mix(in srgb, var(--karatala-color-text) 11%, var(--karatala-color-surface)); --key-edge: color-mix(in srgb, var(--key-surface) 62%, #000); display: grid; gap: var(--board-gap); min-width: 0; }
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
  .board-key:disabled { cursor: default; opacity: 0.45; transform: none; }
  @media (prefers-reduced-motion: reduce) { .board-key { transition: none; } }
</style>
