// Invented data for the hotkey mode sample (HotkeyModeSample.svelte). Keys are AHK key names; a binding runs an action or opens a deeper mode.
import { physicalKeyName } from "../../settings/hotkeys";
import { PICKER_BLOCKS, type PickerKey } from "../keyboard";

export interface ModeBinding { label: string; action?: string; mode?: ModeLevel }
export interface ModeLevel { title: string; keys: Record<string, ModeBinding> }

const workspaceKeys = (verb: string, action: string): Record<string, ModeBinding> =>
  Object.fromEntries([1, 2, 3, 4, 5, 6, 7, 8].map(number => [`${number}`, { label: `${verb} ${number}`, action: `${action}(${number})` }]));

export const SAMPLE_MODE: ModeLevel = {
  title: "Alt + F1 · Windows",
  keys: {
    E: { label: "Maximize", action: "ToggleWindowMaximized" },
    F: { label: "Full screen", action: "ToggleWindowFullScreen" },
    T: { label: "On top", action: "ToggleWindowOnTop" },
    M: { label: "Minimize", action: "MinimizeWindow" },
    C: { label: "Close", action: "CloseWindow" },
    R: { label: "Resize", action: "EnterWindowResizingMode" },
    G: { label: "Move", action: "EnterWindowMovingMode" },
    S: { label: "Stash left", action: "StashWindowLeft" },
    Space: { label: "Overview", action: "ToggleWorkspaceOverview" },
    ...workspaceKeys("Desk", "SwitchWorkspace"),
    W: { label: "Send to", mode: { title: "Send to", keys: workspaceKeys("To desk", "MoveWindowToWorkspace") } },
    L: { label: "Layout", mode: { title: "Layout", keys: { E: { label: "English", action: "SwitchKeyboardLayout(ENG)" }, R: { label: "Russian", action: "SwitchKeyboardLayout(RU)" }, C: { label: "Text case", action: "SwitchSelectedTextCase" } } } },
  },
};

/** The keys of the overlay: Escape and F1-F12, then the main block of the mini keyboard. */
export const KEY_ROWS: PickerKey[][] = [PICKER_BLOCKS.find(block => block.id === "function")!.rows[0]!, ...PICKER_BLOCKS.find(block => block.id === "main")!.rows];

const CODE_NAMES: Record<string, string> = { Backquote: "`", Minus: "-", Equal: "=", BracketLeft: "[", BracketRight: "]", Backslash: "\\", Semicolon: ";", Quote: "'", Comma: ",", Period: ".", Slash: "/", Escape: "Esc", ContextMenu: "AppsKey" };

/** The AHK key name of a KeyboardEvent.code: the place of the key, the same in every layout ("KeyE" gives "E"). */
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
