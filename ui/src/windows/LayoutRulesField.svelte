<script lang="ts">
  // The field "layout-rules": one row for each window with its keyboard layout. Each change is saved at once, as in the other fields.
  import Button from "@karatala/ui/UiButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import type { FieldDescriptor, FieldValue, OpenWindowsReply } from "../settings/types";
  import { patternWords } from "./exclusions";
  import { addLayoutRule, readLayoutRules, writeLayoutRules, type LayoutRule } from "./layoutRules";
  import WindowPicker from "./WindowPicker.svelte";

  let { field, error, onSave, onOpenWindows }: {
    field: FieldDescriptor;
    error?: string;
    onSave(value: FieldValue): Promise<boolean>;
    /** Reads the open programs. */
    onOpenWindows(): Promise<OpenWindowsReply>;
  } = $props();

  const rules = $derived(readLayoutRules(field.value));
  const layouts = $derived((field.options ?? []).map(option => ({ value: `${option.value}`, label: option.label || `${option.value}` })));
  /** A layout that is not installed now stays in the list, so the row shows what is saved. */
  const optionsFor = (layout: string) => layouts.some(option => option.value === layout) ? layouts : [...layouts, { value: layout, label: layout }];
  const save = (next: LayoutRule[]) => { if (next !== rules) void onSave(writeLayoutRules(next)); };
</script>

<div class="layout-rules" data-field-key={field.key}>
  <span class="setting-label">{field.label || field.key}</span>
  {#if field.description}<small class="setting-description">{field.description}</small>{/if}
  {#if rules.length}
    <ul aria-label={field.label || field.key}>
      {#each rules as rule, idx (rule.window)}
        <li data-window={rule.window}>
          <span class="rule-window" title={patternWords(rule.window)}>{patternWords(rule.window)}</span>
          <span class="rule-layout"><Dropdown label={`Layout of ${patternWords(rule.window)}`} value={rule.layout} options={optionsFor(rule.layout)} onChange={layout => save(rules.map((other, otherIdx) => otherIdx === idx ? { ...other, layout: `${layout}` } : other))} /></span>
          <Button variant="icon" filled={false} tone="danger" label={`Remove ${patternWords(rule.window)}`} onclick={() => save(rules.filter((_, otherIdx) => otherIdx !== idx))}>×</Button>
        </li>
      {/each}
    </ul>
  {/if}
  {#if layouts.length}
    <WindowPicker windows={[]} onChange={windows => save(addLayoutRule(rules, windows.at(-1) ?? "", layouts.map(option => option.value)))} {onOpenWindows} />
  {:else}
    <small class="setting-description">Turn the plugin on to add programs.</small>
  {/if}
  {#if error}<p class="setting-error" role="alert">{error}</p>{/if}
</div>

<style>
  .layout-rules { display: grid; gap: 4px; min-width: 0; padding: 5px var(--card-pad, 8px); }
  .setting-label { color: var(--karatala-color-text); }
  .setting-description { color: var(--karatala-color-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .setting-error { margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  ul { display: grid; gap: 4px; min-width: 0; margin: 2px 0; padding: 0; list-style: none; }
  li { display: grid; grid-template-columns: minmax(0, 1fr) minmax(120px, 220px) auto; align-items: center; gap: 8px; min-width: 0; }
  .rule-window { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .rule-layout { min-width: 0; }
</style>
