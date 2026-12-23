import { expect, test } from "bun:test";
import { searchEntries, searchSettings } from "./search";
import { filterLogs, normalizeLog } from "../logs/logs";
import type { SettingsState } from "../settings/types";

const state: SettingsState = {
  generalPage: { id: "general", sections: [{ id: "Keys", title: "Keys", fields: [{ key: "ReloadAppHotkey", label: "Reload App", control: "hotkey", value: "^#!Backspace" }] }] },
  plugins: {
    available: ["On", "Off"], disabled: ["Off"], debugLevels: {}, globalDebugLevel: 3,
    pages: [
      { id: "On", title: "On", enabled: true, sections: [], actions: [{ action: "ToggleWindowOnTop", label: "Toggle always on top" }] },
      { id: "Off", title: "Off", enabled: false, sections: [], actions: [{ action: "HiddenAction", label: "Hidden action" }] },
    ],
  },
};
const hotkeys = [{ hotKey: "#!Up", action: "ToggleWindowOnTop()" }, { hotKey: "F7", action: "HiddenAction()" }];

test("search never targets a disabled page, but assigned hotkeys stay on the Hotkeys page", () => {
  const entries = searchEntries(state, hotkeys);
  expect(entries.some(entry => entry.page === "plugin-Off")).toBe(false);
  expect(entries.find(entry => entry.hotkey === "F7")?.page).toBe("hotkeys");
});

test("word starts and readable or raw hotkeys find the target, exact keys first", () => {
  const entries = searchEntries(state, hotkeys);
  expect(searchSettings("tog alw", entries).results[0].action).toBe("ToggleWindowOnTop");
  expect(searchSettings("win alt up", entries).results[0].action).toBe("ToggleWindowOnTop");
  expect(searchSettings("^#!Backspace", entries).results[0].key).toBe("ReloadAppHotkey");
  expect(searchSettings("ctrl", entries).results.map(result => result.key)).toEqual(["ReloadAppHotkey"]);
  expect(searchSettings("nothing here", entries).total).toBe(0);
});

test("logs keep levels and setting targets and filter by level and text", () => {
  const lines = [{ id: 1, level: 0, time: "1", text: "Disk failed", settingRef: { page: "general", key: "X" } }, { id: 2, level: 5, time: "2", text: "trace disk" }].map(normalizeLog);
  expect(lines[0].settingRef).toEqual({ page: "general", key: "X" });
  expect(filterLogs(lines, new Set([0, 1, 2, 3, 4]), "DISK").map(line => line.id)).toEqual([1]);
});

test("the Exclusions page and its window lists can be found", () => {
  const entries = searchEntries({ ...state, windowLists: [{ name: "NoMoveResize", windows: ["class WorkerW"] }] }, hotkeys);
  expect(searchSettings("exclusions", entries).results[0]?.page).toBe("exclusions");
  expect(searchSettings("no move", entries).results[0]?.key).toBe("NoMoveResize");
});