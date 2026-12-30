import { describe, expect, test } from "bun:test";
import { pushed, redone, startHistory, undone } from "./history.ts";
import { shortcutKey } from "./keys.ts";
import { areaInside, emptyPicture, exportArea, fitZoom, withChanged, withCrop, withoutShape, withShape, zoomStep, MAX_ZOOM, MIN_ZOOM } from "./picture.ts";
import { areaBetween, boundsOf, contrastOf, defaultStyle, fontSizeFor, isLongDrag, moved, nextStep, restyled, shapeFromDrag, type Shape } from "./shapes.ts";

const image = { width: 1920, height: 1080 };
const step = (id: string, number: number): Shape => ({ id, kind: "step", ...defaultStyle, x: 10, y: 10, number });

describe("shapes", () => {
  test("a drag in any direction gives the same frame", () => {
    expect(areaBetween({ x: 50, y: 80 }, { x: 10, y: 20 })).toEqual({ x: 10, y: 20, width: 40, height: 60 });
    expect(shapeFromDrag("rect", "a", defaultStyle, { x: 50, y: 80 }, { x: 10, y: 20 })).toMatchObject({ kind: "rect", x: 10, y: 20, width: 40, height: 60 });
    expect(shapeFromDrag("arrow", "b", defaultStyle, { x: 50, y: 80 }, { x: 10, y: 20 })).toMatchObject({ kind: "arrow", x1: 50, y1: 80, x2: 10, y2: 20 });
  });

  test("a short drag makes no shape, and the limit is in pixels of the view", () => {
    expect(isLongDrag({ x: 0, y: 0 }, { x: 2, y: 2 }, 1)).toBe(false);
    expect(isLongDrag({ x: 0, y: 0 }, { x: 2, y: 2 }, 4)).toBe(true);
    expect(isLongDrag({ x: 0, y: 0 }, { x: 20, y: 0 }, 0.1)).toBe(false);
  });

  test("step numbers go on after the largest one", () => {
    expect(nextStep([])).toBe(1);
    expect(nextStep([step("a", 1), step("b", 5), shapeFromDrag("rect", "c", defaultStyle, { x: 0, y: 0 }, { x: 9, y: 9 })])).toBe(6);
  });

  test("a move changes every point and keeps the first object", () => {
    const arrow = shapeFromDrag("arrow", "a", defaultStyle, { x: 1, y: 2 }, { x: 3, y: 4 });
    expect(moved(arrow, 10, -1)).toMatchObject({ x1: 11, y1: 1, x2: 13, y2: 3 });
    expect(arrow).toMatchObject({ x1: 1, y1: 2 });
    const marker: Shape = { id: "m", kind: "marker", ...defaultStyle, points: [0, 0, 5, 6] };
    expect(moved(marker, 2, 3).points).toEqual([2, 3, 7, 9]);
    expect(moved(step("s", 1), 5, 5)).toMatchObject({ x: 15, y: 15 });
  });

  test("a new line width changes the text size, a new color does not", () => {
    const text: Shape = { id: "t", kind: "text", ...defaultStyle, x: 0, y: 0, text: "note", fontSize: 99 };
    expect(restyled(text, { color: "#fff" })).toMatchObject({ color: "#fff", fontSize: 99 });
    expect(restyled(text, { size: 8 })).toMatchObject({ size: 8, fontSize: fontSizeFor(8) });
  });

  test("the number of a step is readable on its color", () => {
    expect(contrastOf("#ffc53d")).toBe("#111111");
    expect(contrastOf("#ffffff")).toBe("#111111");
    expect(contrastOf("#3e63dd")).toBe("#ffffff");
    expect(contrastOf("#111111")).toBe("#ffffff");
  });

  test("bounds", () => {
    expect(boundsOf({ id: "m", kind: "marker", ...defaultStyle, points: [4, 9, 1, 2, 8, 3] })).toEqual({ x: 1, y: 2, width: 7, height: 7 });
    expect(boundsOf(shapeFromDrag("arrow", "a", defaultStyle, { x: 9, y: 1 }, { x: 3, y: 4 }))).toEqual({ x: 3, y: 1, width: 6, height: 3 });
  });
});

describe("picture", () => {
  test("add, change and remove give new pictures", () => {
    const first = withShape(emptyPicture, step("a", 1));
    const second = withShape(first, step("b", 2));
    expect(emptyPicture.shapes.length).toBe(0);
    expect(withChanged(second, { ...step("a", 7) }).shapes.map(shape => shape.kind === "step" && shape.number)).toEqual([7, 2]);
    expect(withoutShape(second, "a").shapes.map(shape => shape.id)).toEqual(["b"]);
    expect(second.shapes.length).toBe(2);
  });

  test("the crop stays inside the picture in whole pixels", () => {
    expect(areaInside({ x: -20.4, y: 10.6, width: 100, height: 5000 }, image)).toEqual({ x: 0, y: 11, width: 80, height: 1069 });
    expect(areaInside({ x: 2000, y: 0, width: 50, height: 50 }, image)).toBeNull();
    expect(withCrop(emptyPicture, { x: 100, y: 100, width: 300, height: 200 }, image).crop).toEqual({ x: 100, y: 100, width: 300, height: 200 });
    expect(withCrop(emptyPicture, { x: -5, y: -5, width: 5000, height: 5000 }, image).crop).toBeNull();
    expect(withCrop(emptyPicture, { x: 5000, y: 0, width: 10, height: 10 }, image)).toBe(emptyPicture);
  });

  test("a second crop stays inside the first one", () => {
    const first = withCrop(emptyPicture, { x: 100, y: 100, width: 300, height: 200 }, image);
    expect(withCrop(first, { x: 50, y: 150, width: 200, height: 500 }, image).crop).toEqual({ x: 100, y: 150, width: 150, height: 150 });
    expect(withCrop(first, { x: 0, y: 0, width: 50, height: 50 }, image)).toBe(first);
  });

  test("the export has the size of the picture or of the crop, not of the view", () => {
    expect(exportArea(emptyPicture, image)).toEqual({ x: 0, y: 0, width: 1920, height: 1080 });
    const cropped = withCrop(emptyPicture, { x: 10, y: 20, width: 640, height: 480 }, image);
    expect(exportArea(cropped, image)).toEqual({ x: 10, y: 20, width: 640, height: 480 });
  });

  test("zoom", () => {
    expect(fitZoom({ width: 960, height: 1000 }, image)).toBe(0.5);
    expect(fitZoom({ width: 4000, height: 4000 }, image)).toBe(1);
    expect(fitZoom({ width: 0, height: 0 }, image)).toBe(1);
    expect(zoomStep(1, true)).toBe(1.1);
    expect(zoomStep(MAX_ZOOM, true)).toBe(MAX_ZOOM);
    expect(zoomStep(MIN_ZOOM, false)).toBe(MIN_ZOOM);
  });
});

describe("history", () => {
  test("undo and redo walk the steps", () => {
    let history = startHistory("a");
    history = pushed(pushed(history, "b"), "c");
    expect(undone(history).present).toBe("b");
    expect(undone(undone(undone(history))).present).toBe("a");
    expect(redone(undone(history)).present).toBe("c");
    expect(redone(history)).toBe(history);
  });

  test("a new step after an undo removes the redo steps", () => {
    const history = pushed(undone(pushed(pushed(startHistory("a"), "b"), "c")), "d");
    expect(history).toEqual({ past: ["a", "b"], present: "d", future: [] });
    expect(pushed(history, "d")).toBe(history);
  });

  test("the history has a limit", () => {
    let history = startHistory(0);
    for (let idx = 1; idx <= 10; idx += 1) history = pushed(history, idx, 3);
    expect(history.past).toEqual([7, 8, 9]);
  });
});

describe("keys", () => {
  test("a shortcut is found by the place of its key in every layout", () => {
    expect(shortcutKey("z", "KeyZ")).toBe("z");
    expect(shortcutKey("я", "KeyZ")).toBe("z");
    expect(shortcutKey("Я", "KeyZ")).toBe("z");
    expect(shortcutKey(")", "Digit0")).toBe("0");
    expect(shortcutKey("Enter", "Enter")).toBe("enter");
    expect(shortcutKey("Delete", "Delete")).toBe("delete");
    expect(shortcutKey("ArrowLeft", "ArrowLeft")).toBe("arrowleft");
    expect(shortcutKey("1", "Numpad1")).toBe("1");
    expect(shortcutKey("z", "")).toBe("z");
  });
});
