import { expect, test } from "bun:test";
import EXAMPLES from "../host/plugin-examples.json";
import type { PluginAction, SettingsPageDescriptor } from "../settings/types";
import { actionForKeys, automaticWindow } from "../hotkeys/automaticWindow";
import { actionCatalog, actionWords, catalogLookup, formField, isChanged, missingParameters, nestedChoices, nestedProblems, newActionText, readAction, switchWindow, withValue, writeAction } from "./actionForm";

const catalog = actionCatalog({ id: "general", actions: EXAMPLES.generalActions as unknown as PluginAction[] }, EXAMPLES.pages as unknown as SettingsPageDescriptor[]);
const lookup = catalogLookup(catalog);
const param = (action: string, key: string) => lookup(action)!.params!.find(entry => entry.key === key)!;

test("a changed value is written with its name, and defaults are left out", () => {
  let text = withValue("EnterGestureMode(1, 4)", lookup, "fingers", "3");
  expect(text).toBe("EnterGestureMode(fingers=3, movingThreshold=4)");
  text = withValue(text, lookup, "movingThreshold", "0");
  expect(text).toBe("EnterGestureMode(fingers=3)");
  expect(withValue(text, lookup, "fingers", undefined)).toBe("EnterGestureMode()");
});

test("commas, quotes and an empty text stay in text values", () => {
  for (const value of ['notepad.exe "C:\\my file.txt"', "a, b", "x=1", "(", " space "]) {
    const text = withValue("Run()", lookup, "cmdLine", value);
    expect(readAction(text, lookup)!.values.get("cmdLine")).toBe(value);
  }
  expect(withValue("Run(calc.exe)", lookup, "cmdLine", "")).toBe("Run()");
  expect(withValue("ShowInfo(hello, title)", lookup, "title", "")).toBe("ShowInfo(text=hello)");
});

test("deeper nested actions stay as they are", () => {
  const deep = "SkipIfBlocklisted(NoMove, IfThenElse(IsMouseOverTaskbar, A(1, B(2)), CloseWindow(window=cursor)))";
  const outer = `EnterGestureMode(runIfNoMove=${deep})`;
  expect(withValue(outer, lookup, "fingers", "2")).toBe(`EnterGestureMode(fingers=2, runIfNoMove=${deep})`);
  const nested = withValue(deep, lookup, "blocklistName", "Other");
  expect(nested).toBe("SkipIfBlocklisted(blocklistName=Other, actionString=IfThenElse(IsMouseOverTaskbar, A(1, B(2)), CloseWindow(window=cursor)))");
  expect(withValue(outer, lookup, "runIfNoMove", nested)).toBe(`EnterGestureMode(runIfNoMove=${nested})`);
  expect(readAction(withValue("EnterGestureMode()", lookup, "runIfNoMove", "Broken(("), lookup)!.values.get("runIfNoMove")).toBe("Broken((");
});

test("a text that the form cannot show is not read", () => {
  for (const text of ["", "Unknown(1)", "EnterGestureMode(1, 2, A, 4)", "EnterGestureMode(speed=2)", "EnterGestureMode(fingers=1, 2)", "EnterGestureMode(1, fingers=2)", "EnterGestureMode(1"]) expect(readAction(text, lookup)).toBeNull();
  expect(readAction("ToggleWindowOnTop", lookup)!.values.size).toBe(0);
  expect(withValue("Unknown(1)", lookup, "a", "b")).toBe("Unknown(1)");
});

test("an action with only a command list gets one field", () => {
  const command: PluginAction = { action: "Navigate", firstArgChoices: ["north", "back"] };
  expect(writeAction(command, new Map([["", "back"]]))).toBe("Navigate(back)");
  expect(readAction("Navigate(north)", () => command)!.values.get("")).toBe("north");
});

test("missing values of nested actions have a path", () => {
  expect(missingParameters("GoToDesktop()", lookup).map(problem => problem.path)).toEqual(["desktopNumber"]);
  const problems = missingParameters("EnterGestureMode(runIfNoMove=GoToDesktop())", lookup);
  expect(problems.map(problem => problem.path)).toEqual(["runIfNoMove.desktopNumber"]);
  expect(nestedProblems(problems, "runIfNoMove").map(problem => problem.path)).toEqual(["desktopNumber"]);
  expect(missingParameters("ToggleWindowOnTop", lookup)).toEqual([]);
});

test("mouse buttons and the wheel give the window under the cursor", () => {
  for (const hotkey of ["MButton", "^!LButton", "*~RButton", "XButton1 & a", "CapsLock & WheelDown", "#WheelUp", "XButton2 up", "<^>!XButton1", "vk04"]) expect(automaticWindow(hotkey)).toBe("cursor");
  for (const hotkey of ["", "F24", "#!Up", "CapsLock & w", "vk41", "1Joy2", "^!m"]) expect(automaticWindow(hotkey)).toBe("active");
});

test("the window follows the keys only when it was the automatic choice", () => {
  expect(newActionText("MinimizeWindow", lookup, "cursor")).toBe("MinimizeWindow(window=cursor)");
  expect(newActionText("MinimizeWindow", lookup, "active")).toBe("MinimizeWindow()");
  expect(newActionText("GoToPrevDesktop", lookup, "cursor")).toBe("GoToPrevDesktop()");
  expect(actionForKeys("MinimizeWindow", lookup, "F1", "MButton")).toBe("MinimizeWindow(window=cursor)");
  expect(actionForKeys("MinimizeWindow(window=cursor)", lookup, "MButton", "F1")).toBe("MinimizeWindow()");
  // Chosen by the user against the automatic choice: it stays.
  expect(actionForKeys("MinimizeWindow(window=cursor)", lookup, "F1", "MButton")).toBe("MinimizeWindow(window=cursor)");
  expect(actionForKeys("MinimizeWindow", lookup, "MButton", "F1")).toBe("MinimizeWindow");
  expect(actionForKeys("MinimizeWindow", lookup, "MButton", "WheelUp")).toBe("MinimizeWindow");
  expect(actionForKeys("Unknown(1)", lookup, "F1", "MButton")).toBe("Unknown(1)");
  expect(switchWindow("IfThenElse(IsMouseOverWindowTitlebar, MinimizeWindow, GoToPrevDesktop)", lookup, "active", "cursor")).toBe("IfThenElse(IfActionString=IsMouseOverWindowTitlebar, ThenActionString=MinimizeWindow(window=cursor), ElseActionString=GoToPrevDesktop)");
});

test("the row text names values that are not defaults", () => {
  expect(actionWords("EnterGestureMode(3, 4)", lookup)).toBe("3 fingers, starts after 4 px");
  expect(actionWords("EnterGestureMode(1, 4, ShowWindowInfo(window=cursor))", lookup)).toMatch(/^starts after 4 px, a click runs .+ \(under the cursor\)$/);
  expect(actionWords("CloseWindow(window=cursor)", lookup, true)).toBe("under the cursor");
  expect(actionWords("CloseWindow", lookup, true)).toBe("active window");
  expect(actionWords("CloseWindow", lookup)).toBe("");
  expect(actionWords("GoToDesktop(3)", lookup)).toBe("desktop 3");
  expect(actionWords("RemapKeyTo(XButton1)", lookup)).toBe("sends Mouse Button 4");
  expect(actionWords("Run(\"a.exe $& 1\")", lookup)).toBe("a.exe $& 1");
  expect(actionWords("Unknown(1, 2)", lookup)).toBe("1, 2");
});

test("a named default shows as its name, and Reset is offered only for another value", () => {
  const color = param("ToggleWindowOnTop", "BorderColor");
  expect(formField(color, "-1").value).toBe("");
  expect(formField(color, "0xFF0000").value).toBe("0xFF0000");
  const read = readAction("ToggleWindowOnTop(BorderColor=0xFF0000, window=active)", lookup)!;
  expect(isChanged(read, color)).toBe(true);
  expect(isChanged(read, param("ToggleWindowOnTop", "window"))).toBe(false);
  const layout = { ...param("SwitchKeyboardLayout", "layoutNameOrId"), control: "select", options: [{ value: "ENG", label: "English" }] };
  expect(formField(layout, "").options?.map(option => option.label)).toEqual(["Next layout", "English"]);
});

test("conditions come first only for a condition", () => {
  expect(nestedChoices(catalog, param("IfThenElse", "IfActionString"))[0]!.key).toStartWith("Is");
  expect(nestedChoices(catalog, param("IfThenElse", "ThenActionString"))[0]!.key).toBe(catalog[0]!.key);
});
