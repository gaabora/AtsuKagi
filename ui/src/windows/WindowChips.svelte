<script lang="ts">
  // Chosen items as chips with a cross. After a removal the focus goes to the next cross.
  import { tick } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";

  let { label, items, onRemove }: { label: string; items: { value: string; label: string; problem?: string }[]; onRemove(value: string): void } = $props();
  const CROSS = "M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z";
  let list = $state<HTMLElement | null>(null);

  async function remove(idx: number): Promise<void> {
    onRemove(items[idx]!.value);
    await tick();
    const crosses = list?.querySelectorAll<HTMLElement>("button");
    crosses?.[Math.min(idx, crosses.length - 1)]?.focus();
  }
</script>

{#if items.length}
  <ul class="window-chips" aria-label={label} bind:this={list}>
    {#each items as item, idx (item.value)}
      <li class="window-chip" class:has-problem={!!item.problem} data-value={item.value} title={item.problem}>
        <span>{item.label}{item.problem ? ` (${item.problem})` : ""}</span>
        <Button variant="icon" filled={false} size={20} iconSize={12} path={CROSS} label={`Remove ${item.label}`} onclick={() => remove(idx)} />
      </li>
    {/each}
  </ul>
{/if}

<style>
  .window-chips { display: flex; flex-wrap: wrap; gap: 4px; min-width: 0; margin: 0; padding: 0; list-style: none; }
  .window-chip { display: inline-flex; align-items: center; gap: 2px; min-width: 0; max-width: 100%; padding: 1px 2px 1px 8px; border-radius: var(--karatala-radius-control, 5px); background: color-mix(in srgb, var(--theme-workbench-foreground) 10%, transparent); }
  .window-chip > span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .window-chip.has-problem > span { color: var(--delete); }
</style>
