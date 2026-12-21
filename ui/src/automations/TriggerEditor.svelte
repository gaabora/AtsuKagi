<script lang="ts">
  // One trigger: a set time, every minute in an hour range, a short interval, or a cron expression.
  import Button from "@karatala/ui/UiButton.svelte";
  import CheckButton from "@karatala/ui/UiCheckButton.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import HelpButton from "@karatala/ui/UiHelpButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import NumberStepper from "@karatala/ui/UiNumberStepper.svelte";
  import { ICONS } from "./icons";
  import { cronPreview, intervalPreview, scheduleFields } from "./rules";
  import type { AutomationsModel } from "./automations.svelte";
  import type { Trigger, TriggerMode } from "./types";

  let { model, trigger, index, onchange }: { model: AutomationsModel; trigger: Trigger; index: number; onchange(): void } = $props();
  const ids = $props.id();

  const MODES: { value: TriggerMode; label: string }[] = [
    { value: "time", label: "At a time" },
    { value: "hours", label: "Every minute in hours" },
    { value: "interval", label: "Every few seconds" },
    { value: "custom", label: "Custom (cron)" },
  ];
  // Monday first, as the weekly grid shows days.
  const DAY_ORDER = [[1, "Mon"], [2, "Tue"], [3, "Wed"], [4, "Thu"], [5, "Fri"], [6, "Sat"], [0, "Sun"]] as const;

  const isSchedule = $derived(trigger.type === "schedule");
  const fields = $derived(isSchedule ? scheduleFields(trigger) : { mode: "interval" as TriggerMode });
  const mode = $derived<TriggerMode>(trigger._mode ?? fields.mode);
  const days = $derived(fields.days ?? []);
  const issue = $derived(model.issueFor(`trigger:${index}`));
  const preview = $derived(isSchedule ? cronPreview(`${trigger.value}`) : intervalPreview(trigger.value));

  let timeValue = $derived(fields.time ?? "09:00");
  let startValue = $derived(Number(fields.start ?? 8));
  let endValue = $derived(Number(fields.end ?? 17));

  function writeSchedule(nextDays: number[] = days): void {
    if (mode === "time") model.setSchedule(trigger, { time: timeValue, days: nextDays });
    else model.setSchedule(trigger, { start: `${startValue}`, end: `${endValue}`, days: nextDays });
    onchange();
  }

  function toggleDay(day: number, on: boolean): void {
    writeSchedule(on ? [...new Set([...days, day])].sort() : days.filter(entry => entry !== day));
  }
</script>

<div class="trigger" data-trigger-index={index}>
  <div class="trigger-row">
    <Dropdown label={`Trigger ${index + 1} type`} value={mode} options={MODES} onChange={value => { model.setTriggerMode(trigger, value); onchange(); }} />
    <span class="spacer"></span>
    {#if isSchedule}
      <Button variant="icon" filled={false} label="Edit in the weekly grid" onclick={() => model.openTimetable(index, "edit")}><Icon path={ICONS.grid} size={16} /></Button>
    {/if}
    <Button variant="icon" filled={false} label={`Copy trigger ${index + 1}`} onclick={() => { model.duplicateTrigger(index); onchange(); }}><Icon path={ICONS.copy} size={16} /></Button>
    <Button variant="icon" filled={false} label={`Remove trigger ${index + 1}`} onclick={() => { model.deleteTrigger(index); onchange(); }}><Icon name="sharedControls.remove" size={16} /></Button>
  </div>

  <div class="inputs">
    {#if mode === "interval"}
      <span class="field">
        <span>Check every</span>
        <NumberStepper label="Check every" value={Number(trigger.value) / 1000} min={1} max={59.999} step={1} largeStep={10} allowFractionalInput decimalPlaces={3} suffix="s" onchange={value => { trigger.value = Math.round(value * 1000); onchange(); }} />
      </span>
      <HelpButton message="For checks faster than a minute. For longer waits, use At a time or Every minute in hours." />
    {:else if mode === "custom"}
      <label class="field wide">
        <span>Cron</span>
        <input type="text" spellcheck="false" placeholder="0 9 * * 1-5" value={`${trigger.value}`} aria-invalid={issue ? "true" : undefined} aria-describedby={`${ids}-issue`} oninput={event => { trigger.value = event.currentTarget.value; onchange(); }} />
      </label>
      <HelpButton message="Five parts: minute, hour, day of month, month, weekday. Example: 0 9 * * 1-5 runs at 09:00 from Monday to Friday. * means every value, 1-5 is a range, */15 is every 15th." />
    {:else}
      {#if mode === "time"}
        <label class="field">
          <span>Time</span>
          <input type="time" value={timeValue} aria-invalid={issue ? "true" : undefined} aria-describedby={`${ids}-issue`} oninput={event => { timeValue = event.currentTarget.value; writeSchedule(); }} />
        </label>
      {:else}
        <span class="field">
          <span>From</span>
          <NumberStepper label="From hour" value={startValue} min={0} max={23} step={1} largeStep={6} suffix=":00" onchange={value => { startValue = value; writeSchedule(); }} />
        </span>
        <span class="field">
          <span>To</span>
          <NumberStepper label="To hour, included" value={endValue} min={0} max={23} step={1} largeStep={6} suffix=":59" onchange={value => { endValue = value; writeSchedule(); }} />
        </span>
      {/if}
      <div class="days" role="group" aria-label="Days">
        {#each DAY_ORDER as [day, label] (day)}
          <CheckButton dense {label} checked={days.includes(day)} onChange={on => toggleDay(day, on)} />
        {/each}
      </div>
    {/if}
  </div>

  <div class="trigger-row">
    <label class="field">
      <span>Stop after</span>
      <input type="date" value={trigger.expires ?? ""} oninput={event => { if (event.currentTarget.value) trigger.expires = event.currentTarget.value; else delete trigger.expires; onchange(); }} />
    </label>
    <p class="preview" id={`${ids}-issue`} class:error={Boolean(issue)} aria-live="polite">{issue || preview}</p>
  </div>
</div>

<style>
  .trigger { display: grid; gap: 8px; padding: 8px 10px; border-radius: var(--karatala-radius-control, 5px); background: var(--theme-workbench-raised); }
  .trigger-row, .inputs { display: flex; flex-wrap: wrap; align-items: end; gap: 8px 12px; }
  .trigger-row:first-child { align-items: center; }
  .spacer { flex: 1; }
  .field { display: grid; gap: 3px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .field.wide { flex: 1 1 240px; }
  .field input { color: var(--theme-workbench-foreground); font-size: var(--ui-font-normal); }
  .days { display: flex; flex-wrap: wrap; gap: 4px; }
  .preview { flex: 1 1 240px; margin: 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); align-self: center; }
  .preview.error { color: var(--theme-status-delete); }
</style>
