import { expect, test } from "bun:test";
import type { Cell, Item } from "./model.ts";
import { hintsOf, nextResult, resultsOf, type Found } from "./search.ts";

const cell = { workspace: 1, name: "", color: "", active: true } as Cell;
const item = (id: number, title: string, workspace = 1) => ({ id, workspace, title, app: `${title}.exe`, labelled: true }) as Item;
const items = [item(1, "Paint - a cat"), item(2, "Notes", 3)];
const found: Found = {
  number: 1, other: "", first: 0,
  programs: [{ id: 1, name: "Paint", file: "C:\\Tools\\paint.exe", window: 1, short: "pt" }, { id: 2, name: "Paint", file: "D:\\Old\\paint.exe", window: 0, short: "" }, { id: 3, name: "Painter", file: "", window: 0, short: "" }],
  actions: [{ id: 4, name: "Paint a border", keys: ["Win", "B"] }],
};
const keysOf = (query: string, answer?: Found, isWaiting = false) => resultsOf(items, [cell], query, answer, isWaiting).map(result => result.key);

test("the results come in three groups: windows, programs, actions", () => {
  expect(keysOf("paint", found)).toEqual(["window 1", "found 1", "found 2", "found 3", "found 4"]);
  expect(keysOf(" ", found)).toEqual([]);
  expect(keysOf("paint")).toEqual(["window 1"]);
});

test("the group of a sure result comes before the windows, but not while the answer is an old one", () => {
  expect(keysOf("paint", { ...found, first: 1 })).toEqual(["found 1", "found 2", "found 3", "window 1", "found 4"]);
  expect(keysOf("paint", { ...found, first: 4 })[0]).toBe("found 4");
  expect(keysOf("paint", { ...found, first: 1 }, true)[0]).toBe("window 1");
});

test("a program shows the workspace of its window, and two programs with one name show their folder", () => {
  const programs = resultsOf(items, [cell], "paint", found, false).filter(result => result.kind === "program");
  expect(programs.map(({ workspace, folder }) => [workspace, folder])).toEqual([[1, "C:\\Tools"], [undefined, "D:\\Old"], [undefined, undefined]]);
});

test("the other keyboard layout finds windows only when the query finds none, and never for an older answer", () => {
  const other = { ...found, other: "notes", programs: [], actions: [] };
  expect(keysOf("тщеуы", other)).toEqual(["window 2"]);
  expect(keysOf("cat", other)).toEqual(["window 1"]);
  expect(keysOf("тщеуы", other, true)).toEqual([]);
});

test("the arrow keys go through all groups and around the ends", () => {
  const results = resultsOf(items, [cell], "paint", found, false);
  expect(nextResult(results, results[0], 1)?.key).toBe("found 1");
  expect(nextResult(results, results[0], -1)?.key).toBe("found 4");
  expect(nextResult(results, results[4], 1)?.key).toBe("window 1");
  expect(nextResult([], undefined, 1)).toBeUndefined();
});

test("the hints say what Enter does with the chosen result", () => {
  const results = resultsOf(items, [cell], "paint", found, false);
  const texts = (idx: number) => hintsOf(results[idx]).map(hint => hint.text);
  expect(texts(0)).toContain("Open");
  expect(texts(1)).toEqual(expect.arrayContaining(["Go to its window", "Start a new one"]));
  expect(texts(2)).toContain("Start");
  expect(texts(2)).not.toContain("Start a new one");
  expect(texts(4)).toContain("Run");
  expect(hintsOf(undefined).at(-1)?.key).toBe("Esc");
});
