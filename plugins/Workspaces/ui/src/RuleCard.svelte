<script lang="ts">
  import { mdiCancel, mdiClose, mdiEarth, mdiEyeOff, mdiMapMarker, mdiTarget } from "@mdi/js";
  import UiButton from "@karatala/ui/UiButton.svelte";
  import UiIcon from "@karatala/ui/UiIcon.svelte";
  import UiSegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import UiSwitch from "@karatala/ui/UiSwitch.svelte";
  import { send } from "./host.ts";
  import { ruleEntry, type RecentWindow, type RuleAction, type RuleState } from "./model.ts";

  // The card "Make a rule" in the middle of the map: a window that appeared lately gives the fields, the user narrows them and sees which open windows fit.
  let { rule, workspace }: { rule: RuleState; workspace: number } = $props();

  let picked = $state<RecentWindow | undefined>();
  let fields = $state({ program: "", useProgram: true, className: "", useClass: false, title: "", useTitle: false, expression: false });
  let action = $state<RuleAction>("workspace");
  // The workspace of the user when the card opened; the user can choose another.
  // svelte-ignore state_referenced_locally
  let target = $state(String(workspace));
  const entry = $derived(ruleEntry(fields));

  function pick(window: RecentWindow) {
    picked = window;
    // A program that hosts many programs needs the title too, as the window menu does.
    fields = { program: window.program, useProgram: true, className: window.className, useClass: false, title: window.title, useTitle: /^(autohotkey\w*|pythonw?|node|bun|deno|javaw?|electron|msedgewebview2|cmd|powershell|pwsh)\.exe$/i.test(window.program) || !window.open, expression: false };
  }
  $effect(() => { if (!picked) { const first = rule.recent.find(window => window.id === rule.pick) ?? rule.recent[0]; if (first) pick(first); } });

  // The preview waits a moment while the user types.
  let timer = 0;
  $effect(() => { const text = entry; clearTimeout(timer); timer = window.setTimeout(() => send({ type: "command", name: "rule-preview", value: text }), 150); });

  const actions = $derived([
    { value: "workspace", label: "Open on a workspace", path: mdiMapMarker },
    { value: "everywhere", label: "On all workspaces", path: mdiEarth },
    { value: "ignore", label: "Do not manage", path: mdiEyeOff },
    { value: "close", label: "Close at once", path: mdiClose },
    ...(rule.hasFocusRules ? [{ value: "noFocus", label: "Never takes the focus by itself", path: mdiCancel }, { value: "mayFocus", label: "May take the focus, also from another workspace", path: mdiTarget }] : []),
  ]);
  const workspaces = Array.from({ length: 8 }, (_, idx) => ({ value: String(idx + 1), label: `Workspace ${idx + 1}`, text: String(idx + 1) }));
  const save = () => send({ type: "command", name: "rule-save", value: JSON.stringify({ entry, action, workspace: Number(target) }) });
</script>

<div class="rule">
  <header>
    <strong>Make a window rule</strong>
    <UiButton class="ui-icon-button" variant="icon" label="Close the card" onclick={() => send({ type: "command", name: "rule-close" })}><UiIcon path={mdiClose} size={18} /></UiButton>
  </header>
  <div class="recent" role="listbox" aria-label="Windows that appeared lately">
    {#each rule.recent as window (window.id)}
      <button type="button" role="option" aria-selected={picked?.id === window.id} class:gone={!window.open} onclick={() => pick(window)}>
        <span class="time">{window.time}</span><span class="program">{window.program}</span><span class="title">{window.title || window.className}</span>
      </button>
    {/each}
  </div>
  <div class="fields">
    <UiSwitch checked={fields.useProgram} label="Program" onChange={(value: boolean) => { fields.useProgram = value; }} /><code>{fields.program}</code>
    <UiSwitch checked={fields.useClass} label="Class" onChange={(value: boolean) => { fields.useClass = value; }} /><code>{fields.className}</code>
    <UiSwitch checked={fields.useTitle} label="Title" onChange={(value: boolean) => { fields.useTitle = value; }} />
    <span class="title-field">
      <input bind:value={fields.title} disabled={!fields.useTitle} aria-label="A part of the title, or an expression" />
      <UiSegmentedControl label="Title match" compact value={fields.expression ? "expr" : "part"} options={[{ value: "part", label: "A part of the title", text: "part" }, { value: "expr", label: "A regular expression", text: "regex" }]} onChange={(value: string) => { fields.expression = value === "expr"; }} />
    </span>
  </div>
  <div class="action">
    <UiSegmentedControl label="What the rule does" compact value={action} options={actions} onChange={(value: string) => { action = value as RuleAction; }} />
    {#if action === "workspace"}<UiSegmentedControl label="Workspace" compact value={target} options={workspaces} onChange={(value: string) => { target = value; }} />{/if}
  </div>
  <code class="entry">{entry || "Choose at least one part"}</code>
  {#if rule.problem}<p class="problem">{rule.problem}</p>{/if}
  <div class="matches">
    <span>{rule.matches.length ? `Open windows that fit: ${rule.matches.length}` : "No open window fits now"}</span>
    {#each rule.matches.slice(0, 6) as title}<span class="match">{title}</span>{/each}
  </div>
  <footer>
    <UiButton disabled={!entry || Boolean(rule.problem)} onclick={save}>Save</UiButton>
  </footer>
</div>

<style>
  .rule { display: grid; align-content: start; gap: 8px; height: 100%; padding: 12px; overflow: auto; border-radius: 12px; background: rgb(28 28 28 / 94%); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 14%); }
  header, footer { display: flex; align-items: center; justify-content: space-between; }
  footer { justify-content: flex-end; }
  .recent { display: grid; align-content: start; flex: none; min-height: 76px; max-height: 140px; overflow: auto; border-radius: 8px; background: rgb(255 255 255 / 5%); }
  .recent button { display: grid; grid-template-columns: auto auto minmax(0, 1fr); gap: 8px; padding: 3px 8px; border: 0; background: transparent; color: inherit; text-align: left; cursor: pointer; }
  .recent button[aria-selected="true"] { background: color-mix(in srgb, var(--karatala-color-accent) 40%, transparent); }
  .recent button:hover { background: rgb(255 255 255 / 10%); }
  .gone { opacity: .6; }
  .time, .program { color: var(--karatala-color-muted); font-variant-numeric: tabular-nums; }
  .title, .match { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .fields { display: grid; grid-template-columns: auto minmax(0, 1fr); align-items: center; gap: 6px 10px; }
  .title-field { display: flex; gap: 6px; min-width: 0; }
  .title-field input { flex: 1; min-width: 0; padding: 4px 8px; border: 1px solid rgb(255 255 255 / 18%); border-radius: 6px; background: rgb(0 0 0 / 30%); color: inherit; }
  .action { display: flex; flex-wrap: wrap; gap: 8px; }
  .entry { overflow-wrap: anywhere; color: var(--karatala-color-muted); }
  .problem { margin: 0; color: var(--karatala-color-danger, #f66); }
  .matches { display: grid; gap: 2px; font-size: var(--ui-font-small); }
  .match { padding-left: 10px; }
</style>
