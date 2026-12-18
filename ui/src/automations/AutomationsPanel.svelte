<script lang="ts">
  // Automations page: scheduler status, rule cards, and the When / Only if / Do this editor.
  import { onMount, tick, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import SettingsSections from "../pages/SettingsSections.svelte";
  import PluginActions from "../pages/PluginActions.svelte";
  import ConditionEditor from "./ConditionEditor.svelte";
  import TriggerEditor from "./TriggerEditor.svelte";
  import TimetableDialog from "./TimetableDialog.svelte";
  import { AutomationsModel } from "./automations.svelte";
  import { TEMPLATES, actionLabel, automationPreview, conditionSummaryList, dismissArguments, formatDuration, formatTimestamp, nextRunPreview, SIMPLE_ACTIONS, triggerSummary } from "./rules";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { SettingsStore } from "../settings/store.svelte";
  import type { SettingsPageDescriptor } from "../settings/types";
  import type { Automation } from "./types";

  let { store, page }: { store: SettingsStore; page: SettingsPageDescriptor } = $props();
  const ids = $props.id();
  const model = new AutomationsModel(untrack(() => store.host));

  // Bumped after each draft change, so derived previews read the nested draft again.
  let revision = $state(0);
  const changed = () => { revision += 1; model.touch(); };

  const focused = () => (document.activeElement instanceof HTMLElement ? document.activeElement : null);
  const askDiscard = () => confirmation.decide({ label: "Discard unsaved changes?", message: "Your edits have not been saved.", confirmLabel: "Discard changes", cancelLabel: "Keep editing", trigger: focused() });
  model.confirmDiscard = askDiscard;

  onMount(() => {
    void model.load();
    return () => { if (store.leaveGuard === guard) store.leaveGuard = null; };
  });
  $effect(() => { const state = store.state; untrack(() => model.applyState(state)); });

  // Leaving the page with a changed draft asks first.
  const guard = async () => !model.dirty || (await askDiscard());
  $effect(() => { store.leaveGuard = model.draft ? guard : null; });

  const hasFields = $derived((page.sections ?? []).some(section => section.fields?.length));
  const enabledCount = $derived(model.automations.filter(entry => entry.enabled).length);
  const battery = $derived(model.runtime.battery ?? {});
  const batteryLabel = $derived(battery.hasBattery ? `${battery.percent}% ${battery.charging ? "charging" : battery.powerSource || ""}` : "No battery");
  const nextLabel = $derived(model.runtime.nextDue?.known ? `Next: ${model.runtime.nextDue.name} in ${formatDuration(model.runtime.nextDue.secondsUntil)}` : "No known next run");

  const draft = $derived(model.draft);
  const errors = $derived((void revision, model.errors));
  const preview = $derived((void revision, draft ? automationPreview(draft, model.actionLabels) : ""));
  const nextRun = $derived((void revision, draft ? nextRunPreview(draft) : ""));
  const draftActionName = $derived((void revision, model.actionNameOfDraft));
  const draftArgs = $derived((void revision, draft ? dismissArguments(draft.action) : null));
  const isSimpleAction = $derived((void revision, Boolean(draft) && SIMPLE_ACTIONS.includes(draftActionName) && draft!.action === `${draftActionName}()`));
  const actionError = $derived((void revision, model.actionError));
  const nameError = $derived((void revision, model.showErrors && !draft?.name.trim()));

  function lastLabel(automation: Automation): string {
    const run = model.runtime.automations?.[automation.id] ?? {};
    if (run.nextDue?.known && automation.enabled && model.runtime.running) return `Next check in ${formatDuration(run.nextDue.secondsUntil)}`;
    if (run.running) return "Running now";
    return run.lastResult?.time ? `Last run: ${run.lastResult.ok ? "completed" : "failed"} · ${formatTimestamp(run.lastResult.time)}` : "No runs yet";
  }

  async function closeEditor(): Promise<void> {
    if (model.dirty && !(await askDiscard())) return;
    model.closeEditor();
  }

  async function save(): Promise<void> {
    if (await model.saveEditor()) return;
    revision += 1;
    void tick().then(() => {
      const invalid = document.querySelector<HTMLElement>(".automation-editor [aria-invalid='true']");
      invalid?.focus();
      invalid?.scrollIntoView({ block: "center" });
    });
  }

  function more(event: Event, automation: Automation, action: string): void {
    const trigger = (event.currentTarget as HTMLElement).closest("details")?.querySelector("summary") ?? null;
    (event.currentTarget as HTMLElement).closest("details")?.removeAttribute("open");
    if (action === "duplicate") void model.duplicate(automation.id);
    else if (action === "extend") { model.edit(automation.id); model.openTimetable(-1, "extend"); }
    else if (action === "test") confirmation.ask({ label: "Run without conditions?", message: "This performs the action now. Triggers and conditions are ignored.", confirmLabel: "Run action", trigger, run: () => model.runCommand("test", automation.id) });
    else if (action === "delete") confirmation.ask({ label: "Delete this automation?", message: "This removes the saved rule.", confirmLabel: "Delete rule", trigger, run: () => model.remove(automation.id) });
  }

  function setOption(key: string, value: boolean | string): void {
    if (!draft) return;
    (draft.options as Record<string, unknown>)[key] = value;
    changed();
  }
</script>

<div class="automations" class:editing={Boolean(draft)}>
  {#if !draft}
    <div class="heading">
      <p class="muted">Small rules that take care of everyday tasks.</p>
    </div>
    <div class="status-bar">
      <span class="status" class:on={model.runtime.running}>{model.runtime.running ? "Scheduler on" : "Scheduler off"}</span>
      <span>{enabledCount} of {model.automations.length} rules enabled</span>
      {#if !model.runtime.running}<span>Scheduled rules will not run.</span>{/if}
    </div>
    <div class="quick-actions">
      <span class="muted">{nextLabel} · {batteryLabel}</span>
      <Button onclick={() => model.showOsd("battery")}>Show battery information</Button>
      <Button onclick={() => model.showOsd("sleep")}>Show sleep countdown</Button>
    </div>
  {/if}

  {#if hasFields || page.actions?.length}
    <details class="scheduler-settings">
      <summary>Scheduler settings</summary>
      {#if hasFields}
        <SettingsSections sections={page.sections ?? []} scope="plugin" pluginId={page.id} errorFor={field => store.errors[`plugin:${page.id}:${field.key}`]} onSave={async (field, value) => { const ok = await store.savePluginField(page.id, field, value); if (ok && field.key === "SchedulerEnabled") await model.load(); return ok; }} />
      {/if}
      {#if page.actions?.length}<PluginActions pluginId={page.id} actions={page.actions} />{/if}
    </details>
  {/if}

  {#if model.message}<div class="message {model.messageKind}" role="status">{model.message}</div>{/if}

  {#if !model.loaded}
    <p class="muted">Loading automations.</p>
  {:else if !draft}
    <div class="toolbar">
      <Button tone="primary" onclick={() => model.add()}>+ New automation</Button>
      <details class="menu">
        <summary>Start from a template</summary>
        <div class="menu-items">
          {#each TEMPLATES as [key, label] (key)}
            <button type="button" onclick={event => { event.currentTarget.closest("details")?.removeAttribute("open"); model.fromTemplate(key); }}>{label}</button>
          {/each}
        </div>
      </details>
    </div>
    {#if !model.automations.length}
      <div class="empty">
        <span class="empty-icon" aria-hidden="true">✦</span>
        <h3>Your first automation starts here</h3>
        <p>Choose when to run, add a condition, and pick an action.</p>
        <Button onclick={() => model.fromTemplate("keep-awake")}>Try a keep-awake rule</Button>
      </div>
    {:else}
      <div class="cards">
        {#each model.automations as automation (automation.id)}
          {@const invalid = automation.validationErrors ?? []}
          <article class="card" class:invalid={invalid.length > 0} data-automation-id={automation.id}>
            <div class="card-top">
              <h3>{automation.name}</h3>
              <Switch compact checked={automation.enabled} label={`Enable ${automation.name}`} onChange={value => model.toggle(automation.id, value)} />
            </div>
            <div class="summary">
              <p><span>When</span>{triggerSummary(automation.triggers ?? [])}</p>
              {#if automation.conditions?.length}<p><span>Only if</span>{conditionSummaryList(automation.conditions)}</p>{/if}
              <p><span>Do</span>{actionLabel(automation.action, model.actionLabels)}</p>
            </div>
            {#if invalid.length}<p class="field-error">{invalid.join(" ")}</p>{/if}
            <div class="card-bottom">
              <small class="muted">{lastLabel(automation)}</small>
              <div class="row-actions">
                <Button onclick={() => model.edit(automation.id)}>Edit</Button>
                <Button title="Run now if the conditions pass" onclick={() => model.runCommand("run", automation.id)}>Run now</Button>
                <details class="menu">
                  <summary aria-label={`More options for ${automation.name}`}>•••</summary>
                  <div class="menu-items right">
                    <button type="button" onclick={event => more(event, automation, "duplicate")}>Make a copy</button>
                    <button type="button" onclick={event => more(event, automation, "extend")}>Extend schedule</button>
                    <button type="button" onclick={event => more(event, automation, "test")}>Run action without conditions</button>
                    <button type="button" class="danger" onclick={event => more(event, automation, "delete")}>Delete automation</button>
                  </div>
                </details>
              </div>
            </div>
          </article>
        {/each}
      </div>
    {/if}
  {:else}
    <div class="automation-editor">
      <div class="editor-heading">
        <div>
          <p class="eyebrow">{model.editorMode === "add" ? "NEW RULE" : "YOUR RULE"}</p>
          <h2>{model.editorMode === "add" ? "Create an automation" : "Edit automation"}</h2>
        </div>
        <Button onclick={closeEditor}>Back to list</Button>
      </div>

      <section class="panel name-panel">
        <label class="field">
          <span>Name</span>
          <input type="text" placeholder="e.g. Keep awake at work" value={draft.name} aria-invalid={nameError ? "true" : undefined} aria-describedby={`${ids}-name-error`} oninput={event => { draft.name = event.currentTarget.value; changed(); }} />
          <small class="field-error" id={`${ids}-name-error`}>{nameError ? "Give this automation a name." : ""}</small>
        </label>
        <Switch checked={draft.enabled} label="Enable this rule" onChange={value => { draft.enabled = value; changed(); }} />
      </section>

      <section class="panel">
        <div class="section-heading"><h3><span class="step">1</span>When</h3><Button onclick={() => { model.addTrigger("schedule"); changed(); }}>+ Add trigger</Button></div>
        <p class="muted">Run when any of these triggers is due. Times use your computer's local time.</p>
        <div class="list">
          {#each draft.triggers as trigger, idx (trigger)}
            <TriggerEditor {model} {trigger} index={idx} onchange={changed} />
          {:else}
            <p class="field-error">Add at least one trigger.</p>
          {/each}
        </div>
      </section>

      <section class="panel">
        <div class="section-heading"><h3><span class="step">2</span>Only if <small>optional</small></h3><Button onclick={() => { model.addTopCondition("leaf"); changed(); }}>+ Add condition</Button></div>
        <p class="muted">All conditions below must be true. Leave empty to run without conditions.</p>
        <div class="list">
          {#each draft.conditions as condition (condition._uiId)}
            <ConditionEditor {model} {condition} onchange={changed} />
          {/each}
        </div>
        <details>
          <summary>More condition options</summary>
          <div class="inline-actions">
            <Button onclick={() => { model.addTopCondition("or"); changed(); }}>Any of a group</Button>
            <Button onclick={() => { model.addTopCondition("not"); changed(); }}>Exclude a condition</Button>
          </div>
        </details>
      </section>

      <section class="panel">
        <h3><span class="step">3</span>Do this</h3>
        <label class="field">
          <span>Action</span>
          <select aria-invalid={actionError ? "true" : undefined} value={draftActionName} onchange={event => { model.setAction(event.currentTarget.value); changed(); }}>
            {#if draftActionName && !model.availableActions.includes(draftActionName)}<option value={draftActionName}>{draftActionName} (unavailable)</option>{/if}
            <option value="">Choose an action</option>
            {#each model.availableActions as action (action)}<option value={action}>{actionLabel(`${action}()`, model.actionLabels)}</option>{/each}
          </select>
        </label>
        {#if draftArgs}
          <div class="two-columns">
            <label class="field"><span>Window selector</span><input type="text" placeholder="e.g. ahk_exe notepad.exe" value={draftArgs[0]} oninput={event => { model.setDismissArguments(event.currentTarget.value, draftArgs[1]); changed(); }} /></label>
            <label class="field"><span>Key to send</span><input type="text" placeholder={"{Escape}"} value={draftArgs[1]} oninput={event => { model.setDismissArguments(draftArgs[0], event.currentTarget.value); changed(); }} /></label>
          </div>
          <p class="muted">Sends the key to matching windows without bringing them to the front.</p>
        {/if}
        <details open={Boolean(draft.action) && !isSimpleAction && !draftArgs}>
          <summary>Action command and parameters</summary>
          <p class="muted">Other actions with parameters use the same command format as hotkeys. Existing commands are kept as entered.</p>
          <label class="field"><span>Command</span><input type="text" spellcheck="false" placeholder="ActionName()" value={draft.action} oninput={event => { draft.action = event.currentTarget.value; changed(); }} /></label>
        </details>
        <small class="field-error">{actionError}</small>
      </section>

      <details class="panel">
        <summary>More settings</summary>
        <div class="options">
          <label class="check"><input type="checkbox" checked={draft.options?.logRuns} onchange={event => setOption("logRuns", event.currentTarget.checked)} /><span>Keep a run log</span></label>
          <label class="check"><input type="checkbox" checked={draft.options?.notifyOnError} onchange={event => setOption("notifyOnError", event.currentTarget.checked)} /><span>Notify me if the action fails</span></label>
          <label class="check"><input type="checkbox" checked={draft.options?.catchUp} onchange={event => setOption("catchUp", event.currentTarget.checked)} /><span>Run a missed schedule after startup or wake</span></label>
          <label class="check"><input type="checkbox" checked={draft.options?.showInTray} onchange={event => setOption("showInTray", event.currentTarget.checked)} /><span>Show in tray menu</span></label>
          <label class="field"><span>When conditions stay true</span>
            <select value={draft.options?.conditionMode} onchange={event => setOption("conditionMode", event.currentTarget.value)}>
              <option value="each-trigger">Run at every matching trigger</option>
              <option value="on-enter">Run once, then wait for conditions to become false</option>
            </select>
          </label>
        </div>
      </details>

      <div class="preview" aria-live="polite">
        <strong>Your rule</strong>
        <p>{preview}</p>
        <p class="muted">{nextRun}{!draft.enabled ? " This rule will be saved as off." : ""}</p>
        {#if model.showErrors && errors.length}<div class="validation">{#each errors as text (text)}<div>{text}</div>{/each}</div>{/if}
      </div>

      <div class="editor-footer">
        <span class="muted">Changes apply after saving.</span>
        <div class="inline-actions">
          <Button onclick={closeEditor}>Cancel</Button>
          <Button tone="primary" onclick={save}>Save automation</Button>
        </div>
      </div>
    </div>
  {/if}
</div>

<TimetableDialog {model} onchange={changed} />

<style>
  .automations { display: grid; gap: 12px; }
  .muted { margin: 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .status-bar, .quick-actions, .toolbar { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 14px; }
  .status { padding: 2px 8px; border-radius: 10px; background: var(--theme-workbench-raised); font-weight: var(--ui-weight-strong); }
  .status.on { color: var(--karatala-color-on-accent, #fff); background: var(--theme-workbench-accent); }
  .scheduler-settings > summary, details > summary { cursor: pointer; color: var(--theme-workbench-muted); }
  .scheduler-settings[open] { display: grid; gap: 8px; }
  .message { padding: 8px 10px; border-radius: 6px; background: var(--theme-workbench-raised); }
  .message.success { box-shadow: inset 3px 0 0 var(--theme-status-newer, #3a3); }
  .message.error { color: var(--delete); background: color-mix(in srgb, var(--delete) 12%, transparent); }
  .menu { position: relative; }
  .menu > summary { list-style: none; padding: 4px 10px; border-radius: var(--karatala-radius-control, 6px); background: var(--theme-workbench-raised); color: var(--theme-workbench-foreground); }
  .menu > summary::-webkit-details-marker { display: none; }
  .menu-items { position: absolute; top: calc(100% + 4px); left: 0; z-index: 30; display: grid; min-width: 220px; padding: 4px; border-radius: var(--karatala-radius-popup, 6px); background: var(--theme-workbench-surface); box-shadow: var(--ui-popup-shadow, 0 6px 24px rgb(0 0 0 / 35%)); }
  .menu-items.right { right: 0; left: auto; }
  .menu-items button { padding: 6px 10px; border: 0; border-radius: var(--karatala-radius-option, 2px); color: var(--theme-workbench-foreground); background: transparent; text-align: left; cursor: pointer; font: inherit; }
  .menu-items button:hover, .menu-items button:focus-visible { color: var(--karatala-color-on-accent, #fff); background: var(--theme-workbench-accent); outline: none; }
  .menu-items .danger { color: var(--delete); }
  .empty { display: grid; justify-items: center; gap: 6px; padding: 28px; border-radius: 8px; background: var(--theme-workbench-surface); text-align: center; }
  .empty h3, .empty p { margin: 0; }
  .empty-icon { font-size: 24px; color: var(--theme-workbench-accent); }
  .cards { display: grid; grid-template-columns: repeat(auto-fill, minmax(300px, 1fr)); gap: 10px; }
  .card { display: grid; gap: 8px; padding: 12px; border-radius: 8px; background: var(--theme-workbench-surface); }
  .card.invalid { box-shadow: inset 0 0 0 1px var(--delete); }
  .card-top, .card-bottom { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
  .card h3 { margin: 0; font-size: 14px; overflow-wrap: anywhere; }
  .summary p { display: grid; grid-template-columns: 60px 1fr; gap: 6px; margin: 2px 0; overflow-wrap: anywhere; }
  .summary span { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .row-actions, .inline-actions { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .field-error { margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  .field-error:empty { display: none; }
  .automation-editor { display: grid; gap: 12px; }
  .editor-heading, .section-heading, .editor-footer { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 8px; }
  .editor-heading h2 { margin: 0; font-size: 18px; }
  .eyebrow { margin: 0; color: var(--theme-workbench-accent); font-size: 11px; letter-spacing: 0.08em; font-weight: 700; }
  .panel { display: grid; gap: 8px; padding: 12px; border-radius: 8px; background: var(--theme-workbench-surface); }
  .panel h3 { display: flex; align-items: center; gap: 8px; margin: 0; font-size: 14px; }
  .panel h3 small { color: var(--theme-workbench-muted); font-weight: 400; }
  .name-panel { grid-template-columns: 1fr auto; align-items: center; }
  .step { display: inline-grid; place-items: center; width: 20px; height: 20px; border-radius: 50%; color: var(--karatala-color-on-accent, #fff); background: var(--theme-workbench-accent); font-size: 12px; }
  .list { display: grid; gap: 8px; }
  .field { display: grid; gap: 3px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .two-columns { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .options { display: grid; gap: 6px; margin-top: 8px; }
  .check { display: inline-flex; align-items: center; gap: 6px; }
  .preview { padding: 12px; border-radius: 8px; background: color-mix(in srgb, var(--theme-workbench-accent) 10%, var(--theme-workbench-surface)); }
  .preview p { margin: 4px 0; }
  .validation { margin-top: 6px; color: var(--delete); font-size: var(--ui-font-small); }
  .editor-footer { position: sticky; bottom: -24px; padding: 10px 0; background: var(--theme-workbench-background); }
  @media (max-width: 620px) { .two-columns, .name-panel { grid-template-columns: 1fr; } }
</style>
