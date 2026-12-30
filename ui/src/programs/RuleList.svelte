<script lang="ts">
  // The rules in their order. One rule is open at a time, and while the user types, the page shows its problem or the programs that would change. The rules and their check are in native/core/src/programs.rs.
  import { tick } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import HelpButton from "@karatala/ui/UiHelpButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import TextInput from "@karatala/ui/UiTextInput.svelte";
  import { confirmation } from "../overlays/confirm.svelte";
  import DraftGuard from "../overlays/DraftGuard.svelte";
  import { isOk } from "../host/HostBridge";
  import type { ProgramsModel } from "./programs.svelte";
  import { folderOf, joinRule, READY_RULES, splitRule } from "./table";

  let { model }: { model: ProgramsModel } = $props();
  const PLUS = "M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6z";
  const PENCIL = "M3 17.25V21h3.75L17.81 9.94l-3.75-3.75zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75z";
  const CROSS = "M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z";
  const UP = "M7.41 15.41 12 10.83l4.59 4.58L18 14l-6-6-6 6z";
  const DOWN = "M7.41 8.59 12 13.17l4.59-4.58L18 10l-6 6-6-6z";
  /** More rows than this are only counted. */
  const MOST_ROWS = 100;
  const HELP = [
    { title: "Order", text: "The last rule that fits decides. Your mark in the table is stronger than all rules." },
    { title: "Patterns", text: "name:text, exe:file.exe, path:\\Tools\\, description:text, icon:none. A text is a part of the value. With * or ? it must fit the whole value, for example exe:unins*.exe." },
    { title: "Regular expression", text: "Put ~ before the colon: name~:^unins\\d+$" },
    { title: "Two conditions", text: "Join them with a space and +: name:help +path:\\Tools\\" },
  ];

  /** place: the rule that the draft replaces, null for a new one at the end. */
  interface Draft { place: number | null; shows: boolean; pattern: string; original: string }
  let draft = $state<Draft | null>(null);
  let problem = $state("");
  let changes = $state.raw<number[] | null>(null);
  let busy = $state(false);
  let root = $state<HTMLElement>();

  const rules = $derived(model.state?.rules ?? []);
  const locked = $derived(busy || !model.state || !!model.state.problem);
  const text = $derived(draft ? joinRule(draft.shows, draft.pattern) : "");
  const dirty = $derived(!!draft && !!draft.pattern.trim() && text !== draft.original);

  $effect(() => {
    // The preview follows the text, and also a change of the list and the marks.
    const rule = text, replaces = draft?.place ?? null, isEmpty = !draft?.pattern.trim();
    void model.state;
    if (isEmpty) { problem = ""; changes = null; return; }
    let isOld = false;
    const timer = setTimeout(async () => {
      const reply = await model.host.preview(rule, replaces).catch((error: Error) => ({ ok: false, error: error.message, places: undefined }));
      if (isOld) return;
      problem = isOk(reply) ? "" : reply.error || "The rule could not be checked.";
      changes = isOk(reply) ? reply.places ?? [] : null;
    }, 150);
    return () => { isOld = true; clearTimeout(timer); };
  });

  async function open(place: number | null, rule = ""): Promise<void> {
    if (!(await leave())) return;
    draft = { place, ...splitRule(rule), original: place === null ? "" : rule };
    await tick();
    root?.querySelector<HTMLElement>(".rule-pattern input")?.focus();
  }

  function close(focus: boolean): void {
    const place = draft?.place;
    draft = null;
    if (focus) void tick().then(() => root?.querySelector<HTMLElement>(place == null ? ".rule-add" : `[data-rule="${place}"] .rule-edit`)?.focus());
  }

  async function save(): Promise<boolean> {
    if (!draft?.pattern.trim() || busy) return false;
    busy = true;
    const next = [...rules];
    if (draft.place === null) next.push(text); else next[draft.place] = text;
    const result = await model.saveRules(next);
    busy = false;
    if (!result.ok) problem = result.error || "The rule was not saved.";
    return result.ok;
  }

  async function saveAndClose(): Promise<void> { if (await save()) close(true); }

  /** Asks before a changed rule is lost. Returns true when the editor is closed. */
  async function leave(focus = false): Promise<boolean> {
    if (busy) return false;
    if (dirty) {
      const trigger = root?.querySelector<HTMLElement>(".rule-editor") ?? null;
      if (await confirmation.chooseLeave({ label: "Save changes?", message: "The rule is not saved.", trigger, save }) === "cancel") return false;
    }
    close(focus);
    return true;
  }

  async function move(place: number, step: number): Promise<void> {
    if (!(await leave())) return;
    const next = [...rules];
    [next[place], next[place + step]] = [next[place + step]!, next[place]!];
    busy = true;
    model.error = (await model.saveRules(next)).error ?? "";
    busy = false;
    await tick();
    // The focus goes with the rule. At the end of the list the other arrow takes it.
    const row = root?.querySelector(`[data-rule="${place + step}"]`);
    (row?.querySelector<HTMLElement>(step < 0 ? ".rule-up:not(:disabled)" : ".rule-down:not(:disabled)") ?? row?.querySelector<HTMLElement>(".rule-edit"))?.focus();
  }

  async function remove(place: number, trigger: HTMLElement): Promise<void> {
    if (!(await leave())) return;
    confirmation.ask({ label: "Remove rule?", message: `Remove the rule "${rules[place]}"?`, confirmLabel: "Remove rule", trigger, run: () => model.saveRules(rules.filter((_, idx) => idx !== place)) });
  }
</script>

{#if draft}<DraftGuard {dirty} {busy} {leave} inside={target => !!root?.contains(target)} />{/if}

{#snippet editor(current: Draft)}
  <div class="rule-editor" role="group" aria-label={current.place === null ? "New rule" : `Rule ${current.place + 1}`}>
    <div class="rule-line">
      <SegmentedControl label="What the rule does" value={current.shows ? "show" : "hide"} disabled={busy} options={[{ value: "hide", label: "hide" }, { value: "show", label: "show" }]} onChange={next => { current.shows = next === "show"; }} />
      <span class="rule-pattern"><TextInput bind:value={current.pattern} disabled={busy} spellcheck="false" autocomplete="off" placeholder="name:help" aria-label="Pattern" aria-invalid={problem ? "true" : undefined} onkeydown={event => { if (event.key === "Enter") { event.preventDefault(); void saveAndClose(); } }} /></span>
      <HelpButton label="How to write a rule" sections={HELP} />
      <Button text="Cancel" disabled={busy} onclick={() => close(true)} />
      <Button text="Save" tone="primary" disabled={busy || !!problem || !current.pattern.trim()} onclick={saveAndClose} />
    </div>
    <div class="rule-result" role="status">
      {#if problem}<span class="programs-error">{problem}</span>
      {:else if changes}{changes.length ? `${changes.length} ${changes.length === 1 ? "program changes" : "programs change"}` : "No program changes"}{/if}
    </div>
    {#if changes?.length && !problem}
      <ul class="rule-rows">
        {#each changes.slice(0, MOST_ROWS) as place (place)}
          {@const row = model.rows[place]}
          {#if row}<li><span>{model.state?.decisions[place]?.[0] ? "hide" : "show"}</span><span>{row.name}</span><small title={row.file}>{folderOf(row)}</small></li>{/if}
        {/each}
        {#if changes.length > MOST_ROWS}<li class="rule-more">and {changes.length - MOST_ROWS} more</li>{/if}
      </ul>
    {/if}
  </div>
{/snippet}

<section class="settings-group program-rules" bind:this={root}>
  <h2>Rules</h2>
  <div class="rules-top">
    <span class="rules-ready">
      {#each READY_RULES as ready (ready.rule)}<Button text={`hide ${ready.label}`} title={ready.title} disabled={locked || rules.includes(ready.rule)} onclick={() => void open(null, ready.rule)} />{/each}
    </span>
    <Button class="rule-add" text="Add rule" path={PLUS} disabled={locked} onclick={() => void open(null)} />
  </div>
  {#each rules as rule, idx (idx)}
    <div class="setting-row rule-row" data-rule={idx}>
      {#if draft?.place === idx}{@render editor(draft)}
      {:else}
        <span class="rule-text" title={rule}>{rule}</span>
        <span class="rule-controls">
          <Button variant="icon" filled={false} class="rule-up" path={UP} label={`Move up: ${rule}`} disabled={locked || idx === 0} onclick={() => void move(idx, -1)} />
          <Button variant="icon" filled={false} class="rule-down" path={DOWN} label={`Move down: ${rule}`} disabled={locked || idx === rules.length - 1} onclick={() => void move(idx, 1)} />
          <Button variant="icon" filled={false} class="rule-edit" path={PENCIL} label={`Edit: ${rule}`} disabled={locked} onclick={() => void open(idx, rule)} />
          <Button variant="icon" filled={false} tone="danger" path={CROSS} label={`Remove: ${rule}`} disabled={locked} onclick={event => void remove(idx, event.currentTarget)} />
        </span>
      {/if}
    </div>
  {/each}
  {#if draft && draft.place === null}<div class="setting-row rule-row">{@render editor(draft)}</div>{/if}
</section>

<style>
  .rules-top { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 16px; padding: 2px 0 8px; }
  .rules-ready, .rule-controls { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 4px; }
  .rule-row { display: flex; align-items: center; justify-content: space-between; gap: 12px; min-height: 32px; padding-block: 3px; }
  .rule-text { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .rule-controls { flex: none; flex-wrap: nowrap; }
  .rule-editor { flex: 1; min-width: 0; padding-block: 4px; }
  .rule-line { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .rule-pattern { flex: 1 1 200px; min-width: 0; }
  .rule-result { min-height: 20px; padding-top: 4px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .rule-rows { max-height: 152px; margin: 0; padding: 0; overflow: auto; list-style: none; font-size: var(--ui-font-small); }
  .rule-rows li { display: grid; grid-template-columns: 34px minmax(0, 1fr) minmax(0, 1.4fr); gap: 8px; padding: 1px 0; }
  .rule-rows li > * { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .rule-rows :is(small, li > :first-child), .rule-rows .rule-more { color: var(--karatala-color-muted); font-size: inherit; }
  .rule-rows .rule-more { display: block; }
</style>
