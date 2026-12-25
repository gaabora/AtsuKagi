<script lang="ts">
  import type { SourceApp } from "../model/types.ts";

  // The icon of the program that copied. Haribol! sends the icons after the entries; until then, and for an unknown program, a letter stands in.
  let { source, icon, size = 28 }: { source: SourceApp; icon?: string; size?: number } = $props();
  const hue = $derived([...source.name].reduce((sum, letter) => (sum * 31 + letter.charCodeAt(0)) % 360, 7));
</script>

{#if icon}
  <img class="source-icon" src={icon} alt={source.name} title={source.name} width={size} height={size} draggable="false" />
{:else if source.name}
  <span class="source-badge" title={source.name} style:--badge-color={`hsl(${hue} 45% 45%)`} style:--badge-size={`${size}px`}>{source.name.charAt(0).toUpperCase()}</span>
{/if}

<style>
  .source-icon { flex: none; }
  .source-badge { display: inline-grid; flex: none; place-items: center; width: var(--badge-size); height: var(--badge-size); border-radius: 7px; background: var(--badge-color); color: #fff; font-weight: var(--ui-weight-strong); font-size: calc(var(--badge-size) * 0.48); text-shadow: 0 1px 1px rgb(0 0 0 / 35%); }
</style>
