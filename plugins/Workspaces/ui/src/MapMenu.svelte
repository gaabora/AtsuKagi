<script lang="ts">
  import { mdiArrowRight, mdiClose, mdiPin, mdiPinOff, mdiViewGridOutline, mdiWindowMinimize, mdiWindowRestore } from "@mdi/js";
  import UiButton from "@karatala/ui/UiButton.svelte";
  import UiContextAction from "@karatala/ui/UiContextAction.svelte";
  import UiContextMenu from "@karatala/ui/UiContextMenu.svelte";
  import UiContextSubmenu from "@karatala/ui/UiContextSubmenu.svelte";
  import UiIcon from "@karatala/ui/UiIcon.svelte";
  import { send } from "./host.ts";
  import type { Cell, Item } from "./model.ts";

  // The menu of a window together with its workspace, or of a workspace alone.
  let { item, cell, cells, left, top, onClose }: { item?: Item; cell: Cell; cells: Cell[]; left: number; top: number; onClose(): void } = $props();
  const colors = ["", "E05A5A", "E0903A", "C9A92C", "49A84A", "2FA3A0", "4C8DFF", "8A6BE8", "D15FA8"];
  const places: [string, string][] = [["left", "Left half"], ["right", "Right half"], ["top", "Top half"], ["bottom", "Bottom half"], ["top-left", "Top left"], ["top-right", "Top right"], ["bottom-left", "Bottom left"], ["bottom-right", "Bottom right"], ["center", "Center"], ["full", "Whole screen"]];
  const titleOf = (target: Cell) => target.name ? `${target.workspace}  ${target.name}` : `Workspace ${target.workspace}`;
  // Each change is saved at once, so the menu closes without a question.
  const look = (name: string, color: string) => send({ type: "command", name: "look", workspace: cell.workspace, value: name, color });
  const run = (name: string, value?: string | number) => () => { send({ type: "command", name, id: item?.id ?? 0, workspace: cell.workspace, value: value ?? "" }); onClose(); };
</script>

{#snippet workspaceList(command: string)}
  {#each cells as target (target.workspace)}
    <UiButton role="menuitem" disabled={target.workspace === cell.workspace} onclick={run(command, target.workspace)}>
      <span class="dot" style:background={target.color ? `#${target.color}` : undefined}></span><span class="ui-menu-caption">{titleOf(target)}</span>
    </UiButton>
  {/each}
{/snippet}

{#snippet workspaceCommands()}
  <div class="look">
    <input value={cell.name} maxlength="40" placeholder="Workspace name" aria-label="Workspace name" spellcheck="false"
      oninput={event => look(event.currentTarget.value, cell.color)} onkeydown={event => { if (event.key === "Enter") onClose(); }} />
    <div class="colors" role="group" aria-label="Workspace color">
      {#each colors as color (color)}
        <UiButton variant="unstyled" class={`swatch ${cell.color.toUpperCase() === color ? "chosen" : ""}`} label={color ? `Color ${color}` : "No color"} style={color ? `--swatch:#${color}` : ""} onclick={() => look(cell.name, color)}>{color ? "" : "×"}</UiButton>
      {/each}
    </div>
  </div>
  <div class="ui-context-separator" role="separator"></div>
  <UiButton role="menuitem" onclick={run("go")}><UiIcon path={mdiArrowRight} size={16} /><span class="ui-menu-caption">Go to the workspace</span></UiButton>
  <UiButton role="menuitem" onclick={run("tile")}><UiIcon path={mdiViewGridOutline} size={16} /><span class="ui-menu-caption">Tile windows</span></UiButton>
  <UiButton role="menuitem" onclick={run("minimize-all")}><UiIcon path={mdiWindowMinimize} size={16} /><span class="ui-menu-caption">Minimize all windows</span></UiButton>
  <UiButton role="menuitem" onclick={run("restore-all")}><UiIcon path={mdiWindowRestore} size={16} /><span class="ui-menu-caption">Restore all windows</span></UiButton>
{/snippet}

<UiContextMenu label={item?.title || titleOf(cell)} {left} {top} {onClose} onFocusReturn={() => {}}>
  <div class="ui-context-heading">{item?.title || titleOf(cell)}</div>
  {#if item}
    <div class="ui-context-action-group" role="group" aria-label="Window">
      <UiContextAction label="Open" onclick={run("open")}><UiIcon path={mdiArrowRight} size={16} /></UiContextAction>
      <UiContextAction label={item.minimized ? "Restore" : "Minimize"} onclick={run(item.minimized ? "restore" : "minimize")}><UiIcon path={item.minimized ? mdiWindowRestore : mdiWindowMinimize} size={16} /></UiContextAction>
      <UiContextAction label={item.pinned ? "Do not keep on top" : "Keep on top"} caption={item.pinned ? "Unpin" : "Pin"} onclick={run("pin")}><UiIcon path={item.pinned ? mdiPinOff : mdiPin} size={16} /></UiContextAction>
      <UiContextAction label="Close" tone="danger" onclick={run("close")}><UiIcon path={mdiClose} size={16} /></UiContextAction>
    </div>
    <div class="ui-context-separator" role="separator"></div>
    {#if !item.minimized}
      <UiContextSubmenu label="Place">
        {#each places as [place, label] (place)}<UiButton role="menuitem" onclick={run("place", place)}><span class="ui-menu-caption">{label}</span></UiButton>{/each}
      </UiContextSubmenu>
    {/if}
    <UiContextSubmenu label="Move to">{@render workspaceList("move")}</UiContextSubmenu>
    <div class="ui-context-separator" role="separator"></div>
    <div class="ui-context-heading">{titleOf(cell)}</div>
  {/if}
  {@render workspaceCommands()}
  <UiContextSubmenu label="Move all windows to">{@render workspaceList("move-all")}</UiContextSubmenu>
</UiContextMenu>

<style>
  :global(.ui-context-menu .ui-context-action-group) { grid-auto-columns: auto; }
  :global(.ui-context-menu .ui-context-action-group .ui-button.ui-button.ui-button) { gap: 4px; padding: 0 6px; }
  .dot { flex: none; width: 10px; height: 10px; border-radius: 50%; background: var(--theme-workbench-border); }
  .look { display: grid; gap: 8px; padding: 6px 8px; }
  input { width: 100%; height: 27px; padding: 0 8px; border: 0; border-radius: var(--karatala-radius-field, 6px); outline: none; background: var(--theme-workbench-input); color: inherit; }
  input:focus { box-shadow: inset 0 -2px 0 var(--theme-workbench-accent); }
  .colors { display: flex; gap: 4px; }
  .colors :global(button.swatch.swatch) { display: grid; place-items: center; width: 22px; height: 22px; padding: 0; border: 0; border-radius: 4px; background: var(--swatch, var(--theme-workbench-raised)); color: inherit; cursor: pointer; }
  .colors :global(button.swatch.chosen) { box-shadow: inset 0 0 0 2px var(--theme-workbench-foreground); }
</style>
