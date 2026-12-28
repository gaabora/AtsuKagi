<script lang="ts">
  // A clickable sample of a hotkey mode (a leader key menu) for the browser preview only: ?scenario=hotkey-mode, and &theme=light for the light theme.
  // Nothing here talks to the host. The labels come from SAMPLE_MODE. The real menu would be a window of the host that takes no focus.
  // Alt+F1 enters the mode; a key with an action runs it and leaves; a key with a mode goes one level deeper; Backspace goes one level up;
  // Escape or any other key leaves. Keys are found by their place (KeyboardEvent.code), so the Russian layout gives the same keys.
  // The menu uses the keyboard of the hotkey editor (KeyboardBoard.svelte) in its large size. Keys that are held now show as held:
  // Alt and F1 right after the entry, and Shift, which switches the menu to its Shift keys while it is held (or after a click on it).
  // View: Keyboard, List (only the keys of the mode, for a small menu), or Auto (List for a level with few keys or a narrow window).
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import KeyboardBoard, { type BoardKeyState } from "../KeyboardBoard.svelte";
  import type { PickerKey } from "../keyboard";
  import { MODE_GROUPS, SAMPLE_ENTRY, SAMPLE_MODE, KEY_ROWS, keyOfCode, russianLegend, type ModeBinding, type ModeGroup, type ModeLevel } from "./sampleMode";

  type View = "auto" | "keyboard" | "list";
  const SHIFT_KEYS = ["LShift", "RShift"];
  /** A level with this many keys or fewer shows as a list in Auto. Its Shift keys do not count, so holding Shift never changes the view. */
  const FEW_KEYS = 6;

  let path = $state<ModeLevel[]>([SAMPLE_MODE]);
  let isOpen = $state(true);
  let lastRun = $state("");
  let flashKey = $state("");
  let view = $state<View>("auto");
  let held = $state<string[]>([]);
  let shiftLatched = $state(false);
  let width = $state(1000);
  const level = $derived(path[path.length - 1]!);
  const trail = $derived(path.map(entry => entry.title).join(" › "));
  const shiftOn = $derived(Boolean(level.shiftKeys) && (shiftLatched || held.some(name => SHIFT_KEYS.includes(name))));
  const layer = $derived<Record<string, ModeBinding>>(shiftOn ? level.shiftKeys ?? {} : level.keys);
  const asList = $derived(view === "list" || (view === "auto" && (Object.keys(level.keys).length <= FEW_KEYS || width < 600)));
  /** The bindings of the layer by group, in the order of MODE_GROUPS. */
  const groups = $derived((Object.keys(MODE_GROUPS) as ModeGroup[]).map(group => ({ group, entries: Object.entries(layer).filter(([, binding]) => binding.group === group) })).filter(entry => entry.entries.length));

  function enter(): void { path = [SAMPLE_MODE]; isOpen = true; lastRun = ""; shiftLatched = false; }
  function leave(reason: string): void { isOpen = false; lastRun = reason; shiftLatched = false; }

  function choose(key: string): void {
    const binding = layer[key];
    if (!binding) { leave(`${key} has nothing in this mode: the mode closed and the key went to the program.`); return; }
    flashKey = key;
    setTimeout(() => { flashKey = ""; }, 160);
    shiftLatched = false;
    if (binding.mode) { path = [...path, binding.mode]; return; }
    leave(`Ran: ${shiftOn ? "Shift + " : ""}${key}: ${binding.label} (${binding.action})`);
  }

  function press(entry: PickerKey): void {
    if (SHIFT_KEYS.includes(entry.value) && level.shiftKeys) { shiftLatched = !shiftLatched; return; }
    if (entry.modifier) return;
    if (entry.value === "Esc") { leave("Escape: the mode closed, nothing ran."); return; }
    if (entry.value === "Backspace" && path.length > 1) { path = path.slice(0, -1); return; }
    choose(entry.value);
  }

  function onKeydown(event: KeyboardEvent): void {
    const name = keyOfCode(event.code);
    if (!held.includes(name)) held = [...held, name];
    if (event.altKey && event.code === "F1") { event.preventDefault(); enter(); return; }
    if (!isOpen || /^(L|R)(Shift|Ctrl|Alt|Win)$/.test(name)) return;
    event.preventDefault();
    if (event.repeat) return;
    if (name === "Esc") { leave("Escape: the mode closed, nothing ran."); return; }
    if (name === "Backspace" && path.length > 1) { path = path.slice(0, -1); return; }
    // Alt still held from the entry does not count. Ctrl or Win is not part of this mode, so the key leaves.
    if (event.ctrlKey || event.metaKey) { leave(`${event.ctrlKey ? "Ctrl" : "Win"} + ${name} has nothing in this mode: the mode closed.`); return; }
    choose(name);
  }

  function onKeyup(event: KeyboardEvent): void { held = held.filter(name => name !== keyOfCode(event.code)); }

  function stateOf(entry: PickerKey): BoardKeyState {
    if (flashKey === entry.value) return "on";
    if (SHIFT_KEYS.includes(entry.value) && level.shiftKeys) return shiftOn ? "on" : "action";
    if (held.includes(entry.value)) return "held";
    if (layer[entry.value]) return "action";
    if (entry.value === "Esc" || (entry.value === "Backspace" && path.length > 1)) return "idle";
    return "muted";
  }

  const groupOf = (entry: PickerKey) => SHIFT_KEYS.includes(entry.value) ? MODE_GROUPS.more.color : layer[entry.value] ? MODE_GROUPS[layer[entry.value]!.group].color : undefined;

  /** The action name inside a key, or what a key of the menu does. */
  function labelOf(entry: PickerKey): string {
    const binding = layer[entry.value];
    if (binding) return binding.label;
    if (SHIFT_KEYS.includes(entry.value) && level.shiftKeys) return shiftOn ? (shiftLatched ? "Click: back" : "Held") : `${Object.keys(level.shiftKeys).length} more`;
    if (entry.value === "Esc") return "Leave";
    if (entry.value === "Backspace" && path.length > 1) return "Back";
    if (SAMPLE_ENTRY.includes(entry.value) && held.includes(entry.value)) return "Held";
    return "";
  }

  const ariaLabelOf = (entry: PickerKey) => { const label = labelOf(entry); return label ? `${entry.name}: ${label}` : `${entry.name}: nothing`; };
  const titleOf = (entry: PickerKey) => { const binding = layer[entry.value]; return binding ? `${binding.label}${binding.action ? ` (${binding.action})` : " (opens the next level)"}` : undefined; };
</script>

<svelte:window onkeydown={onKeydown} onkeyup={onKeyup} onblur={() => { held = []; }} />

<main class="sample" bind:clientWidth={width}>
  <header class="sample-head">
    <h1>Hotkey mode: sample</h1>
    <p>Press <Keycap text="Alt" /> <Keycap text="F1" /> to enter the mode, then a lit key. Hold <Keycap text="Shift" /> for more keys. Clicks work too. Data: invented, nothing is sent to Haribol.</p>
    <div class="sample-view">
      <span>View</span>
      <SegmentedControl label="View" value={view} options={[{ value: "auto", label: "Auto" }, { value: "keyboard", label: "Keyboard" }, { value: "list", label: "List" }]} onChange={next => { view = next; }} />
    </div>
  </header>

  {#if isOpen}
    <section class="mode-card" class:list={asList} aria-label={`Hotkey mode ${trail}`}>
      <div class="mode-title">
        <span class="mode-trail">{trail}{#if shiftOn}<span class="mode-layer">{" · Shift"}</span>{/if}</span>
        <span class="mode-hint"><Keycap text="Esc" tone="gray" /> leaves{#if path.length > 1}<span>·</span><Keycap text="Bksp" tone="gray" /> back{/if}{#if level.shiftKeys}<span>·</span><Keycap text="Shift" tone="gray" /> {shiftOn ? "back" : "more"}{/if}</span>
      </div>

      {#if asList}
        <div class="mode-list" role="group" aria-label="Keys of this mode">
          {#each groups as { group, entries } (group)}
            <div class="list-group" data-group={MODE_GROUPS[group].color}>
              <span class="list-heading">{MODE_GROUPS[group].label}</span>
              {#each entries as [key, binding] (key)}
                <button type="button" class="list-item" class:flash={flashKey === key} title={binding.action ?? "Opens the next level"} onclick={() => choose(key)}>
                  <span class="list-keys">{#if shiftOn}<Keycap text="Shift" />{/if}<Keycap text={key} /></span>
                  <span class="list-label">{binding.label}</span>
                  {#if binding.mode}<span class="next-mark" aria-label="opens the next level">›</span>{/if}
                </button>
              {/each}
            </div>
          {/each}
        </div>
      {:else}
        <KeyboardBoard rows={KEY_ROWS} label="Keys of this mode" size="large" {stateOf} {groupOf} {ariaLabelOf} {titleOf} onPress={press}>
          {#snippet face(entry)}
            {@const label = labelOf(entry)}
            {@const legend = russianLegend(entry.value)}
            <span class="face">
              <span class="face-top"><span class="face-cap">{entry.cap}</span>{#if legend}<span class="face-legend" aria-hidden="true">{legend}</span>{/if}{#if layer[entry.value]?.mode}<span class="next-mark" aria-hidden="true">›</span>{/if}</span>
              {#if label}<span class="face-label">{label}</span>{/if}
            </span>
          {/snippet}
        </KeyboardBoard>
        <div class="mode-legend" aria-hidden="true">
          {#each groups as { group } (group)}<span class="legend-chip" data-group={MODE_GROUPS[group].color}>{MODE_GROUPS[group].label}</span>{/each}
        </div>
      {/if}
    </section>
  {:else}
    <section class="mode-closed">
      <p>{lastRun || "The mode is closed."}</p>
      <Button tone="primary" onclick={enter}>Enter the mode again (Alt + F1)</Button>
    </section>
  {/if}
</main>

<style>
  .sample { display: grid; align-content: start; gap: 18px; justify-items: center; min-height: 100vh; padding: 24px clamp(8px, 3vw, 28px); box-sizing: border-box; color: var(--karatala-color-text); background: var(--karatala-color-background); }
  .sample-head { display: grid; gap: 8px; justify-items: center; text-align: center; }
  .sample-head h1 { margin: 0; font-size: 16px; }
  .sample-head p { margin: 0; color: var(--karatala-color-muted); }
  .sample-view { display: inline-flex; align-items: center; gap: 8px; color: var(--karatala-color-muted); }
  .mode-card { display: grid; align-content: start; gap: 10px; box-sizing: border-box; width: min(100%, 920px); padding: 12px 12px 10px; border: 1px solid var(--karatala-color-border, var(--karatala-color-edge)); border-radius: 8px; background: var(--karatala-color-surface); box-shadow: 0 10px 28px color-mix(in srgb, #000 30%, transparent); }
  .mode-card.list { width: min(100%, 480px); }
  .mode-title { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 12px; padding: 0 2px; }
  .mode-trail { font-weight: var(--ui-weight-strong); }
  .mode-layer { color: var(--theme-status-right, var(--karatala-color-accent)); }
  .mode-hint { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 4px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }

  /* Inside a key of the menu: the key at the top left, the second layout letter beside it, and the action name below, up to two lines. */
  .face { display: grid; grid-template-rows: auto 1fr; gap: 2px; width: 100%; min-width: 0; }
  .face-top { display: flex; align-items: baseline; gap: 4px; min-width: 0; }
  .face-cap { font-size: 12px; font-weight: var(--ui-weight-strong, 600); white-space: nowrap; }
  .face-legend { color: color-mix(in srgb, currentColor 55%, transparent); font-size: 9px; font-weight: var(--ui-weight-normal, 400); }
  .next-mark { margin-left: auto; font-size: 14px; font-weight: var(--ui-weight-strong, 600); line-height: 1; color: var(--theme-status-right, var(--karatala-color-accent)); }
  .face-label { display: -webkit-box; overflow: hidden; align-self: end; font-size: 10.5px; font-weight: var(--ui-weight-normal, 400); line-height: 1.15; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; }
  /* A narrow menu has no room for names inside the keys: the lit keys stay, and List (or Auto) shows the names. */
  .mode-card { container-type: inline-size; }
  @container (max-width: 640px) { .mode-card :global(.board.large) { --board-key-height: 38px; } .face-label { display: none; } .face-top { flex-direction: column; gap: 0; } }
  .mode-legend { display: flex; flex-wrap: wrap; gap: 6px 14px; padding: 0 2px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .legend-chip { display: inline-flex; align-items: center; gap: 6px; }
  .legend-chip::before { content: ""; width: 10px; height: 10px; border-radius: 3px; background: color-mix(in srgb, var(--group) 45%, var(--karatala-color-surface)); }

  .mode-list { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px 14px; }
  .list-group { display: grid; align-content: start; gap: 2px; }
  .list-heading { display: flex; align-items: center; gap: 6px; margin-bottom: 2px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .list-heading::before { content: ""; width: 3px; height: 12px; border-radius: 2px; background: var(--group); }
  .list-item { display: flex; align-items: center; gap: 8px; min-width: 0; padding: 4px 6px 6px; border: 0; border-radius: 4px; color: inherit; background: transparent; font: inherit; text-align: left; cursor: pointer; }
  .list-item:hover:where(:global([data-ui-hover="true"] *)), .list-item:focus-visible, .list-item.flash { background: color-mix(in srgb, var(--group) 18%, transparent); }
  .list-item:focus-visible { outline: 2px solid var(--karatala-color-focus, var(--karatala-color-accent)); outline-offset: 0; }
  .list-keys { display: inline-flex; flex: 0 0 auto; gap: 3px; min-width: 22px; }
  .list-label { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }

  [data-group="blue"] { --group: var(--theme-status-left, var(--karatala-color-accent)); }
  [data-group="green"] { --group: var(--theme-status-newer, var(--karatala-color-accent)); }
  [data-group="orange"] { --group: var(--theme-status-changed, var(--karatala-color-accent)); }
  [data-group="purple"] { --group: var(--theme-status-right, var(--karatala-color-accent)); }
  .mode-closed { display: grid; gap: 10px; justify-items: center; padding: 18px; color: var(--karatala-color-muted); }
</style>
