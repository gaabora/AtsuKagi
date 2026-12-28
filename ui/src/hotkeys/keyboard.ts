// Layout of the mini keyboard in Manual Setup (KeyPicker.svelte). Each key is an AHK key name with a short cap text and a readable name.
// The blocks hold every key that AHK hotkeys take and the old Key list offered, and more: F13 to F24, the NumPad keys with NumLock off,
// media and browser keys, and all mouse buttons with the four wheel directions.
import { humanizeKeyName } from "../settings/hotkeys";

/**
 * One key. wide is the width in the small blocks (1 is one key). units is the width on the full keyboard (KeyboardBoard.svelte), in key units:
 * every row of the full keyboard is 15 units, so the left and right edges are even. gap is an empty place, not a key. modifier marks Ctrl, Alt, Shift and Win.
 */
export interface PickerKey { value: string; cap: string; name: string; wide?: number; units?: number; gap?: boolean; modifier?: boolean }
export interface PickerBlock { id: string; label: string; rows: PickerKey[][]; note?: string; board?: boolean }

const key = (value: string, cap = value, name = "", wide?: number): PickerKey => ({ value, cap, name: name || humanizeKeyName(value), wide });
const keys = (values: string) => values.split(" ").map(value => key(value));
const sized = (entry: PickerKey, units: number): PickerKey => ({ ...entry, units });
const gap = (units: number, id: string): PickerKey => ({ value: `gap-${id}`, cap: "", name: "", units, gap: true });
const modifierKey = (value: string, cap: string, name: string, units: number): PickerKey => ({ value, cap, name, units, modifier: true });

/** The rows of a full compact keyboard (ANSI), 15 units each. Ctrl, Win, Alt and Shift are in their places on both sides. */
export const BOARD_ROWS: PickerKey[][] = [
  [key("`", "`", "Backtick"), ...keys("1 2 3 4 5 6 7 8 9 0"), key("-", "-", "Minus"), key("=", "=", "Equals"), sized(key("Backspace", "Bksp", "Backspace"), 2)],
  [sized(key("Tab", "Tab", "Tab"), 1.5), ...keys("Q W E R T Y U I O P"), key("[", "[", "Left bracket"), key("]", "]", "Right bracket"), sized(key("\\", "\\", "Backslash"), 1.5)],
  [sized(key("CapsLock", "Caps", "Caps Lock"), 1.75), ...keys("A S D F G H J K L"), key(";", ";", "Semicolon"), key("'", "'", "Quote"), sized(key("Enter", "Enter", "Enter"), 2.25)],
  [modifierKey("LShift", "Shift", "Left Shift", 2.25), ...keys("Z X C V B N M"), key(",", ",", "Comma"), key(".", ".", "Period"), key("/", "/", "Slash"), modifierKey("RShift", "Shift", "Right Shift", 2.75)],
  [modifierKey("LCtrl", "Ctrl", "Left Ctrl", 1.25), modifierKey("LWin", "Win", "Left Win", 1.25), modifierKey("LAlt", "Alt", "Left Alt", 1.25), sized(key("Space", "Space", "Space"), 6.25), modifierKey("RAlt", "Alt", "Right Alt", 1.25), modifierKey("RWin", "Win", "Right Win", 1.25), sized(key("AppsKey", "Menu", "Context Menu key"), 1.25), modifierKey("RCtrl", "Ctrl", "Right Ctrl", 1.25)],
];

/** Escape and F1-F12 above the full keyboard, in groups of four as on a real keyboard. */
export const BOARD_FUNCTION_ROW: PickerKey[] = [
  sized(key("Esc", "Esc", "Escape"), 1), gap(1, "esc"), ...keys("F1 F2 F3 F4"), gap(0.5, "f4"), ...keys("F5 F6 F7 F8"), gap(0.5, "f8"), ...keys("F9 F10 F11 F12"),
];

/** Only the modifier keys, in their places, for the small blocks (F keys, mouse and others). */
export const BOARD_MODIFIER_ROW: PickerKey[] = [
  modifierKey("LShift", "Shift", "Left Shift", 2.25), modifierKey("LCtrl", "Ctrl", "Left Ctrl", 1.25), modifierKey("LWin", "Win", "Left Win", 1.25), modifierKey("LAlt", "Alt", "Left Alt", 1.25), gap(2.5, "middle"),
  modifierKey("RAlt", "Alt", "Right Alt", 1.25), modifierKey("RWin", "Win", "Right Win", 1.25), modifierKey("RCtrl", "Ctrl", "Right Ctrl", 1.25), modifierKey("RShift", "Shift", "Right Shift", 2.75),
];

/** The width of a key on the full keyboard. A key without units is one unit. */
export const unitsOf = (entry: PickerKey) => entry.units ?? 1;

const NUMPAD_NAMES: Record<string, string> = { NumpadDiv: "/", NumpadMult: "*", NumpadSub: "-", NumpadAdd: "+", NumpadDot: ".", NumpadEnter: "Enter" };
const numpad = (value: string, cap: string, wide?: number) => key(value, cap, value.replace(/^Numpad(.+)$/, (_, rest) => `NumPad ${NUMPAD_NAMES[value] ?? rest}`), wide);

export const PICKER_BLOCKS: PickerBlock[] = [
  {
    id: "main", label: "Keys", board: true,
    rows: BOARD_ROWS,
  },
  {
    id: "function", label: "F1-F24",
    rows: [
      [key("Esc", "Esc", "Escape"), ...keys("F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12")],
      keys("F13 F14 F15 F16 F17 F18 F19 F20 F21 F22 F23 F24"),
    ],
  },
  {
    id: "navigation", label: "Navigation",
    rows: [
      [key("PrintScreen", "PrtSc", "Print Screen"), key("ScrollLock", "ScrLk", "Scroll Lock"), key("Pause", "Pause")],
      [key("Insert", "Ins", "Insert"), key("Home"), key("PgUp", "PgUp", "Page Up")],
      [key("Delete", "Del", "Delete"), key("End"), key("PgDn", "PgDn", "Page Down")],
      [key("Up", "↑", "Arrow Up")],
      [key("Left", "←", "Arrow Left"), key("Down", "↓", "Arrow Down"), key("Right", "→", "Arrow Right")],
    ],
  },
  {
    id: "numpad", label: "NumPad",
    note: "The second set is the same keys with NumLock off. AHK names them apart.",
    rows: [
      [key("NumLock", "Num", "Num Lock"), numpad("NumpadDiv", "/"), numpad("NumpadMult", "*"), numpad("NumpadSub", "-")],
      [numpad("Numpad7", "7"), numpad("Numpad8", "8"), numpad("Numpad9", "9"), numpad("NumpadAdd", "+")],
      [numpad("Numpad4", "4"), numpad("Numpad5", "5"), numpad("Numpad6", "6"), numpad("NumpadEnter", "Ent")],
      [numpad("Numpad1", "1"), numpad("Numpad2", "2"), numpad("Numpad3", "3"), numpad("Numpad0", "0"), numpad("NumpadDot", ".")],
      [numpad("NumpadHome", "Home"), numpad("NumpadUp", "↑"), numpad("NumpadPgUp", "PgUp"), numpad("NumpadLeft", "←"), numpad("NumpadClear", "Clr"), numpad("NumpadRight", "→")],
      [numpad("NumpadEnd", "End"), numpad("NumpadDown", "↓"), numpad("NumpadPgDn", "PgDn"), numpad("NumpadIns", "Ins"), numpad("NumpadDel", "Del")],
    ],
  },
  {
    id: "media", label: "Media",
    rows: [
      [key("Volume_Mute", "Mute", "Volume Mute"), key("Volume_Down", "Vol-", "Volume Down"), key("Volume_Up", "Vol+", "Volume Up"), key("Media_Play_Pause", "Play", "Media Play/Pause"), key("Media_Stop", "Stop", "Media Stop"), key("Media_Prev", "Prev", "Media Previous"), key("Media_Next", "Next", "Media Next")],
      [key("Browser_Back", "Back", "Browser Back"), key("Browser_Forward", "Fwd", "Browser Forward"), key("Browser_Refresh", "Refr", "Browser Refresh"), key("Browser_Stop", "Stop", "Browser Stop"), key("Browser_Search", "Find", "Browser Search"), key("Browser_Favorites", "Fav", "Browser Favorites"), key("Browser_Home", "Home", "Browser Home")],
      [key("Launch_Mail", "Mail", "Launch Mail"), key("Launch_Media", "Media", "Launch Media"), key("Launch_App1", "App1", "Launch App 1"), key("Launch_App2", "App2", "Launch App 2"), key("Sleep", "Sleep", "Sleep")],
    ],
  },
  {
    id: "mouse", label: "Mouse",
    rows: [
      [key("LButton", "Left", "Mouse Left"), key("MButton", "Middle", "Mouse Middle"), key("RButton", "Right", "Mouse Right")],
      [key("XButton1", "X1", "Mouse Button 4"), key("XButton2", "X2", "Mouse Button 5")],
      [key("WheelUp", "Wheel ↑", "Mouse Wheel Up"), key("WheelDown", "Wheel ↓", "Mouse Wheel Down"), key("WheelLeft", "Wheel ←", "Mouse Wheel Left"), key("WheelRight", "Wheel →", "Mouse Wheel Right")],
    ],
  },
];

const ALL_KEYS = PICKER_BLOCKS.flatMap(block => block.rows.flat().filter(entry => !entry.gap).map(entry => ({ block: block.id, entry })));

/** The block that holds a key, by AHK name in any case. "main" for a key that is on no block. */
export function blockOfKey(value: string): string {
  const wanted = `${value ?? ""}`.trim().toLowerCase();
  return ALL_KEYS.find(item => item.entry.value.toLowerCase() === wanted)?.block ?? "main";
}

/** True when the key is on the mini keyboard. Other AHK key names go in the Other key field. */
export const isPickerKey = (value: string) => ALL_KEYS.some(item => item.entry.value.toLowerCase() === `${value ?? ""}`.trim().toLowerCase());

/** The key as the picker writes it: the AHK name from the layout when it is there in another case ("numpadend" gives "NumpadEnd"). */
export function pickerValue(value: string): string {
  const wanted = `${value ?? ""}`.trim();
  return ALL_KEYS.find(item => item.entry.value.toLowerCase() === wanted.toLowerCase())?.entry.value ?? wanted;
}
