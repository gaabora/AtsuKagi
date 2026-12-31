// The pure rules of the Programs table: the filter, the rows on the screen, the range of a drag, and the words of a row.
import type { Decision, ProgramFolder, ProgramRow } from "./host";

export type ShownFilter = "all" | "shown" | "hidden";

/** The height of one row in CSS pixels. All rows are equal, so a place in the list is a simple division. */
export const ROW_HEIGHT = 38;
const START_MENU = "shell:appsfolder\\";

/** The folder of the file that starts, or "start menu" for an app without a known file. */
export function folderOf(row: ProgramRow): string {
  if (row.file.toLowerCase().startsWith(START_MENU)) return "start menu";
  const end = row.file.lastIndexOf("\\");
  return end > 0 ? row.file.slice(0, end) : row.file;
}

/** The places of the rows that fit all words of the search and the filter. */
export function visibleRows(rows: ProgramRow[], decisions: Decision[], query: string, filter: ShownFilter, shortNames: Record<string, string> = {}): number[] {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  const places: number[] = [];
  rows.forEach((row, idx) => {
    if (filter !== "all" && !!decisions[idx]?.[0] !== (filter === "shown")) return;
    const text = words.length ? `${row.name}\n${row.description}\n${row.file}\n${shortNames[row.path] ?? ""}`.toLowerCase() : "";
    if (words.every(word => text.includes(word))) places.push(idx);
  });
  return places;
}

export function whyText([, kind, place]: Decision, rules: string[], folders: ProgramFolder[]): string {
  if (kind === "mark") return "your mark";
  if (kind === "rule") return rules[place] ?? "";
  if (kind === "folder") return `folder: ${folders[place]?.show ? "show all" : "hide all"}`;
  return "start menu";
}

/** The rows to draw: the ones on the screen and some more on both sides, so a fast scroll shows no gap. */
export function drawnRange(scrollTop: number, height: number, count: number, extra = 8): { first: number; last: number } {
  const first = Math.max(0, Math.min(count, Math.floor(scrollTop / ROW_HEIGHT) - extra));
  return { first, last: Math.min(count, Math.ceil((scrollTop + height) / ROW_HEIGHT) + extra) };
}

/** The row under a point, from the top of the list. A point outside the list gives the nearest row. */
export const rowAt = (top: number, count: number): number => Math.max(0, Math.min(count - 1, Math.floor(top / ROW_HEIGHT)));

export const range = (first: number, second: number): { first: number; last: number } => ({ first: Math.min(first, second), last: Math.max(first, second) });

/** "exe, lnk" as a list. The host has the final check. */
export const typesOf = (text: string): string[] => text.split(/[\s,;]+/).map(kind => kind.replace(/^\*?\./, "").toLowerCase()).filter(Boolean);

/** The rules that one click prepares. */
export const READY_RULES = [
  { label: "no icon", rule: "hide icon:none", title: "Hide programs without an icon" },
  { label: "uninstallers", rule: "hide name~:unins|удален|деинстал", title: "Hide programs that remove other programs" },
  { label: "help, readme", rule: "hide name~:\\bhelp|read ?me|справка", title: "Hide help and readme files" },
];

/** A rule as its first word and the rest. */
export function splitRule(text: string): { shows: boolean; pattern: string } {
  const [, verb = "", pattern = ""] = /^\s*(\S*)\s*(.*)$/.exec(text) ?? [];
  return { shows: verb.toLowerCase() === "show", pattern };
}
export const joinRule = (shows: boolean, pattern: string): string => `${shows ? "show" : "hide"} ${pattern.trim()}`;
