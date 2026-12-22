// Number and time text for the metrics page. Sizes use 1000-based units, like the Metrics report window (GB = 10^9 bytes).
import { hourStart, periodAverage, type PeriodKind, type SeriesPoint } from "./history";

const SIZE_UNITS = ["B", "KB", "MB", "GB", "TB", "PB"] as const;

/** 1000-based size, for example 1_530_000_000 gives "1.53 GB". */
export function formatSize(bytes: number | null | undefined, locale?: string): string {
  if (bytes === null || bytes === undefined || !Number.isFinite(bytes)) return "-";
  let value = Math.max(0, bytes);
  let idx = 0;
  while (value >= 1000 && idx < SIZE_UNITS.length - 1) { value /= 1000; idx += 1; }
  const digits = idx === 0 ? 0 : value < 10 ? 2 : value < 100 ? 1 : 0;
  return `${new Intl.NumberFormat(locale, { maximumFractionDigits: digits }).format(value)} ${SIZE_UNITS[idx]}`;
}

/** A short size for the chart axis: "20 GB", "500 MB". */
export function formatAxisSize(bytes: number, locale?: string): string {
  if (!(bytes > 0)) return "0";
  let value = bytes;
  let idx = 0;
  while (value >= 1000 && idx < SIZE_UNITS.length - 1) { value /= 1000; idx += 1; }
  return `${new Intl.NumberFormat(locale, { maximumFractionDigits: value < 10 ? 1 : 0 }).format(value)} ${SIZE_UNITS[idx]}`;
}

export const formatNumber = (value: number | null | undefined, digits = 0, locale?: string) => value === null || value === undefined || !Number.isFinite(value) ? "-" : new Intl.NumberFormat(locale, { maximumFractionDigits: digits }).format(value);

/** The local time of an hour, for tooltips: "Tue 22 Dec, 14:00". */
export const formatHour = (hour: number, locale?: string) => new Intl.DateTimeFormat(locale, { weekday: "short", day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }).format(hourStart(hour));

/** Hours of the period that get a time axis label: every 3 hours in a day, every local midnight in a week, every 5th day in a month. */
export function tickHoursOf(kind: PeriodKind, hours: number[]): number[] {
  return hours.filter(hour => {
    const time = hourStart(hour);
    if (time.getMinutes() !== 0) return false;
    if (kind === "day") return time.getHours() % 3 === 0;
    if (time.getHours() !== 0) return false;
    return kind === "week" || (time.getDate() - 1) % 5 === 0;
  });
}

export function tickLabelOf(kind: PeriodKind, hour: number, locale?: string): string {
  const time = hourStart(hour);
  if (kind === "day") return new Intl.DateTimeFormat(locale, { hour: "2-digit", minute: "2-digit" }).format(time);
  if (kind === "week") return new Intl.DateTimeFormat(locale, { weekday: "short", day: "numeric" }).format(time);
  return new Intl.DateTimeFormat(locale, { day: "numeric", month: "short" }).format(time);
}

/** The text that a screen reader gets for a chart: the average, the highest peak with its time, and how many hours have data. */
export function seriesSummary(points: SeriesPoint[], format: (value: number) => string, locale?: string): string {
  const known = points.filter(point => point.average !== null);
  if (!known.length) return "No data for this period.";
  const average = periodAverage(points)!;
  const top = known.reduce((best, point) => (point.peak ?? -Infinity) > (best.peak ?? -Infinity) ? point : best, known[0]!);
  return `Average ${format(average)}, highest ${format(top.peak ?? top.average!)} on ${formatHour(top.hour, locale)}. ${known.length} of ${points.length} hours have data.`;
}
