<script lang="ts">
  // Weekly timetable: drag across hours to paint them, or use Enter and Space. Day and hour headers toggle a whole row or column.
  import WindowDialog from "@karatala/ui/UiWindowDialog.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import { onMount } from "svelte";
  import { selectionToCron } from "./rules";
  import type { AutomationsModel } from "./automations.svelte";

  let { model, onchange }: { model: AutomationsModel; onchange(): void } = $props();
  const ROWS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
  const HOURS = Array.from({ length: 24 }, (_, hour) => hour);
  let painting: boolean | null = null;

  const table = $derived(model.timetable);
  const expressions = $derived(table ? selectionToCron(table.selection) : []);

  onMount(() => {
    const stop = () => { painting = null; };
    document.addEventListener("pointerup", stop);
    return () => document.removeEventListener("pointerup", stop);
  });

  function start(event: PointerEvent, day: number, hour: number): void {
    if (!table || event.button !== 0) return;
    event.preventDefault();
    painting = !table.selection[day][hour];
    model.paint(day, hour, painting);
  }

  function apply(): void {
    if (model.applyTimetable()) onchange();
  }
</script>

{#if table}
  <WindowDialog title={table.mode === "extend" ? "Extend schedule" : "Weekly timetable"} initialSize={{ width: 820, height: 560 }} onClose={() => model.closeTimetable()}>
    <div class="timetable">
      <div class="body">
        <p>Select hours with the pointer, Enter, or Space. Day and hour headers toggle a full row or column.</p>
        <p class="muted">Checks run every minute in selected hours. Applying replaces the current trigger and its minute setting.</p>
        <div class="grid" role="grid" aria-label="Weekly hours">
          <div role="row" class="grid-row">
            <span class="corner" role="columnheader"></span>
            {#each HOURS as hour (hour)}<button type="button" class="hour" role="columnheader" aria-label={`Toggle ${hour}:00 on all days`} onclick={() => model.toggleHour(hour)}>{hour}</button>{/each}
          </div>
          {#each ROWS as day, dayIdx (day)}
            <div role="row" class="grid-row">
              <button type="button" class="day" role="rowheader" aria-label={`Toggle all hours on ${day}`} onclick={() => model.toggleDay(dayIdx)}>{day}</button>
              {#each HOURS as hour (hour)}
                <button type="button" class="cell" class:on={table.selection[dayIdx][hour]} aria-pressed={table.selection[dayIdx][hour]} aria-label={`${day} ${hour}:00`}
                  onpointerdown={event => start(event, dayIdx, hour)}
                  onpointerenter={() => { if (painting !== null) model.paint(dayIdx, hour, painting); }}
                  onclick={event => { if (event.detail === 0) model.paint(dayIdx, hour, !table.selection[dayIdx][hour]); }}></button>
              {/each}
            </div>
          {/each}
        </div>
        <label class="field"><span>Stop date {table.mode === "extend" ? "(required)" : "(optional)"}</span>
          <input type="date" value={table.expiry} oninput={event => { if (model.timetable) model.timetable.expiry = event.currentTarget.value; }} />
        </label>
        <div class="cron"><strong>Generated cron</strong><code>{expressions.join(" | ") || "Select at least one hour"}</code></div>
        {#if model.message && model.messageKind === "error"}<p class="error" role="alert">{model.message}</p>{/if}
      </div>
      <footer>
        <Button onclick={() => model.closeTimetable()}>Cancel</Button>
        <Button onclick={() => model.clearTimetable()}>Clear</Button>
        <Button tone="primary" onclick={apply}>Apply</Button>
      </footer>
    </div>
  </WindowDialog>
{/if}

<style>
  .timetable { display: flex; flex-direction: column; height: 100%; min-height: 0; }
  .body { flex: 1; min-height: 0; overflow: auto; padding: 8px 16px; }
  .body p { margin: 0 0 6px; }
  .muted { color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .grid { display: grid; gap: 2px; margin: 10px 0; user-select: none; }
  .grid-row { display: grid; grid-template-columns: 40px repeat(24, minmax(18px, 1fr)); gap: 2px; }
  .hour, .day { padding: 0; border: 0; color: var(--theme-workbench-muted); background: transparent; font-size: 11px; cursor: pointer; }
  .day { text-align: left; }
  .cell { height: 22px; padding: 0; border: 0; border-radius: 3px; background: var(--theme-workbench-input); cursor: pointer; }
  .cell.on { background: var(--theme-workbench-accent); }
  .cell:focus-visible, .hour:focus-visible, .day:focus-visible { outline: 2px solid var(--theme-workbench-accent); outline-offset: 1px; }
  .field { display: grid; gap: 3px; max-width: 220px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .cron { display: grid; gap: 3px; margin-top: 10px; }
  .cron code { overflow-wrap: anywhere; }
  .error { color: var(--delete); }
  footer { display: flex; justify-content: flex-end; gap: 6px; padding: 10px 16px 12px; }
</style>
