<script lang="ts">
  // The "Tray icon" part of the General page: what each click and the wheel do, alone or with one held key.
  import { untrack } from "svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import ActionChoices from "../actions/ActionChoices.svelte";
  import { TRAY_MODIFIERS, trayModifierOf, type TrayModifier } from "../settings/trayActions";
  import type { SettingsStore } from "../settings/store.svelte";
  import type { FieldDescriptor } from "../settings/types";

  let { store, fields }: { store: SettingsStore; fields: FieldDescriptor[] } = $props();
  let choices = $state<ReturnType<typeof ActionChoices> | null>(null);

  const revealed = () => store.reveal?.key ? trayModifierOf(store.reveal.key) : null;
  let modifier = $state<TrayModifier>(untrack(revealed) ?? "");
  // A search result can point at a row of another held key. The leave guard already asked about changed values.
  $effect(() => {
    const next = revealed();
    untrack(() => {
      if (next === null || next === modifier) return;
      void choices?.close(false);
      modifier = next;
    });
  });
  const shown = $derived(fields.filter(field => trayModifierOf(field.key) === modifier));

  async function changeModifier(next: TrayModifier): Promise<void> { if (!choices || await choices.leave()) modifier = next; }
</script>

<section class="settings-group" data-section-id="Tray icon">
  <h2>Tray icon</h2>
  <div class="tray-modifier">
    <span>With a held key</span>
    <SegmentedControl label="Held key for tray icon clicks" value={modifier} options={TRAY_MODIFIERS} onChange={changeModifier} />
  </div>
  <ActionChoices bind:this={choices} {store} fields={shown} what="tray action" errorKey={field => `general:${field.key}`} onSave={(field, value) => store.saveGeneralFieldResult(field, value)} />
  <p class="tray-note">A single click waits a moment when the double click has an action too. The right button always opens the menu. The active window is the one you used before you went to the tray icon.</p>
</section>

<style>
  .tray-modifier { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 4px 24px; padding: 10px 0; }
  .tray-note { margin: 6px 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
</style>
