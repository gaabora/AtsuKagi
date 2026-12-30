<script lang="ts">
  // Global search in the title bar. Ctrl+K focuses it, arrows choose, Enter opens, Escape closes.
  // Results are text only and make no host changes.
  import { onMount } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import { searchEntries, searchSettings, type SearchResult } from "./search";
  import { humanizeHotkey } from "../settings/hotkeys";
  import { commandKey, isCommand } from "../fields/commandKey";
  import type { SettingsStore } from "../settings/store.svelte";

  let { store, onNavigate }: { store: SettingsStore; onNavigate(result: SearchResult): void } = $props();
  const ids = $props.id();

  let root = $state<HTMLDivElement>();
  let input = $state<HTMLInputElement>();
  let query = $state("");
  let open = $state(false);
  let active = $state(0);

  const entries = $derived(searchEntries(store.state, store.hotkeyEntries, store.windowColors ?? []));
  // The programs of Window colors are not in the state: the first time the search opens, it reads them in the background.
  $effect(() => { if (open && store.state) void store.loadWindowColors(); });
  const found = $derived(searchSettings(query, entries));
  const results = $derived(found.results);
  const showList = $derived(open && query.trim() !== "" && Boolean(store.state));
  const statusText = $derived(found.total ? `${results.length} of ${found.total} results. Arrow keys to choose, Enter to open.` : "No results. Try a key, an action name, or a few words from its description.");

  $effect(() => { void query; active = 0; });
  $effect(() => {
    if (!showList) return;
    document.getElementById(`${ids}-option-${active}`)?.scrollIntoView({ block: "nearest" });
  });

  function close(): void { open = false; }

  function choose(idx: number): void {
    const result = results[idx];
    if (!result) return;
    close();
    onNavigate(result);
  }

  function onKeydown(event: KeyboardEvent): void {
    if (event.key === "Escape") {
      if (!showList) return;
      event.preventDefault();
      event.stopPropagation();
      close();
      input?.focus();
    } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      if (!showList) { open = true; return; }
      if (results.length) active = (active + (event.key === "ArrowDown" ? 1 : -1) + results.length) % results.length;
    } else if (event.key === "Enter" && event.target === input && showList && results.length) {
      event.preventDefault();
      choose(active);
    }
  }

  onMount(() => {
    const shortcut = (event: KeyboardEvent) => {
      if (!isCommand(event) || commandKey(event) !== "k" || document.querySelector("[aria-modal='true']")) return;
      event.preventDefault();
      input?.focus();
      input?.select();
      open = true;
    };
    const outside = (event: PointerEvent) => { if (root && !root.contains(event.target as Node)) close(); };
    document.addEventListener("keydown", shortcut);
    document.addEventListener("pointerdown", outside);
    return () => { document.removeEventListener("keydown", shortcut); document.removeEventListener("pointerdown", outside); };
  });
</script>

<div class="settings-search" bind:this={root} role="presentation" onkeydown={onKeydown} onfocusout={event => { if (event.relatedTarget && !root?.contains(event.relatedTarget as Node)) close(); }}>
  <input
    bind:this={input}
    bind:value={query}
    type="search"
    role="combobox"
    aria-label="Search settings, actions and hotkeys"
    aria-autocomplete="list"
    aria-expanded={showList}
    aria-controls={`${ids}-list`}
    aria-activedescendant={showList && results.length ? `${ids}-option-${active}` : undefined}
    placeholder="Search actions or hotkeys (Ctrl+K)"
    autocomplete="off"
    spellcheck="false"
    onfocus={() => open = true}
    oninput={() => open = true} />
  {#if showList}
    <div class="search-popup">
      <div id={`${ids}-list`} role="listbox" aria-label="Search results">
        {#each results as result, idx (`${result.page}|${result.key ?? ""}|${result.action ?? ""}|${result.hotkey ?? ""}`)}
          <Button variant="row" role="option" tabindex={-1} id={`${ids}-option-${idx}`} class="search-result" aria-selected={idx === active} onpointermove={() => active = idx} onclick={() => choose(idx)}>
            <span class="result-title">{result.title}</span>
            <span class="result-path">{result.path}</span>
            {#if result.keys.length}<span class="result-keys">{result.keys.map(hotkey => humanizeHotkey(hotkey)).join(" / ")}</span>{/if}
            {#if result.description}<span class="result-description">{result.description}</span>{/if}
          </Button>
        {/each}
      </div>
      <p role="status">{statusText}</p>
    </div>
  {/if}
</div>

<style>
  .settings-search { position: relative; width: 100%; -webkit-app-region: no-drag; }
  input { width: 100%; }
  .search-popup { position: absolute; top: calc(100% + 4px); right: 0; left: 0; z-index: 1200; min-width: 300px; max-height: min(420px, 70vh); overflow: auto; padding: 4px; border-radius: var(--karatala-radius-popup, 6px); background: var(--karatala-color-popup); box-shadow: var(--ui-popup-shadow, 0 6px 24px rgb(0 0 0 / 35%)); }
  .search-popup :global(.search-result) { display: grid; width: 100%; gap: 1px; padding: 6px 8px; border-radius: var(--karatala-radius-option, 2px); color: var(--karatala-color-text); background: transparent; text-align: left; }
  .search-popup :global(.search-result[aria-selected="true"]) { color: var(--karatala-color-on-accent); background: var(--karatala-color-accent); }
  .result-title { font-weight: var(--ui-weight-strong); }
  .result-path, .result-description, .result-keys { font-size: var(--ui-font-small); opacity: 0.8; }
  .result-keys { font-weight: var(--ui-weight-strong); }
  p { margin: 4px 8px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
</style>
