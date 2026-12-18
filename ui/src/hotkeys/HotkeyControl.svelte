<script lang="ts">
  // One hotkey assignment: a button that opens the recorder and a separate remove button in the same group.
  import Button from "@karatala/ui/UiButton.svelte";
  import IconButton from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import { hotkeyKeycaps, humanizeHotkey } from "../settings/hotkeys";

  let { hotkey, label, disabled = false, onAssign, onRemove }: { hotkey: string; label: string; disabled?: boolean; onAssign(trigger: HTMLElement): void; onRemove(trigger: HTMLElement): void } = $props();

  const keys = $derived(hotkeyKeycaps(hotkey));
  const readable = $derived(humanizeHotkey(hotkey));
</script>

<span class="hotkey-control" data-hotkey={hotkey || undefined}>
  <Button class="hotkey-assign" {disabled} aria-label={readable ? `${label}: ${readable}. Change hotkey` : `Assign hotkey to ${label}`} title={hotkey || undefined} onclick={event => onAssign(event.currentTarget)}>
    {#if keys.length}
      <span class="hotkey-keys" aria-hidden="true">
        {#each keys as key, idx (idx)}
          {#if key === "&"}<span class="hotkey-joiner">&amp;</span>{:else}<Keycap text={key} tone="gray" />{/if}
        {/each}
      </span>
    {:else}
      <span class="hotkey-empty">Assign hotkey</span>
    {/if}
  </Button>
  {#if hotkey}
    <IconButton variant="icon" filled={false} label={`Remove ${readable} from ${label}`} title="Remove hotkey" {disabled} class="hotkey-remove" onclick={event => onRemove(event.currentTarget)}>
      <Icon name="sharedControls.remove" size={14} />
    </IconButton>
  {/if}
</span>

<style>
  .hotkey-control { display: inline-flex; align-items: center; gap: 2px; max-width: 100%; }
  .hotkey-control :global(.hotkey-assign) { min-width: 0; max-width: 100%; }
  .hotkey-keys { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 3px; }
  .hotkey-joiner { color: var(--theme-workbench-muted); }
  .hotkey-empty { color: var(--theme-workbench-muted); }
</style>
