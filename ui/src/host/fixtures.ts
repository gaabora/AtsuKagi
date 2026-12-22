// Browser preview examples. They follow includes/ui/dev/fixtures.js and the General schema in includes/AKApp.ahk.
// These are UI examples only, not a second host validation implementation.
import type { FieldDescriptor, SettingsPageDescriptor, SettingsState, WorkspaceSettings } from "../settings/types";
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
    id: "general", title: "General", description: "", enabled: true, actions: [],
    sections: [
      { id: "General", title: "General", fields: [
        field("WelcomeMessage", "Welcome Message", "string", "text", "Haribol!", { description: "Message shown on app startup" }),
        field("DarkTheme", "Theme", "integer", "select", -1, { options: options([-1, "Auto (follow system)"], [0, "Light"], [1, "Dark"]) }),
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

function pluginPages(workspacesEnabled: boolean): SettingsPageDescriptor[] {
  return [
    { id: "Automations", title: "Automations", description: "Run actions on a schedule or when conditions match.", enabled: true, sections: [
      { id: "scheduler", title: "Scheduler", fields: [
        field("SchedulerEnabled", "Enable scheduler", "boolean", "switch", true),
        field("PollingIntervalMs", "Polling interval, ms", "integer", "number", 1000, { description: "Milliseconds between scheduler checks", validation: { min: 1000, max: 60000 } }),
      ] },
    ], actions: [
      { action: "PreventSleep", label: "Prevent sleep", description: "Keep the computer awake until the next check", category: "Power" },
      { action: "ShowTimeUntilSleep", label: "Show time until sleep", description: "Show how long until Windows sleeps", category: "Power" },
    ] },
    { id: "SyntheticWorkspaces", title: "Synthetic Workspaces", description: "Manage eight directional workspaces without changing Windows virtual desktops", enabled: workspacesEnabled, sections: [
      { id: "keyboard", title: "Keyboard", fields: [
        field("WorkspaceInputEnabled", "CapsLock workspace input", "boolean", "switch", true, { description: "Use CapsLock with physical WASD keys for workspaces." }),
        field("WorkspaceSwitchMode", "Workspace switch timing", "string", "select", "while-held", { options: options(["while-held", "After 100 ms"], ["on-release", "On CapsLock release"]) }),
      ] },
      { id: "overview", title: "Overview", fields: [
        field("OverviewConfirmKeys", "Extra overview confirm keys", "string", "text", "e", { description: "Enter always confirms. Leave empty for Enter only." }),
        field("OverviewBackKeys", "Extra overview back keys", "string", "text", "q", { description: "Escape always goes back. Do not use WASD or confirm keys." }),
        field("DimOtherMonitorsInOverview", "Dim other monitors in overview", "boolean", "switch", true),
      ] },
    ], actions: [
      { action: "ToggleSyntheticWorkspaceOverview", label: "Toggle synthetic workspace overview", description: "Open the overview, or close it with the same draft rules as Hide synthetic workspace overview", category: "Workspace Overview" },
      { action: "NavigateSyntheticWorkspaceOverview", label: "Navigate workspace overview", description: "Navigate inside an open overview. To open or close it, use Toggle synthetic workspace overview.", category: "Workspace Overview", firstArgChoices: ["north", "south", "west", "east", "confirm", "back"] },
      { action: "RestoreAllSyntheticWorkspaceWindows", label: "Restore all synthetic workspace windows", description: "Discard any open draft, restore window access, and stop workspace switching. Also available in the tray", category: "Recovery" },
    ] },
    { id: "WindowManager", title: "Window Manager", description: "Configure window-management behavior and action-related settings", enabled: true, sections: [
      { id: "window-highlights", title: "Window highlights", fields: [
        field("ActiveWindowBorderEnabled", "Highlight active window", "boolean", "checkbox", "1", { description: "Draw a border around the active window. Its previous border returns when focus changes" }),
        field("ActiveWindowBorderUseAccent", "Use Windows accent color", "boolean", "switch", true, { description: "Use the current Windows theme accent for the active window border" }),
        field("ActiveWindowBorderColor", "Custom active border color", "color", "color", "0x0078D7", { description: "Used when Use Windows accent color is off" }),
        field("WindowOnTopBorderColor", "On-Top Border Color", "color", "color", "0xAACCFF", { description: "Border color for always-on-top window highlight" }),
      ] },
      { id: "keys", title: "Keys", fields: [
        field("PinWindowHotkey", "Pin window key", "hotkey", "hotkey", "#!t", { description: "Plugin hotkey field example" }),
      ] },
    ], actions: [
      { action: "ToggleWindowOnTop", label: "Toggle always on top", description: "Keep the active window above other windows", category: "Windows" },
      { action: "CenterActiveWindow", label: "Center active window", description: "Move the active window to the center of its monitor", category: "Windows" },
    ] },
    { id: "WinDrag", title: "Win Drag", description: "Move and resize windows with a modifier key", enabled: true, sections: [
      { id: "overlay", title: "Overlay", fields: [
        field("OverlayColor", "Overlay color", "color", "color", "2080DD", { description: "Hex color for the drag frame overlay" }),
      ] },
    ], actions: [] },
    { id: "TextToSpeech", title: "Text To Speech", description: "Read selected text aloud", enabled: true, sections: [
      { id: "voice", title: "Voice", fields: [field("Rate", "Speech rate", "integer", "number", 0, { validation: { min: -10, max: 10 } })] },
    ], actions: [] },
    { id: "MetricsLogger", title: "Metrics Logger", description: "Write simple usage metrics", enabled: true, sections: [], actions: [] },
    { id: "SwapButtonsHandler", title: "Swap Buttons Handler", description: "Rules that swap or change keys and mouse buttons", enabled: true, sections: [], actions: [{ action: "ToggleSwapRules", label: "Turn key rules on or off", description: "Turn all Swap Buttons Handler rules off, or on again" }] },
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

export const EXAMPLE_ACTIONS = ["PreventSleep", "DismissMatchingWindows", "ShowLowBatteryOsd", "ShowTimeUntilSleep", "StartFakeScreensaver", "StopFakeScreensaver"];

export function exampleRuntime(): AutomationRuntime {
  return { running: true, battery: { hasBattery: true, percent: 42, charging: false, powerSource: "battery" }, automations: {} };
}

export function createSettingsDevData(scenario: BrowserScenario): SettingsState {
  const workspacesEnabled = scenario !== "workspaces-disabled";
  const pages = pluginPages(workspacesEnabled);
  const time = (seconds: number) => new Date(Date.UTC(2026, 11, 16, 9, 0, seconds)).toISOString().slice(11, 19);
  return {
    title: scenario === "save-error" ? "Haribol! - Browser preview (save errors)" : "Haribol! - Browser preview",
    theme: "light",
    generalPage: generalPage(),
    plugins: { available: pages.map(page => page.id), disabled: workspacesEnabled ? ["TextToSpeech"] : ["TextToSpeech", "SyntheticWorkspaces"], pages, debugLevels: { WindowManager: 4 }, globalDebugLevel: 3 },
    hotkeys: [
      { hotKey: "^#!Backspace", action: "ReloadApp()" },
      { hotKey: "^CapsLock", action: "ToggleSyntheticWorkspaceOverview()" },
      { hotKey: "F24", action: "NavigateSyntheticWorkspaceOverview(back,q)" },
      { hotKey: "#!Up", action: "ToggleWindowOnTop()" },
      { hotKey: "^!+F12", action: "ShowAppInfo()" },
    ],
    defaultActionHotkeys: { ToggleSyntheticWorkspaceOverview: ["^CapsLock"], ToggleWindowOnTop: ["#!Up"] },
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
