<script lang="ts">
  // The window of Device Input: the devices on the left, the chosen one on the right, and the diagnostics as a second page.
  import { onMount } from "svelte";
  import { installHoverInput } from "@karatala/karatala-ts/dom-input/hover-input";
  import { provideKomandirUiHost } from "@karatala/ui/host.ts";
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import Tooltip from "@karatala/ui/UiTooltip.svelte";
  import WindowTitleBar from "@karatala/ui/UiWindowTitleBar.svelte";
  import WindowIcon from "@karatala/ui/UiWindowIcon.svelte";
  import ConfirmLayer from "../overlays/ConfirmLayer.svelte";
  import { THEME_FIELD } from "../settings/store.svelte";
  import { applyTheme, resolveTheme } from "../theme";
  import { applyMotion, watchSystemMotion } from "../motion";
  import { readOwnTheme } from "../themes/ownThemes";
  import DevicePanel from "./DevicePanel.svelte";
  import DiagnosticsPanel from "./DiagnosticsPanel.svelte";
  import { ICONS } from "./icons";
  import type { DeviceStore, Section } from "./store.svelte";
  import type { DeviceGroup } from "./types";

  let { store }: { store: DeviceStore } = $props();
  provideKomandirUiHost({});
  const SECTIONS = [{ value: "devices" as const, label: "Devices", text: "devices" }, { value: "diagnostics" as const, label: "Diagnostics: find a device and see its events", text: "diagnostics" }];
  const now = $derived(store.state);
  const iconOf = (group: DeviceGroup) => group.isK20 ? ICONS.dial : group.isMouse ? ICONS.mouse : group.isKeyboard ? ICONS.keyboard : ICONS.buttons;

  onMount(() => {
    const removeHover = installHoverInput(window), stop = store.start();
    return () => { removeHover?.(); stop(); };
  });

  const systemDarkQuery = window.matchMedia("(prefers-color-scheme: dark)");
  let systemDark = $state(systemDarkQuery.matches);
  onMount(() => {
    const update = (event: MediaQueryListEvent) => { systemDark = event.matches; };
    systemDarkQuery.addEventListener("change", update);
    return () => systemDarkQuery.removeEventListener("change", update);
  });
  const generalValue = (key: string) => store.look?.generalPage?.sections?.flatMap(section => section.fields ?? []).find(field => field.key === key)?.value;
  let systemMotion = $state(0);
  onMount(() => watchSystemMotion(() => { systemMotion += 1; }));
  $effect(() => { void systemMotion; applyMotion(generalValue("Motion")); });
  $effect(() => { applyTheme(resolveTheme(generalValue(THEME_FIELD), store.look?.theme, systemDark), readOwnTheme(store.look?.ownTheme).colors); });
  $effect(() => {
    const zoom = Math.min(200, Math.max(50, Number(generalValue("UIScalingPercent")) || 100)) / 100;
    document.documentElement.style.zoom = `${zoom}`;
    document.documentElement.style.setProperty("--settings-zoom", `${zoom}`);
  });
</script>

<div class="device-window">
  <div class="title-bar">
    <!-- The window buttons are the shared ones: the icons of UiWindowIcon, and the red close cross of the title bar itself. -->
    <WindowTitleBar onclose={() => void store.close()} closeLabel="Close. Running devices go on.">
      {#snippet heading()}<span class="window-title">Device input</span>{/snippet}
      {#snippet center()}<div class="sections"><SegmentedControl label="Page" value={store.section} options={SECTIONS} onChange={(section: Section) => void store.show(section)} /></div>{/snippet}
      {#snippet actions()}{#if store.host.isExample}<span class="example-note">Examples</span>{/if}{/snippet}
      <Button variant="icon" filled={false} label="Minimize" onclick={() => void store.call("Minimize")}><WindowIcon name="minimize" /></Button>
    </WindowTitleBar>
  </div>

  {#if !now}
    <p class="waiting" role="status">{store.error || "Reading the devices..."}</p>
  {:else if store.section === "diagnostics"}
    <main class="content wide"><DiagnosticsPanel {store} /></main>
  {:else}
    <aside class="device-list">
      <nav aria-label="Devices">
        {#each now.groups as group (group.id)}
          {@const isRunning = group.inputs.some(input => input.isRunning)}
          <Button variant="row" class="device-row" aria-current={group.id === now.selected ? "page" : undefined} title={`${group.name} (#${group.number})${isRunning ? ", running" : ""}`} data-device={group.id} onclick={() => void store.select(group.id)}>
            <Icon path={iconOf(group)} size={16} />
            <span class="device-name">{group.name}</span>
            {#if group.count}<small aria-label={`${group.count} assignments`}>{group.count}</small>{/if}
            <span class="dot" class:on={isRunning} aria-hidden="true"></span>
          </Button>
        {:else}
          <p class="none">No devices. Connect one.</p>
        {/each}
      </nav>
      <div class="list-tools">
        <Button variant="icon" filled={false} label="Read the list again" onclick={() => void store.call("Refresh")}><Icon name="navigation.reload" size={16} /></Button>
        <Button title="Stop all devices and their actions" disabled={!now.isRunning} path={ICONS.stop} text="all" label="Stop all" data-stop-all="" onclick={() => void store.call("StopAll")} />
      </div>
    </aside>
    <main class="content"><DevicePanel {store} /></main>
  {/if}
</div>
<ConfirmLayer />
<Tooltip />

<style>
  .device-window { display: grid; grid-template-columns: 220px minmax(0, 1fr); grid-template-rows: auto minmax(0, 1fr); height: calc(100vh / var(--settings-zoom, 1)); background: var(--karatala-color-background); color: var(--karatala-color-text); }
  .title-bar { grid-column: 1 / -1; display: flex; flex-direction: column; }
  .title-bar :global(.window-heading) { -webkit-app-region: drag; }
  .title-bar :global(.window-heading button) { -webkit-app-region: no-drag; }
  .window-title { min-width: 0; padding-left: 8px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: var(--ui-weight-strong); }
  .sections { display: flex; justify-content: center; }
  .example-note { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .waiting { grid-column: 1 / -1; margin: 24px; color: var(--karatala-color-muted); }
  .device-list { display: grid; grid-template-rows: minmax(0, 1fr) auto; min-height: 0; padding: 8px; gap: 8px; }
  .device-list nav { display: flex; flex-direction: column; gap: 2px; overflow: auto; }
  .device-list :global(.device-row) { display: flex; align-items: center; gap: 8px; width: 100%; padding: 7px 10px; border-radius: var(--karatala-radius-control, 5px); color: var(--karatala-color-text); background: transparent; text-align: left; }
  .device-list :global(.device-row:hover:where([data-ui-hover="true"] *)) { background: var(--theme-workbench-hover); }
  .device-list :global(.device-row[aria-current="page"]) { color: var(--karatala-color-on-accent); background: var(--karatala-color-accent); }
  .device-list :global(.device-row:focus-visible) { outline: none; box-shadow: inset 0 -2px 0 var(--karatala-color-edge); }
  .device-name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .device-list small { font-size: var(--ui-font-small); opacity: 0.75; }
  .dot { flex: none; width: 8px; height: 8px; border-radius: 50%; }
  .dot.on { background: var(--theme-status-newer); box-shadow: 0 0 0 1px var(--karatala-color-background); }
  .none { margin: 8px; color: var(--karatala-color-muted); }
  .list-tools { display: flex; align-items: center; justify-content: space-between; }
  .content { min-width: 0; overflow: auto; padding: 8px 24px 24px 16px; }
  .content.wide { grid-column: 1 / -1; padding-left: 24px; }
  @media (max-width: 560px) { .device-window { grid-template-columns: 52px minmax(0, 1fr); } .device-name, .device-list small { display: none; } .list-tools { flex-direction: column; } .content { padding: 8px 12px 16px; } }
</style>
