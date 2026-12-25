<script lang="ts">
  // Chooses windows: chips with a cross, a list of the open programs, a typed program name, and conditions for title, class and path.
  // It saves nothing: every change gives the new patterns to onChange. The exclusions of a hotkey and the shared window lists use it.
  // With programsOnly it only adds a program ("exe:..." or, for a store app, "title:..."): no chips and no more conditions. Window colors uses it.
  import { tick } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import MiniPopup from "@karatala/ui/UiMiniPopup.svelte";
  import type { OpenWindowsReply } from "../settings/types";
  import WindowChips from "./WindowChips.svelte";
  import { addText, makePattern, MORE_KINDS, patternWords, removeText, type PatternKind } from "./exclusions";

  let { windows, inList = false, programsOnly = false, disabled = false, onChange, onOpenWindows }: {
    windows: string[];
    /** For a shared list, which cannot hold commas. */
    inList?: boolean;
    programsOnly?: boolean;
    disabled?: boolean;
    onChange(windows: string[]): void;
    /** Reads the open programs. */
    onOpenWindows(): Promise<OpenWindowsReply>;
  } = $props();

  const ids = $props.id();
  let program = $state("");
  let more = $state(false);
  let moreKind = $state<Exclude<PatternKind, "exe">>("title");
  let moreText = $state("");
  let error = $state<{ field: "program" | "more"; message: string } | null>(null);

  function add(field: "program" | "more"): void {
    const made = field === "program" ? makePattern("exe", program, inList) : makePattern(moreKind, moreText, inList);
    error = made.error ? { field, message: made.error } : null;
    if (made.error) return;
    onChange(addText(windows, made.pattern));
    if (field === "program") program = ""; else moreText = "";
  }

  function onFieldKey(event: KeyboardEvent, field: "program" | "more"): void {
    if (event.key !== "Enter") return;
    event.preventDefault();
    add(field);
  }

  // --- Open programs ---
  let openButton = $state<HTMLElement | null>(null);
  let popupOpen = $state(false);
  let reply = $state.raw<OpenWindowsReply | null>(null);
  let filter = $state("");
  const found = $derived.by(() => {
    const words = filter.trim().toLowerCase().split(/\s+/).filter(Boolean);
    return (reply?.windows ?? []).filter(item => words.every(word => `${item.program} ${item.title}`.toLowerCase().includes(word)));
  });

  async function togglePopup(): Promise<void> {
    if (popupOpen) { popupOpen = false; return; }
    filter = "";
    reply = null;
    popupOpen = true;
    reply = await onOpenWindows().catch(problem => ({ ok: false, error: (problem as Error).message }));
  }

  async function choose(pattern: string): Promise<void> {
    const text = inList ? makePattern(pattern.startsWith("title:") ? "title" : "exe", pattern.replace(/^\w+:/, ""), true) : { pattern, error: "" };
    popupOpen = false;
    error = text.error ? { field: "program", message: text.error } : null;
    if (text.pattern) onChange(addText(windows, text.pattern));
    await tick();
    openButton?.querySelector<HTMLElement>("button")?.focus();
  }
</script>

<div class="window-picker" inert={disabled}>
  {#if !programsOnly}<WindowChips label="Programs and windows" items={windows.map(pattern => ({ value: pattern, label: patternWords(pattern) }))} onRemove={pattern => onChange(removeText(windows, pattern))} />{/if}
  <div class="picker-line">
    <span class="picker-open" bind:this={openButton}><Button text="+ Add open window" aria-haspopup="dialog" aria-expanded={popupOpen} onclick={togglePopup} /></span>
    <input class="program-name" type="text" placeholder="name.exe" aria-label="Program name" spellcheck="false" autocomplete="off" bind:value={program} aria-invalid={error?.field === "program" ? "true" : undefined} aria-describedby={`${ids}-error`} onkeydown={event => onFieldKey(event, "program")} />
    <Button text="Add" label="Add program" disabled={!program.trim()} onclick={() => add("program")} />
    {#if !programsOnly}<Button variant="text" filled={false} aria-expanded={more} onclick={() => { more = !more; error = null; }}>{more ? "Fewer conditions" : "More conditions"}</Button>{/if}
  </div>
  {#if more && !programsOnly}
    <div class="picker-line" role="group" aria-label="More conditions">
      <span class="picker-kind"><Dropdown label="Condition" value={moreKind} options={MORE_KINDS} onChange={value => { moreKind = value as typeof moreKind; }} /></span>
      <input class="condition-text" type="text" placeholder={MORE_KINDS.find(item => item.value === moreKind)!.placeholder} aria-label="Condition text" spellcheck="false" autocomplete="off" bind:value={moreText} aria-invalid={error?.field === "more" ? "true" : undefined} aria-describedby={`${ids}-error`} onkeydown={event => onFieldKey(event, "more")} />
      <Button text="Add" label="Add condition" disabled={!moreText.trim()} onclick={() => add("more")} />
    </div>
  {/if}
  <p id={`${ids}-error`} class="picker-error" role="alert">{error?.message ?? ""}</p>
</div>

{#if popupOpen}
  <MiniPopup title="Open windows" trigger={openButton} width={380} class="open-windows" initialFocus=".open-windows-filter" onClose={() => { popupOpen = false; }} onFocusReturn={() => openButton?.querySelector<HTMLElement>("button")?.focus()}>
    <div class="open-windows-body">
      <input class="open-windows-filter" type="search" placeholder="Filter by program or title" aria-label="Filter open windows" spellcheck="false" bind:value={filter} />
      <div class="open-windows-list" role="group" aria-label="Programs" aria-busy={!reply}>
        {#each found as item (item.pattern)}
          <Button variant="row" class="open-window" label={`${item.program}, ${item.title}`} onclick={() => choose(item.pattern)}><span class="open-window-text"><strong>{item.program}</strong><small>{item.title}</small></span></Button>
        {:else}
          <p>{!reply ? "Reading the windows..." : !reply.ok ? reply.error || "The open windows could not be read." : filter.trim() ? `No program matches "${filter.trim()}".` : "No open windows."}</p>
        {/each}
      </div>
    </div>
  </MiniPopup>
{/if}

<style>
  .window-picker { display: grid; gap: 6px; min-width: 0; }
  .picker-line { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; min-width: 0; }
  .picker-open { display: inline-flex; }
  .picker-kind { flex: 0 0 150px; }
  .program-name { flex: 0 1 170px; min-width: 110px; }
  .condition-text { flex: 1 1 180px; min-width: 120px; max-width: 320px; }
  input[aria-invalid="true"] { box-shadow: inset 0 0 0 1px var(--delete); }
  .picker-error { margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  .picker-error:empty { display: none; }
  .open-windows-body { display: grid; gap: 6px; min-width: 0; }
  .open-windows-filter { box-sizing: border-box; width: 100%; }
  .open-windows-list { display: grid; max-height: 280px; overflow-y: auto; }
  .open-windows-list p { margin: 6px 4px; color: var(--karatala-color-muted); }
  .open-windows-list :global(.open-window) { display: block; width: 100%; padding: 4px 8px; text-align: left; border-radius: var(--karatala-radius-control, 5px); }
  .open-windows-list :global(.open-window:hover:where([data-ui-hover="true"] *)), .open-windows-list :global(.open-window:focus-visible) { background: color-mix(in srgb, var(--karatala-color-text) 10%, transparent); }
  .open-window-text { display: grid; min-width: 0; }
  .open-window-text > * { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .open-window-text strong { font-weight: 500; }
  .open-window-text small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
</style>
