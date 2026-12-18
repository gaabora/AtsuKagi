<script lang="ts">
  import Icon from "@karatala/ui/UiIcon.svelte";
  import type { ClipboardModel } from "../model/clipboard.svelte";
  import { icons } from "./icons";

  // Search field. The field look and the bottom focus line come from the shared controls.css input style.
  let { model, input = $bindable(), placeholder = "Search clipboard" }: { model: ClipboardModel; input?: HTMLInputElement; placeholder?: string } = $props();
</script>

<span class="search">
  <span class="search-icon"><Icon path={icons.search} size={16} /></span>
  <input bind:this={input} type="search" {placeholder} aria-label="Search clipboard" value={model.query} oninput={event => model.setQuery(event.currentTarget.value)} spellcheck="false" autocomplete="off" style="width:100%;height:30px;padding-left:28px" />
</span>

<style>
  .search { position: relative; display: flex; flex: 1; min-width: 0; }
  .search-icon { position: absolute; left: 7px; top: 7px; display: flex; color: var(--theme-workbench-muted); pointer-events: none; }
</style>
