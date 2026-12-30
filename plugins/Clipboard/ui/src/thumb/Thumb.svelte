<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import { mdiClipboardTextOutline, mdiClose, mdiContentCopy, mdiContentSaveOutline, mdiDeleteOutline, mdiImageEditOutline, mdiOpenInNew } from "@mdi/js";
  import { onMount } from "svelte";
  import { listen, send, type ThumbCommand } from "./host.ts";

  // The small preview after a screenshot. The window never takes the focus, so the page has no keys: a click on the picture opens the editor, a button runs its command.
  // Haribol! chooses the commands (setting ThumbnailCommands) and hides the window.
  const commandIcons: Record<string, string> = { edit: mdiImageEditOutline, copy: mdiContentCopy, saveAs: mdiContentSaveOutline, panel: mdiClipboardTextOutline, delete: mdiDeleteOutline, close: mdiClose };
  let url = $state("");
  let commands = $state<ThumbCommand[]>([]);

  onMount(() => {
    listen(message => {
      if (message.type === "show") { url = message.url; commands = message.commands; }
      else { url = ""; commands = []; }
    });
    send({ type: "ready" });
  });
</script>

<div class="thumb">
  <button type="button" class="picture" title="Edit" aria-label="Edit the screenshot" onclick={() => send({ type: "command", id: "edit" })}>
    {#if url}<img src={url} alt="" draggable="false" />{/if}
  </button>
  {#if commands.length}
    <div class="commands">
      {#each commands as command (command.id)}
        <Button variant="icon" filled={false} label={command.label} tone={command.id === "delete" ? "danger" : "default"} onclick={() => send({ type: "command", id: command.id })}><Icon path={commandIcons[command.id] ?? mdiOpenInNew} size={17} /></Button>
      {/each}
    </div>
  {/if}
</div>

<style>
  .thumb { display: flex; flex-direction: column; gap: 6px; height: 100vh; padding: 8px; background: var(--karatala-color-surface); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--karatala-color-text) 22%, transparent); }
  .picture { display: grid; place-items: center; flex: 1; min-height: 0; padding: 0; border: 0; border-radius: 4px; background: var(--karatala-color-background); cursor: pointer; overflow: hidden; }
  .picture:hover { box-shadow: 0 0 0 2px var(--karatala-color-accent); }
  img { max-width: 100%; max-height: 100%; object-fit: contain; }
  .commands { display: flex; justify-content: center; gap: 4px; flex: none; }
</style>
