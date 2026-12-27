<script lang="ts">
  // Key protection: proves that another keyboard works. Haribol does not block the keys of a device; this check is for a later version that can.
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { ICONS } from "./icons";
  import type { DeviceStore } from "./store.svelte";
  import type { DeviceGroup } from "./types";

  let { store, group }: { store: DeviceStore; group: DeviceGroup } = $props();
  const keyboards = $derived((store.state?.groups ?? []).filter(other => other.isMainKeyboard && other.id !== group.id));
  const check = $derived(store.state?.protection);
  let chosen = $state("");
  const main = $derived(keyboards.find(keyboard => keyboard.id === chosen) ?? keyboards[0]);

  async function begin(): Promise<void> {
    if (!main) return;
    if (!check) await store.call("OpenProtection");
    await store.call("CheckKeyboard", main.id);
  }
</script>

<section aria-label="Key protection">
  <p class="fact">The keys of this device are not blocked: Windows gets them as before. Blocking needs a filter driver, and this version has none.</p>
  <p class="fact">Without a driver: if the device has a settings program of its own, let its buttons send F13 to F24. Then give these keys hotkeys in the Haribol settings. A hotkey keeps its key away from other programs.</p>
  {#if keyboards.length}
    <div class="choice">
      <span>Main keyboard</span>
      <SegmentedControl vertical label="Main keyboard" value={main?.id ?? null} options={keyboards.map(keyboard => ({ value: keyboard.id, label: keyboard.name, text: `${keyboard.name} (#${keyboard.number})` }))} onChange={id => { chosen = id; }} />
      <Button data-check="" title="Device actions stop during the check" onclick={() => void begin()}>Check</Button>
      {#if check}<Button variant="icon" path={ICONS.stop} label="End the check" onclick={() => void store.call("StopEditing")} />{/if}
    </div>
    {#if check}<p class={["result", check.isConfirmed && "good"]} role="status">{check.status}</p>{/if}
  {:else}
    <p class="hint">Connect a second keyboard. It must be a real one of this computer.</p>
  {/if}
</section>

<style>
  .fact { margin: 0 0 12px; }
  .hint { color: var(--karatala-color-muted); }
  .choice { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; }
  .result { margin: 12px 0 0; }
  .result.good { color: var(--theme-status-newer); }
</style>
