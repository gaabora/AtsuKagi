<script lang="ts">
  import SettingsField from "../fields/SettingsField.svelte";
  import ThemeField from "../themes/ThemeField.svelte";
  import { THEME_FIELD } from "../settings/store.svelte";
  import { useAppContext } from "../context";
  import { askRemoveFieldHotkey, openFieldRecorder, removeListKey, type FieldTarget } from "../hotkeys/assign";
  import type { FieldDescriptor, FieldValue, SettingsSection } from "../settings/types";
  import FeedbackRulesField from "../feedback/FeedbackRulesField.svelte";
  import LayoutRulesField from "../windows/LayoutRulesField.svelte";
  import CornersSection from "./CornersSection.svelte";
  import WindowListField from "../windows/WindowListField.svelte";

  let { sections, scope, pluginId = "", errorFor, onSave }: { sections: SettingsSection[]; scope: "general" | "plugin"; pluginId?: string; errorFor(field: FieldDescriptor): string | undefined; onSave(field: FieldDescriptor, value: FieldValue): Promise<boolean> } = $props();
  const { store, recorder } = useAppContext();

  /** Browse opens the AHK audio file dialog, as the current settings page does for these sound fields. */
  const BROWSE_KEYS = new Set(["StartupSound", "NotificationSound"]);
  const target = (field: FieldDescriptor): FieldTarget => ({ scope, pluginId, field });
</script>

{#each sections as section, sectionIdx (`${section.id || section.title || `section-${sectionIdx}`}`)}
  {#if pluginId === "HotCorners" && section.id === "Corners"}<CornersSection {store} {pluginId} fields={section.fields ?? []} />{:else}<section class="settings-group" data-section-id={section.id || section.title}>
    <h2>{section.title || section.id}</h2>
    {#each section.fields ?? [] as field, fieldIdx (`${field.key || `field-${fieldIdx}`}`)}
      {#if scope === "general" && field.key === THEME_FIELD}<ThemeField {store} />{:else if field.control === "layout-rules"}<LayoutRulesField {field} error={errorFor(field)} onSave={value => onSave(field, value)} onOpenWindows={() => store.host.getOpenWindows()} />{:else if field.control === "feedback-rules"}<FeedbackRulesField {field} error={errorFor(field)} catalog={store.actionCatalog} onSave={value => onSave(field, value)} />{:else if field.control === "window-list"}<WindowListField {field} error={errorFor(field)} onSave={value => onSave(field, value)} onOpenWindows={() => store.host.getOpenWindows()} />{:else}<SettingsField
        {field}
        error={errorFor(field)}
        onSave={value => onSave(field, value)}
        onAssignHotkey={(trigger, index) => openFieldRecorder(store, recorder, target(field), trigger, index)}
        onRemoveHotkey={(trigger, index) => index === undefined ? askRemoveFieldHotkey(store, target(field), trigger) : void removeListKey(store, target(field), index)}
        onBrowse={scope === "general" && BROWSE_KEYS.has(field.key) ? () => store.host.browseForFile(`${field.value ?? ""}`) : undefined} />{/if}
    {/each}
  </section>{/if}
{/each}
