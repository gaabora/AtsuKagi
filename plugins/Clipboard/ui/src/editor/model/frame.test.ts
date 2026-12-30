import { describe, expect, test } from "bun:test";
import { cropFor, frameOf, modeOf, modesOf, type Frame } from "./frame.ts";

// Two monitors side by side. A small window lies over a large one on the left monitor.
const image = { width: 3840, height: 1080 };
const frame: Frame = {
  chosen: { x: 300, y: 200, width: 100, height: 50 },
  areas: [
    { kind: "window", area: { x: 250, y: 150, width: 400, height: 300 } },
    { kind: "window", area: { x: 0, y: 0, width: 1920, height: 1040 } },
    { kind: "monitor", area: { x: 0, y: 0, width: 1920, height: 1080 } },
    { kind: "monitor", area: { x: 1920, y: 0, width: 1920, height: 1080 } },
  ],
};

describe("frame", () => {
  test("each mode gives its part of the screen", () => {
    expect(cropFor("chosen", frame, image)).toEqual({ x: 300, y: 200, width: 100, height: 50 });
    expect(cropFor("window", frame, image)).toEqual({ x: 250, y: 150, width: 400, height: 300 });
    expect(cropFor("monitor", frame, image)).toEqual({ x: 0, y: 0, width: 1920, height: 1080 });
    expect(cropFor("screen", frame, image)).toBeNull();
    expect(modesOf(frame, image)).toEqual(["chosen", "window", "monitor", "screen"]);
  });

  test("the window and the monitor are the ones around the middle of the screenshot", () => {
    const right: Frame = { ...frame, chosen: { x: 2000, y: 10, width: 500, height: 500 } };
    expect(cropFor("monitor", right, image)).toEqual({ x: 1920, y: 0, width: 1920, height: 1080 });
    expect(cropFor("window", right, image)).toBeUndefined();
    expect(modesOf(right, image)).toEqual(["chosen", "monitor", "screen"]);
    // A window that is partly outside of the screens is cut at their edge.
    const outside: Frame = { chosen: { x: 0, y: 0, width: 50, height: 50 }, areas: [{ kind: "window", area: { x: -8, y: -8, width: 500, height: 400 } }] };
    expect(cropFor("window", outside, image)).toEqual({ x: 0, y: 0, width: 492, height: 392 });
  });

  test("modes with the same part show one time, and one monitor is the whole screen", () => {
    const one = { width: 1920, height: 1080 };
    const whole: Frame = { chosen: { x: 0, y: 0, width: 1920, height: 1080 }, areas: [{ kind: "monitor", area: { x: 0, y: 0, width: 1920, height: 1080 } }] };
    expect(cropFor("chosen", whole, one)).toBeNull();
    expect(modesOf(whole, one)).toEqual(["chosen"]);
    const window: Frame = { chosen: { x: 10, y: 10, width: 300, height: 200 }, areas: [{ kind: "window", area: { x: 10, y: 10, width: 300, height: 200 } }, ...whole.areas] };
    expect(modesOf(window, one)).toEqual(["chosen", "monitor"]);
  });

  test("the mode of a crop is found, and a crop of the user has no mode", () => {
    expect(modeOf({ x: 300, y: 200, width: 100, height: 50 }, frame, image)).toBe("chosen");
    expect(modeOf({ x: 250, y: 150, width: 400, height: 300 }, frame, image)).toBe("window");
    expect(modeOf(null, frame, image)).toBe("screen");
    expect(modeOf({ x: 1, y: 2, width: 3, height: 4 }, frame, image)).toBeNull();
  });

  test("the data of Haribol! is checked", () => {
    expect(frameOf({ chosen: { x: 1.4, y: 2, width: 30, height: 40 }, areas: [{ kind: "window", x: 0, y: 0, width: 5, height: 6 }, { kind: "tree", x: 0, y: 0, width: 5, height: 6 }, { kind: "monitor", x: 0, y: "0", width: 5, height: 6 }, null, { kind: "monitor", x: 0, y: 0, width: 0, height: 6 }] }))
      .toEqual({ chosen: { x: 1, y: 2, width: 30, height: 40 }, areas: [{ kind: "window", area: { x: 0, y: 0, width: 5, height: 6 } }] });
    expect(frameOf({ chosen: { x: 1, y: 2, width: 30, height: 40 } })).toEqual({ chosen: { x: 1, y: 2, width: 30, height: 40 }, areas: [] });
    for (const bad of [undefined, null, "frame", {}, { chosen: { x: 1, y: 2, width: 0, height: 4 } }, { chosen: { x: 1, y: 2, width: NaN, height: 4 } }]) expect(frameOf(bad)).toBeUndefined();
  });
});
