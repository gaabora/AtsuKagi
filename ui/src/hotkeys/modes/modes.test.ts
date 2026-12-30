import { describe, expect, test } from "bun:test";
import { keyWords, moveKey, normalKey } from "./modes";

const KEYS = [{ key: "E", action: "ToggleWindowMaximized" }, { key: "+m", action: "MinimizeOtherWindows" }, { key: "vkBE", action: "SwitchWorkspace(3)" }];

describe("a key of a mode moves", () => {
  test("to a free key, also on another layer", () => {
    expect(moveKey(KEYS, "e", "^R")).toEqual([{ key: "^R", action: "ToggleWindowMaximized" }, KEYS[1]!, KEYS[2]!]);
  });

  test("to a key with an action: both change places and no action is lost", () => {
    expect(moveKey(KEYS, "E", "+M").map(entry => `${entry.key} ${entry.action}`)).toEqual(["+M ToggleWindowMaximized", "E MinimizeOtherWindows", "vkBE SwitchWorkspace(3)"]);
  });

  test("not to itself and not from a free key", () => {
    expect(moveKey(KEYS, "E", "e")).toBe(KEYS);
    expect(moveKey(KEYS, "Q", "E")).toBe(KEYS);
  });

  test("the way back gives the same keys", () => {
    expect(moveKey(moveKey(KEYS, "+m", "E"), "E", "+m")).toEqual(KEYS);
  });

  test("a key has one text and words for the user", () => {
    expect(normalKey("!^E")).toBe(normalKey("^!e"));
    expect([keyWords("^+E"), keyWords("vkBE"), keyWords("F5")]).toEqual(["Ctrl + Shift + E", ".", "F5"]);
  });
});
