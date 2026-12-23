<script lang="ts">
  // Plugin enable switches and per-plugin log levels. Enable changes need an app reload; log levels apply at once.
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import { LOG_LEVELS } from "../settings/types";
  import type { SettingsStore } from "../settings/store.svelte";

  let { store }: { store: SettingsStore } = $props();

  const plugins = $derived(store.state?.plugins);
  const levelOptions = $derived.by(() => {
    const globalLevel = Number(plugins?.globalDebugLevel ?? 0);
    return [
      { value: "-1", label: `Use global (${globalLevel} - ${LOG_LEVELS[globalLevel] ?? "Unknown"})` },
      ...LOG_LEVELS.map((name, level) => ({ value: `${level}`, label: `${level} - ${name}` })),
    ];
  });

  function titleFor(pluginId: string): string {
    // A plugin with no settings page sends no title, so its id is split into words: "RDPWindowHandler" gives "RDP Window Handler", as in its descriptor.
    return `${plugins?.pages.find(page => page.id === pluginId)?.title || `${pluginId}`.replace(/([a-z\d])([A-Z])/g, "$1 $2").replace(/([A-Z]+)([A-Z][a-z])/g, "$1 $2")}`;
  }

  function levelFor(pluginId: string): string {
    const levels = plugins?.debugLevels ?? {};
    return Object.hasOwn(levels, pluginId) ? `${Number(levels[pluginId])}` : "-1";
  }
</script>

<header class="page-header">
  <h1>Plugins</h1>
  <p>Turn plugins on or off and choose how much each plugin writes to the log. Reload the app to apply an on or off change.</p>
</header>

<section class="plugin-list" aria-label="Plugins">
  {#each plugins?.available ?? [] as pluginId (pluginId)}
    {@const enabled = !(plugins?.disabled ?? []).includes(pluginId)}
    {@const toggleError = store.errors[`plugin-toggle:${pluginId}`]}
    {@const levelError = store.errors[`plugin-debug:${pluginId}`]}
    <div class="plugin-row" data-plugin-id={pluginId}>
      <div class="plugin-name">
        <span>{titleFor(pluginId)}</span>
        <small>{enabled ? "Enabled" : "Disabled"}{store.changedPlugins[pluginId] ? " - reload needed" : ""}</small>
      </div>
      <Switch compact label={`Enable ${titleFor(pluginId)}`} checked={enabled} onChange={next => store.togglePlugin(pluginId, next)} />
      <div class="plugin-level">
        <span class="level-label">Log level</span>
        <Dropdown label={`${titleFor(pluginId)} log level`} value={levelFor(pluginId)} options={levelOptions} onChange={next => store.setPluginDebugLevel(pluginId, Number(next))} />
      </div>
      {#if toggleError || levelError}<p class="setting-error" role="alert">{toggleError || levelError}</p>{/if}
    </div>
  {/each}
</section>

<style>
  .plugin-list { padding: 0 16px; border-radius: var(--karatala-radius-control, 5px); background: var(--karatala-color-surface); }
  .plugin-row { display: grid; grid-template-columns: minmax(0, 1fr) auto minmax(180px, 240px); align-items: center; gap: 4px 20px; margin: 0 -16px; padding: 5px 16px; }
  /* Full width stripes as in the settings cards; the first and last rows take the round corners of the list. */
  .plugin-row:first-child { border-radius: var(--karatala-radius-control, 5px) var(--karatala-radius-control, 5px) 0 0; }
  .plugin-row:last-child { border-radius: 0 0 var(--karatala-radius-control, 5px) var(--karatala-radius-control, 5px); }
  .plugin-row:nth-child(even) { background: color-mix(in srgb, var(--karatala-color-text) 4%, transparent); }
  .plugin-name { display: grid; gap: 2px; min-width: 0; }
  .plugin-name small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .plugin-level { display: flex; align-items: center; gap: 8px; min-width: 0; }
  .plugin-level :global(.ui-dropdown) { flex: 1; min-width: 0; }
  .level-label { color: var(--karatala-color-muted); font-size: var(--ui-font-small); white-space: nowrap; }
  .setting-error { grid-column: 1 / -1; margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  @media (max-width: 620px) { .plugin-row { grid-template-columns: minmax(0, 1fr) auto; } .plugin-level { grid-column: 1 / -1; } }
</style>
