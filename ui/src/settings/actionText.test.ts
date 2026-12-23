import { expect, test } from "bun:test";
import { actionArgumentsOf, actionNameOf, quoteValue, readArgument, splitArguments } from "./actionText";
import { actionChoiceFor, handlerWithChoice } from "./hotkeys";
import { dismissArguments } from "../automations/rules";

test("reads the name and the arguments of nested actions", () => {
  const text = 'IfThenElse(IsMouseOverWindowTitlebar, MinimizeWindow(window=cursor), Run("a, b"))';
  expect(actionNameOf(text)).toBe("IfThenElse");
  expect(splitArguments(actionArgumentsOf(text))).toEqual(["IsMouseOverWindowTitlebar", "MinimizeWindow(window=cursor)", 'Run("a, b")']);
  expect(actionArgumentsOf("PreventSleep()")).toBe("");
  expect(splitArguments("")).toEqual([]);
  expect(splitArguments(', "x)", ')).toEqual(["", '"x)"', ""]);
});

test("quotes are written and read back, and only known names count", () => {
  for (const value of ["", "plain", "a, b", 'say "hi"', "x=1", " space "]) expect(readArgument(splitArguments(quoteValue(value))[0]!, []).value).toBe(value);
  expect(readArgument("Fingers = 2", ["fingers"])).toEqual({ name: "fingers", value: "2" });
  expect(readArgument("other=2", ["fingers"])).toEqual({ name: "", value: "other=2" });
});

test("a command with a name is found, and the other arguments stay", () => {
  const choices = ["west", "back"];
  expect(actionChoiceFor("Navigate", "Navigate(direction=back, key=q)", choices, ["direction", "key"])).toEqual({ choices, selected: "back", suffix: ", key=q" });
  expect(actionChoiceFor("Navigate", "Navigate(key=q, direction=west)", choices, ["direction", "key"])).toEqual({ choices, selected: "west", suffix: ", key=q" });
  expect(actionChoiceFor("Navigate", "Navigate(key=q)", choices, ["direction", "key"])).toEqual({ choices, selected: "", suffix: ", key=q" });
  const choice = actionChoiceFor("Navigate", 'Navigate(back, "a, b")', choices, ["direction", "key"])!;
  expect(handlerWithChoice("Navigate", "west", choice.suffix)).toBe('Navigate(west, "a, b")');
});

test("the popup rule reads positions, names and quotes", () => {
  expect(dismissArguments("DismissMatchingWindows(, {Escape})")).toEqual(["", "{Escape}"]);
  expect(dismissArguments("DismissMatchingWindows(ahk_exe a.exe, )")).toEqual(["ahk_exe a.exe", ""]);
  expect(dismissArguments("DismissMatchingWindows(ahk_exe a.exe)")).toEqual(["ahk_exe a.exe", "{Escape}"]);
  expect(dismissArguments('DismissMatchingWindows(hotkey={Enter}, windowSelector="Save (1), copy")')).toEqual(["Save (1), copy", "{Enter}"]);
  expect(dismissArguments("PreventSleep()")).toBeNull();
});
