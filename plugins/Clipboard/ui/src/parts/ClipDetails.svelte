<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { characterInfo, kindLabels, relativeTime, secretLabels, textChanges } from "../model/text";
  import ClipContent from "./ClipContent.svelte";
  import { icons } from "./icons";
  import SourceBadge from "./SourceBadge.svelte";

  // The full selected entry: actions, all content, edit (F4), note, groups and "Paste as". The right pane of the panel with two panes.
  let { model }: { model: ClipboardModel } = $props();
  let editing = $state(false);
  let draft = $state("");
  const clip = $derived(model.selected);
  const textual = $derived(clip && (clip.kind === "text" || clip.kind === "code" || clip.kind === "link"));
  const hidden = $derived(!!clip && model.isHidden(clip));

  $effect(() => { void model.selected?.id; editing = false; });

  export function startEdit(): void {
    if (!clip || !textual || hidden) return;
    draft = model.textOf(clip);
    editing = true;
  }

  export function isEditing(): boolean {
    return editing;
  }
</script>

<div class="clip-details">
  {#if clip}
    <div class="detail-head">
      <SourceBadge source={clip.source} icon={model.icons.get(clip.source.program)} size={24} />
      <div class="detail-title"><strong>{clip.sensitive ? secretLabels[clip.secret] ?? "Secret" : kindLabels[clip.kind]}</strong><span>{characterInfo(clip)} · {clip.source.name} · {relativeTime(clip.copiedAt, model.now)} · copied {clip.copyCount}×</span></div>
      {#if clip.sensitive}<Button variant="icon" filled={false} label={hidden ? "Show value" : "Hide value"} onclick={() => model.toggleRevealed(clip.id)}><Icon path={hidden ? icons.show : icons.hide} size={16} /></Button>{/if}
      <Button variant="icon" filled={false} label={clip.favorite ? "Remove from Favorites (Ctrl+D)" : "Add to Favorites (Ctrl+D)"} onclick={() => model.toggleFavorite(clip.id)}><Icon path={clip.favorite ? icons.favorite : icons.favoriteOff} size={16} /></Button>
      <Button variant="icon" filled={false} label={clip.pinned ? "Unpin (Ctrl+T)" : "Pin to top (Ctrl+T)"} onclick={() => model.togglePinned(clip.id)}><Icon path={clip.pinned ? icons.pinned : icons.pin} size={16} /></Button>
      <Button variant="icon" filled={false} label="Delete (Del)" onclick={() => model.remove(clip.id)}><Icon path={icons.remove} size={16} /></Button>
    </div>
    <div class="detail-body">
      {#if editing}
        <!-- svelte-ignore a11y_autofocus -->
        <textarea class="editor" style="width:100%;height:100%;resize:none;font-family:Cascadia Mono,Consolas,monospace;font-size:12px" bind:value={draft} autofocus spellcheck="false" aria-label="Entry text" onkeydown={event => { if (event.key === "Escape") { editing = false; event.stopPropagation(); } if (event.key === "Enter" && event.ctrlKey) { model.setText(clip.id, draft); editing = false; event.stopPropagation(); } }}></textarea>
      {:else}
        <ClipContent {clip} {model} full />
      {/if}
    </div>
    <label class="note-row"><Icon path={icons.note} size={14} /><input placeholder="Add a note (search finds it)" style="flex:1" value={clip.note ?? ""} onchange={event => model.setNote(clip.id, event.currentTarget.value)} onkeydown={event => event.stopPropagation()} /></label>
    <div class="groups">
      {#each model.groups as group (group.id)}
        <button type="button" class="group-toggle" aria-pressed={clip.groups.includes(group.id)} style:--tag-color={group.color} onclick={() => model.toggleGroup(clip.id, group.id)}>{group.name}</button>
      {/each}
    </div>
    {#if textual && !clip.sensitive}
      <div class="changes" aria-label="Paste as">
        <span class="changes-label">Paste as</span>
        {#each textChanges as change (change.id)}<Button flat title={change.example} onclick={() => model.paste(clip.id, change.id)}>{change.label}</Button>{/each}
      </div>
    {/if}
    {#if clip.kind === "image"}
      <div class="changes" aria-label="Open in">
        <span class="changes-label">Open in</span>
        {#each model.settings.editors as editor, idx}<Button flat onclick={() => model.openImage(clip.id, idx + 1)}>{editor}</Button>{/each}
        <Button flat onclick={() => model.openImage(clip.id, 0)}>Default program</Button>
        <Button flat onclick={() => model.saveImageAs(clip.id)}>Save as…</Button>
      </div>
    {/if}
    <div class="actions">
      {#if editing}
        <Button onclick={() => editing = false}>Cancel</Button>
        <Button tone="primary" onclick={() => { model.setText(clip.id, draft); editing = false; }}>Save (Ctrl+Enter)</Button>
      {:else}
        {#if textual && !hidden}<Button onclick={startEdit}>Edit (F4)</Button>{/if}
        {#if clip.kind === "image"}<Button onclick={() => model.editImage(clip.id)}>Edit (F4)</Button>{/if}
        <Button onclick={() => model.copy(clip.id)}>Copy</Button>
        <Button tone="primary" onclick={() => model.paste(clip.id)}>Paste (Enter)</Button>
      {/if}
    </div>
  {:else}
    <p class="empty">Select an entry.</p>
  {/if}
</div>

<style>
  .clip-details { display: flex; flex: 1; flex-direction: column; gap: 8px; min-width: 0; min-height: 0; }
  .detail-head { display: flex; align-items: center; gap: 4px; }
  .detail-title { display: flex; flex: 1; flex-direction: column; min-width: 0; margin-left: 6px; }
  .detail-title span { color: var(--karatala-color-muted); font-size: var(--ui-font-small); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .detail-body { flex: 1; min-height: 0; overflow: auto; padding: 10px; border-radius: 6px; background: var(--karatala-color-surface); }
  .detail-body:has(.editor) { padding: 0; background: transparent; }
  .note-row { display: flex; align-items: center; gap: 6px; color: var(--karatala-color-muted); }
  .groups { display: flex; flex-wrap: wrap; gap: 4px; }
  .group-toggle { padding: 2px 10px; border: 0; border-radius: 10px; background: transparent; color: var(--karatala-color-muted); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--tag-color) 60%, transparent); cursor: pointer; font-size: var(--ui-font-small); }
  .group-toggle[aria-pressed="true"] { background: color-mix(in srgb, var(--tag-color) 40%, transparent); color: var(--karatala-color-text); box-shadow: none; }
  .changes { display: flex; flex-wrap: wrap; align-items: center; gap: 4px; }
  .changes-label { margin-right: 4px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .changes :global(.ui-button) { height: 24px; padding: 0 8px; font-size: var(--ui-font-small); }
  .actions { display: flex; justify-content: flex-end; gap: 8px; }
  .empty { margin: 24px; text-align: center; color: var(--karatala-color-muted); }
</style>
