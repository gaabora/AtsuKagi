<script lang="ts">
  // The "Tray icon" part of the General page: what each click and the wheel do, alone or with one held key.
  import { untrack } from "svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import SettingsField from "../fields/SettingsField.svelte";
  import { TRAY_MODIFIERS, trayDropdownField, trayModifierOf, type TrayModifier } from "../settings/trayActions";
  import type { SettingsStore } from "../settings/store.svelte";
  import type { FieldDescriptor } from "../settings/types";

  let { store, fields }: { store: SettingsStore; fields: FieldDescriptor[] } = $props();

  const revealed = () => store.reveal?.key ? trayModifierOf(store.reveal.key) : null;
  let modifier = $state<TrayModifier>(untrack(revealed) ?? "");
  // A search result can point at a row of another held key.
  $effect(() => {
    const next = revealed();
    if (next !== null) modifier = next;
  });
  const shown = $derived(fields.filter(field => trayModifierOf(field.key) === modifier));
</script>

<section class="settings-group" data-section-id="Tray icon">
  <h2>Tray icon</h2>
  <div class="tray-modifier">
    <span>With a held key</span>
    <SegmentedControl label="Held key for tray icon clicks" value={modifier} options={TRAY_MODIFIERS} onChange={next => modifier = next} />
  </div>
  {#each shown as field (field.key)}
    <SettingsField field={trayDropdownField(field, store.visiblePluginPages)} error={store.errors[`general:${field.key}`]} onSave={value => store.saveGeneralField(field, value)} />
  {/each}
  <p class="tray-note">A single click waits a moment when the double click has an action too. The right button always opens the menu.</p>
</section>

<style>
  .tray-modifier { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 4px 24px; padding: 10px 0; }
  .tray-note { margin: 6px 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
</style>
