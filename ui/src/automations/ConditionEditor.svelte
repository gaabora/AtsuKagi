<script lang="ts">
  // One condition row, or an Any-of or Exclude group with its children.
  import Button from "@karatala/ui/UiButton.svelte";
  import Self from "./ConditionEditor.svelte";
  import { CONDITION_TYPES, conditionUsesNumber } from "./rules";
  import type { AutomationsModel } from "./automations.svelte";
  import type { Condition } from "./types";

  let { model, condition, depth = 0, onchange }: { model: AutomationsModel; condition: Condition; depth?: number; onchange(): void } = $props();
  const typeLabel = $derived(CONDITION_TYPES.find(entry => entry.value === condition.type)?.label ?? "Condition value");

  function setValue(value: unknown): void {
    condition.value = value;
    onchange();
  }
</script>

{#if condition.type === "or" || condition.type === "not"}
  <div class="condition group" style:--depth={depth} data-condition-id={condition._uiId}>
    <div class="group-title">
      <strong>{condition.type === "or" ? "Any of these is true" : "This must be false"}</strong>
      <span class="row-actions">
        {#if condition.type === "or"}
          <Button onclick={() => { model.addConditionChild(condition._uiId!); onchange(); }}>Add condition</Button>
          <Button onclick={() => { model.wrapConditionNot(condition._uiId!); onchange(); }}>Exclude group</Button>
        {/if}
        <Button onclick={() => { model.deleteCondition(condition._uiId!); onchange(); }}>Remove</Button>
      </span>
    </div>
    {#if condition.type === "or"}
      {#each (condition.value as Condition[]) ?? [] as child (child._uiId)}
        <Self {model} condition={child} depth={depth + 1} {onchange} />
      {:else}
        <p class="muted">Add at least one condition.</p>
      {/each}
    {:else if condition.value && typeof condition.value === "object"}
      <Self {model} condition={condition.value as Condition} depth={depth + 1} {onchange} />
    {/if}
  </div>
{:else}
  <div class="condition leaf" style:--depth={depth} data-condition-id={condition._uiId}>
    <select aria-label="Condition type" value={condition.type} onchange={event => { model.setConditionType(condition, event.currentTarget.value); onchange(); }}>
      {#each CONDITION_TYPES as entry (entry.value)}<option value={entry.value}>{entry.label}</option>{/each}
    </select>
    {#if condition.type === "charging"}
      <label class="check"><input type="checkbox" checked={Boolean(condition.value)} onchange={event => setValue(event.currentTarget.checked)} /><span>Required</span></label>
    {:else if condition.type === "power-source"}
      <select aria-label="Power source" value={`${condition.value}`} onchange={event => setValue(event.currentTarget.value)}>
        <option value="battery">Battery</option>
        <option value="ac">AC power</option>
      </select>
    {:else if condition.type === "idle"}
      <input type="number" min="0" step="0.001" aria-label={typeLabel} value={Number(condition.value) / 1000} oninput={event => setValue(Math.round(Number(event.currentTarget.value) * 1000))} />
    {:else if conditionUsesNumber(condition.type)}
      <input type="number" min="0" aria-label={typeLabel} value={condition.value as number} oninput={event => setValue(Number(event.currentTarget.value))} />
    {:else}
      <input type="text" aria-label={typeLabel} placeholder="e.g. ahk_exe notepad.exe" value={`${condition.value ?? ""}`} oninput={event => setValue(event.currentTarget.value)} />
    {/if}
    <span class="row-actions">
      <Button onclick={() => { model.wrapConditionNot(condition._uiId!); onchange(); }}>Exclude</Button>
      <Button onclick={() => { model.deleteCondition(condition._uiId!); onchange(); }}>Remove</Button>
    </span>
  </div>
{/if}

<style>
  .condition { margin-left: calc(var(--depth, 0) * 14px); }
  .leaf { display: grid; grid-template-columns: minmax(160px, 1fr) minmax(120px, 1fr) auto; align-items: center; gap: 6px; padding: 4px 0; }
  .group { display: grid; gap: 4px; padding: 8px; border-left: 2px solid var(--theme-workbench-accent); border-radius: 4px; background: color-mix(in srgb, var(--theme-workbench-accent) 6%, transparent); }
  .group-title { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px; }
  .row-actions { display: inline-flex; flex-wrap: wrap; gap: 4px; }
  .check { display: inline-flex; align-items: center; gap: 6px; }
  .muted { margin: 2px 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  @media (max-width: 620px) { .leaf { grid-template-columns: 1fr; } }
</style>
