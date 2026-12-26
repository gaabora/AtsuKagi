<script lang="ts">
  import { mdiClose, mdiCogOutline, mdiMagnify } from "@mdi/js";
  import UiButton from "@karatala/ui/UiButton.svelte";
  import UiDropdown from "@karatala/ui/UiDropdown.svelte";
  import UiIcon from "@karatala/ui/UiIcon.svelte";
  import UiKeycap from "@karatala/ui/UiKeycap.svelte";
  import UiNumberStepper from "@karatala/ui/UiNumberStepper.svelte";
  import UiSegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import UiSwitch from "@karatala/ui/UiSwitch.svelte";
  import Hints from "./Hints.svelte";
  import { send } from "./host.ts";
  import { searchHints, segmentsOf, type Hint, type Item, type Option } from "./model.ts";

  // The middle of the map: the search, then its results, the settings or the name of what is under the pointer, then the hints.
  let { title, status, hints, options, icons, results, chosen, query = $bindable(), isSettings = $bindable(), onChoose, onOpen }: { title: string; status: string; hints: Hint[]; options: Option[]; icons: Record<number, string>; results: Item[]; chosen?: Item; query: string; isSettings: boolean; onChoose(item?: Item): void; onOpen(item: Item): void } = $props();
  let input: HTMLInputElement;
  let list = $state<HTMLElement>();
  let isFocused = $state(false);
  const save = ({ plugin, key }: Option, value: string | number) => send({ type: "setting", plugin, key, value });

  export function focusSearch(): void {
    isSettings = false;
    input.focus();
    input.select();
  }

  function key(event: KeyboardEvent): void {
    if (event.isComposing) return;
    const step = event.key === "ArrowDown" ? 1 : event.key === "ArrowUp" ? -1 : 0;
    if (event.key === "Escape") {
      query = "";
      onChoose();
      input.blur();
    } else if (event.key === "Enter") {
      if (chosen) onOpen(chosen);
    } else if (step) {
      if (chosen) onChoose(results[(results.indexOf(chosen) + step + results.length) % results.length]!);
    } else return;
    event.preventDefault();
    event.stopPropagation();
  }

  $effect(() => { if (chosen) list?.querySelector(`[data-id="${chosen.id}"]`)?.scrollIntoView({ block: "nearest" }); });
</script>

<header>
  <label class="search">
    <UiIcon path={mdiMagnify} size={16} />
    <input bind:this={input} bind:value={query} placeholder="Find a window" aria-label="Find a window" spellcheck="false" autocomplete="off" onkeydown={key} onfocus={() => { isFocused = true; isSettings = false; }} onblur={() => { isFocused = false; }} />
    {#if !isFocused}<UiKeycap text="F" tone="gray" />{/if}
  </label>
  <UiButton class="ui-icon-button" variant="icon" label="Settings" aria-pressed={isSettings} onclick={() => { isSettings = !isSettings; query = ""; }}><UiIcon path={mdiCogOutline} size={18} /></UiButton>
  <UiButton class="ui-icon-button" variant="icon" label="Close the overview" onclick={() => send({ type: "close" })}><UiIcon path={mdiClose} size={18} /></UiButton>
</header>
<div class="body">
  {#if isSettings}
    <div class="settings">
      {#each options as option (`${option.plugin} ${option.key}`)}
        {#if option.type === "boolean"}
          <UiSwitch label={option.label} title={option.description} checked={Boolean(Number(option.value))} onChange={checked => save(option, checked ? 1 : 0)} />
        {:else}
          <div class="row" title={option.description}>
            <span>{option.label}</span>
            {#if segmentsOf(option)}<UiSegmentedControl label={option.label} compact value={String(option.value)} options={segmentsOf(option)!} onChange={value => save(option, value)} />
            {:else if option.options}<UiDropdown label={option.label} value={String(option.value)} options={option.options} onChange={value => save(option, value)} />
            {:else}<UiNumberStepper label={option.label} value={Number(option.value)} {...option.validation} onchange={value => save(option, value)} />{/if}
          </div>
        {/if}
      {/each}
    </div>
    <UiButton onclick={() => send({ type: "settings" })}>All settings</UiButton>
  {:else if query.trim()}
    <div class="results" role="listbox" aria-label="Windows" bind:this={list}>
      {#each results as item (item.id)}
        <div class="result" class:chosen={item === chosen} role="option" tabindex="-1" aria-selected={item === chosen} data-id={item.id} data-workspace={item.workspace} onclick={() => onOpen(item)} onkeydown={key}>
          <img src={icons[item.id]} alt="" draggable="false" />
          <span class="title">{item.title || item.app}</span>
          <span class="number">{item.workspace}</span>
        </div>
      {:else}<p>No windows found</p>{/each}
    </div>
  {:else}
    <h1>{title}</h1>
    <p>{status}</p>
  {/if}
</div>
<footer><Hints hints={isFocused ? searchHints : hints} /></footer>

<style>
  /* Search, settings and close in one row, all as high as the search. */
  header { display: flex; align-items: center; gap: 6px; width: 100%; }
  header :global(.ui-icon-button.ui-icon-button) { flex: none; width: 34px; height: 34px; }
  .search { display: flex; flex: 1; align-items: center; gap: 8px; height: 34px; padding: 0 8px 0 10px; border-radius: 8px; background: var(--karatala-color-field); color: var(--karatala-color-muted); }
  .search:focus-within { outline: 1px solid var(--karatala-color-accent); }
  input { flex: 1; min-width: 0; height: 100%; padding: 0; border: 0; outline: none; background: transparent; color: var(--karatala-color-text); }
  .body { display: flex; flex-direction: column; align-items: center; justify-content: safe center; gap: 8px; width: 100%; min-height: 0; overflow-y: auto; }
  h1 { max-height: 2.6em; margin: 0; overflow: hidden; font-size: 20px; font-weight: var(--ui-weight-strong); line-height: 1.3; overflow-wrap: anywhere; }
  p { min-height: 1.35em; margin: 0; color: var(--karatala-color-muted); }
  .results { align-self: center; width: min(720px, 100%); margin-bottom: auto; }
  .result { display: flex; align-items: center; gap: 10px; height: 32px; padding: 0 10px; border-radius: 6px; text-align: left; cursor: pointer; }
  .result.chosen { background: var(--karatala-color-accent); color: #fff; }
  .result img { width: 20px; height: 20px; object-fit: contain; }
  .title { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .number { opacity: .7; }
  .settings { display: grid; grid-template-columns: repeat(auto-fit, minmax(380px, 1fr)); column-gap: 40px; width: min(920px, 100%); text-align: left; }
  .row { display: flex; align-items: center; justify-content: space-between; gap: 16px; min-height: 36px; }
  .row > span { flex: none; }
</style>
