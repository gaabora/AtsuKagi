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
  import Results from "./Results.svelte";
  import { segmentsOf, type Hint, type Option } from "./model.ts";
  import { hintsOf, nextResult, type Result } from "./search.ts";

  // The middle of the map: the search, then its results, the settings or the name of what is under the pointer, then the hints.
  let { title, status, hints, options, icons, foundIcons, finds, isWaiting, results, chosen, query = $bindable(), isSettings = $bindable(), onChoose, onOpen, onEnter }: { title: string; status: string; hints: Hint[]; options: Option[]; icons: Record<number, string>; foundIcons: Record<number, string>; finds: boolean; isWaiting: boolean; results: Result[]; chosen?: Result; query: string; isSettings: boolean; onChoose(result?: Result): void; onOpen(result: Result, isNew: boolean): void; onEnter(isNew: boolean): void } = $props();
  let input: HTMLInputElement;
  const searchName = $derived(finds ? "Search windows, programs, actions" : "Find a window");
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
      onEnter(event.shiftKey);
    } else if (step) {
      onChoose(nextResult(results, chosen, step));
    } else return;
    event.preventDefault();
    event.stopPropagation();
  }
</script>

<header>
  <label class="search">
    <UiIcon path={mdiMagnify} size={16} />
    <input bind:this={input} bind:value={query} placeholder={searchName} aria-label={searchName} spellcheck="false" autocomplete="off" onkeydown={key} onfocus={() => { isFocused = true; isSettings = false; }} onblur={() => { isFocused = false; }} />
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
    <Results {results} {chosen} {icons} {foundIcons} hasGroups={finds} {isWaiting} {onOpen} />
  {:else}
    <h1>{title}</h1>
    <p>{status}</p>
  {/if}
</div>
<!-- The settings need the room of the hints. -->
{#if !isSettings}<footer><Hints hints={isFocused ? hintsOf(chosen) : hints} /></footer>{/if}

<style>
  /* Search, settings and close in one row, all as high as the search. */
  header { display: flex; align-items: center; gap: 6px; width: 100%; }
  header :global(.ui-icon-button.ui-icon-button) { flex: none; width: 34px; height: 34px; }
  .search { display: flex; flex: 1; min-width: 0; align-items: center; gap: 8px; height: 34px; padding: 0 8px 0 10px; border-radius: 8px; background: var(--karatala-color-field); color: var(--karatala-color-muted); }
  .search:focus-within { outline: 1px solid var(--karatala-color-accent); }
  /* The box around the field has the outline. The shared style of text fields (a line at the bottom, its own corners and background) is stronger than a rule of this file, so it needs !important here. */
  input { flex: 1; min-width: 0; height: 100%; padding: 0 !important; border: 0 !important; border-radius: 0 !important; outline: none; background: transparent !important; color: var(--karatala-color-text); }
  .body { display: flex; flex-direction: column; align-items: center; justify-content: safe center; gap: 8px; width: 100%; min-height: 0; overflow-y: auto; }
  h1 { max-height: 2.6em; margin: 0; overflow: hidden; font-size: 20px; font-weight: var(--ui-weight-strong); line-height: 1.3; overflow-wrap: anywhere; }
  p { min-height: 1.35em; margin: 0; color: var(--karatala-color-muted); }
  .settings { display: grid; grid-template-columns: repeat(auto-fit, minmax(380px, 1fr)); column-gap: 40px; width: min(920px, 100%); text-align: left; }
  .row { display: flex; align-items: center; justify-content: space-between; gap: 16px; min-height: 36px; }
  .row > span { flex: none; }
  /* Room for two rows of hints, so the name above does not jump when a second row comes. */
  footer { display: grid; align-content: end; min-height: 56px; }
  .body { scrollbar-width: thin; scrollbar-color: var(--theme-workbench-border) transparent; }
</style>
