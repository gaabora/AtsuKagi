<script lang="ts">
  // The values and windows of one hotkey in a window over the page, like the hotkey recorder, so the list under it does not move.
  // The close button and Esc ask before changed values are lost (HotkeyEditing.leave); the focus goes back to the button that opened it.
  import WindowDialog from "@karatala/ui/UiWindowDialog.svelte";
  import { confirmation } from "../overlays/confirm.svelte";
  import { humanizeHotkey } from "../settings/hotkeys";
  import HotkeyEditor from "./HotkeyEditor.svelte";
  import type { HotkeyEditing } from "./hotkeyEditing.svelte";

  let { editing, label = "" }: { editing: HotkeyEditing; label?: string } = $props();
  const title = $derived(`${label ? `${label}: ` : ""}${humanizeHotkey(editing.hotkey)}`);
</script>

{#if editing.draft}
  <WindowDialog {title} autoHeight initialSize={{ width: 640 }} blocked={Boolean(confirmation.current || confirmation.leave)} onClose={() => void editing.leave(true)}>
    <div class="hotkey-editor-dialog">
      {#if editing.draft.staged}<p class="staged-note">Not saved yet: the action needs a value.</p>{/if}
      {#key editing.hotkey}<HotkeyEditor {editing} draft={editing.draft} />{/key}
    </div>
  </WindowDialog>
{/if}

<style>
  .hotkey-editor-dialog { padding: 4px 8px 8px; }
  .staged-note { margin: 4px 8px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  /* In the window the editor needs no line over it. */
  .hotkey-editor-dialog :global(.shortcut-editor) { border-top: 0; }
</style>
