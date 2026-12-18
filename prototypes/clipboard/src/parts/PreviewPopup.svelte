<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { characterInfo, kindLabels, relativeTime } from "../model/text";
  import ClipContent from "./ClipContent.svelte";
  import { icons } from "./icons";
  import SourceBadge from "./SourceBadge.svelte";

  // Space preview (EcoPaste): the full entry over the list. Arrow keys still move the selection under it.
  // `side` puts it next to the panel, as a popover; without it the preview covers the panel.
  let { model, side }: { model: ClipboardModel; side?: "left" | "right" | "top" } = $props();
  const clip = $derived(model.selected);
</script>

{#if model.previewOpen && clip}
  <div class="preview" class:left={side === "left"} class:right={side === "right"} class:top={side === "top"} role="dialog" aria-label="Preview">
    <div class="preview-head">
      <SourceBadge source={clip.source} size={22} />
      <span class="preview-title">{kindLabels[clip.kind]} · {characterInfo(clip)} · {clip.source.name} · {relativeTime(clip.copiedAt, model.now)}</span>
      <Button variant="icon" tone="close" label="Close preview" onclick={() => model.previewOpen = false}><Icon path={icons.close} size={16} /></Button>
    </div>
    <div class="preview-body"><ClipContent {clip} {model} full /></div>
    {#if clip.note}<div class="preview-note"><Icon path={icons.note} size={14} />{clip.note}</div>{/if}
  </div>
{/if}

<style>
  .preview { position: absolute; inset: 12px; z-index: 20; display: flex; flex-direction: column; border-radius: var(--karatala-radius-popup, 8px); background: var(--theme-workbench-raised); box-shadow: 0 10px 30px rgb(0 0 0 / 45%); }
  .preview.left, .preview.right { inset: 40px auto auto auto; width: 440px; max-height: min(520px, calc(100% - 60px)); }
  .preview.left { right: calc(100% + 12px); }
  .preview.right { left: calc(100% + 12px); }
  .preview.top { inset: auto auto calc(100% + 12px) 50%; width: 560px; max-height: 420px; transform: translateX(-50%); }
  .preview-head { display: flex; align-items: center; gap: 8px; padding: 6px 6px 6px 10px; }
  .preview-title { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .preview-body { flex: 1; min-height: 0; overflow: auto; padding: 4px 12px 12px; }
  .preview-note { display: flex; align-items: center; gap: 6px; padding: 8px 12px; color: var(--theme-workbench-muted); }
</style>
