<script lang="ts">
  // All key bindings in one list, laid out like the Keyboard shortcuts page of Rachana (SettingsDialog shortcut-list): groups with a small
  // heading, dense two-column rows with alternate shading, and the controls on the right. The top (title, filter, Add hotkey) stays in place
  // while the list scrolls. A click on the keys opens the recorder, the cross removes the binding, the pencil opens the action editor under the row.
  import { onMount, tick, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import TabSurface from "@karatala/ui/UiTabSurface.svelte";
  import ActionEditor from "../actions/ActionEditor.svelte";
  import { actionWords, missingParameters, readAction, writeAction } from "../actions/actionForm";
  import HotkeyControl from "../hotkeys/HotkeyControl.svelte";
  import { askRemoveActionHotkey, openActionRecorder, type StagedHotkey } from "../hotkeys/assign";
  import { automaticWindow } from "../hotkeys/automaticWindow";
  import { confirmation } from "../overlays/confirm.svelte";
  import { actionNameOf } from "../settings/actionText";
  import { humanizeHotkey, humanizeLabel } from "../settings/hotkeys";
  import { HOTKEYS_PAGE, type SaveResult } from "../settings/store.svelte";
  import type { ParameterProblem, PluginAction, WindowExclusions } from "../settings/types";
  import { autoCheck, exclusionWords, noExclusions, sameExclusions } from "../windows/exclusions";
  import ExclusionsEditor from "../windows/ExclusionsEditor.svelte";
  import WindowListsPanel from "../windows/WindowListsPanel.svelte";
  import { useAppContext } from "../context";

  const { store, recorder } = useAppContext();
  const ids = $props.id();
  const PENCIL = "M3 17.25V21h3.75L17.81 9.94l-3.75-3.75zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75z";
  const PLUS = "M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6z";

  const TABS = [{ value: "keys", label: "Hotkeys" }, { value: "lists", label: "Window lists" }] as const;
  let tab = $state<typeof TABS[number]["value"]>("keys");
  // A search or log target is a hotkey, so its tab must be open.
  $effect(() => { if (store.reveal?.page === HOTKEYS_PAGE) tab = "keys"; });

  /** Each tab has its own editor with a leave guard, which asks before changed values are lost. */
  async function openTab(next: typeof tab): Promise<void> {
    if (next === tab || store.leaveGuard && !(await store.leaveGuard({ page: HOTKEYS_PAGE }))) return;
    adding = false;
    draft = null;
    tab = next;
    await tick();
    document.getElementById(`${ids}-tab-${next}`)?.focus();
  }

  const catalog = $derived(store.actionCatalog);
  const byName = $derived(new Map(catalog.map(item => [item.key, item])));
  const actionOptions = $derived(catalog.map(item => ({ value: item.key, label: `${item.group}: ${item.label}` })));

  interface Row { hotkey: string; handler: string; name: string; label: string; detail: string; off: string; exclusions?: WindowExclusions; routed: boolean; group: string; action: PluginAction }

  let filter = $state("");
  const rows = $derived.by<Row[]>(() => store.hotkeyEntries.map(entry => {
    const name = actionNameOf(entry.action);
    const known = byName.get(name);
    // Mouse hotkeys usually work under the cursor, so there the active window is worth a word.
    const detail = actionWords(entry.action, store.actionLookup, automaticWindow(entry.hotKey) === "cursor");
    return { hotkey: entry.hotKey, handler: entry.action.trim(), name, label: known?.label ?? humanizeLabel(name), detail, off: entry.routed ? "" : exclusionWords(entry.exclusions), exclusions: entry.exclusions, routed: !!entry.routed, group: known?.group ?? "Other", action: known?.action ?? { action: name } };
  }));
  const shown = $derived.by(() => {
    const words = filter.trim().toLowerCase().split(/\s+/).filter(Boolean);
    // The row with the open editor stays, so the filter never hides unsaved values.
    return rows.filter(row => row.hotkey === draft?.hotkey || words.every(word => `${row.label} ${row.handler} ${row.group} ${row.detail} ${row.off} ${humanizeHotkey(row.hotkey)} ${row.hotkey}`.toLowerCase().includes(word)));
  });
  const groups = $derived.by(() => {
    const order = [...new Set(["General", ...catalog.map(item => item.group), "Other"])];
    const grouped = new Map<string, Row[]>();
    for (const row of shown) grouped.set(row.group, [...(grouped.get(row.group) ?? []), row]);
    return order.filter(group => grouped.has(group)).map(group => ({ group, rows: grouped.get(group)!.sort((first, second) => first.label.localeCompare(second.label) || first.hotkey.localeCompare(second.hotkey)) }));
  });

  // --- The action editor: under a row, or at the top for new keys whose action still needs values (staged). One at a time. ---
  interface Draft { hotkey: string; original: string; text: string; originalExclusions?: WindowExclusions; exclusions: WindowExclusions; routed?: boolean; problems: ParameterProblem[]; staged?: StagedHotkey }
  let draft = $state.raw<Draft | null>(null);
  let saving = $state(false);
  let editorNode = $state<HTMLElement | null>(null);

  const canonical = (text: string) => { const read = readAction(text, store.actionLookup); return read ? writeAction(read.action, read.values) : text.trim(); };
  const dirty = $derived(!!draft && (!!draft.staged || canonical(draft.text) !== canonical(draft.original) || !sameExclusions(draft.exclusions, draft.originalExclusions)));
  const focused = () => document.activeElement instanceof HTMLElement ? document.activeElement : null;
  const rowNode = (hotkey: string) => document.querySelector<HTMLElement>(`.shortcut-row[data-hotkey="${CSS.escape(hotkey)}"]`);

  function startEdit(hotkey: string, handler: string): void {
    adding = false;
    const row = rows.find(entry => entry.hotkey === hotkey);
    draft = { hotkey, original: handler, text: handler, originalExclusions: row?.exclusions, exclusions: row?.exclusions ?? noExclusions(), routed: row?.routed, problems: [] };
  }

  /** Closes the editor without saving. The focus goes back to the pencil of the row, or to Add hotkey for new keys. */
  async function closeEditor(focus = true): Promise<void> {
    const hotkey = draft?.staged ? "" : draft?.hotkey ?? "";
    draft = null;
    if (!focus) return;
    await tick();
    ((hotkey && rowNode(hotkey)?.querySelector<HTMLElement>(".shortcut-change-action")) || addButton?.querySelector<HTMLElement>("button"))?.focus();
  }

  /** Asks before changed values are lost: Save, Discard or Cancel. Returns true when the editor is closed. */
  async function leaveEditor(focus = false): Promise<boolean> {
    if (saving) return false;
    if (draft && dirty) {
      const choice = await confirmation.chooseLeave({ label: "Save changes?", message: `The action of ${humanizeHotkey(draft.staged?.hotkey ?? draft.hotkey)} has changes that are not saved.`, trigger: focused(), save });
      if (choice === "cancel") return false;
    }
    await closeEditor(focus);
    return true;
  }

  /** New keys: a hotkey field that has them gives them up only after the host agreed with the action. */
  async function saveStaged(staged: StagedHotkey, text: string, exclusions: WindowExclusions): Promise<SaveResult> {
    if (staged.conflict) {
      const problems = await store.checkAction(text);
      if (problems.length) return { ok: false, problems };
      const removed = await staged.conflict.replace();
      if (!removed.ok) return { ok: false, error: `Could not remove ${humanizeHotkey(staged.hotkey)} from ${staged.conflict.owner}: ${removed.error || "the host did not accept the change"}.` };
      if (draft) draft = { ...draft, staged: { ...staged, conflict: undefined } };
    }
    return store.applyActionHotkey(actionNameOf(text), staged.hotkey, "", staged.allowRisky, text, staged.takeFrom, true, $state.snapshot(exclusions));
  }

  /** Saves the values with one host call. Problems show at their fields, and the editor stays open. */
  async function save(): Promise<boolean> {
    const open = draft;
    if (!open || saving) return false;
    const text = open.text.trim();
    let result: SaveResult = { ok: true };
    const missing = missingParameters(text, store.actionLookup);
    if (missing.length) result = { ok: false, problems: missing };
    else if (open.staged || text !== open.original || !sameExclusions(open.exclusions, open.originalExclusions)) {
      saving = true;
      result = open.staged ? await saveStaged(open.staged, text, open.exclusions) : await store.changeHotkeyAction(open.hotkey, text, open.routed ? undefined : $state.snapshot(open.exclusions));
      saving = false;
    }
    if (result.ok) return true;
    if (draft) draft = { ...draft, problems: result.problems?.length ? result.problems : [{ parameter: "", path: "", message: result.error || "Could not change the action. Try again." }] };
    await tick();
    editorNode?.querySelector<HTMLElement>("[aria-invalid='true']")?.focus();
    return false;
  }

  async function saveAndClose(): Promise<void> {
    const hotkey = draft?.staged?.hotkey ?? draft?.hotkey ?? "";
    if (!(await save())) return;
    draft = null;
    await tick();
    rowNode(hotkey)?.querySelector<HTMLElement>(".shortcut-change-action")?.focus();
  }

  async function togglePencil(row: Row): Promise<void> {
    if (draft && !draft.staged && draft.hotkey === row.hotkey) { await leaveEditor(true); return; }
    if (!(await leaveEditor())) return;
    startEdit(row.hotkey, row.handler);
    void showEditor();
  }

  /** Escape in the open row ends the edit. A button gives up the focus after a mouse click (releasePointerFocus), so Escape without a focused element counts too. */
  function onEditorKey(event: KeyboardEvent): void {
    if (event.key !== "Escape" || event.defaultPrevented || !draft || saving || confirmation.leave || confirmation.current) return;
    if (!(event.target instanceof Element) || event.target !== document.body && !event.target.closest(".shortcut-item.is-editing")) return;
    event.preventDefault();
    void leaveEditor(true);
  }

  // A row that is gone (removed by the host or another page) has nothing to edit.
  $effect(() => { const known = new Set(rows.map(row => row.hotkey)); untrack(() => { if (draft && !draft.staged && !known.has(draft.hotkey)) draft = null; }); });
  // Leaving the page or closing the window with changed values asks first.
  const guard = () => leaveEditor();
  onMount(() => () => { if (store.leaveGuard === guard) store.leaveGuard = null; });
  $effect(() => { store.leaveGuard = dirty ? guard : (store.leaveGuard === guard ? null : store.leaveGuard); });
  $effect(() => { const active = dirty; untrack(() => void store.host.setCloseGuard(active)); return () => { void store.host.setCloseGuard(false); }; });

  // --- Keys and removal ---
  async function assignKeys(row: Row, trigger: HTMLElement): Promise<void> {
    if (!(await leaveEditor())) return;
    // Save in the question above can give the row another action.
    const current = rows.find(entry => entry.hotkey === row.hotkey);
    if (current) openActionRecorder(store, recorder, current.action, current.hotkey, trigger);
  }

  /** Removes after a confirmation. Then the focus goes to the next row, else the row before, else Add hotkey. */
  function askRemove(row: Row, trigger: HTMLElement): void {
    const order = groups.flatMap(group => group.rows.map(item => item.hotkey));
    const at = order.indexOf(row.hotkey);
    const neighbor = order[at + 1] ?? order[at - 1] ?? "";
    askRemoveActionHotkey(store, { ...row.action, label: row.label }, row.hotkey, trigger, async () => {
      await tick();
      const next = neighbor ? rowNode(neighbor)?.querySelector<HTMLElement>(".hotkey-assign") : null;
      (next ?? addButton?.querySelector<HTMLElement>("button"))?.focus();
    });
  }

  // --- Adding a binding: choose the action, the recorder takes the keys, then the editor shows the values ---
  let adding = $state(false);
  let addButton = $state<HTMLElement | null>(null);

  async function toggleAdding(): Promise<void> {
    if (adding) { adding = false; return; }
    if (await leaveEditor()) adding = true;
  }

  /** Shows the editor and gives it the focus. The recorder first gives the focus back to its button when it closes, so this waits a moment. */
  async function showEditor(): Promise<void> {
    await tick();
    setTimeout(() => {
      editorNode?.scrollIntoView({ block: "nearest" });
      editorNode?.querySelector<HTMLElement>("button, input, textarea")?.focus({ preventScroll: true });
    }, 60);
  }

  function chooseNew(name: string): void {
    const item = byName.get(name);
    adding = false;
    if (!item) return;
    openActionRecorder(store, recorder, item.action, "", addButton, {
      addNew: true,
      stage: staged => { draft = { hotkey: "", original: "", text: staged.handler, exclusions: noExclusions(), problems: [], staged }; void showEditor(); },
      saved: (hotkey, handler) => { if (item.action.params?.length) { startEdit(hotkey, handler); void showEditor(); } },
    });
  }
</script>

<svelte:window onkeydown={onEditorKey} />

{#snippet editor(open: Draft, hotkey: string)}
  <div bind:this={editorNode} class="shortcut-editor" role="group" aria-label={`Action of ${humanizeHotkey(hotkey)}`} aria-busy={saving}>
    <ActionEditor text={open.text} {catalog} window={automaticWindow(hotkey)} problems={open.problems} disabled={saving}
      onChange={text => { if (draft) draft = { ...draft, text, problems: [] }; }}
      onCheck={text => store.checkAction(text)}
      onBrowse={currentPath => store.host.browseForFile(currentPath, "program")} />
    <ExclusionsEditor value={open.exclusions} {hotkey} auto={autoCheck(hotkey, open.text, store.actionLookup)} lists={store.state?.windowLists ?? []} routed={open.routed} disabled={saving}
      onChange={exclusions => { if (draft) draft = { ...draft, exclusions }; }}
      onOpenWindows={() => store.host.getOpenWindows()} />
    <div class="shortcut-editor-footer">
      <Button text="Cancel" disabled={saving} onclick={() => closeEditor()} />
      <Button text="Save" tone="primary" disabled={saving || !open.text.trim()} onclick={saveAndClose} />
    </div>
  </div>
{/snippet}

<div class="hotkeys-page">
  <div class="hotkeys-top">
    <header class="page-header">
      <h1>Hotkeys</h1>
      <p>All key bindings. Click the keys to change them, the pencil to change the action and its values, the cross to remove the binding.</p>
    </header>
    <div class="ui-tab-row hotkeys-tabs" role="tablist" aria-label="Hotkeys and window lists">
      {#each TABS as entry (entry.value)}
        <TabSurface selected={tab === entry.value}>
          <button type="button" role="tab" id={`${ids}-tab-${entry.value}`} aria-selected={tab === entry.value} aria-controls={`${ids}-panel`} tabindex={tab === entry.value ? 0 : -1}
            onclick={() => openTab(entry.value)}
            onkeydown={event => { if (event.key !== "ArrowRight" && event.key !== "ArrowLeft") return; event.preventDefault(); void openTab(tab === "keys" ? "lists" : "keys"); }}>{entry.label}</button>
        </TabSurface>
      {/each}
    </div>
    {#if tab === "keys"}
    <div class="hotkeys-toolbar">
      <input class="hotkeys-filter" type="search" placeholder="Filter by key or action" aria-label="Filter hotkeys" spellcheck="false" bind:value={filter} onkeydown={event => { if (event.key === "Escape" && filter) { event.preventDefault(); event.stopPropagation(); filter = ""; } }} />
      <span class="hotkeys-count" aria-live="polite">{filter.trim() ? `${shown.length} of ${rows.length}` : `${rows.length} ${rows.length === 1 ? "binding" : "bindings"}`}</span>
      <span bind:this={addButton} class="hotkeys-add">
        <Button text="Add hotkey" path={PLUS} disabled={!catalog.length} onclick={toggleAdding} />
      </span>
    </div>
    {#if adding}
      <div class="hotkeys-new" role="group" aria-label="New hotkey">
        <span>Action for the new hotkey</span>
        <Dropdown label="Action for the new hotkey" value="" placeholder="Choose an action" options={actionOptions} onChange={chooseNew} />
        <Button text="Cancel" onclick={() => adding = false} />
      </div>
    {/if}
    {/if}
  </div>

  <div role="tabpanel" id={`${ids}-panel`} aria-labelledby={`${ids}-tab-${tab}`}>
  {#if tab === "lists"}
    <WindowListsPanel />
  {:else}

  {#if draft?.staged}
    <section class="shortcut-item is-editing shortcut-staged" aria-label="New hotkey">
      <div class="shortcut-staged-head"><span>New hotkey</span><strong>{humanizeHotkey(draft.staged.hotkey)}</strong><small>Not saved yet: the action needs a value.</small></div>
      {@render editor(draft, draft.staged.hotkey)}
    </section>
  {/if}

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
            {@const open = draft && !draft.staged && draft.hotkey === row.hotkey ? draft : null}
            <div class="shortcut-item" class:is-editing={!!open}>
              <div class="shortcut-row" data-hotkey={row.hotkey} data-action-name={row.name}>
                <span class="shortcut-label" title={row.handler}>
                  <span>{row.label}</span>
                  {#if row.detail}<small>{row.detail}</small>{/if}
                  {#if row.off}<small class="shortcut-off" title={row.off}>{row.off}</small>{/if}
                </span>
                <div class="shortcut-controls">
                  <HotkeyControl hotkey={row.hotkey} label={row.label} onAssign={trigger => assignKeys(row, trigger)} onRemove={trigger => askRemove(row, trigger)} />
                  <Button variant="icon" filled={false} path={PENCIL} class="shortcut-change-action" label={`Change action of ${humanizeHotkey(row.hotkey)}`} aria-expanded={!!open} onclick={() => togglePencil(row)} />
                </div>
              </div>
              {#if open}{@render editor(open, row.hotkey)}{/if}
            </div>
          {/each}
        </section>
      {/each}
    </div>
  {/if}
  {/if}
  </div>
</div>

<style>
  /* The top stays in place over the scrolling list; it covers the top padding of .settings-content. */
  .hotkeys-top { position: sticky; top: -8px; z-index: 5; margin: -8px 0 0; padding: 8px 0 8px; background: var(--theme-workbench-background); }
  .hotkeys-top .page-header { padding-bottom: 8px; }
  .hotkeys-tabs { margin-bottom: 8px; }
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
  .shortcut-staged { margin: 4px 0 12px; }
  .shortcut-staged-head { display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 10px; padding: 6px 8px; }
  .shortcut-staged-head small { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  /* The pencil shows on the row under the pointer or with the focus, like the row tools in KoMandir lists. */
  .shortcut-row :global(.shortcut-change-action) { opacity: 0.55; }
  .shortcut-row:hover :global(.shortcut-change-action), .shortcut-row:focus-within :global(.shortcut-change-action), .is-editing :global(.shortcut-change-action) { opacity: 1; }
  @media (max-width: 560px) { .shortcut-row { grid-template-columns: minmax(0, 1fr); } .shortcut-controls { justify-content: flex-start; } .hotkeys-new { grid-template-columns: minmax(0, 1fr); } }
</style>
