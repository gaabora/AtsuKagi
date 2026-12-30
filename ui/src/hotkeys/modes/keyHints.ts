// The key hints: the picture that the Rust core shows while the user holds Win, Alt or Ctrl (`native/core/src/key_hints.rs`). The state of the host
// becomes the model of the hotkey mode menu, so ModeMenu.svelte draws both. Pure rules, so tests run them without a DOM.
import { humanizeKeyName } from "../../settings/hotkeys";
import { actionLabel, boardKey, colorOfGroup, KEY_ROWS, type HostMenuState, type MenuGroup, type MenuKey, type MenuModel } from "./menuModel";

/** One hotkey: an action, or the key that comes out (gives), or own words (label and group). */
export interface HostHintKey { key: string; action?: string; gives?: string; label?: string; group?: string }
export interface HostHintState {
  type: "hints";
  view: "keyboard" | "list";
  /** The modifier keys that are down: LWin, RAlt ... */
  held: string[];
  /** The hotkeys with exactly these modifier keys. */
  keys: HostHintKey[];
  /** The number of hotkeys after one more modifier key, by its name. */
  more: Record<string, number>;
  actions: HostMenuState["actions"];
  room?: HostMenuState["room"];
  theme?: number;
  /** The number of this picture. The page sends it back with the size. */
  picture?: number;
}

const GIVES_GROUP = { id: "gives", label: "Gives another key" };
const BOARD_KEYS = new Set(KEY_ROWS.flat().filter(entry => !entry.gap).map(entry => entry.value));

/** "LWin" gives "Win", "RAlt" gives "Right Alt": the left key is the usual one, so only the right one has its side in the words. */
export const heldWord = (key: string) => key.replace(/^L/, "").replace(/^R/, "Right ");

/** The words for one more modifier key. Both sides with the same number are one entry: "Shift", 3. */
export function moreWords(more: Record<string, number>): { word: string; count: number }[] {
  return Object.entries(more).flatMap(([key, count]) => {
    const kind = key.slice(1);
    if (more[`L${kind}`] === more[`R${kind}`]) return key.startsWith("L") ? [{ word: kind, count }] : [];
    return [{ word: key.startsWith("L") ? `Left ${kind}` : `Right ${kind}`, count }];
  });
}

/** "Volume_Up" gives "Volume Up". */
const keyWords = (key: string) => humanizeKeyName(key).replaceAll("_", " ");

export function hintModel(state: HostHintState): MenuModel {
  const groups: MenuGroup[] = [];
  const lit: Record<string, MenuKey> = {};
  const others: MenuKey[] = [];
  for (const key of state.keys) {
    const board = boardKey(key.key);
    const action = key.action ?? "";
    const name = /^\s*(\w+)/.exec(action)?.[1] ?? action;
    const group = key.gives ? GIVES_GROUP.id : key.group ?? state.actions[name]?.group ?? "";
    const label = key.gives ? keyWords(key.gives) : key.label ?? actionLabel(action, state.actions);
    const color = key.gives ? colorOfGroup(groups, group, GIVES_GROUP.label) : colorOfGroup(groups, group);
    const entry: MenuKey = { board, mods: "", label, action: action || label, next: "", group, color };
    if (BOARD_KEYS.has(board)) lit[board] = entry;
    else others.push({ ...entry, cap: keyWords(key.key) });
  }
  return { trail: [state.held.map(heldWord).join(" + ")], view: state.view === "list" ? "list" : "keyboard", layer: "", held: state.held, lit, layers: {}, groups, canGoBack: false, more: state.more, others };
}
