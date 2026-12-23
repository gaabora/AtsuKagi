// Test helpers: a host bridge whose methods succeed unless a test replaces them.
import type { HostBridge, HostResult } from "../src/host/HostBridge";
import type { SettingsState } from "../src/settings/types";

const ok = async (): Promise<HostResult> => ({ ok: true });

export function createFakeBridge(overrides: Partial<HostBridge> = {}): HostBridge {
  const base: HostBridge = {
    kind: "browser",
    saveGeneralSetting: ok, savePluginSetting: ok, togglePlugin: ok, setPluginDebugLevel: ok,
    getAutomations: async () => ({ ok: true, automations: [], availableActions: [], runtime: {} }),
    getMetricsHistory: async () => ({ ok: true, rows: [] }),
    getDriveVolumes: async () => ({ ok: true, disks: [], volumes: [] }),
    getSwapRules: async () => ({ ok: true, rules: [], paused: false, suspendHotkey: "^#!Esc" }),
    saveSwapRules: async rules => ({ ok: true, rules: rules.map(rule => ({ ...rule, errors: [], warnings: [] })) }),
    saveAutomations: ok, runAutomation: ok, testAutomationAction: ok, enableAutomation: ok, disableAutomation: ok, toggleAutomation: ok,
    showLowBatteryOsd: ok, showTimeUntilSleep: ok,
    saveSyntheticWorkspaceAppearance: ok, resetSyntheticWorkspaceAppearance: ok, runSyntheticWorkspaceSettingsAction: ok,
    saveHotkey: ok, addHotkey: ok, removeHotkey: ok, replaceHotkey: ok, setCloseGuard: async () => {}, checkAction: ok,
    getOpenWindows: async () => ({ ok: true, windows: [] }), saveWindowList: ok, deleteWindowList: ok,
    getThemeFiles: async () => ({ ok: true, themes: [] }), saveThemeFile: ok, deleteThemeFile: ok, saveOwnTheme: ok,
    startHotkeyRecording: async () => ({ ok: false, success: false, error: "Not in tests." }),
    stopHotkeyRecording: ok,
    clearLogs: async () => {}, setLogPageActive: async () => {}, closeSettings: async () => {}, minimize: async () => {},
    browseForFile: async (path = "") => path, openDevTools: async () => true,
  };
  return { ...base, ...overrides };
}

export function sampleState(): SettingsState {
  return {
    title: "Test",
    theme: "light",
    generalPage: { id: "general", sections: [{ id: "General", title: "General", fields: [{ key: "WelcomeMessage", label: "Welcome", control: "text", value: "Haribol!", default: "Haribol!" }] }] },
    plugins: {
      available: ["First", "Second"], disabled: [], debugLevels: {}, globalDebugLevel: 3,
      pages: [
        { id: "First", title: "First", enabled: true, sections: [{ id: "main", title: "Main", fields: [{ key: "Option", control: "number", value: 1, default: 1 }] }], actions: [{ action: "FirstAction", label: "First action" }] },
        { id: "Second", title: "Second", enabled: true, sections: [], actions: [] },
      ],
    },
    hotkeys: [{ hotKey: "F1", action: "FirstAction()" }],
    defaultActionHotkeys: {},
    logs: [],
  };
}
