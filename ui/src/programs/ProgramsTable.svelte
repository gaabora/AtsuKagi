<script lang="ts">
  // The table of the Programs page. Only the rows on the screen are drawn, and only they get icons.
  // A press on a checkbox and a move along the column gives all rows the value of the first one; Esc cancels, Shift + click marks from the last row to this one, Ctrl+Z takes the last move back.
  // The short names are edited in their column: Enter or a click outside saves, Esc brings the saved ones back.
  import { onMount, tick, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import CheckButton from "@karatala/ui/UiCheckButton.svelte";
  import Loading from "@karatala/ui/UiLoading.svelte";
  import PathLabel from "@karatala/ui/UiPathLabel.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import TextInput from "@karatala/ui/UiTextInput.svelte";
  import { rowSweepScrollStep } from "@karatala/ui/row-sweep.ts";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { ProgramsModel } from "./programs.svelte";
  import { drawnRange, folderOf, range, rowAt, ROW_HEIGHT, visibleRows, whyText, type ShownFilter } from "./table";

  let { model }: { model: ProgramsModel } = $props();
  const UNDO = "M12.5 8c-2.65 0-5.05.99-6.9 2.6L2 7v9h9l-3.62-3.62A8 8 0 0 1 20.1 16l2.37-.78A10.5 10.5 0 0 0 12.5 8z";
  const REFRESH = "M17.65 6.35A8 8 0 1 0 19.73 14h-2.08A6 6 0 1 1 12 6c1.66 0 3.14.69 4.22 1.78L13 11h7V4z";
  const CROSS = "M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z";
  const FORGET = "M14.47 15.08L11 13V7H12.5V12.25L15.58 14.08C15.17 14.36 14.79 14.7 14.47 15.08M13.08 19.92C12.72 19.97 12.37 20 12 20C7.58 20 4 16.42 4 12S7.58 4 12 4 20 7.58 20 12C20 12.37 19.97 12.72 19.92 13.08C20.61 13.18 21.25 13.4 21.84 13.72C21.94 13.16 22 12.59 22 12C22 6.5 17.5 2 12 2S2 6.5 2 12C2 17.5 6.47 22 12 22C12.59 22 13.16 21.94 13.72 21.84C13.4 21.25 13.18 20.61 13.08 19.92M21.12 15.46L19 17.59L16.88 15.47L15.47 16.88L17.59 19L15.47 21.12L16.88 22.54L19 20.41L21.12 22.54L22.54 21.12L20.41 19L22.54 16.88L21.12 15.46Z";
  const FILTERS: { value: ShownFilter; label: string }[] = [{ value: "all", label: "all" }, { value: "shown", label: "shown" }, { value: "hidden", label: "hidden" }];

  let query = $state("");
  let filter = $state<ShownFilter>("all");
  let viewport = $state<HTMLElement>();
  let scrollTop = $state(0);
  let height = $state(0);
  let width = $state(0);
  /** Names that the host did not take. They stay in the field until the user corrects them. */
  let refused = $state.raw<{ path: string; problem: string } | null>(null);
  /** The row that the keyboard is on. */
  let current = $state(0);
  /** The row of the last mark, for Shift. */
  let anchor = "";

  /** order: the rows at the start of the move, so a filter does not take rows away under the pointer. */
  interface Move { pointer: number; start: number; end: number; shows: boolean; order: number[]; paths: string[]; clientY: number; isSaving: boolean }
  let move = $state.raw<Move | null>(null);
  let frame = 0;

  const programs = $derived(model.state);
  const decisions = $derived(programs?.decisions ?? []);
  const found = $derived(visibleRows(model.rows, decisions, query, filter, programs?.shortNames));
  const order = $derived(move?.order ?? found);
  const drawn = $derived(drawnRange(scrollTop, height, order.length));
  const moved = $derived(move ? range(move.start, move.end) : null);
  const shownCount = $derived(decisions.filter(decision => decision[0]).length);
  /** Tab reaches one checkbox: the current row, or the first one on the screen when the current row is away. */
  const tabRow = $derived(current >= drawn.first && current < drawn.last ? current : rowAt(scrollTop + ROW_HEIGHT - 1, order.length));

  const isShown = (at: number) => move && moved && at >= moved.first && at <= moved.last ? move.shows : !!decisions[order[at]!]?.[0];
  const pathAt = (at: number) => model.rows[order[at]!]?.path ?? "";

  $effect(() => {
    // Another search or filter starts at the top.
    void query; void filter;
    untrack(() => { current = 0; if (viewport) viewport.scrollTop = 0; });
  });

  $effect(() => {
    const paths = order.slice(drawn.first, drawn.last).map(place => model.rows[place]!.path);
    // A fast scroll passes many rows; only the rows where it stops get icons.
    const timer = setTimeout(() => void model.wantIcons(paths), 80);
    return () => clearTimeout(timer);
  });

  /** The place in the list under a height of the window. The box has the zoom of the page in it, the scroll place has not. */
  function placeAt(clientY: number): number {
    const box = viewport!.getBoundingClientRect(), zoom = box.height / viewport!.offsetHeight || 1;
    const inside = Math.max(0, Math.min(box.height - 1, clientY - box.top)) / zoom;
    return rowAt(inside + viewport!.scrollTop, order.length);
  }

  function down(event: PointerEvent): void {
    if (event.button !== 0 || !event.isPrimary || move || programs?.problem) return;
    if (!(event.target instanceof Element) || !event.target.closest("[data-mark]")) return;
    const start = placeAt(event.clientY), last = event.shiftKey ? found.findIndex(place => model.rows[place]?.path === anchor) : -1;
    // With Shift the last row gives the value, without it this row changes.
    const shows = last >= 0 ? isShown(last) : !isShown(start);
    current = start;
    move = { pointer: event.pointerId, start: last >= 0 ? last : start, end: start, shows, order: [...found], paths: model.rows.map(row => row.path), clientY: event.clientY, isSaving: false };
    try { viewport!.setPointerCapture(event.pointerId); } catch { /* A very short tap: the pointer is gone already. */ }
  }

  function follow(): void {
    cancelAnimationFrame(frame);
    if (!move || move.isSaving || !viewport) return;
    const end = placeAt(move.clientY);
    if (end !== move.end) move = { ...move, end };
    const step = rowSweepScrollStep(move.clientY, viewport.getBoundingClientRect());
    const before = viewport.scrollTop;
    if (step) viewport.scrollTop += step;
    if (viewport.scrollTop !== before) { scrollTop = viewport.scrollTop; frame = requestAnimationFrame(follow); }
  }

  function drag(event: PointerEvent): void {
    if (move?.pointer !== event.pointerId || move.isSaving) return;
    move = { ...move, clientY: event.clientY };
    // A press on a row at the edge scrolls only after the pointer moved.
    follow();
  }

  async function up(event: PointerEvent): Promise<void> {
    if (move?.pointer !== event.pointerId || move.isSaving) return;
    cancelAnimationFrame(frame);
    const { first, last } = range(move.start, move.end);
    await save(move.order.slice(first, last + 1).map(place => move!.paths[place]!), move.shows, move.paths[move.order[move.end]!]!);
  }

  async function save(paths: string[], shows: boolean, last: string): Promise<void> {
    // The new marks stay on the screen until the host has them.
    if (move) move = { ...move, isSaving: true };
    anchor = last;
    await model.mark(paths, shows);
    move = null;
  }

  function cancel(): void {
    if (!move || move.isSaving) return;
    cancelAnimationFrame(frame);
    if (viewport?.hasPointerCapture(move.pointer)) viewport.releasePointerCapture(move.pointer);
    move = null;
  }

  /** A click without a pointer is Space or Enter on the checkbox. */
  function pressed(event: MouseEvent, at: number): void {
    if (event.detail || move) return;
    const last = event.shiftKey ? order.findIndex(place => model.rows[place]?.path === anchor) : -1;
    const { first, last: end } = range(last >= 0 ? last : at, at);
    void save(order.slice(first, end + 1).map(place => model.rows[place]!.path), last >= 0 ? isShown(last) : !isShown(at), pathAt(at));
  }

  async function go(at: number): Promise<void> {
    current = Math.max(0, Math.min(order.length - 1, at));
    const top = current * ROW_HEIGHT;
    if (top < viewport!.scrollTop) viewport!.scrollTop = top;
    else if (top + ROW_HEIGHT > viewport!.scrollTop + viewport!.clientHeight) viewport!.scrollTop = top + ROW_HEIGHT - viewport!.clientHeight;
    scrollTop = viewport!.scrollTop;
    await tick();
    viewport!.querySelector<HTMLElement>(`[data-row="${current}"] [data-mark]`)?.focus({ preventScroll: true });
  }

  async function saveNames(path: string, input: HTMLInputElement): Promise<void> {
    const { ok, error = "" } = await model.saveShortNames(path, input.value);
    if (ok) input.value = programs?.shortNames[path] ?? "";
    if (!ok || refused?.path === path) refused = ok ? null : { path, problem: error };
  }

  function onNameKey(event: KeyboardEvent & { currentTarget: HTMLInputElement }, path: string): void {
    if (event.key === "Enter") event.currentTarget.blur();
    if (event.key !== "Escape") return;
    event.preventDefault();
    event.stopPropagation();
    event.currentTarget.value = programs?.shortNames[path] ?? "";
    if (refused?.path === path) refused = null;
    event.currentTarget.blur();
  }

  function scrolled(): void {
    scrollTop = viewport!.scrollTop;
    // A row that leaves the screen is not drawn any more, so its names are saved first.
    const focused = document.activeElement?.closest<HTMLElement>("[data-names]"), at = Number(focused?.closest<HTMLElement>("[data-row]")?.dataset.row);
    if (focused && (at < drawn.first || at >= drawn.last)) focused.blur();
  }

  function forgetAll(event: MouseEvent): void {
    confirmation.ask({ label: "Forget the use of all programs?", message: "The search forgets which programs and actions you chose, and orders them only by their names. The short names stay.", confirmLabel: "Forget", trigger: event.currentTarget as HTMLElement, run: () => model.forgetAllUse() });
  }

  function onRowKey(event: KeyboardEvent): void {
    // In a field of short names the keys belong to the text.
    if (event.ctrlKey || event.altKey || event.metaKey || !order.length || event.target instanceof HTMLInputElement) return;
    const page = Math.max(1, Math.floor(height / ROW_HEIGHT) - 1);
    const next = ({ ArrowDown: current + 1, ArrowUp: current - 1, PageDown: current + page, PageUp: current - page, Home: 0, End: order.length - 1 } as Record<string, number>)[event.key];
    if (next !== undefined) { event.preventDefault(); void go(next); }
    else if (event.key === "Delete" && decisions[order[current]!]?.[1] === "mark") { event.preventDefault(); void model.mark([pathAt(current)], null); }
  }

  function onKey(event: KeyboardEvent): void {
    if (event.key === "Escape" && move) { event.preventDefault(); event.stopPropagation(); cancel(); return; }
    if (event.code !== "KeyZ" || !event.ctrlKey || event.shiftKey || event.altKey || event.defaultPrevented) return;
    // In a text field Ctrl+Z belongs to the text.
    if (event.target instanceof Element && event.target.closest("input, textarea")) return;
    event.preventDefault();
    if (programs?.undo && !move) void model.undo();
  }

  onMount(() => () => cancelAnimationFrame(frame));
</script>

<svelte:window onkeydowncapture={onKey} onblur={cancel} />

<section class="settings-group programs-table" aria-busy={programs?.reading ?? true}>
  <h2>Programs</h2>
  <div class="table-top">
    <span class="table-search"><TextInput type="search" bind:value={query} placeholder="name, description or folder" aria-label="Search programs" /></span>
    <SegmentedControl label="Programs in the table" value={filter} options={FILTERS} onChange={next => { filter = next; }} />
    <span class="table-count">
      {#if programs?.reading ?? true}<Loading inline size={14} label="Reading the programs" /> reading{/if}
      {#if model.rows.length}<span>{found.length === model.rows.length ? "" : `${found.length} found, `}{shownCount} of {model.rows.length} shown</span>{/if}
    </span>
    <Button variant="icon" filled={false} path={UNDO} label="Undo the last marks (Ctrl+Z)" disabled={!programs?.undo || !!move} onclick={() => void model.undo()} />
    <Button variant="icon" filled={false} path={FORGET} label="Forget how often programs were used in the search" disabled={!programs?.hasUse} onclick={forgetAll} />
    <Button variant="icon" filled={false} path={REFRESH} label="Read the programs again" disabled={programs?.reading ?? true} onclick={() => void model.readAgain()} />
  </div>
  {#if refused}<p class="programs-error" role="alert">{refused.problem}</p>{/if}
  <div class="program-row table-head" aria-hidden="true" style:width={width ? `${width}px` : undefined}><span></span><span></span><span>name</span><span class="program-names" title="An exact short name is the first result of the search">short names</span><span class="program-use" title="How often you chose it in the search">used</span><span class="program-folder">folder</span><span>why</span></div>
  <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
  <div class="table-view" role="table" aria-label="Programs" aria-rowcount={order.length} bind:this={viewport} bind:clientHeight={height} bind:clientWidth={width} class:is-moving={!!move}
    onscroll={scrolled} onpointerdown={down} onpointermove={drag} onpointerup={up} onpointercancel={cancel} onkeydown={onRowKey}>
    <div class="table-space" role="rowgroup" style:height={`${order.length * ROW_HEIGHT}px`}>
      {#each order.slice(drawn.first, drawn.last) as place, idx (model.rows[place]!.path)}
        {@const at = drawn.first + idx}
        {@const row = model.rows[place]!}
        {@const shown = isShown(at)}
        {@const why = decisions[place]}
        {@const icon = model.icons[row.path]}
        {@const uses = programs?.uses[row.path]}
        <div class="program-row" class:is-odd={at % 2 === 0} class:is-hidden={!shown} role="row" aria-rowindex={at + 1} data-row={at} style:top={`${at * ROW_HEIGHT}px`} style:height={`${ROW_HEIGHT}px`}>
          <span role="cell" class="program-check"><CheckButton appearance="mark" text="" data-mark tabindex={at === tabRow ? 0 : -1} checked={shown} label={`Show ${row.name}`} disabled={!!programs?.problem} onfocus={() => { current = at; }} onChange={(_checked, event) => pressed(event, at)} /></span>
          <span role="cell" class="program-icon">{#if icon}<img src={icon} alt="" />{:else}<span class="program-letter" aria-hidden="true">{row.name.charAt(0).toUpperCase()}</span>{/if}</span>
          <span role="cell" class="program-name" title={row.description ? `${row.name}\n${row.description}` : row.name}><span>{row.name}</span>{#if row.description && row.description !== row.name}<small>{row.description}</small>{/if}</span>
          <span role="cell" class="program-names"><TextInput value={programs?.shortNames[row.path] ?? ""} data-names tabindex={at === tabRow ? 0 : -1} disabled={!!programs?.problem} spellcheck="false" autocomplete="off" aria-label={`Short names of ${row.name}`} aria-invalid={refused?.path === row.path ? "true" : undefined} title="Short names for the search, for example ps, photo" onfocus={() => { current = at; }} onchange={event => void saveNames(row.path, event.currentTarget)} onkeydown={event => onNameKey(event, row.path)} /></span>
          <span role="cell" class="program-use">{#if uses}<span title={`Chosen ${uses} times in the search`}>{uses}</span><Button variant="icon" filled={false} size={22} iconSize={14} tabindex={-1} path={CROSS} label={`Forget how often ${row.name} was used`} onclick={() => void model.forgetUse(row.path)} />{/if}</span>
          <span role="cell" class="program-folder"><PathLabel value={folderOf(row)} /></span>
          <span role="cell" class="program-why">
            {#if why}<span title={whyText(why, programs!.rules, programs!.folders)}>{whyText(why, programs!.rules, programs!.folders)}</span>{/if}
            {#if why?.[1] === "mark"}<Button variant="icon" filled={false} size={22} iconSize={14} tabindex={-1} path={CROSS} label={`Remove the mark of ${row.name}, the rules decide again (Delete)`} onclick={() => void model.mark([row.path], null)} />{/if}
          </span>
        </div>
      {/each}
    </div>
    {#if !order.length && programs && !programs.reading}<p class="empty-page table-empty">{model.rows.length ? "No program fits the search." : "No programs."}</p>{/if}
  </div>
</section>

<style>
  .programs-table { padding-bottom: 0; }
  .table-top { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 10px; padding: 2px 0 8px; }
  .table-search { flex: 1 1 140px; min-width: 0; }
  .table-count { display: inline-flex; align-items: center; gap: 6px; color: var(--karatala-color-muted); font-variant-numeric: tabular-nums; }
  .table-view { position: relative; height: clamp(228px, calc(100vh / var(--settings-zoom, 1) - 150px), 760px); margin: 0 calc(-1 * var(--card-pad)); overflow: auto; overscroll-behavior: contain; }
  .table-view.is-moving { cursor: ns-resize; user-select: none; }
  .table-space { position: relative; }
  .program-row { position: absolute; left: 0; right: 0; display: grid; grid-template-columns: 28px 24px minmax(0, 1.3fr) 96px 52px minmax(0, 1fr) minmax(0, 1fr); align-items: center; gap: 8px; padding-inline: var(--card-pad); }
  .table-head { position: static; box-sizing: border-box; margin-left: calc(-1 * var(--card-pad)); padding-block: 2px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .program-row.is-odd { background: color-mix(in srgb, var(--karatala-color-text) 4%, transparent); }
  .program-row:hover:where(:global([data-ui-hover="true"] *)) { background: color-mix(in srgb, var(--karatala-color-text) 8%, transparent); }
  .program-row.is-hidden :is(.program-icon, .program-name) { opacity: 0.55; }
  /* The finger or the pen moves the marks here and not the list. */
  .program-check { display: grid; place-items: center; touch-action: none; }
  .program-icon, .program-icon img { width: 24px; height: 24px; }
  .program-letter { display: grid; place-items: center; width: 24px; height: 24px; border-radius: 6px; background: color-mix(in srgb, var(--karatala-color-text) 12%, transparent); color: var(--karatala-color-muted); font-weight: var(--ui-weight-strong); }
  .program-name { display: grid; min-width: 0; line-height: 1.25; }
  .program-name > *, .program-why > span { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .program-name small, .program-folder, .program-why { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .program-folder { min-width: 0; }
  /* The fields are quiet until the pointer or the focus comes. */
  .table-view .program-names :global(input.ui-text-input:not(:hover, :focus, [aria-invalid])) { background: transparent !important; }
  .table-view .program-names :global(input.ui-text-input[aria-invalid]) { box-shadow: inset 0 0 0 1px var(--delete) !important; }
  .table-head .program-names { padding-left: 7px; }
  .program-use { display: flex; align-items: center; justify-content: flex-end; min-width: 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); font-variant-numeric: tabular-nums; }
  .program-why { display: flex; align-items: center; justify-content: space-between; gap: 4px; min-width: 0; }
  .table-empty { padding: 0 var(--card-pad); }
  @container (max-width: 520px) { .program-row { grid-template-columns: 28px 24px minmax(0, 1fr) 84px 52px minmax(0, 1fr); } .program-folder { display: none; } }
</style>
