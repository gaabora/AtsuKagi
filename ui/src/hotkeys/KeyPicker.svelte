<script lang="ts">
  // Mini keyboard for Manual Setup and other key fields. Block buttons (Keys, F1-F24, Navigation, NumPad, Media, Mouse) show the keys of one block.
  // Keys is a full keyboard (KeyboardBoard.svelte) with Ctrl, Win, Alt and Shift in their places. The other blocks show a row of modifier keys below them.
  // A modifier key toggles the modifier when the field takes modifiers (modifierChoices); else it is a key like any other, for example LCtrl.
  // Without Left/right modifiers a modifier means either side, so both its keys light up. Modifier keys that are held now get a ring.
  // A click chooses a key; the chosen key and the modifiers that are on are pressed (aria-pressed). Arrow keys move between keys, Home and End go to
  // the ends of a row, Tab leaves the keyboard. Any other AHK key name goes in the Other key field.
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { tick } from "svelte";
  import KeyboardBoard, { type BoardKeyState } from "./KeyboardBoard.svelte";
  import { humanizeKeyName, physicalKeyName, type ModifierName } from "../settings/hotkeys";
  import { BOARD_MODIFIER_ROW, PICKER_BLOCKS, blockOfKey, isPickerKey, type PickerKey } from "./keyboard";

  let { label = "Key", value, modifiers = [], modifierChoices = [], keysDisabled = false, onKey, onToggleModifier }: {
    label?: string;
    value: string;
    modifiers?: ModifierName[];
    /** Modifiers that the field takes: the generic ones (Ctrl) or the ones with a side (LCtrl). Empty: modifier keys are plain keys. */
    modifierChoices?: ModifierName[];
    /** Modifiers only: the keys are off and only the modifier keys work. */
    keysDisabled?: boolean;
    onKey(value: string): void;
    onToggleModifier?(name: ModifierName): void;
  } = $props();

  /** KeyboardEvent.code of a modifier key, by its key on the keyboard. */
  const MODIFIER_CODES: Record<string, string> = { ShiftLeft: "LShift", ShiftRight: "RShift", ControlLeft: "LCtrl", ControlRight: "RCtrl", AltLeft: "LAlt", AltRight: "RAlt", MetaLeft: "LWin", MetaRight: "RWin" };

  const ids = $props.id();
  // svelte-ignore state_referenced_locally
  let blockId = $state(blockOfKey(value));
  let grid = $state<HTMLDivElement>();
  let focusKey = $state("");
  let held = $state<string[]>([]);
  const block = $derived(PICKER_BLOCKS.find(entry => entry.id === blockId) ?? PICKER_BLOCKS[0]!);
  // The small blocks use the keys of the full keyboard too: one unit a key, two for a long cap such as "Wheel ↑".
  const blockRows = $derived(block.board ? block.rows : block.rows.map(row => row.map(entry => ({ ...entry, units: entry.wide ?? (entry.cap.length >= 5 ? 2 : entry.cap.length === 4 ? 1.5 : 1) }))));
  const blockKeys = $derived(block.rows.flat().filter(entry => !entry.gap));
  // A key saved by the letter of another layout ("у") or by its code ("vk45") is the same key on the keyboard.
  const selected = $derived(physicalKeyName(`${value ?? ""}`).toLowerCase());
  const other = $derived(value && !isPickerKey(value) ? value : "");
  const sideChoices = $derived(modifierChoices.some(name => name.length > 3 && /^[LR]/.test(name)));
  // One key of the block takes Tab: the chosen one, else the last one moved to, else the first.
  const tabKey = $derived(blockKeys.find(entry => entry.value.toLowerCase() === selected)?.value ?? (blockKeys.some(entry => entry.value === focusKey) ? focusKey : blockKeys[0]?.value ?? ""));

  // A key chosen from outside (a recorded or reset hotkey) shows its block.
  $effect(() => { if (value && isPickerKey(value)) blockId = blockOfKey(value); });

  /** The modifier that a modifier key toggles: "LCtrl" with sides, "Ctrl" without. Null when the field takes no modifiers. */
  function toggleOf(entry: PickerKey): ModifierName | null {
    if (!entry.modifier || !modifierChoices.length) return null;
    const name = (sideChoices ? entry.value : entry.value.slice(1)) as ModifierName;
    return modifierChoices.includes(name) ? name : null;
  }

  function stateOf(entry: PickerKey): BoardKeyState {
    const toggle = toggleOf(entry);
    if (toggle ? modifiers.includes(toggle) : entry.value.toLowerCase() === selected) return "on";
    return entry.modifier && held.includes(entry.value) ? "held" : "idle";
  }

  function pressedOf(entry: PickerKey): boolean {
    const toggle = toggleOf(entry);
    return toggle ? modifiers.includes(toggle) : entry.value.toLowerCase() === selected;
  }

  function press(entry: PickerKey): void {
    focusKey = entry.value;
    const toggle = toggleOf(entry);
    if (toggle) onToggleModifier?.(toggle);
    else onKey(entry.value);
  }

  const ariaLabelOf = (entry: PickerKey) => toggleOf(entry) && !sideChoices ? `${entry.value.slice(1)} (either side)` : entry.name;
  const titleOf = (entry: PickerKey) => toggleOf(entry) && !sideChoices ? `${entry.value.slice(1)}: either side. Turn on Left/right modifiers to choose a side.` : entry.value === entry.name ? undefined : `${entry.name} (${entry.value})`;

  function onHeldKey(event: KeyboardEvent): void {
    const name = MODIFIER_CODES[event.code];
    if (!name) return;
    if (event.type === "keydown" && !held.includes(name)) held = [...held, name];
    if (event.type === "keyup") held = held.filter(entry => entry !== name);
  }

  function buttons(): HTMLButtonElement[] { return [...grid?.querySelectorAll<HTMLButtonElement>("button[data-key]") ?? []]; }

  /** The key in the next row up or down whose center is nearest. */
  function nearestInRow(from: HTMLButtonElement, rowOffset: number): HTMLButtonElement | undefined {
    const rows = [...grid?.querySelectorAll<HTMLElement>(".board-row") ?? []];
    const rowIdx = rows.findIndex(row => row.contains(from));
    const target = rows[rowIdx + rowOffset];
    if (!target) return undefined;
    const box = from.getBoundingClientRect();
    const center = box.left + box.width / 2;
    const candidates = [...target.querySelectorAll<HTMLButtonElement>("button[data-key]:not(:disabled)")];
    return candidates.sort((first, second) => Math.abs(first.getBoundingClientRect().left + first.getBoundingClientRect().width / 2 - center) - Math.abs(second.getBoundingClientRect().left + second.getBoundingClientRect().width / 2 - center))[0];
  }

  function onGridKeydown(event: KeyboardEvent): void {
    const current = event.target instanceof HTMLButtonElement && event.target.dataset.key !== undefined ? event.target : null;
    if (!current) return;
    const row = [...current.closest(".board-row")?.querySelectorAll<HTMLButtonElement>("button[data-key]:not(:disabled)") ?? []];
    const all = buttons().filter(button => !button.disabled);
    const idx = row.indexOf(current);
    let next: HTMLButtonElement | undefined;
    if (event.key === "ArrowLeft") next = row[idx - 1] ?? all[all.indexOf(current) - 1];
    else if (event.key === "ArrowRight") next = row[idx + 1] ?? all[all.indexOf(current) + 1];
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

</script>

<svelte:window onkeydowncapture={onHeldKey} onkeyupcapture={onHeldKey} onblur={() => { held = []; }} />

<div class="key-picker" role="group" aria-label={label} data-key-picker>
  <SegmentedControl label={`${label}: key group`} value={blockId} options={PICKER_BLOCKS.map(entry => ({ value: entry.id, label: entry.label }))} onChange={next => chooseBlock(next)} />

  <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
  <!-- The arrow keys move between the key buttons inside this group (a roving tab stop). -->
  <div bind:this={grid} id={`${ids}-keys`} class="picker-grid" role="group" aria-label={`${block.label} keys`} onkeydown={onGridKeydown}>
    <KeyboardBoard rows={blockRows} label={`${block.label} keys`} {stateOf} {pressedOf} {tabKey} {ariaLabelOf} {titleOf} disabledOf={entry => keysDisabled && !toggleOf(entry)} onPress={press} />
    {#if !block.board && modifierChoices.length}
      <KeyboardBoard rows={[BOARD_MODIFIER_ROW]} label="Modifier keys" {stateOf} {pressedOf} tabKey="" {ariaLabelOf} {titleOf} onPress={press} />
    {/if}
  </div>
  {#if block.note}<p class="picker-note">{block.note}</p>{/if}
  {#if modifierChoices.length}<p class="picker-note">{sideChoices ? "Left and right modifier keys are different keys here." : "A modifier key means either side. Turn on Left/right modifiers to choose a side."}</p>{/if}

  <label class="picker-other">
    <span>Other key</span>
    <input type="text" value={other} placeholder="AHK key name, for example sc15D or vkA6" spellcheck="false" disabled={keysDisabled} onchange={event => commitOther(event.currentTarget)} />
    {#if other}<span class="picker-other-name">{humanizeKeyName(other)}</span>{/if}
  </label>
</div>

<style>
  .key-picker { display: grid; gap: 8px; min-width: 0; }
  .picker-grid { display: grid; gap: 8px; min-width: 0; overflow-x: auto; padding: 2px 0 4px; }
  .picker-note { margin: -4px 0 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .picker-other { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .picker-other span:first-child { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .picker-other input { flex: 1 1 160px; min-width: 0; height: 26px; }
  .picker-other-name { font-size: var(--ui-font-small); }
</style>
