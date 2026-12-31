<script lang="ts">
  // The mouse with the part that was used. The shape is the one of plugins/Workspaces/ui/src/Hints.svelte.
  import type { MousePart } from "./history";
  let { part }: { part: MousePart } = $props();
</script>

<svg class="mouse" viewBox="0 0 24 22" width="28" height="26" aria-hidden="true">
  {#if part === "left"}<path d="M11.3 2.2A6 6 0 0 0 6 8v2h5.3z" class="pressed left" />
  {:else if part === "right"}<path d="M12.7 2.2A6 6 0 0 1 18 8v2h-5.3z" class="pressed right" />
  {:else if part === "back"}<rect x="4" y="12" width="3" height="4" rx="1" class="pressed" />
  {:else if part === "forward"}<rect x="4" y="7" width="3" height="4" rx="1" class="pressed" />
  {:else}<rect x="10.2" y="4" width="3.6" height="7" rx="1.8" class="pressed" />{/if}
  <rect x="6" y="2" width="12" height="18" rx="6" />
  {#if part === "up"}<path d="M19.5 7.5 21.5 5l2 2.5" />
  {:else if part === "down"}<path d="M19.5 5l2 2.5 2-2.5" />
  {:else if part === "wheel-left"}<path d="M3.5 5 1 7.5 3.5 10" />
  {:else if part === "wheel-right"}<path d="M20.5 5 23 7.5 20.5 10" />{/if}
</svg>

<style>
  svg { fill: none; stroke: currentColor; stroke-width: 1.4; }
  .pressed { fill: var(--karatala-color-accent); stroke: none; }
  /* The colors of the circles at the pointer (native/windows/src/click_circles.rs). */
  .left { fill: #3b9eff; }
  .right { fill: #ff9f3b; }
</style>
