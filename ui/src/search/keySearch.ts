// Search by a pressed key combination. The title bar button records one combination in the page and lists every binding with that key.
// Order: the exact combination, then the same key with other modifiers, then partial matches (the key as the first key of an "a & b" hotkey,
// or, for a combination of modifiers only, every hotkey with those modifiers).
import { modifiersOf, parseHotkey, type ModifierName } from "../settings/hotkeys";
import type { SearchEntry } from "./search";

export interface PressedKeys { modifiers: Set<ModifierName>; key: string }

export const KeyMatch = { Partial: 1, OtherModifiers: 2, Exact: 3 } as const;
export type KeyMatch = typeof KeyMatch[keyof typeof KeyMatch];

export interface KeySearchResult extends SearchEntry { match: KeyMatch; matchedHotkey: string }

const MODIFIER_KEYS: Record<string, ModifierName> = { Control: "Ctrl", Alt: "Alt", Shift: "Shift", Meta: "Win", OS: "Win" };

/** AHK key names for KeyboardEvent.code values that differ from the AHK name. Letters and digits use their character. */
const CODE_NAMES: Record<string, string> = {
  ArrowUp: "Up", ArrowDown: "Down", ArrowLeft: "Left", ArrowRight: "Right", Escape: "Esc", Backquote: "`", Minus: "-", Equal: "=", BracketLeft: "[", BracketRight: "]",
  Backslash: "\\", Semicolon: ";", Quote: "'", Comma: ",", Period: ".", Slash: "/", NumpadAdd: "NumpadAdd", NumpadSubtract: "NumpadSub", NumpadMultiply: "NumpadMult",
  NumpadDivide: "NumpadDiv", NumpadDecimal: "NumpadDot", NumpadEnter: "NumpadEnter", ContextMenu: "AppsKey", PrintScreen: "PrintScreen",
};

/** True for a key down of Ctrl, Alt, Shift or Win alone. */
export const isModifierKey = (event: KeyboardEvent) => event.key in MODIFIER_KEYS;

/** The modifiers held in a key event, in the generic names of the recorder. */
export function modifiersOfEvent(event: KeyboardEvent): Set<ModifierName> {
  const modifiers = new Set<ModifierName>();
  if (event.ctrlKey) modifiers.add("Ctrl");
  if (event.altKey) modifiers.add("Alt");
  if (event.shiftKey) modifiers.add("Shift");
  if (event.metaKey) modifiers.add("Win");
  return modifiers;
}

/** The AHK name of the pressed key: "a", "7", "F12", "Up", "Space", "Numpad1". "" for a modifier alone. */
export function keyNameOf(event: KeyboardEvent): string {
  if (isModifierKey(event)) return "";
  const code = event.code || "";
  if (/^Key[A-Z]$/.test(code)) return code.slice(3).toLowerCase();
  if (/^Digit\d$/.test(code)) return code.slice(5);
  if (/^(F\d{1,2}|Numpad\d)$/.test(code)) return code;
  if (CODE_NAMES[code]) return CODE_NAMES[code]!;
  return code || event.key;
}

/** A modifier used as the key of a hotkey, by its generic name. */
const MODIFIER_NAMES: Record<string, ModifierName> = { shift: "Shift", lshift: "Shift", rshift: "Shift", control: "Ctrl", ctrl: "Ctrl", lcontrol: "Ctrl", rcontrol: "Ctrl", lctrl: "Ctrl", rctrl: "Ctrl", alt: "Alt", lalt: "Alt", ralt: "Alt", lwin: "Win", rwin: "Win" };

const sameKey = (first: string, second: string) => first.trim().toLowerCase() === second.trim().toLowerCase();
const sameSet = (first: Set<ModifierName>, second: Set<ModifierName>) => first.size === second.size && [...first].every(name => second.has(name));

/** How well one assigned hotkey matches the pressed keys, or 0. */
export function matchHotkey(pressed: PressedKeys, hotkey: string): KeyMatch | 0 {
  const parsed = parseHotkey(hotkey);
  if (!parsed.key) return 0;
  const modifiers = modifiersOf(parsed, false);
  if (pressed.key) {
    if (sameKey(parsed.key, pressed.key)) return sameSet(modifiers, pressed.modifiers) ? KeyMatch.Exact : KeyMatch.OtherModifiers;
    return parsed.prefixKey && sameKey(parsed.prefixKey, pressed.key) ? KeyMatch.Partial : 0;
  }
  // Modifiers alone. A hotkey whose key is itself a modifier ("!Shift" is Alt then Shift) matches when the sets are the same.
  const asModifier = MODIFIER_NAMES[parsed.key.trim().toLowerCase()];
  if (asModifier && sameSet(new Set([...modifiers, asModifier]), pressed.modifiers)) return KeyMatch.Exact;
  return pressed.modifiers.size && [...pressed.modifiers].every(name => modifiers.has(name)) ? KeyMatch.Partial : 0;
}

/** Entries with a matching hotkey, best match first, then by title. One result per entry, for its best hotkey. */
export function searchByKeys(pressed: PressedKeys, entries: SearchEntry[]): KeySearchResult[] {
  const results: KeySearchResult[] = [];
  for (const entry of entries) {
    let best: KeySearchResult | null = null;
    for (const hotkey of entry.keys) {
      const match = matchHotkey(pressed, hotkey);
      if (match && (!best || match > best.match)) best = { ...entry, match, matchedHotkey: hotkey };
    }
    if (best) results.push(best);
  }
  return results.sort((first, second) => second.match - first.match || first.title.localeCompare(second.title));
}

/** Readable form of the pressed keys: "Ctrl + Alt + K". */
export function pressedText(pressed: PressedKeys): string {
  const order: ModifierName[] = ["Ctrl", "Win", "Alt", "Shift"];
  const key = pressed.key.length === 1 ? pressed.key.toUpperCase() : pressed.key;
  return [...order.filter(name => pressed.modifiers.has(name)), key].filter(Boolean).join(" + ");
}
