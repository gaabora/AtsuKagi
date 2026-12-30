import { describe, expect, test } from "bun:test";
import { heldWord, hintModel, moreWords, type HostHintState } from "./keyHints";

const STATE: HostHintState = {
  type: "hints", view: "keyboard", held: ["LWin"], more: { LShift: 3, RShift: 3, RAlt: 2 },
  keys: [{ key: "vkBE", action: "SwitchWorkspace(3)" }, { key: "J", gives: "1" }, { key: "W", label: "Workspace up", group: "Workspaces" }, { key: "WheelUp", action: "ToggleWindowOnTop" }, { key: "PgUp", gives: "NumpadDot" }],
  actions: { SwitchWorkspace: { label: "Switch workspace", group: "Workspaces" }, ToggleWindowOnTop: { label: "Keep on top", group: "WindowManager" } },
};

describe("the key hints", () => {
  test("a key says its action, the key that it gives, or its own words", () => {
    const model = hintModel(STATE);
    expect(Object.fromEntries(Object.values(model.lit).map(key => [key.board, key.label]))).toEqual({ ".": "Switch workspace 3", J: "1", W: "Workspace up" });
    expect(model.lit["W"]!.color).toBe(model.lit["."]!.color);
    expect(model.groups.map(group => group.label)).toEqual(["Workspaces", "Gives another key", "Window Manager"]);
  });

  test("keys that are not on the board stay in a row of their own", () => {
    const others = hintModel(STATE).others!;
    expect(others.map(key => key.board)).toEqual(["WheelUp", "PgUp"]);
    expect(others[0]!.label).toBe("Keep on top");
    expect(others.every(key => !!key.cap)).toBe(true);
  });

  test("the name of a media key has no underscore", () => {
    expect(hintModel({ ...STATE, keys: [{ key: "K", gives: "Volume_Up" }] }).lit["K"]!.label).toBe("Volume Up");
  });

  test("the title has the held keys, and the right keys have their side", () => {
    expect(hintModel(STATE).trail).toEqual(["Win"]);
    expect(hintModel({ ...STATE, held: ["LCtrl", "RAlt"] }).trail).toEqual(["Ctrl + Right Alt"]);
    expect(heldWord("LShift")).toBe("Shift");
  });

  test("both sides with the same number are one entry", () => {
    expect(moreWords(STATE.more)).toEqual([{ word: "Shift", count: 3 }, { word: "Right Alt", count: 2 }]);
  });
});
