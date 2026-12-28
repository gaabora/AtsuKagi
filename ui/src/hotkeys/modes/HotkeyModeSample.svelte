<script lang="ts">
  // A clickable sample of a hotkey mode for the browser preview only: ?scenario=hotkey-mode, and &theme=light for the light theme.
  // Nothing here talks to the host. The labels come from SAMPLE_MODE, made into the same state that the hosts send to the menu window,
  // and drawn by the same ModeMenu. Alt+F1 enters the mode; a key with an action runs it and leaves; a key with a mode goes one level
  // deeper; Backspace goes one level up; Escape or any other key leaves. Keys are found by their place (KeyboardEvent.code), so the
  // Russian layout gives the same keys. Shift shows the Shift keys while it is held, or after a click on it.
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import type { PickerKey } from "../keyboard";
  import ModeMenu from "./ModeMenu.svelte";
  import { menuModel, type HostMenuState } from "./menuModel";
  import { MODE_GROUPS, SAMPLE_MODE, keyOfCode, type ModeBinding, type ModeLevel } from "./sampleMode";

  type View = "keyboard" | "list";
  const SHIFT_KEYS = ["LShift", "RShift"];

  let path = $state<ModeLevel[]>([SAMPLE_MODE]);
  let isOpen = $state(true);
  let lastRun = $state("");
  let flashKey = $state("");
  let view = $state<View>("keyboard");
  let held = $state<string[]>(["LAlt"]);
  let shiftLatched = $state(false);
  const level = $derived(path[path.length - 1]!);
  const shiftOn = $derived(Boolean(level.shiftKeys) && (shiftLatched || held.some(name => SHIFT_KEYS.includes(name))));
  const layer = $derived<Record<string, ModeBinding>>(shiftOn ? level.shiftKeys ?? {} : level.keys);

  /** The state that a host would send for this level. */
  function sampleState(): HostMenuState {
    const actions: HostMenuState["actions"] = {};
    const keysOf = (keys: Record<string, ModeBinding> | undefined, mods: string) => Object.entries(keys ?? {}).map(([key, binding]) => {
      const name = binding.action?.replace(/\(.*$/, "") ?? "";
      if (name) actions[name] = { label: /\(/.test(binding.action ?? "") ? binding.label.replace(/\s*\d+$/, "") : binding.label, group: MODE_GROUPS[binding.group].label };
      return { key, mods, action: binding.action ?? `EnterHotkeyMode(${binding.mode?.title})`, next: binding.mode?.title ?? "" };
    });
    return { type: "mode", trail: path.map(entry => entry.title), view, layer: shiftOn ? "+" : "", held, keys: [...keysOf(level.keys, ""), ...keysOf(level.shiftKeys, "+")], actions };
  }
  const model = $derived(menuModel(sampleState()));

  function enter(): void { path = [SAMPLE_MODE]; isOpen = true; lastRun = ""; shiftLatched = false; }
  function leave(reason: string): void { isOpen = false; lastRun = reason; shiftLatched = false; }

  function choose(key: string): void {
    const binding = layer[key];
    if (!binding) { leave(`${key} has nothing in this mode: the mode closed, and the key did not reach the program.`); return; }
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
</script>

<svelte:window onkeydown={onKeydown} onkeyup={onKeyup} onblur={() => { held = []; }} />

<main class="sample">
  <header class="sample-head">
    <h1>Hotkey mode: sample</h1>
    <p>Press <Keycap text="Alt" /> <Keycap text="F1" /> to enter the mode, then a lit key. Hold <Keycap text="Shift" /> for more keys. Clicks work too. Data: invented, nothing is sent to Haribol.</p>
    <div class="sample-view">
      <span>View</span>
      <SegmentedControl label="View" value={view} options={[{ value: "keyboard", label: "Keyboard" }, { value: "list", label: "List" }]} onChange={next => { view = next; }} />
    </div>
  </header>

  {#if isOpen}
    <ModeMenu {model} flash={flashKey} onPress={press} />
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
  .mode-closed { display: grid; gap: 10px; justify-items: center; padding: 18px; color: var(--karatala-color-muted); }
</style>
