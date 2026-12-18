import { expect, test } from "bun:test";
import { formatRangeValue, snapRangeValue, stepDecimals } from "./range";
import { toCssColor, toStoredColor } from "./color";

test("range values are clamped and snapped to the step", () => {
  expect(snapRangeValue("137", 0, 255, 5)).toBe(135);
  expect(snapRangeValue("-4", 0, 255, 5)).toBe(0);
  expect(snapRangeValue("999", 0, 255, 5)).toBe(255);
  expect(snapRangeValue("0.333", 0, 1, 0.05)).toBe(0.35);
  expect(snapRangeValue("abc", 0, 10, 1)).toBeNull();
  expect(snapRangeValue(" ", 0, 10, 1)).toBeNull();
});

test("range values show the decimals of the step", () => {
  expect(stepDecimals(0.05)).toBe(2);
  expect(stepDecimals(100)).toBe(0);
  expect(formatRangeValue(0.5, 0.05)).toBe("0.50");
  expect(formatRangeValue(1000, 100)).toBe("1000");
});

test("a typed color keeps the stored format; other text is not a color", () => {
  expect(toCssColor("0x12ab34")).toBe("#12AB34");
  expect(toStoredColor(toCssColor("12ab34")!, "0x000000", "")).toBe("0x12AB34");
  expect(toCssColor("blue")).toBeNull();
});
