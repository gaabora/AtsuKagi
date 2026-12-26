<script lang="ts">
  // The Window colors page: one color for each program, for the dock of Workspaces and the handles of Window Stash.
  // The colors and their rules are in lib/WindowLook.ahk. Each change is saved at once, and the dock and the stash show it at once.
  // Auto takes the main color of the program icon, From window opens the picture of a window of the program (in the app only), Custom keeps a chosen color.
  import { onMount, tick } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import ColorPicker from "@karatala/ui/UiColorPicker.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { browserColorSampler } from "@karatala/ui/color-sampler.ts";
  import { useAppContext } from "../context";
  import WindowPicker from "../windows/WindowPicker.svelte";
  import { segmentText } from "../fields/choices";
  import { pickProblem, programName, SOURCE_WORDS, type WindowColorRow, type WindowColorSource } from "../windowColors/colors";

  const { store } = useAppContext();
  const colorSampler = browserColorSampler();
  /** An eyedropper (Material Design "colorize"). */
  const PIPETTE = "M20.71 5.63l-2.34-2.34a1 1 0 0 0-1.41 0l-3.12 3.12-1.93-1.91-1.41 1.41 1.42 1.42L3 16.25V21h4.75l8.92-8.92 1.42 1.42 1.41-1.41-1.92-1.92 3.12-3.12a1 1 0 0 0 .01-1.42zM6.92 19L5 17.08l8.06-8.06 1.92 1.92L6.92 19z";
  /** The color that Custom starts with when the program has no known color: the default of WindowColors.FromIcon. */
  const START_COLOR = "#6B8AFD";

  /** Programs added on this page that have no color and no window yet. They stay until a reload, and a color saves them. */
  let added = $state<string[]>([]);
  let errors = $state<Record<string, string>>({});
  let busy = $state<Record<string, boolean>>({});
  let addError = $state("");

  const rows = $derived.by(() => {
    const saved = store.windowColors ?? [];
    const extra = added.filter(program => !saved.some(row => row.program === program)).map((program): WindowColorRow => ({ program, title: "", hasWindow: false, canPick: false, source: "auto", color: "", icon: "" }));
    return [...saved, ...extra].sort((first, second) => first.program.localeCompare(second.program));
  });

  onMount(() => { void store.loadWindowColors(true); });

  const setError = (program: string, text: string) => { errors = { ...errors, [program]: text }; };

  async function run(program: string, work: () => Promise<{ ok: boolean; error?: string }>): Promise<void> {
    if (busy[program]) return;
    busy = { ...busy, [program]: true };
    setError(program, "");
    const result = await work();
    busy = { ...busy, [program]: false };
    if (!result.ok) setError(program, result.error || "The color was not saved.");
  }

  function chooseSource(row: WindowColorRow, source: WindowColorSource): void {
    if (source === row.source) return;
    if (source === "auto") void run(row.program, () => store.setWindowColor(row.program, "auto"));
    // Custom keeps the color that the program has now; the swatch beside it changes it.
    else if (source === "own") void run(row.program, () => store.setWindowColor(row.program, row.color || START_COLOR));
    // The host opens the picture of the window; a click there saves the color, and the host tells the page.
    else void run(row.program, () => store.pickWindowColor(row.program));
  }

  async function add(patterns: string[]): Promise<void> {
    const pattern = patterns.at(-1) ?? "";
    // A store app has no program of its own: all of them are windows of ApplicationFrameHost.exe.
    const name = pattern.startsWith("title:") ? { program: "applicationframehost.exe", error: "" } : programName(pattern);
    addError = name.error;
    if (name.error) return;
    if (!rows.some(row => row.program === name.program)) added = [...added, name.program];
    await tick();
    const target = document.querySelector<HTMLElement>(`[data-window-color="${CSS.escape(name.program)}"]`);
    target?.scrollIntoView({ block: "nearest" });
    target?.querySelector<HTMLElement>("button:not(:disabled)")?.focus({ preventScroll: true });
  }
</script>

<div class="window-colors-page">
  <header class="page-header">
    <h1>Window colors</h1>
    <p>One color for each program. The dock of Workspaces and the handles of Window Stash use it. Auto takes the main color of the program icon. From window takes a color from a picture of its window. Custom is a color that you choose. A change works at once.</p>
  </header>

  <section class="settings-group window-colors" aria-busy={store.windowColors === null}>
    <h2>Programs</h2>
    <div class="colors-top">
      <span class="colors-count">{store.windowColors === null ? "Reading the programs..." : `${rows.length} ${rows.length === 1 ? "program" : "programs"}: a saved color or an open window`}</span>
      <div class="colors-add">
        <WindowPicker programsOnly windows={[]} onChange={add} onOpenWindows={() => store.host.getOpenWindows()} />
        {#if addError}<p class="color-error" role="alert">{addError}</p>{/if}
      </div>
    </div>
    {#if store.windowColorsError}<p class="color-error" role="alert">{store.windowColorsError}</p>{/if}
    {#each rows as row (row.program)}
      {@const problem = pickProblem(row)}
      <div class="setting-row color-row" data-window-color={row.program} aria-busy={!!busy[row.program]}>
        <span class="color-program">
          {#if row.icon}<img class="color-icon" src={row.icon} alt="" />{:else}<span class="color-icon color-letter" aria-hidden="true">{row.program.charAt(0).toUpperCase()}</span>{/if}
          <span class="color-meta">
            <span class="color-name">{row.program}</span>
            <small>{row.hasWindow ? row.title : "No open window"}</small>
          </span>
        </span>
        <span class="color-control">
          <SegmentedControl label={`Color of ${row.program}`} value={row.source} disabled={!!busy[row.program]}
            options={[{ value: "auto", label: SOURCE_WORDS.auto, text: segmentText(SOURCE_WORDS.auto) }, { value: "picked", label: SOURCE_WORDS.picked, disabled: !!problem && row.source !== "picked" }, { value: "own", label: SOURCE_WORDS.own }]}
            onChange={next => chooseSource(row, next as WindowColorSource)} />
          {#if row.color}
            <ColorPicker label={`Custom color of ${row.program}`} value={row.color} {colorSampler} onChange={next => void run(row.program, () => store.setWindowColor(row.program, next.toUpperCase()))} />
          {:else}
            <span class="color-unknown" title="Auto takes the color from the icon of an open window">?</span>
          {/if}
          <!-- The title tells why a disabled button cannot be used: a disabled button gets no pointer events and shows no tooltip. -->
          <span class="color-pick-wrap" title={problem || undefined}><Button variant="icon" filled={false} class="color-pick" path={PIPETTE} label={problem || `Pick a color from a window of ${row.program}`} disabled={!!problem || !!busy[row.program]} onclick={() => void run(row.program, () => store.pickWindowColor(row.program))} /></span>
        </span>
        {#if errors[row.program]}<p class="color-error color-row-error" role="alert">{errors[row.program]}</p>{/if}
      </div>
    {:else}
      {#if store.windowColors !== null}<p class="empty-page">No program has a color yet. Add one above, or open a program.</p>{/if}
    {/each}
  </section>
</div>

<style>
  /* The rows follow the width of the card, so they stack in a narrow window and at a large UI Scale. */
  .window-colors { container-type: inline-size; }
  .colors-top { display: flex; flex-wrap: wrap; align-items: flex-start; justify-content: space-between; gap: 6px 16px; padding: 2px 0 8px; }
  .colors-count { flex: 1 1 220px; padding-top: 4px; color: var(--karatala-color-muted); }
  .colors-add { flex: 0 1 auto; display: grid; gap: 4px; width: max-content; max-width: 100%; }
  /* The open-windows button, the name field and Add stay on one line while there is room. */
  .colors-add :global(.picker-line) { flex-wrap: nowrap; }
  .colors-add :global(.picker-line > :not(input)) { flex-shrink: 0; white-space: nowrap; }
  .color-row { display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: center; gap: 4px 16px; min-height: 36px; padding-block: 5px; }
  .color-program { display: flex; align-items: center; gap: 10px; min-width: 0; }
  .color-icon { flex: none; width: 24px; height: 24px; }
  .color-letter { display: grid; place-items: center; border-radius: 6px; background: color-mix(in srgb, var(--karatala-color-text) 12%, transparent); color: var(--karatala-color-muted); font-weight: var(--ui-weight-strong); }
  .color-meta { display: grid; min-width: 0; }
  .color-meta > * { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .color-meta small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .color-control { display: flex; flex-wrap: wrap; align-items: center; justify-content: flex-end; gap: 6px; min-width: 0; }
  .color-pick-wrap { display: inline-flex; }
  .color-unknown { display: inline-grid; place-items: center; box-sizing: border-box; width: 24px; height: 24px; border: 1px dashed color-mix(in srgb, var(--karatala-color-text) 35%, transparent); border-radius: 5px; color: var(--karatala-color-muted); }
  .color-error { margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  .color-row-error { grid-column: 1 / -1; }
  @container (max-width: 560px) { .colors-add :global(.picker-line) { flex-wrap: wrap; } .color-row { grid-template-columns: minmax(0, 1fr); } .color-control { justify-content: flex-start; padding-left: 34px; } }
</style>
