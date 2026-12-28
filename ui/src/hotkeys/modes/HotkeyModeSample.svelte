<script lang="ts">
  // A clickable sample of a hotkey mode (a leader key menu) for the browser preview only: ?scenario=hotkey-mode, and &theme=light for the light theme.
  // Nothing here talks to the host. The labels come from SAMPLE_MODE. The real overlay would be a window of the host that takes no focus.
  // Alt+F1 enters the mode; a key with an action runs it and leaves; a key with a mode goes one level deeper; Backspace goes one level up;
  // Escape or any other key leaves. Keys are found by their place (KeyboardEvent.code), so the Russian layout gives the same keys.
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import { SAMPLE_MODE, KEY_ROWS, keyOfCode, russianLegend, type ModeLevel } from "./sampleMode";

  let path = $state<ModeLevel[]>([SAMPLE_MODE]);
  let isOpen = $state(true);
  let lastRun = $state("");
  let flashKey = $state("");
  const level = $derived(path[path.length - 1]!);
  const trail = $derived(path.map(entry => entry.title).join(" › "));

  function enter(): void { path = [SAMPLE_MODE]; isOpen = true; lastRun = ""; }
  function leave(reason: string): void { isOpen = false; lastRun = reason; }

  function choose(key: string): void {
    const binding = level.keys[key];
    if (!binding) { leave(`${key} has nothing in this mode: the mode closed and the key went to the program.`); return; }
    flashKey = key;
    setTimeout(() => { flashKey = ""; }, 160);
    if (binding.mode) { path = [...path, binding.mode]; return; }
    leave(`Ran: ${binding.label} (${binding.action})`);
  }

  function onKeydown(event: KeyboardEvent): void {
    if (event.altKey && event.code === "F1") { event.preventDefault(); enter(); return; }
    if (!isOpen || ["ShiftLeft", "ShiftRight", "ControlLeft", "ControlRight", "AltLeft", "AltRight", "MetaLeft", "MetaRight"].includes(event.code)) return;
    event.preventDefault();
    if (event.code === "Escape") { leave("Escape: the mode closed, nothing ran."); return; }
    if (event.code === "Backspace" && path.length > 1) { path = path.slice(0, -1); return; }
    choose(keyOfCode(event.code));
  }
</script>

<svelte:window onkeydown={onKeydown} />

<main class="sample">
  <header class="sample-head">
    <h1>Hotkey mode: sample</h1>
    <p>Press <Keycap text="Alt" /> <Keycap text="F1" /> to enter the mode, then a lit key. Clicks work too. Data: invented, nothing is sent to Haribol.</p>
  </header>

  {#if isOpen}
    <section class="mode-card" aria-label={`Hotkey mode ${trail}`}>
      <div class="mode-title">
        <span class="mode-trail">{trail}</span>
        <span class="mode-hint"><Keycap text="Esc" /> or another key leaves{#if path.length > 1} · <Keycap text="Bksp" /> back{/if}</span>
      </div>
      <div class="keyboard" role="group" aria-label="Keys of this mode">
        {#each KEY_ROWS as row, rowIndex (rowIndex)}
          <div class="key-row">
            {#each row as entry (entry.value)}
              {@const binding = level.keys[entry.value]}
              <button type="button" class="mode-key" class:bound={Boolean(binding)} class:submode={Boolean(binding?.mode)} class:flash={flashKey === entry.value} style={`--wide: ${entry.wide ?? 1}`} aria-label={binding ? `${entry.value}: ${binding.label}` : `${entry.value}: nothing`} title={binding ? `${binding.label}${binding.action ? ` (${binding.action})` : ""}` : undefined} onclick={() => choose(entry.value)}>
                <Keycap text={entry.cap} tone={binding ? "light" : "gray"} />
                {#if russianLegend(entry.value)}<span class="legend" aria-hidden="true">{russianLegend(entry.value)}</span>{/if}
                {#if binding}<span class="key-label">{binding.mode ? `${binding.label} ›` : binding.label}</span>{/if}
              </button>
            {/each}
          </div>
        {/each}
      </div>
    </section>
  {:else}
    <section class="mode-closed">
      <p>{lastRun || "The mode is closed."}</p>
      <Button tone="primary" onclick={enter}>Enter the mode again (Alt + F1)</Button>
    </section>
  {/if}
</main>

<style>
  .sample { display: grid; align-content: start; gap: 18px; justify-items: center; min-height: 100vh; padding: 28px; box-sizing: border-box; color: var(--karatala-color-text); background: var(--karatala-color-background); }
  .sample-head { text-align: center; }
  .sample-head h1 { margin: 0 0 6px; font-size: 16px; }
  .sample-head p { margin: 0; color: var(--karatala-color-muted); }
  .mode-card { display: grid; align-content: start; gap: 10px; padding: 12px 14px 14px; border: 1px solid var(--karatala-color-border); border-radius: 8px; background: var(--karatala-color-surface); box-shadow: 0 10px 28px color-mix(in srgb, #000 35%, transparent); }
  .mode-title { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 12px; }
  .mode-trail { font-weight: var(--ui-weight-strong); }
  .mode-hint { display: inline-flex; align-items: center; gap: 4px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .keyboard { display: grid; align-content: start; gap: 6px; }
  .key-row { display: flex; gap: 4px; }
  .mode-key { position: relative; display: grid; grid-template-rows: auto 1fr; justify-items: center; align-content: start; gap: 6px; width: calc(52px * var(--wide)); min-height: 50px; padding: 4px 2px 3px; border: 1px solid transparent; border-radius: 5px; color: inherit; background: transparent; font: inherit; cursor: pointer; opacity: 0.45; }
  .mode-key.bound { opacity: 1; border-color: color-mix(in srgb, var(--karatala-color-accent) 70%, transparent); background: color-mix(in srgb, var(--karatala-color-accent) 14%, transparent); }
  .mode-key.submode { border-style: dashed; }
  .mode-key.flash { background: color-mix(in srgb, var(--karatala-color-accent) 40%, transparent); }
  .mode-key:focus-visible { outline: 2px solid var(--karatala-color-accent); outline-offset: 1px; }
  .legend { position: absolute; top: 2px; right: 4px; color: var(--karatala-color-muted); font-size: 9px; }
  .key-label { max-width: 100%; overflow: hidden; font-size: 10px; line-height: 1.15; text-align: center; overflow-wrap: anywhere; }
  .mode-closed { display: grid; gap: 10px; justify-items: center; padding: 18px; color: var(--karatala-color-muted); }
</style>
