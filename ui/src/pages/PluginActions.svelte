<script lang="ts">
  // Plugin actions grouped by category. Each action shows its hotkeys, or one empty Assign hotkey control.
  import HotkeyControl from "../hotkeys/HotkeyControl.svelte";
  import { useAppContext } from "../context";
  import { askRemoveActionHotkey, openActionRecorder } from "../hotkeys/assign";
  import SettingsIcon from "../SettingsIcon.svelte";
  import { categoryIcon } from "../icons";
  import type { PluginAction } from "../settings/types";

  let { pluginId, actions }: { pluginId: string; actions: PluginAction[] } = $props();
  const { store, recorder } = useAppContext();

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
            {#each hotkeys.length ? hotkeys : [""] as hotkey (hotkey)}
              <HotkeyControl {hotkey} {label} onAssign={trigger => openActionRecorder(store, recorder, action, hotkey, trigger)} onRemove={trigger => askRemoveActionHotkey(store, action, hotkey, trigger)} />
            {/each}
          </div>
        </div>
      {/each}
    </div>
  {/each}
</section>

<style>
  .plugin-actions h3 { display: flex; align-items: center; gap: 6px; margin: 10px 0 0; font-size: var(--ui-font-small); font-weight: var(--ui-weight-strong); color: var(--theme-workbench-muted); text-transform: uppercase; letter-spacing: 0.03em; }
  .action-row { display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: center; gap: 4px 24px; padding: 10px 0; }
  .action-row + .action-row { border-top: 1px solid color-mix(in srgb, var(--theme-workbench-border) 45%, transparent); }
  .action-meta { display: grid; gap: 3px; min-width: 0; }
  .action-meta small { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .action-hotkeys { display: flex; flex-wrap: wrap; justify-content: flex-end; gap: 6px; }
  @media (max-width: 560px) { .action-row { grid-template-columns: minmax(0, 1fr); } .action-hotkeys { justify-content: flex-start; } }
</style>
