<script lang="ts">
  // The "Tray icon" part of the General page: what each click and the wheel do, alone or with one held key.
  // A choice without values saves at once. An action with values has a pencil that opens the shared action editor under the row.
  import { tick, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import ActionEditor from "../actions/ActionEditor.svelte";
  import { actionWords, canonicalAction, missingParameters, newActionText } from "../actions/actionForm";
  import SettingsField from "../fields/SettingsField.svelte";
  import { confirmation } from "../overlays/confirm.svelte";
  import DraftGuard from "../overlays/DraftGuard.svelte";
  import { TRAY_MODIFIERS, trayActionOptions, trayChoice, trayModifierOf, trayValue, type TrayModifier } from "../settings/trayActions";
  import type { SettingsStore } from "../settings/store.svelte";
  import type { FieldDescriptor, FieldValue, ParameterProblem } from "../settings/types";

  let { store, fields }: { store: SettingsStore; fields: FieldDescriptor[] } = $props();
  const PENCIL = "M3 17.25V21h3.75L17.81 9.94l-3.75-3.75zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75z";

  /** id is new for each opened editor, so a newly chosen action starts with a fresh form. */
  interface Draft { id: number; field: FieldDescriptor; text: string; problems: ParameterProblem[] }
  let draft = $state.raw<Draft | null>(null);
  let draftCount = 0;
  let saving = $state(false);
  let node = $state<HTMLElement | null>(null);
  const dirty = $derived(!!draft && canonicalAction(draft.text, store.actionLookup) !== canonicalAction(trayValue(draft.field), store.actionLookup));

  const revealed = () => store.reveal?.key ? trayModifierOf(store.reveal.key) : null;
  let modifier = $state<TrayModifier>(untrack(revealed) ?? "");
  // A search result can point at a row of another held key. The leave guard already asked about changed values.
  $effect(() => {
    const next = revealed();
    untrack(() => {
      if (next === null || next === modifier) return;
      draft = null;
      modifier = next;
    });
  });
  const shown = $derived(fields.filter(field => trayModifierOf(field.key) === modifier));

  const textOf = (field: FieldDescriptor) => draft?.field.key === field.key ? draft.text : trayValue(field);
  /** The action has values of its own, or its text is one that only the editor can change. */
  function hasValues(text: string): boolean {
    const action = store.actionLookup(trayChoice(text, store.actionLookup));
    return action ? !!(action.params?.length || action.firstArgChoices?.length) : text.includes("(");
  }

  async function open(field: FieldDescriptor, text: string): Promise<void> {
    draft = { id: ++draftCount, field, text, problems: [] };
    await tick();
    node?.scrollIntoView({ block: "nearest" });
    node?.querySelector<HTMLElement>("input, textarea, button")?.focus({ preventScroll: true });
  }

  /** Closes the editor without saving. The focus goes to the pencil of the row, or to its list when the action has no values. */
  async function close(focus = true): Promise<void> {
    const key = draft?.field.key;
    draft = null;
    if (!focus || !key) return;
    await tick();
    const row = document.querySelector<HTMLElement>(`.tray-row[data-tray-key="${key}"]`);
    (row?.querySelector<HTMLElement>(".tray-edit") ?? row?.querySelector<HTMLElement>("button"))?.focus();
  }

  async function save(): Promise<boolean> {
    if (!draft || saving) return false;
    const { field } = draft;
    const text = draft.text.trim();
    let problems = missingParameters(text, store.actionLookup);
    if (!problems.length && text !== trayValue(field)) {
      saving = true;
      const result = await store.saveGeneralFieldResult(field, text);
      saving = false;
      // The editor shows the problem, so the row does not repeat it.
      delete store.errors[`general:${field.key}`];
      if (!result.ok) problems = result.problems?.length ? result.problems : [{ parameter: "", path: "", message: result.error || "The setting was not saved." }];
    }
    if (!problems.length) return true;
    if (draft) draft = { ...draft, problems };
    await tick();
    node?.querySelector<HTMLElement>("[aria-invalid='true']")?.focus();
    return false;
  }

  async function saveAndClose(): Promise<void> { if (await save()) await close(); }

  /** Asks before changed values are lost. Returns true when the editor is closed. */
  async function leave(focus = false): Promise<boolean> {
    if (saving) return false;
    if (draft && dirty) {
      const trigger = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      if (await confirmation.chooseLeave({ label: "Save changes?", message: `The tray action "${draft.field.label || draft.field.key}" has changes that are not saved.`, trigger, save }) === "cancel") return false;
    }
    await close(focus);
    return true;
  }

  /** A new choice in the list. An action with a required value waits in the editor. The tray icon is on the taskbar, so a window action gets the active window. */
  async function choose(field: FieldDescriptor, next: FieldValue): Promise<boolean> {
    const choice = `${next}`;
    if (choice === trayChoice(textOf(field), store.actionLookup)) return true;
    if (draft?.field.key !== field.key && !(await leave())) return false;
    const text = store.actionLookup(choice) ? newActionText(choice, store.actionLookup, "active") : choice;
    if (missingParameters(text, store.actionLookup).length || draft && hasValues(text)) {
      await open(field, text);
      return true;
    }
    draft = null;
    return store.saveGeneralField(field, text);
  }

  async function toggle(field: FieldDescriptor): Promise<void> {
    if (draft?.field.key === field.key) await leave(true);
    else if (await leave()) await open(field, trayValue(field));
  }

  async function changeModifier(next: TrayModifier): Promise<void> { if (await leave()) modifier = next; }
</script>

<section class="settings-group" data-section-id="Tray icon">
  <h2>Tray icon</h2>
  <div class="tray-modifier">
    <span>With a held key</span>
    <SegmentedControl label="Held key for tray icon clicks" value={modifier} options={TRAY_MODIFIERS} onChange={changeModifier} />
  </div>
  {#each shown as field, idx (field.key)}
    {@const text = textOf(field)}
    {@const choice = trayChoice(text, store.actionLookup)}
    {@const current = draft?.field.key === field.key ? draft : null}
    <div class="tray-row" class:tray-striped={idx % 2 === 0} data-tray-key={field.key}>
      <SettingsField field={{ ...field, control: "select", description: store.actionLookup(choice) ? actionWords(text, store.actionLookup) : "", value: choice, options: trayActionOptions(store.actionCatalog, choice) }} error={store.errors[`general:${field.key}`]} onSave={value => choose(field, value)} />
      {#if hasValues(text)}<Button variant="icon" filled={false} path={PENCIL} class="tray-edit" label={`Change the values of ${field.label || field.key}`} aria-expanded={!!current} onclick={() => toggle(field)} />{/if}
    </div>
    {#if current}
      <DraftGuard {dirty} busy={saving} {leave} inside={target => !!node && (node.contains(target) || !!node.previousElementSibling?.contains(target))} />
      <div bind:this={node} class="tray-editor" role="group" aria-label={`Values of ${field.label || field.key}`} aria-busy={saving}>
        {#key current.id}
          <ActionEditor fixed text={current.text} catalog={store.actionCatalog} window="active" problems={current.problems} disabled={saving}
            onChange={next => { if (draft) draft = { ...draft, text: next, problems: [] }; }}
            onCheck={next => store.checkAction(next)}
            onBrowse={currentPath => store.host.browseForFile(currentPath, "program")} />
        {/key}
        <div class="shortcut-editor-footer">
          <Button text="Cancel" disabled={saving} onclick={() => close()} />
          <Button text="Save" tone="primary" disabled={saving || !current.text.trim()} onclick={saveAndClose} />
        </div>
      </div>
    {/if}
  {/each}
  <p class="tray-note">A single click waits a moment when the double click has an action too. The right button always opens the menu. The active window is the one you used before you went to the tray icon.</p>
</section>

<style>
  .tray-modifier { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 4px 24px; padding: 10px 0; }
  .tray-note { margin: 6px 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  /* The pencil has its own column, so the lists of all rows stay in line. The row has the stripe, not the field in it. */
  .tray-row { display: grid; grid-template-columns: minmax(0, 1fr) 28px; align-items: center; margin: 0 -8px; border-radius: var(--karatala-radius-control, 5px); }
  .tray-row.tray-striped { background: color-mix(in srgb, var(--theme-workbench-foreground) 4%, transparent); }
  .tray-row :global(.setting-row.setting-row.setting-row) { margin: 0; background: transparent; }
  .tray-editor { margin: 0 -8px; padding: 4px 0 8px; border-bottom: 1px solid color-mix(in srgb, var(--theme-workbench-border) 50%, transparent); }
  .tray-editor :global(.setting-row.setting-row.setting-row) { margin: 0; background: transparent; }
</style>
