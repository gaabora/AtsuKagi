<script lang="ts">
  // The table of the Programs page. Only the rows on the screen are drawn, and only they get icons.
  // A press on a checkbox and a move along the column gives all rows the value of the first one; Esc cancels, Shift + click marks from the last row to this one, Ctrl+Z takes the last move back.
  import { onMount, tick, untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import CheckButton from "@karatala/ui/UiCheckButton.svelte";
  import Loading from "@karatala/ui/UiLoading.svelte";
  import PathLabel from "@karatala/ui/UiPathLabel.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import TextInput from "@karatala/ui/UiTextInput.svelte";
  import { rowSweepScrollStep } from "@karatala/ui/row-sweep.ts";
  import type { ProgramsModel } from "./programs.svelte";
  import { drawnRange, folderOf, range, rowAt, ROW_HEIGHT, visibleRows, whyText, type ShownFilter } from "./table";

  let { model }: { model: ProgramsModel } = $props();
  const UNDO = "M12.5 8c-2.65 0-5.05.99-6.9 2.6L2 7v9h9l-3.62-3.62A8 8 0 0 1 20.1 16l2.37-.78A10.5 10.5 0 0 0 12.5 8z";
  const REFRESH = "M17.65 6.35A8 8 0 1 0 19.73 14h-2.08A6 6 0 1 1 12 6c1.66 0 3.14.69 4.22 1.78L13 11h7V4z";
  const CROSS = "M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z";
  const FILTERS: { value: ShownFilter; label: string }[] = [{ value: "all", label: "all" }, { value: "shown", label: "shown" }, { value: "hidden", label: "hidden" }];

  let query = $state("");
  let filter = $state<ShownFilter>("all");
  let viewport = $state<HTMLElement>();
  let scrollTop = $state(0);
  let height = $state(0);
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
  const found = $derived(visibleRows(model.rows, decisions, query, filter));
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

  function onRowKey(event: KeyboardEvent): void {
    if (event.ctrlKey || event.altKey || event.metaKey || !order.length) return;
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
    <Button variant="icon" filled={false} path={REFRESH} label="Read the programs again" disabled={programs?.reading ?? true} onclick={() => void model.readAgain()} />
  </div>
  <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
  <div class="table-view" role="table" aria-label="Programs" aria-rowcount={order.length} bind:this={viewport} bind:clientHeight={height} class:is-moving={!!move}
    onscroll={() => { scrollTop = viewport!.scrollTop; }} onpointerdown={down} onpointermove={drag} onpointerup={up} onpointercancel={cancel} onkeydown={onRowKey}>
    <div class="table-space" role="rowgroup" style:height={`${order.length * ROW_HEIGHT}px`}>
      {#each order.slice(drawn.first, drawn.last) as place, idx (model.rows[place]!.path)}
        {@const at = drawn.first + idx}
        {@const row = model.rows[place]!}
        {@const shown = isShown(at)}
        {@const why = decisions[place]}
        {@const icon = model.icons[row.path]}
        <div class="program-row" class:is-odd={at % 2 === 0} class:is-hidden={!shown} role="row" aria-rowindex={at + 1} data-row={at} style:top={`${at * ROW_HEIGHT}px`} style:height={`${ROW_HEIGHT}px`}>
          <span role="cell" class="program-check"><CheckButton appearance="mark" text="" data-mark tabindex={at === tabRow ? 0 : -1} checked={shown} label={`Show ${row.name}`} disabled={!!programs?.problem} onfocus={() => { current = at; }} onChange={(_checked, event) => pressed(event, at)} /></span>
          <span role="cell" class="program-icon">{#if icon}<img src={icon} alt="" />{:else}<span class="program-letter" aria-hidden="true">{row.name.charAt(0).toUpperCase()}</span>{/if}</span>
          <span role="cell" class="program-name" title={row.description ? `${row.name}\n${row.description}` : row.name}><span>{row.name}</span>{#if row.description && row.description !== row.name}<small>{row.description}</small>{/if}</span>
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
  .table-search { flex: 1 1 180px; min-width: 0; }
  .table-count { display: inline-flex; align-items: center; gap: 6px; color: var(--karatala-color-muted); font-variant-numeric: tabular-nums; }
  .table-view { position: relative; height: clamp(228px, calc(100vh / var(--settings-zoom, 1) - 150px), 760px); margin: 0 calc(-1 * var(--card-pad)); overflow: auto; overscroll-behavior: contain; }
  .table-view.is-moving { cursor: ns-resize; user-select: none; }
  .table-space { position: relative; }
  .program-row { position: absolute; left: 0; right: 0; display: grid; grid-template-columns: 28px 24px minmax(0, 1.2fr) minmax(0, 1fr) minmax(0, 1fr); align-items: center; gap: 8px; padding-inline: var(--card-pad); }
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
  .program-why { display: flex; align-items: center; justify-content: space-between; gap: 4px; min-width: 0; }
  .table-empty { padding: 0 var(--card-pad); }
  @container (max-width: 520px) { .program-row { grid-template-columns: 28px 24px minmax(0, 1fr) minmax(0, 1fr); } .program-folder { display: none; } }
</style>
