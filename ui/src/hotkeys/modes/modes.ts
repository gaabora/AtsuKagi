// The hotkey modes of the settings page: the section [HOTKEY_MODES] as GetHotkeyModes gives it and SaveHotkeyModes takes it.
// A mode is a level; a next level has a name with a dot (Windows.SendTo) and is opened by the action EnterHotkeyMode(Windows.SendTo).
// The hosts check every line (HotkeyModeTable.ahk, hotkey_modes.rs); the page checks only what it needs for a clear form.
import type { CatalogAction } from "../../actions/actionForm";
import { boardKey, configKey, modsWords, normalMods, type HostMenuState } from "./menuModel";

export const ENTER_ACTION = "EnterHotkeyMode";

/** One key of a level as the config file has it: "E", "+E", "^F5", "vkBE". */
export interface ModeKeyEntry { key: string; action: string }
/** One level. Empty options ("" or null) take the value of the top mode, or the default for a top mode. */
export interface HotkeyModeEntry { name: string; title: string; view: "" | "keyboard" | "list"; timeout: number | null; other: "" | "leave" | "pass"; show: string; keys: ModeKeyEntry[] }
export interface HotkeyModesReply { ok: boolean; error?: string; modes?: HotkeyModeEntry[]; problems?: string[] }

/** A name of a level: letters, digits, _, - and spaces, and dots between the levels. */
export const isModeName = (name: string) => /^[\p{L}\p{N}_\- ]+(\.[\p{L}\p{N}_\- ]+)*$/u.test(name.trim());
export const isTopMode = (name: string) => !name.includes(".");
export const topOf = (name: string) => name.split(".")[0]!;

/** The key text of the config file from the layer (^!+#) and the key of the board. */
export function keyText(layer: string, board: string): string {
  return `${layer}${configKey(board)}`;
}

/** The layer and the config key of a key text: "+E" gives ["+", "E"]. */
export function splitKey(text: string): [string, string] {
  const match = /^([\^!+#]*)(.+)$/.exec(text.trim());
  return match ? [match[1]!, match[2]!] : ["", text.trim()];
}

/** One text for a key however the file writes it: "!^e" and "^!E" are the same key. */
export function normalKey(text: string): string {
  const [mods, key] = splitKey(text);
  return `${normalMods(mods)}${key.toLowerCase()}`;
}

/** The key in words: "^+E" gives "Ctrl + Shift + E", "vkBE" gives ".". */
export function keyWords(text: string): string {
  const [mods, key] = splitKey(text);
  return [...modsWords(mods), boardKey(key)].join(" + ");
}

/** The keys of a level after the action of `from` moved to `to`. When `to` has an action, the two keys change places, so no action is lost. */
export function moveKey(keys: ModeKeyEntry[], from: string, to: string): ModeKeyEntry[] {
  const [first, second] = [normalKey(from), normalKey(to)];
  if (first === second || !keys.some(entry => normalKey(entry.key) === first)) return keys;
  return keys.map(entry => {
    const key = normalKey(entry.key);
    return key === first ? { ...entry, key: to } : key === second ? { ...entry, key: from } : entry;
  });
}

/** The name of the next level that an action opens, or "". */
export function nextOf(action: string): string {
  const match = new RegExp(`^\\s*${ENTER_ACTION}\\s*\\(\\s*"?([^")]*)"?\\s*\\)\\s*$`, "i").exec(action);
  return match ? match[1]!.trim() : "";
}

/** The level with its options from the top mode where it has none. */
export function withInherited(level: HotkeyModeEntry, modes: HotkeyModeEntry[]): HotkeyModeEntry {
  const top = modes.find(mode => mode.name === topOf(level.name));
  if (!top || top === level) return level;
  return { ...level, view: level.view || top.view, timeout: level.timeout ?? top.timeout, other: level.other || top.other, show: level.show || top.show };
}

/** The title of a level: its own, else the last part of its name. */
export const titleOf = (level: HotkeyModeEntry) => level.title || level.name.split(".").pop() || level.name;

/** The state of the menu for the keyboard editor: the level on one layer, with the names of the actions from the catalog. */
export function editorState(level: HotkeyModeEntry, modes: HotkeyModeEntry[], layer: string, catalog: readonly CatalogAction[]): HostMenuState {
  const actions: HostMenuState["actions"] = {};
  const keys = level.keys.map(entry => {
    const [mods, key] = splitKey(entry.key);
    const next = nextOf(entry.action);
    const name = /^\s*(\w+)/.exec(entry.action)?.[1] ?? entry.action;
    const found = catalog.find(item => item.key.toLowerCase() === name.toLowerCase());
    if (!next && found) actions[name] = { label: found.label || name, group: found.group };
    const nextLevel = modes.find(mode => mode.name.toLowerCase() === next.toLowerCase());
    return { key, mods, action: entry.action, next: next ? (nextLevel ? titleOf(nextLevel) : next) : "" };
  });
  const path = level.name.split(".").map((_, idx, parts) => parts.slice(0, idx + 1).join("."));
  const trail = path.map(name => { const found = modes.find(mode => mode.name === name); return found ? titleOf(found) : name; });
  return { type: "mode", trail, view: "keyboard", layer, held: [], keys, actions };
}

/** A sample to start from: window keys and a next level for the workspaces. Only actions that this Haribol has stay. */
export function sampleModes(has: (action: string) => boolean, fallback: string): HotkeyModeEntry[] {
  const windows: ModeKeyEntry[] = [
    { key: "E", action: "ToggleWindowMaximized" }, { key: "M", action: "MinimizeWindow" }, { key: "T", action: "ToggleWindowOnTop" }, { key: "C", action: "CloseWindow" },
    { key: "R", action: "EnterWindowResizingMode" }, { key: "G", action: "EnterWindowMovingMode" }, { key: "+M", action: "MinimizeOtherWindows" },
  ].filter(entry => has(entry.action.replace(/\(.*$/, "")));
  const desks: ModeKeyEntry[] = [1, 2, 3, 4].map(number => ({ key: `${number}`, action: `SwitchWorkspace(${number})` })).filter(entry => has("SwitchWorkspace"));
  const modes: HotkeyModeEntry[] = [{ name: "Windows", title: "Windows", view: "keyboard", timeout: null, other: "leave", show: "always", keys: windows }];
  if (desks.length) {
    modes[0]!.keys.push({ key: "W", action: `${ENTER_ACTION}(Windows.Desks)` });
    modes.push({ name: "Windows.Desks", title: "Workspaces", view: "", timeout: null, other: "", show: "", keys: desks });
  }
  if (!modes[0]!.keys.length && fallback) modes[0]!.keys.push({ key: "A", action: fallback });
  return modes;
}

/** The modes without the levels that nothing opens any more and with the keys of removed levels gone, after the user removed a level. */
export function withoutLevel(modes: HotkeyModeEntry[], name: string): HotkeyModeEntry[] {
  const gone = (level: string) => level === name || level.startsWith(`${name}.`);
  return modes.filter(mode => !gone(mode.name)).map(mode => ({ ...mode, keys: mode.keys.filter(entry => !gone(nextOf(entry.action))) }));
}
