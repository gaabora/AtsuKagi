<script lang="ts">
  // Title bar button: press a key combination, see every binding with it (exact first). Escape cancels; a click on a result opens it.
  // The page reads the keys itself, so a combination that Windows takes first (for example Win+L) does not reach it.
  import IconButton from "@karatala/ui/UiButton.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import MiniPopup from "@karatala/ui/UiMiniPopup.svelte";
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import { hotkeyKeycaps, humanizeHotkey, type ModifierName } from "../settings/hotkeys";
  import { searchEntries, type SearchResult } from "./search";
  import { KeyMatch, isModifierKey, keyNameOf, modifiersOfEvent, pressedText, searchByKeys, type KeySearchResult, type PressedKeys } from "./keySearch";
  import type { SettingsStore } from "../settings/store.svelte";

  let { store, onNavigate }: { store: SettingsStore; onNavigate(result: SearchResult): void } = $props();
  const KEYBOARD = "M20 5H4a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2m-9 3h2v2h-2zm0 3h2v2h-2zM8 8h2v2H8zm0 3h2v2H8zm-1 2H5v-2h2zm0-3H5V8h2zm9 7H8v-2h8zm0-4h-2v-2h2zm0-3h-2V8h2zm3 3h-2v-2h2zm0-3h-2V8h2z";
  const GROUPS: Record<number, string> = { [KeyMatch.Exact]: "This combination", [KeyMatch.OtherModifiers]: "Same key, other modifiers", [KeyMatch.Partial]: "Partly the same" };

  let host = $state<HTMLElement | null>(null);
  // The popup is placed at the button itself: the wrapper has display: contents and no box.
  const trigger = $derived(host?.querySelector<HTMLElement>("button") ?? null);
  let open = $state(false);
  let listening = $state(false);
  let held = $state<Set<ModifierName>>(new Set());
  let pressed = $state<PressedKeys | null>(null);

  const results = $derived(pressed ? searchByKeys(pressed, searchEntries(store.state, store.hotkeyEntries)) : []);
  const heldText = $derived(pressedText({ modifiers: held, key: "" }));

  function start(): void { open = true; listening = true; pressed = null; held = new Set(); }
  function close(): void { open = false; listening = false; }
  function finish(next: PressedKeys): void { pressed = next; listening = false; held = new Set(); }

  // While listening, every key goes to the search: nothing else in the page reacts to it.
  function keydown(event: KeyboardEvent): void {
    if (!listening) return;
    event.preventDefault();
    event.stopPropagation();
    if (event.key === "Escape" && !event.ctrlKey && !event.altKey && !event.shiftKey && !event.metaKey) { close(); return; }
    if (isModifierKey(event)) { held = modifiersOfEvent(event); return; }
    finish({ modifiers: modifiersOfEvent(event), key: keyNameOf(event) });
  }
  // Modifiers alone: the search starts when the last one is released.
  function keyup(event: KeyboardEvent): void {
    if (!listening || !isModifierKey(event)) return;
    event.preventDefault();
    event.stopPropagation();
    const still = modifiersOfEvent(event);
    if (still.size === 0 && held.size) finish({ modifiers: held, key: "" });
  }

  function choose(result: KeySearchResult): void {
    close();
    onNavigate({ ...result, score: result.match });
  }
  const keysOf = (hotkey: string) => hotkeyKeycaps(hotkey);
</script>

<svelte:window onkeydowncapture={keydown} onkeyupcapture={keyup} />

<span bind:this={host} class="key-search">
  <IconButton variant="icon" filled={false} path={KEYBOARD} label="Search by key" active={open} onclick={() => open ? close() : start()} />
</span>

{#if open}
  <MiniPopup title="Search by key" {trigger} side="bottom" align="end" width={380} onClose={() => { close(); }} onFocusReturn={() => trigger?.focus()}>
    <div class="key-search-body" data-key-search>
      {#if listening}
        <p class="key-search-prompt" role="status">{heldText ? `${heldText} + ...` : "Press a key or a key combination. Escape cancels."}</p>
      {:else if pressed}
        <div class="key-search-pressed">
          <span class="key-search-keys" aria-label={`Pressed ${pressedText(pressed)}`}>
            {#each pressedText(pressed).split(" + ") as key, idx (idx)}{#if idx}<span class="key-plus" aria-hidden="true">+</span>{/if}<Keycap text={key} tone="light" />{/each}
          </span>
          <Button text="Press other keys" onclick={start} />
        </div>
        {#if results.length}
          <div class="key-search-results" role="list" aria-label="Bindings with these keys">
            {#each results as result, idx (`${result.page}|${result.key ?? ""}|${result.action ?? ""}|${result.matchedHotkey}`)}
              {#if idx === 0 || results[idx - 1]!.match !== result.match}<h4>{GROUPS[result.match]}</h4>{/if}
              <Button variant="row" class="key-search-result" data-match={result.match} role="listitem" onclick={() => choose(result)}>
                <span class="result-text">
                  <span class="result-title">{result.title}</span>
                  <span class="result-path">{result.path}</span>
                </span>
                <span class="result-keys" aria-label={humanizeHotkey(result.matchedHotkey)}>
                  {#each keysOf(result.matchedHotkey) as key, keyIdx (keyIdx)}{#if keyIdx && key !== "&" && keysOf(result.matchedHotkey)[keyIdx - 1] !== "&"}<span class="key-plus" aria-hidden="true">+</span>{/if}{#if key === "&"}<span class="key-plus">&amp;</span>{:else}<Keycap text={key} tone="light" />{/if}{/each}
                </span>
              </Button>
            {/each}
          </div>
        {:else}
          <p class="key-search-empty" role="status">No binding uses {pressedText(pressed)}.</p>
        {/if}
      {/if}
    </div>
  </MiniPopup>
{/if}

<style>
  .key-search { display: contents; -webkit-app-region: no-drag; }
  .key-search-body { display: grid; gap: 8px; min-width: 0; }
  .key-search-prompt, .key-search-empty { margin: 4px 0; color: var(--theme-workbench-muted); }
  .key-search-pressed { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
  .key-search-keys, .result-keys { display: inline-flex; flex-wrap: nowrap; align-items: center; gap: 2px; padding-bottom: 4px; }
  .key-plus { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .key-search-results { display: grid; max-height: min(360px, 60vh); overflow: auto; }
  .key-search-results h4 { margin: 6px 0 2px; font-size: 12px; font-weight: 600; color: var(--theme-workbench-muted); }
  .key-search-results :global(.key-search-result) { display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: center; gap: 8px; width: 100%; padding: 4px 6px; border-radius: var(--karatala-radius-option, 2px); text-align: left; }
  .key-search-results :global(.key-search-result:hover:where([data-ui-hover="true"] *)), .key-search-results :global(.key-search-result:focus-visible) { background: color-mix(in srgb, var(--theme-workbench-foreground) 8%, transparent); }
  .result-text { display: grid; min-width: 0; }
  .result-title, .result-path { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .result-path { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
</style>
