<script lang="ts">
  // Renders one settings field descriptor, as SettingsFormRenderer.renderField does in the current WebView.
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import ColorPicker from "@karatala/ui/UiColorPicker.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import NumberStepper from "@karatala/ui/UiNumberStepper.svelte";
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

  const control = $derived(`${field.control || "text"}`.trim().toLowerCase());
  // A unit at the end of a label, such as "Duration (ms)", moves into the number control after the number: "2500 ms".
  const unitMatch = $derived(/^(.*\S)\s*\((ms|s|sec|min|px|%|percent|dB|Hz)\)$/i.exec(`${field.label || field.key}`));
  const unit = $derived(control === "number" || control === "range" ? unitMatch?.[2]?.replace(/^percent$/i, "%") : undefined);
  const label = $derived(unit && unitMatch ? unitMatch[1] : `${field.label || field.key}`);
  const suffix = $derived(unit ? (unit === "%" ? " %" : ` ${unit}`) : undefined);
  const textValue = $derived(`${field.value ?? ""}`);
  const checked = $derived(field.value === true || field.value === 1 || field.value === "1" || field.value === "true");
  const min = $derived(Number.isFinite(Number(field.validation?.min)) && field.validation?.min !== undefined ? Number(field.validation.min) : undefined);
  const max = $derived(Number.isFinite(Number(field.validation?.max)) && field.validation?.max !== undefined ? Number(field.validation.max) : undefined);
  const step = $derived(Number(field.validation?.step ?? field.step) > 0 ? Number(field.validation?.step ?? field.step) : 1);
  const decimals = $derived(`${step}`.split(".")[1]?.length ?? 0);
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

  // The stepper keeps its value between min and max, so only a value that is not a number reaches the error.
  const numberValue = $derived(textValue.trim() !== "" && Number.isFinite(Number(textValue)) ? Number(textValue) : undefined);
  async function commitNumber(next: number): Promise<void> {
    localError = "";
    if (!Number.isFinite(next)) {
      const range = min !== undefined && max !== undefined ? ` from ${min} to ${max}` : min !== undefined ? ` of ${min} or more` : max !== undefined ? ` of ${max} or less` : "";
      localError = `"${next}" is not a valid number. Enter a number${range}, for example ${min ?? max ?? 0}.`;
      return;
    }
    if (`${next}` === textValue.trim()) return;
    await onSave(`${next}`);
  }

  const describedBy = $derived(field.description ? `${inputId}-description` : undefined);
  const rangeMin = $derived(min ?? 0);
  const rangeShown = $derived.by(() => {
    const value = snapRangeValue(textValue, rangeMin, max, step);
    return value === null ? textValue : formatRangeValue(value, step);
  });

  /** Saves a typed range value, clamped to min and max and snapped to the step. */
  async function commitRange(text: string): Promise<void> {
    localError = "";
    const value = snapRangeValue(text, rangeMin, max, step);
    if (value === null) {
      localError = `${text.trim() ? `"${text}" is not a valid number. ` : ""}Enter a number from ${rangeMin} to ${max ?? 100}.`;
      return;
    }
    const next = formatRangeValue(value, step);
    if (Number(next) === Number(textValue)) return;
    await onSave(next);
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
      <div class="number-control"><NumberStepper {label} value={numberValue} {min} {max} {step} largeStep={step * 10} decimalPlaces={decimals} allowFractionalInput={decimals > 0} {suffix} placeholder={numberValue === undefined ? `${field.default ?? ""}` : undefined} onchange={next => commitNumber(next)} /></div>
    {:else if control === "range"}
      <!-- A range field is a number field too, as in KoMandir: one number box with the step of the descriptor (for example 10 or 100 ms). Up and Down change it by ten steps. -->
      <div class="number-control"><NumberStepper {label} value={Number(rangeShown)} min={rangeMin} max={max ?? 100} {step} largeStep={step * 10} decimalPlaces={decimals} allowFractionalInput={decimals > 0} {suffix} onchange={next => commitRange(`${next}`)} /></div>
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
  .number-control { width: 100%; max-width: 160px; }
  .number-control :global(.ui-number-stepper) { width: 100%; }
  .setting-error { grid-column: 1 / -1; margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  @media (max-width: 560px) { .setting-row { grid-template-columns: minmax(0, 1fr); } .setting-control { justify-content: flex-start; } }
</style>
