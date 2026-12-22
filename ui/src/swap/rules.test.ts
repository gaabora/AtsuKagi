import { expect, test } from "bun:test";
import { checkRules, hotkeyKey, keyId, parseApps, rulesValid, type SwapRule } from "./rules";

const rule = (from: string, to: string, mode: SwapRule["mode"] = "swap", apps: string[] = [], enabled = true): SwapRule => ({ from, to, mode, apps, enabled });
const errorsOf = (rules: ReturnType<typeof checkRules>, idx: number) => rules[idx]!.errors.join(" | ");

test("key names mean the same key", () => {
  expect(keyId("a")).toBe(keyId("A"));
  expect(keyId("a")).toBe(keyId("vk41"));
  expect(keyId("xbutton1")).toBe("XButton1");
  expect(keyId("NumpadEnd")).not.toBe(keyId("End"));
  expect(keyId("NoSuchKey")).toBe("");
  expect(hotkeyKey("^#!Esc")).toBe("Esc");
  expect(hotkeyKey("~*XButton2 up")).toBe("XButton2");
  expect(hotkeyKey("CapsLock & a")).toBe("");
  expect(parseApps("Chrome.exe, code.exe;chrome.exe")).toEqual(["chrome.exe", "code.exe"]);
});

test("errors explain the problem", () => {
  const rules = checkRules([rule("XButton1", "XButton1"), rule("LCtrl", "CapsLock"), rule("", "F13"), rule("F14", "NoSuchKey"), rule("F15", "F16", "remap", ["c:\\apps\\chrome.exe"])]);
  expect(errorsOf(rules, 0)).toContain("itself");
  expect(errorsOf(rules, 1)).toContain("Ctrl, Shift, Alt and Win");
  expect(errorsOf(rules, 2)).toContain("Choose the key");
  expect(errorsOf(rules, 3)).toContain("not a key name");
  expect(errorsOf(rules, 4)).toContain("program file name");
  expect(rulesValid(rules)).toBe(false);
});

test("the left button is never lost", () => {
  const rules = checkRules([rule("LButton", "XButton1", "remap"), rule("XButton2", "LButton"), rule("LButton", "RButton"), rule("XButton1", "LButton", "remap")]);
  expect(errorsOf(rules, 0)).toContain("left button");
  expect(errorsOf(rules, 1)).toContain("left button");
  expect(errorsOf(rules, 2)).toBe("");
  expect(errorsOf(rules, 3)).toBe("");
  expect(errorsOf(checkRules([rule("LButton", "RButton")], [], ""), 0)).toContain("Suspend App");
  const protectedKey = checkRules([rule("Esc", "F13"), rule("F13", "Esc", "remap")], [], "^#!Esc");
  expect(errorsOf(protectedKey, 0)).toContain("Suspend App");
  expect(errorsOf(protectedKey, 1)).toBe("");
});

test("conflicts and loops are refused, chains and one swap are fine", () => {
  expect(errorsOf(checkRules([rule("XButton1", "XButton2"), rule("XButton1", "F13", "remap")]), 1)).toContain("already changed by rule 1");
  expect(rulesValid(checkRules([rule("XButton1", "XButton2", "swap", ["chrome.exe"]), rule("XButton1", "F13", "remap", ["code.exe"])]))).toBe(true);
  expect(errorsOf(checkRules([rule("XButton1", "XButton2", "swap", ["chrome.exe"]), rule("XButton1", "F13", "remap")]), 1)).toContain("already changed");
  const circle = checkRules([rule("F13", "F14", "remap"), rule("F14", "F15", "remap"), rule("F15", "F13", "remap")]);
  expect([0, 1, 2].every(idx => errorsOf(circle, idx).includes("loop"))).toBe(true);
  expect(errorsOf(checkRules([rule("F13", "F14", "remap"), rule("F14", "F13", "remap")]), 0)).toContain("Use one swap rule");
  expect(rulesValid(checkRules([rule("F13", "F14", "remap"), rule("F14", "F15", "remap")]))).toBe(true);
  expect(rulesValid(checkRules([rule("XButton1", "XButton2")]))).toBe(true);
  expect(rulesValid(checkRules([rule("XButton1", "XButton2"), rule("XButton1", "F13", "remap", [], false)]))).toBe(true);
});

test("warnings for hotkeys on changed keys", () => {
  const rules = checkRules([rule("XButton1", "XButton2"), rule("F13", "F15", "remap")], [
    { hotKey: "XButton1", action: "RemapKeyTo(Backspace)" },
    { hotKey: "F13", action: "ShowInfo(hi)" },
    { hotKey: "CapsLock & XButton2", action: "DoNothing()" },
  ]);
  expect(rules[0]!.warnings.join(" ")).toContain("RemapKeyTo(Backspace)");
  expect(rules[0]!.warnings.join(" ")).toContain("Combinations with &");
  expect(rules[1]!.warnings.join(" ")).toContain("stops working");
  expect(rulesValid(rules)).toBe(true);
});
