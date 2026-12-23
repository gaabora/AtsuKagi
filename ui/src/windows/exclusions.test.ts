import { describe, expect, test } from "bun:test";
import { catalogLookup, type CatalogAction } from "../actions/actionForm";
import type { PluginAction, WindowExclusions } from "../settings/types";
import { SettingsStore } from "../settings/store.svelte";
import { createFakeBridge, sampleState } from "../../test/fake-bridge";
import { listNameProblem, listUsers, renameList } from "./lists";
import { addText, autoCheck, exclusionWords, makePattern, patternWords, prefixKeyNote, readExclusions, readPattern, sameExclusions } from "./exclusions";

const item = (action: PluginAction): CatalogAction => ({ key: action.action, label: action.action, group: "Test", action });
const lookup = catalogLookup([
  item({ action: "Plain", params: [] }),
  item({ action: "OnWindow", params: [{ key: "window", type: "window", default: "active" }] }),
  item({ action: "Drag", params: [], target: "cursor" }),
  item({ action: "SkipIfBlocklisted", params: [{ key: "blocklistName", type: "string" }, { key: "actionString", type: "action" }] }),
]);
const off = (windows: string[], lists: string[] = [], check: WindowExclusions["check"] = "auto"): WindowExclusions => ({ check, lists, windows });

describe("window patterns", () => {
  test("patterns are read and shown in words", () => {
    expect(readPattern("EXE: Reaper.exe")).toEqual({ kind: "exe", text: "Reaper.exe" });
    expect(readPattern("Notepad")).toEqual({ kind: "class", text: "Notepad" });
    expect(["exe:a.exe", "class:Notepad", "title:My notes", "path:Games"].map(patternWords)).toEqual(["a.exe", "class Notepad", "title \"My notes\"", "path \"Games\""]);
  });

  test("typed text becomes a pattern or gives a reason", () => {
    expect(makePattern("exe", " notepad ").pattern).toBe("exe:notepad.exe");
    expect(makePattern("exe", "\"C:\\Program Files\\App\\app.exe\"").pattern).toBe("exe:app.exe");
    expect(makePattern("exe", "my.app").pattern).toBe("exe:my.app");
    expect(makePattern("title", "one, two").pattern).toBe("title:one, two");
    expect(makePattern("title", "one, two", true).error).toContain("comma");
    for (const wrong of [makePattern("exe", "a*b"), makePattern("exe", "  "), makePattern("class", "")]) { expect(wrong.pattern).toBe(""); expect(wrong.error).not.toBe(""); }
  });

  test("a pattern is added once, case does not matter", () => {
    expect(addText(["exe:a.exe"], "exe:A.EXE")).toEqual(["exe:a.exe"]);
    expect(addText(["exe:a.exe"], "exe:b.exe")).toEqual(["exe:a.exe", "exe:b.exe"]);
  });
});

describe("exclusions of a hotkey", () => {
  test("the row names the windows and lists", () => {
    expect(exclusionWords(off(["exe:REAPER.exe"]))).toBe("Off in: REAPER.exe");
    expect(exclusionWords(off(["exe:a.exe", "title:x"], ["Games"]))).toBe("Off in: a.exe, title \"x\", list Games");
    expect(exclusionWords(off([]))).toBe("");
    expect(exclusionWords(undefined)).toBe("");
  });

  test("a check without windows is not a change", () => {
    expect(sameExclusions(undefined, off([], [], "either"))).toBe(true);
    expect(sameExclusions(off(["exe:a.exe"]), off(["exe:a.exe"], [], "either"))).toBe(false);
  });

  test("Auto is the window of the action, else the one for the keys", () => {
    expect(autoCheck("F24", "OnWindow(window=cursor)", lookup)).toBe("cursor");
    expect(autoCheck("XButton1", "OnWindow()", lookup)).toBe("active");
    expect(autoCheck("F24", "Drag", lookup)).toBe("cursor");
    expect(autoCheck("XButton1", "Plain()", lookup)).toBe("cursor");
    expect(autoCheck("#a", "Plain()", lookup)).toBe("active");
    expect(autoCheck("#a", "Unknown(", lookup)).toBe("active");
  });

  test("only A & B hotkeys get the note", () => {
    expect(prefixKeyNote("CapsLock & F6")).toContain("first key");
    expect(prefixKeyNote("^&")).toBe("");
    expect(prefixKeyNote("^!K")).toBe("");
  });

  test("a wrong shape from the host excludes nothing", () => {
    expect(readExclusions(undefined)).toBeUndefined();
    expect(readExclusions({ check: "auto", lists: [], windows: [] })).toBeUndefined();
    expect(readExclusions({ check: "wrong", lists: ["Games"] } as unknown as WindowExclusions)).toEqual(off([], ["Games"]));
  });
});

describe("shared lists", () => {
  test("the users of a list: exclusions and action texts, also nested", () => {
    const entries = [{ hotKey: "F1", action: "Plain()", exclusions: off([], ["Games"]) }, { hotKey: "F2", action: "SkipIfBlocklisted(Other, SkipIfBlocklisted(blocklistName=Games, actionString=Plain))" }, { hotKey: "F3", action: "Plain()", exclusions: off(["title:Games"]) }];
    expect(listUsers("Games", entries, lookup)).toEqual({ off: ["F1"], inAction: ["F2"] });
  });

  test("a name is free, short and simple", () => {
    const lists = [{ name: "Games", windows: [] }];
    expect(listNameProblem("My list 2", "", lists)).toBe("");
    expect(listNameProblem("GAMES", "Games", lists)).toBe("");
    for (const wrong of ["", "games", "a=b", "a,b", "[x]", "x".repeat(61)]) expect(listNameProblem(wrong, "", lists)).not.toBe("");
    const withBuiltIn = [...lists, { name: "Desktop", windows: [], builtIn: true }];
    for (const oldName of ["", "Games"]) expect(listNameProblem("desktop", oldName, withBuiltIn)).toBe("A built-in list has this name. Choose another name.");
  });

  test("a rename keeps the place, a deleted list goes away", () => {
    expect(renameList(off(["exe:a.exe"], ["A", "B", "C"]), "B", "New").lists).toEqual(["A", "New", "C"]);
    expect(renameList(off([], ["A"]), "A", "")).toEqual(off([]));
  });

  test("the store shows the lists and hotkeys of the reply, and keeps the old ones after a failure", async () => {
    let reply: Record<string, unknown> = { ok: true, windowLists: [{ name: "New", windows: [] }], hotkeys: [{ hotKey: "F1", action: "FirstAction()", exclusions: off([], ["New"]) }] };
    const store = new SettingsStore(createFakeBridge({ saveWindowList: async () => reply, deleteWindowList: async () => reply }));
    store.applyState({ ...sampleState(), windowLists: [{ name: "Old", windows: [] }] });
    expect((await store.saveWindowList("Old", "New", [])).ok).toBe(true);
    expect(store.state?.windowLists?.[0]?.name).toBe("New");
    expect(store.hotkeyEntries[0]?.exclusions?.lists).toEqual(["New"]);
    reply = { ok: false, error: "no" };
    expect(await store.deleteWindowList("New")).toEqual({ ok: false, error: "no" });
    expect(store.state?.windowLists?.length).toBe(1);
  });
});

describe("saving", () => {
  function setup(reply: Record<string, unknown> = { ok: true }) {
    const calls: unknown[][] = [];
    const record = (name: string) => async (...args: unknown[]) => { calls.push([name, ...args]); return reply; };
    const store = new SettingsStore(createFakeBridge({ saveHotkey: record("save"), addHotkey: record("add"), replaceHotkey: record("replace") }));
    store.applyState({ ...sampleState(), hotkeys: [{ hotKey: "F1", action: "FirstAction()", exclusions: off(["exe:a.exe"]) }, { hotKey: "F2", action: "Other()", exclusions: off(["exe:b.exe"]) }] });
    return { store, calls };
  }
  const entry = (store: SettingsStore, hotkey: string) => store.hotkeyEntries.find(item => item.hotKey === hotkey);

  test("the editor sends the windows with the action, and empty ones remove them", async () => {
    const { store, calls } = setup();
    await store.changeHotkeyAction("F1", "FirstAction()", off([], ["Games"], "either"));
    expect(calls[0]).toEqual(["save", "F1", "F1", "FirstAction()", true, off([], ["Games"], "either")]);
    expect(entry(store, "F1")?.exclusions).toEqual(off([], ["Games"], "either"));
    await store.changeHotkeyAction("F1", "FirstAction()", off([]));
    expect(entry(store, "F1")?.exclusions).toBeUndefined();
  });

  test("new keys take the windows with them", async () => {
    const { store, calls } = setup({ ok: true, routed: true });
    await store.applyActionHotkey("FirstAction", "F5", "F1", false, "FirstAction()");
    expect(calls[0]![5]).toBeUndefined();
    expect(entry(store, "F5")).toMatchObject({ exclusions: off(["exe:a.exe"]), routed: true });
  });

  test("taking the keys of another action drops the windows of that action", async () => {
    const { store } = setup();
    await store.applyActionHotkey("FirstAction", "F2", "F1", false, "FirstAction()", "F2");
    expect(store.hotkeyEntries.length).toBe(1);
    expect(entry(store, "F2")?.exclusions).toEqual(off(["exe:a.exe"]));
    const added = setup();
    await added.store.applyActionHotkey("Third", "F2", "", false, "Third()", "F2", true);
    expect(entry(added.store, "F2")?.exclusions).toBeUndefined();
  });

  test("a failed save keeps the old windows", async () => {
    const { store } = setup({ ok: false, error: "no" });
    expect((await store.changeHotkeyAction("F1", "FirstAction()", off([]))).ok).toBe(false);
    expect(entry(store, "F1")?.exclusions).toEqual(off(["exe:a.exe"]));
  });
});
