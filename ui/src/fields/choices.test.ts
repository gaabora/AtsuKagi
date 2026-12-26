import { describe, expect, test } from "bun:test";
import { choiceSegments, segmentText } from "./choices";

const options = (...values: string[]) => values.map(value => ({ value, label: value[0]!.toUpperCase() + value.slice(1) }));

describe("choiceSegments", () => {
  test("a few words are text segments, short words in lower case, the value stays", () => {
    expect(choiceSegments([{ value: "-1", label: "Auto" }, { value: "outline", label: "Outline" }])).toEqual([{ value: "-1", label: "Auto", text: "auto" }, { value: "outline", label: "Outline", text: "Outline" }]);
  });

  test("places on the screen and edges are icons with their names, in a fixed order", () => {
    const places = choiceSegments([{ value: "br", label: "Bottom right" }, { value: "tl", label: "Top left" }, { value: "ct", label: "Center" }])!;
    expect(places.map(segment => segment.value)).toEqual(["tl", "br", "ct"]);
    expect(places.every(segment => segment.path && !segment.text)).toBe(true);
    expect(places[0]!.label).toBe("Top left");
    const edges = choiceSegments(options("left", "top", "right", "bottom"))!;
    expect(edges.every(segment => segment.path)).toBe(true);
    expect(edges[0]!.path).not.toBe(choiceSegments(options("tl", "br"))![0]!.path);
  });

  test("an icon is used only when every value has one", () => {
    expect(choiceSegments(options("left", "middle"))!.every(segment => segment.text && !segment.path)).toBe(true);
    expect(choiceSegments(options("info", "success", "warning", "error"))!.every(segment => segment.path)).toBe(true);
  });

  test("a descriptor can give an icon or a short text", () => {
    expect(choiceSegments([{ value: "a", label: "Above the window", icon: "edge-top" }, { value: "b", label: "Below the window", icon: "edge-bottom" }])!.every(segment => segment.path)).toBe(true);
    expect(choiceSegments([{ value: "a", label: "Run at every match", short: "Every match" }, { value: "b", label: "Once" }])![0]!.text).toBe("Every match");
  });

  test("long, open and odd lists stay dropdowns", () => {
    expect(choiceSegments(options("a", "b", "c", "d", "e", "f"))).toBeNull();
    expect(choiceSegments(options("one"))).toBeNull();
    expect(choiceSegments(options("en", "ru"), { type: "layout" })).toBeNull();
    expect(choiceSegments(options("en", "ru"), { choice: "list" })).toBeNull();
    expect(choiceSegments(options("en", "ru"), { type: "layout", choice: "segments" })).not.toBeNull();
    expect(choiceSegments([{ value: "a", label: "A" }, { value: "a", label: "B" }])).toBeNull();
    expect(choiceSegments(options("tl", "tc", "tr", "bl", "bc", "br", "ct"))).not.toBeNull();
  });
});

test("segmentText lowers only short words", () => {
  expect(segmentText("Auto")).toBe("auto");
  expect(segmentText("All")).toBe("all");
  expect(segmentText("Custom")).toBe("Custom");
});
