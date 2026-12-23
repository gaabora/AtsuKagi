<script lang="ts">
  // Weekly grid of hours. Pointer: click or drag over cells; day and hour headers select a full row or column.
  // Keyboard: the grid is one Tab stop; arrows move, Home and End go to the first and last hour, Space or Enter selects, Shift with an arrow paints.
  import WindowDialog from "@karatala/ui/UiWindowDialog.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import HelpButton from "@karatala/ui/UiHelpButton.svelte";
  import { onMount, tick } from "svelte";
  import { cronPreview, selectionToCron } from "./rules";
  import type { AutomationsModel } from "./automations.svelte";

  let { model, onchange }: { model: AutomationsModel; onchange(): void } = $props();
  const ids = $props.id();
  const ROWS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
  const DAY_NAMES = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
  const HOURS = Array.from({ length: 24 }, (_, hour) => hour);
  let painting: boolean | null = null;
  let activeDay = $state(0);
  let activeHour = $state(9);
  let grid = $state<HTMLDivElement>();

  const table = $derived(model.timetable);
  const expressions = $derived(table ? selectionToCron(table.selection) : []);
  const selectedCount = $derived(table ? table.selection.flat().filter(Boolean).length : 0);

  onMount(() => {
    const stop = () => { painting = null; };
    document.addEventListener("pointerup", stop);
    return () => document.removeEventListener("pointerup", stop);
  });

  function start(event: PointerEvent, day: number, hour: number): void {
    if (!table || event.button !== 0) return;
    event.preventDefault();
    activeDay = day;
    activeHour = hour;
    (event.currentTarget as HTMLElement).focus({ preventScroll: true });
    painting = !table.selection[day][hour];
    model.paint(day, hour, painting);
  }

  async function moveTo(day: number, hour: number, paint: boolean | null): Promise<void> {
    activeDay = Math.max(0, Math.min(6, day));
    activeHour = Math.max(0, Math.min(23, hour));
    if (paint !== null) model.paint(activeDay, activeHour, paint);
    await tick();
    grid?.querySelector<HTMLElement>(`[data-day="${activeDay}"][data-hour="${activeHour}"]`)?.focus();
  }

  function keydown(event: KeyboardEvent, day: number, hour: number): void {
    if (!table || event.altKey || event.ctrlKey || event.metaKey) return;
    const moves: Record<string, [number, number]> = { ArrowLeft: [day, hour - 1], ArrowRight: [day, hour + 1], ArrowUp: [day - 1, hour], ArrowDown: [day + 1, hour], Home: [day, 0], End: [day, 23] };
    const target = moves[event.key];
    if (target) {
      event.preventDefault();
      void moveTo(target[0], target[1], event.shiftKey ? table.selection[day][hour] : null);
    } else if (event.key === " " || event.key === "Enter") {
      event.preventDefault();
      model.paint(day, hour, !table.selection[day][hour]);
    }
  }

  function apply(): void {
    if (model.applyTimetable()) onchange();
    else void tick().then(() => document.querySelector<HTMLElement>(`#${CSS.escape(ids)}-expiry[aria-invalid="true"]`)?.focus());
  }
</script>

{#if table}
  <WindowDialog title={table.mode === "extend" ? "Extend schedule" : "Weekly hours"} initialSize={{ width: 780 }} autoHeight onClose={() => model.closeTimetable()}>
    {#snippet titleButtons()}
      <HelpButton message="Click or drag over the hours when the rule may run. A day or hour header selects the full row or column. With the keyboard, use the arrows to move, Space to select, and Shift with an arrow to select while moving. The rule checks every minute in the selected hours. Apply replaces this trigger; Extend adds new triggers until the stop date." />
    {/snippet}
    <div class="timetable">
      <div class="body">
        <div class="presets">
          <Button onclick={() => model.fillTimetable([0, 1, 2, 3, 4], 9, 17)}>Mon to Fri, 9 to 17</Button>
          <Button onclick={() => model.fillTimetable([0, 1, 2, 3, 4, 5, 6], 0, 23)}>All week</Button>
          <Button onclick={() => model.clearTimetable()}>Clear</Button>
          <span class="count">{selectedCount} of 168 hours</span>
        </div>
        <div class="grid" role="grid" aria-label="Weekly hours" aria-multiselectable="true" aria-describedby={table.errorField === "grid" ? `${ids}-grid-error` : undefined} bind:this={grid}>
          <div role="row" class="grid-row">
            <span class="corner" role="columnheader"></span>
            {#each HOURS as hour (hour)}
              <span role="columnheader" class="header"><Button variant="text" tabindex={-1} label={`Select ${hour}:00 on all days`} onclick={() => model.toggleHour(hour)}>{hour}</Button></span>
            {/each}
          </div>
          {#each ROWS as day, dayIdx (day)}
            <div role="row" class="grid-row">
              <span role="rowheader" class="header day"><Button variant="text" tabindex={-1} label={`Select all hours on ${DAY_NAMES[dayIdx]}`} onclick={() => model.toggleDay(dayIdx)}>{day}</Button></span>
              {#each HOURS as hour (hour)}
                <div role="gridcell" class="cell" class:on={table.selection[dayIdx][hour]} aria-selected={table.selection[dayIdx][hour]} aria-label={`${DAY_NAMES[dayIdx]} ${hour}:00 to ${hour}:59`}
                  tabindex={activeDay === dayIdx && activeHour === hour ? 0 : -1} data-day={dayIdx} data-hour={hour}
                  onpointerdown={event => start(event, dayIdx, hour)}
                  onpointerenter={() => { if (painting !== null) model.paint(dayIdx, hour, painting); }}
                  onfocus={() => { activeDay = dayIdx; activeHour = hour; }}
                  onkeydown={event => keydown(event, dayIdx, hour)}></div>
              {/each}
            </div>
          {/each}
        </div>
        {#if table.errorField === "grid"}<p class="error" id={`${ids}-grid-error`} role="alert">{table.error}</p>{/if}
        <div class="summary" aria-live="polite">
          {#each expressions as expression (expression)}<p>{cronPreview(expression)}</p>{:else}<p class="muted">No hours selected.</p>{/each}
          {#if expressions.length}<code>{expressions.join("  |  ")}</code>{/if}
        </div>
        <label class="field">
          <span>Stop after {table.mode === "extend" ? "(needed)" : "(optional)"}</span>
          <input id={`${ids}-expiry`} type="date" value={table.expiry} aria-invalid={table.errorField === "expiry" ? "true" : undefined} aria-describedby={table.errorField === "expiry" ? `${ids}-expiry-error` : undefined} oninput={event => model.setTimetableExpiry(event.currentTarget.value)} />
        </label>
        {#if table.errorField === "expiry"}<p class="error" id={`${ids}-expiry-error`} role="alert">{table.error}</p>{/if}
      </div>
      <footer>
        <Button onclick={() => model.closeTimetable()}>Cancel</Button>
        <Button tone="primary" onclick={apply}>{table.mode === "extend" ? "Add hours" : "Apply"}</Button>
      </footer>
    </div>
  </WindowDialog>
{/if}

<style>
  .timetable { display: flex; flex-direction: column; min-height: 0; flex: 1; }
  .body { display: grid; gap: 10px; flex: 1; min-height: 0; overflow: auto; padding: 10px 16px; }
  .presets { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .count { margin-left: auto; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .grid { display: grid; gap: 2px; user-select: none; touch-action: none; }
  .grid-row { display: grid; grid-template-columns: 40px repeat(24, minmax(18px, 1fr)); gap: 2px; }
  .header { display: grid; place-items: center; font-size: 11px; }
  .header.day { justify-items: start; }
  .cell { height: 22px; border-radius: var(--karatala-radius-option, 2px); background: var(--theme-workbench-input); cursor: pointer; }
  .cell:hover:where(:global([data-ui-hover="true"] *)) { background: var(--theme-workbench-hover); }
  .cell.on { background: var(--theme-workbench-accent); }
  .cell.on:hover:where(:global([data-ui-hover="true"] *)) { background: color-mix(in srgb, var(--theme-workbench-accent) 80%, var(--theme-workbench-foreground)); }
  /* Functional keyboard focus: the bottom line used by KoMandir fields. */
  .cell:focus-visible { outline: none; background-image: linear-gradient(to top, var(--karatala-color-edge, var(--theme-workbench-foreground)) 2px, transparent 2px); }
  .summary { display: grid; gap: 2px; font-size: var(--ui-font-small); }
  .summary p { margin: 0; }
  .summary code { color: var(--theme-workbench-muted); overflow-wrap: anywhere; }
  .muted { color: var(--theme-workbench-muted); }
  .field { display: grid; gap: 3px; justify-self: start; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .field input { color: var(--theme-workbench-foreground); font-size: var(--ui-font-normal); }
  .error { margin: 0; color: var(--theme-status-delete); font-size: var(--ui-font-small); }
  footer { display: flex; justify-content: flex-end; gap: 6px; padding: 10px 16px 12px; }
</style>
