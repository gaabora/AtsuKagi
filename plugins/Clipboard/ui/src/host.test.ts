import { describe, expect, test } from "bun:test";
import { converted } from "./host.ts";

describe("answers of Haribol! to a copy", () => {
  test("a good copy names the entry", () => {
    expect(converted({ type: "copied", id: "c4" })).toEqual({ type: "copied", id: "c4" });
  });

  test("a failed copy names the entry and the problem", () => {
    expect(converted({ type: "copyFailed", id: "c4", problem: "another program holds the clipboard" })).toEqual({ type: "copyFailed", id: "c4", problem: "another program holds the clipboard" });
  });

  test("a message without fields gives empty texts, and an unknown type is left out", () => {
    expect(converted({ type: "copyFailed" })).toEqual({ type: "copyFailed", id: "", problem: "" });
    expect(converted({ type: "copiedTwice", id: "c4" })).toBeUndefined();
  });
});
