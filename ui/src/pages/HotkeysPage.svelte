<script lang="ts">
  // Current key bindings in the shared data table. Bindings change on the General page or the plugin pages.
  import DataTable from "@karatala/ui/UiDataTable.svelte";
  import TableRow from "@karatala/ui/UiTableRow.svelte";
  import ColumnHeader from "@karatala/ui/UiColumnHeader.svelte";
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import { hotkeyKeycaps, humanizeHotkey } from "../settings/hotkeys";
  import type { SettingsStore } from "../settings/store.svelte";

  let { store }: { store: SettingsStore } = $props();

  type SortColumn = "hotkey" | "action";
  let sortColumn = $state<SortColumn>("hotkey");
  let ascending = $state(true);
  let keyWidth = $state(260);

  const rows = $derived.by(() => {
    const list = store.hotkeyEntries.map(entry => ({ entry, hotkeyText: humanizeHotkey(entry.hotKey) }));
    const direction = ascending ? 1 : -1;
    return list.sort((first, second) => direction * (sortColumn === "hotkey" ? first.hotkeyText.localeCompare(second.hotkeyText) : first.entry.action.localeCompare(second.entry.action)));
  });

  function sortBy(column: SortColumn): void {
    if (sortColumn === column) ascending = !ascending;
    else { sortColumn = column; ascending = true; }
  }
  const sorted = (column: SortColumn) => sortColumn === column ? (ascending ? "ascending" : "descending") : undefined;
</script>

<header class="page-header">
  <h1>Hotkeys</h1>
  <p>Current key bindings. Change bindings on the General page or on a plugin page.</p>
</header>

{#if rows.length}
  <div class="hotkeys-table">
    <DataTable role="table" aria-label="Hotkeys" style={`--table-columns: ${keyWidth}px minmax(160px, 1fr); --table-min-width: 360px`}>
      <div class="ui-table-header" role="row">
        <ColumnHeader label="Hotkey" sorted={sorted("hotkey")} width={keyWidth} minimum={120} onSort={() => sortBy("hotkey")} onResize={next => keyWidth = next} onReset={() => keyWidth = 260} />
        <ColumnHeader label="Action" sorted={sorted("action")} onSort={() => sortBy("action")} />
      </div>
      {#each rows as row (row.entry.hotKey)}
        <TableRow data-hotkey={row.entry.hotKey}>
          <span role="cell" title={row.entry.hotKey}>
            <span class="keys" aria-label={row.hotkeyText}>
              {#each hotkeyKeycaps(row.entry.hotKey) as key, idx (idx)}{#if idx && key !== "&" && hotkeyKeycaps(row.entry.hotKey)[idx - 1] !== "&"}<span class="joiner" aria-hidden="true">+</span>{/if}{#if key === "&"}<span class="joiner">&amp;</span>{:else}<Keycap text={key} tone="light" />{/if}{/each}
            </span>
          </span>
          <span role="cell" title={row.entry.action}><code>{row.entry.action}</code></span>
        </TableRow>
      {/each}
    </DataTable>
  </div>
{:else}
  <p class="empty-page">No hotkeys are assigned.</p>
{/if}

<style>
  .hotkeys-table { overflow-x: auto; border-radius: var(--karatala-radius-control, 5px); }
  .hotkeys-table :global(.ui-table-row) { min-height: 32px; }
  .keys { display: inline-flex; flex-wrap: nowrap; gap: 2px; padding-bottom: 4px; align-items: center; }
  /* As UiHotkeyEditor: light keycaps joined by a small muted "+". */
  .joiner { color: var(--karatala-color-muted, var(--theme-workbench-muted)); font-size: var(--ui-font-small, 11px); }
  code { overflow: hidden; text-overflow: ellipsis; font-size: var(--ui-font-small); }
</style>
