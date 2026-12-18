<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import WindowTitleBar from "@karatala/ui/UiWindowTitleBar.svelte";
  import { onMount } from "svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { characterInfo, firstLine, kindLabels, maskedText, relativeTime, textChanges } from "../model/text";
  import type { KindFilter } from "../model/types";
  import ClipContent from "../parts/ClipContent.svelte";
  import ClipMenu from "../parts/ClipMenu.svelte";
  import { icons, kindIcons } from "../parts/icons";
  import { handleClipKey } from "../parts/keys";
  import { menuAtClip, menuAtPointer, scrollToClip, type MenuState } from "../parts/panel";
  import SearchBox from "../parts/SearchBox.svelte";
  import SourceBadge from "../parts/SourceBadge.svelte";

  // Variant C, "Two panes" (KoMandir style, with the editor of Rememory): a window with a compact list on the left
  // and the full entry on the right. The right pane edits text and note, pastes with a case change and sets groups.
  let { model }: { model: ClipboardModel } = $props();
  let search = $state<HTMLInputElement>();
  let list = $state<HTMLElement>();
  let menu = $state<MenuState | null>(null);
  let editing = $state(false);
  let draft = $state("");
  const menuClip = $derived(menu ? model.clips.find(clip => clip.id === menu?.clipId) : undefined);
  const clip = $derived(model.selected);
  const textual = $derived(clip && (clip.kind === "text" || clip.kind === "code" || clip.kind === "link"));
  const kindOptions: { value: KindFilter; label: string; text: string }[] = [{ value: "all", label: "All types", text: "All" }, ...(["text", "link", "image", "file", "color", "code"] as const).map(kind => ({ value: kind, label: kindLabels[kind], text: kindLabels[kind] }))];
  const collections = $derived([{ id: "all", name: "History" }, { id: "favorites", name: "Favorites" }, { id: "pinned", name: "Pinned" }, ...model.groups]);

  onMount(() => search?.focus());
  $effect(() => scrollToClip(list, model.selected?.id));
  $effect(() => { void model.selected?.id; editing = false; });

  function onKey(event: KeyboardEvent): void {
    if (menu || editing || event.target instanceof HTMLTextAreaElement) return;
    if (event.key === "F4" && textual && clip) { startEdit(); event.preventDefault(); return; }
    if (handleClipKey(model, event, { focusSearch: () => search?.focus(), openMenu: () => menu = menuAtClip(list, model.selected?.id) })) event.preventDefault();
  }

  function startEdit(): void {
    if (!clip) return;
    draft = clip.text;
    editing = true;
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="commander-variant" onkeydown={onKey}>
  <WindowTitleBar>
    {#snippet heading()}<span class="window-title">Clipboard</span>{/snippet}
    {#snippet center()}<div class="title-search"><SearchBox {model} bind:input={search} /></div>{/snippet}
    <Button variant="icon" filled={false} active={model.paused} label={model.paused ? "Resume capture" : "Pause capture"} onclick={() => model.togglePaused()}><Icon path={model.paused ? icons.resume : icons.pause} size={16} /></Button>
    <Button variant="icon" filled={false} active={model.windowPinned} label="Keep window open (Ctrl+P)" onclick={() => model.windowPinned = !model.windowPinned}><Icon path={model.windowPinned ? icons.pinned : icons.pin} size={16} /></Button>
    <Button variant="icon" tone="close" label="Close" onclick={() => model.status = "Esc closes the window."}><Icon path={icons.close} size={16} /></Button>
  </WindowTitleBar>

  <div class="body">
    <nav class="collections" aria-label="Collections">
      {#each collections as entry (entry.id)}
        <button type="button" class="collection" aria-current={model.collection === entry.id ? "page" : undefined} onclick={() => model.setCollection(entry.id)}>
          {#if "color" in entry}<span class="dot" style:background={entry.color}></span>{/if}
          <span class="collection-name">{entry.name}</span><span class="count">{model.countIn(entry.id)}</span>
        </button>
      {/each}
      {#if model.paused}<div class="paused">Capture paused</div>{/if}
    </nav>

    <section class="list-pane">
      <div class="kinds"><SegmentedControl label="Type" value={model.kind} options={kindOptions} onChange={value => model.setKind(value)} /></div>
      <div class="rows" bind:this={list} role="listbox" aria-label="Clipboard history">
        {#each model.visible as entry, idx (entry.id)}
          <div class="row" data-clip-id={entry.id} role="option" tabindex="-1" aria-selected={clip?.id === entry.id}
            onclick={() => model.select(entry.id)} ondblclick={() => model.paste(entry.id)} oncontextmenu={event => { event.preventDefault(); model.select(entry.id); menu = menuAtPointer(entry.id, event); }} onkeydown={() => {}}>
            <span class="row-number">{idx < 9 ? idx + 1 : ""}</span>
            {#if entry.kind === "color" && !entry.sensitive}<span class="row-swatch" style:background={entry.text}></span>{:else}<Icon path={kindIcons[entry.kind]} size={15} />{/if}
            <span class="row-text" class:muted={entry.sensitive && !model.revealed.has(entry.id)}>{entry.sensitive && !model.revealed.has(entry.id) ? maskedText(entry) : firstLine(entry)}</span>
            {#if entry.pinned}<Icon path={icons.pinned} size={13} label="Pinned" />{/if}
            {#if entry.favorite}<span class="star"><Icon path={icons.favorite} size={13} label="Favorite" /></span>{/if}
            <span class="row-time">{relativeTime(entry.copiedAt, model.now)}</span>
          </div>
        {:else}
          <p class="empty">No entries.</p>
        {/each}
      </div>
    </section>

    <section class="detail-pane" aria-label="Entry details">
      {#if clip}
        <div class="detail-head">
          <SourceBadge source={clip.source} size={24} />
          <div class="detail-title"><strong>{kindLabels[clip.kind]}</strong><span>{characterInfo(clip)} · {clip.source.name} · {relativeTime(clip.copiedAt, model.now)} · copied {clip.copyCount}×</span></div>
          {#if clip.sensitive}<Button variant="icon" filled={false} label={model.revealed.has(clip.id) ? "Hide value" : "Show value"} onclick={() => model.toggleRevealed(clip.id)}><Icon path={model.revealed.has(clip.id) ? icons.hide : icons.show} size={16} /></Button>{/if}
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
        {#if textual}
          <div class="changes" aria-label="Paste as">
            <span class="changes-label">Paste as</span>
            {#each textChanges as change (change.id)}<Button flat title={change.example} onclick={() => model.paste(clip.id, change.id)}>{change.label}</Button>{/each}
          </div>
        {/if}
        <div class="actions">
          {#if editing}
            <Button onclick={() => editing = false}>Cancel</Button>
            <Button tone="primary" onclick={() => { model.setText(clip.id, draft); editing = false; }}>Save (Ctrl+Enter)</Button>
          {:else}
            {#if textual}<Button onclick={startEdit}>Edit (F4)</Button>{/if}
            <Button onclick={() => model.copy(clip.id)}>Copy</Button>
            <Button tone="primary" onclick={() => model.paste(clip.id)}>Paste (Enter)</Button>
          {/if}
        </div>
      {:else}
        <p class="empty">Select an entry.</p>
      {/if}
    </section>
  </div>
</div>

{#if menu && menuClip}
  <ClipMenu {model} clip={menuClip} left={menu.left} top={menu.top} onClose={() => { menu = null; search?.focus(); }} onEdit={() => startEdit()} />
{/if}

<style>
  .commander-variant { display: flex; flex-direction: column; width: min(980px, 100%); height: min(600px, 100%); border-radius: 8px; background: var(--theme-workbench-background); box-shadow: 0 16px 50px rgb(0 0 0 / 50%); overflow: hidden; }
  .window-title { padding-left: 8px; font-weight: var(--ui-weight-strong); white-space: nowrap; }
  .title-search { display: flex; width: min(360px, 40vw); }
  .body { display: grid; grid-template-columns: 150px minmax(0, 1fr) minmax(0, 1.1fr); flex: 1; min-height: 0; }
  .collections { display: flex; flex-direction: column; gap: 2px; min-height: 0; padding: 8px; overflow: auto; }
  .collection { display: flex; align-items: center; gap: 7px; padding: 6px 8px; border: 0; border-radius: var(--karatala-radius-control, 6px); background: transparent; color: var(--theme-workbench-foreground); text-align: left; cursor: pointer; }
  .collection:hover { background: var(--theme-workbench-hover); }
  .collection[aria-current="page"] { color: var(--theme-workbench-accent); background: color-mix(in srgb, var(--theme-workbench-accent) 16%, var(--theme-workbench-raised)); }
  .collection-name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .count { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .dot { width: 9px; height: 9px; border-radius: 50%; flex: none; }
  .paused { margin-top: 8px; padding: 4px 8px; border-radius: 5px; background: color-mix(in srgb, var(--theme-status-changed) 22%, transparent); color: var(--theme-status-changed); font-size: var(--ui-font-small); }
  .list-pane { display: flex; flex-direction: column; min-width: 0; min-height: 0; background: var(--theme-workbench-surface); }
  .kinds { padding: 8px; overflow-x: auto; }
  .rows { flex: 1; min-height: 0; overflow-y: auto; }
  .row { display: flex; align-items: center; gap: 7px; height: 28px; padding: 0 10px 0 4px; cursor: default; outline: 0; }
  .row:hover { background: var(--theme-workbench-hover); }
  .row[aria-selected="true"] { background: var(--theme-list-selectionBackground); color: var(--theme-list-selectionForeground); }
  .row[aria-selected="true"] .row-time { color: inherit; }
  .row-number { width: 14px; text-align: right; color: var(--theme-workbench-muted); font-size: 11px; }
  .row[aria-selected="true"] .row-number { color: inherit; }
  .row-swatch { width: 15px; height: 15px; border-radius: 3px; flex: none; }
  .row-text { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .row-text.muted { letter-spacing: 2px; opacity: 0.6; }
  .row-time { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); white-space: nowrap; }
  .star { display: inline-flex; color: #ffb22e; }
  .detail-pane { display: flex; flex-direction: column; gap: 8px; min-width: 0; min-height: 0; padding: 10px 14px 12px; }
  .detail-head { display: flex; align-items: center; gap: 4px; }
  .detail-title { display: flex; flex: 1; flex-direction: column; min-width: 0; margin-left: 6px; }
  .detail-title span { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .detail-body { flex: 1; min-height: 0; overflow: auto; padding: 10px; border-radius: 6px; background: var(--theme-workbench-surface); }
  .detail-body:has(.editor) { padding: 0; background: transparent; }
  .note-row { display: flex; align-items: center; gap: 6px; color: var(--theme-workbench-muted); }
  .groups { display: flex; flex-wrap: wrap; gap: 4px; }
  .group-toggle { padding: 2px 10px; border: 0; border-radius: 10px; background: transparent; color: var(--theme-workbench-muted); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--tag-color) 60%, transparent); cursor: pointer; font-size: var(--ui-font-small); }
  .group-toggle[aria-pressed="true"] { background: color-mix(in srgb, var(--tag-color) 40%, transparent); color: var(--theme-workbench-foreground); box-shadow: none; }
  .changes { display: flex; flex-wrap: wrap; align-items: center; gap: 4px; }
  .changes-label { margin-right: 4px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .changes :global(.ui-button) { height: 24px; padding: 0 8px; font-size: var(--ui-font-small); }
  .actions { display: flex; justify-content: flex-end; gap: 8px; }
  .empty { margin: 24px; text-align: center; color: var(--theme-workbench-muted); }
</style>
