// Log entry normalization, filters and copy text for the Logs page. The rules follow includes/ui/classes/LogsController.js.
import type { SettingRef } from "../settings/store.svelte";
import type { LogEntry } from "../settings/types";

/** One log line. key is unique in a list made by normalizeLogs and is the row key. */
export interface LogLine { id: number; key: string; time: string; level: number; text: string; source?: string; settingRef?: Record<string, unknown> }

export const LEVEL_LABELS = ["ERROR", "WARNING", "NOTICE", "INFO", "DEBUG", "TRACE"] as const;
export const LEVEL_NAMES = ["Error", "Warning", "Notice", "Info", "Debug", "Trace"] as const;
/** Error to Debug are shown at first; Trace is hidden until chosen. */
export const DEFAULT_MAX_LEVEL = 4;
/** The source filter value that shows all sources. */
export const ALL_SOURCES = "*";

/** Level filter choices. Each choice also shows the more important levels: "Warnings" shows errors and warnings. */
export const LEVEL_FILTERS = [
  { value: "0", label: "Errors" },
  { value: "1", label: "Warnings" },
  { value: "3", label: "Info" },
  { value: "4", label: "Debug" },
  { value: "5", label: "Trace" },
] as const;
export type LevelFilterValue = (typeof LEVEL_FILTERS)[number]["value"];

export function normalizeLog(entry: LogEntry | unknown): LogLine {
  if (!entry || typeof entry !== "object") return { id: -1, key: "-1", time: "", level: 4, text: `${entry}` };
  const value = entry as LogEntry;
  const id = Number(value.id ?? -1);
  const line: LogLine = { id, key: `${id}`, time: `${value.time ?? ""}`, level: Number(value.level ?? 4), text: `${value.text ?? ""}` };
  if (value.settingRef && typeof value.settingRef === "object") line.settingRef = value.settingRef;
  if (value.source != null && `${value.source}` !== "") line.source = `${value.source}`;
  return line;
}

/** Normalizes a list. A missing or repeated id gets a key from its position, so row keys stay unique. */
export function normalizeLogs(entries: readonly unknown[]): LogLine[] {
  const seen = new Set<string>();
  return entries.map((entry, idx) => {
    const line = normalizeLog(entry);
    if (line.id < 0 || seen.has(line.key)) line.key = `at-${idx}`;
    seen.add(line.key);
    return line;
  });
}

export const levelLabel = (level: number) => LEVEL_LABELS[level] ?? "DEBUG";
export const levelName = (level: number) => LEVEL_NAMES[level] ?? "Debug";

/** The levels from Error to maxLevel. */
export function levelsUpTo(maxLevel: number): Set<number> {
  const levels = new Set<number>();
  for (let level = 0; level <= maxLevel; level += 1) levels.add(level);
  return levels;
}

/** Maps a level list from the host (for example [0, 1]) to the nearest filter choice that shows all of them. */
export function levelFilterFor(levels: readonly unknown[]): LevelFilterValue {
  const numbers = levels.map(Number).filter(level => Number.isInteger(level) && level >= 0);
  const highest = numbers.length ? Math.max(...numbers) : DEFAULT_MAX_LEVEL;
  return LEVEL_FILTERS.find(choice => Number(choice.value) >= highest)?.value ?? "5";
}

/** Sources of the lines, each once, in name order. */
export function logSources(lines: readonly LogLine[]): string[] {
  return [...new Set(lines.map(line => line.source).filter((source): source is string => Boolean(source)))].sort((first, second) => first.localeCompare(second, undefined, { sensitivity: "base" }));
}

/** Lines with a chosen level and source whose text or source contains the query (case is ignored). */
export function filterLogs(lines: readonly LogLine[], levels: ReadonlySet<number>, query: string, source = ALL_SOURCES): LogLine[] {
  const needle = `${query ?? ""}`.trim().toLowerCase();
  return lines.filter(line => levels.has(line.level) && (source === ALL_SOURCES || line.source === source) && (!needle || line.text.toLowerCase().includes(needle) || Boolean(line.source?.toLowerCase().includes(needle))));
}

/** The time without the date, for the narrow time column. "2026-12-20 14:03:09" becomes "14:03:09". */
export function shortTime(time: string): string {
  return `${time ?? ""}`.replace(/^\d{4}-\d{2}-\d{2}[ T]/, "");
}

/** One line as plain text, for the clipboard: "2026-12-20 14:03:09 ERROR [core] Text". */
export function formatLogLine(line: LogLine): string {
  return [line.time, levelLabel(line.level), line.source ? `[${line.source}]` : "", line.text].filter(Boolean).join(" ");
}

export function formatLogLines(lines: readonly LogLine[]): string {
  return lines.map(formatLogLine).join("\n");
}

/** The setting that a log line points to, or null when the line has no page. */
export function settingTarget(ref: Record<string, unknown> | undefined): SettingRef | null {
  const page = `${ref?.page ?? ""}`.trim();
  return page ? { ...(ref as Partial<SettingRef>), page } : null;
}

/** True when the scroll position is at the end, with a small tolerance for zoom rounding. */
export function isAtEnd(scrollTop: number, clientHeight: number, scrollHeight: number, tolerance = 8): boolean {
  return scrollHeight - scrollTop - clientHeight <= tolerance;
}

/** The number of lines with an id above afterId. Lines without an id are not counted. */
export function countNewer(lines: readonly LogLine[], afterId: number): number {
  let count = 0;
  for (const line of lines) if (line.id > afterId) count += 1;
  return count;
}

/** The highest id in the lines, or -1. */
export function lastId(lines: readonly LogLine[]): number {
  let highest = -1;
  for (const line of lines) if (line.id > highest) highest = line.id;
  return highest;
}
