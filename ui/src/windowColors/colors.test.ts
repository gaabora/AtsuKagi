import { expect, test } from "bun:test";
import { pickProblem, programName, readRows, type WindowColorRow } from "./colors";
import { searchEntries, searchSettings } from "../search/search";

const row = (fields: Partial<WindowColorRow>): WindowColorRow => ({ program: "code.exe", title: "", hasWindow: true, canPick: true, source: "auto", color: "#3A96DD", icon: "", ...fields });

test("host rows are cleaned and sorted, and wrong values are dropped", () => {
  const rows = readRows({ ok: true, programs: [
    row({ program: "Zed.EXE", source: "picked", color: "#a1b2c3" }),
    row({ program: "code.exe", source: "nonsense" as never, color: "red", icon: "javascript:alert(1)" }),
    row({ program: "" }),
  ] });
  expect(rows.map(item => item.program)).toEqual(["code.exe", "zed.exe"]);
  expect(rows[0]).toMatchObject({ source: "auto", color: "", icon: "" });
  expect(rows[1]).toMatchObject({ source: "picked", color: "#A1B2C3" });
  expect(readRows({ ok: false, error: "x" })).toEqual([]);
});

test("From window needs a window that is not minimized", () => {
  expect(pickProblem(row({}))).toBe("");
  expect(pickProblem(row({ hasWindow: false, canPick: false }))).toBe("No window of code.exe is open.");
  expect(pickProblem(row({ canPick: false }))).toMatch(/minimized/);
});

test("a typed program name follows the rules of window-colors.ini", () => {
  expect(programName(" exe:Obsidian.EXE ")).toEqual({ program: "obsidian.exe", error: "" });
  for (const text of ["", "a=b.exe", "c:\\x.exe", "a/b.exe"]) expect(programName(text).error).not.toBe("");
});

test("the Window colors page and its programs can be found", () => {
  const entries = searchEntries(null, [], [row({ program: "firefox.exe", source: "picked", color: "#C13584" })]);
  expect(searchSettings("window colors", entries).results[0]?.page).toBe("window-colors");
  expect(searchSettings("firefox", entries).results[0]?.key).toBe("firefox.exe");
  expect(searchEntries(null, []).some(entry => entry.key === "firefox.exe")).toBe(false);
});
