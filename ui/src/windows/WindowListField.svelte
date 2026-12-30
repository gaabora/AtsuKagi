<script lang="ts">
  // The field "window-list": programs and windows as one text with commas, the form of a shared window list. Each change is saved at once.
  import type { FieldDescriptor, FieldValue, OpenWindowsReply } from "../settings/types";
  import WindowPicker from "./WindowPicker.svelte";

  let { field, error, onSave, onOpenWindows }: {
    field: FieldDescriptor;
    error?: string;
    onSave(value: FieldValue): Promise<boolean>;
    /** Reads the open programs. */
    onOpenWindows(): Promise<OpenWindowsReply>;
  } = $props();

  const windows = $derived(`${field.value ?? ""}`.split(",").map(pattern => pattern.trim()).filter(Boolean));
</script>

<div class="window-list" data-field-key={field.key} role="group" aria-label={field.label || field.key}>
  <span class="setting-label">{field.label || field.key}</span>
  {#if field.description}<small class="setting-description">{field.description}</small>{/if}
  <WindowPicker {windows} inList onChange={next => { if (next !== windows) void onSave(next.join(", ")); }} {onOpenWindows} />
  {#if error}<p class="setting-error" role="alert">{error}</p>{/if}
</div>

<style>
  .window-list { display: grid; gap: 4px; min-width: 0; padding: 5px var(--card-pad, 8px); }
  .setting-label { color: var(--karatala-color-text); }
  .setting-description { color: var(--karatala-color-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .setting-error { margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
</style>
