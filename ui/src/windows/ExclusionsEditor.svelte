<script lang="ts">
  // "Off in these windows" of one hotkey. It saves nothing: the editor of the hotkey owns Save and Cancel.
  import Button from "@karatala/ui/UiButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import type { WindowChoice } from "../actions/actionForm";
  import type { OpenWindowsReply, WindowExclusions, WindowList } from "../settings/types";
  import WindowChips from "./WindowChips.svelte";
  import WindowPicker from "./WindowPicker.svelte";
  import { segmentText } from "../fields/choices";
  import { addText, CHECKS, patternWords, prefixKeyNote, removeText } from "./exclusions";

  let { value, hotkey, auto, lists, routed = false, disabled = false, onChange, onOpenWindows, onOpenLists }: {
    value: WindowExclusions;
    hotkey: string;
    /** The window that Auto means for this action and these keys. */
    auto: WindowChoice;
    lists: WindowList[];
    /** The keys belong to the input router, which has no exclusions. */
    routed?: boolean;
    disabled?: boolean;
    onChange(value: WindowExclusions): void;
    onOpenWindows(): Promise<OpenWindowsReply>;
    /** Opens the Exclusions page, where the shared lists are made and changed. */
    onOpenLists?(): void;
  } = $props();

  const listOf = (name: string) => lists.find(list => list.name === name);
  const listChoices = $derived(lists.filter(list => !value.lists.includes(list.name)).map(list => ({ value: list.name, label: `${list.name}${list.windows.length ? `: ${list.windows.map(patternWords).join(", ")}` : " (empty)"}` })));
  const note = $derived(prefixKeyNote(hotkey));
</script>

<div class="exclusions" role="group" aria-label="Off in these windows">
  <h4>Off in these windows</h4>
  {#if routed}
    <p class="exclusions-help">Workspaces handles these keys, so this hotkey works in every window.</p>
  {:else}
    <p class="exclusions-help">Auto: the window the action works on, here {auto === "cursor" ? "the window under the cursor" : "the active window"}. There the program gets the key as usual.</p>
    <div class="exclusions-grid" inert={disabled}>
      <span>Check</span>
      <div><SegmentedControl label="Check" value={value.check} options={CHECKS.map(item => ({ ...item, text: segmentText(item.label) }))} onChange={check => onChange({ ...value, check })} /></div>
      <span>Programs</span>
      <WindowPicker windows={value.windows} {onOpenWindows} onChange={windows => onChange({ ...value, windows })} />
      {#if lists.length || value.lists.length || onOpenLists}
        <span>Shared lists</span>
        <div class="exclusions-lists">
          <WindowChips label="Shared lists" items={value.lists.map(name => ({ value: name, label: name, problem: listOf(name) ? undefined : "this list does not exist" }))} onRemove={name => onChange({ ...value, lists: removeText(value.lists, name) })} />
          {#if listChoices.length}<span class="exclusions-add-list"><Dropdown label="Add list" value="" placeholder="+ Add list" options={listChoices} onChange={name => onChange({ ...value, lists: addText(value.lists, name) })} /></span>{/if}
          {#if onOpenLists}<Button variant="text" class="exclusions-open-lists" text="Edit lists in Exclusions" onclick={onOpenLists} />{/if}
        </div>
      {/if}
    </div>
    {#if note}<p class="exclusions-help">{note}</p>{/if}
  {/if}
</div>

<style>
  .exclusions { display: grid; gap: 4px; min-width: 0; margin-top: 4px; padding: 8px 8px 4px; border-top: 1px solid color-mix(in srgb, var(--theme-workbench-border) 50%, transparent); }
  .exclusions h4 { margin: 0; font-size: inherit; font-weight: 600; }
  .exclusions-help { margin: 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .exclusions-grid { display: grid; grid-template-columns: 96px minmax(0, 1fr); align-items: start; gap: 8px 12px; padding: 4px 0; }
  .exclusions-grid > span { padding-top: 5px; color: var(--karatala-color-muted); }
  .exclusions-lists { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; min-width: 0; }
  .exclusions-add-list { flex: 0 0 150px; }
  @media (max-width: 560px) { .exclusions-grid { grid-template-columns: minmax(0, 1fr); gap: 4px; } }
</style>
