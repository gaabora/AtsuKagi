<script lang="ts">
  // One trigger: a set time, every minute in an hour range, a short interval, or a cron expression.
  import Button from "@karatala/ui/UiButton.svelte";
  import { cronPreview, intervalPreview, scheduleFields, triggerError } from "./rules";
  import type { AutomationsModel } from "./automations.svelte";
  import type { Trigger, TriggerMode } from "./types";

  let { model, trigger, index, onchange }: { model: AutomationsModel; trigger: Trigger; index: number; onchange(): void } = $props();
  const ids = $props.id();

  const isSchedule = $derived(trigger.type === "schedule");
  const fields = $derived(isSchedule ? scheduleFields(trigger) : { mode: "interval" as TriggerMode });
  const mode = $derived<TriggerMode>(trigger._mode ?? fields.mode);
  const days = $derived(fields.days ?? []);
  const error = $derived(triggerError(trigger));
  const preview = $derived(error || (isSchedule ? cronPreview(`${trigger.value}`) : intervalPreview(trigger.value)));
  // Monday first, as the weekly grid shows days.
  const DAY_ORDER = [[1, "Mon"], [2, "Tue"], [3, "Wed"], [4, "Thu"], [5, "Fri"], [6, "Sat"], [0, "Sun"]] as const;

  let timeValue = $derived(fields.time ?? "09:00");
  let startValue = $derived(`${fields.start ?? 8}`);
  let endValue = $derived(`${fields.end ?? 17}`);

  function writeSchedule(nextDays: number[] = days): void {
    if (mode === "time") model.setSchedule(trigger, { time: timeValue, days: nextDays });
    else model.setSchedule(trigger, { start: startValue, end: endValue, days: nextDays });
    onchange();
  }

  function toggleDay(day: number, on: boolean): void {
    writeSchedule(on ? [...new Set([...days, day])].sort() : days.filter(entry => entry !== day));
  }
</script>

<div class="trigger" data-trigger-index={index}>
  <div class="trigger-heading">
    <strong>Trigger {index + 1}</strong>
    <Button aria-label={`Remove trigger ${index + 1}`} onclick={() => { model.deleteTrigger(index); onchange(); }}>Remove</Button>
  </div>
  <label class="field">
    <span>When to check</span>
    <select value={mode} onchange={event => { model.setTriggerMode(trigger, event.currentTarget.value as TriggerMode); onchange(); }}>
      <option value="time">At a set time</option>
      <option value="hours">Every minute during selected hours</option>
      <option value="interval">Every few seconds</option>
      <option value="custom">Custom schedule (cron)</option>
    </select>
  </label>

  {#if mode === "interval"}
    <label class="field"><span>Check every, seconds</span>
      <input type="number" min="1" max="59.999" step="0.001" value={Number(trigger.value) / 1000} oninput={event => { trigger.value = Math.round(Number(event.currentTarget.value) * 1000); onchange(); }} />
    </label>
    <p class="muted">For checks faster than a minute. For longer intervals, use a schedule.</p>
  {:else if mode === "custom"}
    <label class="field"><span>Cron expression</span>
      <input type="text" spellcheck="false" placeholder="minute hour day month weekday" value={`${trigger.value}`} oninput={event => { trigger.value = event.currentTarget.value; onchange(); }} />
    </label>
    <p class="muted">Five fields: minute, hour, day of month, month, weekday.</p>
  {:else}
    {#if mode === "time"}
      <label class="field"><span>At local time</span>
        <input type="time" value={timeValue} oninput={event => { timeValue = event.currentTarget.value; writeSchedule(); }} />
      </label>
    {:else}
      <div class="two-columns">
        <label class="field"><span>From hour</span><input type="number" min="0" max="23" value={startValue} oninput={event => { startValue = event.currentTarget.value; writeSchedule(); }} /></label>
        <label class="field"><span>Through hour (included)</span><input type="number" min="0" max="23" value={endValue} oninput={event => { endValue = event.currentTarget.value; writeSchedule(); }} /></label>
      </div>
    {/if}
    <fieldset class="days">
      <legend>Days</legend>
      {#each DAY_ORDER as [day, label] (day)}
        <label class="day"><input type="checkbox" checked={days.includes(day)} onchange={event => toggleDay(day, event.currentTarget.checked)} /><span>{label}</span></label>
      {/each}
    </fieldset>
  {/if}

  <p class="preview" class:error={Boolean(error)}>{preview}</p>

  <details>
    <summary>More trigger options</summary>
    <label class="field" for={`${ids}-expires`}><span>Stop after this date (optional)</span></label>
    <input id={`${ids}-expires`} type="date" value={trigger.expires ?? ""} oninput={event => { if (event.currentTarget.value) trigger.expires = event.currentTarget.value; else delete trigger.expires; onchange(); }} />
    <div class="inline-actions">
      {#if isSchedule}<Button onclick={() => model.openTimetable(index, "edit")}>Weekly grid</Button>{/if}
      <Button onclick={() => { model.duplicateTrigger(index); onchange(); }}>Copy trigger</Button>
    </div>
  </details>
</div>

<style>
  .trigger { display: grid; gap: 8px; padding: 10px; border-radius: 6px; background: var(--theme-workbench-raised); }
  .trigger-heading { display: flex; align-items: center; justify-content: space-between; }
  .field { display: grid; gap: 3px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .two-columns { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .days { display: flex; flex-wrap: wrap; gap: 4px 10px; margin: 0; padding: 0; border: 0; }
  .days legend { margin-bottom: 4px; padding: 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .day { display: inline-flex; align-items: center; gap: 4px; }
  .muted { margin: 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .preview { margin: 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .preview.error { color: var(--delete); }
  details summary { cursor: pointer; color: var(--theme-workbench-muted); }
  details[open] { display: grid; gap: 6px; }
  .inline-actions { display: flex; gap: 6px; }
</style>
