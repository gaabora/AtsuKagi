import { describe, expect, test } from "bun:test";
import { commandKey, isCommand } from "./commandKey";

describe("commandKey", () => {
  test("a letter or a digit comes from the place of the key, also in a Russian layout", () => {
    expect(commandKey({ key: "с", code: "KeyC" })).toBe("c");
    expect(commandKey({ key: "Л", code: "KeyK" })).toBe("k");
    expect(commandKey({ key: "k", code: "KeyK" })).toBe("k");
    expect(commandKey({ key: "!", code: "Digit1" })).toBe("1");
  });

  test("other keys come from event.key, and a missing code keeps the key", () => {
    expect(commandKey({ key: "Enter", code: "Enter" })).toBe("enter");
    expect(commandKey({ key: "F4", code: "F4" })).toBe("f4");
    expect(commandKey({ key: "k", code: "" })).toBe("k");
  });

  test("AltGr (Ctrl+Alt) is no command, Ctrl and Cmd are", () => {
    expect(isCommand({ ctrlKey: true, metaKey: false, altKey: true })).toBe(false);
    expect(isCommand({ ctrlKey: true, metaKey: false, altKey: false })).toBe(true);
    expect(isCommand({ ctrlKey: false, metaKey: true, altKey: false })).toBe(true);
    expect(isCommand({ ctrlKey: false, metaKey: false, altKey: false })).toBe(false);
  });
});
