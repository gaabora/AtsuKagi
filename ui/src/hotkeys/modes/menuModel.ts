// The menu of a hotkey mode as the page draws it, made from the state that both hosts send (`menu_json` in native/core/src/hotkey_modes.rs,
// `HotkeyModeRun.MenuState` in plugins/HotkeyModes/HotkeyModeTable.ahk). Pure rules, so tests run them without a DOM.
import { BOARD_FUNCTION_ROW, BOARD_ROWS, type PickerKey } from "../keyboard";

/** One key of the level as the host sends it: the key as the config writes it (E, F5, vkBE), its modifiers (^!+#), the action text, and the title of the next level ("" for an action). */
export interface HostModeKey { key: string; mods: string; action: string; next: string }
export interface HostMenuState {
  type: "mode";
  trail: string[];
  view: "keyboard" | "list";
  /** The modifiers that count now, as ^!+#. The keys with these modifiers are lit. */
  layer: string;
  /** The modifier keys that are down now: LAlt, RShift ... */
  held: string[];
  keys: HostModeKey[];
  /** The name and the group (the plugin) of each action. */
  actions: Record<string, { label: string; group: string }>;
  /** The room on the monitor, in CSS pixels. The menu gets smaller when it does not fit. */
  room?: { width: number; height: number };
  /** [GENERAL] DarkTheme: 0 light, 1 to 4 the dark palettes. */
  theme?: number;
}

export type GroupColor = "blue" | "green" | "orange" | "accent" | "purple";
/** Colors of the action groups in order. Purple is kept for the keys that open the next level. */
const COLORS: GroupColor[] = ["blue", "green", "orange", "accent"];
export const NEXT_GROUP = { id: "next", label: "More keys", color: "purple" as GroupColor };

/** cap: the words for a key that is not on the board, such as "Mouse Wheel Up". */
export interface MenuKey { board: string; mods: string; label: string; action: string; next: string; group: string; color: GroupColor; cap?: string }
export interface MenuGroup { id: string; label: string; color: GroupColor }
export interface MenuModel {
  trail: string[];
  view: "keyboard" | "list";
  layer: string;
  held: string[];
  /** The keys of the layer that is on now, by the key on the board. */
  lit: Record<string, MenuKey>;
  /** The number of keys of each other layer, by its modifiers (+ for Shift). */
  layers: Record<string, number>;
  groups: MenuGroup[];
  canGoBack: boolean;
  /** Only for the key hints (keyHints.ts): the number of hotkeys after one more modifier key, by the key on the board. */
  more?: Record<string, number>;
  /** Only for the key hints: hotkeys on mouse buttons and other keys that are not on the board. */
  others?: MenuKey[];
}

/** The keys of the menu: Escape and F1-F12, then the full keyboard. The editor uses the same rows (KeyboardBoard.svelte). */
export const KEY_ROWS: PickerKey[][] = [BOARD_FUNCTION_ROW, ...BOARD_ROWS];

/** The config writes these keys as codes; the board names them by the sign. */
const CODE_KEYS: Record<string, string> = { vkBA: ";", vkBB: "=", vkBE: ".", vkDB: "[" };

/** The key of the board for a key of the config file: vkBE gives ".", e gives E. */
export function boardKey(configKey: string): string {
  const known = Object.entries(CODE_KEYS).find(([code]) => code.toLowerCase() === configKey.toLowerCase());
  if (known) return known[1];
  return configKey.length === 1 ? configKey.toUpperCase() : configKey;
}

/** The key of the config file for a key of the board: "." gives vkBE. */
export function configKey(board: string): string {
  return Object.entries(CODE_KEYS).find(([, sign]) => sign === board)?.[0] ?? board;
}

/** Modifier text in the order ^!+#, as both hosts write it. */
export function normalMods(mods: string): string {
  return ["^", "!", "+", "#"].filter(sign => mods.includes(sign)).join("");
}

const SIGN_NAMES: Record<string, string> = { "^": "Ctrl", "!": "Alt", "+": "Shift", "#": "Win" };
export const modsWords = (mods: string) => normalMods(mods).split("").map(sign => SIGN_NAMES[sign]!);

/** The modifier sign of a modifier key on the board: LShift gives +. */
export function signOfModifier(board: string): string {
  const kind = board.replace(/^[LR]/, "");
  return Object.entries(SIGN_NAMES).find(([, name]) => name === kind)?.[0] ?? "";
}

/** "WindowManager" gives "Window Manager". */
export const groupLabel = (group: string) => group ? group.replace(/([a-z])([A-Z])/g, "$1 $2") : "Other";

/** The name of an action in a key: its label, and its first value when it has one, such as "Switch workspace 3". */
export function actionLabel(action: string, actions: HostMenuState["actions"]): string {
  const match = /^\s*(\w+)\s*(?:\((.*)\))?\s*$/.exec(action);
  const name = match?.[1] ?? action;
  const label = actions[name]?.label || name;
  const first = (match?.[2] ?? "").split(",")[0]!.trim().replace(/^\w+\s*=\s*/, "").replace(/^"(.*)"$/, "$1");
  return first && first.length <= 12 ? `${label} ${first}` : label;
}

/** The color of a group. A new group goes to the end of the list with the next color. */
export function colorOfGroup(groups: MenuGroup[], id: string, label = groupLabel(id)): GroupColor {
  let found = groups.find(entry => entry.id === id);
  if (!found) {
    found = { id, label, color: COLORS[groups.filter(entry => entry.id !== NEXT_GROUP.id).length % COLORS.length]! };
    groups.push(found);
  }
  return found.color;
}

/** The menu from the state of the host. */
export function menuModel(state: HostMenuState): MenuModel {
  const layer = normalMods(state.layer ?? "");
  const groups: MenuGroup[] = [];
  const lit: Record<string, MenuKey> = {};
  const layers: Record<string, number> = {};
  for (const key of state.keys) {
    const mods = normalMods(key.mods);
    if (mods !== layer) {
      layers[mods] = (layers[mods] ?? 0) + 1;
      continue;
    }
    const board = boardKey(key.key);
    if (key.next) {
      if (!groups.some(entry => entry.id === NEXT_GROUP.id)) groups.push({ ...NEXT_GROUP });
      lit[board] = { board, mods, label: key.next, action: key.action, next: key.next, group: NEXT_GROUP.id, color: NEXT_GROUP.color };
      continue;
    }
    const name = /^\s*(\w+)/.exec(key.action)?.[1] ?? key.action;
    const group = state.actions[name]?.group ?? "";
    lit[board] = { board, mods, label: actionLabel(key.action, state.actions), action: key.action, next: "", group, color: colorOfGroup(groups, group) };
  }
  // The groups in the order of their colors, the next levels last.
  groups.sort((first, second) => (first.id === NEXT_GROUP.id ? 1 : 0) - (second.id === NEXT_GROUP.id ? 1 : 0));
  return { trail: state.trail, view: state.view === "list" ? "list" : "keyboard", layer, held: state.held ?? [], lit, layers, groups: groups.filter(group => Object.values(lit).some(key => key.group === group.id)), canGoBack: state.trail.length > 1 };
}

/** The scale of the menu that fits the room: 1 or smaller, never below 0.45. */
export function fitScale(natural: { width: number; height: number }, room?: { width: number; height: number }): number {
  if (!room || natural.width <= 0 || natural.height <= 0) return 1;
  return Math.max(0.45, Math.min(1, room.width / natural.width, room.height / natural.height));
}
