import { expect, test } from "bun:test";
import { isStill } from "./motion";

test("auto follows Windows, on and off do not", () => {
  expect([isStill("auto", true), isStill("auto", false), isStill(undefined, true), isStill("slow", true)]).toEqual([true, false, true, true]);
  expect([isStill("on", true), isStill("On", false), isStill("off", false), isStill(" OFF ", true)]).toEqual([false, false, true, true]);
});
