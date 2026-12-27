<script lang="ts">
  // The form of one field or axis rule. The core checks the values when the user applies them.
  import { untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import NumberStepper from "@karatala/ui/UiNumberStepper.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import TextInput from "@karatala/ui/UiTextInput.svelte";
  import { isOk, type HostResult } from "../host/HostBridge";
  import { bitPlace, type ProfileAxis, type ProfileField } from "./profile";

  let { rule, sources, onApply, onCancel }: { rule: ProfileField | ProfileAxis; sources: { value: string; label: string }[]; onApply(rule: ProfileField | ProfileAxis): Promise<HostResult>; onCancel(): void } = $props();
  const KINDS = [{ value: "button" as const, label: "Button", text: "button" }, { value: "relative" as const, label: "Wheel: reports each turn", text: "wheel" }, { value: "absolute" as const, label: "Position, such as a slider", text: "position" }];
  const MODES = [{ value: "steps" as const, label: "One step for each part of the way", text: "steps" }, { value: "threshold" as const, label: "A press when it is away from the center", text: "press" }];
  let draft = $state(untrack(() => ({ ...rule })));
  let error = $state("");
  const hasMore = untrack(() => "kind" in rule && (rule.guardByte >= 0 || rule.positiveCode !== "" || rule.signed === 1));

  async function apply(): Promise<void> {
    const reply = await onApply({ ...draft, label: draft.label.trim() });
    error = isOk(reply) ? "" : reply.error || "Check the values.";
  }
</script>

{#snippet number(label: string, value: number, change: (value: number) => void, min?: number, max?: number, isWhole = true)}
  <div class="row"><span>{label}</span><NumberStepper {label} {value} {min} {max} step={1} allowFractionalInput={!isWhole} onchange={change} /></div>
{/snippet}

<div class="shortcut-editor rule-editor" data-rule-editor="">
  <label class="row"><span>Name</span><TextInput bind:value={draft.label} maxlength={60} spellcheck={false} data-rule-name="" /></label>
  {#if "kind" in draft}
    {@const field = draft}
    <div class="row"><span>Kind</span><SegmentedControl label="Kind" value={field.kind} options={KINDS} onChange={kind => { field.kind = kind; }} /></div>
    {@render number("Report number", field.reportId, value => { field.reportId = value; }, 0, 255)}
    {@render number(`First bit (${bitPlace(field.offset)})`, field.offset, value => { field.offset = value; }, 8, 2047)}
    {@render number("Bits", field.bits, value => { field.bits = value; }, 1, 32)}
    {#if field.kind === "button"}{@render number("Value when pressed", field.pressed, value => { field.pressed = value; })}{/if}
    <details open={hasMore}>
      <summary>more</summary>
      <div class="row"><span>Can be negative</span><Switch compact checked={field.signed === 1} label="Can be negative" onChange={on => { field.signed = on ? 1 : 0; }} /></div>
      {#if field.kind === "relative"}
        <div class="row"><span>Own codes for + and -</span><Switch compact checked={field.positiveCode !== ""} label="Own codes for + and -" onChange={on => { [field.positiveCode, field.negativeCode] = on ? [1, 2] : ["", ""]; }} /></div>
        {#if field.positiveCode !== ""}
          {@render number("Code for +", field.positiveCode, value => { field.positiveCode = value; })}
          {@render number("Code for -", Number(field.negativeCode), value => { field.negativeCode = value; })}
        {/if}
      {/if}
      <div class="row"><span>Only when a byte has a value</span><Switch compact checked={field.guardByte >= 0} label="Only when a byte has a value" onChange={on => { field.guardByte = on ? 1 : -1; }} /></div>
      {#if field.guardByte >= 0}
        {@render number("Byte", field.guardByte, value => { field.guardByte = value; }, 0, 255)}
        {@render number("Its value", field.guardValue, value => { field.guardValue = value; }, 0, 255)}
      {/if}
    </details>
  {:else}
    {@const axis = draft}
    <div class="row"><span>Axis</span><Dropdown label="Axis" value={axis.source} options={sources} onChange={source => { axis.source = source; }} /></div>
    <div class="row"><span>Makes</span><SegmentedControl label="Makes" value={axis.mode} options={MODES} onChange={mode => { axis.mode = mode; }} /></div>
    {#if axis.mode === "steps"}
      {@render number("Units for one step", axis.step, value => { axis.step = value; }, 0, undefined, false)}
      {@render number("Units of a full turn (0: no turn)", axis.wrap, value => { axis.wrap = value; }, 0, undefined, false)}
    {/if}
    {@render number("Center", axis.center, value => { axis.center = value; }, undefined, undefined, false)}
    {@render number("Quiet zone around the center", axis.deadZone, value => { axis.deadZone = value; }, 0, undefined, false)}
    {#if axis.mode === "threshold"}{@render number("Release margin", axis.hysteresis, value => { axis.hysteresis = value; }, 0, undefined, false)}{/if}
  {/if}
  {#if error}<p class="problem" role="alert">{error}</p>{/if}
  <div class="shortcut-editor-footer">
    <Button onclick={onCancel}>Cancel</Button>
    <Button tone="primary" data-apply-rule="" onclick={() => void apply()}>Apply</Button>
  </div>
</div>

<style>
  .rule-editor { display: grid; gap: 2px; }
  .row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(160px, 300px); align-items: center; gap: 4px 24px; min-height: 34px; padding: 3px 8px; }
  .row > :global(:last-child) { justify-self: start; }
  .row > :global(.ui-dropdown), .row > :global(.ui-text-input) { width: 100%; }
  summary { padding: 6px 8px; cursor: pointer; color: var(--karatala-color-muted); }
  .problem { margin: 4px 8px; color: var(--delete); }
  @media (max-width: 560px) { .row { grid-template-columns: minmax(0, 1fr); } }
</style>
