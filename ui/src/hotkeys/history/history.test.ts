import { describe, expect, test } from "bun:test";
import { entryWords, keyWord, mousePart, typedText } from "./history";

const entry = (keys: string[], rest = {}) => ({ id: 1, modifiers: [], keys, label: "", count: 1, ...rest });

describe("the key history", () => {
  test("an entry says its keys, its action and its count", () => {
    expect(entryWords(entry(["Enter"], { modifiers: ["Win"], label: "Toggle maximize", count: 2 }))).toBe("Win + Enter: Toggle maximize, 2 times");
    expect(entryWords(entry(["vkBE"], { modifiers: ["Ctrl", "Shift"] }))).toBe("Ctrl + Shift + .");
    expect(keyWord("Volume_Up")).toBe("Volume Up");
  });
  test("typed letters are one text", () => {
    expect(typedText(["H", "I", "Space", "1", "Numpad5"])).toBe("HI␣15");
  });
  test("only the mouse has a picture", () => {
    expect([mousePart("LButton"), mousePart("WheelDown"), mousePart("L")]).toEqual(["left", "down", null]);
  });
});
