// Browser preview examples. They follow includes/ui/dev/fixtures.js and the General schema in includes/AKApp.ahk.
// These are UI examples only, not a second host validation implementation.
import PLUGIN_EXAMPLES from "./plugin-examples.json";
// Only the Rust version has these pages (its text to speech takes the place of the draft page), so scripts/update-examples.ts does not find them. A test in native/core/src/descriptions.rs keeps the files equal to the real pages.
import ACTION_FEEDBACK from "./action-feedback-example.json";
import BRIGHTNESS from "./brightness-example.json";
import HOT_CORNERS from "./hot-corners-example.json";
import ISLANDS from "./islands-example.json";
import KEY_HINTS from "./key-hints-example.json";
import KEY_HISTORY from "./key-history-example.json";
import SPEECH from "./text-to-speech-example.json";
import type { FieldDescriptor, OpenWindow, PluginAction, SettingsPageDescriptor, SettingsState } from "../settings/types";
import type { Automation, AutomationRuntime } from "../automations/types";

type FieldExtra = Partial<FieldDescriptor>;

function field(key: string, label: string, type: string, control: string, value: FieldDescriptor["value"], extra: FieldExtra = {}): FieldDescriptor {
  return { key, label, type, control, value, default: value, ...extra };
}

function options(...entries: [string | number, string][]): FieldDescriptor["options"] {
  return entries.map(([value, label]) => ({ value, label }));
}

export const BROWSER_SCENARIOS = ["default", "empty", "long", "invalid", "save-error"] as const;
export type BrowserScenario = typeof BROWSER_SCENARIOS[number];
export const isBrowserScenario = (value: unknown): value is BrowserScenario => (BROWSER_SCENARIOS as readonly unknown[]).includes(value);

function generalPage(): SettingsPageDescriptor {
  const range = (min: number, max: number, step: number) => ({ validation: { min, max, step } });
  return {
    id: "general", title: "General", description: "", enabled: true, actions: structuredClone(PLUGIN_EXAMPLES.generalActions) as unknown as PluginAction[],
    sections: [
      { id: "General", title: "General", fields: [
        field("WelcomeMessage", "Welcome Message", "string", "text", "Haribol!", { description: "Message shown on app startup" }),
        field("DarkTheme", "Theme", "integer", "select", -1, { options: options([-1, "Auto (follow system)"], [1, "KoMandir"], [2, "Rachana"], [3, "Shravanam"], [4, "Dark"], [0, "Light"]) }),
        field("Motion", "Motion", "string", "select", "auto", { description: "The short fades and slides in the windows of Haribol!. auto follows the animation setting of Windows", options: options(["auto", "Auto (follow system)"], ["on", "On"], ["off", "Off"]) }),
        field("UIScalingPercent", "UI Scale", "integer", "select", 100, { description: "Scale the settings UI display", options: options([75, "75%"], [80, "80%"], [85, "85%"], [90, "90%"], [95, "95%"], [100, "100%"], [110, "110%"], [125, "125%"], [150, "150%"]) }),
      field("SettingsUi", "Settings window", "string", "select", "svelte", { description: "Which settings page opens. The new page needs a build in ui/dist. Applies the next time settings open.", options: options(["legacy", "Classic"], ["svelte", "New (preview)"]) }),
        field("DebugLevel", "Debug Level", "integer", "select", 3, { description: "0 = Error .. 5 = Trace", options: options([0, "0 - Error"], [1, "1 - Warning"], [2, "2 - Notice"], [3, "3 - Info"], [4, "4 - Debug"], [5, "5 - Trace"]) }),
        field("ToolTipTimeoutMs", "Tooltip Timeout (ms)", "integer", "range", 1000, { description: "Timeout for tooltip auto-hide", ...range(100, 10000, 100) }),
      ] },
      { id: "Sounds", title: "Sounds", fields: [
        field("StartupSound", "Startup Sound", "path", "path", "Assets/mixkit-light-button-2580.wav", { description: "Sound file played when app starts" }),
      ] },
      { id: "Notifications", title: "Notifications", fields: [
        field("NotificationPosition", "Position", "string", "select", "br", { description: "Screen corner or edge used for notifications", options: options(["br", "Bottom right"], ["bc", "Bottom center"], ["bl", "Bottom left"], ["tr", "Top right"], ["tc", "Top center"], ["tl", "Top left"], ["ct", "Center"]) }),
        field("NotificationDurationMs", "Duration (ms)", "integer", "range", 2500, { description: "Default time before a notification closes", ...range(500, 10000, 250) }),
        field("NotificationFontFace", "Font", "string", "text", "Segoe UI", { description: "Font family used for notification text" }),
        field("NotificationShowBorder", "Border", "boolean", "switch", 1, { description: "Draw a thin border around notification cards" }),
      ] },
      { id: "App Hotkeys", title: "App Hotkeys", fields: [
        field("ReloadAppHotkey", "Reload App", "hotkey", "hotkey", "^#!Backspace", { description: "Global hotkey to reload the app" }),
        field("SuspendAppHotkey", "Suspend App", "hotkey", "hotkey", "", { description: "Global hotkey to suspend all hotkeys" }),
      ] },
      { id: "Tray icon", title: "Tray icon", fields: ["", "Ctrl", "Shift", "Alt", "Win"].flatMap(modifier => ([["Click", "Click", "overview"], ["DoubleClick", "Double click", "settings"], ["MiddleClick", "Middle click", "none"], ["WheelUp", "Wheel up", "none"], ["WheelDown", "Wheel down", "none"]] as const)
        .map(([gesture, label, action]) => field(`Tray${modifier}${gesture}`, modifier ? `${modifier} + ${label.toLowerCase()}` : label, "string", "tray-action", modifier ? "none" : action))) },
    ],
  };
}

const RUST_PAGES = [ACTION_FEEDBACK, BRIGHTNESS, HOT_CORNERS, ISLANDS, KEY_HINTS, KEY_HISTORY];

/** The plugin pages of the examples are the real descriptors from scripts/update-examples.ts (plugin-examples.json, values are defaults). */
function pluginPages(): SettingsPageDescriptor[] {
  return structuredClone([...PLUGIN_EXAMPLES.pages.map(page => page.id === SPEECH.id ? SPEECH : page), ...RUST_PAGES]) as unknown as SettingsPageDescriptor[];
}

function automation(id: string, name: string, action: string, triggers: Automation["triggers"], conditions: Automation["conditions"] = []): Automation {
  return { id, name, action, triggers, conditions, enabled: true, options: { catchUp: false, conditionMode: "each-trigger", logRuns: true, notifyOnError: false, showInTray: false } };
}

export function exampleAutomations(scenario: BrowserScenario): Automation[] {
  if (scenario === "empty") return [];
  const list = [
    automation("work-hours", "Keep awake during work hours", "PreventSleep()", [{ type: "schedule", value: "* 8-17 * * 1-5" }], [{ type: "idle", value: 10000 }]),
    automation("battery", "Low battery warning", "ShowLowBatteryOsd()", [{ type: "interval", value: 30000 }], [{ type: "battery-percent-at-most", value: 15 }]),
    automation("night", "Start fake screensaver at night", "StartFakeScreensaver()", [{ type: "schedule", value: "0 23 * * *" }]),
  ];
  list[1].options!.conditionMode = "on-enter";
  list[2].enabled = false;
  if (scenario === "long") {
    list[0].name = "Keep the computer awake during a long work session with several applications and remote windows";
    list[0].action = "DismissMatchingWindows(ahk_exe ExampleApplicationWithAVeryLongName.exe, {Escape})";
  }
  if (scenario === "invalid") {
    list[0].enabled = false;
    list[0].triggers[0].value = "invalid schedule";
    list[0].validationErrors = ["Schedule must contain five fields."];
  }
  return list;
}

export function exampleRuntime(): AutomationRuntime {
  return { running: true, battery: { hasBattery: true, percent: 42, charging: false, powerSource: "battery" }, automations: {} };
}

export function exampleOpenWindows(): OpenWindow[] {
  return [
    { program: "notepad.exe", title: "Shopping list - Notepad", pattern: "exe:notepad.exe" },
    { program: "REAPER.exe", title: "Example song - REAPER", pattern: "exe:REAPER.exe" },
    { program: "Calculator", title: "Calculator", pattern: "title:Calculator" },
    { program: "explorer.exe", title: "Documents", pattern: "exe:explorer.exe" },
  ];
}

export function createSettingsDevData(scenario: BrowserScenario): SettingsState {
  const pages = pluginPages();
  const time = (seconds: number) => new Date(Date.UTC(2026, 11, 16, 9, 0, seconds)).toISOString().slice(11, 19);
  return {
    title: scenario === "save-error" ? "Haribol! - Browser preview (save errors)" : "Haribol! - Browser preview",
    theme: "light",
    generalPage: generalPage(),
    plugins: { available: [...PLUGIN_EXAMPLES.available, ...RUST_PAGES.map(page => page.id)], disabled: PLUGIN_EXAMPLES.disabled, pages, debugLevels: { WindowManager: 4 }, globalDebugLevel: 3 },
    hotkeys: [
      { hotKey: "^#!Backspace", action: "ReloadApp()" },
      { hotKey: "!CapsLock", action: "ToggleWorkspaceOverview()" },
      { hotKey: "F24", action: "SwitchWorkspace(1)", routed: true },
      { hotKey: "#!Up", action: "ToggleWindowOnTop()" },
      { hotKey: "^!+F12", action: "ShowAppInfo()" },
      { hotKey: "^XButton2", action: "EnterGestureMode(3, 4)", exclusions: { check: "auto", lists: ["NoRightClickGesture"], windows: [] } },
      { hotKey: "CapsLock & F6", action: "ToggleWindowOnTop()" },
      { hotKey: "^!MButton", action: "MinimizeWindow" },
    ],
    windowLists: [
      { name: "NoCtrlCHotkey", windows: ["class:ConsoleWindowClass", "exe:WindowsTerminal.exe"], usedBy: "Used by Text Locale Manager: it sends no Ctrl+C to these windows." },
      { name: "NoMoveResize", windows: ["class:Shell_TrayWnd", "class:Progman"], usedBy: "Used by Window Stash: it leaves these windows alone." },
      { name: "NoRightClickGesture", windows: ["exe:REAPER.exe"] },
      { name: "Desktop", windows: ["class:Progman", "class:WorkerW"], usedBy: "Built in: windows of Windows itself. They come with the app and cannot change.", builtIn: true },
      { name: "Taskbar", windows: ["class:Shell_TrayWnd", "class:Shell_SecondaryTrayWnd", "class:TaskListThumbnailWnd"], usedBy: "Built in: windows of Windows itself. They come with the app and cannot change.", builtIn: true },
    ],
    hasPrograms: true,
    defaultActionHotkeys: { ToggleWorkspaceOverview: ["!CapsLock"], ToggleWindowOnTop: ["#!Up"] },
    logs: [
      { id: 1, level: 3, time: time(0), text: "Haribol! started", source: "core" },
      { id: 2, level: 1, time: time(1), text: "Hotkey ^!+F12 has no plugin page; it stays on the Hotkeys page.", settingRef: { page: "hotkeys", hotKey: "^!+F12" } },
      { id: 3, level: 0, time: time(2), text: "Example error: the startup sound file was not found.", settingRef: { page: "general", key: "StartupSound" } },
      { id: 4, level: 4, time: time(3), text: "Debug: plugin pages were loaded." },
      { id: 5, level: 5, time: time(4), text: "Trace: hidden until the Trace level is chosen." },
    ],
  };
}
