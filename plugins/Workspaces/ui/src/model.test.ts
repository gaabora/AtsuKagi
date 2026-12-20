import { expect, test } from "bun:test";
import { activeWindows, findPlace, followDrag, framesOf, hintsFor, placeLabels, type Item, type Settings } from "./model.ts";

const cell = { workspace: 1, rect: { left: 0, top: 0, width: 400, height: 240 }, name: "", color: "", active: true };
const item = (id: number, left: number, width: number, more: Partial<Item> = {}): Item => ({ id, workspace: 1, title: "Title", rect: { left, top: 0, width, height: 200 }, minimized: false, pinned: false, focused: false, labelled: true, ...more });
const settings: Settings = { middle: "close", shiftMiddle: "pin", quickKey: "LControl", stickyKey: "LShift", color: "#fff" };
const free = { ctrl: false, shift: false, alt: false, meta: false };
const onWindow = { kind: "window", id: 1, workspace: 1 } as const;
const texts = (...parameters: Parameters<typeof hintsFor>) => hintsFor(...parameters).map(hint => hint.text);

test("a label goes to the free place nearest to the middle", () => {
  const rect = { left: 0, top: 0, width: 400, height: 200 };
  expect(findPlace(rect, { width: 100, height: 40 }, [])).toMatchObject({ left: 150, top: 80 });
  expect(findPlace(rect, { width: 100, height: 40 }, [{ left: 120, top: 0, width: 280, height: 200 }])).toMatchObject({ left: 0, top: 80 });
  expect(findPlace(rect, { width: 100, height: 40 }, [rect])).toBeUndefined();
});

test("covered and minimized windows have their icon in the row", () => {
  const places = placeLabels([cell], [item(1, 0, 350), item(2, 100, 200), item(3, 300, 100), item(4, 0, 100, { minimized: true })], () => ({ width: 120, height: 60 }));
  expect(places.get(1)?.iconOnly).toBe(false);
  expect(places.get(2)).toEqual({ left: 8, top: 196, iconOnly: true });
  expect(places.get(3)?.iconOnly).toBe(true);
  expect(places.get(3)!.top).toBeLessThan(196);
  expect(places.get(4)).toEqual({ left: 46, top: 196, iconOnly: true });
});

test("a label moves with its window during a drag", () => {
  const drag = { id: 1, resize: false, left: 500, top: 500, size: "", guides: [], rects: { 1: { left: 100, top: 50, width: 200, height: 200 } } };
  expect(followDrag(item(1, 0, 200), { left: 40, top: 80, iconOnly: false }, drag)).toEqual({ left: 140, top: 130, iconOnly: false });
  expect(followDrag(item(1, 0, 200), { left: 8, top: 196, iconOnly: true }, drag)).toEqual({ left: 184, top: 134, iconOnly: true });
  expect(followDrag(item(2, 0, 200), { left: 40, top: 80, iconOnly: false }, drag)).toEqual({ left: 40, top: 80, iconOnly: false });
  expect(followDrag(item(1, 0, 200, { minimized: true }), { left: 8, top: 196, iconOnly: true }, { ...drag, rects: {} })).toEqual({ left: 484, top: 484, iconOnly: true });
});

test("a frame leaves out the higher windows of its workspace", () => {
  const items = [item(1, 0, 100), item(2, 50, 100), item(3, 60, 100, { workspace: 2 }), item(4, 300, 100)];
  expect(framesOf(items).map(frame => frame.above.length)).toEqual([0, 1, 0, 0]);
  const drag = { id: 4, resize: false, left: 0, top: 0, size: "", guides: [], rects: { 4: items[0]!.rect } };
  expect(framesOf(items, drag).map(frame => frame.above.length)).toEqual([1, 2, 1, 0]);
});

test("the outline is on the last active window, else on the top one", () => {
  expect([...activeWindows([item(1, 0, 10), item(2, 0, 10, { focused: true }), item(3, 0, 10, { workspace: 2 }), item(4, 0, 10, { workspace: 2 })])]).toEqual([2, 3]);
});

test("the hints follow the held keys and the settings", () => {
  expect(texts(onWindow, free, settings)).toContain("Close");
  expect(texts(onWindow, { ...free, shift: true }, settings)).toEqual(expect.arrayContaining(["Keep on top", "Resize with neighbors"]));
  expect(texts(onWindow, { ...free, ctrl: true, shift: true }, settings)).toContain("Place, others make room");
  expect(texts(onWindow, free, { ...settings, middle: "none" })).not.toContain("Close");
  const drag = { id: 1, resize: true, left: 0, top: 0, size: "", guides: [], rects: {} };
  expect(texts({ kind: "none" }, free, settings, drag)).toEqual(["Quick position", "Resize neighbors too", "Cancel"]);
});
