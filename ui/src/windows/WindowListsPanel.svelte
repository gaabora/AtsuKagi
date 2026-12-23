<script lang="ts">
  // The list of the Exclusions page: named lists of windows that hotkeys and plugins share. Rows look like the hotkey list; the editor of a list opens in a window, like the editor of a hotkey.
  import { onMount, tick, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import WindowDialog from "@karatala/ui/UiWindowDialog.svelte";
  import { useAppContext } from "../context";
  import { confirmation } from "../overlays/confirm.svelte";
  import { humanizeHotkey } from "../settings/hotkeys";
  import type { WindowList } from "../settings/types";
  import { patternWords } from "./exclusions";
  import { listNameProblem, listUsers } from "./lists";
  import WindowPicker from "./WindowPicker.svelte";

  const { store } = useAppContext();
  const ids = $props.id();
  const PENCIL = "M3 17.25V21h3.75L17.81 9.94l-3.75-3.75zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75z";
  const CROSS = "M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z";
  const PLUS = "M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6z";

  const rows = $derived((store.state?.windowLists ?? []).map(list => ({ list, users: listUsers(list.name, store.hotkeyEntries, store.actionLookup) })));

  // --- One open editor. original "" is a new list. ---
  interface Draft { original: string; name: string; windows: string[]; usedBy: string; error: string }
  let draft = $state.raw<Draft | null>(null);
  let saving = $state(false);
  let editorNode = $state<HTMLElement | null>(null);
  let addButton = $state<HTMLElement | null>(null);

  const savedWindows = (name: string) => store.state?.windowLists?.find(list => list.name === name)?.windows ?? [];
  const dirty = $derived(!!draft && (draft.name.trim() !== draft.original || JSON.stringify(draft.windows) !== JSON.stringify(draft.original ? savedWindows(draft.original) : [])));
  const focusRow = (name: string) => ((name && document.querySelector<HTMLElement>(`.shortcut-row[data-window-list="${CSS.escape(name)}"] .shortcut-change-action`)) || addButton?.querySelector<HTMLElement>("button"))?.focus();

  async function open(list: WindowList | null): Promise<void> {
    draft = { original: list?.name ?? "", name: list?.name ?? "", windows: [...(list?.windows ?? [])], usedBy: list?.usedBy ?? "", error: "" };
    await tick();
    editorNode?.querySelector<HTMLElement>("input:not(:disabled), button")?.focus({ preventScroll: true });
  }

  async function close(focus = true): Promise<void> {
    const name = draft?.original ?? "";
    draft = null;
    await tick();
    if (focus) focusRow(name);
  }

  async function save(): Promise<boolean> {
    const current = draft;
    if (!current || saving) return false;
    let error = listNameProblem(current.name, current.original, store.state?.windowLists ?? []);
    if (!error && dirty) {
      saving = true;
      const result = await store.saveWindowList(current.original, current.name.trim(), [...current.windows]);
      saving = false;
      error = result.ok ? "" : result.error || "The list was not saved. Try again.";
    }
    if (error && draft) draft = { ...draft, error };
    return !error;
  }

  async function saveAndClose(): Promise<void> {
    const name = draft?.name.trim() ?? "";
    if (!(await save())) return;
    draft = null;
    await tick();
    focusRow(name);
  }

  /** Asks before changed values are lost. Returns true when the editor is closed. */
  async function leave(focus = false): Promise<boolean> {
    if (saving) return false;
    if (draft && dirty) {
      const trigger = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      if (await confirmation.chooseLeave({ label: "Save changes?", message: draft.original ? `The list ${draft.original} has changes that are not saved.` : "The new list is not saved.", trigger, save }) === "cancel") return false;
    }
    await close(focus);
    return true;
  }

  async function toggle(list: WindowList): Promise<void> {
    if (draft?.original === list.name) { await leave(true); return; }
    if (await leave()) void open(list);
  }

  async function addList(): Promise<void> { if (await leave()) void open(null); }

  async function askDelete(list: WindowList, trigger: HTMLElement): Promise<void> {
    if (!(await leave())) return;
    const { off, inAction } = listUsers(list.name, store.hotkeyEntries, store.actionLookup);
    const names = (hotkeys: string[]) => hotkeys.map(humanizeHotkey).join(", ");
    const message = [`Delete the list ${list.name}?`, off.length ? `These hotkeys are off in its windows and will work there again: ${names(off)}.` : "", inAction.length ? `The action of these hotkeys names the list and will find no window: ${names(inAction)}.` : ""].filter(Boolean).join(" ");
    confirmation.ask({ label: "Delete list?", message, confirmLabel: "Delete list", trigger, run: () => store.deleteWindowList(list.name), done: async () => { await tick(); focusRow(""); } });
  }

  function onKey(event: KeyboardEvent): void {
    if (event.key !== "Escape" || event.defaultPrevented || !draft || saving || confirmation.leave || confirmation.current) return;
    if (!(event.target instanceof Element) || event.target !== document.body && !editorNode?.parentElement?.contains(event.target)) return;
    event.preventDefault();
    void leave(true);
  }

  const guard = () => leave();
  onMount(() => () => { if (store.leaveGuard === guard) store.leaveGuard = null; });
  $effect(() => { store.leaveGuard = dirty ? guard : (store.leaveGuard === guard ? null : store.leaveGuard); });
  $effect(() => { const active = dirty; untrack(() => void store.host.setCloseGuard(active)); return () => { void store.host.setCloseGuard(false); }; });
</script>

<svelte:window onkeydown={onKey} />

{#snippet editor(current: Draft)}
  <div bind:this={editorNode} class="shortcut-editor" role="group" aria-label={current.original ? `List ${current.original}` : "New window list"} aria-busy={saving}>
    <div class="list-form">
      <label for={`${ids}-name`}>Name</label>
      <div class="list-name">
        <input id={`${ids}-name`} type="text" maxlength="60" spellcheck="false" autocomplete="off" disabled={saving || !!current.usedBy} value={current.name} aria-invalid={current.error ? "true" : undefined} aria-describedby={`${ids}-error`}
          oninput={event => { if (draft) draft = { ...draft, name: event.currentTarget.value, error: "" }; }}
          onkeydown={event => { if (event.key === "Enter") { event.preventDefault(); void saveAndClose(); } }} />
        {#if current.usedBy}<small>{current.usedBy} The name stays.</small>{/if}
      </div>
      <span>Windows</span>
      <WindowPicker inList windows={current.windows} disabled={saving} onChange={windows => { if (draft) draft = { ...draft, windows, error: "" }; }} onOpenWindows={() => store.host.getOpenWindows()} />
    </div>
    <p id={`${ids}-error`} class="list-error" role="alert">{current.error}</p>
    <div class="shortcut-editor-footer">
      <Button text="Cancel" disabled={saving} onclick={() => close()} />
      <Button text="Save" tone="primary" disabled={saving || !current.name.trim()} onclick={saveAndClose} />
    </div>
  </div>
{/snippet}

<div class="window-lists">
  <div class="lists-top">
    <p>{rows.length} {rows.length === 1 ? "list" : "lists"}</p>
    <span bind:this={addButton} class="lists-add"><Button text="Add list" path={PLUS} onclick={addList} /></span>
  </div>
  {#each rows as { list, users } (list.name)}
    {@const current = draft?.original === list.name ? draft : null}
    {@const hotkeys = [...new Set([...users.off, ...users.inAction])]}
    <div class="shortcut-item" class:is-editing={!!current}>
      <div class="shortcut-row" data-window-list={list.name}>
        <span class="shortcut-label">
          <span>{list.name}</span>
          <small title={list.windows.map(patternWords).join(", ")}>{list.windows.map(patternWords).join(", ") || "No windows"}</small>
          {#if list.usedBy}<small>{list.usedBy}</small>{/if}
          {#if hotkeys.length}<small class="list-hotkeys">Hotkeys: {hotkeys.map(humanizeHotkey).join(", ")}</small>{/if}
        </span>
        {#if !list.builtIn}
          <div class="shortcut-controls">
            {#if !list.usedBy}<Button variant="icon" filled={false} tone="danger" path={CROSS} class="list-delete" label={`Delete list ${list.name}`} onclick={event => askDelete(list, event.currentTarget)} />{/if}
            <Button variant="icon" filled={false} path={PENCIL} class="shortcut-change-action" label={`Edit list ${list.name}`} aria-expanded={!!current} onclick={() => toggle(list)} />
          </div>
        {/if}
      </div>
    </div>
  {:else}
    <p class="empty-page">No window lists.</p>
  {/each}
</div>
{#if draft}
  <WindowDialog title={draft.original ? `List ${draft.original}` : "New window list"} autoHeight initialSize={{ width: 600 }} blocked={Boolean(confirmation.current || confirmation.leave)} onClose={() => void leave(true)}>
    <div class="list-dialog">{@render editor(draft)}</div>
  </WindowDialog>
{/if}

<style>
  .list-dialog { padding: 4px 8px 8px; }
  .list-dialog :global(.shortcut-editor) { border-top: 0; }
  .window-lists { margin: 4px 0 8px; }
  .lists-top { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 8px; margin-bottom: 8px; }
  .lists-top p { flex: 1 1 260px; margin: 0; color: var(--karatala-color-muted); }
  .lists-add { display: inline-flex; }
  .list-form { display: grid; grid-template-columns: 96px minmax(0, 1fr); align-items: start; gap: 8px 12px; padding: 8px 8px 4px; }
  .list-form > :is(label, span) { padding-top: 5px; color: var(--karatala-color-muted); }
  .list-name { display: grid; gap: 3px; min-width: 0; }
  .list-name input { width: 100%; max-width: 320px; }
  .list-name input[aria-invalid="true"] { box-shadow: inset 0 0 0 1px var(--delete); }
  .list-name small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .list-error { margin: 0; padding: 0 8px; color: var(--delete); font-size: var(--ui-font-small); }
  @media (max-width: 560px) { .list-form { grid-template-columns: minmax(0, 1fr); gap: 4px; } }
</style>
