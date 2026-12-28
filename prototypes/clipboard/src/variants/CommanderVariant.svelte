<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import WindowTitleBar from "@karatala/ui/UiWindowTitleBar.svelte";
  import { onMount } from "svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { firstLine, kindLabels, maskedText, relativeTime } from "../model/text";
  import type { KindFilter } from "../model/types";
  import ClipDetails from "../parts/ClipDetails.svelte";
  import ClipMenu from "../parts/ClipMenu.svelte";
  import { icons, kindIcons } from "../parts/icons";
  import { handleClipKey } from "../parts/keys";
  import { menuAtClip, menuAtPointer, scrollToClip, type MenuState } from "../parts/panel";
  import SearchBox from "../parts/SearchBox.svelte";

  // Variant C, "Two panes" (KoMandir style, with the editor of Rememory): a window with a compact list on the left
  // and the full entry on the right (ClipDetails: edit text and note, paste with a case change, set groups).
  let { model }: { model: ClipboardModel } = $props();
  let search = $state<HTMLInputElement>();
  let list = $state<HTMLElement>();
  let menu = $state<MenuState | null>(null);
  let details = $state<ClipDetails>();
  const menuClip = $derived(menu ? model.clips.find(clip => clip.id === menu?.clipId) : undefined);
  const clip = $derived(model.selected);
  const kindOptions: { value: KindFilter; label: string; text: string }[] = [{ value: "all", label: "All types", text: "All" }, ...(["text", "link", "image", "file", "color", "code"] as const).map(kind => ({ value: kind, label: kindLabels[kind], text: kindLabels[kind] }))];
  const collections = $derived([{ id: "all", name: "History" }, { id: "favorites", name: "Favorites" }, { id: "pinned", name: "Pinned" }, ...model.groups]);

  onMount(() => search?.focus());
  $effect(() => scrollToClip(list, model.selected?.id));

  function onKey(event: KeyboardEvent): void {
    if (menu || details?.isEditing() || event.target instanceof HTMLTextAreaElement) return;
    if (event.key === "F4") { details?.startEdit(); event.preventDefault(); return; }
    if (handleClipKey(model, event, { focusSearch: () => search?.focus(), openMenu: () => menu = menuAtClip(list, model.selected?.id) })) event.preventDefault();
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

    <section class="detail-pane" aria-label="Entry details"><ClipDetails {model} bind:this={details} /></section>
  </div>
</div>

{#if menu && menuClip}
  <ClipMenu {model} clip={menuClip} left={menu.left} top={menu.top} onClose={() => { menu = null; search?.focus(); }} onEdit={() => details?.startEdit()} />
{/if}

<style>
  .commander-variant { display: flex; flex-direction: column; width: min(980px, 100%); height: min(600px, 100%); border-radius: 8px; background: var(--karatala-color-background); box-shadow: 0 16px 50px rgb(0 0 0 / 50%); overflow: hidden; }
  .window-title { padding-left: 8px; font-weight: var(--ui-weight-strong); white-space: nowrap; }
  .title-search { display: flex; width: min(360px, 40vw); }
  .body { display: grid; grid-template-columns: 150px minmax(0, 1fr) minmax(0, 1.1fr); flex: 1; min-height: 0; }
  .collections { display: flex; flex-direction: column; gap: 2px; min-height: 0; padding: 8px; overflow: auto; }
  .collection { display: flex; align-items: center; gap: 7px; padding: 6px 8px; border: 0; border-radius: var(--karatala-radius-control, 6px); background: transparent; color: var(--karatala-color-text); text-align: left; cursor: pointer; }
  .collection:hover { background: var(--theme-workbench-hover); }
  .collection[aria-current="page"] { color: var(--karatala-color-accent); background: color-mix(in srgb, var(--karatala-color-accent) 16%, var(--theme-workbench-raised)); }
  .collection-name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .count { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .dot { width: 9px; height: 9px; border-radius: 50%; flex: none; }
  .paused { margin-top: 8px; padding: 4px 8px; border-radius: 5px; background: color-mix(in srgb, var(--theme-status-changed) 22%, transparent); color: var(--theme-status-changed); font-size: var(--ui-font-small); }
  .list-pane { display: flex; flex-direction: column; min-width: 0; min-height: 0; background: var(--karatala-color-surface); }
  .kinds { padding: 8px; overflow-x: auto; }
  .rows { flex: 1; min-height: 0; overflow-y: auto; }
  .row { display: flex; align-items: center; gap: 7px; height: 28px; padding: 0 10px 0 4px; cursor: default; outline: 0; }
  .row:hover { background: var(--theme-workbench-hover); }
  .row[aria-selected="true"] { background: var(--karatala-color-selection); color: var(--karatala-color-on-selection); }
  .row[aria-selected="true"] .row-time { color: inherit; }
  .row-number { width: 14px; text-align: right; color: var(--karatala-color-muted); font-size: 11px; }
  .row[aria-selected="true"] .row-number { color: inherit; }
  .row-swatch { width: 15px; height: 15px; border-radius: 3px; flex: none; }
  .row-text { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .row-text.muted { letter-spacing: 2px; opacity: 0.6; }
  .row-time { color: var(--karatala-color-muted); font-size: var(--ui-font-small); white-space: nowrap; }
  .star { display: inline-flex; color: #ffb22e; }
  .detail-pane { display: flex; flex-direction: column; min-width: 0; min-height: 0; padding: 10px 14px 12px; }
  .empty { margin: 24px; text-align: center; color: var(--karatala-color-muted); }
</style>
