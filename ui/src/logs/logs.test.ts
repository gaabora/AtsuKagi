import { expect, test } from "bun:test";
import { ALL_SOURCES, countNewer, filterLogs, formatLogLine, formatLogLines, isAtEnd, lastId, levelFilterFor, levelsUpTo, logSources, normalizeLogs, settingTarget, shortTime } from "./logs";

const lines = normalizeLogs([
  { id: 1, level: 0, time: "2026-12-20 10:00:01", text: "Disk failed", source: "core", settingRef: { page: "general", key: "StartupSound" } },
  { id: 2, level: 1, time: "2026-12-20 10:00:02", text: "Hotkey problem", source: "hotkeys" },
  { id: 3, level: 3, time: "2026-12-20 10:00:03", text: "Plugin loaded", source: "WinDrag" },
  { id: 4, level: 4, time: "2026-12-20 10:00:04", text: "Debug disk check" },
  { id: 5, level: 5, time: "2026-12-20 10:00:05", text: "Trace line", source: "core" },
]);

test("normalizeLogs gives unique keys for missing and repeated ids", () => {
  const keys = normalizeLogs([{ id: 7, text: "a" }, { id: 7, text: "b" }, { text: "c" }, "plain text"]).map(line => line.key);
  expect(new Set(keys).size).toBe(4);
  expect(keys[0]).toBe("7");
});

test("normalizeLogs keeps an empty source out", () => {
  expect(normalizeLogs([{ id: 1, text: "x", source: "" }])[0]!.source).toBeUndefined();
});

test("levelsUpTo includes all more important levels", () => {
  expect([...levelsUpTo(1)]).toEqual([0, 1]);
  expect([...levelsUpTo(4)]).toEqual([0, 1, 2, 3, 4]);
});

test("levelFilterFor maps host level lists to the nearest choice", () => {
  expect(levelFilterFor([0, 1])).toBe("1");
  expect(levelFilterFor([0, 1, 2])).toBe("3");
  expect(levelFilterFor([0])).toBe("0");
  expect(levelFilterFor([0, 5])).toBe("5");
  expect(levelFilterFor(["x"])).toBe("4");
});

test("filterLogs filters by level, source and text", () => {
  expect(filterLogs(lines, levelsUpTo(4), "").map(line => line.id)).toEqual([1, 2, 3, 4]);
  expect(filterLogs(lines, levelsUpTo(1), "").map(line => line.id)).toEqual([1, 2]);
  expect(filterLogs(lines, levelsUpTo(5), "", "core").map(line => line.id)).toEqual([1, 5]);
  expect(filterLogs(lines, levelsUpTo(5), "  DISK ").map(line => line.id)).toEqual([1, 4]);
  expect(filterLogs(lines, levelsUpTo(5), "windrag", ALL_SOURCES).map(line => line.id)).toEqual([3]);
  expect(filterLogs(lines, levelsUpTo(5), "disk", "hotkeys")).toEqual([]);
});

test("logSources lists each source once in name order", () => {
  expect(logSources(lines)).toEqual(["core", "hotkeys", "WinDrag"]);
});

test("shortTime removes the date only", () => {
  expect(shortTime("2026-12-20 14:03:09")).toBe("14:03:09");
  expect(shortTime("9:14:02 PM")).toBe("9:14:02 PM");
});

test("formatLogLine writes time, level, source and text", () => {
  expect(formatLogLine(lines[0]!)).toBe("2026-12-20 10:00:01 ERROR [core] Disk failed");
  expect(formatLogLine(lines[3]!)).toBe("2026-12-20 10:00:04 DEBUG Debug disk check");
  expect(formatLogLines(lines.slice(0, 2)).split("\n")).toHaveLength(2);
});

test("settingTarget needs a page", () => {
  expect(settingTarget({ page: "general", key: "StartupSound" })).toEqual({ page: "general", key: "StartupSound" });
  expect(settingTarget({ key: "StartupSound" })).toBeNull();
  expect(settingTarget(undefined)).toBeNull();
});

test("isAtEnd allows a small gap", () => {
  expect(isAtEnd(492, 500, 1000)).toBe(true);
  expect(isAtEnd(400, 500, 1000)).toBe(false);
});

test("countNewer and lastId use the ids", () => {
  expect(lastId(lines)).toBe(5);
  expect(countNewer(lines, 3)).toBe(2);
  expect(lastId([])).toBe(-1);
});
