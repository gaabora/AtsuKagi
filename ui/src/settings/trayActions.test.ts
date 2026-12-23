import { expect, test } from "bun:test";
import { actionCatalog, catalogLookup } from "../actions/actionForm";
import { trayActionOptions, trayChoice, trayModifierOf, trayValue } from "./trayActions";

const catalog = actionCatalog(undefined, [{ id: "WindowManager", title: "Window Manager", actions: [
  { action: "ToggleGuides" },
  { action: "GoToDesktop", label: "Go to desktop", params: [{ key: "desktopNumber", type: "integer", validation: { required: true } }] },
] }]);
const lookup = catalogLookup(catalog);

test("the held key comes from the setting key", () => {
  expect(trayModifierOf("TrayClick")).toBe("");
  expect(trayModifierOf("TrayCtrlWheelUp")).toBe("Ctrl");
  expect(trayModifierOf("DarkTheme")).toBeNull();
});

test("the list has the fixed choices and every action once", () => {
  const options = trayActionOptions(catalog, "none");
  expect(options.slice(0, 5).map(option => option.value)).toEqual(["none", "settings", "overview", "ReloadApp", "ToggleAppSuspend"]);
  expect(options.slice(5)).toEqual([{ value: "ToggleGuides", label: "Window Manager: Toggle Guides" }, { value: "GoToDesktop", label: "Window Manager: Go to desktop" }]);
});

test("a saved text finds its entry in the list, with or without values", () => {
  expect(trayChoice("GoToDesktop(desktopNumber=2)", lookup)).toBe("GoToDesktop");
  expect(trayChoice("GoToDesktop(2)", lookup)).toBe("GoToDesktop");
  expect(trayChoice("ToggleGuides", lookup)).toBe("ToggleGuides");
  expect(trayChoice("ReloadApp()", lookup)).toBe("ReloadApp");
  expect(trayValue({ key: "TrayClick", value: "" })).toBe("none");
});

test("a saved text that the form cannot show stays in the list as it is", () => {
  const choice = trayChoice("Unknown(1, 4)", lookup);
  expect(choice).toBe("Unknown(1, 4)");
  expect(trayActionOptions(catalog, choice).at(-1)).toEqual({ value: "Unknown(1, 4)", label: "Unknown(1, 4)" });
});
