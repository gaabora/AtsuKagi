<script lang="ts">
  import Icon from "@karatala/ui/UiIcon.svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { fileName, maskedText } from "../model/text";
  import type { Clip } from "../model/types";
  import { icons, kindIcons } from "./icons";

  // The body of one entry. `lines` limits text height; `full` shows all text (preview pane).
  let { clip, model, lines = 3, full = false, imageHeight = 96 }: { clip: Clip; model: ClipboardModel; lines?: number; full?: boolean; imageHeight?: number } = $props();
  const hidden = $derived(clip.sensitive && !model.revealed.has(clip.id));
</script>

{#if hidden}
  <span class="masked"><Icon path={icons.lock} size={14} />{maskedText(clip)}</span>
{:else if clip.kind === "image"}
  <img class="image" src={clip.image} alt={clip.text} style:max-height={full ? "none" : `${imageHeight}px`} draggable="false" />
{:else if clip.kind === "color"}
  <span class="color"><span class="swatch" style:background={clip.text}></span><code>{clip.text}</code></span>
{:else if clip.kind === "file"}
  <span class="files">
    {#each clip.text.split("\n").slice(0, full ? undefined : lines) as path}
      <span class="file" title={path}><Icon path={kindIcons.file} size={14} /><span class="file-name">{fileName(path)}</span>{#if full}<span class="file-path">{path}</span>{/if}</span>
    {/each}
  </span>
{:else if clip.kind === "link"}
  <span class="text link" style:-webkit-line-clamp={full ? "none" : lines}>{clip.text}</span>
{:else}
  <span class="text" class:code={clip.kind === "code"} style:-webkit-line-clamp={full ? "none" : lines}>{clip.text}</span>
{/if}

<style>
  .text { display: -webkit-box; -webkit-box-orient: vertical; overflow: hidden; white-space: pre-wrap; overflow-wrap: anywhere; }
  .code { font-family: "Cascadia Mono", Consolas, monospace; font-size: 12px; }
  .link { color: var(--theme-workbench-accent); }
  .masked { display: inline-flex; align-items: center; gap: 6px; color: var(--theme-workbench-muted); letter-spacing: 2px; }
  .image { display: block; max-width: 100%; border-radius: 4px; object-fit: contain; }
  .color { display: inline-flex; align-items: center; gap: 8px; }
  .swatch { width: 22px; height: 22px; border-radius: 5px; box-shadow: inset 0 0 0 1px rgb(127 127 127 / 40%); }
  .files { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
  .file { display: flex; align-items: center; gap: 6px; min-width: 0; }
  .file-name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .file-path { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
</style>
