<script lang="ts">
  // Renders one settings field descriptor, as SettingsFormRenderer.renderField does in the current WebView.
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import ChoiceControl from "./ChoiceControl.svelte";
  import ColorPicker from "@karatala/ui/UiColorPicker.svelte";
  import { tick } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import NumberStepper from "@karatala/ui/UiNumberStepper.svelte";
  import { browserColorSampler } from "@karatala/ui/color-sampler.ts";
  import HotkeyControl from "../hotkeys/HotkeyControl.svelte";
  import { fieldControl, keyListOf } from "../settings/keyFields";
  import type { FieldDescriptor, FieldValue } from "../settings/types";
  import { toCssColor, toStoredColor } from "../settings/color";
  import { defaultText, fieldUnit } from "../settings/fieldText";
  import { formatRangeValue, snapRangeValue } from "../settings/range";

  let { field, error = "", live = false, onSave, onAssignHotkey, onRemoveHotkey, onBrowse, onReset }: {
    field: FieldDescriptor;
    error?: string;
    /** Text goes to onSave while the user types, for a form with its own Save. */
    live?: boolean;
    onSave(value: FieldValue): Promise<boolean>;
    /** index is set for a list of keys: the key to change, or the list length to add one. */
    onAssignHotkey?(trigger: HTMLElement, index?: number): void;
    onRemoveHotkey?(trigger: HTMLElement, index?: number): void;
    /** Opens a native file dialog and returns the chosen path, or "" when cancelled. */
    onBrowse?(): Promise<string>;
    /** Shows a button that brings back the default value. */
    onReset?(): void;
  } = $props();

  const inputId = $props.id();
  const colorSampler = browserColorSampler();
  let localError = $state("");

  const control = $derived(fieldControl(field));
  const numberText = $derived(control === "number" || control === "range" ? fieldUnit(field) : undefined);
  const unit = $derived(numberText?.unit);
  const label = $derived(numberText?.label ?? `${field.label || field.key}`);
  const suffix = $derived(unit ? (unit === "%" ? " %" : ` ${unit}`) : undefined);
  const textValue = $derived(`${field.value ?? ""}`);
  const keyList = $derived(keyListOf(textValue));
  // A text field that holds a file path gets the wide path column too, as in KoMandir, though it has no Browse button.
  const layout = $derived(control === "text" && (/\bpath\b/i.test(`${field.label ?? ""}`) || /^([a-z]:)?[\\/]|\.(exe|wav|mp3|txt|json|ini|log)$/i.test(textValue)) ? "path" : control);
  const checked = $derived(field.value === true || field.value === 1 || field.value === "1" || field.value === "true");
  const min = $derived(Number.isFinite(Number(field.validation?.min)) && field.validation?.min !== undefined ? Number(field.validation.min) : undefined);
  const max = $derived(Number.isFinite(Number(field.validation?.max)) && field.validation?.max !== undefined ? Number(field.validation.max) : undefined);
  const step = $derived(Number(field.validation?.step ?? field.step) > 0 ? Number(field.validation?.step ?? field.step) : 1);
  const decimals = $derived(`${step}`.split(".")[1]?.length ?? 0);
  const selectOptions = $derived.by(() => {
    const list = Array.isArray(field.options) && field.options.length ? field.options : [{ value: field.value ?? field.default ?? "", label: `${field.value ?? field.default ?? ""}` }];
    return list.map(option => ({ value: `${option.value ?? ""}`, label: `${option.label ?? option.value ?? ""}`, icon: option.icon, short: option.short }));
  });
  /** The reset button goes away with the changed value, so the focus moves to the control. */
  async function resetField(button: HTMLElement): Promise<void> {
    const control = button.closest(".setting-control");
    onReset?.();
    await tick();
    // The input first: a number field also has step buttons.
    (control?.querySelector<HTMLElement>("input, textarea") ?? control?.querySelector<HTMLElement>("button"))?.focus();
  }

  /** "From settings" or another name of the default: the color is hidden until the user chooses one. */
  const namedColor = $derived(control === "color" && !!field.defaultLabel);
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

  /** A long path shows its end, the file name, when it does not fit. Typing still starts where the user clicks. */
  function showEnd(input: HTMLInputElement, value: string): { update(next: string): void } {
    const scroll = () => { if (document.activeElement !== input) input.scrollLeft = input.scrollWidth; };
    requestAnimationFrame(scroll);
    return { update: () => requestAnimationFrame(scroll) };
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

<div class="setting-row" data-field-key={field.key} data-control={layout}>
  <div class="setting-meta">
    {#if ["switch", "checkbox", "select", "segmented", "color", "hotkey", "modifiers", "key", "keys"].includes(control)}
      <span class="setting-label" id={`${inputId}-label`}>{label}</span>
    {:else}
      <label class="setting-label" for={inputId}>{label}</label>
    {/if}
    {#if field.description}<small class="setting-description" id={`${inputId}-description`}>{field.description}</small>{/if}
  </div>
  <div class="setting-control">
    {#if control === "switch" || control === "checkbox"}
      <Switch compact {label} {checked} aria-describedby={describedBy} onChange={next => onSave(next)} />
    {:else if control === "select" || control === "segmented"}
      <!-- Segments when the few choices fit in the control column, the dropdown otherwise (fields/choices.ts). The reserve keeps room for the reset button, so the control stays the same when a value is chosen. -->
      <ChoiceControl {label} value={textValue} options={selectOptions} field={{ type: field.type, choice: control === "segmented" ? "segments" : field.choice }} placeholder={textValue || "Choose"} reserve={30} onChange={next => { void onSave(next); }} />
    {:else if control === "color"}
      <div class="color-control">
        {#if namedColor}<SegmentedControl {label} value={textValue ? "color" : ""} options={[{ value: "", label: field.defaultLabel! }, { value: "color", label: "Color" }]} onChange={next => onSave(next ? `${field.default ?? ""}` : "")} />{/if}
        {#if !namedColor || textValue}<input type="text" class="color-text" value={textValue} placeholder={`${field.default ?? ""}`} spellcheck="false" aria-labelledby={`${inputId}-label`} aria-describedby={describedBy} aria-invalid={shownError ? "true" : undefined} onchange={event => commitColor(event.currentTarget)} />
        <ColorPicker {label} value={cssColor} {colorSampler} onChange={next => onSave(toStoredColor(next, field.value, field.default))} />{/if}
      </div>
    {:else if control === "number"}
      <div class="number-control"><NumberStepper {label} value={numberValue} {min} {max} {step} largeStep={step * 10} decimalPlaces={decimals} allowFractionalInput={decimals > 0} {suffix} placeholder={numberValue === undefined ? field.defaultLabel ?? `${field.default ?? ""}` : undefined} onchange={next => commitNumber(next)} /></div>
    {:else if control === "range"}
      <!-- A range field is a number field too, as in KoMandir: one number box with the step of the descriptor (for example 10 or 100 ms). Up and Down change it by ten steps. -->
      <div class="number-control"><NumberStepper {label} value={Number(rangeShown)} min={rangeMin} max={max ?? 100} {step} largeStep={step * 10} decimalPlaces={decimals} allowFractionalInput={decimals > 0} {suffix} onchange={next => commitRange(`${next}`)} /></div>
    {:else if control === "hotkey"}
      <HotkeyControl hotkey={textValue} {label} disabled={!onAssignHotkey} onAssign={trigger => onAssignHotkey?.(trigger)} onRemove={trigger => onRemoveHotkey?.(trigger)} />
    {:else if control === "modifiers" || control === "key"}
      <!-- Modifier keys only ("!+" is Alt + Shift) or one held key ("LShift"): keycaps that open the recorder in that mode. There is always a key, so nothing to remove. -->
      <HotkeyControl hotkey={textValue} {label} editing={false} emptyText={control === "key" ? "+ key" : "+ keys"} disabled={!onAssignHotkey} onAssign={trigger => onAssignHotkey?.(trigger)} onRemove={() => {}} />
    {:else if control === "keys"}
      <!-- A list of single keys ("e, f"): one keycap each with a cross that removes it, and "+" that adds one. -->
      <span class="key-list">
        {#each keyList as key, idx (key)}
          <HotkeyControl hotkey={key} {label} disabled={!onAssignHotkey} onAssign={trigger => onAssignHotkey?.(trigger, idx)} onRemove={trigger => onRemoveHotkey?.(trigger, idx)} />
        {/each}
        <HotkeyControl hotkey="" {label} short={keyList.length > 0} emptyText="+ key" disabled={!onAssignHotkey} onAssign={trigger => onAssignHotkey?.(trigger, keyList.length)} onRemove={() => {}} />
      </span>
    {:else if control === "path" && onBrowse}
      <div class="path-control">
        <input id={inputId} type="text" value={textValue} title={textValue} use:showEnd={textValue} aria-describedby={describedBy} aria-invalid={shownError ? "true" : undefined} required={field.validation?.required} spellcheck="false" onblur={event => showEnd(event.currentTarget, textValue)} oninput={event => { if (live) void commitText(event.currentTarget); }} onchange={event => commitText(event.currentTarget)} />
        <Button disabled={browsing} onclick={browse}>Browse</Button>
      </div>
    {:else}
      {#if layout === "path"}
        <input id={inputId} type="text" value={textValue} title={textValue} use:showEnd={textValue} aria-describedby={describedBy} aria-invalid={shownError ? "true" : undefined} required={field.validation?.required} spellcheck="false" onblur={event => showEnd(event.currentTarget, textValue)} onchange={event => commitText(event.currentTarget)} />
      {:else}
        <input id={inputId} type="text" value={textValue} aria-describedby={describedBy} aria-invalid={shownError ? "true" : undefined} required={field.validation?.required} spellcheck="false" oninput={event => { if (live) void commitText(event.currentTarget); }} onchange={event => commitText(event.currentTarget)} />
      {/if}
    {/if}
    {#if onReset}<Button variant="icon" filled={false} class="setting-reset" label={`Reset ${label} to the default: ${defaultText(field)}`} onclick={event => resetField(event.currentTarget)}><Icon name="navigation.reload" size={14} /></Button>{/if}
  </div>
  {#if shownError}<p class="setting-error" role="alert">{shownError}</p>{/if}
</div>

<style>
  .setting-row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(180px, 280px); align-items: center; gap: 4px 24px; min-height: 36px; padding: 5px var(--card-pad, 8px); }
  .setting-meta { display: grid; gap: 3px; min-width: 0; }
  .setting-label { color: var(--karatala-color-text); }
  .setting-description { color: var(--karatala-color-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .setting-control { display: flex; align-items: center; justify-content: flex-end; gap: 4px; min-width: 0; }
  /* Paths are long: their control column is wider than the 280 px of other fields. */
  .setting-row[data-control="path"] { grid-template-columns: minmax(0, 1fr) minmax(220px, 440px); }
  /* One height for every control in a row: text fields match the dropdowns and number steppers (26 px). */
  .setting-control input[type="text"] { height: 26px; }
  .setting-control input[aria-invalid="true"] { box-shadow: inset 0 0 0 1px var(--delete); }
  .setting-control > input { width: 100%; }
  .setting-control :global(.ui-dropdown) { width: 100%; }
  .setting-control > :global(.choice-control.is-segments) { width: auto; }
  .key-list { display: flex; flex-wrap: wrap; justify-content: flex-end; align-items: center; gap: 4px 6px; }
  .path-control { display: flex; gap: 6px; width: 100%; }
  .path-control input { flex: 1; min-width: 0; }
  .color-control { display: flex; align-items: center; gap: 8px; }
  .color-control { width: 100%; justify-content: flex-end; }
  .color-text { flex: 1; min-width: 0; max-width: 120px; font-variant-numeric: tabular-nums; }
  .number-control { width: 100%; max-width: 160px; }
  .number-control :global(.ui-number-stepper) { width: 100%; }
  .setting-error { grid-column: 1 / -1; margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  @media (max-width: 560px) { .setting-row { grid-template-columns: minmax(0, 1fr); } .setting-control { justify-content: flex-start; } }
  /* The same in a narrow card. A path row needs more room: its field is wide. */
  @container (max-width: 480px) { .setting-row { grid-template-columns: minmax(0, 1fr); } .setting-control { justify-content: flex-start; } }
  @container (max-width: 620px) { .setting-row[data-control="path"] { grid-template-columns: minmax(0, 1fr); } .setting-row[data-control="path"] .setting-control { justify-content: flex-start; } }
</style>
