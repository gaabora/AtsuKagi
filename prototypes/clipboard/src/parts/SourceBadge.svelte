<script lang="ts">
  import type { SourceApp } from "../model/types";

  // A stand-in for the program icon. The host will give the real icon of the source window.
  let { source, size = 28 }: { source: SourceApp; size?: number } = $props();
</script>

<span class="source-badge" title={source.name} style:--badge-color={source.color} style:--badge-size={`${size}px`}>{source.name.charAt(0)}</span>

<style>
  .source-badge { display: inline-grid; flex: none; place-items: center; width: var(--badge-size); height: var(--badge-size); border-radius: 7px; background: var(--badge-color); color: #fff; font-weight: var(--ui-weight-strong); font-size: calc(var(--badge-size) * 0.48); text-shadow: 0 1px 1px rgb(0 0 0 / 35%); }
</style>
