<script lang="ts">
  // The parameters of one action as SettingsField rows. An action parameter shows a list of actions with their own fields below (one level); deeper actions stay as text.
  // The action text is the state: every change gives a new text to onChange.
  import { tick, untrack } from "svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import SettingsField from "../fields/SettingsField.svelte";
  import KeyPicker from "../hotkeys/KeyPicker.svelte";
  import type { FieldDescriptor, FieldValue, ParameterProblem } from "../settings/types";
  import ActionFields from "./ActionFields.svelte";
  import { formField, isChanged, nestedChoices, nestedProblems, newActionText, readAction, valueOf, withValue, type ActionLookup, type CatalogAction, type WindowChoice } from "./actionForm";

  let { text, catalog, lookup, window, problems, nested = false, disabled = false, onChange, onBrowse }: {
    text: string;
    catalog: CatalogAction[];
    lookup: ActionLookup;
    /** The window of a newly chosen nested action. */
    window: WindowChoice;
    problems: ParameterProblem[];
    nested?: boolean;
    disabled?: boolean;
    onChange(text: string): void;
    onBrowse?(currentPath: string): Promise<string>;
  } = $props();

  const ids = $props.id();
  const DEFAULT_ACTION = " default";
  const read = $derived(readAction(text, lookup));
  let pickingKey = $state<string | null>(null);
  let pickerTrigger: HTMLElement | null = null;
  // Another action has other keys.
  $effect(() => { void read?.action.action; untrack(() => { pickingKey = null; }); });

  function set(param: FieldDescriptor, value: FieldValue | undefined): Promise<boolean> {
    onChange(withValue(text, lookup, param.key, value === undefined ? undefined : `${value}`));
    return Promise.resolve(true);
  }

  function chooseAction(param: FieldDescriptor, name: string): void {
    if (name === DEFAULT_ACTION) { void set(param, undefined); return; }
    if (readAction(read ? valueOf(read, param) : "", lookup)?.action.action !== name) void set(param, newActionText(name, lookup, window));
  }

  async function closePicker(): Promise<void> {
    pickingKey = null;
    await tick();
    if (pickerTrigger?.isConnected) pickerTrigger.focus();
  }

  const messageOf = (param: FieldDescriptor) => problems.filter(problem => problem.path === param.key && param.key).map(problem => problem.message).join(" ");
</script>

{#if read}
  <div class="action-fields" class:nested inert={disabled}>
    {#each read.params as param (`${read.action.action}.${param.key}`)}
      {@const value = valueOf(read, param)}
      {@const inner = param.type === "action" && !nested ? readAction(value, lookup) : null}
      {#if param.type === "action" && !nested && (inner || !value)}
        <!-- An action list has more parts than one SettingsField control, so this row has the same layout with its own list. -->
        <div class="action-row" data-field-key={param.key}>
          <div class="action-meta">
            <span class="action-label">{param.label || param.key}</span>
            {#if param.description}<small id={`${ids}-${param.key}`}>{param.description}</small>{/if}
          </div>
          <Dropdown label={param.label || param.key} value={inner?.action.action ?? (param.default === undefined ? "" : DEFAULT_ACTION)} placeholder="Choose an action"
            options={[...(param.default === undefined ? [] : [{ value: DEFAULT_ACTION, label: param.defaultLabel || "None" }]), ...nestedChoices(catalog, param).map(item => ({ value: item.key, label: `${item.group}: ${item.label}` }))]}
            onChange={name => chooseAction(param, name)} />
          {#if messageOf(param)}<p class="action-error" role="alert">{messageOf(param)}</p>{/if}
          {#if inner?.params.length}
            <div class="action-inner" role="group" aria-label={`Parameters of ${inner.action.label || inner.action.action}`}>
              <ActionFields nested text={value} {catalog} {lookup} {window} problems={nestedProblems(problems, param.key)} onChange={next => set(param, next)} {onBrowse} />
            </div>
          {/if}
        </div>
      {:else}
        <!-- A nested action that stays as text also shows the problems of its own values here. -->
        <SettingsField live field={formField(param, value)} error={messageOf(param) || (param.type === "action" ? nestedProblems(problems, param.key).map(problem => problem.message).join(" ") : "")}
          onSave={next => set(param, next)}
          onReset={isChanged(read, param) ? () => set(param, undefined) : undefined}
          onBrowse={onBrowse ? () => onBrowse(value) : undefined}
          onAssignHotkey={trigger => { pickerTrigger = trigger; pickingKey = pickingKey === param.key ? null : param.key; }} />
        {#if pickingKey === param.key}
          <!-- svelte-ignore a11y_no_static_element_interactions -->
          <!-- Escape inside the keyboard closes only the keyboard. -->
          <div class="action-picker" onkeydown={event => { if (event.key === "Escape" && !event.defaultPrevented) { event.preventDefault(); event.stopPropagation(); void closePicker(); } }}>
            <KeyPicker label={param.label || param.key} {value} onKey={key => { void set(param, key); void closePicker(); }} />
          </div>
        {/if}
      {/if}
    {/each}
  </div>
{/if}

<style>
  .action-fields { display: grid; min-width: 0; }
  /* The same columns as .setting-row in SettingsField. */
  .action-row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(180px, 280px); align-items: center; gap: 4px 24px; min-height: 36px; padding: 5px 8px; }
  .action-row > :global(.ui-dropdown) { width: 100%; min-width: 0; }
  .action-meta { display: grid; gap: 3px; min-width: 0; }
  .action-meta small { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .action-error { grid-column: 1 / -1; margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  .action-inner { grid-column: 1 / -1; min-width: 0; margin: 2px 0 2px 8px; padding-left: 12px; border-left: 2px solid color-mix(in srgb, var(--theme-workbench-border) 80%, transparent); }
  .nested :global(.setting-row) { padding-right: 0; }
  .action-picker { min-width: 0; padding: 4px 8px 8px; overflow-x: auto; }
  @media (max-width: 560px) { .action-row { grid-template-columns: minmax(0, 1fr); } }
</style>
