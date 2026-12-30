<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import WindowIcon from "@karatala/ui/UiWindowIcon.svelte";
  import ComboButton from "@karatala/ui-rachana/UiComboButton.svelte";
  import { onMount, tick } from "svelte";
  import { ClipboardModel } from "./model/clipboard.svelte.ts";
  import { characterInfo, relativeTime } from "./model/text.ts";
  import type { Clip, KindFilter } from "./model/types.ts";
  import AskDialog from "./parts/AskDialog.svelte";
  import ClipContent from "./parts/ClipContent.svelte";
  import ClipDetails from "./parts/ClipDetails.svelte";
  import ClipMenu from "./parts/ClipMenu.svelte";
  import { icons, kindIcons } from "./parts/icons.ts";
  import { commandKey, handleClipKey, isCommand } from "./parts/keys.ts";
  import { menuAtClip, menuAtPointer, scrollToClip, type MenuState } from "./parts/panel.ts";
  import PreviewPopup from "./parts/PreviewPopup.svelte";
  import SearchBox from "./parts/SearchBox.svelte";
  import SourceBadge from "./parts/SourceBadge.svelte";

  // The clipboard panel: a rail of tabs, the list of entries, and with two panes (Ctrl+E) the details of the selected entry at the right.
  // The window is as large as the page. Haribol! sets its place and size from the two settings in the title row.
  const model = new ClipboardModel();
  let details = $state<ClipDetails>();
  let search = $state<HTMLInputElement>();
  let list = $state<HTMLElement>();
  let menu = $state<MenuState | null>(null);
  /** A question that is not about the password. */
  let ask = $state<{ kind: "group"; clip?: Clip } | { kind: "removeGroup"; id: string; name: string } | { kind: "clear" } | null>(null);
  const menuClip = $derived(menu ? model.clips.find(clip => clip.id === menu?.clipId) : undefined);
  const expanded = $derived(model.settings.twoPanes);
  const placementOptions = [{ value: "edge", label: "Screen edge", path: icons.atEdge }, { value: "mouse", label: "Next to pointer", path: icons.atMouse }];
  const paneOptions = [{ value: "one", label: "One pane", path: icons.onePane }, { value: "two", label: "Two panes", path: icons.twoPanes }];

  type Tab = { id: string; label: string; icon?: string; color?: string; collection: string; kind: KindFilter; group?: boolean };
  const tabs = $derived<Tab[]>([
    { id: "home", label: "Home", icon: icons.home, collection: "all", kind: "all" },
    { id: "favorites", label: "Favorites", icon: icons.favoriteOff, collection: "favorites", kind: "all" },
    { id: "secrets", label: "Secrets", icon: model.settings.hasPassword && model.settings.unlocked ? icons.lockOpen : icons.lock, collection: "secrets", kind: "all" },
    { id: "images", label: "Pictures", icon: kindIcons.image, collection: "all", kind: "image" },
    { id: "links", label: "Links", icon: kindIcons.link, collection: "all", kind: "link" },
    { id: "files", label: "Files", icon: kindIcons.file, collection: "all", kind: "file" },
    { id: "code", label: "Code", icon: kindIcons.code, collection: "all", kind: "code" },
    ...model.groups.map(group => ({ id: group.id, label: group.name, color: group.color, collection: group.id, kind: "all" as KindFilter, group: true })),
  ]);
  const activeTab = $derived(tabs.find(tab => tab.collection === model.collection && tab.kind === model.kind) ?? tabs[0]);
  const waitSeconds = $derived(model.passwordAsk?.mode === "unlock" ? Math.ceil(model.passwordAsk.waitMs / 1000) : 0);

  onMount(() => model.connect());
  $effect(() => { void model.shown; void tick().then(() => { search?.focus(); list?.scrollTo(0, 0); }); });
  $effect(() => scrollToClip(list, model.selected?.id));

  function openTab(tab: Tab): void {
    model.setCollection(tab.collection);
    model.setKind(tab.kind);
  }

  function onKey(event: KeyboardEvent): void {
    if (menu || ask || model.passwordAsk || details?.isEditing() || event.target instanceof HTMLTextAreaElement) return;
    if (isCommand(event) && commandKey(event) === "e") { model.setTwoPanes(!expanded); event.preventDefault(); return; }
    if (event.key === "F4" && model.selected?.kind === "image") { model.editImage(model.selected.id); event.preventDefault(); return; }
    if (event.key === "F4" && expanded) { details?.startEdit(); event.preventDefault(); return; }
    if (handleClipKey(model, event, { focusSearch: () => search?.focus(), openMenu: () => menu = menuAtClip(list, model.selected?.id) })) event.preventDefault();
  }

  function onCardClick(id: string, event: MouseEvent): void {
    if (model.selectionMode || event.ctrlKey) { if (!model.selectionMode) model.setSelectionMode(true); model.toggleMarked(id); }
    model.select(id);
  }

  function confirmPassword(values: string[]): string | void {
    const [current, next, repeat] = model.settings.hasPassword ? values : ["", ...values];
    if (next !== repeat) return "The two new passwords are not the same.";
    if (!next && !model.settings.hasPassword) return "Type a password.";
    model.setPassword(current, next);
  }

  function confirmGroup(values: string[]): string | void {
    if (!values[0].trim()) return "Type a name.";
    model.addGroup(values[0]);
    ask = null;
  }

  const closeAsk = () => { ask = null; search?.focus(); };
</script>

<svelte:window onkeydown={onKey} />

<div class="panel" class:expanded>
  <nav class="rail" aria-label="Tabs">
    {#each tabs as tab (tab.id)}
      <Button variant="icon" filled={activeTab.id === tab.id} label={tab.group ? `${tab.label} (right click: delete the group)` : tab.label} active={activeTab.id === tab.id} class="rail-button" onclick={() => openTab(tab)} oncontextmenu={event => { event.preventDefault(); if (tab.group) ask = { kind: "removeGroup", id: tab.id, name: tab.label }; }}>
        {#if tab.icon}<Icon path={tab.icon} size={18} />{:else}<span class="tag-dot" style:background={tab.color}></span>{/if}
      </Button>
    {/each}
    <Button variant="icon" filled={false} label="New group" onclick={() => ask = { kind: "group" }}><Icon path={icons.add} size={18} /></Button>
    <span class="rail-space"></span>
    <Button variant="icon" filled={false} label={model.settings.paused ? "Continue recording" : "Pause recording"} active={model.settings.paused} onclick={() => model.togglePaused()}><Icon path={model.settings.paused ? icons.resume : icons.pause} size={18} /></Button>
    <Button variant="icon" filled={false} label="All settings" onclick={() => model.openSettings()}><Icon path={icons.settings} size={18} /></Button>
  </nav>

  <div class="main">
    <div class="title-row">
      <h2>{activeTab.label}</h2>
      {#if activeTab.id === "secrets"}
        {#if model.settings.hasPassword && model.settings.unlocked}<Button variant="icon" filled={false} label="Lock now" onclick={() => model.lock()}><Icon path={icons.lock} size={16} /></Button>{/if}
        <Button variant="icon" filled={false} label={model.settings.hasPassword ? "Change or remove the password" : "Set a password for the secrets"} onclick={() => model.askNewPassword()}><Icon path={icons.password} size={16} /></Button>
      {/if}
      <ComboButton label="Open at" value={model.settings.openAt} options={placementOptions} menuStyle="list" onchange={value => model.setOpenAt(value === "mouse" ? "mouse" : "edge")} />
      <ComboButton label="Panes (Ctrl+E)" value={expanded ? "two" : "one"} options={paneOptions} menuStyle="list" onchange={value => model.setTwoPanes(value === "two")} />
      <Button variant="icon" filled={false} active={model.settings.keepOpen} label="Keep the panel open (Ctrl+P)" onclick={() => model.toggleKeepOpen()}><Icon path={model.settings.keepOpen ? icons.pinned : icons.pin} size={16} /></Button>
      <Button variant="icon" tone="close" filled={false} label="Close (Esc)" onclick={() => model.close()}><WindowIcon name="close" /></Button>
    </div>
    <div class="search-row">
      <SearchBox {model} bind:input={search} />
      <Button variant="icon" active={model.selectionMode} label="Select many" onclick={() => model.setSelectionMode(!model.selectionMode)}><Icon path={icons.selectMany} size={16} /></Button>
    </div>
    {#if model.settings.paused}<div class="paused">Recording is paused. New copies are not saved.</div>{/if}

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
            <span class="meta-right">{relativeTime(clip.copiedAt, model.now)}<SourceBadge source={clip.source} icon={model.icons.get(clip.source.program)} size={16} /></span>
          </div>
          <div class="hover-actions">
            {#if clip.kind === "image"}<Button variant="icon" filled={false} label="Edit (F4)" onclick={event => { event.stopPropagation(); model.editImage(clip.id); }}><Icon path={icons.edit} size={15} /></Button>{/if}
            {#if clip.kind === "image"}<Button variant="icon" filled={false} label={`Open in ${model.settings.editors[0] ?? "the default program"}`} onclick={event => { event.stopPropagation(); model.openImage(clip.id, model.settings.editors.length ? 1 : 0); }}><Icon path={icons.openIn} size={15} /></Button>{/if}
            {#if clip.sensitive}<Button variant="icon" filled={false} label={model.isHidden(clip) ? "Show value" : "Hide value"} onclick={event => { event.stopPropagation(); model.toggleRevealed(clip.id); }}><Icon path={model.isHidden(clip) ? icons.show : icons.hide} size={15} /></Button>{/if}
            <Button variant="icon" filled={false} label={clip.favorite ? "Remove from Favorites" : "Add to Favorites"} onclick={event => { event.stopPropagation(); model.toggleFavorite(clip.id); }}><Icon path={clip.favorite ? icons.favorite : icons.favoriteOff} size={15} /></Button>
            <Button variant="icon" filled={false} label={model.isCopied(clip.id) ? "Copied" : "Copy (Ctrl+C)"} onclick={event => { event.stopPropagation(); model.copy(clip.id); }}><Icon path={model.isCopied(clip.id) ? icons.copied : icons.copy} size={15} /></Button>
            <Button variant="icon" filled={false} label="Delete" onclick={event => { event.stopPropagation(); model.remove(clip.id); }}><Icon path={icons.remove} size={15} /></Button>
          </div>
          {#if clip.favorite}<span class="fav-mark"><Icon path={icons.favorite} size={13} /></span>{/if}
          {#if clip.pinned}<span class="pin-mark"><Icon path={icons.pinned} size={13} /></span>{/if}
        </div>
      {:else}
        <p class="empty">{model.query ? "Nothing found" : activeTab.id === "secrets" ? "Passwords and keys that you copy show up here. They are in an encrypted file." : `Your ${activeTab.id === "home" ? "recent copies" : activeTab.label.toLowerCase()} will show up here`}</p>
      {/each}
    </div>

    {#if model.copyNote}<div class="copy-note" class:failed={!model.copyNote.ok} role="status"><Icon path={model.copyNote.ok ? icons.copied : icons.close} size={14} />{model.copyNote.text}</div>{/if}
    {#if model.undoOffered}
      <div class="undo-bar" role="status">
        <span>Deleted {model.lastDelete.count} {model.lastDelete.count === 1 ? "entry" : "entries"}</span>
        <Button title="Ctrl+Z" onclick={() => { model.undoDelete(); search?.focus(); }}>Undo</Button>
      </div>
    {/if}
    {#if model.selectionMode}
      <div class="selection-bar">
        <span>{model.marked.size} selected</span>
        <Button disabled={!model.marked.size} tone="primary" onclick={() => model.paste()}>Paste together</Button>
        <Button disabled={!model.marked.size} tone="danger" onclick={() => model.remove([...model.marked][0])}>Delete</Button>
      </div>
    {:else}
      <div class="foot"><span>Entries: {model.visible.length}</span><Button variant="icon" filled={false} label="Delete all entries that are not favorite or pinned" onclick={() => ask = { kind: "clear" }}><Icon path={icons.clear} size={15} /></Button></div>
    {/if}
    {#if !expanded}<PreviewPopup {model} />{/if}
  </div>
  {#if expanded}
    <section class="details" aria-label="Entry details"><ClipDetails {model} bind:this={details} /></section>
  {/if}
</div>

{#if menu && menuClip}
  <ClipMenu {model} clip={menuClip} left={menu.left} top={menu.top} onClose={() => { menu = null; search?.focus(); }} onEdit={expanded ? () => details?.startEdit() : undefined} onNewGroup={clip => ask = { kind: "group", clip }} />
{/if}

{#if model.passwordAsk?.mode === "unlock"}
  <AskDialog title="Password for the secrets" error={model.passwordAsk.wrong ? (waitSeconds > 1 ? `Wrong password. Wait ${waitSeconds} seconds before the next try.` : "Wrong password.") : ""} fields={[{ label: "Password", type: "password" }]} confirmLabel="Unlock" onConfirm={values => model.unlock(values[0])} onCancel={() => { model.passwordAsk = null; search?.focus(); }} />
{:else if model.passwordAsk?.mode === "set"}
  <AskDialog title={model.settings.hasPassword ? "Change the password" : "Password for the secrets"} message="The panel asks for this password before it shows, copies or pastes a secret entry. Windows encrypts the file of the secrets for your account in any case. To remove the password, leave the new one empty."
    error={model.passwordAsk.wrong ? "The current password is wrong." : ""} fields={[...(model.settings.hasPassword ? [{ label: "Current password", type: "password" as const }] : []), { label: "New password", type: "password" as const }, { label: "New password again", type: "password" as const }]} confirmLabel="Save" onConfirm={confirmPassword} onCancel={() => { model.passwordAsk = null; search?.focus(); }} />
{:else if ask?.kind === "group"}
  <AskDialog title="New group" fields={[{ label: "Name" }]} confirmLabel="Add" onConfirm={confirmGroup} onCancel={closeAsk} />
{:else if ask?.kind === "removeGroup"}
  {@const groupId = ask.id}
  <AskDialog title={`Delete the group "${ask.name}"?`} message="The entries stay. They only lose this group." confirmLabel="Delete" danger onConfirm={() => { model.removeGroup(groupId); closeAsk(); }} onCancel={closeAsk} />
{:else if ask?.kind === "clear"}
  <AskDialog title="Delete the history?" message="All entries go away, also the secret ones. Favorite and pinned entries stay." confirmLabel="Delete" danger onConfirm={() => { model.clearUnprotected(); closeAsk(); }} onCancel={closeAsk} />
{/if}

<style>
  .panel { display: flex; width: 100%; height: 100vh; background: var(--karatala-color-surface); position: relative; }
  .rail { display: flex; flex-direction: column; align-items: center; gap: 4px; padding: 10px 4px; background: var(--karatala-color-background); overflow-y: auto; scrollbar-width: none; }
  .rail-space { flex: 1; }
  /* The active tab is a filled (accent) button, no side line. */
  .rail :global(.rail-button[aria-pressed="true"]) { color: var(--karatala-color-on-accent, #fff); }
  .tag-dot { width: 12px; height: 12px; border-radius: 50%; }
  .main { position: relative; display: flex; flex: 1; flex-direction: column; min-width: 0; min-height: 0; }
  .expanded .main { flex: none; width: 340px; }
  .details { display: flex; flex: 1; min-width: 0; padding: 12px 14px; background: var(--karatala-color-background); }
  .title-row { display: flex; align-items: center; gap: 2px; padding: 8px 6px 4px 12px; }
  /* The close cross as in the shared window title bar: red, no surface, and it glows on hover. */
  .title-row :global(.ui-button.ui-button.ui-button.ui-close-button), .title-row :global(.ui-button.ui-button.ui-button.ui-close-button:is(:hover, :active, :focus)) { background: transparent; box-shadow: none; transform: none; }
  .title-row :global(.ui-button.ui-button.ui-button.ui-close-button:hover:not(:disabled)) { filter: drop-shadow(0 0 4px color-mix(in srgb, currentColor 80%, transparent)); }
  h2 { flex: 1; margin: 0; font-size: 17px; font-weight: var(--ui-weight-strong); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .search-row { display: flex; gap: 6px; padding: 4px 12px 8px; }
  .paused { margin: 0 12px 8px; padding: 4px 8px; border-radius: 5px; background: color-mix(in srgb, var(--theme-status-changed, #e8a33d) 22%, transparent); color: var(--theme-status-changed, #e8a33d); font-size: var(--ui-font-small); }
  .list { flex: 1; min-height: 0; overflow-y: auto; display: flex; flex-direction: column; gap: 8px; padding: 0 12px 10px; }
  .card { position: relative; display: flex; flex: none; flex-direction: column; gap: 8px; padding: 10px 12px; border-radius: 8px; background: var(--karatala-color-field); outline: 0; }
  .card:hover { background: color-mix(in srgb, var(--karatala-color-text) 8%, var(--karatala-color-field)); }
  .card.current { box-shadow: inset 3px 0 0 var(--karatala-color-accent); }
  .card.selecting { padding-left: 36px; }
  .checkbox { position: absolute; top: 10px; left: 10px; display: grid; place-items: center; width: 18px; height: 18px; border-radius: 4px; box-shadow: inset 0 0 0 1.5px var(--karatala-color-muted); font-size: 12px; }
  .checkbox.checked { background: var(--karatala-color-accent); color: #fff; box-shadow: none; }
  .tags { display: flex; flex-wrap: wrap; gap: 4px; }
  .tag { display: inline-flex; align-items: center; gap: 4px; padding: 1px 8px; border-radius: 10px; background: color-mix(in srgb, var(--tag-color, var(--karatala-color-muted)) 35%, transparent); font-size: var(--ui-font-small); }
  .tag.note { background: transparent; color: var(--karatala-color-muted); padding-left: 0; }
  .meta { display: flex; align-items: center; justify-content: space-between; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .meta-right { display: inline-flex; align-items: center; gap: 6px; }
  .hover-actions { position: absolute; top: 4px; right: 4px; display: none; gap: 0; padding: 1px; border-radius: 6px; background: var(--karatala-color-surface); }
  .card:hover .hover-actions { display: flex; }
  .fav-mark { position: absolute; top: 6px; right: 8px; color: #ffb22e; }
  .pin-mark { position: absolute; top: 6px; right: 26px; color: var(--karatala-color-muted); }
  .card:hover .fav-mark, .card:hover .pin-mark { display: none; }
  .empty { margin: 40px 12px; text-align: center; color: var(--karatala-color-muted); }
  .selection-bar { display: flex; align-items: center; gap: 8px; padding: 8px 12px; background: var(--karatala-color-field); }
  .selection-bar span { flex: 1; }
  .undo-bar { display: flex; align-items: center; gap: 8px; margin: 0 12px 6px; padding: 4px 6px 4px 12px; border-radius: 8px; background: var(--karatala-color-field); }
  .undo-bar span { flex: 1; }
  .copy-note { display: flex; align-items: center; gap: 6px; margin: 0 12px 6px; padding: 4px 12px; border-radius: 8px; background: color-mix(in srgb, var(--theme-status-ok, #5fb878) 20%, transparent); color: var(--theme-status-ok, #5fb878); font-size: var(--ui-font-small); }
  .copy-note.failed { background: color-mix(in srgb, var(--theme-status-error, #ef7272) 20%, transparent); color: var(--theme-status-error, #ef7272); }
  .foot { display: flex; align-items: center; justify-content: space-between; padding: 2px 8px 4px 12px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
</style>
