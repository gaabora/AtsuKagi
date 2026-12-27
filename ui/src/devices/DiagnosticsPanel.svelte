<script lang="ts">
  // Diagnostics: which row is my device, what does it send, and a report to copy. Finding and watching stop the device actions.
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import { isOk } from "../host/HostBridge";
  import { ICONS } from "./icons";
  import type { DeviceStore } from "./store.svelte";

  let { store }: { store: DeviceStore } = $props();
  const FIND = [{ value: "off" as const, label: "Do not search", text: "off" }, { value: "unplug" as const, label: "Unplug the device: its rows get a mark", text: "by unplugging" }, { value: "button" as const, label: "Press a button of the device: its rows get a mark", text: "by a button" }];
  const shown = $derived(store.state?.diagnostics);
  let chosen = $state("");
  let isDirect = $state(false);
  let hasMouse = $state(false);
  let hasMovement = $state(false);
  let copied = $state("");
  const row = $derived(shown?.rows.find(entry => entry.path === chosen));

  async function call(name: string, ...args: unknown[]): Promise<void> { copied = ""; await store.call(name, ...args); }
  const watch = (path: string) => call("Watch", path, isDirect && !!path, hasMouse, hasMovement);

  async function copy(): Promise<void> {
    const reply = await store.call("GetReport");
    try {
      if (!isOk(reply)) throw new Error(reply.error);
      await navigator.clipboard.writeText(`${reply.report}`);
      copied = "Copied. The report has the paths of your devices.";
    } catch (error) {
      copied = `The report was not copied: ${(error as Error).message}`;
    }
  }
</script>

{#if shown}
  <div class="tools">
    <span>Find</span>
    <SegmentedControl label="Find a device" value={shown.find || "off"} options={FIND} onChange={find => void call("Find", find === "off" ? "" : find)} />
    <span class="space"></span>
    <Button path={ICONS.copy} text="report" label="Copy the report" data-report="" onclick={() => void copy()} />
  </div>
  <p class={store.state?.isProblem && !copied ? "problem" : "hint"} role="status">{copied || store.error || store.state?.status}</p>
  {#if shown.isRemote}<p class="problem">This is a remote desktop. Windows shows only a part of the devices here.</p>{/if}

  <div class="rows" role="listbox" aria-label="Inputs of the devices">
    {#each shown.rows as entry (entry.path)}
      <button type="button" role="option" aria-selected={entry.path === chosen} class:gone={!entry.isConnected} class:marked={!!entry.mark} data-row={entry.number} onclick={() => { chosen = entry.path; isDirect = !entry.isObserved; }}>
        <span>#{entry.number}</span><span>{entry.name}</span><span>{entry.role}</span><span>{entry.mark ? `${entry.mark}${entry.hits > 1 ? ` x${entry.hits}` : ""}` : entry.state}</span>
      </button>
    {/each}
  </div>
  {#if row}<p class="details">{row.details}<br />{row.path}</p>{/if}

  <div class="tools">
    <span>Watch</span>
    <Button path={ICONS.start} text={row ? `#${row.number}` : "row"} label="Watch the chosen row" disabled={!row?.isConnected} data-watch="" onclick={() => void watch(chosen)} />
    <Button path={ICONS.start} text="all" label="Watch all" data-watch-all="" onclick={() => void watch("")} />
    <Button variant="icon" path={ICONS.stop} label="Stop watching" disabled={!shown.isWatching} onclick={() => void call("StopWatching")} />
    <Switch compact checked={isDirect} label="Read the HID reports of the row directly" disabled={!row || !row.isObserved} onChange={on => { isDirect = on; }} /><span>HID reports</span>
    <Switch compact checked={hasMouse} label="Also mouse buttons and the wheel" onChange={on => { hasMouse = on; }} /><span>mouse</span>
    <Switch compact checked={hasMovement} label="Also mouse movement" onChange={on => { hasMovement = on; }} /><span>movement</span>
    <span class="space"></span>
    <Button variant="icon" filled={false} tone="danger" path={ICONS.remove} label="Clear the events" disabled={!shown.events.length} onclick={() => void call("ClearEvents")} />
  </div>
  <!-- The newest event is first, so it is in sight without scrolling. -->
  <div class="events" role="log" aria-label="Events">
    {#each shown.events.toReversed() as event, idx (shown.events.length - idx)}<p><span>{event.tick}</span><span>{event.device}</span><span>{event.kind}</span><span>{event.text}</span></p>{:else}<p class="hint">No events yet.</p>{/each}
  </div>
{:else}<p class="hint">Reading the devices...</p>{/if}

<style>
  .tools { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; margin: 8px 0; }
  .space { flex: 1; }
  .hint { color: var(--karatala-color-muted); }
  .problem { color: var(--delete); }
  .rows, .events { overflow: auto; border-radius: var(--karatala-radius-control, 5px); background: var(--karatala-color-surface); }
  .rows { max-height: 38vh; }
  .rows button { display: grid; grid-template-columns: 40px minmax(0, 2fr) minmax(0, 1.2fr) minmax(0, 1fr); gap: 8px; width: 100%; padding: 5px 10px; border: 0; color: inherit; background: transparent; text-align: left; }
  .rows button:nth-child(odd) { background: color-mix(in srgb, var(--karatala-color-text) 4%, transparent); }
  .rows button:focus-visible { outline: none; box-shadow: inset 0 -2px 0 var(--karatala-color-edge); }
  .rows button.marked { box-shadow: inset 3px 0 0 var(--theme-status-newer); }
  .rows button.gone { opacity: 0.6; }
  .rows button[aria-selected="true"] { color: var(--karatala-color-on-selection); background: var(--karatala-color-selection); }
  .rows span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .details { margin: 6px 0; overflow-wrap: anywhere; user-select: text; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .events { min-height: 80px; max-height: 34vh; padding: 4px 0; font-size: var(--ui-font-small); user-select: text; }
  .events p { display: grid; grid-template-columns: 90px minmax(0, 1fr) 80px minmax(0, 2.4fr); gap: 8px; margin: 0; padding: 2px 10px; }
  .events p.hint { display: block; }
  .events span { overflow-wrap: anywhere; }
</style>
