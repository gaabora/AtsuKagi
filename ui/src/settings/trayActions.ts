// Choices for clicks and the wheel on the tray icon. The keys and values follow includes/TrayIconActions.ahk.
import { humanizeLabel } from "./hotkeys";
import type { FieldDescriptor, SettingsPageDescriptor } from "./types";

export const TRAY_SECTION = "Tray icon";

export type TrayModifier = "" | "Ctrl" | "Shift" | "Alt" | "Win";
export const TRAY_MODIFIERS: { value: TrayModifier; label: string }[] = [
  { value: "", label: "No key" }, { value: "Ctrl", label: "Ctrl" }, { value: "Shift", label: "Shift" }, { value: "Alt", label: "Alt" }, { value: "Win", label: "Win" },
];

/** The held key of a tray setting: "TrayCtrlWheelUp" gives "Ctrl", "TrayClick" gives "". Another key gives null. */
export function trayModifierOf(key: string): TrayModifier | null {
  const match = /^Tray(Ctrl|Shift|Alt|Win)?(?:Click|DoubleClick|MiddleClick|WheelUp|WheelDown)$/.exec(key);
  return match ? (match[1] ?? "") as TrayModifier : null;
}

/** Everything a tray gesture can do: the fixed choices, then the actions of the enabled plugins. A saved action with other arguments stays in the list. */
export function trayActionOptions(pages: SettingsPageDescriptor[], current: string): { value: string; label: string }[] {
  const options = [
    { value: "none", label: "Nothing" }, { value: "settings", label: "Open settings" }, { value: "overview", label: "Show the workspace overview" },
    { value: "ReloadApp", label: "Reload Haribol!" }, { value: "ToggleAppSuspend", label: "Turn hotkeys off or on" },
  ];
  for (const page of pages) {
    for (const action of page.actions ?? []) {
      const label = `${page.title || page.id}: ${action.label || humanizeLabel(action.action)}`;
      if (action.firstArgChoices?.length) options.push(...action.firstArgChoices.map(choice => ({ value: `${action.action}(${choice})`, label: `${label}: ${choice}` })));
      else options.push({ value: action.action, label });
    }
  }
  if (!options.some(option => option.value === current)) options.push({ value: current, label: current });
  return options;
}

/** The field as a dropdown of actions, for SettingsField. An empty value means nothing. */
export function trayDropdownField(field: FieldDescriptor, pages: SettingsPageDescriptor[]): FieldDescriptor {
  const value = `${field.value ?? ""}`.trim() || "none";
  return { ...field, control: "select", description: "", value, options: trayActionOptions(pages, value) };
}
