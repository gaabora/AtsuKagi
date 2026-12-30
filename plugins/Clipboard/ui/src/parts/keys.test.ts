import { describe, expect, test } from "bun:test";
import type { ClipboardModel } from "../model/clipboard.svelte";
import { commandKey, handleClipKey, isCommand } from "./keys.ts";

// No DOM here: the key handler only asks if the target is a text field and if text is selected.
const globals = globalThis as Record<string, unknown>;
globals.HTMLInputElement ??= class {};
globals.window ??= { getSelection: () => null };

const press = (key: string, code: string, more: Partial<KeyboardEvent> = {}) => ({ key, code, ctrlKey: true, metaKey: false, altKey: false, shiftKey: false, target: null, ...more }) as unknown as KeyboardEvent;

function fakeModel() {
  const calls: string[] = [];
  const model = { query: "", selected: { id: "first" }, previewOpen: false, toggleFavorite: () => calls.push("favorite"), togglePinned: () => calls.push("pinned"), toggleKeepOpen: () => calls.push("keep open"), copy: () => calls.push("copy"), undoDelete: () => calls.push("undo"), pasteNumber: (number: number) => calls.push(`paste ${number}`) };
  return { model: model as unknown as ClipboardModel, calls };
}

describe("panel keys", () => {
  test("Ctrl+Z takes a delete back, but not while the search box has a text", () => {
    const { model, calls } = fakeModel();
    const targets = { focusSearch: () => {} };
    const search = new (globals.HTMLInputElement as new () => EventTarget)();
    expect(handleClipKey(model, press("я", "KeyZ"), targets)).toBe(true);
    expect(handleClipKey(model, press("z", "KeyZ", { target: search }), targets)).toBe(true);
    // With a text in the search box Ctrl+Z belongs to that text. Ctrl+Shift+Z is no undo.
    (model as unknown as { query: string }).query = "abc";
    expect(handleClipKey(model, press("z", "KeyZ", { target: search }), targets)).toBe(false);
    expect(handleClipKey(model, press("Z", "KeyZ", { shiftKey: true }), targets)).toBe(false);
    expect(calls).toEqual(["undo", "undo"]);
  });

  test("a shortcut letter comes from the place of the key, also in a Russian layout", () => {
    expect(commandKey(press("в", "KeyD"))).toBe("d");
    expect(commandKey(press("У", "KeyE"))).toBe("e");
    expect(commandKey(press("d", "KeyD"))).toBe("d");
  });

  test("Ctrl+D, Ctrl+T, Ctrl+P and Ctrl+C work in a Russian layout, each once", () => {
    const { model, calls } = fakeModel();
    const targets = { focusSearch: () => calls.push("search") };
    for (const [key, code] of [["в", "KeyD"], ["е", "KeyT"], ["з", "KeyP"], ["с", "KeyC"], ["а", "KeyF"], ["1", "Digit1"]]) expect(handleClipKey(model, press(key, code), targets)).toBe(true);
    expect(calls).toEqual(["favorite", "pinned", "keep open", "copy", "search", "paste 1"]);
  });

  test("AltGr (Ctrl+Alt) types a character and is no shortcut", () => {
    const { model, calls } = fakeModel();
    const altGr = press("đ", "KeyD", { altKey: true });
    expect(isCommand(altGr)).toBe(false);
    expect(handleClipKey(model, altGr, { focusSearch: () => calls.push("search") })).toBe(false);
    expect(calls).toEqual([]);
  });

  test("a letter without Ctrl is text for the search box", () => {
    const { model, calls } = fakeModel();
    expect(handleClipKey(model, press("в", "KeyD", { ctrlKey: false }), { focusSearch: () => calls.push("search") })).toBe(false);
    expect(calls).toEqual([]);
  });
});
