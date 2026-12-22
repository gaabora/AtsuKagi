<script lang="ts">
  // Automations page: scheduler status, rule cards, and the editor with the sections When, Only if and Do this.
  import { onMount, tick, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import ContextMenu from "@karatala/ui/UiContextMenu.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import HelpButton from "@karatala/ui/UiHelpButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import Notification from "@karatala/ui/UiNotification.svelte";
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import SettingsSections from "../pages/SettingsSections.svelte";
  import PluginActions from "../pages/PluginActions.svelte";
  import ConditionEditor from "./ConditionEditor.svelte";
  import TriggerEditor from "./TriggerEditor.svelte";
  import TimetableDialog from "./TimetableDialog.svelte";
  import { AutomationsModel } from "./automations.svelte";
  import { ICONS } from "./icons";
  import { TEMPLATES, WINDOW_EXAMPLE, actionLabel, automationPreview, conditionSummaryList, dismissArguments, formatDuration, formatTimestamp, nextRunPreview, SIMPLE_ACTIONS, triggerSummary } from "./rules";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { SettingsStore } from "../settings/store.svelte";
  import type { SettingsPageDescriptor } from "../settings/types";
  import type { Automation } from "./types";

  let { store, page }: { store: SettingsStore; page: SettingsPageDescriptor } = $props();
  const ids = $props.id();
  const model = new AutomationsModel(untrack(() => store.host));

  // Bumped after each draft change, so derived previews read the nested draft again.
  let revision = $state(0);
  const changed = () => { revision += 1; };

  const CONDITION_MODES = [{ value: "each-trigger", label: "Run at every match" }, { value: "on-enter", label: "Run once, until they become false" }];
  const OPTIONS = [
    { key: "logRuns", label: "Keep a run log" },
    { key: "notifyOnError", label: "Notify me if the action fails" },
    { key: "catchUp", label: "Run a missed check after startup or wake" },
    { key: "showInTray", label: "Show in the tray menu" },
  ] as const;

  type Menu = { kind: "templates"; trigger: HTMLElement } | { kind: "more"; trigger: HTMLElement; automation: Automation };
  let menu = $state<Menu | null>(null);

  const focused = () => (document.activeElement instanceof HTMLElement ? document.activeElement : null);

  /** Asks before a changed draft is lost: Save, Discard or Cancel, as in KoMandir. A failed save stays in the editor and shows the problems. */
  async function askLeave(trigger: HTMLElement | null): Promise<boolean> {
    if (!model.dirty) return true;
    const name = model.draft?.name.trim();
    const choice = await confirmation.chooseLeave({ label: "Save changes?", message: `${name ? `"${name}"` : "This rule"} has changes that are not saved.`, trigger, save: () => model.saveEditor() });
    if (choice === "cancel") {
      revision += 1;
      await tick();
      const first = document.querySelector<HTMLElement>(".automation-editor [aria-invalid='true'], .automation-editor .issue");
      first?.scrollIntoView({ block: "center" });
      (first?.matches("input") ? first : document.querySelector<HTMLElement>(".automation-editor .save-button"))?.focus();
    }
    return choice !== "cancel";
  }
  model.confirmDiscard = () => askLeave(focused());

  onMount(() => {
    void model.load();
    return () => { if (store.leaveGuard === guard) store.leaveGuard = null; };
  });
  $effect(() => { const state = store.state; untrack(() => model.applyState(state)); });

  // Leaving the page or closing the window with a changed draft asks first.
  const guard = () => askLeave(focused());
  $effect(() => { store.leaveGuard = model.draft ? guard : null; });
  // The host asks the page before Alt+F4 or a tray close only while there are unsaved changes.
  $effect(() => { const active = dirty; untrack(() => void store.host.setCloseGuard(active)); return () => { void store.host.setCloseGuard(false); }; });

  const hasFields = $derived((page.sections ?? []).some(section => section.fields?.length));
  const enabledCount = $derived(model.automations.filter(entry => entry.enabled).length);
  const battery = $derived(model.runtime.battery ?? {});
  const batteryLabel = $derived(battery.hasBattery ? `Battery ${battery.percent}%${battery.charging ? ", charging" : battery.powerSource ? `, ${battery.powerSource}` : ""}` : "No battery");
  const nextLabel = $derived(model.runtime.nextDue?.known ? `Next: ${model.runtime.nextDue.name} in ${formatDuration(model.runtime.nextDue.secondsUntil)}` : "No next run known");

  const draft = $derived(model.draft);
  const dirty = $derived((void revision, model.dirty));
  const issueCount = $derived((void revision, model.showErrors ? model.issues.length : 0));
  const otherIssues = $derived((void revision, model.otherIssues));
  const preview = $derived((void revision, draft ? automationPreview(draft, model.actionLabels) : ""));
  const nextRun = $derived((void revision, draft ? nextRunPreview(draft) : ""));
  const draftActionName = $derived((void revision, model.actionNameOfDraft));
  const draftArgs = $derived((void revision, draft ? dismissArguments(draft.action) : null));
  const isSimpleAction = $derived((void revision, Boolean(draft) && SIMPLE_ACTIONS.includes(draftActionName) && draft!.action === `${draftActionName}()`));
  const issue = $derived((void revision, (field: string) => model.issueFor(field)));
  const actionOptions = $derived([
    ...(draftActionName && !model.availableActions.includes(draftActionName) ? [{ value: draftActionName, label: `${draftActionName} (not available)` }] : []),
    ...model.availableActions.map(action => ({ value: action, label: actionLabel(`${action}()`, model.actionLabels) })),
  ]);
  const saveLabel = $derived(model.editorMode === "add" ? "Create" : "Save");

  function lastLabel(automation: Automation): string {
    const run = model.runtime.automations?.[automation.id] ?? {};
    if (run.nextDue?.known && automation.enabled && model.runtime.running) return `Next check in ${formatDuration(run.nextDue.secondsUntil)}`;
    if (run.running) return "Running now";
    return run.lastResult?.time ? `Last run ${run.lastResult.ok ? "completed" : "failed"}, ${formatTimestamp(run.lastResult.time)}` : "No runs yet";
  }

  async function closeEditor(trigger: HTMLElement): Promise<void> {
    if (await askLeave(trigger)) model.closeEditor();
  }

  async function save(): Promise<void> {
    if (await model.saveEditor()) return;
    revision += 1;
    await tick();
    const first = document.querySelector<HTMLElement>(".automation-editor [aria-invalid='true'], .automation-editor .issue");
    first?.scrollIntoView({ block: "center" });
    if (first?.matches("input")) first.focus();
  }

  function runMenu(action: "duplicate" | "extend" | "test" | "delete"): void {
    if (menu?.kind !== "more") return;
    const { automation, trigger } = menu;
    menu = null;
    if (action === "duplicate") void model.duplicate(automation.id);
    else if (action === "extend") { model.edit(automation.id); model.openTimetable(-1, "extend"); }
    else if (action === "test") confirmation.ask({ label: "Run the action now?", message: "This runs the action once. Triggers and conditions are not checked.", confirmLabel: "Run action", trigger, run: () => model.runCommand("test", automation.id) });
    else confirmation.ask({ label: `Delete "${automation.name}"?`, message: "The rule is removed. This cannot be undone.", confirmLabel: "Delete", trigger, run: () => model.remove(automation.id) });
  }

  function setOption(key: string, value: boolean | string): void {
    if (!draft) return;
    (draft.options as Record<string, unknown>)[key] = value;
    changed();
  }
</script>

<div class="automations">
  {#if !draft}
    <div class="status-bar">
      <span class="status" class:on={model.runtime.running}>{model.runtime.running ? "Scheduler on" : "Scheduler off"}</span>
      <span>{enabledCount} of {model.automations.length} rules on</span>
      {#if !model.runtime.running}<span class="muted">Scheduled rules do not run.</span>{/if}
      <span class="muted">{nextLabel}</span>
      <span class="muted">{batteryLabel}</span>
      <span class="spacer"></span>
      <Button onclick={() => model.showOsd("battery")}>Show battery</Button>
      <Button onclick={() => model.showOsd("sleep")}>Show sleep time</Button>
    </div>

    {#if hasFields || page.actions?.length}
      <details class="scheduler-settings">
        <summary>Scheduler settings</summary>
        {#if hasFields}
          <SettingsSections sections={page.sections ?? []} scope="plugin" pluginId={page.id} errorFor={field => store.errors[`plugin:${page.id}:${field.key}`]} onSave={async (field, value) => { const ok = await store.savePluginField(page.id, field, value); if (ok && field.key === "SchedulerEnabled") await model.load(); return ok; }} />
        {/if}
        {#if page.actions?.length}<PluginActions pluginId={page.id} actions={page.actions} />{/if}
      </details>
    {/if}
  {/if}

  {#if !model.loaded}
    <p class="muted">Loading automations.</p>
  {:else if !draft}
    <div class="toolbar">
      <Button tone="primary" onclick={() => model.add()}><Icon path={ICONS.add} size={16} /><span>New automation</span></Button>
      <Button aria-haspopup="menu" aria-expanded={menu?.kind === "templates"} onclick={event => { menu = { kind: "templates", trigger: event.currentTarget }; }}>From a template</Button>
    </div>
    {#if !model.automations.length}
      <div class="empty">
        <h3>No automations yet</h3>
        <p class="muted">A rule runs an action at a time you choose, if its conditions are true.</p>
        <Button onclick={() => model.fromTemplate("keep-awake")}>Try a keep-awake rule</Button>
      </div>
    {:else}
      <div class="cards">
        {#each model.automations as automation (automation.id)}
          {@const invalid = automation.validationErrors ?? []}
          <article class="card" data-automation-id={automation.id}>
            <div class="card-top">
              <Button variant="row" class="card-open" title="Edit" onclick={() => model.edit(automation.id)}>
                <strong class="card-name">{automation.name}</strong>
                <span class="line"><span class="key">When</span><span>{triggerSummary(automation.triggers ?? [])}</span></span>
                {#if automation.conditions?.length}<span class="line"><span class="key">Only if</span><span>{conditionSummaryList(automation.conditions)}</span></span>{/if}
                <span class="line"><span class="key">Do this</span><span>{actionLabel(automation.action, model.actionLabels)}</span></span>
              </Button>
              <Switch compact checked={automation.enabled} label={`${automation.name} is on`} onChange={value => model.toggle(automation.id, value)} />
            </div>
            {#if invalid.length}<p class="issue">This rule is off because it has problems: {invalid.join(" ")} Open it to fix them.</p>{/if}
            <div class="card-bottom">
              <small class="muted">{lastLabel(automation)}</small>
              <span class="spacer"></span>
              <Button variant="icon" filled={false} label={`Run ${automation.name} now, if its conditions are true`} onclick={() => model.runCommand("run", automation.id)}><Icon path={ICONS.run} size={16} /></Button>
              <Button variant="icon" filled={false} label={`More for ${automation.name}`} aria-haspopup="menu" aria-expanded={menu?.kind === "more" && menu.automation.id === automation.id} onclick={event => { menu = { kind: "more", trigger: event.currentTarget, automation }; }}><Icon path={ICONS.more} size={16} /></Button>
            </div>
          </article>
        {/each}
      </div>
    {/if}
  {:else}
    <div class="automation-editor">
      <div class="editor-heading">
        <Button variant="icon" filled={false} label="Back to the list" onclick={event => closeEditor(event.currentTarget)}><Icon path={ICONS.back} size={16} /></Button>
        <h2>{model.editorMode === "add" ? "New automation" : "Edit automation"}</h2>
        {#if dirty}<span class="unsaved">Unsaved changes</span>{/if}
      </div>

      <section class="panel name-panel">
        <label class="field">
          <span>Name</span>
          <input type="text" placeholder="Keep awake at work" value={draft.name} aria-invalid={issue("name") ? "true" : undefined} aria-describedby={issue("name") ? `${ids}-name-issue` : undefined} oninput={event => { draft.name = event.currentTarget.value; changed(); }} />
        </label>
        <Switch checked={draft.enabled} label="Rule is on" onChange={value => { draft.enabled = value; changed(); }} />
        {#if issue("name")}<p class="issue" id={`${ids}-name-issue`}>{issue("name")}</p>{/if}
      </section>

      <section class="panel" aria-labelledby={`${ids}-when`}>
        <div class="section-heading">
          <h3 id={`${ids}-when`}>When</h3>
          <HelpButton message="The rule runs when any of these triggers is due. Times use the local time of this computer." />
          <span class="spacer"></span>
          <Button onclick={() => { model.addTrigger("schedule"); changed(); }}><Icon path={ICONS.add} size={16} /><span>Add trigger</span></Button>
        </div>
        {#each draft.triggers as trigger, idx (trigger)}
          <TriggerEditor {model} {trigger} index={idx} onchange={changed} />
        {:else}
          <p class="issue">{issue("triggers") || "Add at least one trigger."}</p>
        {/each}
      </section>

      <section class="panel" aria-labelledby={`${ids}-only-if`}>
        <div class="section-heading">
          <h3 id={`${ids}-only-if`}>Only if <small>optional</small></h3>
          <HelpButton message="All conditions must be true. Leave this empty to run without conditions. An any-of group is true when one of its conditions is true. The not button turns a condition into its opposite." />
          <span class="spacer"></span>
          <Button onclick={() => { model.addTopCondition("leaf"); changed(); }}><Icon path={ICONS.add} size={16} /><span>Condition</span></Button>
          <Button onclick={() => { model.addTopCondition("or"); changed(); }}><Icon path={ICONS.add} size={16} /><span>Any-of group</span></Button>
        </div>
        {#each draft.conditions as condition (condition._uiId)}
          <ConditionEditor {model} {condition} onchange={changed} />
        {:else}
          <p class="muted">No conditions. The rule runs at every trigger.</p>
        {/each}
      </section>

      <section class="panel" aria-labelledby={`${ids}-do`}>
        <div class="section-heading">
          <h3 id={`${ids}-do`}>Do this</h3>
        </div>
        <div class="field">
          <span>Action</span>
          <Dropdown label="Action" placeholder="Choose an action" value={draftActionName} options={actionOptions} onChange={value => { model.setAction(value); changed(); }} />
        </div>
        {#if draftArgs}
          <div class="two-columns">
            <label class="field"><span>Window selector</span><input type="text" spellcheck="false" placeholder={WINDOW_EXAMPLE} value={draftArgs[0]} aria-invalid={issue("dismiss-selector") ? "true" : undefined} oninput={event => { model.setDismissArguments(event.currentTarget.value, draftArgs[1]); changed(); }} /></label>
            <label class="field"><span>Key to send</span><input type="text" spellcheck="false" placeholder={"{Escape}"} value={draftArgs[1]} aria-invalid={issue("dismiss-key") ? "true" : undefined} oninput={event => { model.setDismissArguments(draftArgs[0], event.currentTarget.value); changed(); }} /></label>
          </div>
          {#if issue("dismiss-selector")}<p class="issue">{issue("dismiss-selector")}</p>{/if}
          {#if issue("dismiss-key")}<p class="issue">{issue("dismiss-key")}</p>{/if}
          <p class="muted">Sends the key to matching windows. They do not come to the front.</p>
        {/if}
        <details class="command" open={Boolean(draft.action) && !isSimpleAction && !draftArgs}>
          <summary>Command</summary>
          <label class="field">
            <span class="label-row">Command <HelpButton message="Actions with arguments use the same command format as hotkeys, for example DismissMatchingWindows(ahk_exe notepad.exe, {'{Escape}'}). A command you typed is kept as it is." /></span>
            <input type="text" spellcheck="false" placeholder="ActionName()" value={draft.action} aria-invalid={issue("action") ? "true" : undefined} oninput={event => { draft.action = event.currentTarget.value; changed(); }} />
          </label>
        </details>
        {#if issue("action")}<p class="issue">{issue("action")}</p>{/if}
      </section>

      <section class="panel" aria-labelledby={`${ids}-options`}>
        <div class="section-heading"><h3 id={`${ids}-options`}>Options</h3></div>
        <div class="options">
          {#each OPTIONS as option (option.key)}
            <Switch checked={Boolean(draft.options?.[option.key])} label={option.label} onChange={value => setOption(option.key, value)} />
          {/each}
          <div class="field">
            <span>When conditions stay true</span>
            <Dropdown label="When conditions stay true" value={draft.options?.conditionMode ?? "each-trigger"} options={CONDITION_MODES} onChange={value => setOption("conditionMode", value)} />
          </div>
          {#if issue("conditionMode")}<p class="issue">{issue("conditionMode")}</p>{/if}
        </div>
      </section>

      <div class="preview" aria-live="polite">
        <strong>Summary</strong>
        <p>{preview}</p>
        <p class="muted">{nextRun}{!draft.enabled ? " The rule is saved as off." : ""}</p>
        {#each otherIssues as text (text)}<p class="issue">{text}</p>{/each}
      </div>

      <div class="editor-footer">
        <span class="footer-status" class:error={issueCount > 0} role="status">{issueCount ? `${issueCount} ${issueCount === 1 ? "problem" : "problems"}. Fix ${issueCount === 1 ? "it" : "them"} to save.` : dirty ? "Unsaved changes" : "No changes"}</span>
        <Button onclick={event => closeEditor(event.currentTarget)}>{dirty ? "Discard" : "Close"}</Button>
        <Button tone="primary" class="save-button" disabled={model.editorMode === "edit" && !dirty} onclick={save}>{saveLabel}</Button>
      </div>
    </div>
  {/if}
</div>

{#if menu?.kind === "templates"}
  {@const trigger = menu.trigger}
  <ContextMenu label="Templates" {trigger} anchor={trigger} onClose={() => { menu = null; }} onFocusReturn={() => trigger.focus()}>
    {#each TEMPLATES as [key, label] (key)}
      <Button role="menuitem" onclick={() => { menu = null; model.fromTemplate(key); }}><span class="ui-menu-caption">{label}</span></Button>
    {/each}
  </ContextMenu>
{:else if menu?.kind === "more"}
  {@const trigger = menu.trigger}
  <ContextMenu label={menu.automation.name} {trigger} anchor={trigger} align="end" onClose={() => { menu = null; }} onFocusReturn={() => trigger.focus()}>
    <Button role="menuitem" onclick={() => runMenu("duplicate")}><Icon path={ICONS.copy} size={16} /><span class="ui-menu-caption">Make a copy</span></Button>
    <Button role="menuitem" onclick={() => runMenu("extend")}><Icon path={ICONS.grid} size={16} /><span class="ui-menu-caption">Extend schedule</span></Button>
    <Button role="menuitem" onclick={() => runMenu("test")}><Icon path={ICONS.run} size={16} /><span class="ui-menu-caption">Test the action</span></Button>
    <div class="ui-context-separator" role="separator"></div>
    <Button role="menuitem" tone="danger" onclick={() => runMenu("delete")}><Icon path={ICONS.trash} size={16} /><span class="ui-menu-caption">Delete</span></Button>
  </ContextMenu>
{/if}

{#if model.message}
  {#key model.message}
    <Notification text={model.message} role={model.messageKind === "error" ? "alert" : "status"} tone={model.messageKind === "error" ? "danger" : model.messageKind === "success" ? "success" : "info"} timeout={model.messageKind === "error" ? undefined : 4000} onClose={() => model.clearMessage()} />
  {/key}
{/if}

<TimetableDialog {model} onchange={changed} />

<style>
  .automations { display: grid; gap: 12px; }
  .muted { margin: 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .spacer { flex: 1; }
  .issue { margin: 0; color: var(--theme-status-delete); font-size: var(--ui-font-small); }
  .status-bar, .toolbar { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 12px; }
  .status { padding: 2px 8px; border-radius: var(--karatala-radius-mark, 4px); background: var(--theme-workbench-raised); font-weight: var(--ui-weight-strong); }
  .status.on { color: var(--karatala-color-on-accent, #fff); background: var(--theme-workbench-accent); }
  details > summary { cursor: pointer; color: var(--theme-workbench-muted); }
  .scheduler-settings[open] { display: grid; gap: 8px; }
  .empty { display: grid; justify-items: center; gap: 8px; padding: 28px; border-radius: var(--karatala-radius-popup, 6px); background: var(--theme-workbench-surface); text-align: center; }
  .empty h3 { margin: 0; font-size: 14px; }
  .cards { display: grid; grid-template-columns: repeat(auto-fill, minmax(300px, 1fr)); gap: 10px; }
  /* One background for the whole card, a little darker than the page in both themes; the parts inside have none of their own. */
  .card { display: grid; gap: 6px; padding: 8px 10px; border-radius: var(--karatala-radius-popup, 6px); background: color-mix(in srgb, var(--theme-workbench-foreground) 6%, var(--theme-workbench-surface)); transition: background-color 0.12s; }
  .card:has(:global(.card-open:hover)) { background: color-mix(in srgb, var(--theme-workbench-foreground) 9%, var(--theme-workbench-surface)); }
  .card-top, .card-bottom { display: flex; align-items: flex-start; gap: 8px; }
  .card-bottom { align-items: center; }
  :global(.ui-row-button.card-open.card-open) { display: grid; flex: 1; gap: 3px; min-width: 0; padding: 4px 6px; border-radius: var(--karatala-radius-control, 5px); color: inherit; background: transparent; box-shadow: none; text-align: left; cursor: pointer; }
  .card-name { font-size: 14px; overflow-wrap: anywhere; }
  .line { display: grid; grid-template-columns: 56px 1fr; gap: 6px; overflow-wrap: anywhere; }
  .key { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .automation-editor { display: grid; gap: 12px; }
  .editor-heading, .section-heading { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .editor-heading h2 { margin: 0; font-size: 18px; }
  .unsaved { color: var(--theme-status-changed); font-size: var(--ui-font-small); font-weight: var(--ui-weight-strong); }
  .panel { display: grid; gap: 8px; padding: 10px 12px; border-radius: var(--karatala-radius-popup, 6px); background: var(--theme-workbench-surface); }
  .panel h3 { margin: 0; font-size: 14px; }
  .panel h3 small { color: var(--theme-workbench-muted); font-weight: var(--ui-weight-normal); }
  .name-panel { grid-template-columns: 1fr auto; align-items: end; }
  .name-panel .issue { grid-column: 1 / -1; }
  .field { display: grid; gap: 3px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .field input { color: var(--theme-workbench-foreground); font-size: var(--ui-font-normal); }
  .label-row { display: flex; align-items: center; gap: 4px; }
  .two-columns { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .command[open] { display: grid; gap: 6px; }
  .options { display: grid; gap: 6px; }
  .preview { display: grid; gap: 4px; padding: 10px 12px; border-radius: var(--karatala-radius-popup, 6px); background: color-mix(in srgb, var(--theme-workbench-accent) 10%, var(--theme-workbench-surface)); }
  .preview p { margin: 0; }
  .editor-footer { position: sticky; bottom: -24px; display: flex; flex-wrap: wrap; align-items: center; justify-content: flex-end; gap: 8px; padding: 10px 0; background: var(--theme-workbench-background); }
  .footer-status { flex: 1; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .footer-status.error { color: var(--theme-status-delete); }
  @media (max-width: 620px) { .two-columns, .name-panel { grid-template-columns: 1fr; } }
</style>
