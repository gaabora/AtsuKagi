<script lang="ts">
  // A choice of a few values: segments when choices.ts allows them and they fit in one line of the place, otherwise the dropdown.
  // A hidden copy of the segments is measured against the width of the parent, minus reserve (room for a reset button that comes and goes),
  // so the choice does not change when a value is chosen; it changes only when the place or the UI Scale changes.
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { choiceSegments, type ChoiceOption } from "./choices";

  let { label, value, options, field = {}, placeholder, reserve = 0, disabled = false, onChange }: {
    label: string;
    value: string;
    options: readonly ChoiceOption[];
    /** type and choice of the descriptor: an open list type or choice "list" keeps the dropdown. */
    field?: { type?: string; choice?: string };
    placeholder?: string;
    /** Pixels of the parent that other controls may need, such as the reset button of a settings row. */
    reserve?: number;
    disabled?: boolean;
    onChange(value: string): void;
  } = $props();

  const segments = $derived(choiceSegments(options, field));
  let host = $state<HTMLElement>();
  let measure = $state<HTMLElement>();
  let fits = $state(false);

  $effect(() => {
    if (!host || !measure || !segments) { fits = false; return; }
    const room = host.parentElement ?? host;
    const check = () => { fits = !!measure && measure.offsetWidth <= room.clientWidth - reserve; };
    check();
    const observer = new ResizeObserver(check);
    observer.observe(room);
    observer.observe(measure);
    return () => observer.disconnect();
  });
</script>

<div class="choice-control" class:is-segments={!!segments && fits} bind:this={host}>
  {#if segments && fits}
    <SegmentedControl {label} {value} {disabled} options={segments} onChange={next => onChange(next)} />
  {:else}
    <Dropdown {label} {value} {disabled} options={options.map(option => ({ value: option.value, label: option.label || option.value }))} placeholder={placeholder ?? (value || "Choose")} onChange={next => onChange(next)} />
  {/if}
  {#if segments}
    <!-- The copy for the measure: not seen, not read, no focus. -->
    <div class="choice-measure-box" aria-hidden="true" inert>
      <div class="choice-measure" bind:this={measure}><SegmentedControl {label} {value} options={segments} scrollable={false} onChange={() => {}} /></div>
    </div>
  {/if}
</div>

<style>
  .choice-control { position: relative; display: flex; justify-content: inherit; min-width: 0; width: 100%; }
  .choice-control.is-segments { width: auto; max-width: 100%; }
  .choice-control > :global(.ui-dropdown) { width: 100%; }
  /* A box of no size that cuts off the copy, so it adds no scroll width to the page. */
  .choice-measure-box { position: absolute; top: 0; left: 0; width: 0; height: 0; overflow: hidden; visibility: hidden; pointer-events: none; }
  .choice-measure { width: max-content; }
</style>
