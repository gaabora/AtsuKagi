<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { onMount } from "svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { characterInfo, kindLabels, relativeTime } from "../model/text";
  import type { KindFilter } from "../model/types";
  import ClipContent from "../parts/ClipContent.svelte";
  import ClipMenu from "../parts/ClipMenu.svelte";
  import { icons, kindIcons } from "../parts/icons";
  import { handleClipKey, shortcutList } from "../parts/keys";
  import { menuAtClip, menuAtPointer, scrollToClip, type MenuState } from "../parts/panel";
  import PreviewPopup from "../parts/PreviewPopup.svelte";
  import SearchBox from "../parts/SearchBox.svelte";
  import SourceBadge from "../parts/SourceBadge.svelte";

  // Variant A, "Popup at cursor" (idea from EcoPaste): a small card list that opens at the mouse or the text caret.
  // Groups are chips above the panel; the search box has focus all the time and arrow keys move the selection.
  let { model }: { model: ClipboardModel } = $props();
  let search = $state<HTMLInputElement>();
  let list = $state<HTMLElement>();
  let menu = $state<MenuState | null>(null);
  let showFilter = $state(false);
  let showKeys = $state(false);
  let newGroup = $state<string | null>(null);
  const menuClip = $derived(menu ? model.clips.find(clip => clip.id === menu?.clipId) : undefined);
  const kindOptions: { value: KindFilter; label: string }[] = [{ value: "all", label: "All" }, ...(["text", "link", "image", "file", "color", "code"] as const).map(kind => ({ value: kind, label: kindLabels[kind] }))];

  onMount(() => search?.focus());
  $effect(() => scrollToClip(list, model.selected?.id));

  function onKey(event: KeyboardEvent): void {
    if (menu || newGroup !== null) return;
    if (handleClipKey(model, event, { focusSearch: () => search?.focus(), openMenu: () => menu = menuAtClip(list, model.selected?.id) })) event.preventDefault();
  }

  function addGroup(): void {
    if (newGroup?.trim()) model.addGroup(newGroup.trim());
    newGroup = null;
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="popup-variant" onkeydown={onKey}>
  <div class="chips" role="tablist" aria-label="Groups">
    {#each [{ id: "all", name: "All", color: "#9aa0a6" }, { id: "favorites", name: "Favorites", color: "#ef7272" }, ...model.groups] as group (group.id)}
      <button type="button" role="tab" class="chip" aria-selected={model.collection === group.id} onclick={() => model.setCollection(group.id)}><span class="dot" style:background={group.color}></span>{group.name}</button>
    {/each}
    {#if newGroup === null}
      <Button variant="icon" filled={false} label="New group" onclick={() => newGroup = ""}><Icon path={icons.add} size={16} /></Button>
    {:else}
      <!-- svelte-ignore a11y_autofocus -->
      <input style="width:110px" placeholder="Group name" aria-label="New group name" bind:value={newGroup} autofocus onkeydown={event => { if (event.key === "Enter") addGroup(); if (event.key === "Escape") newGroup = null; event.stopPropagation(); }} onblur={addGroup} />
    {/if}
  </div>

  <div class="panel">
    <div class="head">
      <SearchBox {model} bind:input={search} />
      <Button variant="icon" filled={false} active={showFilter || model.kind !== "all"} label="Filter by type" onclick={() => showFilter = !showFilter}><Icon path={icons.filter} size={16} /></Button>
      <Button variant="icon" filled={false} active={model.paused} label={model.paused ? "Resume capture" : "Pause capture"} onclick={() => model.togglePaused()}><Icon path={model.paused ? icons.resume : icons.pause} size={16} /></Button>
      <Button variant="icon" filled={false} label="Delete all but favorites and pinned" onclick={() => model.clearUnprotected()}><Icon path={icons.remove} size={16} /></Button>
      <Button variant="icon" filled={false} active={model.windowPinned} label="Keep panel open (Ctrl+P)" onclick={() => model.windowPinned = !model.windowPinned}><Icon path={model.windowPinned ? icons.pinned : icons.pin} size={16} /></Button>
    </div>
    {#if showFilter}
      <div class="filter"><SegmentedControl label="Type" value={model.kind} options={kindOptions} onChange={value => model.setKind(value)} /></div>
    {/if}
    {#if model.paused}<div class="paused">Capture is paused</div>{/if}

    <div class="list" bind:this={list} role="listbox" aria-label="Clipboard history">
      {#each model.visible as clip, idx (clip.id)}
        <div class="card" data-clip-id={clip.id} role="option" tabindex="-1" aria-selected={model.selected?.id === clip.id}
          onclick={() => model.select(clip.id)} ondblclick={() => model.paste(clip.id)} oncontextmenu={event => { event.preventDefault(); model.select(clip.id); menu = menuAtPointer(clip.id, event); }} onkeydown={() => {}}>
          <SourceBadge source={clip.source} />
          <div class="card-body">
            {#if clip.note}<div class="note">{clip.note}</div>{/if}
            <div class="content"><ClipContent {clip} {model} lines={3} /></div>
            <div class="meta">
              <Icon path={kindIcons[clip.kind]} size={12} /> {kindLabels[clip.kind]} · {characterInfo(clip)} · {relativeTime(clip.copiedAt, model.now)}
              {#if clip.copyCount > 1}<span title="Copied this many times"> · ×{clip.copyCount}</span>{/if}
            </div>
          </div>
          <div class="marks">
            {#if idx < 9}<span class="number" title={`Ctrl+${idx + 1}`}>{idx + 1}</span>{/if}
            {#if clip.pinned}<Icon path={icons.pinned} size={14} label="Pinned" />{/if}
            {#if clip.favorite}<span class="star"><Icon path={icons.favorite} size={14} label="Favorite" /></span>{/if}
          </div>
        </div>
      {:else}
        <p class="empty">{model.query ? `Nothing found for "${model.query}".` : "Copy something, and it will show here."}</p>
      {/each}
    </div>

    <div class="foot">
      <span>Items: {model.visible.length}</span>
      <Button variant="icon" filled={false} active={showKeys} label="Keyboard shortcuts" onclick={() => showKeys = !showKeys}><Icon path={icons.keyboard} size={16} /></Button>
    </div>
    {#if showKeys}
      <div class="keys" role="dialog" aria-label="Keyboard shortcuts">
        {#each shortcutList as entry}<span class="key">{entry.keys}</span><span>{entry.action}</span>{/each}
      </div>
    {/if}
  </div>
  <PreviewPopup {model} side="right" />
</div>

{#if menu && menuClip}
  <ClipMenu {model} clip={menuClip} left={menu.left} top={menu.top} onClose={() => { menu = null; search?.focus(); }} />
{/if}

<style>
  .popup-variant { position: relative; display: flex; flex-direction: column; gap: 8px; width: 380px; height: 100%; }
  .chips { display: flex; align-items: center; gap: 4px; padding: 5px; border-radius: 18px; background: var(--theme-workbench-surface); box-shadow: 0 6px 20px rgb(0 0 0 / 35%); overflow-x: auto; scrollbar-width: none; }
  .chip { display: inline-flex; align-items: center; gap: 6px; flex: none; height: 28px; padding: 0 11px; border: 0; border-radius: 14px; background: transparent; color: var(--theme-workbench-foreground); cursor: pointer; }
  .chip:hover { background: var(--theme-workbench-hover); }
  .chip[aria-selected="true"] { background: var(--theme-workbench-raised); font-weight: var(--ui-weight-strong); }
  .dot { width: 9px; height: 9px; border-radius: 50%; }
  .panel { position: relative; display: flex; flex: 1; flex-direction: column; min-height: 0; border-radius: 14px; background: var(--theme-workbench-surface); box-shadow: 0 10px 30px rgb(0 0 0 / 40%); overflow: hidden; }
  .head { display: flex; align-items: center; gap: 2px; padding: 10px 8px 6px 10px; }
  .filter { padding: 0 10px 6px; overflow-x: auto; }
  .paused { margin: 0 10px 6px; padding: 4px 8px; border-radius: 5px; background: color-mix(in srgb, var(--theme-status-changed) 22%, transparent); color: var(--theme-status-changed); font-size: var(--ui-font-small); }
  .list { flex: 1; min-height: 0; overflow-y: auto; padding: 2px 8px 8px; display: flex; flex-direction: column; gap: 6px; }
  .card { display: flex; gap: 10px; padding: 9px 10px; border-radius: 9px; background: var(--theme-workbench-raised); cursor: default; outline: 0; }
  .card:hover { background: var(--theme-workbench-hover); }
  .card[aria-selected="true"] { background: var(--theme-list-selectionBackground); color: var(--theme-list-selectionForeground); }
  .card[aria-selected="true"] .meta, .card[aria-selected="true"] .note { color: inherit; opacity: 0.8; }
  .card[aria-selected="true"] :global(.link) { color: inherit; }
  .card-body { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 3px; }
  .note { font-weight: var(--ui-weight-strong); }
  .meta { display: flex; align-items: center; gap: 3px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .marks { display: flex; flex-direction: column; align-items: center; gap: 4px; }
  .number { min-width: 16px; padding: 0 3px; border-radius: 3px; text-align: center; font-size: 11px; opacity: 0.6; box-shadow: inset 0 0 0 1px currentColor; }
  .star { color: #ffb22e; display: inline-flex; }
  .empty { margin: 24px 8px; text-align: center; color: var(--theme-workbench-muted); }
  .foot { display: flex; align-items: center; justify-content: space-between; padding: 4px 8px 6px 14px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .keys { position: absolute; right: 10px; bottom: 40px; z-index: 10; display: grid; grid-template-columns: auto auto; gap: 4px 12px; padding: 10px 12px; border-radius: 8px; background: var(--theme-workbench-raised); box-shadow: 0 8px 24px rgb(0 0 0 / 45%); font-size: var(--ui-font-small); }
  .key { font-weight: var(--ui-weight-strong); white-space: nowrap; }
</style>
