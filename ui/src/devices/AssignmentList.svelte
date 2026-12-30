<script lang="ts">
  // The buttons of the device with their actions, and the editor of one of them: press a button, choose an action, save.
  import { untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import ActionEditor from "../actions/ActionEditor.svelte";
  import { actionWords, readAction } from "../actions/actionForm";
  import { isOk } from "../host/HostBridge";
  import { confirmation } from "../overlays/confirm.svelte";
  import { ICONS } from "./icons";
  import { canBeOwn, gestureOf } from "./profile";
  import type { DeviceStore } from "./store.svelte";
  import type { Assignment, Gesture } from "./types";

  const GESTURES = [{ value: "press", label: "press" }, { value: "hold", label: "hold" }, { value: "double", label: "double press" }] as const;
  const GESTURE_NOTES: Record<Gesture, string> = { press: "", hold: "Runs after the button is down for half a second. A short press then acts when you release the button.", double: "Runs at the second press. A single press then acts a short moment later." };

  let { store }: { store: DeviceStore } = $props();
  const open = $derived(store.state?.assignment);
  const list = $derived(store.state?.assignments ?? []);
  let action = $state("");
  /** The action when the editor opened. */
  let startAction = $state("");
  /** The row under which the editor is open. Empty for a new assignment. */
  let row = $state("");
  let canSave = $state(false);
  let error = $state("");
  const rowOf = (entry: { path: string; key: string }) => `${entry.path}|${entry.key}`;
  const openRow = $derived(open && row === rowOf(open) && list.some(entry => rowOf(entry) === row) ? row : "");
  const replaced = $derived(open?.key && !openRow ? list.find(entry => rowOf(entry) === rowOf(open)) : undefined);
  /** The programs do not get the button itself. */
  const isOwn = $derived(!!open && !!store.group?.areKeysHeld && canBeOwn(open.key));
  /** Only a new assignment has the choice: the row of a saved one belongs to its gesture. */
  const gesture = $derived(open && !openRow ? gestureOf(open.key) : undefined);
  const isDirty = $derived(!!open && action !== startAction);

  async function edit(entry?: Assignment, next = entry?.action ?? ""): Promise<void> {
    if (!await store.canLeave()) return;
    startAction = entry?.action ?? "";
    row = entry ? rowOf(entry) : "";
    [action, canSave, error] = [next, !!next, ""];
    await store.call("EditAssignment", entry?.path ?? "", entry?.key ?? "");
  }

  async function save(): Promise<boolean> {
    if (!canSave || !open?.key) { error = open?.key ? "Choose an action and fill in its values." : "Press a button of the device first."; return false; }
    const reply = await store.call("SaveAssignment", action);
    error = isOk(reply) ? "" : reply.error || "The assignment was not saved.";
    return isOk(reply);
  }

  async function cancel(): Promise<void> { if (await store.canLeave()) await store.call("StopEditing"); }

  function remove(entry: Assignment, trigger: HTMLElement): void {
    confirmation.ask({ label: "Remove this assignment?", message: `${entry.label} will run nothing.`, confirmLabel: "Remove", trigger, run: async () => { const reply = await store.call("RemoveAssignment", entry.path, entry.key); return { ok: isOk(reply), error: reply.error }; } });
  }

  const ask = async () => await confirmation.chooseLeave({ label: "Save the assignment?", message: "The action is not saved.", trigger: document.querySelector<HTMLElement>("[data-save]"), save }) !== "cancel";
  $effect(() => {
    const active = isDirty;
    untrack(() => store.setLeaveGuard(active ? ask : null));
    return () => store.setLeaveGuard(null);
  });

  function words(entry: Assignment): string {
    const read = readAction(entry.action, store.lookup);
    if (!read) return entry.action;
    const values = actionWords(entry.action, store.lookup);
    return `${read.action.label || read.action.action}${values ? `: ${values}` : ""}`;
  }
</script>

{#snippet editor()}
  <div class="shortcut-editor" data-assignment-editor="">
    <div class="learned">
      {#if open?.key}<Keycap large text={open.label} />{:else}<Keycap large tone="gray" pulsing text="?" /><span role="status">{open?.note || "Press a button of the device or turn its wheel. For a combination, hold one button and use another."}</span>{/if}
      {#if open?.key}<Button variant="text" filled={false} title="Learn another button for this action" onclick={() => void store.call("EditAssignment", "", "")}>other button</Button>{/if}
    </div>
    {#if gesture}
      <div class="gesture"><SegmentedControl label="How you press the button" value={gesture} options={GESTURES} onChange={(next: Gesture) => void store.call("SetGesture", next)} /></div>
      {#if GESTURE_NOTES[gesture]}<p class="note">{GESTURE_NOTES[gesture]}</p>{/if}
    {/if}
    {#if replaced}<p class="note">This button already has an action: {words(replaced)}. Save replaces it.</p>{/if}
    <ActionEditor text={action} catalog={store.catalog} onChange={(text, missing) => { action = text; canSave = !missing.length && !!text; error = ""; }} onCheck={text => store.checkAction(text)} />
    {#if !isOwn && /^\s*RemapKeyTo\b/.test(action)}<p class="note">Windows still gets the own keys of this device too. Haribol cannot block them.</p>{/if}
    {#if error}<p class="problem" role="alert">{error}</p>{/if}
    <div class="shortcut-editor-footer">
      <Button data-cancel="" onclick={() => void cancel()}>Cancel</Button>
      <Button tone="primary" disabled={!canSave || !open?.key} data-save="" onclick={() => void save()}>Save</Button>
    </div>
  </div>
{/snippet}

<section aria-label="Buttons and their actions">
  {#if !list.length && !open}<p class="hint">{store.isGroupRunning ? "No button has an action yet." : "No button has an action yet. Click Start, then + button."}</p>{/if}
  {#each list as entry (rowOf(entry))}
    {@const isOpen = openRow === rowOf(entry)}
    <div class="shortcut-item" class:is-editing={isOpen} data-assignment={entry.key}>
      <div class="shortcut-row">
        <span class="shortcut-label"><span title={entry.key}>{entry.label}</span><small title={entry.action}>{words(entry)}</small></span>
        <span class="shortcut-controls">
          <Button variant="icon" filled={false} path={ICONS.edit} label={store.isGroupRunning ? `Change ${entry.label}` : "Click Start to change it"} disabled={!store.isGroupRunning} data-edit="" onclick={() => void edit(entry)} />
          <Button variant="icon" filled={false} tone="danger" path={ICONS.remove} label={store.isGroupRunning ? `Remove ${entry.label}` : "Click Start to remove it"} disabled={!store.isGroupRunning} data-remove="" onclick={event => remove(entry, event.currentTarget)} />
        </span>
      </div>
      {#if entry.problem && !isOpen}
        <p class="row-problem">{entry.problem}
          {#if entry.similar}<Button variant="text" disabled={!store.isGroupRunning} title={store.isGroupRunning ? "Opens the editor with this action. Save keeps it." : "Click Start first"} data-similar="" onclick={() => void edit(entry, `${entry.similar}()`)}>use {entry.similar}</Button>{/if}
        </p>
      {/if}
      {#if isOpen}{@render editor()}{/if}
    </div>
  {/each}
  {#if open && !openRow}<div class="shortcut-item is-editing">{@render editor()}</div>{/if}
  {#if !open}<div class="add"><Button path={ICONS.add} text="button" label="Give a button an action" title={store.isGroupRunning ? "Give a button an action" : "Click Start first"} disabled={!store.isGroupRunning} data-add="" onclick={() => void edit()} /></div>{/if}
  {#if store.isGroupRunning && !open}<p class="hint" role="status">Last input: {store.state?.lastInput || "none"}</p>{/if}
</section>

<style>
  .hint { margin: 8px; color: var(--karatala-color-muted); }
  .note { margin: 2px 8px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .problem { margin: 4px 8px; color: var(--delete); }
  .learned { display: flex; align-items: center; gap: 10px; min-height: 38px; padding: 6px 8px; }
  .gesture { padding: 0 8px 6px; }
  .row-problem { display: flex; flex-wrap: wrap; align-items: center; gap: 4px 8px; margin: 0; padding: 0 8px 4px; color: var(--delete); font-size: var(--ui-font-small); }
  .add { margin: 10px 0 0; }
</style>
