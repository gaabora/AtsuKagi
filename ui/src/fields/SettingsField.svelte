<script lang="ts">
  // Renders one settings field descriptor, as SettingsFormRenderer.renderField does in the current WebView.
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import ColorPicker from "@karatala/ui/UiColorPicker.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import { browserColorSampler } from "@karatala/ui/color-sampler.ts";
  import HotkeyControl from "../hotkeys/HotkeyControl.svelte";
  import type { FieldDescriptor, FieldValue } from "../settings/types";
  import { toCssColor, toStoredColor } from "../settings/color";
  import { formatRangeValue, snapRangeValue } from "../settings/range";

  let { field, error = "", onSave, onAssignHotkey, onRemoveHotkey, onBrowse }: {
    field: FieldDescriptor;
    error?: string;
    onSave(value: FieldValue): Promise<boolean>;
    onAssignHotkey?(trigger: HTMLElement): void;
    onRemoveHotkey?(trigger: HTMLElement): void;
    /** Opens a native file dialog and returns the chosen path, or "" when cancelled. */
    onBrowse?(): Promise<string>;
  } = $props();

  const inputId = $props.id();
  const colorSampler = browserColorSampler();
  let localError = $state("");
  let rangeDraft = $state<string | null>(null);
  let slider = $state<HTMLInputElement>();

  const control = $derived(`${field.control || "text"}`.trim().toLowerCase());
  const label = $derived(`${field.label || field.key}`);
  const textValue = $derived(`${field.value ?? ""}`);
  const checked = $derived(field.value === true || field.value === 1 || field.value === "1" || field.value === "true");
  const min = $derived(Number.isFinite(Number(field.validation?.min)) && field.validation?.min !== undefined ? Number(field.validation.min) : undefined);
  const max = $derived(Number.isFinite(Number(field.validation?.max)) && field.validation?.max !== undefined ? Number(field.validation.max) : undefined);
  const step = $derived(Number(field.validation?.step ?? field.step) > 0 ? Number(field.validation?.step ?? field.step) : 1);
  const selectOptions = $derived.by(() => {
    const list = Array.isArray(field.options) && field.options.length ? field.options : [{ value: field.value ?? field.default ?? "", label: `${field.value ?? field.default ?? ""}` }];
    return list.map(option => ({ value: `${option.value ?? ""}`, label: `${option.label ?? option.value ?? ""}` }));
  });
  const cssColor = $derived(toCssColor(field.value) ?? toCssColor(field.default) ?? "#000000");
  const shownError = $derived(localError || error);

  async function commitText(input: HTMLInputElement): Promise<void> {
    localError = "";
    if (input.value === textValue) return;
    const ok = await onSave(input.value);
    if (!ok) input.value = textValue;
  }

  async function commitNumber(input: HTMLInputElement): Promise<void> {
    const number = Number(input.value);
    if (input.value.trim() === "" || !Number.isFinite(number) || (min !== undefined && number < min) || (max !== undefined && number > max)) {
      const range = min !== undefined && max !== undefined ? ` from ${min} to ${max}` : min !== undefined ? ` of ${min} or more` : max !== undefined ? ` of ${max} or less` : "";
      localError = `"${input.value}" is not a valid number. Enter a number${range}, for example ${min ?? max ?? 0}.`;
      input.value = textValue;
      return;
    }
    await commitText(input);
  }

  const describedBy = $derived(field.description ? `${inputId}-description` : undefined);
  const rangeMin = $derived(min ?? 0);
  const rangeShown = $derived.by(() => {
    const value = snapRangeValue(rangeDraft ?? textValue, rangeMin, max, step);
    return value === null ? textValue : formatRangeValue(value, step);
  });

  /** Saves a slider or typed range value, clamped to min and max and snapped to the step. */
  async function commitRange(text: string, slider: HTMLInputElement | undefined): Promise<void> {
    localError = "";
    const value = snapRangeValue(text, rangeMin, max, step);
    rangeDraft = null;
    if (value === null) {
      localError = `${text.trim() ? `"${text}" is not a valid number. ` : ""}Enter a number from ${rangeMin} to ${max ?? 100}.`;
      return;
    }
    const next = formatRangeValue(value, step);
    if (slider) slider.value = next;
    if (Number(next) === Number(textValue)) return;
    const ok = await onSave(next);
    if (!ok && slider) slider.value = textValue;
  }

  /** A typed color: six hex digits with 0x, # or no prefix, or empty for the default. */
  async function commitColor(input: HTMLInputElement): Promise<void> {
    localError = "";
    const text = input.value.trim();
    if (text === textValue.trim()) return;
    const css = toCssColor(text);
    if (text && !css) {
      localError = `"${text}" is not a color. Use six hex digits, such as 0x0078D7, or leave it empty for the default.`;
      return;
    }
    const next = css ? toStoredColor(css, field.value, field.default) : "";
    input.value = next;
    const ok = await onSave(next);
    if (!ok) input.value = textValue;
  }

  let browsing = $state(false);
  async function browse(): Promise<void> {
    if (!onBrowse || browsing) return;
    browsing = true;
    localError = "";
    try {
      const selected = `${(await onBrowse()) ?? ""}`;
      if (selected && selected !== textValue) await onSave(selected);
    } catch (reason) {
      localError = `The file dialog could not open: ${(reason as Error).message}`;
    } finally {
      browsing = false;
    }
  }
</script>

<div class="setting-row" data-field-key={field.key}>
  <div class="setting-meta">
    {#if control === "switch" || control === "checkbox" || control === "select" || control === "color" || control === "hotkey"}
      <span class="setting-label" id={`${inputId}-label`}>{label}</span>
    {:else}
      <label class="setting-label" for={inputId}>{label}</label>
    {/if}
    {#if field.description}<small class="setting-description" id={`${inputId}-description`}>{field.description}</small>{/if}
  </div>
  <div class="setting-control">
    {#if control === "switch" || control === "checkbox"}
      <Switch compact {label} {checked} aria-describedby={describedBy} onChange={next => onSave(next)} />
    {:else if control === "select"}
      <Dropdown {label} value={textValue} options={selectOptions} placeholder={textValue} onChange={next => onSave(next)} />
    {:else if control === "color"}
      <div class="color-control">
        <input type="text" class="color-text" value={textValue} placeholder={`${field.default ?? ""}`} spellcheck="false" aria-labelledby={`${inputId}-label`} aria-describedby={describedBy} aria-invalid={localError ? "true" : undefined} onchange={event => commitColor(event.currentTarget)} />
        <ColorPicker {label} value={cssColor} {colorSampler} onChange={next => onSave(toStoredColor(next, field.value, field.default))} />
      </div>
    {:else if control === "number"}
      <input id={inputId} type="number" value={textValue} aria-describedby={describedBy} {min} {max} {step} aria-invalid={localError ? "true" : undefined} onchange={event => commitNumber(event.currentTarget)} />
    {:else if control === "range"}
      <div class="range-control">
        <!-- The value is set after min, max and step. A range input clamps an early value to the default 0..100. -->
        <input id={inputId} type="range" min={rangeMin} {max} {step} aria-describedby={describedBy} bind:this={slider} {@attach node => { node.value = textValue; }} oninput={event => rangeDraft = event.currentTarget.value} onchange={event => commitRange(event.currentTarget.value, event.currentTarget)} />
        <input type="number" class="range-number" value={rangeShown} min={rangeMin} {max} {step} aria-label={`${label} value`} aria-invalid={localError ? "true" : undefined} onchange={event => commitRange(event.currentTarget.value, slider)} />
      </div>
    {:else if control === "hotkey"}
      <HotkeyControl hotkey={textValue} {label} disabled={!onAssignHotkey} onAssign={trigger => onAssignHotkey?.(trigger)} onRemove={trigger => onRemoveHotkey?.(trigger)} />
    {:else if control === "path" && onBrowse}
      <div class="path-control">
        <input id={inputId} type="text" value={textValue} title={textValue} aria-describedby={describedBy} required={field.validation?.required} spellcheck="false" onchange={event => commitText(event.currentTarget)} />
        <Button disabled={browsing} onclick={browse}>Browse</Button>
      </div>
    {:else}
      <input id={inputId} type="text" value={textValue} aria-describedby={describedBy} required={field.validation?.required} spellcheck="false" onchange={event => commitText(event.currentTarget)} />
    {/if}
  </div>
  {#if shownError}<p class="setting-error" role="alert">{shownError}</p>{/if}
</div>

<style>
  .setting-row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(180px, 280px); align-items: center; gap: 4px 24px; padding: 10px 0; }
  .setting-meta { display: grid; gap: 3px; min-width: 0; }
  .setting-label { color: var(--theme-workbench-foreground); }
  .setting-description { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .setting-control { display: flex; justify-content: flex-end; min-width: 0; }
  .setting-control > input { width: 100%; }
  .setting-control :global(.ui-dropdown) { width: 100%; }
  .path-control { display: flex; gap: 6px; width: 100%; }
  .path-control input { flex: 1; min-width: 0; }
  .color-control { display: flex; align-items: center; gap: 8px; }
  .color-control { width: 100%; justify-content: flex-end; }
  .color-text { flex: 1; min-width: 0; max-width: 160px; font-variant-numeric: tabular-nums; }
  .range-control { display: flex; align-items: center; gap: 10px; width: 100%; }
  .range-control input { flex: 1; min-width: 0; accent-color: var(--theme-workbench-accent); }
  .range-control .range-number { flex: 0 0 76px; width: 76px; text-align: right; font-variant-numeric: tabular-nums; }
  .setting-error { grid-column: 1 / -1; margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  @media (max-width: 560px) { .setting-row { grid-template-columns: minmax(0, 1fr); } .setting-control { justify-content: flex-start; } }
</style>
