<script lang="ts">
  // The editor of one hotkey (HotkeyEditorDialog shows it in a window): the action with its values, the windows where the hotkey is off, Save and Cancel. HotkeyEditing owns the draft.
  import { untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import ActionEditor from "../actions/ActionEditor.svelte";
  import DraftGuard from "../overlays/DraftGuard.svelte";
  import { humanizeHotkey } from "../settings/hotkeys";
  import { EXCLUSIONS_PAGE } from "../settings/store.svelte";
  import { autoCheck } from "../windows/exclusions";
  import ExclusionsEditor from "../windows/ExclusionsEditor.svelte";
  import { automaticWindow } from "./automaticWindow";
  import type { HotkeyDraft, HotkeyEditing } from "./hotkeyEditing.svelte";

  let { editing, draft }: { editing: HotkeyEditing; draft: HotkeyDraft } = $props();
  const store = $derived(editing.store);
  const hotkey = $derived(draft.staged?.hotkey ?? draft.hotkey);

  // A hotkey that is gone (removed by the host or another page) has nothing to edit.
  $effect(() => { const gone = !draft.staged && !store.hotkeyEntries.some(entry => entry.hotKey === draft.hotkey); untrack(() => { if (gone) editing.draft = null; }); });
</script>

<DraftGuard dirty={editing.dirty} busy={editing.saving} leave={focus => editing.leave(focus)} inside={target => !!editing.node?.parentElement?.contains(target) || !!hotkey && target.closest("[data-edit-hotkey]")?.getAttribute("data-edit-hotkey") === hotkey} />
<div bind:this={editing.node} class="shortcut-editor" role="group" aria-label={`Action of ${humanizeHotkey(hotkey)}`} aria-busy={editing.saving}>
  <ActionEditor text={draft.text} catalog={store.actionCatalog} window={automaticWindow(hotkey)} problems={draft.problems} disabled={editing.saving} fixed={editing.options.fixed}
    onChange={text => editing.change({ text, problems: [] })}
    onCheck={text => store.checkAction(text)}
    onBrowse={currentPath => store.host.browseForFile(currentPath, "program")} />
  <ExclusionsEditor value={draft.exclusions} {hotkey} auto={autoCheck(hotkey, draft.text, store.actionLookup)} lists={store.state?.windowLists ?? []} routed={draft.routed} disabled={editing.saving}
    onChange={exclusions => editing.change({ exclusions })}
    onOpenWindows={() => store.host.getOpenWindows()}
    onOpenLists={async () => { if (await editing.leave()) store.openPage(EXCLUSIONS_PAGE); }} />
  <div class="shortcut-editor-footer">
    <Button text="Cancel" disabled={editing.saving} onclick={() => editing.close()} />
    <Button text="Save" tone="primary" disabled={editing.saving || !draft.text.trim()} onclick={() => editing.saveAndClose()} />
  </div>
</div>
