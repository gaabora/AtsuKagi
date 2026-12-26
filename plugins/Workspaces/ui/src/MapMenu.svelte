<script lang="ts">
  import { mdiClose, mdiEarth, mdiEarthOff, mdiEarthPlus, mdiEarthRemove, mdiFormatListChecks, mdiMapMarker, mdiMapMarkerOff, mdiPin, mdiPinOff, mdiViewGridOutline, mdiWindowMinimize, mdiWindowRestore } from "@mdi/js";
  import UiButton from "@karatala/ui/UiButton.svelte";
  import UiContextAction from "@karatala/ui/UiContextAction.svelte";
  import UiContextMenu from "@karatala/ui/UiContextMenu.svelte";
  import UiContextSubmenu from "@karatala/ui/UiContextSubmenu.svelte";
  import UiIcon from "@karatala/ui/UiIcon.svelte";
  import PlaceGrid from "./PlaceGrid.svelte";
  import WorkspaceGrid from "./WorkspaceGrid.svelte";
  import WorkspaceLook from "./WorkspaceLook.svelte";
  import { send } from "./host.ts";
  import { titleOf, type Cell, type Item } from "./model.ts";

  // The menu of a window together with its workspace, or of a workspace alone.
  let { item, cell, cells, left, top, onClose }: { item?: Item; cell: Cell; cells: Cell[]; left: number; top: number; onClose(): void } = $props();
  const run = (name: string, value?: string | number | number[]) => () => { send({ type: "command", name, id: item?.id ?? 0, workspace: cell.workspace, value: value ?? "" }); onClose(); };
</script>

{#snippet workspaceCommands()}
  <WorkspaceLook {cell} onDone={onClose} />
  <div class="ui-context-separator" role="separator"></div>
  <UiButton role="menuitem" onclick={run("tile")}><UiIcon path={mdiViewGridOutline} size={16} /><span class="ui-menu-caption">Tile windows</span></UiButton>
  <UiButton role="menuitem" onclick={run("minimize-all")}><UiIcon path={mdiWindowMinimize} size={16} /><span class="ui-menu-caption">Minimize all windows</span></UiButton>
  <UiButton role="menuitem" onclick={run("restore-all")}><UiIcon path={mdiWindowRestore} size={16} /><span class="ui-menu-caption">Restore all windows</span></UiButton>
{/snippet}

<UiContextMenu label={item?.title || titleOf(cell)} {left} {top} {onClose} onFocusReturn={() => {}}>
  <div class="ui-context-heading">{item?.title || titleOf(cell)}</div>
  {#if item}
    <div class="ui-context-action-group" role="group" aria-label="Window">
      <UiContextAction label={item.minimized ? "Restore" : "Minimize"} onclick={run(item.minimized ? "restore" : "minimize")}><UiIcon path={item.minimized ? mdiWindowRestore : mdiWindowMinimize} size={16} /></UiContextAction>
      <UiContextAction label={item.pinned ? "Do not keep on top" : "Keep on top"} caption={item.pinned ? "Unpin" : "Pin"} onclick={run("pin")}><UiIcon path={item.pinned ? mdiPinOff : mdiPin} size={16} /></UiContextAction>
      <UiContextAction label={item.everywhere ? "Only on this workspace" : "Show on all workspaces"} caption={item.everywhere ? "Here only" : "Everywhere"} onclick={run("everywhere")}><UiIcon path={item.everywhere ? mdiEarthOff : mdiEarth} size={16} /></UiContextAction>
      <UiContextAction label={item.always ? "Not always on all workspaces for this program" : "Always on all workspaces for this program"} caption={item.always ? "Program: not always" : "Program: always"} onclick={run("everywhereProgram")}><UiIcon path={item.always ? mdiEarthRemove : mdiEarthPlus} size={16} /></UiContextAction>
      <UiContextAction label={item.ruled ? (item.ruled === cell.workspace ? "Do not always open on this workspace" : `Do not always open on workspace ${item.ruled}`) : "Always open on this workspace"} caption={item.ruled ? "Opens anywhere" : "Opens here"} onclick={run("workspaceProgram")}><UiIcon path={item.ruled ? mdiMapMarkerOff : mdiMapMarker} size={16} /></UiContextAction>
      <UiContextAction label="Close" tone="danger" onclick={run("close")}><UiIcon path={mdiClose} size={16} /></UiContextAction>
    </div>
    <div class="ui-context-separator" role="separator"></div>
    {#if !item.minimized}
      <UiContextSubmenu label="Place">
        <PlaceGrid onChoose={part => run("place", part)()} />
      </UiContextSubmenu>
    {/if}
    <UiButton role="menuitem" onclick={run("rule")}><UiIcon path={mdiFormatListChecks} size={16} /><span class="ui-menu-caption">Make a rule...</span></UiButton>
    <UiContextSubmenu label="Send to"><WorkspaceGrid {cells} current={cell.workspace} onChoose={workspace => run("move", workspace)()} /></UiContextSubmenu>
    <div class="ui-context-separator" role="separator"></div>
    <div class="ui-context-heading">{titleOf(cell)}</div>
  {/if}
  {@render workspaceCommands()}
  <UiContextSubmenu label="Move all windows to"><WorkspaceGrid {cells} current={cell.workspace} onChoose={workspace => run("move-all", workspace)()} /></UiContextSubmenu>
</UiContextMenu>

<style>
  :global(.ui-context-menu .ui-context-action-group) { grid-auto-columns: auto; }
  :global(.ui-context-menu .ui-context-action-group .ui-button.ui-button.ui-button) { gap: 4px; padding: 0 6px; }
</style>
