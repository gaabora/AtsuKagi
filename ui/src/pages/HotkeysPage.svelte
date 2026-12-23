<script lang="ts">
  // All key bindings in one list, laid out like the Keyboard shortcuts page of Rachana (SettingsDialog shortcut-list): groups with a small
  // heading, dense two-column rows with alternate shading, and the controls on the right. The top (title, filter, Add hotkey) stays in place
  // while the list scrolls. A click on the keys opens the recorder, the cross removes the binding, the pencil gives the binding another action.
  import Button from "@karatala/ui/UiButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import Notification from "@karatala/ui/UiNotification.svelte";
  import HotkeyControl from "../hotkeys/HotkeyControl.svelte";
  import { askRemoveActionHotkey, openActionRecorder } from "../hotkeys/assign";
  import { actionArgumentsOf, actionNameOf } from "../settings/actionText";
  import { actionChoiceFor, handlerWithChoice, humanizeHotkey, humanizeLabel } from "../settings/hotkeys";
  import type { PluginAction } from "../settings/types";
  import { useAppContext } from "../context";
  import { tick } from "svelte";

  const { store, recorder } = useAppContext();
  const PENCIL = "M3 17.25V21h3.75L17.81 9.94l-3.75-3.75zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75z";
  const PLUS = "M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6z";

  interface CatalogAction { action: PluginAction; group: string; key: string; label: string }

  /** Every action that can have a hotkey: General first, then the plugins in navigation order. */
  const catalog = $derived.by<CatalogAction[]>(() => {
    const pages = [{ title: "General", actions: store.state?.generalPage?.actions ?? [] }, ...store.visiblePluginPages.map(page => ({ title: page.title || page.id, actions: page.actions ?? [] }))];
    const seen = new Set<string>();
    const list: CatalogAction[] = [];
    for (const page of pages) {
      for (const action of page.actions) {
        const key = `${action.action ?? ""}`.trim();
        if (!key || seen.has(key)) continue;
        seen.add(key);
        list.push({ action, group: page.title, key, label: action.label || humanizeLabel(key) });
      }
    }
    return list;
  });
  const byName = $derived(new Map(catalog.map(item => [item.key, item])));
  const actionOptions = $derived(catalog.map(item => ({ value: item.key, label: `${item.group}: ${item.label}` })));

  interface Row { hotkey: string; handler: string; name: string; label: string; detail: string; group: string; action: PluginAction }

  let filter = $state("");
  const rows = $derived.by<Row[]>(() => store.hotkeyEntries.map(entry => {
    const name = actionNameOf(entry.action);
    const known = byName.get(name);
    const args = actionArgumentsOf(entry.action);
    return { hotkey: entry.hotKey, handler: entry.action.trim(), name, label: known?.label ?? humanizeLabel(name), detail: args, group: known?.group ?? "Other", action: known?.action ?? { action: name } };
  }));
  const shown = $derived.by(() => {
    const words = filter.trim().toLowerCase().split(/\s+/).filter(Boolean);
    return rows.filter(row => words.every(word => `${row.label} ${row.handler} ${row.group} ${row.detail} ${humanizeHotkey(row.hotkey)} ${row.hotkey}`.toLowerCase().includes(word)));
  });
  const groups = $derived.by(() => {
    const order = [...new Set(["General", ...catalog.map(item => item.group), "Other"])];
    const grouped = new Map<string, Row[]>();
    for (const row of shown) grouped.set(row.group, [...(grouped.get(row.group) ?? []), row]);
    return order.filter(group => grouped.has(group)).map(group => ({ group, rows: grouped.get(group)!.sort((first, second) => first.label.localeCompare(second.label) || first.hotkey.localeCompare(second.hotkey)) }));
  });

  // --- Changing the action of a binding ---
  let editing = $state("");
  let draftName = $state("");
  let draftChoice = $state("");
  let saving = $state(false);
  let message = $state("");
  const draftChoices = $derived(byName.get(draftName)?.action.firstArgChoices?.map(choice => `${choice}`.trim()).filter(Boolean) ?? []);
  const draftParameters = $derived((byName.get(draftName)?.action.params ?? []).map(param => param.key));

  function startEdit(row: Row): void {
    editing = row.hotkey;
    draftName = byName.has(row.name) ? row.name : "";
    draftChoice = draftName ? actionChoiceFor(row.name, row.handler, draftChoices, draftParameters)?.selected ?? "" : "";
    message = "";
  }
  function cancelEdit(): void { editing = ""; draftName = ""; draftChoice = ""; }
  /** The handler to save: the chosen action, with its first argument when it has a command list. Other arguments of the old handler stay. */
  function draftHandler(row: Row): string {
    if (!draftChoices.length) return draftName === row.name ? row.handler : draftName;
    const suffix = draftName === row.name ? actionChoiceFor(row.name, row.handler, draftChoices, draftParameters)?.suffix ?? "" : "";
    return handlerWithChoice(draftName, draftChoice, suffix);
  }
  async function saveEdit(row: Row): Promise<void> {
    if (!draftName || draftChoices.length && !draftChoice) return;
    const handler = draftHandler(row);
    if (handler === row.handler) { cancelEdit(); return; }
    saving = true;
    const result = await store.changeHotkeyAction(row.hotkey, handler);
    saving = false;
    if (!result.ok) { message = result.error || "Could not change the action. Try again."; return; }
    cancelEdit();
  }

  /** Removes after a confirmation. Then the focus goes to the next row, else the row before, else Add hotkey. */
  function askRemove(row: Row, trigger: HTMLElement): void {
    const order = groups.flatMap(group => group.rows.map(item => item.hotkey));
    const at = order.indexOf(row.hotkey);
    const neighbor = order[at + 1] ?? order[at - 1] ?? "";
    askRemoveActionHotkey(store, { ...row.action, label: row.label }, row.hotkey, trigger, async () => {
      await tick();
      const next = neighbor ? document.querySelector<HTMLElement>(`.shortcut-row[data-hotkey="${CSS.escape(neighbor)}"] .hotkey-assign`) : null;
      (next ?? addButton?.querySelector<HTMLElement>("button"))?.focus();
    });
  }

  // --- Adding a binding: choose the action, then the recorder takes the keys and the command ---
  let adding = $state(false);
  let addButton = $state<HTMLElement | null>(null);
  function chooseNew(name: string): void {
    const item = byName.get(name);
    adding = false;
    if (item) openActionRecorder(store, recorder, item.action, "", addButton, true);
  }
</script>

<div class="hotkeys-page">
  <div class="hotkeys-top">
    <header class="page-header">
      <h1>Hotkeys</h1>
      <p>All key bindings. Click the keys to change them, the pencil to choose another action, the cross to remove the binding.</p>
    </header>
    <div class="hotkeys-toolbar">
      <input class="hotkeys-filter" type="search" placeholder="Filter by key or action" aria-label="Filter hotkeys" spellcheck="false" bind:value={filter} onkeydown={event => { if (event.key === "Escape" && filter) { event.preventDefault(); event.stopPropagation(); filter = ""; } }} />
      <span class="hotkeys-count" aria-live="polite">{filter.trim() ? `${shown.length} of ${rows.length}` : `${rows.length} ${rows.length === 1 ? "binding" : "bindings"}`}</span>
      <span bind:this={addButton} class="hotkeys-add">
        <Button text="Add hotkey" path={PLUS} disabled={!catalog.length} onclick={() => { adding = !adding; cancelEdit(); }} />
      </span>
    </div>
    {#if adding}
      <div class="hotkeys-new" role="group" aria-label="New hotkey">
        <span>Action for the new hotkey</span>
        <Dropdown label="Action for the new hotkey" value="" placeholder="Choose an action" options={actionOptions} onChange={chooseNew} />
        <Button text="Cancel" onclick={() => adding = false} />
      </div>
    {/if}
  </div>

  {#if !rows.length}
    <p class="empty-page">No hotkeys are assigned. Use Add hotkey, or assign one on a plugin page.</p>
  {:else if !shown.length}
    <p class="empty-page">No hotkey matches "{filter.trim()}".</p>
  {:else}
    <div class="shortcut-list">
      {#each groups as { group, rows: items } (group)}
        <section class="shortcut-group" aria-label={group}>
          <h3>{group}</h3>
          {#each items as row (row.hotkey)}
            <div class="shortcut-row" class:is-editing={editing === row.hotkey} data-hotkey={row.hotkey} data-action-name={row.name}>
              {#if editing === row.hotkey}
                <!-- Escape from the dropdowns inside ends the edit; the group itself takes no focus. -->
                <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
                <div class="shortcut-edit" role="group" aria-label={`Action for ${humanizeHotkey(row.hotkey)}`} onkeydown={event => { if (event.key === "Escape" && !event.defaultPrevented && !saving) { event.preventDefault(); event.stopPropagation(); cancelEdit(); } }}>
                  <Dropdown label={`Action for ${humanizeHotkey(row.hotkey)}`} value={draftName} placeholder="Choose an action" options={actionOptions} disabled={saving} onChange={next => { draftName = next; draftChoice = ""; }} />
                  {#if draftChoices.length}
                    <Dropdown label="Command" value={draftChoice} placeholder="Choose a command" options={draftChoices.map(choice => ({ value: choice, label: choice }))} disabled={saving} onChange={next => draftChoice = next} />
                  {/if}
                </div>
                <div class="shortcut-controls">
                  <Button text="Save" tone="primary" disabled={saving || !draftName || draftChoices.length > 0 && !draftChoice} onclick={() => saveEdit(row)} />
                  <Button text="Cancel" disabled={saving} onclick={cancelEdit} />
                </div>
              {:else}
                <span class="shortcut-label" title={row.handler}>
                  <span>{row.label}</span>
                  {#if row.detail}<small>{row.detail}</small>{/if}
                </span>
                <div class="shortcut-controls">
                  <HotkeyControl hotkey={row.hotkey} label={row.label} onAssign={trigger => openActionRecorder(store, recorder, row.action, row.hotkey, trigger)} onRemove={trigger => askRemove(row, trigger)} />
                  <Button variant="icon" filled={false} path={PENCIL} class="shortcut-change-action" label={`Change action of ${humanizeHotkey(row.hotkey)}`} onclick={() => startEdit(row)} />
                </div>
              {/if}
            </div>
          {/each}
        </section>
      {/each}
    </div>
  {/if}
</div>

{#if message}<Notification text={message} tone="danger" group="hotkeys" onClose={() => message = ""} />{/if}

<style>
  /* The top stays in place over the scrolling list; it covers the top padding of .settings-content. */
  .hotkeys-top { position: sticky; top: -8px; z-index: 5; margin: -8px 0 0; padding: 8px 0 8px; background: var(--theme-workbench-background); }
  .hotkeys-top .page-header { padding-bottom: 8px; }
  .hotkeys-toolbar { display: flex; align-items: center; gap: 8px; }
  .hotkeys-filter { flex: 1 1 auto; min-width: 120px; max-width: 360px; }
  .hotkeys-count { flex: 1 1 auto; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); white-space: nowrap; }
  .hotkeys-add { display: contents; }
  .hotkeys-new { display: grid; grid-template-columns: auto minmax(160px, 360px) auto; justify-content: start; align-items: center; gap: 8px; margin-top: 8px; padding: 6px 8px; border-radius: var(--karatala-radius-control, 5px); background: color-mix(in srgb, var(--theme-workbench-foreground) 6%, transparent); }
  .hotkeys-new > span { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }

  /* Rachana shortcut list (themes/dialogs.css): groups with a muted heading, rows in two columns with alternate shading. */
  .shortcut-list { margin: 4px 0 8px; }
  .shortcut-group { margin-bottom: 16px; }
  .shortcut-group h3 { margin: 0 0 6px; font-size: 12px; font-weight: 600; color: var(--theme-workbench-muted); }
  .shortcut-row { display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 12px; align-items: center; min-height: 30px; padding: 3px 8px; border-radius: var(--karatala-radius-control, 5px); }
  .shortcut-row:nth-child(even) { background: color-mix(in srgb, var(--theme-workbench-foreground) 4%, transparent); }
  .shortcut-row:hover, .shortcut-row:focus-within { background: color-mix(in srgb, var(--theme-workbench-foreground) 8%, transparent); }
  .shortcut-row.is-editing { background: color-mix(in srgb, var(--theme-workbench-foreground) 6%, transparent); outline: 1px solid color-mix(in srgb, var(--theme-workbench-border) 70%, transparent); }
  .shortcut-label { display: grid; min-width: 0; }
  .shortcut-label > span, .shortcut-label > small { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .shortcut-label > small { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .shortcut-controls { display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 4px; min-width: 0; }
  .shortcut-edit { display: flex; flex-wrap: wrap; gap: 6px; min-width: 0; }
  .shortcut-edit :global(.ui-dropdown) { flex: 1 1 200px; min-width: 0; max-width: 360px; }
  /* The pencil shows on the row under the pointer or with the focus, like the row tools in KoMandir lists. */
  .shortcut-row :global(.shortcut-change-action) { opacity: 0.55; }
  .shortcut-row:hover :global(.shortcut-change-action), .shortcut-row:focus-within :global(.shortcut-change-action) { opacity: 1; }
  @media (max-width: 560px) { .shortcut-row { grid-template-columns: minmax(0, 1fr); } .shortcut-controls { justify-content: flex-start; } .hotkeys-new { grid-template-columns: minmax(0, 1fr); } }
</style>
