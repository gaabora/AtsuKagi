<script lang="ts">
  // Mini keyboard on karatala keycaps for Manual Setup. It replaces the Key dropdown: a row of modifier keys that toggle,
  // block buttons (Keys, F1-F24, Navigation, NumPad, Media, Mouse) and the keys of one block. A click chooses a key; the chosen key and the
  // modifiers that are on are pressed (aria-pressed). Arrow keys move between keys, Home and End go to the ends of a row, Tab leaves the keyboard.
  // Any other AHK key name goes in the Other key field.
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { tick } from "svelte";
  import { humanizeKeyName, physicalKeyName, type ModifierName } from "../settings/hotkeys";
  import { PICKER_BLOCKS, blockOfKey, isPickerKey, type PickerKey } from "./keyboard";

  let { label = "Key", value, modifiers = [], modifierChoices = [], keysDisabled = false, onKey, onToggleModifier }: {
    label?: string;
    value: string;
    modifiers?: ModifierName[];
    /** Modifier keys to show. Empty hides the modifier row, for example for the held key of "CapsLock & W". */
    modifierChoices?: ModifierName[];
    /** Modifiers only: the keys are off and only the modifier row works. */
    keysDisabled?: boolean;
    onKey(value: string): void;
    onToggleModifier?(name: ModifierName): void;
  } = $props();

  const ids = $props.id();
  // svelte-ignore state_referenced_locally
  let blockId = $state(blockOfKey(value));
  let grid = $state<HTMLDivElement>();
  let focusKey = $state("");
  const block = $derived(PICKER_BLOCKS.find(entry => entry.id === blockId) ?? PICKER_BLOCKS[0]!);
  const blockKeys = $derived(block.rows.flat());
  // A key saved by the letter of another layout ("у") or by its code ("vk45") is the same key on the keyboard.
  const selected = $derived(physicalKeyName(`${value ?? ""}`).toLowerCase());
  const other = $derived(value && !isPickerKey(value) ? value : "");
  // One key of the block takes Tab: the chosen one, else the last one moved to, else the first.
  const tabKey = $derived(blockKeys.find(entry => entry.value.toLowerCase() === selected)?.value ?? (blockKeys.some(entry => entry.value === focusKey) ? focusKey : blockKeys[0]?.value ?? ""));

  // A key chosen from outside (a recorded or reset hotkey) shows its block.
  $effect(() => { if (value && isPickerKey(value)) blockId = blockOfKey(value); });

  function buttons(): HTMLButtonElement[] { return [...grid?.querySelectorAll<HTMLButtonElement>("button[data-key]") ?? []]; }

  /** The key in the next row up or down whose center is nearest. */
  function nearestInRow(from: HTMLButtonElement, rowOffset: number): HTMLButtonElement | undefined {
    const rows = [...grid?.querySelectorAll<HTMLElement>(".picker-row") ?? []];
    const rowIdx = rows.findIndex(row => row.contains(from));
    const target = rows[rowIdx + rowOffset];
    if (!target) return undefined;
    const box = from.getBoundingClientRect();
    const center = box.left + box.width / 2;
    const candidates = [...target.querySelectorAll<HTMLButtonElement>("button[data-key]")];
    return candidates.sort((first, second) => Math.abs(first.getBoundingClientRect().left + first.getBoundingClientRect().width / 2 - center) - Math.abs(second.getBoundingClientRect().left + second.getBoundingClientRect().width / 2 - center))[0];
  }

  function onGridKeydown(event: KeyboardEvent): void {
    const current = event.target instanceof HTMLButtonElement && event.target.dataset.key !== undefined ? event.target : null;
    if (!current) return;
    const row = [...current.closest(".picker-row")?.querySelectorAll<HTMLButtonElement>("button[data-key]") ?? []];
    const idx = row.indexOf(current);
    let next: HTMLButtonElement | undefined;
    if (event.key === "ArrowLeft") next = row[idx - 1] ?? buttons()[buttons().indexOf(current) - 1];
    else if (event.key === "ArrowRight") next = row[idx + 1] ?? buttons()[buttons().indexOf(current) + 1];
    else if (event.key === "ArrowUp") next = nearestInRow(current, -1);
    else if (event.key === "ArrowDown") next = nearestInRow(current, 1);
    else if (event.key === "Home") next = row[0];
    else if (event.key === "End") next = row.at(-1);
    else return;
    event.preventDefault();
    if (!next) return;
    focusKey = next.dataset.key ?? "";
    next.focus();
  }

  async function chooseBlock(next: string): Promise<void> {
    blockId = next;
    focusKey = "";
    await tick();
  }

  function commitOther(input: HTMLInputElement): void {
    const text = input.value.trim();
    if (text && text !== value) onKey(text);
  }

  const capStyle = (entry: PickerKey) => entry.wide ? `flex-grow: ${entry.wide}; min-width: calc(var(--picker-key) * ${entry.wide})` : undefined;
</script>

<div class="key-picker" role="group" aria-label={label} data-key-picker>
  {#if modifierChoices.length}
    <div class="picker-modifiers" role="group" aria-label="Modifiers">
      {#each modifierChoices as name (name)}
        <button type="button" class="picker-key picker-modifier" aria-pressed={modifiers.includes(name)} onclick={() => onToggleModifier?.(name)}><Keycap text={name} /></button>
      {/each}
    </div>
  {/if}

  <SegmentedControl label={`${label}: key group`} value={blockId} options={PICKER_BLOCKS.map(entry => ({ value: entry.id, label: entry.label }))} onChange={next => chooseBlock(next)} />

  <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
  <!-- The arrow keys move between the key buttons inside this group (a roving tab stop). -->
  <div bind:this={grid} id={`${ids}-keys`} class="picker-grid" class:is-disabled={keysDisabled} role="group" aria-label={`${block.label} keys`} onkeydown={onGridKeydown}>
    {#each block.rows as row, rowIdx (rowIdx)}
      <div class="picker-row">
        {#each row as entry (entry.value)}
          <button type="button" class="picker-key" data-key={entry.value} style={capStyle(entry)} disabled={keysDisabled} tabindex={entry.value === tabKey ? 0 : -1} aria-label={entry.name} aria-pressed={entry.value.toLowerCase() === selected} title={entry.value === entry.name ? undefined : `${entry.name} (${entry.value})`} onclick={() => { focusKey = entry.value; onKey(entry.value); }}><Keycap text={entry.cap} /></button>
        {/each}
      </div>
    {/each}
  </div>
  {#if block.note}<p class="picker-note">{block.note}</p>{/if}

  <label class="picker-other">
    <span>Other key</span>
    <input type="text" value={other} placeholder="AHK key name, for example sc15D or vkA6" spellcheck="false" disabled={keysDisabled} onchange={event => commitOther(event.currentTarget)} />
    {#if other}<span class="picker-other-name">{humanizeKeyName(other)}</span>{/if}
  </label>
</div>

<style>
  .key-picker { --picker-key: 28px; display: grid; gap: 8px; min-width: 0; }
  .picker-modifiers { display: flex; flex-wrap: wrap; gap: 4px; }
  .picker-grid { display: grid; gap: 3px; min-width: 0; overflow-x: auto; padding: 2px 0 4px; }
  .picker-row { display: flex; gap: 3px; min-width: 0; }
  .picker-key { display: inline-flex; flex: 1 1 var(--picker-key); justify-content: center; min-width: var(--picker-key); max-width: calc(var(--picker-key) * 2.4); padding: 0 0 4px; border: none; border-radius: var(--karatala-radius-control, 4px); color: inherit; background: transparent; cursor: pointer; }
  .picker-modifier { flex: 0 0 auto; max-width: none; }
  .picker-key :global(.ui-keycap) { width: 100%; justify-content: center; transition: transform 90ms ease-out, box-shadow 90ms ease-out; }
  .picker-key:hover:where(:global([data-ui-hover="true"] *)):not(:disabled) :global(.ui-keycap), .picker-key:focus-visible :global(.ui-keycap) { transform: translateY(2px); box-shadow: 0 2px 0 var(--keycap-edge); }
  .picker-key:focus-visible { outline: 2px solid var(--karatala-color-accent); outline-offset: 1px; }
  .picker-key[aria-pressed="true"] :global(.ui-keycap) { color: var(--karatala-color-on-accent); background: var(--karatala-color-accent); transform: translateY(3px); box-shadow: 0 1px 0 var(--keycap-edge); }
  .picker-key:disabled { cursor: default; opacity: 0.45; }
  .picker-row .picker-key[data-key="Space"] { max-width: none; }
  .picker-note { margin: -4px 0 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .picker-other { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .picker-other span:first-child { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .picker-other input { flex: 1 1 160px; min-width: 0; height: 26px; }
  .picker-other-name { font-size: var(--ui-font-small); }
  @media (prefers-reduced-motion: reduce) { .picker-key :global(.ui-keycap) { transition: none; } }
</style>
