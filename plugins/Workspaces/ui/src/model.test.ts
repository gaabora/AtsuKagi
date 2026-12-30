import { expect, test } from "bun:test";
import { findPlace, findWindows, fitButtons, followDrag, framesOf, hintsFor, lastWindow, overlapsOf, placeLabels, segmentsOf, windowButtons, windowTools, workspaceToolsRect, type Item, type Settings, ruleEntry } from "./model.ts";

const cell = { workspace: 1, rect: { left: 0, top: 0, width: 584, height: 240 }, name: "", color: "", active: true };
const item = (id: number, left: number, width: number, more: Partial<Item> = {}): Item => ({ id, workspace: 1, title: "Title", rect: { left, top: 0, width, height: 200 }, minimized: false, pinned: false, full: false, framed: true, focused: false, labelled: true, covered: false, maximized: false, everywhere: false, app: "", ...more });
const settings: Settings = { middle: "close", shiftMiddle: "pin", quickKey: "LControl", stickyKey: "LShift", color: "#fff", pinned: "#acf", outline: true, buttons: [], options: [], menuOpen: "Click" };
const free = { ctrl: false, shift: false, alt: false, meta: false };
const onWindow = { kind: "window", id: 1, workspace: 1 } as const;
const texts = (...parameters: Parameters<typeof hintsFor>) => hintsFor(...parameters).map(hint => hint.text);

test("a label goes to the free place nearest to the middle", () => {
  const rect = { left: 0, top: 0, width: 400, height: 200 };
  expect(findPlace(rect, { width: 100, height: 40 }, [])).toMatchObject({ left: 150, top: 80 });
  expect(findPlace(rect, { width: 100, height: 40 }, [{ left: 120, top: 0, width: 280, height: 200 }])).toMatchObject({ left: 0, top: 80 });
  expect(findPlace(rect, { width: 100, height: 40 }, [rect])).toBeUndefined();
});

test("covered and minimized windows have their icon in the row, and windows that overlap share a plate", () => {
  const { places, groups } = placeLabels([cell], [item(1, 0, 350), item(2, 100, 200), item(3, 300, 100), item(4, 0, 100, { minimized: true })], () => ({ width: 120, height: 60 }));
  expect(places.get(1)?.iconOnly).toBe(false);
  // The minimized window overlaps nothing, so it has the plate of the other windows.
  expect(groups.map(group => group.ids)).toEqual([[4], [1, 2, 3]]);
  expect(groups[1]).toMatchObject({ ids: [1, 2, 3], rect: { left: 139 }, icons: [{ id: 1, left: 145 }, { id: 3, left: 221 }] });
  expect(places.get(2)).toEqual({ left: 183, top: 196, iconOnly: true, inRow: true });
  expect(places.get(3)?.iconOnly).toBe(true);
  expect(places.get(3)!.top).toBeLessThan(196);
  expect(places.get(4)).toEqual({ left: 33, top: 196, iconOnly: true, inRow: true });
});

test("windows that do not overlap share one plate with a copy of each icon", () => {
  const { places, groups } = placeLabels([cell], [item(1, 0, 200), item(2, 300, 200)], () => ({ width: 120, height: 60 }));
  expect(groups).toHaveLength(1);
  expect(groups[0]).toMatchObject({ ids: [1, 2], icons: [{ id: 1 }, { id: 2 }] });
  expect(places.get(1)?.inRow).toBeUndefined();
});

test("plates stay in the workspace and do not cover each other", () => {
  const items = [item(1, 0, 60), item(2, 10, 60), item(3, 80, 60), item(4, 90, 60), item(5, 330, 70), item(6, 340, 60)];
  const { groups } = placeLabels([cell], items, () => ({ width: 120, height: 60 }));
  const rects = groups.map(group => group.rect);
  expect(groups.map(group => group.ids)).toEqual([[1, 2], [3, 4], [5, 6]]);
  expect(rects[0]!.left).toBeGreaterThanOrEqual(0);
  expect(rects[1]!.left).toBeGreaterThan(rects[0]!.left + rects[0]!.width);
  expect(rects[2]!.left).toBeGreaterThan(rects[1]!.left + rects[1]!.width);
  expect(rects[2]!.left + rects[2]!.width).toBeLessThanOrEqual(cell.rect.width);
});

test("tiles do not overlap, and a window can join two sets", () => {
  expect(overlapsOf([item(1, 0, 101), item(2, 100, 100)])).toEqual([]);
  expect(overlapsOf([item(1, 0, 100), item(2, 150, 100), item(3, 80, 100), item(4, 300, 50)]).map(set => set.map(entry => entry.id))).toEqual([[1, 2, 3]]);
});

test("a label moves with its window during a drag", () => {
  const drag = { id: 1, resize: false, left: 500, top: 500, size: "", guides: [], rects: { 1: { left: 100, top: 50, width: 200, height: 200 } } };
  expect(followDrag(item(1, 0, 200), { left: 40, top: 80, iconOnly: false }, drag)).toEqual({ left: 140, top: 130, iconOnly: false });
  expect(followDrag(item(2, 0, 200), { left: 40, top: 80, iconOnly: false }, drag)).toEqual({ left: 40, top: 80, iconOnly: false });
});

test("a frame leaves out the higher windows of its workspace", () => {
  const items = [item(1, 0, 100), item(2, 50, 100), item(3, 60, 100, { workspace: 2 }), item(4, 300, 100)];
  expect(framesOf(items).map(frame => frame.above.length)).toEqual([0, 1, 0, 0]);
  const drag = { id: 4, resize: false, left: 0, top: 0, size: "", guides: [], rects: { 4: items[0]!.rect } };
  expect(framesOf(items, drag).map(frame => frame.above.length)).toEqual([1, 2, 1, 0]);
});

test("a workspace opens with its last active window, else with the top one", () => {
  const items = [item(1, 0, 10), item(2, 0, 10, { focused: true, minimized: true }), item(3, 0, 10, { workspace: 2, minimized: true }), item(4, 0, 10, { workspace: 2 })];
  expect(lastWindow(items, 1)?.id).toBe(2);
  expect(lastWindow(items, 2)?.id).toBe(4);
  expect(lastWindow(items, 3)).toBeUndefined();
});

test("a covered window that the map shows on top is not the one that gets the focus", () => expect(lastWindow([item(1, 0, 10, { covered: true }), item(2, 0, 10)], 1)?.id).toBe(2));

test("the search needs all words, in the title, the program or the name of the workspace", () => {
  const items = [item(1, 0, 10, { title: "Docs", app: "chrome.exe" }), item(2, 0, 10, { title: "Почта", app: "chrome.exe" }), item(3, 0, 10, { title: "docs part", labelled: false })];
  const found = (query: string) => findWindows(items, [{ ...cell, name: "Work" }], query).map(entry => entry.id);
  expect(found("chrome")).toEqual([1, 2]);
  expect(found("work ПОЧ")).toEqual([2]);
  expect(found("docs")).toEqual([1]);
  expect(found("  ")).toEqual([]);
});

test("the buttons of a window stay in the workspace and leave a small window free", () => {
  expect(windowTools(item(1, 0, 400), cell.rect, 5)).toEqual({ left: 246, top: 6, width: 148, height: 34 });
  // A window that hangs over the edge of its workspace has the row in its visible part.
  expect(windowTools(item(1, 400, 400), cell.rect, 5).left).toBe(430);
  // A row that does not fit starts at the left edge of the window: it does not cover the next window on the right.
  expect(windowTools(item(1, 100, 20), cell.rect, 1)).toMatchObject({ left: 100, top: 6 });
});

test("a pin has its own button only when it is on or the settings ask for it", () => {
  const wanted = ["close", "minimize", "maximize"];
  expect(windowButtons(item(1, 0, 400), wanted)).toEqual(["more", "minimize", "maximize", "close"]);
  expect(windowButtons(item(1, 0, 400, { pinned: true }), wanted)).toEqual(["more", "pin", "minimize", "maximize", "close"]);
  expect(windowButtons(item(1, 0, 400), [...wanted, "everywhere"])).toContain("everywhere");
});

test("the hints follow the held keys and the settings", () => {
  expect(texts(onWindow, free, settings)).toContain("Close");
  expect(texts({ ...onWindow, minimized: true }, free, settings)[0]).toBe("Restore");
  expect(texts(onWindow, { ...free, shift: true }, settings)).toEqual(expect.arrayContaining(["Keep on top", "Resize with neighbors"]));
  expect(texts(onWindow, { ...free, ctrl: true, shift: true }, settings)).toContain("Place, others make room");
  expect(texts(onWindow, free, { ...settings, middle: "none" })).not.toContain("Close");
  const drag = { id: 1, resize: true, left: 0, top: 0, size: "", guides: [], rects: {} };
  expect(texts({ kind: "none" }, free, settings, drag)).toEqual(["Quick position", "Resize neighbors too", "Cancel"]);
});

test("a small window keeps Close and the more menu, the smallest one only the more menu", () => {
  const all = ["more", "move", "pin", "minimize", "maximize", "close"];
  expect(fitButtons(item(1, 0, 400), cell.rect, all)).toEqual({ shown: all, hidden: [] });
  expect(fitButtons(item(1, 0, 100), cell.rect, all)).toEqual({ shown: ["more", "close"], hidden: ["move", "pin", "minimize", "maximize"] });
  expect(fitButtons(item(1, 0, 30), cell.rect, all).shown).toEqual(["more"]);
  // The decision depends only on the size, so the pointer on the toolbar changes nothing.
  expect(fitButtons(item(1, 0, 100), cell.rect, all)).toEqual(fitButtons(item(1, 0, 100), cell.rect, all));
});

test("the toolbar of a workspace is upright in the gap at its left, as high as the workspace", () => {
  expect(workspaceToolsRect({ ...cell, rect: { left: 100, top: 50, width: 400, height: 200 } })).toEqual({ left: 64, top: 50, width: 32, height: 200, bridge: "right" });
});

test("short choices become segments by the rule of the settings page: edges an icon, short words lower case, long text a dropdown", () => {
  const option = (values: string[], label = (value: string) => value) => ({ plugin: "Workspaces", key: "Key", label: "Key", type: "string", value: values[0]!, options: values.map(value => ({ value, label: label(value) })) });
  expect(segmentsOf(option(["left", "top", "right", "bottom"]))!.every(segment => segment.path)).toBe(true);
  expect(segmentsOf(option(["Auto", "Off"]))!.map(segment => segment.text)).toEqual(["auto", "off"]);
  expect(segmentsOf({ ...option(["Click", "Hover"]), options: [{ value: "Click", label: "On a click", short: "click" }, { value: "Hover", label: "Under the pointer", short: "hover" }] })!.map(segment => segment.text)).toEqual(["click", "hover"]);
  expect(segmentsOf(option(["a", "b"], value => `A very long label for the choice ${value}`))).toBeUndefined();
  expect(segmentsOf({ ...option([]), options: undefined })).toBeUndefined();
});
test("the fields of the rule card make one entry of a window list", () => {
  const fields = { program: "bun.exe", useProgram: true, className: "Window Class", useClass: false, title: "Rachana, debug", useTitle: true, expression: false };
  expect(ruleEntry(fields)).toBe("exe:bun.exe +title:Rachana  debug");
  expect(ruleEntry({ ...fields, expression: true, title: "^Rachana,$" })).toBe("exe:bun.exe +title~:^Rachana\\x2C$");
  expect(ruleEntry({ ...fields, useTitle: false, useClass: true })).toBe("exe:bun.exe +class:Window Class");
  expect(ruleEntry({ ...fields, useProgram: false, useTitle: false })).toBe("");
});