// Choices for clicks and the wheel on the tray icon. The keys and values follow includes/TrayIconActions.ahk.
import { readAction, type ActionLookup, type CatalogAction } from "../actions/actionForm";
import type { FieldDescriptor } from "./types";

export const TRAY_SECTION = "Tray icon";

export type TrayModifier = "" | "Ctrl" | "Shift" | "Alt" | "Win";
export const TRAY_MODIFIERS: { value: TrayModifier; label: string }[] = [
  { value: "", label: "No key" }, { value: "Ctrl", label: "Ctrl" }, { value: "Shift", label: "Shift" }, { value: "Alt", label: "Alt" }, { value: "Win", label: "Win" },
];

/** Choices that are not in the action catalog. They have no values. */
const FIXED_CHOICES = [
  { value: "none", label: "Nothing" }, { value: "settings", label: "Open settings" }, { value: "overview", label: "Show the workspace overview" },
  { value: "ReloadApp", label: "Reload Haribol!" }, { value: "ToggleAppSuspend", label: "Turn hotkeys off or on" },
];

/** The held key of a tray setting: "TrayCtrlWheelUp" gives "Ctrl", "TrayClick" gives "". Another key gives null. */
export function trayModifierOf(key: string): TrayModifier | null {
  const match = /^Tray(Ctrl|Shift|Alt|Win)?(?:Click|DoubleClick|MiddleClick|WheelUp|WheelDown)$/.exec(key);
  return match ? (match[1] ?? "") as TrayModifier : null;
}

/** The saved text of a tray setting. An empty value means nothing. */
export const trayValue = (field: FieldDescriptor) => `${field.value ?? ""}`.trim() || "none";

/** The entry of the list for a saved text: a fixed choice, the name of an action, or the text itself when the form cannot show it. */
export function trayChoice(text: string, lookup: ActionLookup): string {
  const plain = text.replace(/\(\s*\)$/, "");
  return FIXED_CHOICES.some(choice => choice.value === plain) ? plain : readAction(text, lookup)?.action.action ?? text;
}

/** Everything a tray gesture can do: the fixed choices, then every action. A saved text that is not one of them stays in the list. */
export function trayActionOptions(catalog: readonly CatalogAction[], choice: string): { value: string; label: string }[] {
  const fixed = new Set(FIXED_CHOICES.map(option => option.value));
  const options = [...FIXED_CHOICES, ...catalog.filter(item => !fixed.has(item.key)).map(item => ({ value: item.key, label: `${item.group}: ${item.label}` }))];
  return options.some(option => option.value === choice) ? options : [...options, { value: choice, label: choice }];
}
