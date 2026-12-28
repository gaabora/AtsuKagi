<script lang="ts">
  // Hotkey recorder window: Auto Detect through AHK, Manual Setup in the page, and an optional action command.
  // Layout of the old window (includes/ui/settings.html): keys on top, command, mode, options, status line, actions at the bottom.
  import { untrack } from "svelte";
  import WindowDialog from "@karatala/ui/UiWindowDialog.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import CheckButton from "@karatala/ui/UiCheckButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import KeyPicker from "./KeyPicker.svelte";
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import HotkeyHint from "@karatala/ui/UiHotkeyHint.svelte";
  import MessageBar from "@karatala/ui/UiMessageBar.svelte";
  import HelpButton from "@karatala/ui/UiHelpButton.svelte";
  import { GENERIC_MODIFIERS, SIDE_MODIFIERS, hotkeyKeycaps, humanizeKeyName, type ModifierName } from "../settings/hotkeys";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { HotkeyRecorderModel } from "./recorder.svelte";

  let { model }: { model: HotkeyRecorderModel } = $props();

  const MODES_HELP = "Left/right modifiers: Left Ctrl and Right Ctrl are different keys. Custom modifier: hold any key, then press a second key, for example CapsLock & W.";
  const MORE_HELP = "Mouse and Gamepad: recording also takes mouse buttons and gamepad buttons. Mouse buttons count over the recording area only; the left and right button count when Ctrl, Alt, Shift or Win is held. Passthrough (~): the active app also gets the key. Wildcard (*): the hotkey also works while other modifiers are down. Modifiers only: the hotkey is a modifier alone, for example Ctrl. Allow risky keys: lets you save a key that people need alone, such as the left or right mouse button, Space, Enter, Esc, letters or arrows. Mouse buttons 4 and 5, the middle button, F keys and any key with Ctrl, Alt or Win need no option.";

  const MODIFIERS_HELP = "This setting holds modifier keys only: Ctrl, Alt, Shift and Win, one or more. Left/right modifiers: Left Alt and Right Alt are different keys.";

  const request = $derived(model.request);
  // While recording the display shows the keys that are held now, and the hotkey from before only after the recording.
  const shownRaw = $derived(model.recording ? model.liveRaw : model.pendingRaw);
  const keycaps = $derived(model.partialDisplay ? [] : hotkeyKeycaps(shownRaw));
  const modifierChoices = $derived<ModifierName[]>(model.options.sideModifiers ? SIDE_MODIFIERS : GENERIC_MODIFIERS);
  const canRemove = $derived(Boolean(request?.remove && request.hotkey));
  const conflict = $derived(model.conflict);
  let showMore = $state(false);
  /** In custom modifier mode the keyboard chooses the held key first, then the key. */
  let customTarget = $state<"prefix" | "key">("prefix");

  // Focus goes back to the button that opened the window. When that button is gone (its hotkey was removed), the first hotkey button of the same row takes focus.
  let returnTarget: HTMLElement | null = null;
  let returnRow: HTMLElement | null = null;
  $effect.pre(() => {
    const trigger = model.request?.trigger ?? null;
    if (!trigger) return;
    returnTarget = trigger;
    returnRow = trigger.closest<HTMLElement>(".setting-row");
    showMore = untrack(() => model.options.passthrough || model.options.wildcard);
  });

  // A new request starts recording at once, so the user only presses the keys.
  let startedFor: object | null = null;
  $effect(() => {
    const current = model.request;
    if (!current || current === startedFor) return;
    startedFor = current;
    untrack(() => void model.startOnOpen());
  });

  // Mouse buttons are recorded only over the recording area; the left and right buttons only with a modifier held.
  // A recorded press does nothing else: no text selection, no autoscroll, no back navigation of button 4, no context menu, and no click on our page.
  // The rest of that press (button up, click, context menu) comes after the recording ended, so it is stopped on the window for a short time.
  let swallow: { button: number; until: number } | null = null;

  function onAreaMouse(event: MouseEvent): void {
    if (!model.recordMouse(event.button, event)) return;
    event.preventDefault();
    event.stopPropagation();
    swallow = { button: event.button, until: Date.now() + 1500 };
  }

  function swallowRestOfPress(event: MouseEvent): void {
    if (!swallow) return;
    if (Date.now() > swallow.until) { swallow = null; return; }
    const button = event.type === "contextmenu" ? 2 : event.button;
    if (button !== swallow.button) return;
    event.preventDefault();
    event.stopPropagation();
    // The last event of a press: click for the left button, the context menu for the right one, auxclick for the others.
    const last = button === 0 ? "click" : button === 2 ? "contextmenu" : "auxclick";
    if (event.type === last) swallow = null;
  }

  function onAreaWheel(event: WheelEvent): void {
    const name = Math.abs(event.deltaX) > Math.abs(event.deltaY) ? (event.deltaX > 0 ? "WheelRight" : "WheelLeft") : event.deltaY < 0 ? "WheelUp" : "WheelDown";
    if (model.recordMouse(name, event)) event.preventDefault();
  }

  function focusBack(): void {
    if (returnTarget?.isConnected) returnTarget.focus();
    else if (returnRow?.isConnected) returnRow.querySelector<HTMLElement>(".hotkey-assign")?.focus();
  }

  // The first Escape cancels recording; the next one reaches the window and closes it.
  function onKeydown(event: KeyboardEvent): void {
    if (event.key !== "Escape" || !model.request || confirmation.current || !model.takeEscape()) return;
    event.preventDefault();
    event.stopPropagation();
  }

  async function save(): Promise<void> {
    if (await model.apply()) model.close();
  }
</script>

<svelte:window onkeydowncapture={onKeydown} onblur={() => model.onBlur()} onmouseupcapture={swallowRestOfPress} onclickcapture={swallowRestOfPress} onauxclickcapture={swallowRestOfPress} oncontextmenucapture={swallowRestOfPress} />

{#if request}
  <WindowDialog title={request.title} autoHeight initialSize={{ width: 560 }} blocked={Boolean(confirmation.current)} onClose={() => model.close()} onFocusReturn={focusBack}>
    <div class="recorder">
      <div class="recorder-body">
        <!-- svelte-ignore a11y_no_static_element_interactions -->
        <section class="recorder-display" class:recording={model.recording} data-shortcut-recording={model.recording ? "" : undefined} aria-live="polite" onmousedown={onAreaMouse} onwheel={onAreaWheel}>
          <span class="display-keys" aria-label={model.recording ? "Recording: press the keys" : `Hotkey: ${model.readable}`}>
            {#if keycaps.length}
              {#each keycaps as key, idx (idx)}{#if key === "&"}<span class="joiner">&amp;</span>{:else}<Keycap text={key} large pulsing={model.recording} />{/if}{/each}
            {:else}
              <span class="display-text">{model.recording ? (model.partialDisplay || "Press keys") : model.readable}</span>
            {/if}
          </span>
          {#if model.recording}
            <span class="display-hint"><HotkeyHint bindings={[{ key: "Escape" }]} /> cancels{#if model.options.mouse && !model.options.modifiersOnly && !model.keyKind} · mouse buttons and the wheel count here, the left and right button with a modifier{/if}</span>
          {/if}
        </section>

        {#if model.choice && request.action}
          <div class="recorder-field">
            <span class="field-label">Command</span>
            <div class="field-row">
              <Dropdown label="Command" placeholder="Choose a command" value={model.choiceValue} options={model.choice.choices.map(value => ({ value, label: value }))} onChange={value => { model.choiceValue = value; model.error = ""; }} />
              {#if request.action.help}<HelpButton message={request.action.help} />{/if}
            </div>
          </div>
        {/if}

        <SegmentedControl label="Recording mode" value={model.tab} options={[{ value: "auto", label: "Auto Detect", text: "auto" }, { value: "manual", label: "Manual Setup", text: "manual" }]} onChange={tab => model.setTab(tab)} />

        {#if model.tab === "auto"}
          <section class="recorder-auto" aria-label="Auto Detect">
            <Button tone={model.recording ? "danger" : "primary"} filled={!model.recording} disabled={!model.canRecord} onclick={() => model.toggleRecording()}>{model.recording ? "Stop" : model.pendingRaw ? "Record again" : "Record"}</Button>
            {#if !model.canRecord}<span class="help">Recording works only in the app. Use Manual Setup here.</span>{/if}
          </section>
        {:else}
          <section class="recorder-manual" aria-label="Manual Setup">
            {#if model.options.customModifier}
              <!-- "CapsLock & W": the held key first, then the key. One keyboard chooses either of them. -->
              <SegmentedControl label="Key to choose" value={customTarget} options={[{ value: "prefix", label: `Held key: ${model.prefixKey ? humanizeKeyName(model.prefixKey) : "none"}` }, { value: "key", label: `Key: ${model.key ? humanizeKeyName(model.key) : "none"}` }]} onChange={next => { customTarget = next; }} />
              {#if customTarget === "prefix"}
                <KeyPicker label="Held key" value={model.prefixKey} onKey={value => { model.choosePrefixKey(value); customTarget = "key"; }} />
              {:else}
                <KeyPicker label="Key" value={model.key} onKey={value => model.chooseKey(value)} />
              {/if}
            {:else}
              <KeyPicker label="Key" value={model.key} modifiers={model.modifiers} {modifierChoices} keysDisabled={model.options.modifiersOnly} onKey={value => model.chooseKey(value)} onToggleModifier={name => model.toggleModifier(name)} />
            {/if}
          </section>
        {/if}

        {#if model.keyKind}
          <p class="help">One key that is held or pressed alone. A modifier counts with its side, for example Left Shift.</p>
        {:else}
        <div class="recorder-options">
          <CheckButton label="Left/right modifiers" dense checked={model.options.sideModifiers} onChange={value => model.setOption("sideModifiers", value)} />
          {#if !model.modifiersKind}<CheckButton label="Custom modifier" dense checked={model.options.customModifier} onChange={value => model.setOption("customModifier", value)} />{/if}
          <HelpButton message={model.modifiersKind ? MODIFIERS_HELP : MODES_HELP} />
        </div>
        {#if !model.modifiersKind}<div class="recorder-more">
          <div class="recorder-options">
            <Button variant="text" filled={false} aria-expanded={showMore} onclick={() => { showMore = !showMore; }}>{showMore ? "Fewer options" : "More options"}</Button>
            <HelpButton message={MORE_HELP} />
          </div>
          {#if showMore}
            <div class="recorder-options">
              <CheckButton label="Mouse" dense checked={model.options.mouse} onChange={value => model.setOption("mouse", value)} />
              <CheckButton label="Gamepad" dense checked={model.options.gamepad} onChange={value => model.setOption("gamepad", value)} />
              <CheckButton label="Passthrough (~)" dense checked={model.options.passthrough} onChange={value => model.setOption("passthrough", value)} />
              <CheckButton label="Wildcard (*)" dense checked={model.options.wildcard} onChange={value => model.setOption("wildcard", value)} />
              <CheckButton label="Modifiers only" dense checked={model.options.modifiersOnly} onChange={value => model.setOption("modifiersOnly", value)} />
              <CheckButton label="Allow risky keys" dense checked={model.options.allowRisky} onChange={value => model.setOption("allowRisky", value)} />
            </div>
          {/if}
        </div>{/if}
        {/if}
      </div>

      <!-- Reserved status line: messages replace each other here and do not move the content above. -->
      <div class="recorder-status">
        {#if model.error}
          <MessageBar class="status-bar error" role="alert" message={model.error} />
        {:else if conflict}
          <MessageBar class="status-bar conflict" role="status" message={`${model.readable} is used by ${conflict.owner}. Replace removes it there. To keep it there, record a different key or press Cancel.`} />
        {:else}
          <MessageBar class="status-bar" role="status" message={model.status} />
        {/if}
      </div>

      <footer class="recorder-footer">
        {#if canRemove}
          <Button variant="icon" label="Remove hotkey" title="Remove hotkey" onclick={event => request.remove?.(event.currentTarget)}><Icon name="sharedControls.remove" size={16} /></Button>
        {/if}
        <Button variant="icon" label="Reset to the default hotkey" title="Reset to the default hotkey" disabled={!request.defaultHotkey} onclick={() => model.reset()}><Icon name="navigation.reload" size={16} /></Button>
        <span class="spacer"></span>
        <Button onclick={() => model.close()}>Cancel</Button>
        <Button tone={conflict ? "danger" : "primary"} disabled={model.saving} onclick={save}>{conflict ? "Replace" : "Save"}</Button>
      </footer>
    </div>
  </WindowDialog>
{/if}

<style>
  .recorder { display: flex; flex: 1 1 auto; flex-direction: column; min-height: 0; }
  .recorder-body { flex: 1 1 auto; min-height: 0; overflow: auto; display: grid; align-content: start; gap: 14px; padding: 12px 16px 6px; }
  .recorder-display { display: grid; gap: 10px; justify-items: center; padding: 16px 14px 18px; border-radius: var(--karatala-radius-control, 5px); background: var(--karatala-color-surface); }
  .recorder-display.recording { background: color-mix(in srgb, var(--karatala-color-accent) 16%, var(--karatala-color-surface)); }
  .display-keys { display: inline-flex; flex-wrap: wrap; justify-content: center; align-items: center; gap: 6px; min-height: 26px; }
  .display-text { font-size: 15px; font-weight: var(--ui-weight-strong); }
  .recording .display-text { color: var(--karatala-color-accent); }
  .display-hint { display: inline-flex; align-items: center; gap: 6px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .joiner { color: var(--karatala-color-muted); }
  .recorder-field { display: grid; align-content: start; gap: 6px; min-width: 0; }
  .field-row { display: flex; align-items: center; gap: 6px; }
  .field-row > :global(.ui-dropdown) { flex: 1; min-width: 0; }
  .field-label { font-weight: var(--ui-weight-strong); }
  .recorder-auto { display: grid; justify-items: center; gap: 6px; }
  .help { margin: 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .recorder-manual { display: grid; gap: 8px; min-width: 0; }
  .recorder-options { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .recorder-more { display: grid; gap: 6px; }
  .recorder-status { display: flex; align-items: center; min-height: 48px; padding: 0 16px; }
  .recorder-status :global(.status-bar) { flex: 1; color: var(--karatala-color-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .recorder-status :global(.status-bar.error), .recorder-status :global(.status-bar.conflict) { padding: 6px 10px; border-radius: var(--karatala-radius-control, 5px); font-size: inherit; }
  .recorder-status :global(.status-bar.error) { color: var(--delete); background: color-mix(in srgb, var(--delete) 12%, transparent); }
  .recorder-status :global(.status-bar.conflict) { color: var(--theme-status-changed); background: color-mix(in srgb, var(--theme-status-changed) 12%, transparent); }
  .recorder-footer { display: flex; align-items: center; gap: 6px; padding: 6px 16px 12px; }
  .spacer { flex: 1; }
</style>
