<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import { onMount } from "svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { characterInfo, kindLabels, relativeTime } from "../model/text";
  import type { ClipKind, KindFilter } from "../model/types";
  import ClipContent from "../parts/ClipContent.svelte";
  import ClipMenu from "../parts/ClipMenu.svelte";
  import { icons, kindIcons } from "../parts/icons";
  import { handleClipKey } from "../parts/keys";
  import { menuAtClip, menuAtPointer, scrollToClip, type MenuState } from "../parts/panel";
  import PreviewPopup from "../parts/PreviewPopup.svelte";
  import SearchBox from "../parts/SearchBox.svelte";
  import SourceBadge from "../parts/SourceBadge.svelte";

  // Variant D, "Strip at the bottom" (a dock layout, close to the Haribol panel): a wide strip over the taskbar
  // with big cards in one row. Left and Right move the selection. It shows more entries at one look than a list.
  let { model }: { model: ClipboardModel } = $props();
  let search = $state<HTMLInputElement>();
  let list = $state<HTMLElement>();
  let menu = $state<MenuState | null>(null);
  const menuClip = $derived(menu ? model.clips.find(clip => clip.id === menu?.clipId) : undefined);
  const kindColors: Record<ClipKind, string> = { text: "#3b8eea", link: "#e8a33d", image: "#c86dd7", file: "#f2c94c", color: "#62dc91", code: "#f74a2b" };
  const kinds: KindFilter[] = ["all", "text", "link", "image", "file", "color", "code"];
  const collections = $derived([{ id: "all", name: "History", color: "" }, { id: "favorites", name: "Favorites", color: "#ffb22e" }, ...model.groups]);

  onMount(() => search?.focus());
  $effect(() => scrollToClip(list, model.selected?.id));

  function onKey(event: KeyboardEvent): void {
    if (menu) return;
    if (handleClipKey(model, event, { focusSearch: () => search?.focus(), openMenu: () => menu = menuAtClip(list, model.selected?.id) }, true)) event.preventDefault();
  }

  // A mouse wheel over the strip scrolls it sideways.
  function onWheel(event: WheelEvent): void {
    if (!list || Math.abs(event.deltaX) > Math.abs(event.deltaY)) return;
    list.scrollLeft += event.deltaY;
    event.preventDefault();
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="strip-variant" onkeydown={onKey}>
  <div class="bar">
    <div class="search"><SearchBox {model} bind:input={search} /></div>
    <div class="tabs" role="tablist" aria-label="Collections">
      {#each collections as entry (entry.id)}
        <button type="button" role="tab" class="tab" aria-selected={model.collection === entry.id} onclick={() => model.setCollection(entry.id)}>{#if entry.color}<span class="dot" style:background={entry.color}></span>{/if}{entry.name}</button>
      {/each}
    </div>
    <div class="kinds" role="group" aria-label="Type">
      {#each kinds as kind}
        <Button variant="icon" filled={false} active={model.kind === kind} label={kind === "all" ? "All types" : kindLabels[kind]} onclick={() => model.setKind(kind)}>
          {#if kind === "all"}<span class="all">All</span>{:else}<Icon path={kindIcons[kind]} size={16} />{/if}
        </Button>
      {/each}
    </div>
    <Button variant="icon" filled={false} active={model.paused} label={model.paused ? "Resume capture" : "Pause capture"} onclick={() => model.togglePaused()}><Icon path={model.paused ? icons.resume : icons.pause} size={16} /></Button>
    <Button variant="icon" filled={false} active={model.windowPinned} label="Keep strip open (Ctrl+P)" onclick={() => model.windowPinned = !model.windowPinned}><Icon path={model.windowPinned ? icons.pinned : icons.pin} size={16} /></Button>
  </div>

  <div class="cards" bind:this={list} role="listbox" aria-label="Clipboard history" aria-orientation="horizontal" onwheel={onWheel}>
    {#each model.visible as clip, idx (clip.id)}
      <div class="card" data-clip-id={clip.id} role="option" tabindex="-1" aria-selected={model.selected?.id === clip.id} style:--kind-color={kindColors[clip.kind]}
        onclick={() => model.select(clip.id)} ondblclick={() => model.paste(clip.id)} oncontextmenu={event => { event.preventDefault(); model.select(clip.id); menu = menuAtPointer(clip.id, event); }} onkeydown={() => {}}>
        <div class="card-head">
          <span class="kind"><Icon path={kindIcons[clip.kind]} size={13} />{kindLabels[clip.kind]}</span>
          {#if clip.pinned}<Icon path={icons.pinned} size={13} label="Pinned" />{/if}
          {#if clip.favorite}<span class="star"><Icon path={icons.favorite} size={13} label="Favorite" /></span>{/if}
          <SourceBadge source={clip.source} size={20} />
        </div>
        <div class="card-body" class:centered={clip.kind === "image" || clip.kind === "color"}><ClipContent {clip} {model} lines={5} imageHeight={104} /></div>
        <div class="card-foot">
          <span>{clip.note ?? characterInfo(clip)}</span>
          <span>{relativeTime(clip.copiedAt, model.now)}{#if idx < 9}<span class="number">{idx + 1}</span>{/if}</span>
        </div>
      </div>
    {:else}
      <p class="empty">{model.query ? `Nothing found for "${model.query}".` : "No entries."}</p>
    {/each}
  </div>
  <PreviewPopup {model} side="top" />
</div>

{#if menu && menuClip}
  <ClipMenu {model} clip={menuClip} left={menu.left} top={menu.top} onClose={() => { menu = null; search?.focus(); }} />
{/if}

<style>
  .strip-variant { position: relative; display: flex; flex-direction: column; gap: 8px; width: 100%; height: 268px; padding: 10px 12px 12px; border-radius: 12px 12px 0 0; background: color-mix(in srgb, var(--theme-workbench-surface) 92%, transparent); backdrop-filter: blur(16px); box-shadow: 0 -8px 30px rgb(0 0 0 / 40%); }
  .bar { display: flex; align-items: center; gap: 8px; }
  .search { display: flex; width: 260px; }
  .tabs { display: flex; gap: 2px; flex: 1; min-width: 0; overflow-x: auto; scrollbar-width: none; }
  .tab { display: inline-flex; align-items: center; gap: 6px; flex: none; height: 28px; padding: 0 10px; border: 0; border-radius: var(--karatala-radius-control, 6px); background: transparent; color: var(--theme-workbench-foreground); cursor: pointer; }
  .tab:hover { background: var(--theme-workbench-hover); }
  .tab[aria-selected="true"] { background: var(--theme-workbench-raised); color: var(--theme-workbench-accent); }
  .dot { width: 9px; height: 9px; border-radius: 50%; }
  .kinds { display: flex; }
  .all { font-size: 11px; font-weight: var(--ui-weight-strong); }
  .cards { display: flex; gap: 10px; flex: 1; min-height: 0; overflow-x: auto; overflow-y: hidden; padding: 2px 2px 6px; scroll-padding: 0 12px; }
  .card { display: flex; flex-direction: column; flex: none; width: 220px; border-radius: 10px; background: var(--theme-workbench-raised); overflow: hidden; outline: 0; cursor: default; box-shadow: inset 0 3px 0 var(--kind-color); }
  .card:hover { background: var(--theme-workbench-hover); }
  .card[aria-selected="true"] { box-shadow: inset 0 3px 0 var(--kind-color), 0 0 0 2px var(--theme-workbench-accent); }
  .card-head { display: flex; align-items: center; gap: 4px; padding: 8px 8px 4px 10px; }
  .kind { display: inline-flex; flex: 1; align-items: center; gap: 4px; color: var(--kind-color); font-size: var(--ui-font-small); font-weight: var(--ui-weight-strong); }
  .star { display: inline-flex; color: #ffb22e; }
  .card-body { flex: 1; min-height: 0; padding: 2px 10px; overflow: hidden; }
  .card-body.centered { display: grid; place-items: center; }
  .card-foot { display: flex; justify-content: space-between; gap: 6px; padding: 4px 10px 8px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); white-space: nowrap; }
  .card-foot > span:first-child { overflow: hidden; text-overflow: ellipsis; }
  .number { margin-left: 6px; padding: 0 4px; border-radius: 3px; box-shadow: inset 0 0 0 1px currentColor; font-size: 10px; }
  .empty { margin: auto; color: var(--theme-workbench-muted); }
</style>
