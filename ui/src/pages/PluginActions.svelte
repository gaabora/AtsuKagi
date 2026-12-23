<script lang="ts">
  // Plugin actions grouped by category, laid out like Keyboard shortcuts in Rachana: two columns, striped rows, keys on the right.
  // Each action shows its hotkeys and one "+" control that adds one more (addNew keeps the others). The pencil shows the red crosses that remove.
  // The button after the keys opens the editor of this hotkey under the row: its values, its window, and the windows where it is off. The action stays the same here.
  import HotkeyControl from "../hotkeys/HotkeyControl.svelte";
  import IconButton from "@karatala/ui/UiButton.svelte";
  import { SvelteSet } from "svelte/reactivity";
  import { useAppContext } from "../context";
  import { tick } from "svelte";
  import { actionWords } from "../actions/actionForm";
  import { askRemoveActionHotkey, openActionRecorder } from "../hotkeys/assign";
  import { automaticWindow } from "../hotkeys/automaticWindow";
  import HotkeyEditor from "../hotkeys/HotkeyEditor.svelte";
  import { HotkeyEditing } from "../hotkeys/hotkeyEditing.svelte";
  import SettingsIcon from "../SettingsIcon.svelte";
  import { categoryIcon } from "../icons";
  import { humanizeHotkey } from "../settings/hotkeys";
  import type { PluginAction } from "../settings/types";
  import { exclusionWords } from "../windows/exclusions";

  let { pluginId, actions }: { pluginId: string; actions: PluginAction[] } = $props();
  const { store, recorder } = useAppContext();
  const PENCIL = "M3 17.25V21h3.75L17.81 9.94l-3.75-3.75zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75z";
  const TUNE = "M3 17v2h6v-2zM3 5v2h10V5zm10 16v-2h8v-2h-8v-2h-2v6zM7 9v2H3v2h4v2h2V9zm14 4v-2H11v2zm-6-4h2V7h4V5h-4V3h-2z";
  /** Actions whose hotkeys show the remove crosses. */
  const removing = new SvelteSet<string>();
  const toggleRemoving = (name: string) => removing.has(name) ? removing.delete(name) : removing.add(name);

  const assignButton = (name: string) => document.querySelector<HTMLElement>(`.action-row[data-action-name="${CSS.escape(name)}"] .hotkey-assign`);
  // New keys that were not saved have no button, so the focus goes to the first key button of the action.
  let stagedFor = "";
  const editing = new HotkeyEditing(store, { fixed: true, focus: hotkey => (hotkey ? document.querySelector<HTMLElement>(`.action-hotkey[data-edit-hotkey="${CSS.escape(hotkey)}"] .hotkey-values`) : assignButton(stagedFor))?.focus() });

  /** After a removal the focus goes to the first key button of the same action, which is "+ hotkey" when none is left. */
  async function focusAction(name: string): Promise<void> {
    await tick();
    if (!store.hotkeysForAction(name).length) removing.delete(name);
    assignButton(name)?.focus();
  }

  /** The values and the excluded windows of one hotkey in short words. */
  function wordsOf(hotkey: string): string {
    const entry = store.hotkeyEntries.find(item => item.hotKey === hotkey);
    return entry ? [actionWords(entry.action, store.actionLookup, automaticWindow(hotkey) === "cursor"), entry.routed ? "" : exclusionWords(entry.exclusions)].filter(Boolean).join("; ") : "";
  }

  async function assign(action: PluginAction, hotkey: string, addNew: boolean, trigger: HTMLElement): Promise<void> {
    if (!(await editing.leave())) return;
    openActionRecorder(store, recorder, action, hotkey, trigger, { addNew, stage: hotkey ? undefined : staged => { stagedFor = action.action; editing.stage(staged); } });
  }

  const groups = $derived.by(() => {
    const grouped = new Map<string, PluginAction[]>();
    for (const action of actions) {
      const category = action.category || "Actions";
      grouped.set(category, [...(grouped.get(category) ?? []), action]);
    }
    return [...grouped];
  });
</script>

<section class="settings-group plugin-actions" aria-labelledby={`${pluginId}-actions-title`}>
  <h2 id={`${pluginId}-actions-title`}>Actions</h2>
  {#each groups as [category, items] (category)}
    <div class="action-category">
      {#if groups.length > 1 || category !== "Actions"}
        {@const icon = categoryIcon(category)}
        <h3>{#if icon}<SettingsIcon {icon} />{/if}<span>{category}</span></h3>
      {/if}
      {#each items as action (action.action)}
        {@const hotkeys = store.hotkeysForAction(action.action)}
        {@const label = action.label || action.action}
        <div class="setting-row action-row" data-action-name={action.action} data-plugin-id={pluginId}>
          <div class="action-meta">
            <span class="action-name">{label}</span>
            {#if action.description}<small>{action.description}</small>{/if}
          </div>
          <div class="action-hotkeys">
            {#each [...hotkeys, ""] as hotkey (hotkey)}
              {@const words = wordsOf(hotkey)}
              <span class="action-hotkey" data-edit-hotkey={hotkey || undefined}>
                {#if words}<small class="hotkey-words" title={words}>{words}</small>{/if}
                <HotkeyControl {hotkey} {label} editing={removing.has(action.action) && hotkeys.length > 0} short={!hotkey && hotkeys.length > 0} onAssign={trigger => assign(action, hotkey, !hotkey && hotkeys.length > 0, trigger)} onRemove={trigger => askRemoveActionHotkey(store, action, hotkey, trigger, () => focusAction(action.action))} />
                {#if hotkey}<IconButton variant="icon" filled={false} class="action-edit hotkey-values" path={TUNE} label={`Values and windows of ${humanizeHotkey(hotkey)}`} aria-expanded={!!editing.draftOf(hotkey)} onclick={() => editing.toggle(hotkey)} />{/if}
              </span>
            {/each}
            {#if hotkeys.length}
              <IconButton variant="icon" filled={false} class="action-edit action-remove-mode" path={PENCIL} label={`Edit hotkeys of ${label}`} aria-pressed={removing.has(action.action)} onclick={() => toggleRemoving(action.action)} />
            {/if}
          </div>
        </div>
        {#if editing.draft && editing.actionName === action.action}
          <div class="action-hotkey-editor">
            <p class="editor-title"><strong>{humanizeHotkey(editing.hotkey)}</strong>{#if editing.draft.staged}<small>Not saved yet: the action needs a value.</small>{/if}</p>
            {#key editing.hotkey}<HotkeyEditor {editing} draft={editing.draft} />{/key}
          </div>
        {/if}
      {/each}
    </div>
  {/each}
</section>

<style>
  .plugin-actions h3 { display: flex; align-items: center; gap: 6px; margin: 8px 0 4px; font-size: var(--ui-font-small); font-weight: var(--ui-weight-strong); color: var(--karatala-color-muted); text-transform: uppercase; letter-spacing: 0.03em; }
  /* Rachana Keyboard shortcuts: two aligned columns, alternating row backgrounds, keys and wrapped key lines on the right. */
  .action-row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, auto); align-items: center; gap: 4px 16px; margin: 0 calc(-1 * var(--card-pad, 16px)); padding: 4px var(--card-pad, 16px); }
  .action-meta { display: grid; gap: 3px; min-width: 0; }
  .action-meta small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .action-hotkeys { display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 4px 6px; min-width: 0; }
  .action-hotkey { display: inline-flex; align-items: center; gap: 4px; min-width: 0; max-width: 100%; }
  .hotkey-words { max-width: 260px; overflow: hidden; color: var(--karatala-color-muted); font-size: var(--ui-font-small); text-overflow: ellipsis; white-space: nowrap; }
  .action-hotkeys :global(.action-edit.action-edit.action-edit) { width: 20px; height: 20px; min-width: 20px; min-height: 20px; padding: 0; color: var(--karatala-color-muted); }
  .action-hotkeys :global(.action-edit.action-edit.action-edit[aria-pressed="true"]), .action-hotkeys :global(.action-edit.action-edit.action-edit[aria-expanded="true"]) { color: var(--karatala-color-accent); }
  .action-hotkey-editor { margin: 2px calc(-1 * var(--card-pad, 16px)) 8px; border-radius: var(--karatala-radius-control, 5px); background: color-mix(in srgb, var(--karatala-color-text) 4%, transparent); outline: 1px solid color-mix(in srgb, var(--theme-workbench-border) 70%, transparent); }
  .action-hotkey-editor :global(.setting-row.setting-row.setting-row) { margin: 0; background: transparent; }
  .editor-title { display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 10px; margin: 0; padding: 6px var(--card-pad, 16px); }
  .editor-title small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  @media (max-width: 560px) { .action-row { grid-template-columns: minmax(0, 1fr); } .action-hotkeys { justify-content: flex-start; } }
</style>
