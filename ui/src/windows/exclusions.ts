// Window patterns ("exe:reaper.exe") and the windows where a hotkey is off. The rules of includes/WindowPatterns.ahk and includes/HotkeyExclusions.ahk for the page.
import { readAction, valueOf, type ActionLookup, type WindowChoice } from "../actions/actionForm";
import { automaticWindow } from "../hotkeys/automaticWindow";
import type { HotkeyEntry, WindowExclusions } from "../settings/types";

export type PatternKind = "exe" | "class" | "path" | "title";
export type ExclusionCheck = WindowExclusions["check"];

/** The conditions under "More conditions". Programs have their own field. */
export const MORE_KINDS: { value: Exclude<PatternKind, "exe">; label: string; placeholder: string }[] = [
  { value: "title", label: "Title contains", placeholder: "Part of the title" },
  { value: "class", label: "Class is", placeholder: "Window class" },
  { value: "path", label: "Path contains", placeholder: "Part of the program path" },
];

export const CHECKS: { value: ExclusionCheck; label: string }[] = [
  { value: "auto", label: "Auto" }, { value: "cursor", label: "Under the cursor" }, { value: "active", label: "Active" }, { value: "either", label: "Either" },
];

export const noExclusions = (): WindowExclusions => ({ check: "auto", lists: [], windows: [] });
export const hasExclusions = (value: WindowExclusions | null | undefined): value is WindowExclusions => !!value && (value.lists.length > 0 || value.windows.length > 0);

/** The same windows are off. The check alone changes nothing while no window is chosen. */
export function sameExclusions(first: WindowExclusions | undefined, second: WindowExclusions | undefined): boolean {
  const textOf = (value: WindowExclusions | undefined) => hasExclusions(value) ? JSON.stringify([value.check, value.lists, value.windows]) : "";
  return textOf(first) === textOf(second);
}

export function readPattern(pattern: string): { kind: PatternKind; text: string } {
  const match = /^(exe|class|path|title):([\s\S]*)$/i.exec(pattern.trim());
  return match ? { kind: match[1]!.toLowerCase() as PatternKind, text: match[2]!.trim() } : { kind: "class", text: pattern.trim() };
}

/** A pattern in words: "REAPER.exe", 'title "Notes"'. */
export function patternWords(pattern: string): string {
  const { kind, text } = readPattern(pattern);
  return kind === "exe" ? text : kind === "class" ? `class ${text}` : `${kind} "${text}"`;
}

/** Makes a pattern from typed text. A program can come as a full path or without ".exe". A shared list has commas between its patterns, so there a comma is refused. */
export function makePattern(kind: PatternKind, typed: string, inList = false): { pattern: string; error: string } {
  let text = typed.trim().replace(/^"(.*)"$/, "$1").trim();
  if (kind === "exe") {
    text = text.split(/[\\/]/).pop()!.trim();
    if (text && !/\.[a-z0-9]{2,4}$/i.test(text)) text += ".exe";
    if (/[<>:"|?*]/.test(text)) return { pattern: "", error: "A program name cannot have these characters: < > : \" | ? *" };
  }
  if (!text) return { pattern: "", error: kind === "exe" ? "Type a program name, for example notepad.exe." : "Type a text first." };
  if (inList && text.includes(",")) return { pattern: "", error: "A window list cannot have a comma in its text. Use a part without the comma." };
  return { pattern: `${kind}:${text}`, error: "" };
}

const sameText = (first: string, second: string) => first.toLowerCase() === second.toLowerCase();
/** Adds a text once. Upper and lower case are the same, as for the app. */
export const addText = (items: string[], item: string): string[] => items.some(known => sameText(known, item)) ? items : [...items, item];
export const removeText = (items: string[], item: string): string[] => items.filter(known => known !== item);

/** Words for the closed row: "Off in: REAPER.exe, list Games". */
export function exclusionWords(value: WindowExclusions | undefined): string {
  return hasExclusions(value) ? `Off in: ${[...value.windows.map(patternWords), ...value.lists.map(name => `list ${name}`)].join(", ")}` : "";
}

/** The window that Auto means: the window of the action, else the one that fits the keys. */
export function autoCheck(hotkey: string, actionText: string, lookup: ActionLookup): WindowChoice {
  const read = readAction(actionText, lookup);
  if (read?.action.target === "cursor") return "cursor";
  const param = read?.params.find(item => item.type === "window");
  if (read && param) {
    const value = valueOf(read, param) || "active";
    if (value === "cursor" || value === "active") return value;
  }
  return automaticWindow(hotkey);
}

/** A note for "A & B": Windows keeps the first key for every combination that starts with it. */
export function prefixKeyNote(hotkey: string): string {
  return /\S\s*&\s*\S/.test(hotkey) ? "In these windows the second key works as usual. The first key can stay taken by other combinations that start with it." : "";
}

/** The exclusions of a host entry. A wrong shape means nothing is excluded. */
export function readExclusions(value: HotkeyEntry["exclusions"]): WindowExclusions | undefined {
  if (!value || typeof value !== "object") return undefined;
  const texts = (items: unknown) => Array.isArray(items) ? items.map(item => `${item ?? ""}`).filter(Boolean) : [];
  const read: WindowExclusions = { check: CHECKS.some(item => item.value === value.check) ? value.check : "auto", lists: texts(value.lists), windows: texts(value.windows) };
  return hasExclusions(read) ? read : undefined;
}
