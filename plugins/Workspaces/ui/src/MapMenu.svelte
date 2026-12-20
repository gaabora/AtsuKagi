<script lang="ts">
  import { mdiClose, mdiPin, mdiPinOff, mdiViewGridOutline, mdiWindowMinimize, mdiWindowRestore } from "@mdi/js";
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
  /** Left, top, right and bottom as parts of the screen. Three in a row: first as the places lie on the screen, then columns. */
  const places: [string, number[]][] = [
    ["Top left", [0, 0, 1 / 2, 1 / 2]], ["Top half", [0, 0, 1, 1 / 2]], ["Top right", [1 / 2, 0, 1, 1 / 2]],
    ["Left half", [0, 0, 1 / 2, 1]], ["Center", [1 / 6, 1 / 8, 5 / 6, 7 / 8]], ["Right half", [1 / 2, 0, 1, 1]],
    ["Bottom left", [0, 1 / 2, 1 / 2, 1]], ["Bottom half", [0, 1 / 2, 1, 1]], ["Bottom right", [1 / 2, 1 / 2, 1, 1]],
    ["Left third", [0, 0, 1 / 3, 1]], ["Middle third", [1 / 3, 0, 2 / 3, 1]], ["Right third", [2 / 3, 0, 1, 1]],
    ["Left two thirds", [0, 0, 2 / 3, 1]], ["Whole screen", [0, 0, 1, 1]], ["Right two thirds", [1 / 3, 0, 1, 1]],
  ];
  // As the workspaces lie on the map. The middle is the control center.
  const grid = [8, 1, 2, 7, 0, 3, 6, 5, 4].map(workspace => cells.find(target => target.workspace === workspace));
  const titleOf = (target: Cell) => target.name ? `${target.workspace}  ${target.name}` : `Workspace ${target.workspace}`;
  // Each change is saved at once, so the menu closes without a question.
  const look = (name: string, color: string) => send({ type: "command", name: "look", workspace: cell.workspace, value: name, color });
  const run = (name: string, value?: string | number | number[]) => () => { send({ type: "command", name, id: item?.id ?? 0, workspace: cell.workspace, value: value ?? "" }); onClose(); };
</script>

{#snippet workspaceList(command: string)}
  <div class="choices">
    {#each grid as target}
      {#if target}
        <UiButton role="menuitem" class="workspace" label={titleOf(target)} style={target.color ? `--workspace:#${target.color}` : ""} disabled={target.workspace === cell.workspace} onclick={run(command, target.workspace)}><b>{target.workspace}</b>{#if target.name}<span class="ui-menu-caption">{target.name}</span>{/if}</UiButton>
      {:else}<span></span>{/if}
    {/each}
  </div>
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
      <UiContextAction label="Close" tone="danger" onclick={run("close")}><UiIcon path={mdiClose} size={16} /></UiContextAction>
    </div>
    <div class="ui-context-separator" role="separator"></div>
    {#if !item.minimized}
      <UiContextSubmenu label="Place">
        <div class="choices">
          {#each places as [label, part] (label)}
            {@const [left, top, right, bottom] = part as [number, number, number, number]}
            <UiButton role="menuitem" class="place" {label} onclick={run("place", part)}>
              <svg viewBox="0 0 36 24" width="36" height="24" aria-hidden="true"><rect x="1" y="1" width="34" height="22" rx="3" /><rect class="part" x={3 + left * 30} y={3 + top * 18} width={(right - left) * 30} height={(bottom - top) * 18} rx="1.5" /></svg>
            </UiButton>
          {/each}
        </div>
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
  .choices { display: grid; grid-template-columns: repeat(3, auto); gap: 4px; }
  .choices :global(.ui-button.ui-button.ui-button.ui-button) { justify-content: center; height: auto; padding: 5px; }
  .choices :global(.workspace.ui-button.ui-button.ui-button) { flex-direction: column; gap: 0; width: 72px; height: 42px; background: color-mix(in srgb, var(--workspace, var(--theme-workbench-foreground)) 22%, transparent); }
  .choices :global(.workspace .ui-menu-caption) { max-width: 100%; font-size: var(--ui-font-small); }
  .choices svg { fill: none; stroke: currentColor; stroke-width: 1.4; }
  .choices .part { fill: var(--theme-workbench-accent); stroke: none; }
  .look { display: grid; gap: 8px; padding: 6px 8px; }
  input { width: 100%; height: 27px; padding: 0 8px; border: 0; border-radius: var(--karatala-radius-field, 6px); outline: none; background: var(--theme-workbench-input); color: inherit; }
  input:focus { box-shadow: inset 0 -2px 0 var(--theme-workbench-accent); }
  .colors { display: flex; gap: 4px; }
  .colors :global(button.swatch.swatch) { display: grid; place-items: center; width: 22px; height: 22px; padding: 0; border: 0; border-radius: 4px; background: var(--swatch, var(--theme-workbench-raised)); color: inherit; cursor: pointer; }
  .colors :global(button.swatch.chosen) { box-shadow: inset 0 0 0 2px var(--theme-workbench-foreground); }
</style>
