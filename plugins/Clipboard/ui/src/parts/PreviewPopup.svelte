<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import WindowIcon from "@karatala/ui/UiWindowIcon.svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { characterInfo, kindLabels, relativeTime } from "../model/text";
  import ClipContent from "./ClipContent.svelte";
  import { icons } from "./icons";
  import SourceBadge from "./SourceBadge.svelte";

  // Space preview: the full entry over the list. Arrow keys still move the selection under it.
  let { model }: { model: ClipboardModel } = $props();
  const clip = $derived(model.selected);
</script>

{#if model.previewOpen && clip}
  <div class="preview" role="dialog" aria-label="Preview">
    <div class="preview-head">
      <SourceBadge source={clip.source} icon={model.icons.get(clip.source.program)} size={22} />
      <span class="preview-title">{kindLabels[clip.kind]} · {characterInfo(clip)} · {clip.source.name} · {relativeTime(clip.copiedAt, model.now)}</span>
      <Button variant="icon" tone="close" filled={false} label="Close preview" onclick={() => model.previewOpen = false}><WindowIcon name="close" /></Button>
    </div>
    <div class="preview-body"><ClipContent {clip} {model} full /></div>
    {#if clip.note}<div class="preview-note"><Icon path={icons.note} size={14} />{clip.note}</div>{/if}
  </div>
{/if}

<style>
  .preview { position: absolute; inset: 12px; z-index: 20; display: flex; flex-direction: column; border-radius: var(--karatala-radius-popup, 8px); background: var(--karatala-color-surface); box-shadow: 0 10px 30px rgb(0 0 0 / 45%); }
  .preview-head { display: flex; align-items: center; gap: 8px; padding: 6px 6px 6px 10px; }
  /* The close cross as in the shared popup header: red, no surface, and it glows on hover. */
  .preview-head :global(.ui-button.ui-button.ui-button.ui-close-button), .preview-head :global(.ui-button.ui-button.ui-button.ui-close-button:is(:hover, :active, :focus)) { background: transparent; box-shadow: none; transform: none; }
  .preview-head :global(.ui-button.ui-button.ui-button.ui-close-button:hover:not(:disabled)) { filter: drop-shadow(0 0 4px color-mix(in srgb, currentColor 80%, transparent)); }
  .preview-title { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .preview-body { flex: 1; min-height: 0; overflow: auto; padding: 4px 12px 12px; }
  .preview-note { display: flex; align-items: center; gap: 6px; padding: 8px 12px; color: var(--karatala-color-muted); }
</style>
