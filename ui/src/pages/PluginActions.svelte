<script lang="ts">
  // Plugin actions grouped by category, laid out like Keyboard shortcuts in Rachana: two columns, striped rows, keys on the right.
  // Each action shows its hotkeys and one "+" control that adds one more (addNew keeps the others). The pencil shows the red crosses that remove.
  import HotkeyControl from "../hotkeys/HotkeyControl.svelte";
  import IconButton from "@karatala/ui/UiButton.svelte";
  import { SvelteSet } from "svelte/reactivity";
  import { useAppContext } from "../context";
  import { tick } from "svelte";
  import { askRemoveActionHotkey, openActionRecorder } from "../hotkeys/assign";
  import SettingsIcon from "../SettingsIcon.svelte";
  import { categoryIcon } from "../icons";
  import type { PluginAction } from "../settings/types";

  let { pluginId, actions }: { pluginId: string; actions: PluginAction[] } = $props();
  const { store, recorder } = useAppContext();
  const PENCIL = "M3 17.25V21h3.75L17.81 9.94l-3.75-3.75zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75z";
  /** Actions whose hotkeys show the remove crosses. */
  const editing = new SvelteSet<string>();
  const toggleEditing = (name: string) => editing.has(name) ? editing.delete(name) : editing.add(name);

  /** After a removal the focus goes to the first key button of the same action, which is "+ hotkey" when none is left. */
  async function focusAction(name: string): Promise<void> {
    await tick();
    if (!store.hotkeysForAction(name).length) editing.delete(name);
    document.querySelector<HTMLElement>(`.action-row[data-action-name="${CSS.escape(name)}"] .hotkey-assign`)?.focus();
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
              <HotkeyControl {hotkey} {label} editing={editing.has(action.action) && hotkeys.length > 0} short={!hotkey && hotkeys.length > 0} onAssign={trigger => openActionRecorder(store, recorder, action, hotkey, trigger, !hotkey && hotkeys.length > 0)} onRemove={trigger => askRemoveActionHotkey(store, action, hotkey, trigger, () => focusAction(action.action))} />
            {/each}
            {#if hotkeys.length}
              <IconButton variant="icon" filled={false} class="action-edit" path={PENCIL} label={`Edit hotkeys of ${label}`} aria-pressed={editing.has(action.action)} onclick={() => toggleEditing(action.action)} />
            {/if}
          </div>
        </div>
      {/each}
    </div>
  {/each}
</section>

<style>
  .plugin-actions h3 { display: flex; align-items: center; gap: 6px; margin: 10px 0 4px; font-size: var(--ui-font-small); font-weight: var(--ui-weight-strong); color: var(--theme-workbench-muted); text-transform: uppercase; letter-spacing: 0.03em; }
  /* Rachana Keyboard shortcuts: two aligned columns, alternating row backgrounds, keys and wrapped key lines on the right. */
  .action-row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, auto); align-items: center; gap: 4px 16px; margin: 0 -8px; padding: 4px 8px; border-radius: var(--karatala-radius-control, 4px); }
  .action-category .action-row:nth-of-type(odd) { background: color-mix(in srgb, var(--theme-workbench-foreground) 4%, transparent); }
  .action-meta { display: grid; gap: 3px; min-width: 0; }
  .action-meta small { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .action-hotkeys { display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 4px 6px; min-width: 0; }
  .action-hotkeys :global(.action-edit.action-edit.action-edit) { width: 20px; height: 20px; min-width: 20px; min-height: 20px; padding: 0; color: var(--theme-workbench-muted); }
  .action-hotkeys :global(.action-edit[aria-pressed="true"]) { color: var(--theme-workbench-accent); }
  @media (max-width: 560px) { .action-row { grid-template-columns: minmax(0, 1fr); } .action-hotkeys { justify-content: flex-start; } }
</style>
