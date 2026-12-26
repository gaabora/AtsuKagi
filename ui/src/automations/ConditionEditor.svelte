<script lang="ts">
  // One condition row, or an "any of" or "not" group with its children.
  import Button from "@karatala/ui/UiButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import NumberStepper from "@karatala/ui/UiNumberStepper.svelte";
  import Self from "./ConditionEditor.svelte";
  import { ICONS } from "./icons";
  import { CONDITION_TYPES, WINDOW_EXAMPLE } from "./rules";
  import type { AutomationsModel } from "./automations.svelte";
  import type { Condition } from "./types";

  let { model, condition, depth = 0, onchange }: { model: AutomationsModel; condition: Condition; depth?: number; onchange(): void } = $props();
  const ids = $props.id();
  const TYPE_OPTIONS = CONDITION_TYPES.map(entry => ({ value: entry.value as string, label: entry.label }));
  const POWER_OPTIONS = [{ value: "battery", label: "On battery" }, { value: "ac", label: "Plugged in" }];
  const CHARGING_OPTIONS = [{ value: "true", label: "Is charging" }, { value: "false", label: "Is not charging" }];
  // Number fields keep the stored unit: idle is in milliseconds and shows seconds.
  const NUMBERS: Record<string, { max: number; scale: number; suffix: string; step: number; decimals: number }> = {
    idle: { max: 2147483.647, scale: 1000, suffix: "s", step: 1, decimals: 3 },
    "battery-percent-at-most": { max: 100, scale: 1, suffix: "%", step: 1, decimals: 0 },
    "battery-minutes-at-most": { max: 10080, scale: 1, suffix: "min", step: 5, decimals: 0 },
  };

  const typeLabel = $derived(CONDITION_TYPES.find(entry => entry.value === condition.type)?.label ?? "Condition value");
  const number = $derived(NUMBERS[condition.type]);
  const issue = $derived(model.issueFor(`condition:${condition._uiId}`));
  const remove = () => { model.deleteCondition(condition._uiId!); onchange(); };
  const exclude = () => { model.wrapConditionNot(condition._uiId!); onchange(); };

  function setValue(value: unknown): void {
    condition.value = value;
    onchange();
  }
</script>

{#if condition.type === "or" || condition.type === "not"}
  <div class="group" style:--depth={depth} data-condition-id={condition._uiId}>
    <div class="row">
      <strong>{condition.type === "or" ? "Any of these is true" : "Not true"}</strong>
      <span class="spacer"></span>
      {#if condition.type === "or"}
        <Button onclick={() => { model.addConditionChild(condition._uiId!); onchange(); }}>Add condition</Button>
        <Button variant="icon" filled={false} label="Turn this group into its opposite" onclick={exclude}><Icon path={ICONS.exclude} size={16} /></Button>
      {/if}
      <Button variant="icon" filled={false} label="Remove group" onclick={remove}><Icon name="sharedControls.remove" size={16} /></Button>
    </div>
    {#if condition.type === "or"}
      {#each (condition.value as Condition[]) ?? [] as child (child._uiId)}
        <Self {model} condition={child} depth={depth + 1} {onchange} />
      {/each}
    {:else if condition.value && typeof condition.value === "object"}
      <Self {model} condition={condition.value as Condition} depth={depth + 1} {onchange} />
    {/if}
    {#if issue}<p class="issue" role="alert">{issue}</p>{/if}
  </div>
{:else}
  <div class="leaf" style:--depth={depth} data-condition-id={condition._uiId}>
    <div class="row">
      <Dropdown label="Condition type" placeholder={condition.type} value={condition.type} options={TYPE_OPTIONS} onChange={value => { model.setConditionType(condition, value); onchange(); }} />
      {#if condition.type === "charging"}
        <SegmentedControl label="Charging" value={condition.value ? "true" : "false"} options={CHARGING_OPTIONS} onChange={value => setValue(value === "true")} />
      {:else if condition.type === "power-source"}
        <SegmentedControl label="Power source" value={`${condition.value}`} options={POWER_OPTIONS} onChange={value => setValue(value)} />
      {:else if number}
        <NumberStepper label={typeLabel} value={Number(condition.value) / number.scale} min={0} max={number.max} step={number.step} allowFractionalInput={number.decimals > 0} decimalPlaces={number.decimals} suffix={number.suffix} onchange={value => setValue(Math.round(value * number.scale))} />
      {:else}
        <input class="selector" type="text" spellcheck="false" aria-label={`${typeLabel}: window title or selector`} placeholder={WINDOW_EXAMPLE} value={`${condition.value ?? ""}`} aria-invalid={issue ? "true" : undefined} aria-describedby={issue ? `${ids}-issue` : undefined} oninput={event => setValue(event.currentTarget.value)} />
      {/if}
      <span class="spacer"></span>
      <Button variant="icon" filled={false} label="Turn this condition into its opposite" onclick={exclude}><Icon path={ICONS.exclude} size={16} /></Button>
      <Button variant="icon" filled={false} label="Remove condition" onclick={remove}><Icon name="sharedControls.remove" size={16} /></Button>
    </div>
    {#if issue}<p class="issue" id={`${ids}-issue`} role="alert">{issue}</p>{/if}
  </div>
{/if}

<style>
  .group, .leaf { display: grid; gap: 4px; margin-left: calc(var(--depth, 0) * 16px); }
  .group { padding: 6px 8px; border-radius: var(--karatala-radius-control, 5px); background: var(--theme-workbench-raised); }
  .row { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; min-height: 28px; }
  .spacer { flex: 1; }
  .selector { flex: 1 1 200px; min-width: 160px; }
  .issue { margin: 0; color: var(--theme-status-delete); font-size: var(--ui-font-small); }
</style>
