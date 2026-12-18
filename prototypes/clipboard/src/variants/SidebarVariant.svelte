<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import { onMount } from "svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { characterInfo, relativeTime } from "../model/text";
  import type { KindFilter } from "../model/types";
  import ClipContent from "../parts/ClipContent.svelte";
  import ClipMenu from "../parts/ClipMenu.svelte";
  import { icons, kindIcons } from "../parts/icons";
  import { handleClipKey } from "../parts/keys";
  import { menuAtClip, menuAtPointer, scrollToClip, type MenuState } from "../parts/panel";
  import PreviewPopup from "../parts/PreviewPopup.svelte";
  import SearchBox from "../parts/SearchBox.svelte";
  import SourceBadge from "../parts/SourceBadge.svelte";

  // Variant B, "Side panel at the screen edge" (idea from Rememory): a tall panel at the right edge with a rail of tabs.
  // The rail has Home, Favorites, type tabs and tags. Tags are colored chips on the cards. A selection mode works on many entries.
  let { model }: { model: ClipboardModel } = $props();
  let search = $state<HTMLInputElement>();
  let list = $state<HTMLElement>();
  let menu = $state<MenuState | null>(null);
  const menuClip = $derived(menu ? model.clips.find(clip => clip.id === menu?.clipId) : undefined);

  type Tab = { id: string; label: string; icon?: string; color?: string; collection: string; kind: KindFilter };
  const tabs = $derived<Tab[]>([
    { id: "home", label: "Home", icon: icons.home, collection: "all", kind: "all" },
    { id: "favorites", label: "Favorites", icon: icons.favoriteOff, collection: "favorites", kind: "all" },
    { id: "images", label: "Images", icon: kindIcons.image, collection: "all", kind: "image" },
    { id: "links", label: "Links", icon: kindIcons.link, collection: "all", kind: "link" },
    { id: "files", label: "Files", icon: kindIcons.file, collection: "all", kind: "file" },
    { id: "code", label: "Code", icon: kindIcons.code, collection: "all", kind: "code" },
    ...model.groups.map(group => ({ id: group.id, label: group.name, color: group.color, collection: group.id, kind: "all" as KindFilter })),
  ]);
  const activeTab = $derived(tabs.find(tab => tab.collection === model.collection && tab.kind === model.kind) ?? tabs[0]);

  onMount(() => search?.focus());
  $effect(() => scrollToClip(list, model.selected?.id));

  function openTab(tab: Tab): void {
    model.setCollection(tab.collection);
    model.setKind(tab.kind);
  }

  function onKey(event: KeyboardEvent): void {
    if (menu) return;
    if (handleClipKey(model, event, { focusSearch: () => search?.focus(), openMenu: () => menu = menuAtClip(list, model.selected?.id) })) event.preventDefault();
  }

  function onCardClick(id: string, event: MouseEvent): void {
    if (model.selectionMode || event.ctrlKey) { if (!model.selectionMode) model.setSelectionMode(true); model.toggleMarked(id); }
    model.select(id);
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="sidebar-variant" onkeydown={onKey}>
  <nav class="rail" aria-label="Tabs">
    {#each tabs as tab (tab.id)}
      <Button variant="icon" filled={false} label={tab.label} active={activeTab.id === tab.id} class="rail-button" onclick={() => openTab(tab)}>
        {#if tab.icon}<Icon path={tab.icon} size={18} />{:else}<span class="tag-dot" style:background={tab.color}></span>{/if}
      </Button>
    {/each}
    <span class="rail-space"></span>
    <Button variant="icon" filled={false} label={model.paused ? "Resume capture" : "Pause capture"} active={model.paused} onclick={() => model.togglePaused()}><Icon path={model.paused ? icons.resume : icons.pause} size={18} /></Button>
    <Button variant="icon" filled={false} label="Settings" onclick={() => model.status = "Settings open in the Haribol! settings window, on the Clipboard plugin page."}><Icon path={icons.settings} size={18} /></Button>
  </nav>

  <div class="main">
    <div class="title-row">
      <h2>{activeTab.label}</h2>
      <Button variant="icon" filled={false} active={model.windowPinned} label="Keep panel open (Ctrl+P)" onclick={() => model.windowPinned = !model.windowPinned}><Icon path={model.windowPinned ? icons.pinned : icons.pin} size={16} /></Button>
      <Button variant="icon" tone="close" label="Close panel" onclick={() => model.status = "Esc or a click outside closes the panel."}><Icon path={icons.close} size={16} /></Button>
    </div>
    <div class="search-row">
      <SearchBox {model} bind:input={search} placeholder="Search" />
      <Button variant="icon" active={model.selectionMode} label="Select many" onclick={() => model.setSelectionMode(!model.selectionMode)}><Icon path={icons.selectMany} size={16} /></Button>
    </div>
    {#if model.paused}<div class="paused">Saving clipboard data is paused</div>{/if}

    <div class="list" bind:this={list} role="listbox" aria-label="Clipboard history" aria-multiselectable={model.selectionMode}>
      {#each model.visible as clip (clip.id)}
        {@const marked = model.marked.has(clip.id)}
        <div class="card" data-clip-id={clip.id} role="option" tabindex="-1" aria-selected={model.selectionMode ? marked : model.selected?.id === clip.id} class:current={model.selected?.id === clip.id} class:selecting={model.selectionMode}
          onclick={event => onCardClick(clip.id, event)} ondblclick={() => !model.selectionMode && model.paste(clip.id)} oncontextmenu={event => { event.preventDefault(); model.select(clip.id); menu = menuAtPointer(clip.id, event); }} onkeydown={() => {}}>
          {#if model.selectionMode}<span class="checkbox" class:checked={marked} aria-hidden="true">{marked ? "✓" : ""}</span>{/if}
          <div class="content"><ClipContent {clip} {model} lines={4} imageHeight={150} /></div>
          {#if clip.groups.length || clip.note}
            <div class="tags">
              {#each clip.groups as groupId}{@const group = model.group(groupId)}{#if group}<span class="tag" style:--tag-color={group.color}>{group.name}</span>{/if}{/each}
              {#if clip.note}<span class="tag note"><Icon path={icons.note} size={12} />{clip.note}</span>{/if}
            </div>
          {/if}
          <div class="meta">
            <span>{characterInfo(clip)}</span>
            <span class="meta-right">{relativeTime(clip.copiedAt, model.now)}<SourceBadge source={clip.source} size={16} /></span>
          </div>
          <div class="hover-actions">
            <Button variant="icon" filled={false} label={clip.favorite ? "Remove from Favorites" : "Add to Favorites"} onclick={event => { event.stopPropagation(); model.toggleFavorite(clip.id); }}><Icon path={clip.favorite ? icons.favorite : icons.favoriteOff} size={15} /></Button>
            <Button variant="icon" filled={false} label="Copy" onclick={event => { event.stopPropagation(); model.copy(clip.id); }}><Icon path={icons.copy} size={15} /></Button>
            <Button variant="icon" filled={false} label="Delete" onclick={event => { event.stopPropagation(); model.remove(clip.id); }}><Icon path={icons.remove} size={15} /></Button>
          </div>
          {#if clip.favorite}<span class="fav-mark"><Icon path={icons.favorite} size={13} /></span>{/if}
          {#if clip.pinned}<span class="pin-mark"><Icon path={icons.pinned} size={13} /></span>{/if}
        </div>
      {:else}
        <p class="empty">Your {activeTab.id === "home" ? "recent copies" : activeTab.label.toLowerCase()} will show up here</p>
      {/each}
    </div>

    {#if model.selectionMode}
      <div class="selection-bar">
        <span>{model.marked.size} selected</span>
        <Button disabled={!model.marked.size} tone="primary" onclick={() => model.paste()}>Paste together</Button>
        <Button disabled={!model.marked.size} tone="danger" onclick={() => model.selected && model.remove(model.selected.id)}>Delete</Button>
      </div>
    {:else}
      <div class="foot">Clips count: {model.visible.length}</div>
    {/if}
  </div>
  <PreviewPopup {model} side="left" />
</div>

{#if menu && menuClip}
  <ClipMenu {model} clip={menuClip} left={menu.left} top={menu.top} onClose={() => { menu = null; search?.focus(); }} />
{/if}

<style>
  .sidebar-variant { display: flex; width: 400px; height: 100%; border-radius: 10px 0 0 10px; background: var(--theme-workbench-surface); box-shadow: -8px 0 30px rgb(0 0 0 / 40%); position: relative; }
  .rail { border-radius: 10px 0 0 10px; display: flex; flex-direction: column; align-items: center; gap: 4px; padding: 10px 4px; background: var(--theme-workbench-background); }
  .rail-space { flex: 1; }
  .rail :global(.rail-button[aria-pressed="true"]) { color: var(--theme-workbench-accent); box-shadow: inset 3px 0 0 var(--theme-workbench-accent); }
  .tag-dot { width: 12px; height: 12px; border-radius: 50%; }
  .main { position: relative; display: flex; flex: 1; flex-direction: column; min-width: 0; }
  .title-row { display: flex; align-items: center; gap: 2px; padding: 8px 6px 4px 12px; }
  h2 { flex: 1; margin: 0; font-size: 17px; font-weight: var(--ui-weight-strong); }
  .search-row { display: flex; gap: 6px; padding: 4px 12px 8px; }
  .paused { margin: 0 12px 8px; padding: 4px 8px; border-radius: 5px; background: color-mix(in srgb, var(--theme-status-changed) 22%, transparent); color: var(--theme-status-changed); font-size: var(--ui-font-small); }
  .list { flex: 1; min-height: 0; overflow-y: auto; display: flex; flex-direction: column; gap: 8px; padding: 0 12px 10px; }
  .card { position: relative; display: flex; flex-direction: column; gap: 8px; padding: 10px 12px; border-radius: 8px; background: var(--theme-workbench-raised); outline: 0; }
  .card:hover { background: var(--theme-workbench-hover); }
  .card.current { box-shadow: inset 3px 0 0 var(--theme-workbench-accent); }
  .card.selecting { padding-left: 36px; }
  .checkbox { position: absolute; top: 10px; left: 10px; display: grid; place-items: center; width: 18px; height: 18px; border-radius: 4px; box-shadow: inset 0 0 0 1.5px var(--theme-workbench-muted); font-size: 12px; }
  .checkbox.checked { background: var(--theme-workbench-accent); color: #fff; box-shadow: none; }
  .tags { display: flex; flex-wrap: wrap; gap: 4px; }
  .tag { display: inline-flex; align-items: center; gap: 4px; padding: 1px 8px; border-radius: 10px; background: color-mix(in srgb, var(--tag-color, var(--theme-workbench-muted)) 35%, transparent); font-size: var(--ui-font-small); }
  .tag.note { background: transparent; color: var(--theme-workbench-muted); padding-left: 0; }
  .meta { display: flex; align-items: center; justify-content: space-between; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .meta-right { display: inline-flex; align-items: center; gap: 6px; }
  .hover-actions { position: absolute; top: 4px; right: 4px; display: none; gap: 0; padding: 1px; border-radius: 6px; background: var(--theme-workbench-surface); }
  .card:hover .hover-actions { display: flex; }
  .fav-mark { position: absolute; top: 6px; right: 8px; color: #ffb22e; }
  .pin-mark { position: absolute; top: 6px; right: 26px; color: var(--theme-workbench-muted); }
  .card:hover .fav-mark, .card:hover .pin-mark { display: none; }
  .empty { margin: 40px 12px; text-align: center; color: var(--theme-workbench-muted); }
  .selection-bar { display: flex; align-items: center; gap: 8px; padding: 8px 12px; background: var(--theme-workbench-raised); }
  .selection-bar span { flex: 1; }
  .foot { padding: 6px 12px 8px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
</style>
