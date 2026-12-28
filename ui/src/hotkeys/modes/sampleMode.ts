// Invented data for the hotkey mode sample (HotkeyModeSample.svelte). Keys are AHK key names; a binding runs an action or opens a deeper mode.
import { physicalKeyName } from "../../settings/hotkeys";
import { BOARD_FUNCTION_ROW, BOARD_ROWS, type PickerKey } from "../keyboard";

/** Groups of actions by meaning. Each has a restrained theme color on the keyboard and a heading in the list. */
export const MODE_GROUPS = {
  window: { label: "Window", color: "blue" },
  desk: { label: "Desktops", color: "green" },
  close: { label: "Close", color: "orange" },
  more: { label: "More keys", color: "purple" },
} as const;
export type ModeGroup = keyof typeof MODE_GROUPS;

export interface ModeBinding { label: string; group: ModeGroup; action?: string; mode?: ModeLevel }
/**
 * One level of a mode. keys work without modifiers; shiftKeys work while Shift is held.
 * The modifiers of the entry hotkey (Alt of Alt + F1) do not count while they are still held, so Alt + E is E here.
 */
export interface ModeLevel { title: string; keys: Record<string, ModeBinding>; shiftKeys?: Record<string, ModeBinding> }

const workspaceKeys = (verb: string, action: string): Record<string, ModeBinding> =>
  Object.fromEntries([1, 2, 3, 4, 5, 6, 7, 8].map(number => [`${number}`, { label: `${verb} ${number}`, group: "desk", action: `${action}(${number})` }]));

/** The entry hotkey of the sample, as keys on the keyboard. */
export const SAMPLE_ENTRY = ["LAlt", "F1"];

export const SAMPLE_MODE: ModeLevel = {
  title: "Alt + F1 · Windows",
  keys: {
    E: { label: "Maximize", group: "window", action: "ToggleWindowMaximized" },
    F: { label: "Full screen", group: "window", action: "ToggleWindowFullScreen" },
    T: { label: "Always on top", group: "window", action: "ToggleWindowOnTop" },
    M: { label: "Minimize", group: "window", action: "MinimizeWindow" },
    R: { label: "Resize", group: "window", action: "EnterWindowResizingMode" },
    G: { label: "Move", group: "window", action: "EnterWindowMovingMode" },
    S: { label: "Stash left", group: "window", action: "StashWindowLeft" },
    C: { label: "Close", group: "close", action: "CloseWindow" },
    Space: { label: "Overview", group: "desk", action: "ToggleWorkspaceOverview" },
    ...workspaceKeys("Desk", "SwitchWorkspace"),
    W: { label: "Send to desk", group: "more", mode: { title: "Send to", keys: workspaceKeys("To desk", "MoveWindowToWorkspace") } },
    L: { label: "Layout", group: "more", mode: { title: "Layout", keys: { E: { label: "English", group: "window", action: "SwitchKeyboardLayout(ENG)" }, R: { label: "Russian", group: "window", action: "SwitchKeyboardLayout(RU)" }, C: { label: "Text case", group: "window", action: "SwitchSelectedTextCase" } } } },
  },
  shiftKeys: {
    M: { label: "Minimize others", group: "window", action: "MinimizeOtherWindows" },
    C: { label: "Close app windows", group: "close", action: "CloseAppWindows" },
  },
};

/** The keys of the menu: Escape and F1-F12, then the full keyboard. The editor uses the same rows (KeyboardBoard.svelte). */
export const KEY_ROWS: PickerKey[][] = [BOARD_FUNCTION_ROW, ...BOARD_ROWS];

const CODE_NAMES: Record<string, string> = {
  Backquote: "`", Minus: "-", Equal: "=", BracketLeft: "[", BracketRight: "]", Backslash: "\\", Semicolon: ";", Quote: "'", Comma: ",", Period: ".", Slash: "/", Escape: "Esc", ContextMenu: "AppsKey",
  ShiftLeft: "LShift", ShiftRight: "RShift", ControlLeft: "LCtrl", ControlRight: "RCtrl", AltLeft: "LAlt", AltRight: "RAlt", MetaLeft: "LWin", MetaRight: "RWin",
};

/** The AHK key name of a KeyboardEvent.code: the place of the key, the same in every layout ("KeyE" gives "E", "AltLeft" gives "LAlt"). */
export function keyOfCode(code: string): string {
  if (/^Key[A-Z]$/.test(code)) return code.slice(3);
  if (/^Digit[0-9]$/.test(code)) return code.slice(5);
  return CODE_NAMES[code] ?? code;
}

const RUSSIAN = "QЙ WЦ EУ RК TЕ YН UГ IШ OЩ PЗ [Х ]Ъ AФ SЫ DВ FА GП HР JО KЛ LД ;Ж 'Э ZЯ XЧ CС VМ BИ NТ MЬ ,Б .Ю `Ё";
const RUSSIAN_LEGENDS: Record<string, string> = Object.fromEntries(RUSSIAN.split(" ").map(pair => [pair[0]!, pair[1]!]));

/** The letter of the Russian layout on the same key, as a small second legend. It checks that the two maps agree. */
export function russianLegend(key: string): string {
  const legend = RUSSIAN_LEGENDS[key] ?? "";
  return legend && physicalKeyName(legend.toLowerCase()).toUpperCase() === key.toUpperCase() ? legend : "";
}
