<script lang="ts">
  import UiKeycap from "@karatala/ui/UiKeycap.svelte";
  import type { Hint } from "./model.ts";

  let { hints }: { hints: Hint[] } = $props();
</script>

<div class="hints">
  {#each hints as hint (`${hint.text} ${hint.mouse} ${hint.drag}`)}
    <span class="hint">
      {#if hint.key}<UiKeycap text={hint.key} tone="gray" />{/if}
      {#if hint.mouse}
        <svg viewBox="0 0 24 22" width="24" height="22" aria-hidden="true">
          {#if hint.mouse === "left"}<path d="M11.3 2.2A6 6 0 0 0 6 8v2h5.3z" class="pressed" />
          {:else if hint.mouse === "right"}<path d="M12.7 2.2A6 6 0 0 1 18 8v2h-5.3z" class="pressed" />
          {:else}<rect x="10.2" y="4" width="3.6" height="7" rx="1.8" class="pressed" />{/if}
          <rect x="6" y="2" width="12" height="18" rx="6" />
          {#if hint.drag}<path d="M3.5 8 1 11l2.5 3M20.5 8 23 11l-2.5 3" />{/if}
        </svg>
      {/if}
      {hint.text}
    </span>
  {/each}
</div>

<style>
  .hints { display: flex; flex-wrap: wrap; justify-content: center; gap: 8px 18px; color: var(--theme-workbench-muted); }
  .hint { display: inline-flex; align-items: center; gap: 5px; min-height: 24px; white-space: nowrap; }
  svg { fill: none; stroke: currentColor; stroke-width: 1.4; }
  .pressed { fill: var(--theme-workbench-accent); stroke: none; }
</style>
