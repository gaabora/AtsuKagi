<script lang="ts">
  // The profile of one input: reads its reports, finds the bit of a button from four samples, and keeps the named fields and axis rules. The actions stay off while it is open.
  import { onMount, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { isOk, type HostResult } from "../host/HostBridge";
  import { confirmation } from "../overlays/confirm.svelte";
  import { ICONS } from "./icons";
  import { axisSources, bitPlace, emptyProfile, fieldAt, newAxis, newField, ruleWords, type ButtonCandidate, type DeviceProfile, type ProfileAxis, type ProfileField } from "./profile";
  import RuleEditor from "./RuleEditor.svelte";
  import type { DeviceStore } from "./store.svelte";
  import type { DeviceGroup } from "./types";

  let { store, group }: { store: DeviceStore; group: DeviceGroup } = $props();
  const SAMPLES = ["released", "pressed", "released", "pressed"];
  let path = $state(untrack(() => group.inputs[0]!.path));
  let draft = $state<DeviceProfile>(emptyProfile());
  let saved = $state("");
  let taken = $state([false, false, false, false]);
  let candidates = $state<ButtonCandidate[]>([]);
  let canAdd = $state(false);
  let message = $state("");
  let isProblem = $state(false);
  /** The open rule. place is its place in its list, or -1 for a new one. */
  let editing = $state<{ kind: "field" | "axis"; rule: ProfileField | ProfileAxis; place: number } | null>(null);
  const live = $derived(store.state?.profile);
  const isDirty = $derived(saved !== "" && JSON.stringify(draft) !== saved);
  const sources = $derived(axisSources(draft, live, editing && "source" in editing.rule ? editing.rule.source : ""));

  function say(text: string, problem = false): void { [message, isProblem] = [text, problem]; }

  function clearSamples(): void { [taken, candidates, canAdd] = [[false, false, false, false], [], false]; }

  /** Opens the input in the core. A draft that is open already stays: Stop all ends the reading, not the work of the user. */
  async function open(next: string, keepDraft = false): Promise<boolean> {
    const reply = await store.call("OpenProfile", next);
    if (!isOk(reply)) { say(reply.error || "The profile could not be opened.", true); return false; }
    path = next;
    clearSamples();
    if (!keepDraft) { draft = reply.profile as DeviceProfile; saved = JSON.stringify(draft); editing = null; }
    return true;
  }

  async function choose(next: string): Promise<void> { if (next !== path && await store.canLeave() && await open(next)) say(""); }

  async function read(): Promise<void> {
    if (!live && !await open(path, saved !== "")) return;
    const reply = await store.call("ReadPreview");
    say(isOk(reply) ? "Reading. Move one control at a time." : reply.error || "This input cannot be read.", !isOk(reply));
  }

  async function sample(place: number): Promise<void> {
    const reply = await store.call("TakeSample", place);
    if (!isOk(reply)) { say(reply.error || "No sample.", true); return; }
    taken = reply.taken as boolean[];
    candidates = (reply.candidates ?? []) as ButtonCandidate[];
    canAdd = !!reply.canAdd;
    if (taken.every(Boolean)) say(candidates.length ? "Found. Click a place to make a button of it." : "No bit follows the button. Take the samples again.", !candidates.length);
  }

  function useCandidate(candidate: ButtonCandidate): void {
    const field = fieldAt(draft, candidate);
    if (field) { say(`${field.label} reads this bit already.`, true); return; }
    editing = { kind: "field", rule: newField(draft, live?.reportId ?? 0, candidate), place: -1 };
    if (canAdd) void apply(editing.rule);
  }

  async function apply(rule: ProfileField | ProfileAxis): Promise<HostResult> {
    const { kind, place } = editing!, next = $state.snapshot(draft) as DeviceProfile, list = (kind === "field" ? next.fields : next.axes) as (ProfileField | ProfileAxis)[];
    if (place < 0) list.push($state.snapshot(rule));
    else list[place] = $state.snapshot(rule);
    const reply = await store.call("CheckProfile", next);
    if (isOk(reply)) { draft = next; editing = null; clearSamples(); say("Not saved yet."); }
    return reply;
  }

  function remove(kind: "field" | "axis", place: number): void {
    editing = null;
    if (kind === "field") draft.fields.splice(place, 1);
    else draft.axes.splice(place, 1);
  }

  async function save(): Promise<boolean> {
    const reply = await store.call("SaveProfile", $state.snapshot(draft));
    if (!isOk(reply)) { say(reply.error || "The profile was not saved.", true); return false; }
    saved = JSON.stringify(draft);
    editing = null;
    clearSamples();
    say("Saved. Click Start to use it.");
    return true;
  }

  const ask = async () => await confirmation.chooseLeave({ label: "Save the profile?", message: "The profile has changes that are not saved.", trigger: document.querySelector<HTMLElement>("[data-save-profile]"), save }) !== "cancel";
  onMount(() => { void open(path); });
  $effect(() => {
    const active = isDirty;
    untrack(() => store.setLeaveGuard(active ? ask : null));
    return () => store.setLeaveGuard(null);
  });
</script>

{#snippet ruleEditor(rule: ProfileField | ProfileAxis)}<RuleEditor {rule} {sources} onApply={apply} onCancel={() => { editing = null; }} />{/snippet}

{#snippet ruleRow(kind: "field" | "axis", rule: ProfileField | ProfileAxis, place: number)}
  {@const isOpen = editing?.kind === kind && editing.place === place}
  <div class="shortcut-item" class:is-editing={isOpen} data-rule={rule.id}>
    <div class="shortcut-row">
      <span class="shortcut-label"><span>{rule.label}</span><small>{ruleWords(rule)}</small></span>
      <span class="shortcut-controls">
        <Button variant="icon" filled={false} path={ICONS.edit} label={`Change ${rule.label}`} onclick={() => { editing = { kind, rule: { ...rule }, place }; }} />
        <Button variant="icon" filled={false} tone="danger" path={ICONS.remove} label={`Remove ${rule.label}`} onclick={() => remove(kind, place)} />
      </span>
    </div>
    {#if isOpen && editing}{@render ruleEditor(editing.rule)}{/if}
  </div>
{/snippet}

<section aria-label="Profile">
  {#if group.inputs.length > 1}<SegmentedControl label="Input" value={path} options={group.inputs.map(input => ({ value: input.path, label: `${input.role} (#${input.number})`, text: input.role }))} onChange={next => void choose(next)} />{/if}
  <div class="reader">
    <Button variant="icon" tone="primary" path={ICONS.start} label="Read the reports of this input" data-read="" onclick={() => void read()} />
    <output aria-label="Last report">{live?.preview || "No report yet"}</output>
  </div>
  {#if live?.isMismatch}<p class="problem">The format of the device changed, so the saved profile does not fit. Check it and save it again.</p>{/if}
  {#if live?.canEditFields}
    <div class="samples" role="group" aria-label="Find a button by four samples">
      <span class="hint">Find a button: take a sample in each state.</span>
      {#each SAMPLES as name, place (place)}<Button active={taken[place]} data-sample={place} onclick={() => void sample(place)}>{place + 1}. {name}</Button>{/each}
      {#each candidates as candidate (`${candidate.reportId}.${candidate.offset}`)}<Button tone="primary" path={ICONS.add} text={bitPlace(candidate.offset)} label={`Make a button of ${bitPlace(candidate.offset)}`} data-candidate="" onclick={() => useCandidate(candidate)} />{/each}
    </div>
  {/if}
  {#if message}<p class={isProblem ? "problem" : "hint"} role={isProblem ? "alert" : "status"}>{message}</p>{/if}

  <div class="rules">
    {#each draft.fields as rule, place (rule.id)}{@render ruleRow("field", rule, place)}{/each}
    {#each draft.axes as rule, place (rule.id)}{@render ruleRow("axis", rule, place)}{/each}
    {#if editing && editing.place < 0}<div class="shortcut-item is-editing">{@render ruleEditor(editing.rule)}</div>{/if}
  </div>
  <div class="tools">
    <Button path={ICONS.add} text="field" label="Add a field" title={live?.canEditFields ? "Add a field: some bits of the report" : "Read a HID input first. Keyboards, mice and the K20 describe their controls themselves."} disabled={!live?.canEditFields} data-add-field="" onclick={() => { editing = { kind: "field", rule: newField(draft, live?.reportId ?? 0), place: -1 }; }} />
    <Button path={ICONS.add} text="axis" label="Add an axis rule" title={sources.length ? "Add an axis rule: a position that makes steps or presses" : "Read the input and move its axis first"} disabled={!sources.length} data-add-axis="" onclick={() => { editing = { kind: "axis", rule: newAxis(draft, sources[0]!.value), place: -1 }; }} />
    <span class="space"></span>
    <Button disabled={!isDirty} onclick={() => { draft = JSON.parse(saved); editing = null; say(""); }}>Cancel</Button>
    <Button tone="primary" disabled={!isDirty || !!editing} data-save-profile="" onclick={() => void save()}>Save</Button>
  </div>
</section>

<style>
  .reader { display: flex; align-items: center; gap: 10px; margin: 12px 0 8px; }
  output { flex: 1; min-width: 0; padding: 6px 8px; overflow-wrap: anywhere; border-radius: var(--karatala-radius-field, 4px); background: var(--karatala-color-field); font-family: var(--ui-font-mono, Consolas, monospace); }
  .samples { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; margin: 8px 0; }
  .hint { margin: 6px 0; color: var(--karatala-color-muted); }
  .samples .hint { flex: 1 0 100%; margin: 0; }
  .problem { margin: 6px 0; color: var(--delete); }
  .rules { margin: 10px 0; }
  .tools { display: flex; flex-wrap: wrap; gap: 6px; }
  .space { flex: 1; }
</style>
