// Browser preview examples. They follow includes/ui/dev/fixtures.js and the General schema in includes/AKApp.ahk.
// These are UI examples only, not a second host validation implementation.
import PLUGIN_EXAMPLES from "./plugin-examples.json";
import type { FieldDescriptor, OpenWindow, PluginAction, SettingsPageDescriptor, SettingsState, WorkspaceSettings } from "../settings/types";
import type { Automation, AutomationRuntime } from "../automations/types";

type FieldExtra = Partial<FieldDescriptor>;

function field(key: string, label: string, type: string, control: string, value: FieldDescriptor["value"], extra: FieldExtra = {}): FieldDescriptor {
  return { key, label, type, control, value, default: value, ...extra };
}

function options(...entries: [string | number, string][]): FieldDescriptor["options"] {
  return entries.map(([value, label]) => ({ value, label }));
}

export const BROWSER_SCENARIOS = ["default", "empty", "long", "invalid", "save-error", "workspaces-disabled", "workspaces-error", "workspaces-loading"] as const;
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

/**
 * The plugin pages of the examples are the real descriptors from scripts/update-examples.ts (plugin-examples.json, values are defaults).
 * The old Synthetic Workspaces plugin is disabled in the app; its page stays for the workspaces-* scenarios of its panel.
 */
function pluginPages(workspacesEnabled: boolean): SettingsPageDescriptor[] {
  const pages = structuredClone(PLUGIN_EXAMPLES.pages) as unknown as SettingsPageDescriptor[];
  return [
    ...pages,
    { id: "SyntheticWorkspaces", title: "Synthetic Workspaces", description: "Manage eight directional workspaces without changing Windows virtual desktops", enabled: workspacesEnabled, sections: [
      { id: "keyboard", title: "Keyboard", fields: [
        field("WorkspaceInputEnabled", "CapsLock workspace input", "boolean", "switch", true, { description: "Use CapsLock with physical WASD keys for workspaces." }),
        field("WorkspaceSwitchMode", "Workspace switch timing", "string", "select", "while-held", { options: options(["while-held", "After 100 ms"], ["on-release", "On CapsLock release"]) }),
      ] },
      { id: "overview", title: "Overview", fields: [
        // Lists of single keys ("e, f"), shown with keyKind "keys" as its descriptor would ask for them.
        field("OverviewConfirmKeys", "Extra overview confirm keys", "string", "text", "e", { description: "Enter always confirms. Leave empty for Enter only.", keyKind: "keys" }),
        field("OverviewBackKeys", "Extra overview back keys", "string", "text", "q", { description: "Escape always goes back. Do not use WASD or confirm keys.", keyKind: "keys" }),
        field("DimOtherMonitorsInOverview", "Dim other monitors in overview", "boolean", "switch", true),
      ] },
    ], actions: [
      { action: "ToggleSyntheticWorkspaceOverview", label: "Toggle synthetic workspace overview", description: "Open the overview, or close it with the same draft rules as Hide synthetic workspace overview", category: "Workspace Overview" },
      { action: "NavigateSyntheticWorkspaceOverview", label: "Navigate workspace overview", description: "Navigate inside an open overview. To open or close it, use Toggle synthetic workspace overview.", category: "Workspace Overview", firstArgChoices: ["north", "south", "west", "east", "confirm", "back"] },
      { action: "RestoreAllSyntheticWorkspaceWindows", label: "Restore all synthetic workspace windows", description: "Discard any open draft, restore window access, and stop workspace switching. Also available in the tray", category: "Recovery" },
    ] },
  ];
}
const WORKSPACE_DEFAULTS: [string, string, string, string][] = [
  ["n", "⬆️", "Top", "#49A84A"], ["ne", "↗️", "Top Right", "#8DA63E"],
  ["e", "➡️", "Right", "#D48A33"], ["se", "↘️", "Bottom Right", "#D25B42"],
  ["s", "⬇️", "Bottom", "#C84C61"], ["sw", "↙️", "Bottom Left", "#8556B4"],
  ["w", "⬅️", "Left", "#3D70C4"], ["nw", "↖️", "Top Left", "#3F97A2"],
];

/** Workspace snapshot for a scenario. Running examples allow window actions; loading, error and disabled examples do not. */
export function workspaceSettings(scenario: BrowserScenario, enabled = scenario !== "workspaces-disabled"): WorkspaceSettings {
  const failed = scenario === "workspaces-error";
  const loading = scenario === "workspaces-loading";
  const running = enabled && !failed && !loading;
  return {
    enabled, loaded: running, running, switchingEnabled: running,
    status: !enabled ? "disabled" : failed ? "error" : loading ? "loading" : "running",
    message: !enabled ? "The plugin is disabled. Enable it on the Plugins page, then reload the browser example." : failed ? "The workspace engine could not start. Other plugins can still work." : loading ? "The app is loading plugins. Wait for startup to finish." : "Workspace switching is running.",
    error: failed ? "Example startup failure. No real windows were changed." : "",
    canEdit: enabled, canOpenOverview: running, canRestoreWindows: running,
    actionReason: running ? "" : loading ? "Wait for startup to finish before using window actions." : "Start the plugin before using window actions.",
    windowExclusions: running ? { "Tool windows": 3, "Hidden windows": 5 } : {},
    workspaces: WORKSPACE_DEFAULTS.map(([slot, badge, directionLabel, defaultColor], idx) => ({ id: `workspace-${idx + 1}`, slot, badge, directionLabel, defaultColor, customName: "", customColor: "", label: badge, color: defaultColor })),
  };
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
  // As in the app, the old Synthetic Workspaces plugin is off; the workspaces-* scenarios turn it on to show its panel.
  const workspacesEnabled = scenario.startsWith("workspaces-") && scenario !== "workspaces-disabled";
  const pages = pluginPages(workspacesEnabled);
  const time = (seconds: number) => new Date(Date.UTC(2026, 11, 16, 9, 0, seconds)).toISOString().slice(11, 19);
  return {
    title: scenario === "save-error" ? "Haribol! - Browser preview (save errors)" : "Haribol! - Browser preview",
    theme: "light",
    generalPage: generalPage(),
    plugins: { available: PLUGIN_EXAMPLES.available, disabled: PLUGIN_EXAMPLES.disabled.filter(id => !(workspacesEnabled && id === "SyntheticWorkspaces")), pages, debugLevels: { WindowManager: 4 }, globalDebugLevel: 3 },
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
    defaultActionHotkeys: { ToggleWorkspaceOverview: ["!CapsLock"], ToggleWindowOnTop: ["#!Up"] },
    logs: [
      { id: 1, level: 3, time: time(0), text: "Haribol! started", source: "core" },
      { id: 2, level: 1, time: time(1), text: "Hotkey ^!+F12 has no plugin page; it stays on the Hotkeys page.", settingRef: { page: "hotkeys", hotKey: "^!+F12" } },
      { id: 3, level: 0, time: time(2), text: "Example error: the startup sound file was not found.", settingRef: { page: "general", key: "StartupSound" } },
      { id: 4, level: 4, time: time(3), text: "Debug: plugin pages were loaded." },
      { id: 5, level: 5, time: time(4), text: "Trace: hidden until the Trace level is chosen." },
    ],
    syntheticWorkspaces: workspaceSettings(scenario, workspacesEnabled),
  };
}
