<script lang="ts">
  import UiButton from "@karatala/ui/UiButton.svelte";
  import { titleOf, type Cell } from "./model.ts";

  let { cells, current, onChoose }: { cells: Cell[]; current: number; onChoose(workspace: number): void } = $props();
  // As the workspaces lie on the map. The middle is the control center.
  const grid = $derived([8, 1, 2, 7, 0, 3, 6, 5, 4].map(workspace => cells.find(target => target.workspace === workspace)));
</script>

<div class="grid">
  {#each grid as target}
    {#if target}
      <UiButton role="menuitem" label={titleOf(target)} style={target.color ? `--workspace:#${target.color}` : ""} disabled={target.workspace === current} onclick={() => onChoose(target.workspace)}><b>{target.workspace}</b>{#if target.name}<span class="ui-menu-caption">{target.name}</span>{/if}</UiButton>
    {:else}<span></span>{/if}
  {/each}
</div>

<style>
  .grid { display: grid; grid-template-columns: repeat(3, auto); gap: 4px; }
  .grid :global(.ui-button.ui-button.ui-button.ui-button) { flex-direction: column; justify-content: center; gap: 0; width: 72px; height: 42px; padding: 5px; background: color-mix(in srgb, var(--workspace, var(--theme-workbench-foreground)) 22%, transparent); }
  .grid :global(.ui-menu-caption) { max-width: 100%; font-size: var(--ui-font-small); }
</style>
