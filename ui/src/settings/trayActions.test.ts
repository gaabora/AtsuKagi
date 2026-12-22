import { expect, test } from "bun:test";
import { trayActionOptions, trayDropdownField, trayModifierOf } from "./trayActions";

const pages = [{ id: "WinDrag", title: "Win Drag", actions: [{ action: "ToggleGuides" }, { action: "Navigate", label: "Navigate", firstArgChoices: ["north", "back"] }] }];

test("the held key comes from the setting key", () => {
  expect(trayModifierOf("TrayClick")).toBe("");
  expect(trayModifierOf("TrayCtrlWheelUp")).toBe("Ctrl");
  expect(trayModifierOf("DarkTheme")).toBeNull();
});

test("options have fixed choices, plugin actions and one entry for each command", () => {
  const options = trayActionOptions(pages, "none");
  expect(options.slice(0, 3).map(option => option.value)).toEqual(["none", "settings", "overview"]);
  expect(options.slice(-3)).toEqual([
    { value: "ToggleGuides", label: "Win Drag: Toggle Guides" },
    { value: "Navigate(north)", label: "Win Drag: Navigate: north" },
    { value: "Navigate(back)", label: "Win Drag: Navigate: back" },
  ]);
});

test("a saved action with arguments stays, and an empty value is nothing", () => {
  expect(trayActionOptions(pages, "EnterGestureMode(1, 4)").at(-1)?.value).toBe("EnterGestureMode(1, 4)");
  expect(trayDropdownField({ key: "TrayClick", value: "", control: "tray-action" }, pages)).toMatchObject({ value: "none", control: "select" });
});
