<script lang="ts">
  // Hour chart in SVG with theme colors: one line per series, a gap where an hour has no data (never a line through it, never a zero).
  // Hover or the arrow keys show the values of one hour in a tooltip, one line each; a hidden status line reads them to screen readers.
  // The summary under the chart stays the same: the period, with its values in bold.
  // No chart library: karatala has none, and a line chart of at most 768 hours needs no more than this.
  export interface ChartSeries { label: string; values: (number | null)[]; tone: "accent" | "peak" | "muted"; dashed?: boolean }

  let { title, hours, series, format, tickHours, tickLabel, hourLabel, summary, height = 150 }: {
    title: string;
    hours: number[];
    series: ChartSeries[];
    format(value: number): string;
    /** Hours that get a label on the time axis. */
    tickHours: number[];
    tickLabel(hour: number): string;
    /** Full text of one hour for the tooltip, in local time. */
    hourLabel(hour: number): string;
    summary: string;
    height?: number;
  } = $props();

  const ids = $props.id();
  const PAD = { left: 56, right: 10, top: 10, bottom: 22 };
  let width = $state(600);
  let cursor = $state<number | null>(null);

  const max = $derived(Math.max(0, ...series.flatMap(entry => entry.values.filter((value): value is number => value !== null))));
  const gridStep = $derived(niceStep(max));
  const top = $derived(Math.max(1, Math.ceil(max * 1.05 / gridStep)) * gridStep);
  const plotWidth = $derived(Math.max(10, width - PAD.left - PAD.right));
  const plotHeight = $derived(height - PAD.top - PAD.bottom);
  const step = $derived(hours.length > 1 ? plotWidth / (hours.length - 1) : plotWidth);
  const xOf = (idx: number) => PAD.left + (hours.length > 1 ? idx * step : plotWidth / 2);
  const yOf = (value: number) => PAD.top + plotHeight - (top ? value / top : 0) * plotHeight;
  const hasData = $derived(series.some(entry => entry.values.some(value => value !== null)));

  /** A round grid step for the value axis: 1, 2, 2.5 or 5 times a power of ten, about a quarter of the largest value. */
  function niceStep(value: number): number {
    if (!(value > 0)) return 1;
    const rough = value * 1.05 / 4;
    const power = 10 ** Math.floor(Math.log10(rough));
    return [1, 2, 2.5, 5, 10].map(factor => factor * power).find(candidate => candidate >= rough) ?? rough;
  }
  /** Line pieces between gaps; a single hour between two gaps is a dot. */
  function pieces(values: (number | null)[]): { path: string; dots: [number, number][] } {
    let path = "";
    const dots: [number, number][] = [];
    let run: [number, number][] = [];
    const flush = () => {
      if (run.length === 1) dots.push(run[0]!);
      else if (run.length > 1) path += run.map(([x, y], idx) => `${idx ? "L" : "M"}${x.toFixed(1)},${y.toFixed(1)}`).join("");
      run = [];
    };
    values.forEach((value, idx) => { if (value === null) flush(); else run.push([xOf(idx), yOf(value)]); });
    flush();
    return { path, dots };
  }

  /** Time labels that fit: a label is left out when it would sit closer than 58 px to the one before it. */
  const shownTicks = $derived.by(() => {
    let lastX = -Infinity;
    return tickHours.filter(hour => {
      const idx = hours.indexOf(hour);
      if (idx < 0 || xOf(idx) - lastX < 58) return false;
      lastX = xOf(idx);
      return true;
    });
  });

  const drawn = $derived(series.map(entry => ({ ...entry, ...pieces(entry.values) })));
  const gridValues = $derived(Array.from({ length: Math.round(top / gridStep) + 1 }, (_, idx) => idx * gridStep));

  function pointAt(event: PointerEvent): void {
    const box = (event.currentTarget as SVGElement).getBoundingClientRect();
    const scale = box.width ? width / box.width : 1;
    const x = (event.clientX - box.left) * scale;
    cursor = Math.max(0, Math.min(hours.length - 1, Math.round((x - PAD.left) / (step || 1))));
  }

  function onKeydown(event: KeyboardEvent): void {
    const last = hours.length - 1;
    if (event.key === "ArrowRight") cursor = Math.min(last, (cursor ?? -1) + 1);
    else if (event.key === "ArrowLeft") cursor = Math.max(0, (cursor ?? last + 1) - 1);
    else if (event.key === "Home") cursor = 0;
    else if (event.key === "End") cursor = last;
    else if (event.key === "Escape" && cursor !== null) cursor = null;
    else return;
    event.preventDefault();
  }

  const tipText = $derived(cursor === null ? "" : `${hourLabel(hours[cursor]!)}: ${series.map(entry => `${entry.label} ${entry.values[cursor!] === null ? "no data" : format(entry.values[cursor!]!)}`).join(", ")}`);
  /** Values with a unit ("19 GB", "41 °C", "5 %") are bold in the summary, so they are easy to find. */
  const summaryParts = $derived(summary.split(/(\d[\d.,]*\s?(?:[KMGTP]i?B|B|°C|%)(?![\w]))/).filter(Boolean).map(text => ({ text, strong: /^\d[\d.,]*\s?(?:[KMGTP]i?B|B|°C|%)$/.test(text) })));
  const tipLeft =$derived(cursor === null ? 0 : Math.min(Math.max(xOf(cursor), 90), width - 90));
</script>

<figure class="metrics-chart" bind:clientWidth={width}>
  <figcaption id={`${ids}-title`}>
    <span class="chart-title">{title}</span>
    <span class="chart-legend" aria-hidden="true">
      {#each series as entry (entry.label)}<span class={`legend-item tone-${entry.tone}`} class:dashed={entry.dashed}><i></i>{entry.label}</span>{/each}
    </span>
  </figcaption>
  <!-- The chart takes focus so the arrow keys can move the hour cursor; the values are read from the status line below. -->
  <!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions -->
  <svg width={width} {height} viewBox={`0 0 ${width} ${height}`} role="img" aria-labelledby={`${ids}-title`} aria-describedby={`${ids}-summary`} tabindex="0"
    onpointermove={pointAt} onpointerleave={() => cursor = null} onkeydown={onKeydown} onblur={() => cursor = null}>
    {#each gridValues as value (value)}
      <line class="grid" x1={PAD.left} x2={width - PAD.right} y1={yOf(value)} y2={yOf(value)} />
      <text class="axis" x={PAD.left - 6} y={yOf(value) + 4} text-anchor="end">{format(value)}</text>
    {/each}
    {#each shownTicks as hour (hour)}
      {@const idx = hours.indexOf(hour)}
      {#if idx >= 0}
        <line class="tick" x1={xOf(idx)} x2={xOf(idx)} y1={PAD.top + plotHeight} y2={PAD.top + plotHeight + 4} />
        <text class="axis" x={xOf(idx)} y={height - 6} text-anchor="middle">{tickLabel(hour)}</text>
      {/if}
    {/each}
    {#each drawn as entry (entry.label)}
      <path class={`line tone-${entry.tone}`} class:dashed={entry.dashed} d={entry.path} />
      {#each entry.dots as [x, y], idx (idx)}<circle class={`dot tone-${entry.tone}`} cx={x} cy={y} r="2.2" />{/each}
    {/each}
    {#if cursor !== null}
      <line class="cursor" x1={xOf(cursor)} x2={xOf(cursor)} y1={PAD.top} y2={PAD.top + plotHeight} />
      {#each series as entry (entry.label)}
        {#if entry.values[cursor] !== null}<circle class={`dot tone-${entry.tone}`} cx={xOf(cursor)} cy={yOf(entry.values[cursor]!)} r="3.2" />{/if}
      {/each}
    {/if}
    {#if !hasData}<text class="empty" x={PAD.left + plotWidth / 2} y={PAD.top + plotHeight / 2} text-anchor="middle">No data for this period</text>{/if}
  </svg>
  {#if cursor !== null}
    <div class="chart-tip" style={`left: ${tipLeft}px`} aria-hidden="true">
      <strong class="tip-hour">{hourLabel(hours[cursor]!)}</strong>
      {#each series as entry (entry.label)}
        {@const value = entry.values[cursor]}
        <span class={`tip-row legend-item tone-${entry.tone}`} class:dashed={entry.dashed}><i></i><span class="tip-label">{entry.label}</span><b class:no-data={value === null}>{value === null ? "no data" : format(value)}</b></span>
      {/each}
    </div>
  {/if}
  <!-- The hour under the cursor only goes to the tooltip; screen readers get it from this hidden line. The summary below does not change. -->
  <span class="hidden-live" role="status">{tipText}</span>
  <p class="chart-summary" id={`${ids}-summary`}>{#each summaryParts as part, idx (idx)}{#if part.strong}<b>{part.text}</b>{:else}{part.text}{/if}{/each}</p>
</figure>

<style>
  .metrics-chart { position: relative; display: grid; gap: 4px; min-width: 0; margin: 0; }
  figcaption { display: flex; flex-wrap: wrap; align-items: baseline; justify-content: space-between; gap: 4px 12px; }
  .chart-title { font-weight: var(--ui-weight-strong); }
  .chart-legend { display: inline-flex; flex-wrap: wrap; gap: 10px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .legend-item { display: inline-flex; align-items: center; gap: 4px; }
  .legend-item i { display: inline-block; width: 14px; border-top: 2px solid currentColor; }
  .legend-item.dashed i { border-top-style: dashed; }
  svg { display: block; width: 100%; max-width: 100%; height: auto; overflow: visible; border-radius: var(--karatala-radius-control, 4px); outline: none; }
  svg:focus-visible { box-shadow: 0 0 0 2px var(--karatala-color-accent); }
  .grid { stroke: color-mix(in srgb, var(--karatala-color-text) 12%, transparent); stroke-width: 1; }
  .tick { stroke: color-mix(in srgb, var(--karatala-color-text) 30%, transparent); }
  .axis { fill: var(--karatala-color-muted); font-size: 10px; font-variant-numeric: tabular-nums; }
  .empty { fill: var(--karatala-color-muted); font-size: 12px; }
  .line { fill: none; stroke-width: 1.6; stroke-linejoin: round; stroke-linecap: round; }
  .line.dashed { stroke-dasharray: 4 3; stroke-width: 1.2; opacity: 0.75; }
  .tone-accent { stroke: var(--karatala-color-accent); fill: var(--karatala-color-accent); color: var(--karatala-color-accent); }
  .tone-peak { stroke: var(--karatala-color-text); fill: var(--karatala-color-text); color: var(--karatala-color-text); }
  .tone-muted { stroke: var(--karatala-color-muted); fill: var(--karatala-color-muted); color: var(--karatala-color-muted); }
  .line.tone-accent, .line.tone-peak, .line.tone-muted { fill: none; }
  .legend-item.tone-accent, .legend-item.tone-peak, .legend-item.tone-muted { fill: none; stroke: none; }
  .cursor { stroke: color-mix(in srgb, var(--karatala-color-text) 45%, transparent); stroke-dasharray: 2 2; }
  .chart-tip { position: absolute; top: 22px; z-index: 3; max-width: 260px; padding: 4px 8px; border-radius: var(--karatala-radius-popup, 6px); color: var(--karatala-color-text); background: var(--karatala-color-surface); box-shadow: var(--ui-popup-shadow, 0 4px 16px rgb(0 0 0 / 30%)); font-size: var(--ui-font-small); pointer-events: none; transform: translateX(-50%); }
  .chart-tip { display: grid; gap: 2px; min-width: 150px; padding: 6px 10px; }
  .tip-hour { margin-bottom: 2px; font-weight: var(--ui-weight-strong); white-space: nowrap; }
  .tip-row { display: grid; grid-template-columns: 14px auto 1fr; gap: 6px; fill: none; stroke: none; }
  .tip-label { color: var(--karatala-color-muted); }
  .tip-row b { justify-self: end; color: var(--karatala-color-text); font-weight: var(--ui-weight-strong); font-variant-numeric: tabular-nums; white-space: nowrap; }
  .tip-row b.no-data { color: var(--karatala-color-muted); font-weight: var(--ui-weight-normal); }
  .hidden-live { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); }
  .chart-summary { margin: 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .chart-summary b { color: var(--karatala-color-text); font-weight: var(--ui-weight-strong); font-variant-numeric: tabular-nums; }
</style>
