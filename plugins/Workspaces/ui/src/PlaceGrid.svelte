<script lang="ts">
  import UiButton from "@karatala/ui/UiButton.svelte";

  let { onChoose }: { onChoose(part: number[]): void } = $props();
  /** Left, top, right and bottom as parts of the screen. Three in a row: first as the places lie on the screen, then columns. */
  const places: [string, [number, number, number, number]][] = [
    ["Top left", [0, 0, 1 / 2, 1 / 2]], ["Top half", [0, 0, 1, 1 / 2]], ["Top right", [1 / 2, 0, 1, 1 / 2]],
    ["Left half", [0, 0, 1 / 2, 1]], ["Center", [1 / 6, 1 / 8, 5 / 6, 7 / 8]], ["Right half", [1 / 2, 0, 1, 1]],
    ["Bottom left", [0, 1 / 2, 1 / 2, 1]], ["Bottom half", [0, 1 / 2, 1, 1]], ["Bottom right", [1 / 2, 1 / 2, 1, 1]],
    ["Left third", [0, 0, 1 / 3, 1]], ["Middle third", [1 / 3, 0, 2 / 3, 1]], ["Right third", [2 / 3, 0, 1, 1]],
    ["Left two thirds", [0, 0, 2 / 3, 1]], ["Whole screen", [0, 0, 1, 1]], ["Right two thirds", [1 / 3, 0, 1, 1]],
  ];
</script>

<div class="grid">
  {#each places as [label, part] (label)}
    {@const [left, top, right, bottom] = part}
    <UiButton role="menuitem" {label} onclick={() => onChoose(part)}>
      <svg viewBox="0 0 36 24" width="36" height="24" aria-hidden="true"><rect x="1" y="1" width="34" height="22" rx="3" /><rect class="part" x={3 + left * 30} y={3 + top * 18} width={(right - left) * 30} height={(bottom - top) * 18} rx="1.5" /></svg>
    </UiButton>
  {/each}
</div>

<style>
  .grid { display: grid; grid-template-columns: repeat(3, auto); gap: 4px; }
  .grid :global(.ui-button.ui-button.ui-button.ui-button) { justify-content: center; height: auto; padding: 5px; }
  svg { fill: none; stroke: currentColor; stroke-width: 1.4; }
  .part { fill: var(--theme-workbench-accent); stroke: none; }
</style>
