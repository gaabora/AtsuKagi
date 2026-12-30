<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import ContextAction from "@karatala/ui/UiContextAction.svelte";
  import ContextMenu from "@karatala/ui/UiContextMenu.svelte";
  import ContextSubmenu from "@karatala/ui/UiContextSubmenu.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { firstLine, textChanges } from "../model/text";
  import type { Clip } from "../model/types";
  import { icons } from "./icons";

  // Right-click menu of one entry. It opens at the pointer (left, top) or under an anchor (keyboard).
  let { model, clip, left = 0, top = 0, anchor, onClose, onEdit, onNewGroup }: { model: ClipboardModel; clip: Clip; left?: number; top?: number; anchor?: HTMLElement | null; onClose(): void; onEdit?(clip: Clip): void; onNewGroup(clip: Clip): void } = $props();
  const textual = $derived(clip.kind === "text" || clip.kind === "code" || clip.kind === "link");
  const hidden = $derived(model.isHidden(clip));
  const run = (action: () => void) => () => { action(); onClose(); };
</script>

<ContextMenu label={`Entry: ${firstLine(clip).slice(0, 40)}`} {left} {top} {anchor} trigger={anchor} {onClose} onFocusReturn={() => {}}>
  <div class="ui-context-action-group" role="group" aria-label="Main actions">
    <ContextAction label="Paste" onclick={run(() => model.paste(clip.id))}><Icon path={icons.paste} size={16} /></ContextAction>
    <ContextAction label="Copy" onclick={run(() => model.copy(clip.id))}><Icon path={icons.copy} size={16} /></ContextAction>
    <ContextAction label={clip.favorite ? "Remove from Favorites" : "Add to Favorites"} caption="Favorite" onclick={run(() => model.toggleFavorite(clip.id))}><Icon path={clip.favorite ? icons.favorite : icons.favoriteOff} size={16} /></ContextAction>
    <ContextAction label={clip.pinned ? "Unpin" : "Pin to top"} caption={clip.pinned ? "Unpin" : "Pin"} onclick={run(() => model.togglePinned(clip.id))}><Icon path={clip.pinned ? icons.pinned : icons.pin} size={16} /></ContextAction>
  </div>
  <div class="ui-context-separator" role="separator"></div>
  {#if textual && !clip.sensitive}
    <ContextSubmenu label="Paste as">
      {#each textChanges as change (change.id)}
        <Button role="menuitem" onclick={run(() => model.paste(clip.id, change.id))}><span class="ui-menu-caption">{change.label}</span><span class="example">{change.example}</span></Button>
      {/each}
    </ContextSubmenu>
  {/if}
  {#if clip.kind === "image"}
    <Button role="menuitem" onclick={run(() => model.editImage(clip.id))}><Icon path={icons.edit} size={16} /><span class="ui-menu-caption">Edit</span><span class="example">F4</span></Button>
    <ContextSubmenu label="Open in">
      {#each model.settings.editors as editor, idx}<Button role="menuitem" onclick={run(() => model.openImage(clip.id, idx + 1))}><span class="ui-menu-caption">{editor}</span></Button>{/each}
      <Button role="menuitem" onclick={run(() => model.openImage(clip.id, 0))}><span class="ui-menu-caption">Default program</span></Button>
    </ContextSubmenu>
    <Button role="menuitem" onclick={run(() => model.saveImageAs(clip.id))}><Icon path={icons.save} size={16} /><span class="ui-menu-caption">Save as…</span></Button>
  {/if}
  <ContextSubmenu label="Groups">
    {#each model.groups as group (group.id)}
      <Button role="menuitemcheckbox" aria-checked={clip.groups.includes(group.id)} onclick={run(() => model.toggleGroup(clip.id, group.id))}>
        <span class="check">{clip.groups.includes(group.id) ? "✓" : ""}</span><span class="dot" style:background={group.color}></span><span class="ui-menu-caption">{group.name}</span>
      </Button>
    {/each}
    <Button role="menuitem" onclick={run(() => onNewGroup(clip))}><Icon path={icons.add} size={16} /><span class="ui-menu-caption">New group…</span></Button>
  </ContextSubmenu>
  {#if clip.sensitive}
    <Button role="menuitem" onclick={run(() => model.toggleRevealed(clip.id))}><Icon path={hidden ? icons.show : icons.hide} size={16} /><span class="ui-menu-caption">{hidden ? "Show value" : "Hide value"}</span></Button>
  {/if}
  {#if clip.kind !== "file"}
    <Button role="menuitem" onclick={run(() => model.toggleSecret(clip.id))}><Icon path={clip.sensitive ? icons.notSecret : icons.makeSecret} size={16} /><span class="ui-menu-caption">{clip.sensitive ? "Not a secret" : "Keep as a secret"}</span></Button>
  {/if}
  {#if onEdit && textual && !hidden}
    <Button role="menuitem" onclick={run(() => onEdit(clip))}><Icon path={icons.edit} size={16} /><span class="ui-menu-caption">Edit text and note</span></Button>
  {/if}
  <div class="ui-context-separator" role="separator"></div>
  <Button role="menuitem" tone="danger" onclick={run(() => model.remove(clip.id))}><Icon path={icons.remove} size={16} /><span class="ui-menu-caption">Delete</span></Button>
</ContextMenu>

<style>
  .example { margin-left: auto; padding-left: 16px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .check { width: 12px; }
  .dot { width: 9px; height: 9px; border-radius: 50%; flex: none; }
</style>
