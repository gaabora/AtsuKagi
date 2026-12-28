import { describe, expect, test } from "bun:test";
import { actionLabel, boardKey, configKey, fitScale, menuModel, normalMods, type HostMenuState } from "./menuModel";

const STATE: HostMenuState = {
  type: "mode", trail: ["Windows", "Send to"], view: "keyboard", layer: "", held: ["LAlt"],
  keys: [{ key: "e", mods: "", action: "ToggleWindowMaximized", next: "" }, { key: "vkBE", mods: "", action: "SwitchWorkspace(3)", next: "" }, { key: "W", mods: "", action: "EnterHotkeyMode(Windows.Sub)", next: "Sub" }, { key: "M", mods: "+", action: "MinimizeOtherWindows", next: "" }],
  actions: { ToggleWindowMaximized: { label: "Toggle maximize", group: "WindowManager" }, SwitchWorkspace: { label: "Switch workspace", group: "Workspaces" } },
};

describe("the menu of a hotkey mode", () => {
  test("keys of the config are keys of the board and back", () => {
    expect(boardKey("vkBE")).toBe(".");
    expect(boardKey("e")).toBe("E");
    expect(boardKey("F5")).toBe("F5");
    expect(configKey(";")).toBe("vkBA");
    expect(configKey("E")).toBe("E");
    expect(normalMods("#+!^")).toBe("^!+#");
  });

  test("the layer that is on is lit, the other layers are counted", () => {
    const model = menuModel(STATE);
    expect(Object.keys(model.lit).sort()).toEqual([".", "E", "W"]);
    expect(model.lit["."]!.label).toBe("Switch workspace 3");
    expect(model.lit["W"]!.next).toBe("Sub");
    expect(model.layers).toEqual({ "+": 1 });
    expect(model.canGoBack).toBe(true);
    expect(model.groups.map(group => group.id)).toEqual(["WindowManager", "Workspaces", "next"]);
    const shifted = menuModel({ ...STATE, layer: "+" });
    expect(Object.keys(shifted.lit)).toEqual(["M"]);
    expect(shifted.lit["M"]!.label).toBe("MinimizeOtherWindows");
  });

  test("a long value is not put into the name", () => {
    expect(actionLabel('RunCommand("C:\\Program Files\\App\\app.exe")', { RunCommand: { label: "Run", group: "" } })).toBe("Run");
    expect(actionLabel("SwitchWorkspace(index=2)", STATE.actions)).toBe("Switch workspace 2");
  });

  test("the menu gets smaller only when it does not fit", () => {
    expect(fitScale({ width: 1000, height: 400 }, { width: 2000, height: 1000 })).toBe(1);
    expect(fitScale({ width: 1000, height: 400 }, { width: 800, height: 1000 })).toBe(0.8);
    expect(fitScale({ width: 1000, height: 400 }, { width: 100, height: 100 })).toBe(0.45);
    expect(fitScale({ width: 1000, height: 400 })).toBe(1);
  });
});
