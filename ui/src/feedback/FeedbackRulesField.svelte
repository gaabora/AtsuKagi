<script lang="ts">
  // The field "feedback-rules": a list of rules, each with a test button. The pencil opens the values of a rule under it. Each change is saved at once, as in the other fields.
  import { tick } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import type { CatalogAction } from "../actions/actionForm";
  import SettingsField from "../fields/SettingsField.svelte";
  import type { FieldDescriptor, FieldValue } from "../settings/types";
  import { createFeedbackHost } from "./host";
  import { givesWords, isCovered, NEW_RULE, OWN_SOUNDS, readRules, soundLabel, whenWords, writeRule, writeRules, type FeedbackRule } from "./rules";

  let { field, error, catalog, onSave }: {
    field: FieldDescriptor;
    error?: string;
    catalog: readonly CatalogAction[];
    onSave(value: FieldValue): Promise<boolean>;
  } = $props();
  const PENCIL = "M3 17.25V21h3.75L17.81 9.94l-3.75-3.75zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75z";
  /** The entry of the sound list that opens the file dialog. */
  const FILE = "file:";
  const SUSPEND = "ToggleAppSuspend";
  const host = createFeedbackHost();

  let node = $state<HTMLElement | null>(null);
  let opened = $state<number | null>(null);
  let problem = $state("");

  type Options = { value: string; label: string }[];
  const rules = $derived(readRules(field.value, field.default));
  // The switch of all hotkeys is an action of the app itself, so no page has it.
  const actions: Options = $derived([{ value: "", label: "any action" }, { value: SUSPEND, label: "Turn hotkeys off or on" }, ...catalog.filter(item => item.key !== SUSPEND).map(item => ({ value: item.key, label: `${item.group}: ${item.label}` }))]);
  const labelOf = (name: string) => name === SUSPEND ? "Turn hotkeys off or on" : catalog.find(item => item.key.toLowerCase() === name.toLowerCase())?.label ?? name;
  /** A saved value that is not in the list stays in it, so the row shows what is saved. */
  const withSaved = (options: Options, value: string, label = value): Options => options.some(option => option.value === value) ? options : [...options, { value, label }];

  /** The values of a rule as fields. The own text has a field only while the rule shows a text. */
  function fieldsOf(rule: FeedbackRule): FieldDescriptor[] {
    const isAction = rule.when === "action";
    const layouts = [{ value: "", label: "any layout" }, ...(field.options ?? []).map(option => ({ value: `${option.value}`, label: option.label || `${option.value}` }))];
    const sounds = [{ value: "", label: "none" }, ...OWN_SOUNDS.map(sound => ({ value: sound, label: sound }))];
    const row = (key: keyof FeedbackRule, label: string, control: string, options?: Options, description = ""): FieldDescriptor => ({ key, label, description, type: "string", control, value: rule[key], options });
    return [
      row("when", "For", "segmented", [{ value: "action", label: "an action" }, { value: "layout", label: "a new layout" }]),
      isAction ? row("name", "Action", "select", withSaved(actions, rule.name)) : row("name", "Layout", "select", withSaved(layouts, rule.name)),
      ...(isAction ? [row("result", "Result", "segmented", ["done", "failed", "on", "off"].map(value => ({ value, label: value })), "on and off are for actions that switch something. done works for them too")] : []),
      row("sound", "Sound", "select", [...withSaved(sounds, rule.sound, soundLabel(rule.sound)), { value: FILE, label: "WAV file…" }]),
      row("show", "Text", "segmented", [{ value: "none", label: "none" }, { value: "tip", label: "at the mouse" }, { value: "card", label: "in the corner" }]),
      ...(rule.show === "none" ? [] : [row("text", "Own text", "text", undefined, isAction ? "{name} is the action, {reason} is why it failed. Empty: a text that fits" : "{name} is the layout. Empty: its name")]),
      row("speak", "Voice says", "text", undefined, isAction ? "Needs Text-to-Speech. {name} and {reason} work here too" : "Needs Text-to-Speech. {name} is the layout"),
    ];
  }

  function save(next: FeedbackRule[]): Promise<boolean> {
    problem = "";
    return onSave(writeRules(next));
  }

  async function change(idx: number, key: string, value: FieldValue): Promise<boolean> {
    const rule = rules[idx]!;
    let next = `${value}`;
    if (key === "sound" && next === FILE) {
      try { next = await host.chooseWav(/\.wav$/i.test(rule.sound) ? rule.sound : ""); } catch (reason) { problem = (reason as Error).message; return false; }
      if (!next) return false;
    }
    // An action and a layout have different names.
    return save(rules.map((other, otherIdx) => otherIdx === idx ? { ...other, [key]: next, ...(key === "when" ? { name: "" } : {}) } : other));
  }

  async function add(): Promise<void> {
    const idx = rules.length;
    if (!(await save([...rules, { ...NEW_RULE }]))) return;
    opened = idx;
    await tick();
    const row = node?.querySelector<HTMLElement>(`[data-rule="${idx}"]`);
    row?.scrollIntoView({ block: "nearest" });
    row?.querySelector<HTMLElement>(".rule-fields button")?.focus({ preventScroll: true });
  }

  async function remove(idx: number): Promise<void> {
    if (!(await save(rules.filter((_, otherIdx) => otherIdx !== idx)))) return;
    if (opened !== null) opened = opened === idx ? null : opened > idx ? opened - 1 : opened;
    await tick();
    const near = node?.querySelector<HTMLElement>(`[data-rule="${Math.min(idx, rules.length - 1)}"] .rule-edit`);
    (near ?? node?.querySelector<HTMLElement>(".rule-add"))?.focus();
  }

  async function test(rule: FeedbackRule): Promise<void> {
    try { problem = await host.test(writeRule(rule)); } catch (reason) { problem = (reason as Error).message; }
  }
</script>

<div bind:this={node} class="feedback-rules" data-field-key={field.key}>
  {#if rules.length}
    <ul aria-label={field.label || field.key}>
      {#each rules as rule, idx (idx)}
        {@const when = whenWords(rule, labelOf)}
        <li data-rule={idx} class:striped={idx % 2 === 0}>
          <div class="rule-line">
            <span class="rule-when" title={when}>{when}</span>
            <span class="rule-gives" title={givesWords(rule)}>{givesWords(rule)}</span>
            <Button class="rule-test" title={`Test: ${when}`} aria-label={`Test: ${when}`} onclick={() => test(rule)}>Test</Button>
            <Button variant="icon" filled={false} path={PENCIL} class="rule-edit" label={`Change: ${when}`} aria-expanded={opened === idx} onclick={() => { opened = opened === idx ? null : idx; }} />
            <Button variant="icon" filled={false} tone="danger" class="rule-remove" label={`Remove: ${when}`} onclick={() => remove(idx)}>×</Button>
          </div>
          {#if isCovered(rules, idx)}<small class="rule-note">A rule above is for the same result, so this one never works.</small>{/if}
          {#if opened === idx}
            <div class="rule-fields" role="group" aria-label={when}>
              {#each fieldsOf(rule) as entry (entry.key)}<SettingsField field={entry} onSave={value => change(idx, entry.key, value)} />{/each}
            </div>
          {/if}
        </li>
      {/each}
    </ul>
  {:else}
    <small class="rule-note">No rules, so an action gives no feedback.</small>
  {/if}
  <div><Button class="rule-add" onclick={add}>Add a rule</Button></div>
  {#if problem || error}<p class="setting-error" role="alert">{problem || error}</p>{/if}
</div>

<style>
  .feedback-rules { display: grid; gap: 6px; min-width: 0; padding: 5px var(--card-pad, 8px); }
  .rule-note { color: var(--karatala-color-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .setting-error { margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  ul { display: grid; min-width: 0; margin: 0 -8px; padding: 0; list-style: none; }
  li { min-width: 0; padding: 4px 8px; border-radius: var(--karatala-radius-control, 5px); }
  li.striped { background: color-mix(in srgb, var(--karatala-color-text) 4%, transparent); }
  .rule-line { display: grid; grid-template-columns: minmax(0, 3fr) minmax(0, 2fr) auto auto auto; align-items: center; gap: 8px; min-height: 28px; }
  .rule-when, .rule-gives { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .rule-gives { color: var(--karatala-color-muted); }
  .rule-fields { --card-pad: 8px; margin: 4px 0; padding: 0 var(--card-pad); border-left: 2px solid color-mix(in srgb, var(--theme-status-left) 60%, transparent); }
</style>
