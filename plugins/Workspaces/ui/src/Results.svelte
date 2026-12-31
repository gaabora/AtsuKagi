<script lang="ts">
  import { mdiApplicationOutline, mdiLightningBolt } from "@mdi/js";
  import UiIcon from "@karatala/ui/UiIcon.svelte";
  import UiKeycap from "@karatala/ui/UiKeycap.svelte";
  import type { Result } from "./search.ts";

  // The results of the search. hasGroups: Haribol! finds programs and actions too, so each group has its name.
  let { results, chosen, icons, foundIcons, hasGroups, isWaiting, onOpen }: { results: Result[]; chosen?: Result; icons: Record<number, string>; foundIcons: Record<number, string>; hasGroups: boolean; isWaiting: boolean; onOpen(result: Result, isNew: boolean): void } = $props();
  const names = { window: "Windows", program: "Programs", action: "Actions" };
  let list: HTMLElement;

  $effect(() => { if (chosen) list.querySelector(`[data-result="${chosen.key}"]`)?.scrollIntoView({ block: "nearest" }); });
</script>

<div class="results" role="listbox" aria-label="Results" bind:this={list}>
  {#each results as result, idx (result.key)}
    {#if hasGroups && result.kind !== results[idx - 1]?.kind}<div class="group" role="presentation">{names[result.kind]}</div>{/if}
    {@const item = result.kind === "window" ? result.item : undefined}
    <!-- The keys go to the search field. -->
    <!-- svelte-ignore a11y_click_events_have_key_events -->
    <div class="result" class:chosen={result.key === chosen?.key} role="option" tabindex="-1" aria-selected={result.key === chosen?.key} data-result={result.key} data-id={item?.id} data-workspace={item?.workspace} title={result.kind === "program" ? result.program.file : undefined} onclick={event => onOpen(result, event.shiftKey)}>
      {#if result.kind === "window"}
        <img src={icons[result.item.id]} alt="" draggable="false" />
        <span class="title">{result.item.title || result.item.app}</span>
        <span class="muted">{result.item.workspace}</span>
      {:else if result.kind === "program"}
        {#if foundIcons[result.program.id]}<img src={foundIcons[result.program.id]} alt="" draggable="false" />{:else}<UiIcon path={mdiApplicationOutline} size={20} />{/if}
        <span class="title">{result.program.name}{#if result.program.short}<span class="short" title="Short name">{result.program.short}</span>{/if}{#if result.folder}<span class="muted folder">{result.folder}</span>{/if}</span>
        {#if result.workspace}<span class="muted">{result.workspace}</span>{/if}
      {:else}
        <UiIcon path={mdiLightningBolt} size={20} />
        <span class="title">{result.action.name}</span>
        <span class="keys">{#each result.action.keys as key}<UiKeycap text={key} tone="gray" />{/each}</span>
      {/if}
    </div>
  {:else}{#if !isWaiting}<p>{hasGroups ? "Nothing found" : "No windows found"}</p>{/if}{/each}
</div>

<style>
  p { margin: 0; color: var(--karatala-color-muted); }
  .results { align-self: center; width: min(720px, 100%); margin-bottom: auto; }
  .group { padding: 6px 10px 2px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); text-align: left; }
  .result { display: flex; align-items: center; gap: 10px; height: 32px; padding: 0 10px; border-radius: 6px; text-align: left; cursor: pointer; }
  .result.chosen { background: var(--karatala-color-accent); color: #fff; }
  .result img { flex: none; width: 20px; height: 20px; object-fit: contain; }
  .title { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .muted { opacity: .7; }
  .folder { margin-left: 10px; font-size: var(--ui-font-small); }
  .short { margin-left: 8px; padding: 1px 6px; border-radius: 4px; background: rgb(127 127 127 / 28%); font-size: var(--ui-font-small); }
  .keys { display: flex; flex: none; gap: 4px; }
</style>
