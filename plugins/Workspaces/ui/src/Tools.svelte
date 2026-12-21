<script lang="ts">
  import { mdiApplicationExport, mdiArrowAll, mdiCheck, mdiClose, mdiDockWindow, mdiDotsHorizontal, mdiEarth, mdiExportVariant, mdiPaletteOutline, mdiPin, mdiViewGridOutline, mdiWindowMaximize, mdiWindowMinimize, mdiWindowRestore } from "@mdi/js";
  import type { Snippet } from "svelte";
  import UiButton from "@karatala/ui/UiButton.svelte";
  import UiIcon from "@karatala/ui/UiIcon.svelte";
  import PlaceGrid from "./PlaceGrid.svelte";
  import WorkspaceGrid from "./WorkspaceGrid.svelte";
  import WorkspaceLook from "./WorkspaceLook.svelte";
  import { send } from "./host.ts";
  import type { Cell, Item, Rect } from "./model.ts";

  // The buttons of the window under the pointer (names from windowButtons), or of its workspace. A button with more choices shows them under the pointer.
  let { item, cell, cells, buttons = [], rect, isUp = false, isLeft = false, isVertical = false, onSwap }: { item?: Item; cell: Cell; cells: Cell[]; buttons?: string[]; rect: Rect; isUp?: boolean; isLeft?: boolean; isVertical?: boolean; onSwap?(): void } = $props();
  const run = (name: string, value: string | number | number[] = "") => send({ type: "command", name, id: item?.id ?? 0, workspace: cell.workspace, value });
</script>

{#snippet places()}<PlaceGrid onChoose={part => run("place", part)} />{/snippet}
{#snippet targets()}
  <div class="ui-context-heading">{item ? "Send the window to" : "Send all windows to"}</div>
  <WorkspaceGrid {cells} current={cell.workspace} onChoose={workspace => run(item ? "move" : "move-all", workspace)} />
{/snippet}
{#snippet look()}<WorkspaceLook {cell} onDone={() => {}} />{/snippet}
{#snippet toggle(label: string, path: string, isOn: boolean, name: string)}
  <UiButton role="menuitemcheckbox" aria-checked={isOn} onclick={() => run(name)}><UiIcon {path} size={16} /><span class="ui-menu-caption">{label}</span>{#if isOn}<UiIcon path={mdiCheck} size={16} />{/if}</UiButton>
{/snippet}
{#snippet more()}
  {#if item}
    {@render toggle("Keep on top", mdiPin, item.pinned, "pin")}
    {@render toggle("Show on all workspaces", mdiEarth, item.everywhere, "everywhere")}
    {@render targets()}
  {/if}
{/snippet}
{#snippet tool(label: string, path: string, onclick?: () => void, choices?: Snippet, isOn = false)}
  <div class="tool" class:on={isOn}>
    <UiButton variant="icon" flat {label} {path} iconSize={16} aria-pressed={onclick && isOn ? true : undefined} {onclick} />
    {#if choices}<div class="choices ui-context-surface" role="menu">{@render choices()}</div>{/if}
  </div>
{/snippet}

<div class="tools" class:up={isUp} class:left={isLeft} class:vertical={isVertical} role="toolbar" aria-orientation={isVertical ? "vertical" : "horizontal"} aria-label={item ? "Window" : "Workspace"} data-id={item?.id} data-workspace={cell.workspace} style:left={`${rect.left}px`} style:top={`${rect.top}px`} style:width={`${rect.width}px`} style:height={`${rect.height}px`}>
  {#if item}
    <!-- A column has the reverse order: Close at the top, as in the corner of a title bar, and "More" at the bottom. -->
    {#each isVertical ? [...buttons].reverse() : buttons as name (name)}
      {#if name === "move"}{@render tool("Send to a workspace", mdiApplicationExport, undefined, targets)}
      {:else if name === "everywhere"}{@render tool(item.everywhere ? "On all workspaces: click for this one only" : "Show on all workspaces", mdiEarth, () => run("everywhere"), undefined, item.everywhere)}
      {:else if name === "pin"}{@render tool(item.pinned ? "Kept on top: click to stop" : "Keep on top", mdiPin, () => run("pin"), undefined, item.pinned)}
      {:else if name === "minimize"}{@render tool("Minimize", mdiWindowMinimize, () => run("minimize"))}
      {:else if name === "maximize"}{@render tool(item.maximized ? "Restore" : "Maximize", item.maximized ? mdiWindowRestore : mdiWindowMaximize, () => run("maximize"), places)}
      {:else if name === "close"}{@render tool("Close", mdiClose, () => run("close"))}
      {:else if name === "more"}{@render tool("More", mdiDotsHorizontal, undefined, more)}{/if}
    {/each}
  {:else}
    <div class="tool handle"><UiButton variant="icon" flat label="Drag to another workspace to swap the two" path={mdiArrowAll} iconSize={16} onpointerdown={event => { if (event.button === 0) onSwap?.(); }} /></div>
    {@render tool("Name and color", mdiPaletteOutline, undefined, look)}
    {@render tool("Send all windows to", mdiExportVariant, undefined, targets)}
    {@render tool("Tile windows", mdiViewGridOutline, () => run("tile"))}
    {@render tool("Minimize all windows", mdiWindowMinimize, () => run("minimize-all"))}
    {@render tool("Restore all windows", mdiDockWindow, () => run("restore-all"))}
  {/if}
</div>

<style>
  .tools { position: absolute; z-index: 1002; display: flex; align-items: center; justify-content: center; border-radius: 8px; background: var(--theme-workbench-surface); box-shadow: 0 1px 6px rgb(0 0 0 / 50%); }
  .tool > :global(.ui-button.ui-button) { width: 28px; height: 28px; }
  /* A pin that is on keeps its button, in the accent color. */
  .tool.on > :global(.ui-button.ui-button) { color: var(--theme-workbench-accent); }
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
  .choices :global([role="menuitemcheckbox"]) { width: 100%; white-space: nowrap; }
</style>
