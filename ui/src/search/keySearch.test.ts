import { expect, test } from "bun:test";
import { KeyMatch, matchHotkey, pressedText, searchByKeys, type PressedKeys } from "./keySearch";
import type { SearchEntry } from "./search";

const pressed = (modifiers: string[], key: string): PressedKeys => ({ modifiers: new Set(modifiers) as PressedKeys["modifiers"], key });
const entry = (title: string, ...keys: string[]): SearchEntry => ({ page: "hotkeys", title, description: "", path: "Hotkeys", keys });

test("the exact combination matches first, then the same key with other modifiers", () => {
  expect(matchHotkey(pressed(["Ctrl", "Alt"], "k"), "^!k")).toBe(KeyMatch.Exact);
  expect(matchHotkey(pressed(["Ctrl", "Alt"], "k"), "!^K")).toBe(KeyMatch.Exact);
  expect(matchHotkey(pressed(["Ctrl"], "k"), "^!k")).toBe(KeyMatch.OtherModifiers);
  expect(matchHotkey(pressed(["Ctrl"], "j"), "^!k")).toBe(0);
});

test("side modifiers count as the generic modifier", () => {
  expect(matchHotkey(pressed(["Ctrl"], "Up"), "<^Up")).toBe(KeyMatch.Exact);
});

test("the first key of an a & b hotkey and modifiers alone are partial matches", () => {
  expect(matchHotkey(pressed([], "CapsLock"), "CapsLock & w")).toBe(KeyMatch.Partial);
  expect(matchHotkey(pressed(["Win"], ""), "#!Up")).toBe(KeyMatch.Partial);
  expect(matchHotkey(pressed(["Win", "Ctrl"], ""), "#!Up")).toBe(0);
  // A modifier as the key: Alt then Shift.
  expect(matchHotkey(pressed(["Alt", "Shift"], ""), "*~!Shift")).toBe(KeyMatch.Exact);
});

test("results are ordered by match, then by title, one per entry", () => {
  const results = searchByKeys(pressed(["Ctrl", "Alt"], "k"), [entry("Zeta", "^k"), entry("Alpha", "+k"), entry("Exact", "^!k", "^k"), entry("None", "^j")]);
  expect(results.map(result => result.title)).toEqual(["Exact", "Alpha", "Zeta"]);
  expect(results[0]!.matchedHotkey).toBe("^!k");
});

test("the pressed keys read as text", () => {
  expect(pressedText(pressed(["Alt", "Ctrl"], "k"))).toBe("Ctrl + Alt + K");
  expect(pressedText(pressed(["Win"], ""))).toBe("Win");
});
