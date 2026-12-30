<script lang="ts">
  import { mdiApplicationExport, mdiArrowAll, mdiCheck, mdiClose, mdiDockWindow, mdiDotsHorizontal, mdiEarth, mdiEarthPlus, mdiExportVariant, mdiPaletteOutline, mdiPin, mdiViewGridOutline, mdiWindowMaximize, mdiWindowMinimize, mdiWindowRestore } from "@mdi/js";
  import type { Snippet } from "svelte";
  import UiButton from "@karatala/ui/UiButton.svelte";
  import UiIcon from "@karatala/ui/UiIcon.svelte";
  import PlaceGrid from "./PlaceGrid.svelte";
  import WorkspaceGrid from "./WorkspaceGrid.svelte";
  import WorkspaceLook from "./WorkspaceLook.svelte";
  import { send } from "./host.ts";
  import type { Cell, Item, Rect } from "./model.ts";

  // The buttons of the window under the pointer (names from fitButtons), or of its workspace. hidden: the buttons that did not fit; they are in the "more" menu.
  // A button with choices and no action of its own opens them on a click (menuOpen Click: App closes them on a click outside and Esc) or under the pointer (Hover). A button with an action keeps its choices under the pointer.
  let { item, cell, cells, buttons = [], hidden = [], rect, isUp = false, isLeft = false, isLate = false, color, bridge, menuOpen = "Click", open, onOpen, onSwap }: { item?: Item; isLate?: boolean; color?: string; cell: Cell; cells: Cell[]; buttons?: string[]; hidden?: string[]; rect: Rect; isUp?: boolean; isLeft?: boolean; bridge?: "right"; menuOpen?: string; open?: string; onOpen?(name?: string): void; onSwap?(): void } = $props();
  const run = (name: string, value: string | number | number[] = "") => {
    send({ type: "command", name, id: item?.id ?? 0, workspace: cell.workspace, value });
    onOpen?.(undefined);
  };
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
{#snippet command(label: string, path: string, name: string)}
  <UiButton role="menuitem" onclick={() => run(name)}><UiIcon {path} size={16} /><span class="ui-menu-caption">{label}</span></UiButton>
{/snippet}
{#snippet more()}
  {#if item}
    {#if hidden.includes("minimize")}{@render command("Minimize", mdiWindowMinimize, "minimize")}{/if}
    {#if hidden.includes("maximize")}{@render command(item.maximized ? "Restore" : "Maximize", item.maximized ? mdiWindowRestore : mdiWindowMaximize, "maximize")}{/if}
    {#if hidden.includes("close")}{@render command("Close", mdiClose, "close")}{/if}
    {@render toggle("Keep on top", mdiPin, item.pinned, "pin")}
    {@render toggle("Show on all workspaces", mdiEarth, item.everywhere, "everywhere")}
    {@render toggle("Always for this program", mdiEarthPlus, Boolean(item.always), "everywhereProgram")}
    {@render targets()}
  {/if}
{/snippet}
{#snippet tool(label: string, path: string, onclick?: () => void, choices?: Snippet, isOn = false)}
  {@const isClick = Boolean(choices && !onclick && menuOpen === "Click")}
  <div class="tool" class:on={isOn} class:open={isClick && open === label} class:hover={!isClick}>
    <UiButton variant="icon" flat {label} {path} iconSize={16} aria-pressed={onclick && isOn ? true : undefined} aria-expanded={isClick ? open === label : undefined} onclick={isClick ? () => onOpen?.(open === label ? undefined : label) : onclick} />
    {#if choices}<div class="choices ui-context-surface" role="menu">{@render choices()}</div>{/if}
  </div>
{/snippet}

<div class="tools" class:up={isUp} class:left={isLeft} class:upright={Boolean(bridge)} class:late={isLate} role="toolbar" aria-label={item ? "Window" : "Workspace"} data-id={item?.id} data-workspace={cell.workspace} style:--from={bridge && cell.active ? 1 : 0} style:--side={color} style:left={`${rect.left}px`} style:top={`${rect.top}px`} style:width={`${rect.width}px`} style:height={`${rect.height}px`}>
  {#if item}
    {#each buttons as name (name)}
      {#if name === "move"}{@render tool("Send to a workspace", mdiApplicationExport, undefined, targets)}
      {:else if name === "everywhere"}{@render tool(item.everywhere ? "On all workspaces: click for this one only" : "Show on all workspaces", mdiEarth, () => run("everywhere"), undefined, item.everywhere)}
      {:else if name === "pin"}{@render tool(item.pinned ? "Kept on top: click to stop" : "Keep on top", mdiPin, () => run("pin"), undefined, item.pinned)}
      {:else if name === "minimize"}{@render tool("Minimize", mdiWindowMinimize, () => run("minimize"))}
      {:else if name === "maximize"}{@render tool(item.maximized ? "Restore" : "Maximize", item.maximized ? mdiWindowRestore : mdiWindowMaximize, () => run("maximize"), places)}
      {:else if name === "close"}{@render tool("Close", mdiClose, () => run("close"))}
      {:else if name === "more"}{@render tool("More", mdiDotsHorizontal, undefined, more)}{/if}
    {/each}
  {:else}
    {@render tool("Name and color", mdiPaletteOutline, undefined, look)}
    <span class="separator"></span>
    {@render tool("Tile windows", mdiViewGridOutline, () => run("tile"))}
    {@render tool("Minimize all windows", mdiWindowMinimize, () => run("minimize-all"))}
    {@render tool("Restore all windows", mdiDockWindow, () => run("restore-all"))}
    <span class="separator"></span>
    {@render tool("Send all windows to", mdiExportVariant, undefined, targets)}
    <!-- At the bottom edge of the workspace, away from the others. -->
    <div class="tool handle"><UiButton variant="icon" flat label="Drag to another workspace to swap the two" path={mdiArrowAll} iconSize={16} onpointerdown={event => { if (event.button === 0) onSwap?.(); }} /></div>
  {/if}
</div>

<style>
  .tools { position: absolute; z-index: 1002; display: flex; align-items: center; justify-content: center; border-radius: 8px; background: var(--karatala-color-surface); box-shadow: 0 1px 6px rgb(0 0 0 / 50%); }
  /* A toolbar and its choices fade in. The toolbar of the current workspace starts at the opacity of its dimmed copy. */
  .tools { animation: tools-in 110ms ease-out backwards; }
  /* The buttons of a window come after a moment. Until then they are not there for the pointer either. */
  .tools.late { animation-name: tools-late; animation-delay: var(--overview-tools-delay, 300ms); }
  @keyframes tools-in { from { opacity: var(--from, 0); } }
  @keyframes tools-late { from { opacity: 0; visibility: hidden; } }
  .tools .choices { animation: choices-in 100ms ease-out backwards; }
  /* Choices that open under the pointer wait longer, so a pointer on its way to another button does not open them. */
  .tools .tool.hover:hover > .choices { animation-name: choices-late; animation-delay: var(--overview-choices-delay, 400ms); }
  @keyframes choices-in { from { opacity: 0; transform: scale(.97); } }
  @keyframes choices-late { from { opacity: 0; visibility: hidden; transform: scale(.97); } }
  @media (prefers-reduced-motion: reduce) { .tools, .tools .choices { animation: none; } }
  .tool > :global(.ui-button.ui-button) { width: 28px; height: 28px; }
  /* A pin that is on keeps its button, in the accent color. */
  .tool.on > :global(.ui-button.ui-button) { color: var(--karatala-color-accent); }
  .handle > :global(.ui-button.ui-button) { cursor: grab; }
  /* No gap to the toolbar, so the pointer does not lose the choices on its way. */
  .tools .choices { position: absolute; top: 100%; right: 0; display: none; max-width: none; }
  .tools.up .choices { top: auto; bottom: 100%; }
  .tools.left .choices { right: auto; left: 0; }
  /* The toolbar of a workspace stands upright at its left, in groups, with the handle at the bottom. Its choices open over the workspace, next to the button. An empty strip to the workspace keeps it under the pointer on its way. */
  /* It has the color of the outline of the workspace and reaches under it, so the two are one shape. */
  .tools.upright { flex-direction: column; justify-content: flex-start; gap: 2px; padding: 6px calc(var(--frame, 4px) + 4px) 6px 0; border-radius: var(--radius, 12px) 0 0 var(--radius, 12px); background: var(--side, #000); box-shadow: none; color: #fff; }
  .tools.upright .tool > :global(.ui-button.ui-button) { color: inherit; }
  .tools.upright .tool { position: relative; }
  .tools.upright .handle { margin-top: auto; }
  .tools.upright .separator { width: 18px; height: 1px; margin: 3px 0; background: rgb(255 255 255 / 28%); }
  .tools.upright .choices { top: 0; right: auto; left: 100%; }
  .tools.upright.up .choices { top: auto; bottom: 0; }
  .tools.upright::before { position: absolute; top: 0; bottom: 0; left: 100%; width: 10px; content: ""; }
  .tools .tool.hover:hover > .choices, .tools .tool.open > .choices, .tools .choices:has(:global(input:focus)) { display: block; }
  .choices :global([role="menuitem"]) { width: 100%; white-space: nowrap; }
  .choices :global([role="menuitemcheckbox"]) { width: 100%; white-space: nowrap; }
</style>
