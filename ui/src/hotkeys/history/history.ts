// The strip of the key history that only the Rust core has (`native/core/src/key_history.rs`). The host decides what may show; here are only the words and the pictures. Pure rules, so tests run them without a DOM.
import { humanizeKeyName } from "../../settings/hotkeys";

export interface HostHistoryEntry { id: number; modifiers: string[]; keys: string[]; label: string; count: number }
export interface HostHistoryState {
  type: "history";
  on: boolean;
  place: string;
  /** Percent. */
  size: number;
  /** Letters show too, so the sign warns of it. */
  letters: boolean;
  /** The oldest entry comes first. */
  entries: HostHistoryEntry[];
  room?: { width: number; height: number };
  theme?: number;
  /** The number of this state. The page sends it back with the size. */
  picture?: number;
}

export type MousePart = "left" | "right" | "middle" | "back" | "forward" | "up" | "down" | "wheel-left" | "wheel-right";
const MOUSE: Record<string, MousePart> = { LButton: "left", RButton: "right", MButton: "middle", XButton1: "back", XButton2: "forward", WheelUp: "up", WheelDown: "down", WheelLeft: "wheel-left", WheelRight: "wheel-right" };

/** The part of the mouse for its picture, or null for a key. */
export const mousePart = (key: string): MousePart | null => MOUSE[key] ?? null;

/** "Volume_Up" gives "Volume Up", "vkBE" gives ".". */
export const keyWord = (key: string) => humanizeKeyName(key).replaceAll("_", " ");

/** Typed letters in one text. The space key has a sign that can be seen. */
export const typedText = (keys: string[]) => keys.map(key => key === "Space" ? "␣" : keyWord(key).replace(/^Numpad (?=\S$)|^Numpad(?=\d$)/, "")).join("");

/** The words of an entry for a screen reader and for tests: "Win + Enter: Toggle maximize, 2 times". */
export function entryWords(entry: HostHistoryEntry): string {
  const key = entry.keys.length > 1 ? typedText(entry.keys) : keyWord(entry.keys[0] ?? "");
  return [...entry.modifiers, key].join(" + ") + (entry.label ? `: ${entry.label}` : "") + (entry.count > 1 ? `, ${entry.count} times` : "");
}
