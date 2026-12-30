// Local settings search. Port of includes/ui/classes/SettingsSearchController.js ranking without DOM access.
// Words and word starts match in any order; readable or raw AHK hotkeys are accepted. Exact key combinations rank first.
import { actionNameOf } from "../settings/actionText";
import { humanizeHotkey } from "../settings/hotkeys";
import type { HotkeyEntry, SettingsSection, SettingsState } from "../settings/types";
import { rowWords, type WindowColorRow } from "../windowColors/colors";

export interface SearchEntry {
  page: string;
  title: string;
  description: string;
  path: string;
  keys: string[];
  key?: string;
  action?: string;
  hotkey?: string;
}

export interface SearchResult extends SearchEntry { score: number }

export const MAX_RESULTS = 20;

export function normalizeSearchText(value: string): string {
  return `${value ?? ""}`
    .replace(/([a-z])([A-Z])/g, "$1 $2")
    .toLocaleLowerCase()
    .replace(/\bcontrol\b/g, "ctrl")
    .replace(/\bwindows\b/g, "win")
    .replace(/\bescape\b/g, "esc")
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .trim();
}

/** Search entries for General, enabled plugin pages, their actions, hotkeys without a page target, the window lists of Exclusions and the programs of Window colors (once read). */
export function searchEntries(state: SettingsState | null, hotkeys: HotkeyEntry[], windowColors: WindowColorRow[] = []): SearchEntry[] {
  const entries: SearchEntry[] = [];
  const used = new Set<string>();
  const addFields = (page: string, title: string, sections: SettingsSection[] | undefined) => {
    for (const section of sections ?? []) {
      for (const field of section.fields ?? []) {
        const keys = field.control === "hotkey" && field.value ? [`${field.value}`] : [];
        keys.forEach(hotkey => used.add(hotkey));
        entries.push({ page, key: field.key, title: `${field.label || field.key}`, description: `${field.description || ""}`, path: `${title} / ${section.title || section.id || ""}`, keys });
      }
    }
  };
  addFields("general", "General", state?.generalPage?.sections);
  const disabled = new Set((state?.plugins?.disabled ?? []).map(pluginId => `${pluginId}`.toLowerCase()));
  for (const page of state?.plugins?.pages ?? []) {
    if (!page?.id || page.enabled === false || page.enabled === 0 || disabled.has(`${page.id}`.toLowerCase())) continue;
    const title = `${page.title || page.id}`;
    addFields(`plugin-${page.id}`, title, page.sections);
    for (const action of page.actions ?? []) {
      const keys = hotkeys.filter(entry => actionNameOf(entry.action) === action.action).map(entry => entry.hotKey);
      keys.forEach(hotkey => used.add(hotkey));
      entries.push({ page: `plugin-${page.id}`, action: action.action, title: `${action.label || action.action}`, description: `${action.description || ""}`, path: `${title} / ${action.category || "Actions"}`, keys });
    }
  }
  for (const entry of hotkeys) {
    if (!used.has(entry.hotKey)) entries.push({ page: "hotkeys", hotkey: entry.hotKey, title: entry.action, description: "Assigned hotkey", path: "Hotkeys", keys: [entry.hotKey] });
  }
  entries.push({ page: "exclusions", title: "Exclusions", description: "Window lists: windows where hotkeys are off", path: "Exclusions", keys: [] });
  for (const list of state?.windowLists ?? []) entries.push({ page: "exclusions", key: list.name, title: list.name, description: `Window list: ${list.windows.join(", ")}`, path: "Exclusions", keys: [] });
  entries.push({ page: "window-colors", title: "Window colors", description: "One color for each program, for the dock and the stash handles", path: "Window colors", keys: [] });
  for (const row of windowColors) entries.push({ page: "window-colors", key: row.program, title: row.program, description: `Window color: ${rowWords(row)}`, path: "Window colors", keys: [] });
  if (state?.hasPrograms) entries.push({ page: "programs", title: "Programs", description: "Folders, rules and marks: the programs that the program search shows", path: "Programs", keys: [] });
  return entries;
}

const MODIFIER = /^[lr]?(ctrl|alt|shift|win)$/;
const matchesWord = (token: string, word: string) => token.startsWith(word) || (MODIFIER.test(token) && token.slice(1) === word);

/** Ranked results and the total count before the limit. A query that starts with an AHK modifier is read as a hotkey. */
export function searchSettings(query: string, entries: SearchEntry[]): { results: SearchResult[]; total: number } {
  let text = `${query ?? ""}`.trim();
  if (!text) return { results: [], total: 0 };
  if (/^[*~$<>^!+#]/.test(text)) text = humanizeHotkey(text);
  const normalized = normalizeSearchText(text);
  const words = normalized.split(" ").filter(Boolean);
  if (!words.length) return { results: [], total: 0 };
  const ranked: SearchResult[] = [];
  for (const entry of entries) {
    const title = normalizeSearchText(entry.title);
    const keys = entry.keys.map(hotkey => normalizeSearchText(humanizeHotkey(hotkey)));
    const tokens = normalizeSearchText(`${entry.title} ${entry.action ?? ""} ${entry.description} ${entry.path} ${keys.join(" ")}`).split(" ");
    if (!words.every(word => tokens.some(token => matchesWord(token, word)))) continue;
    const shortcutQuery = words.some(word => MODIFIER.test(word));
    const shortcutMatch = keys.some(hotkey => words.every(word => hotkey.split(" ").some(keyWord => keyWord === word || (MODIFIER.test(keyWord) && keyWord.slice(1) === word))));
    if (shortcutQuery && !shortcutMatch) continue;
    const sortedWords = [...words].sort().join(" ");
    const sameKeys = keys.some(hotkey => hotkey.split(" ").sort().join(" ") === sortedWords);
    const score = (sameKeys ? 1000 : 0) + (title === normalized ? 400 : title.includes(normalized) ? 200 : 0) + words.filter(word => title.includes(word)).length * 20;
    ranked.push({ ...entry, score });
  }
  ranked.sort((first, second) => second.score - first.score || first.title.localeCompare(second.title));
  return { results: ranked.slice(0, MAX_RESULTS), total: ranked.length };
}
