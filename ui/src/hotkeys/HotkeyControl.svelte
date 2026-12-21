<script lang="ts">
  // One hotkey assignment, drawn like UiHotkeyEditor of karatala-ts (UI_GUIDE: hotkey assignment): light keycaps joined by "+" on a flat chip,
  // a key press look on hover, "+ hotkey" when nothing is assigned, and a red cross that removes. A click on the keys opens the AHK recorder,
  // because Haribol hotkeys are recorded by AHK (see ui/AGENTS.md, Candidates for karatala-ts).
  import IconButton from "@karatala/ui/UiButton.svelte";
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import { hotkeyKeycaps, humanizeHotkey } from "../settings/hotkeys";

  let { hotkey, label, disabled = false, onAssign, onRemove }: { hotkey: string; label: string; disabled?: boolean; onAssign(trigger: HTMLElement): void; onRemove(trigger: HTMLElement): void } = $props();

  const keys = $derived(hotkeyKeycaps(hotkey));
  const readable = $derived(humanizeHotkey(hotkey));
  const CLOSE = "M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z";
</script>

<span class="hotkey-control" role="group" aria-label={label} data-hotkey={hotkey || undefined}>
  {#if keys.length}
    <span class="hotkey-binding">
      <button type="button" class="hotkey-key-button hotkey-assign" {disabled} aria-label={`${label}: ${readable}. Change hotkey`} title={hotkey} onclick={event => onAssign(event.currentTarget)}>
        {#each keys as key, idx (idx)}
          {#if idx && key !== "&" && keys[idx - 1] !== "&"}<span class="hotkey-plus" aria-hidden="true">+</span>{/if}
          {#if key === "&"}<span class="hotkey-plus" aria-hidden="true">&amp;</span>{:else}<Keycap text={key} tone="light" />{/if}
        {/each}
      </button>
      <IconButton variant="icon" filled={false} class="hotkey-action hotkey-remove" label={`Remove ${readable} from ${label}`} {disabled} onclick={event => onRemove(event.currentTarget)}>
        <svg viewBox="0 0 24 24" width="14" height="14" aria-hidden="true" fill="currentColor"><path d={CLOSE} /></svg>
      </IconButton>
    </span>
  {:else}
    <button type="button" class="hotkey-key-button hotkey-assign" {disabled} aria-label={`Assign hotkey to ${label}`} onclick={event => onAssign(event.currentTarget)}><Keycap text="+ hotkey" /></button>
  {/if}
</span>

<style>
  /* The same look as UiHotkeyEditor (vendor/shared/packages/ui/src/UiHotkeyEditor.svelte). */
  .hotkey-control { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 6px; min-width: 0; max-width: 100%; }
  .hotkey-binding { position: relative; isolation: isolate; display: inline-flex; align-items: center; gap: 3px; padding: 0 1px 6px 4px; }
  .hotkey-binding::before { position: absolute; inset: 4px 0 0; z-index: -1; border-radius: var(--karatala-radius-control, 4px); background: color-mix(in srgb, currentColor 9%, transparent); content: ""; }
  .hotkey-plus { color: var(--karatala-color-muted, var(--theme-workbench-muted)); font-size: var(--ui-font-small, 11px); }
  .hotkey-key-button { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 2px; min-width: 0; padding: 0 0 4px; border: none; color: inherit; background: transparent; cursor: pointer; }
  .hotkey-binding .hotkey-key-button { padding: 0; }
  .hotkey-key-button:disabled { cursor: default; opacity: .5; }
  .hotkey-key-button:focus-visible { outline: none; }
  .hotkey-key-button :global(.ui-keycap) { transition: transform 90ms ease-out, box-shadow 90ms ease-out; }
  .hotkey-key-button:focus-visible :global(.ui-keycap), .hotkey-key-button:hover:not(:disabled) :global(.ui-keycap) { transform: translateY(2px); box-shadow: 0 2px 0 var(--keycap-edge); }
  .hotkey-key-button:active:not(:disabled) :global(.ui-keycap) { transform: translateY(4px); box-shadow: none; }
  @media (prefers-reduced-motion: reduce) { .hotkey-key-button :global(.ui-keycap) { transition: none; } }
  .hotkey-control :global(.hotkey-action.hotkey-action.hotkey-action), .hotkey-control :global(.hotkey-action.hotkey-action.hotkey-action:is(:hover, :active, :focus, :disabled)) { position: relative; top: 5px; width: 20px; height: 20px; min-width: 20px; min-height: 20px; padding: 0; background: transparent; box-shadow: none; transform: none; color: var(--delete, #ff3b36); }
  .hotkey-control :global(.hotkey-action.hotkey-action.hotkey-action:hover:not(:disabled)) { filter: drop-shadow(0 0 4px color-mix(in srgb, currentColor 80%, transparent)); }
</style>
