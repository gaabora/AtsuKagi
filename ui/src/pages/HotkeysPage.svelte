<script lang="ts">
  // Current key bindings. Bindings change on the General page or the plugin pages.
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import { hotkeyKeycaps, humanizeHotkey } from "../settings/hotkeys";
  import type { SettingsStore } from "../settings/store.svelte";

  let { store }: { store: SettingsStore } = $props();
</script>

<header class="page-header">
  <h1>Hotkeys</h1>
  <p>Current key bindings. Change bindings on the General page or on a plugin page.</p>
</header>

{#if store.hotkeyEntries.length}
  <table class="hotkeys-table">
    <thead><tr><th scope="col">Hotkey</th><th scope="col">Action</th></tr></thead>
    <tbody>
      {#each store.hotkeyEntries as entry (entry.hotKey)}
        <tr data-hotkey={entry.hotKey}>
          <td title={entry.hotKey}>
            <span class="keys" aria-label={humanizeHotkey(entry.hotKey)}>
              {#each hotkeyKeycaps(entry.hotKey) as key, idx (idx)}{#if key === "&"}<span class="joiner">&amp;</span>{:else}<Keycap text={key} tone="gray" />{/if}{/each}
            </span>
          </td>
          <td><code>{entry.action}</code></td>
        </tr>
      {/each}
    </tbody>
  </table>
{:else}
  <p class="empty-page">No hotkeys are assigned.</p>
{/if}

<style>
  .hotkeys-table { width: 100%; border-collapse: collapse; border-radius: 8px; overflow: hidden; background: var(--theme-workbench-surface); }
  th { padding: 8px 12px; text-align: left; font-weight: var(--ui-weight-strong); color: var(--theme-workbench-muted); }
  td { padding: 7px 12px; border-top: 1px solid color-mix(in srgb, var(--theme-workbench-border) 45%, transparent); vertical-align: middle; }
  td:first-child { width: 40%; }
  .keys { display: inline-flex; flex-wrap: wrap; gap: 3px; align-items: center; }
  .joiner { color: var(--theme-workbench-muted); }
  code { font-size: var(--ui-font-small); overflow-wrap: anywhere; }
</style>
