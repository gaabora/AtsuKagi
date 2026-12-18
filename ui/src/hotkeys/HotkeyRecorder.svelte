<script lang="ts">
  // Hotkey recorder window: Auto Detect through AHK, Manual Setup in the page, and an optional action command.
  import WindowDialog from "@karatala/ui/UiWindowDialog.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import IconButton from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import CheckButton from "@karatala/ui/UiCheckButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import MessageBar from "@karatala/ui/UiMessageBar.svelte";
  import { GENERIC_MODIFIERS, SIDE_MODIFIERS, filterKeys, hotkeyKeycaps, type ModifierName } from "../settings/hotkeys";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { HotkeyRecorderModel } from "./recorder.svelte";

  let { model }: { model: HotkeyRecorderModel } = $props();
  const ids = $props.id();

  const request = $derived(model.request);
  const keycaps = $derived(model.partialDisplay ? [] : hotkeyKeycaps(model.pendingRaw));
  const keyChoices = $derived(filterKeys(model.keyFilter, model.key));
  const prefixChoices = $derived(filterKeys(model.prefixFilter, model.prefixKey));
  const modifierChoices = $derived<ModifierName[]>(model.options.sideModifiers ? SIDE_MODIFIERS : GENERIC_MODIFIERS);
  const canRemove = $derived(Boolean(request?.remove && request.hotkey));

  async function save(): Promise<void> {
    if (await model.apply()) model.close();
  }

  function remove(trigger: HTMLElement): void {
    request?.remove?.(trigger);
  }
</script>

{#if request}
  <WindowDialog title={request.title} initialSize={{ width: 560, height: 640 }} blocked={Boolean(confirmation.current)} onClose={() => model.close()} onFocusReturn={() => { if (request.trigger?.isConnected) request.trigger.focus(); }}>
    <div class="recorder">
      <div class="recorder-body">
        <section class="recorder-display" aria-live="polite">
          <span class="display-label">Set a global shortcut for this action</span>
          <span class="display-keys" aria-label={`Hotkey: ${model.readable}`}>
            {#if keycaps.length}
              {#each keycaps as key, idx (idx)}{#if key === "&"}<span class="joiner">&amp;</span>{:else}<Keycap text={key} />{/if}{/each}
            {:else}
              <span class="display-text">{model.readable}</span>
            {/if}
          </span>
        </section>

        {#if model.choice && request.action}
          <div class="recorder-field">
            <span class="field-label" id={`${ids}-command`}>Action command</span>
            <Dropdown label="Action command" placeholder="Choose a command" value={model.choiceValue} options={model.choice.choices.map(value => ({ value, label: value }))} onChange={value => { model.choiceValue = value; model.error = ""; }} />
            {#if request.action.help}<small class="help">{request.action.help}</small>{/if}
          </div>
        {/if}

        <SegmentedControl label="Recording mode" value={model.tab} options={[{ value: "auto", label: "Auto Detect" }, { value: "manual", label: "Manual Setup" }]} onChange={tab => model.setTab(tab)} />

        {#if model.tab === "auto"}
          <section class="recorder-auto" aria-label="Auto Detect">
            <Button tone={model.recording ? "danger" : "primary"} onclick={() => model.toggleRecording()}>
              {model.recording ? `Stop in ${model.secondsLeft} second${model.secondsLeft === 1 ? "" : "s"}` : "Record"}
            </Button>
            <p class="help" role="status">{model.status}</p>
          </section>
        {:else}
          <section class="recorder-manual" aria-label="Manual Setup">
            <fieldset>
              <legend>{model.options.customModifier ? "Custom modifier key" : "Modifiers"}</legend>
              {#if model.options.customModifier}
                <input type="search" aria-label="Filter custom modifier keys" placeholder="Search key" bind:value={model.prefixFilter} />
                <select size="6" aria-label="Custom modifier key" value={model.prefixKey} onchange={event => model.choosePrefixKey(event.currentTarget.value)}>
                  {#each prefixChoices as choice (choice.value)}<option value={choice.value}>{choice.label}</option>{/each}
                </select>
              {:else}
                <div class="modifier-grid" class:side={model.options.sideModifiers}>
                  {#each modifierChoices as name (name)}
                    <CheckButton label={name} checked={model.modifiers.includes(name)} onChange={() => model.toggleModifier(name)} />
                  {/each}
                </div>
              {/if}
            </fieldset>
            {#if !model.options.modifiersOnly}
              <fieldset>
                <legend>Main key</legend>
                <input type="search" aria-label="Filter keys" placeholder="Search key" bind:value={model.keyFilter} />
                <select size="8" aria-label="Main key" value={model.key} onchange={event => model.chooseKey(event.currentTarget.value)} ondblclick={() => model.useManualHotkey()}>
                  {#each keyChoices as choice (choice.value)}<option value={choice.value}>{choice.label}</option>{/each}
                </select>
              </fieldset>
            {/if}
          </section>
        {/if}

        <div class="recorder-options">
          <CheckButton label="Distinguish left and right modifiers" checked={model.options.sideModifiers} onChange={value => model.setOption("sideModifiers", value)} />
          <CheckButton label="Use a custom modifier key" checked={model.options.customModifier} onChange={value => model.setOption("customModifier", value)} />
        </div>
        <details class="recorder-advanced">
          <summary>Advanced options</summary>
          <div class="recorder-options">
            <CheckButton label="Capture mouse" checked={model.options.mouse} onChange={value => model.setOption("mouse", value)} />
            <CheckButton label="Capture gamepad" checked={model.options.gamepad} onChange={value => model.setOption("gamepad", value)} />
            <CheckButton label="Passthrough (~)" checked={model.options.passthrough} onChange={value => model.setOption("passthrough", value)} />
            <CheckButton label="Wildcard (*)" checked={model.options.wildcard} onChange={value => model.setOption("wildcard", value)} />
            <CheckButton label="Modifiers-only key" checked={model.options.modifiersOnly} onChange={value => model.setOption("modifiersOnly", value)} />
            <CheckButton label="Allow risky hotkeys" checked={model.options.allowRisky} onChange={value => model.setOption("allowRisky", value)} />
          </div>
        </details>
      </div>

      {#if model.error}<MessageBar class="recorder-error" role="alert" message={model.error} />{/if}

      <footer class="recorder-footer">
        {#if canRemove}
          <IconButton variant="icon" label="Remove hotkey" title="Remove hotkey" onclick={event => remove(event.currentTarget)}><Icon name="sharedControls.remove" size={16} /></IconButton>
        {/if}
        <IconButton variant="icon" label="Reset to the default hotkey" title="Reset to the default hotkey" disabled={!request.defaultHotkey} onclick={() => model.reset()}><Icon name="navigation.reload" size={16} /></IconButton>
        <span class="spacer"></span>
        <Button onclick={() => model.close()}>Cancel</Button>
        <Button tone="primary" disabled={model.recording || model.saving} onclick={save}>Save Hotkey</Button>
      </footer>
    </div>
  </WindowDialog>
{/if}

<style>
  .recorder { display: flex; flex-direction: column; height: 100%; min-height: 0; }
  .recorder-body { flex: 1; min-height: 0; overflow: auto; display: grid; align-content: start; gap: 14px; padding: 12px 16px; }
  .recorder-display { display: grid; gap: 8px; justify-items: center; padding: 14px; border-radius: 8px; background: var(--theme-workbench-surface); }
  .display-label, .help { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .display-keys { display: inline-flex; flex-wrap: wrap; justify-content: center; align-items: center; gap: 4px; min-height: 22px; font-size: 15px; }
  .display-text { font-weight: var(--ui-weight-strong); }
  .joiner { color: var(--theme-workbench-muted); }
  .recorder-field { display: grid; gap: 4px; }
  .field-label { font-weight: var(--ui-weight-strong); }
  .recorder-auto { display: grid; justify-items: center; gap: 8px; }
  .recorder-auto p { margin: 0; text-align: center; }
  .recorder-manual { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
  fieldset { display: grid; align-content: start; gap: 6px; min-width: 0; margin: 0; padding: 0; border: 0; }
  legend { margin-bottom: 6px; padding: 0; font-weight: var(--ui-weight-strong); }
  .modifier-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 6px; }
  .modifier-grid.side { grid-template-columns: repeat(2, 1fr); }
  select { width: 100%; min-height: 120px; }
  .recorder-options { display: flex; flex-wrap: wrap; gap: 6px; }
  .recorder-advanced summary { cursor: pointer; color: var(--theme-workbench-muted); margin-bottom: 8px; }
  .recorder :global(.recorder-error) { margin: 0 16px; padding: 8px 10px; border-radius: 6px; color: var(--delete); background: color-mix(in srgb, var(--delete) 12%, transparent); }
  .recorder-footer { display: flex; align-items: center; gap: 6px; padding: 10px 16px 12px; }
  .spacer { flex: 1; }
  @media (max-width: 520px) { .recorder-manual { grid-template-columns: 1fr; } }
</style>
