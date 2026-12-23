<script lang="ts">
  // Metrics history on the Metrics Logger page: Overview, Programs and Drives for a local day, week or month.
  // It only reads what the plugin has already saved; it never changes the collection.
  import Button from "@karatala/ui/UiButton.svelte";
  import ColumnHeader from "@karatala/ui/UiColumnHeader.svelte";
  import DataTable from "@karatala/ui/UiDataTable.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import TabSurface from "@karatala/ui/UiTabSurface.svelte";
  import TableRow from "@karatala/ui/UiTableRow.svelte";
  import MetricsChart, { type ChartSeries } from "./MetricsChart.svelte";
  import { driveCards, otherVolumes, statusText, type DriveCard, type DriveVolumesReply, type VolumeView } from "./drives";
  import { appStats, driveName, pathHints, driveStats, hourSeries, hourValues, periodOf, sumTotals, writtenPerDay, type AppStats, type DriveStats, type MetricsKind, type MetricsReply, type PeriodKind, type SeriesPoint } from "./history";
  import { formatAxisSize, formatHour, formatNumber, formatSize, seriesSummary, tickHoursOf, tickLabelOf } from "./format";
  import type { SettingsStore } from "../settings/store.svelte";

  type Tab = "overview" | "programs" | "drives";
  type SortKey = "file" | "privateAverage" | "privatePeak" | "commitAverage" | "written";

  let { store }: { store: SettingsStore } = $props();
  const ids = $props.id();
  const TABS: { value: Tab; label: string }[] = [{ value: "overview", label: "Overview" }, { value: "programs", label: "Programs" }, { value: "drives", label: "Drives" }];
  const PERIODS = [{ value: "day" as const, label: "Day" }, { value: "week" as const, label: "Week" }, { value: "month" as const, label: "Month" }];
  const TOP_COUNT = 5;
  const TABLE_LIMIT = 300;

  let tab = $state<Tab>("overview");
  let periodKind = $state<PeriodKind>("day");
  let offset = $state(0);
  let chosenApp = $state("");
  let search = $state("");
  let sortKey = $state<SortKey>("privateAverage");
  let sortAscending = $state(false);
  let loading = $state(false);
  let error = $state("");
  let replies = $state.raw<Partial<Record<MetricsKind, unknown[][]>>>({});
  let requestNumber = 0;

  const period = $derived(periodOf(periodKind, new Date(), offset));
  const hours = $derived(Array.from({ length: period.endHour - period.startHour }, (_, idx) => period.startHour + idx));
  const ticks = $derived(tickHoursOf(periodKind, hours));
  const isCurrent = $derived(offset >= 0);

  /** The kinds that the visible tab needs. */
  const needed = $derived<MetricsKind[]>(tab === "overview" ? ["system", "apps"] : tab === "programs" ? (chosenApp ? ["app"] : ["apps"]) : ["drives", "driveState"]);

  $effect(() => {
    const kinds = needed;
    const request = { startHour: period.startHour, endHour: period.endHour };
    const name = chosenApp;
    const number = ++requestNumber;
    loading = true;
    error = "";
    Promise.all(kinds.map(kind => store.host.getMetricsHistory({ kind, ...request, ...(kind === "app" ? { name } : {}) }).catch((failure: Error): MetricsReply => ({ ok: false, error: failure.message }))))
      .then(results => {
        if (number !== requestNumber) return;
        const failed = results.find(result => !result?.ok);
        error = failed ? failed.error || "The metrics history could not be read." : "";
        replies = Object.fromEntries(kinds.map((kind, idx) => [kind, results[idx]?.ok ? results[idx]!.rows ?? [] : []]));
        loading = false;
      });
  });

  // --- Overview ---
  const systemRows = $derived(replies.system ?? []);
  const ramPoints = $derived(hourSeries(hourValues(systemRows, "RAM"), period.startHour, period.endHour));
  const pagePoints = $derived(hourSeries(hourValues(systemRows, "Page file"), period.startHour, period.endHour));
  const apps = $derived(appStats(replies.apps ?? []));
  const hints = $derived(pathHints(apps.map(app => app.name)));
  const topMemory = $derived([...apps].filter(app => app.privateAverage !== null).sort((first, second) => second.privateAverage! - first.privateAverage!).slice(0, TOP_COUNT));
  const topWriters = $derived([...apps].filter(app => app.written > 0).sort((first, second) => second.written - first.written).slice(0, TOP_COUNT));

  function chartSeries(points: SeriesPoint[]): ChartSeries[] {
    return [{ label: "Average", values: points.map(point => point.average), tone: "accent" }, { label: "Peak", values: points.map(point => point.peak), tone: "peak", dashed: true }];
  }

  // --- Programs ---
  const filtered = $derived.by(() => {
    const words = search.trim().toLowerCase().split(/\s+/).filter(Boolean);
    const list = apps.filter(app => words.every(word => app.name.includes(word)));
    const direction = sortAscending ? 1 : -1;
    return list.sort((first, second) => {
      if (sortKey === "file") return direction * first.file.localeCompare(second.file);
      return direction * ((first[sortKey] ?? -1) - (second[sortKey] ?? -1));
    });
  });

  function sortBy(key: SortKey): void {
    if (sortKey === key) sortAscending = !sortAscending;
    else { sortKey = key; sortAscending = key === "file"; }
  }
  const sortedOf = (key: SortKey) => sortKey === key ? (sortAscending ? "ascending" : "descending") : undefined;

  function openApp(app: AppStats | string): void {
    chosenApp = typeof app === "string" ? app : app.name;
    tab = "programs";
  }

  const appRows = $derived(replies.app ?? []);
  const appPrivate = $derived(hourSeries(hourValues(appRows, "Private RAM"), period.startHour, period.endHour));
  const appCommit = $derived(hourSeries(hourValues(appRows, "Commit"), period.startHour, period.endHour));
  const appWrites = $derived.by(() => {
    const values = hourValues(appRows, "Write I/O");
    return hours.map(hour => values.has(hour) ? values.get(hour)!.total : null);
  });
  const appWrittenTotal = $derived(sumTotals(hourValues(appRows, "Write I/O").values()));

  // --- Drives ---
  const drives = $derived(driveStats(replies.drives ?? [], replies.driveState ?? []));
  const historyByName = $derived(new Map(drives.map(drive => [drive.name, drive])));
  let volumesReply = $state.raw<DriveVolumesReply | null>(null);
  // Disks and volumes are the state now, read when the Drives tab opens. The host keeps a reply 30 seconds, so switching tabs is cheap.
  $effect(() => {
    if (tab !== "drives") return;
    let current = true;
    store.host.getDriveVolumes().catch((failure: Error): DriveVolumesReply => ({ ok: false, error: failure.message })).then(reply => { if (current) volumesReply = reply; });
    return () => { current = false; };
  });
  const cards = $derived(driveCards(drives.map(drive => drive.name), volumesReply));
  const programVolumes = $derived(otherVolumes(volumesReply));
  const diskLine = (card: DriveCard) => [card.disk ? `Disk ${formatSize(card.disk.size)}` : "", card.disk?.bus ?? "", card.model, card.serial].filter(Boolean).join(" · ");
  const stateOf = (drive: DriveStats, metric: string) => drive.state.get(metric)?.value ?? null;

  function driveProblems(drive: DriveStats): string {
    const problems: string[] = [];
    if (stateOf(drive, "SMART failed")) problems.push("SMART reports a failure");
    if (stateOf(drive, "Critical warning")) problems.push(`critical warning (code ${formatNumber(stateOf(drive, "Critical warning code"))})`);
    for (const metric of ["Media errors", "Uncorrectable errors", "Pending sectors"]) if (stateOf(drive, metric)) problems.push(`${formatNumber(stateOf(drive, metric))} ${metric.toLowerCase()}`);
    return problems.join(", ");
  }

  const sizeFormat = (value: number) => formatSize(value);
  const temperatureFormat = (value: number) => `${formatNumber(value, 1)} °C`;
  const hourLabel = (hour: number) => formatHour(hour);
  const tickLabel = (hour: number) => tickLabelOf(periodKind, hour);
</script>

<section class="metrics-panel" aria-labelledby={`${ids}-heading`}>
  <h2 id={`${ids}-heading`} class="metrics-heading">History</h2>

  <div class="ui-tab-row" role="tablist" aria-label="Metrics views">
    {#each TABS as entry (entry.value)}
      <TabSurface selected={tab === entry.value}>
        <button type="button" role="tab" id={`${ids}-tab-${entry.value}`} aria-selected={tab === entry.value} aria-controls={`${ids}-panel`} tabindex={tab === entry.value ? 0 : -1}
          onclick={() => tab = entry.value}
          onkeydown={event => {
            const step = event.key === "ArrowRight" ? 1 : event.key === "ArrowLeft" ? -1 : 0;
            if (!step) return;
            event.preventDefault();
            const next = TABS[(TABS.findIndex(item => item.value === tab) + step + TABS.length) % TABS.length]!.value;
            tab = next;
            document.getElementById(`${ids}-tab-${next}`)?.focus();
          }}>{entry.label}</button>
      </TabSurface>
    {/each}
  </div>

  <div class="ui-tab-content-header metrics-body" role="tabpanel" id={`${ids}-panel`} aria-labelledby={`${ids}-tab-${tab}`} aria-busy={loading}>
    <div class="period-bar">
      <SegmentedControl label="Period" value={periodKind} options={PERIODS} onChange={value => { periodKind = value; offset = 0; }} />
      <div class="period-step">
        <Button variant="icon" filled={false} label={`Previous ${periodKind}`} onclick={() => offset -= 1}><svg class="chevron" viewBox="0 0 16 16" aria-hidden="true"><path d="M10 3 5 8l5 5" /></svg></Button>
        <span class="period-label" aria-live="polite">{period.label}</span>
        <Button variant="icon" filled={false} label={`Next ${periodKind}`} disabled={isCurrent} onclick={() => offset += 1}><svg class="chevron" viewBox="0 0 16 16" aria-hidden="true"><path d="m6 3 5 5-5 5" /></svg></Button>
        {#if !isCurrent}<Button onclick={() => offset = 0}>Today</Button>{/if}
      </div>
      <span class="period-note">Local time. Breaks in a line are hours when Haribol did not collect.</span>
    </div>

    {#if error}<p class="metrics-error" role="alert">{error}</p>{/if}

    {#if tab === "overview"}
      <div class="chart-grid">
        <MetricsChart title="RAM in use" {hours} series={chartSeries(ramPoints)} format={formatAxisSize} tickHours={ticks} {tickLabel} {hourLabel} summary={seriesSummary(ramPoints, sizeFormat)} />
        <MetricsChart title="Page file in use" {hours} series={chartSeries(pagePoints)} format={formatAxisSize} tickHours={ticks} {tickLabel} {hourLabel} summary={seriesSummary(pagePoints, sizeFormat)} />
      </div>
      <div class="top-grid">
        <section class="top-list" aria-label="Most memory">
          <h3>Most memory <span class="hint">(private RAM, average)</span></h3>
          {#if topMemory.length}
            <ol>
              {#each topMemory as app (app.name)}
                <li><button type="button" class="app-link" title={app.name} onclick={() => openApp(app)}>{app.file}{#if hints.has(app.name)}<span class="path-hint"> {hints.get(app.name)}</span>{/if}</button><span class="value">{formatSize(app.privateAverage)}</span></li>
              {/each}
            </ol>
          {:else}<p class="empty">No programs in this period.</p>{/if}
        </section>
        <section class="top-list" aria-label="Most written">
          <h3>Most written <span class="hint" title="Write I/O counts every write of the program: to disks, to the network and to devices.">(Write I/O, all targets)</span></h3>
          {#if topWriters.length}
            <ol>
              {#each topWriters as app (app.name)}
                <li><button type="button" class="app-link" title={app.name} onclick={() => openApp(app)}>{app.file}{#if hints.has(app.name)}<span class="path-hint"> {hints.get(app.name)}</span>{/if}</button><span class="value">{formatSize(app.written)}</span></li>
              {/each}
            </ol>
          {:else}<p class="empty">No writes in this period.</p>{/if}
        </section>
      </div>
    {:else if tab === "programs"}
      {#if chosenApp}
        <div class="app-head">
          <Button onclick={() => chosenApp = ""}><svg class="chevron" viewBox="0 0 16 16" aria-hidden="true"><path d="M10 3 5 8l5 5" /></svg> All programs</Button>
          <span class="app-title" title={chosenApp}>{chosenApp}</span>
        </div>
        <div class="chart-grid">
          <MetricsChart title="Private RAM" {hours} series={chartSeries(appPrivate)} format={formatAxisSize} tickHours={ticks} {tickLabel} {hourLabel} summary={seriesSummary(appPrivate, sizeFormat)} />
          <MetricsChart title="Commit" {hours} series={chartSeries(appCommit)} format={formatAxisSize} tickHours={ticks} {tickLabel} {hourLabel} summary={seriesSummary(appCommit, sizeFormat)} />
          <MetricsChart title="Write I/O per hour (all targets)" {hours} series={[{ label: "Written", values: appWrites, tone: "accent" }]} format={formatAxisSize} tickHours={ticks} {tickLabel} {hourLabel}
            summary={`${formatSize(appWrittenTotal)} written in this period, to disks, the network and devices together.`} />
        </div>
      {:else}
        <div class="table-tools">
          <input class="ui-field program-search" type="search" placeholder="Filter programs by path" aria-label="Filter programs by path" bind:value={search} />
          <span class="table-count">{filtered.length} of {apps.length} programs{filtered.length > TABLE_LIMIT ? `, the first ${TABLE_LIMIT} shown` : ""}</span>
        </div>
        <div class="table-scroller">
          <DataTable role="table" aria-label="Programs" class="programs-table">
            <div class="ui-table-header" role="row">
              <ColumnHeader label="Program" sorted={sortedOf("file")} onSort={() => sortBy("file")} />
              <ColumnHeader label="Private avg" accessibleLabel="Private RAM average" sorted={sortedOf("privateAverage")} onSort={() => sortBy("privateAverage")} />
              <ColumnHeader label="Private peak" accessibleLabel="Private RAM peak" sorted={sortedOf("privatePeak")} onSort={() => sortBy("privatePeak")} />
              <ColumnHeader label="Commit avg" accessibleLabel="Commit average" sorted={sortedOf("commitAverage")} onSort={() => sortBy("commitAverage")} />
              <ColumnHeader label="Write I/O" accessibleLabel="Write I/O total, all targets" sorted={sortedOf("written")} onSort={() => sortBy("written")} />
            </div>
            {#each filtered.slice(0, TABLE_LIMIT) as app (app.name)}
              <TableRow>
                <span role="cell"><button type="button" class="app-link" title={app.name} onclick={() => openApp(app)}>{app.file}{#if hints.has(app.name)}<span class="path-hint"> {hints.get(app.name)}</span>{/if}</button></span>
                <span role="cell" class="number">{formatSize(app.privateAverage)}</span>
                <span role="cell" class="number">{formatSize(app.privatePeak)}</span>
                <span role="cell" class="number">{formatSize(app.commitAverage)}</span>
                <span role="cell" class="number">{formatSize(app.written)}</span>
              </TableRow>
            {/each}
          </DataTable>
        </div>
        {#if !loading && !apps.length}<p class="empty">No programs in this period.</p>{/if}
      {/if}
    {:else}
      {#if !loading && !cards.length}<p class="empty">No drive data yet. Drives are read every 5 minutes while SMART reading works.</p>{/if}
      {#if volumesReply && !volumesReply.ok}<p class="metrics-error" role="alert">{volumesReply.error || "The disks could not be read."}</p>{/if}
      <div class="drive-grid">
        {#each cards as card (card.historyName || `disk-${card.disk?.number}`)}
          {@const drive = historyByName.get(card.historyName)}
          {@const problems = drive ? driveProblems(drive) : ""}
          <article class="drive-card" class:offline={card.status !== "connected"} aria-label={`Drive ${card.volumes.map(volume => volume.name).join(" ") || card.model}`}>
            <header>
              <h3 class="drive-title">{card.volumes.length ? card.volumes.map(volume => volume.name).join("  ") : card.model}</h3>
              <span class="drive-line">{diskLine(card)}</span>
            </header>
            {#each card.volumes as volume (volume.name)}
              <div class="volume">
                <div class="volume-head">
                  {#if card.volumes.length > 1}<span class="volume-name">{volume.name}</span>{/if}
                  {#if volume.label}<span class="volume-label">{volume.label}</span>{/if}
                  <span class="volume-numbers">{formatSize(volume.free)} free of {formatSize(volume.size)}</span>
                </div>
                <div class="volume-bar" role="meter" aria-label={`${volume.name} used`} aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(volume.usedShare * 100)} aria-valuetext={`${formatSize(volume.used)} used of ${formatSize(volume.size)}`}>
                  <span class:full={volume.usedShare >= 0.9} style:width={`${(volume.usedShare * 100).toFixed(1)}%`}></span>
                </div>
                <span class="volume-detail">{formatSize(volume.used)} used · {volume.fileSystem}{volume.otherDisks.length ? ` · also on disk ${volume.otherDisks.join(", ")}` : ""}</span>
              </div>
            {/each}
            {#if card.hidden.length}<span class="volume-detail">{card.hidden.length} {card.hidden.length === 1 ? "partition" : "partitions"} without a letter, {formatSize(card.hidden.reduce((sum, volume) => sum + volume.size, 0))}</span>{/if}
            {#if card.status === "connected" && !card.volumes.length && !card.hidden.length}<span class="volume-detail">No volumes that Windows can read.</span>{/if}
            {#if statusText(card)}<p class="drive-status">{statusText(card)}</p>{/if}
            {#if drive}
            {@const temperature = hourSeries(drive.temperature, period.startHour, period.endHour)}
            <span class={["drive-health", problems ? "bad" : "good"]}>{problems ? `Problem: ${problems}` : "No SMART errors or warnings"}</span>
            <dl>
              <div><dt>Wear</dt><dd>{stateOf(drive, "Endurance used") === null ? "-" : `${formatNumber(stateOf(drive, "Endurance used"))} % used`}</dd></div>
              <div><dt>Spare</dt><dd>{stateOf(drive, "Spare available") === null ? "-" : `${formatNumber(stateOf(drive, "Spare available"))} % left`}</dd></div>
              <div><dt>Temperature</dt><dd>{stateOf(drive, "Temperature") === null ? "-" : `${formatNumber(stateOf(drive, "Temperature"))} °C`}</dd></div>
              <div><dt>Written per day</dt><dd>{formatSize(writtenPerDay(drive.writtenHours))}</dd></div>
              <div><dt>Written in period</dt><dd>{formatSize(drive.written)}</dd></div>
              <div><dt>Written in total</dt><dd>{formatSize(stateOf(drive, "Lifetime host writes"))}</dd></div>
            </dl>
            <MetricsChart title="Temperature" {hours} series={chartSeries(temperature)} format={temperatureFormat} tickHours={ticks} {tickLabel} {hourLabel} summary={seriesSummary(temperature, temperatureFormat)} height={120} />
            {:else}
            <p class="drive-status">No SMART history for this disk yet.</p>
            {/if}
          </article>
        {/each}
      </div>
      {#if programVolumes.length}
        <div class="program-volumes">
          <h3>Drives of programs</h3>
          <p class="hint">These letters belong to programs (for example a cloud drive), not to a disk.</p>
          {#each programVolumes as volume (volume.name)}<p class="volume-detail"><span class="volume-name small">{volume.name}</span> {volume.label} · {formatSize(volume.free)} free of {formatSize(volume.size)}</p>{/each}
        </div>
      {/if}
    {/if}
  </div>
</section>

<style>
  .metrics-panel { display: grid; gap: 0; margin-top: 16px; min-width: 0; }
  .metrics-heading { margin: 0 0 6px; font-size: 14px; }
  .metrics-body { display: grid; gap: 12px; min-width: 0; padding: 10px 12px 12px; }
  .period-bar { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 12px; }
  .period-step { display: inline-flex; align-items: center; gap: 4px; }
  .chevron { width: 14px; height: 14px; fill: none; stroke: currentColor; stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
  .period-label { min-width: 150px; text-align: center; font-weight: var(--ui-weight-strong); font-variant-numeric: tabular-nums; }
  .period-note, .hint, .table-count, .empty { color: var(--karatala-color-muted); font-size: var(--ui-font-small); font-weight: normal; }
  .metrics-error { margin: 0; color: var(--theme-status-delete); }
  .chart-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 340px), 1fr)); gap: 16px; }
  .top-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 260px), 1fr)); gap: 16px; }
  .top-list h3, .drive-card h3 { margin: 0 0 4px; font-size: var(--ui-font-normal); }
  .top-list ol { display: grid; gap: 2px; margin: 0; padding: 0; list-style: none; }
  .top-list li { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; min-width: 0; padding: 2px 6px; border-radius: 4px; }
  .top-list li:nth-child(odd) { background: color-mix(in srgb, var(--karatala-color-text) 5%, transparent); }
  .value, .number { font-variant-numeric: tabular-nums; white-space: nowrap; }
  .number { justify-content: flex-end; }
  .app-link { min-width: 0; overflow: hidden; padding: 0; border: none; color: var(--karatala-color-accent); background: none; text-align: start; text-overflow: ellipsis; white-space: nowrap; cursor: pointer; font: inherit; }
  .app-link:hover:where(:global([data-ui-hover="true"] *)) { text-decoration: underline; }
  .path-hint { margin-left: 6px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .app-link:focus-visible { outline: 2px solid var(--karatala-color-accent); outline-offset: 1px; }
  .app-head { display: flex; align-items: center; gap: 10px; min-width: 0; }
  .app-title { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; direction: rtl; text-align: left; }
  .table-tools { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 12px; }
  .program-search { width: min(100%, 320px); height: 26px; }
  .table-scroller { max-height: 420px; overflow: auto; border: 1px solid var(--karatala-color-table-grid); border-radius: 4px; }
  .table-scroller :global(.programs-table) { --table-columns: minmax(160px, 1fr) repeat(4, minmax(84px, auto)); --table-min-width: 520px; }
  .table-scroller :global(.ui-table-row) { min-height: 24px; }
  .drive-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 380px), 1fr)); gap: 16px; }
  .drive-card { display: grid; gap: 8px; min-width: 0; padding: 10px; border: 1px solid var(--karatala-color-edge); border-radius: 6px; }
  .drive-card.offline { border-style: dashed; }
  .drive-card header { display: grid; gap: 2px; }
  .drive-title { font-size: 18px !important; font-weight: var(--ui-weight-strong); white-space: pre; }
  .drive-line, .volume-detail, .drive-status { margin: 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); overflow-wrap: anywhere; }
  .volume { display: grid; gap: 3px; }
  .volume-head { display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px 8px; }
  .volume-name { font-size: 15px; font-weight: var(--ui-weight-strong); }
  .volume-name.small { font-size: inherit; }
  .volume-label { min-width: 0; overflow: hidden; font-weight: var(--ui-weight-strong); text-overflow: ellipsis; white-space: nowrap; }
  .volume-numbers { margin-left: auto; font-variant-numeric: tabular-nums; white-space: nowrap; }
  .volume-bar { height: 8px; overflow: hidden; border-radius: 4px; background: color-mix(in srgb, var(--karatala-color-text) 12%, transparent); }
  /* Used space in the text color, as a calm gray; a volume that is 90 % full turns red. */
  .volume-bar span { display: block; height: 100%; border-radius: 4px; background: color-mix(in srgb, var(--karatala-color-text) 60%, transparent); }
  .volume-bar span.full { background: var(--theme-status-delete); }
  .program-volumes { display: grid; gap: 4px; }
  .program-volumes h3 { margin: 0; font-size: var(--ui-font-normal); }  .drive-health { flex-basis: 100%; font-size: var(--ui-font-small); }
  .drive-health.good { color: var(--karatala-color-muted); }
  .drive-health.bad { color: var(--theme-status-delete); font-weight: var(--ui-weight-strong); }
  dl { display: grid; grid-template-columns: repeat(auto-fit, minmax(130px, 1fr)); gap: 6px 12px; margin: 0; }
  dt { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  dd { margin: 0; font-variant-numeric: tabular-nums; }
</style>
