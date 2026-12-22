// Metrics history for the Metrics Logger page. The data comes from metrics-history.sqlite3 (plugins/MetricsLogger/WindowsMetricsHistory.ahk):
// one row per UTC hour, source (System, App, Drive), name, and metric, with the sample count, the sum of the samples, the peak and the last value.
// The host reads it with the queries below (plugins/MetricsLogger.ahk GetHistoryJson, and scripts/dev.ts for the browser preview). Keep the SQL the same in all three.

export type MetricsKind = "system" | "apps" | "app" | "drives" | "driveState";
export interface MetricsRequest { kind: MetricsKind; startHour: number; endHour: number; name?: string }
export interface MetricsReply { ok: boolean; error?: string; rows?: unknown[][] }

/** The longest period one request may read: 32 days. A month view needs at most 31. */
export const MAX_HOURS = 32 * 24;
/** The most rows one request returns. A month of two drives is about 1500 rows. */
export const MAX_ROWS = 20000;

/** One query per kind. ?1 and ?2 are the start (included) and end (excluded) hour, ?3 is the app name. Values are bound, never pasted into the text. */
export const METRICS_SQL: Record<MetricsKind, string> = {
  system: "SELECT hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'System' AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000",
  apps: "SELECT name, metric, sum(samples), sum(total), max(peak), count(*) FROM metrics_hourly WHERE source = 'App' AND hour >= ?1 AND hour < ?2 GROUP BY name, metric LIMIT 20000",
  app: "SELECT hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'App' AND name = ?3 AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000",
  drives: "SELECT name, hour, metric, samples, total, peak, latest FROM metrics_hourly WHERE source = 'Drive' AND metric IN ('Temperature', 'Host writes') AND hour >= ?1 AND hour < ?2 ORDER BY hour LIMIT 20000",
  // The last known value of each drive metric up to the end of the period, so a drive shows its state even when the period has no SMART reads.
  driveState: "SELECT name, metric, latest, hour FROM (SELECT name, metric, latest, hour, row_number() OVER (PARTITION BY name, metric ORDER BY hour DESC) AS recent FROM metrics_hourly WHERE source = 'Drive' AND hour < ?2) WHERE recent = 1 LIMIT 20000",
};

/** A request error in simple words, or "" when the request is valid. The host checks the same rules. */
export function requestError(request: MetricsRequest): string {
  if (!Object.hasOwn(METRICS_SQL, request?.kind)) return "Unknown metrics request.";
  const { startHour, endHour } = request;
  if (!Number.isInteger(startHour) || !Number.isInteger(endHour) || startHour < 0 || endHour <= startHour) return "The period is not valid.";
  if (endHour - startHour > MAX_HOURS) return "The period is longer than 32 days.";
  if (request.kind === "app" && !`${request.name ?? ""}`.trim()) return "No app is chosen.";
  return "";
}

// --- Periods in local time ---

export type PeriodKind = "day" | "week" | "month";
export interface Period { kind: PeriodKind; start: Date; end: Date; startHour: number; endHour: number; label: string }

/** The UTC hour key of a moment, as the plugin stores it: whole hours since 1970-01-01 00:00 UTC. */
export const hourKey = (date: Date) => Math.floor(date.getTime() / 3_600_000);
/** The moment where an hour key starts. */
export const hourStart = (hour: number) => new Date(hour * 3_600_000);

/** The local day, week (Monday first) or calendar month that holds the date, moved by offset periods. */
export function periodOf(kind: PeriodKind, date: Date, offset = 0, locale?: string): Period {
  const start = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  let end: Date;
  if (kind === "day") {
    start.setDate(start.getDate() + offset);
    end = new Date(start.getFullYear(), start.getMonth(), start.getDate() + 1);
  } else if (kind === "week") {
    start.setDate(start.getDate() - ((start.getDay() + 6) % 7) + offset * 7);
    end = new Date(start.getFullYear(), start.getMonth(), start.getDate() + 7);
  } else {
    start.setDate(1);
    start.setMonth(start.getMonth() + offset);
    end = new Date(start.getFullYear(), start.getMonth() + 1, 1);
  }
  const day = new Intl.DateTimeFormat(locale, { day: "numeric", month: "short", year: "numeric" });
  const label = kind === "day" ? new Intl.DateTimeFormat(locale, { weekday: "short", day: "numeric", month: "short", year: "numeric" }).format(start)
    : kind === "week" ? `${day.format(start)} - ${day.format(new Date(end.getTime() - 86_400_000))}`
    : new Intl.DateTimeFormat(locale, { month: "long", year: "numeric" }).format(start);
  // A local hour that starts at a half hour (some time zones) belongs to the UTC hour it starts in.
  return { kind, start, end, startHour: hourKey(start), endHour: Math.ceil(end.getTime() / 3_600_000), label };
}

// --- Rows ---

export interface HourValue { hour: number; samples: number; total: number; peak: number; latest: number }
export interface SeriesPoint { hour: number; average: number | null; peak: number | null; samples: number; total: number }

const numberOf = (value: unknown) => Number.isFinite(Number(value)) ? Number(value) : 0;

/** Hour rows of one metric ([hour, metric, samples, total, peak, latest]) by hour. */
export function hourValues(rows: unknown[][], metric: string): Map<number, HourValue> {
  const values = new Map<number, HourValue>();
  for (const row of rows) {
    if (row[1] !== metric) continue;
    values.set(numberOf(row[0]), { hour: numberOf(row[0]), samples: numberOf(row[2]), total: numberOf(row[3]), peak: numberOf(row[4]), latest: numberOf(row[5]) });
  }
  return values;
}

/**
 * One point per hour of the period. The average is total / samples, the peak the largest sample. An hour without data
 * (Haribol did not run, or collection was off) is null, so the chart shows a gap there and never a zero.
 */
export function hourSeries(values: Map<number, HourValue>, startHour: number, endHour: number): SeriesPoint[] {
  const points: SeriesPoint[] = [];
  for (let hour = startHour; hour < endHour; hour += 1) {
    const value = values.get(hour);
    points.push(value && value.samples > 0 ? { hour, average: value.total / value.samples, peak: value.peak, samples: value.samples, total: value.total } : { hour, average: null, peak: null, samples: 0, total: 0 });
  }
  return points;
}

/** The average of a period as the report window counts it: all sample values added up, divided by the number of samples. null without samples. */
export function periodAverage(points: SeriesPoint[]): number | null {
  const samples = points.reduce((sum, point) => sum + point.samples, 0);
  return samples ? points.reduce((sum, point) => sum + point.total, 0) / samples : null;
}

/** Counter changes (Write I/O, Host writes) add up: the sum of the hour totals. Their average per sample means nothing. */
export const sumTotals = (values: Iterable<HourValue>) => [...values].reduce((sum, value) => sum + value.total, 0);

export interface AppStats { name: string; file: string; privateAverage: number | null; privatePeak: number | null; commitAverage: number | null; commitPeak: number | null; written: number; hours: number }

/** Programs of the period from rows [name, metric, samples, total, peak, hours]. The name is the full path of the program file in lower case. */
export function appStats(rows: unknown[][]): AppStats[] {
  const apps = new Map<string, AppStats>();
  for (const row of rows) {
    const name = `${row[0] ?? ""}`;
    if (!name) continue;
    const app = apps.get(name) ?? { name, file: fileOf(name), privateAverage: null, privatePeak: null, commitAverage: null, commitPeak: null, written: 0, hours: 0 };
    const samples = numberOf(row[2]);
    const total = numberOf(row[3]);
    const peak = numberOf(row[4]);
    app.hours = Math.max(app.hours, numberOf(row[5]));
    if (row[1] === "Private RAM" && samples) { app.privateAverage = total / samples; app.privatePeak = peak; }
    else if (row[1] === "Commit" && samples) { app.commitAverage = total / samples; app.commitPeak = peak; }
    else if (row[1] === "Write I/O") app.written = total;
    apps.set(name, app);
  }
  return [...apps.values()];
}

/**
 * A short hint for programs that share a file name: the first folder where their paths differ. Two claude.exe in different version
 * folders get the two version folders. Programs with a file name of their own get no hint.
 */
export function pathHints(names: string[]): Map<string, string> {
  const hints = new Map<string, string>();
  const groups = new Map<string, string[]>();
  for (const name of names) groups.set(fileOf(name), [...(groups.get(fileOf(name)) ?? []), name]);
  for (const group of groups.values()) {
    if (group.length < 2) continue;
    const parts = group.map(name => name.split(/[\\/]/));
    let idx = 0;
    while (parts.every(segments => idx < segments.length - 1 && segments[idx] === parts[0]![idx])) idx += 1;
    group.forEach((name, groupIdx) => hints.set(name, parts[groupIdx]!.slice(idx, -1).join("\\") || name));
  }
  return hints;
}

/** The file name of a path: "c:\\program files\\app\\app.exe" gives "app.exe". */
export const fileOf = (path: string) => `${path ?? ""}`.split(/[\\/]/).filter(Boolean).at(-1) ?? `${path ?? ""}`;

export interface DriveStats {
  name: string;
  temperature: Map<number, HourValue>;
  written: number;
  writtenHours: Map<number, HourValue>;
  state: Map<string, { value: number; hour: number }>;
}

/** Drives from the hour rows [name, hour, metric, samples, total, peak, latest] and the state rows [name, metric, latest, hour]. */
export function driveStats(hourRows: unknown[][], stateRows: unknown[][]): DriveStats[] {
  const drives = new Map<string, DriveStats>();
  const drive = (name: string) => drives.get(name) ?? drives.set(name, { name, temperature: new Map(), written: 0, writtenHours: new Map(), state: new Map() }).get(name)!;
  for (const row of hourRows) {
    const entry = drive(`${row[0] ?? ""}`);
    const value: HourValue = { hour: numberOf(row[1]), samples: numberOf(row[3]), total: numberOf(row[4]), peak: numberOf(row[5]), latest: numberOf(row[6]) };
    if (row[2] === "Temperature") entry.temperature.set(value.hour, value);
    else if (row[2] === "Host writes") { entry.writtenHours.set(value.hour, value); entry.written += value.total; }
  }
  for (const row of stateRows) drive(`${row[0] ?? ""}`).state.set(`${row[1] ?? ""}`, { value: numberOf(row[2]), hour: numberOf(row[3]) });
  return [...drives.values()].filter(entry => entry.name).sort((first, second) => first.name.localeCompare(second.name));
}

/** Bytes written per day over the hours that have data. null when the period has no data. */
export function writtenPerDay(hours: Map<number, HourValue>): number | null {
  if (!hours.size) return null;
  const total = sumTotals(hours.values());
  return total / hours.size * 24;
}

/** "RPFTJ256PDD2MWX [SS0R27339Z1CD95Z27N7]" gives the model and the serial number. */
export function driveName(name: string): { model: string; serial: string } {
  const match = /^(.*?)\s*\[([^\]]*)\]$/.exec(`${name ?? ""}`);
  return match ? { model: match[1]!, serial: match[2]! } : { model: `${name ?? ""}`, serial: "" };
}
