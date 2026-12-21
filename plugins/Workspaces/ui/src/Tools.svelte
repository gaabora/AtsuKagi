<script lang="ts">
  import { mdiArrowAll, mdiClose, mdiDockWindow, mdiEarth, mdiEarthOff, mdiExportVariant, mdiPaletteOutline, mdiPin, mdiPinOff, mdiViewGridOutline, mdiWindowMaximize, mdiWindowMinimize, mdiWindowRestore } from "@mdi/js";
  import type { Snippet } from "svelte";
  import UiButton from "@karatala/ui/UiButton.svelte";
  import PlaceGrid from "./PlaceGrid.svelte";
  import WorkspaceGrid from "./WorkspaceGrid.svelte";
  import WorkspaceLook from "./WorkspaceLook.svelte";
  import { send } from "./host.ts";
  import type { Cell, Item, Rect } from "./model.ts";

  // The buttons of the window under the pointer, or of its workspace. A button with more choices shows them under the pointer.
  let { item, cell, cells, buttons = [], rect, isUp = false, isLeft = false, isVertical = false, onSwap }: { item?: Item; cell: Cell; cells: Cell[]; buttons?: string[]; rect: Rect; isUp?: boolean; isLeft?: boolean; isVertical?: boolean; onSwap?(): void } = $props();
  const run = (name: string, value: string | number | number[] = "") => send({ type: "command", name, id: item?.id ?? 0, workspace: cell.workspace, value });
</script>

{#snippet places()}<PlaceGrid onChoose={part => run("place", part)} />{/snippet}
{#snippet targets()}<WorkspaceGrid {cells} current={cell.workspace} onChoose={workspace => run(item ? "move" : "move-all", workspace)} />{/snippet}
{#snippet look()}<WorkspaceLook {cell} onDone={() => {}} />{/snippet}
{#snippet tool(label: string, path: string, onclick?: () => void, choices?: Snippet)}
  <div class="tool">
    <UiButton variant="icon" flat {label} {path} iconSize={16} {onclick} />
    {#if choices}<div class="choices ui-context-surface">{@render choices()}</div>{/if}
  </div>
{/snippet}

<div class="tools" class:up={isUp} class:left={isLeft} class:vertical={isVertical} role="toolbar" aria-orientation={isVertical ? "vertical" : "horizontal"} aria-label={item ? "Window" : "Workspace"} data-id={item?.id} data-workspace={cell.workspace} style:left={`${rect.left}px`} style:top={`${rect.top}px`} style:width={`${rect.width}px`} style:height={`${rect.height}px`}>
  {#if item}
    {#if buttons.includes("move")}{@render tool("Move to a workspace", mdiExportVariant, undefined, targets)}{/if}
    {#if buttons.includes("everywhere")}{@render tool(item.everywhere ? "Only on this workspace" : "Show on all workspaces", item.everywhere ? mdiEarthOff : mdiEarth, () => run("everywhere"))}{/if}
    {#if buttons.includes("pin")}{@render tool(item.pinned ? "Do not keep on top" : "Keep on top", item.pinned ? mdiPinOff : mdiPin, () => run("pin"))}{/if}
    {#if buttons.includes("minimize")}{@render tool("Minimize", mdiWindowMinimize, () => run("minimize"))}{/if}
    {#if buttons.includes("maximize")}{@render tool(item.maximized ? "Restore" : "Maximize", item.maximized ? mdiWindowRestore : mdiWindowMaximize, () => run("maximize"), places)}{/if}
    {#if buttons.includes("close")}{@render tool("Close", mdiClose, () => run("close"))}{/if}
  {:else}
    <div class="tool handle"><UiButton variant="icon" flat label="Drag to another workspace to swap the two" path={mdiArrowAll} iconSize={16} onpointerdown={event => { if (event.button === 0) onSwap?.(); }} /></div>
    {@render tool("Name and color", mdiPaletteOutline, undefined, look)}
    {@render tool("Move all windows to", mdiExportVariant, undefined, targets)}
    {@render tool("Tile windows", mdiViewGridOutline, () => run("tile"))}
    {@render tool("Minimize all windows", mdiWindowMinimize, () => run("minimize-all"))}
    {@render tool("Restore all windows", mdiDockWindow, () => run("restore-all"))}
  {/if}
</div>

<style>
  .tools { position: absolute; z-index: 1002; display: flex; align-items: center; justify-content: center; border-radius: 8px; background: var(--theme-workbench-surface); box-shadow: 0 1px 6px rgb(0 0 0 / 50%); }
  .tool > :global(.ui-button.ui-button) { width: 28px; height: 28px; }
  .handle > :global(.ui-button.ui-button) { cursor: grab; }
  /* No gap to the toolbar, so the pointer does not lose the choices on its way. */
  .tools .choices { position: absolute; top: 100%; right: 0; display: none; max-width: none; }
  .tools.up .choices { top: auto; bottom: 100%; }
  .tools.left .choices { right: auto; left: 0; }
  .tools.vertical { flex-direction: column; }
  /* In a column the choices open beside the button. */
  .tools.vertical .choices { top: 0; right: 100%; }
  .tools.vertical.up .choices { top: auto; bottom: 0; }
  .tools.vertical.left .choices { right: auto; left: 100%; }
  .tools .tool:hover > .choices, .tools .choices:has(:global(input:focus)) { display: block; }
</style>
