<script lang="ts">
  // Editor of one action: the action list, then its parameters, or the raw text. Input is an action text; onChange gives the new text and the values that are still missing.
  // It knows no hotkeys and saves nothing: the page around it owns Save and Cancel, and gives the window for a newly chosen action.
  import { onMount, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import type { ParameterProblem } from "../settings/types";
  import ActionFields from "./ActionFields.svelte";
  import { catalogLookup, missingParameters, newActionText, readAction, type CatalogAction, type WindowChoice } from "./actionForm";

  let { text, catalog, window = "active", problems = [], disabled = false, fixed = false, label = "Action", onChange, onCheck, onBrowse }: {
    text: string;
    catalog: CatalogAction[];
    /** The window that a newly chosen action gets. */
    window?: WindowChoice;
    /** Problems of the last save. They show at their fields. */
    problems?: ParameterProblem[];
    disabled?: boolean;
    /** The page around it shows the action already, so the action list is hidden. */
    fixed?: boolean;
    label?: string;
    onChange(text: string, missing: ParameterProblem[]): void;
    /** Checks the raw text on the host. */
    onCheck(text: string): Promise<ParameterProblem[]>;
    onBrowse?(currentPath: string): Promise<string>;
  } = $props();

  const ids = $props.id();
  const lookup = $derived(catalogLookup(catalog));
  const read = $derived(readAction(text, lookup));
  // A saved text that the form cannot show opens as text, so nothing of it is lost.
  let asText = $state(untrack(() => !!text.trim() && !readAction(text, catalogLookup(catalog))));
  let checked = $state<ParameterProblem[]>([]);
  let checkTimer: ReturnType<typeof setTimeout> | undefined;
  let checkCount = 0;

  /** Problems that have no field: about the whole action, and all of them in text mode. */
  const general = $derived.by(() => {
    if (asText) return [...new Set([...(problems.length ? problems : checked)].map(problem => problem.message))];
    const fields = new Set(read?.params.map(param => param.key).filter(Boolean));
    return problems.filter(problem => !fields.has(problem.path.split(".")[0]!)).map(problem => problem.message);
  });

  function change(next: string): void {
    if (next !== text) onChange(next, missingParameters(next, lookup));
  }

  function check(next: string, delay: number): void {
    clearTimeout(checkTimer);
    const count = ++checkCount;
    checkTimer = setTimeout(async () => {
      const found = await onCheck(next);
      if (count === checkCount) checked = found;
    }, delay);
  }

  function typeText(next: string): void {
    change(next);
    check(next, 250);
  }

  function toggleText(): void {
    asText = !asText;
    checked = [];
    if (asText) check(text, 0);
  }

  onMount(() => {
    if (asText) check(text, 0);
    return () => { clearTimeout(checkTimer); checkCount += 1; };
  });
</script>

<div class="action-editor" data-mode={asText ? "text" : "form"}>
  {#if asText}
    <label class="text-label" for={`${ids}-text`}>{label} as text</label>
    <textarea id={`${ids}-text`} class="action-text" rows="2" spellcheck="false" autocomplete="off" {disabled} value={text} aria-invalid={general.length ? "true" : undefined} aria-describedby={`${ids}-problems`}
      oninput={event => typeText(event.currentTarget.value.replace(/[\r\n]+/g, " "))}></textarea>
  {:else}
    {#if !fixed}
      <div class="action-choice">
        <span>{label}</span>
        <Dropdown {label} value={read?.action.action ?? ""} placeholder="Choose an action" options={catalog.map(item => ({ value: item.key, label: `${item.group}: ${item.label}` }))} {disabled}
          onChange={name => { if (name !== read?.action.action) change(newActionText(name, lookup, window)); }} />
      </div>
    {:else if read && !read.params.length}
      <p class="action-note">This action has no values.</p>
    {/if}
    {#if read?.action.target === "cursor"}<p class="action-note">Always works with the window under the cursor.</p>{/if}
    <ActionFields {text} {catalog} {lookup} {window} {problems} {disabled} onChange={change} {onBrowse} />
  {/if}
  <div id={`${ids}-problems`} class="action-problems" role="alert">
    {#each general as message (message)}<p>{message}</p>{/each}
  </div>
  <div class="action-mode">
    <Button variant="text" filled={false} disabled={disabled || asText && !read && !!text.trim()} title={asText && !read && text.trim() ? "The form cannot show this text" : undefined} onclick={toggleText}>{asText ? "Back to the form" : "Edit as text"}</Button>
  </div>
</div>

<style>
  .action-editor { display: grid; gap: 2px; min-width: 0; }
  /* The same columns as .setting-row in SettingsField. */
  .action-choice { display: grid; grid-template-columns: minmax(0, 1fr) minmax(180px, 420px); align-items: center; gap: 4px 24px; min-height: 36px; padding: 5px 8px; }
  .action-choice > :global(.ui-dropdown) { width: 100%; min-width: 0; }
  .action-note { margin: 0; padding: 0 8px 4px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .text-label { padding: 6px 8px 2px; }
  .action-text { box-sizing: border-box; width: calc(100% - 16px); min-height: 44px; margin: 0 8px; font-family: var(--ui-font-mono, Consolas, monospace); resize: vertical; }
  .action-text[aria-invalid="true"] { box-shadow: inset 0 0 0 1px var(--delete); }
  .action-problems { padding: 0 8px; color: var(--delete); font-size: var(--ui-font-small); }
  .action-problems p { margin: 2px 0; }
  .action-mode { display: flex; padding: 0 2px; }
  @media (max-width: 560px) { .action-choice { grid-template-columns: minmax(0, 1fr); } }
</style>
