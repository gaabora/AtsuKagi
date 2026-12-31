import { expect, test } from "bun:test";
import { ExampleProgramsHost } from "./ExampleProgramsHost";
import type { Decision, ProgramRow, ProgramsReply } from "./host";
import { ProgramsModel } from "./programs.svelte";
import { drawnRange, folderOf, joinRule, READY_RULES, rowAt, ROW_HEIGHT, splitRule, typesOf, visibleRows, whyText } from "./table";

const row = (name: string, file: string, description = ""): ProgramRow => ({ path: file, name, file, description });
const rows = [row("Paint", "C:\\Tools\\paint.exe", "Draws pictures"), row("Help", "C:\\Tools\\Docs\\help.exe"), row("Store app", "shell:AppsFolder\\Store.App")];
const decisions: Decision[] = [[true, "folder", 0], [false, "rule", 0], [true, "mark", 0]];

test("the filter joins the words of the search with shown and hidden", () => {
  expect(visibleRows(rows, decisions, "", "all")).toEqual([0, 1, 2]);
  expect(visibleRows(rows, decisions, "tools", "hidden")).toEqual([1]);
  expect(visibleRows(rows, decisions, "PICTURES paint", "shown")).toEqual([0]);
  expect(visibleRows(rows, decisions, "PT", "all", { [rows[2]!.path]: "pt" })).toEqual([2]);
});

test("a row says its folder and why it shows", () => {
  expect(rows.map(folderOf)).toEqual(["C:\\Tools", "C:\\Tools\\Docs", "start menu"]);
  const folder = { path: "C:\\Tools", depth: 1, types: ["exe"], show: true, programs: 2, closed: 0 };
  expect(decisions.map(decision => whyText(decision, ["hide name:help"], [folder]))).toEqual(["folder: show all", "hide name:help", "your mark"]);
});

test("only the rows on the screen are drawn, and a point outside gives the nearest row", () => {
  expect(drawnRange(0, 380, 5000, 2)).toEqual({ first: 0, last: 12 });
  expect(drawnRange(100 * ROW_HEIGHT, 380, 5000, 2)).toEqual({ first: 98, last: 112 });
  expect(drawnRange(100 * ROW_HEIGHT, 380, 3, 2)).toEqual({ first: 3, last: 3 });
  expect([rowAt(-5, 10), rowAt(ROW_HEIGHT * 2 + 1, 10), rowAt(99999, 10)]).toEqual([0, 2, 9]);
});

test("the texts of types and rules", () => {
  expect(typesOf("*.EXE, .lnk;bat ")).toEqual(["exe", "lnk", "bat"]);
  expect(joinRule(splitRule("show name:a b").shows, splitRule("show name:a b").pattern)).toBe("show name:a b");
});

test("every ready rule is a rule", async () => {
  const host = new ExampleProgramsHost();
  await host.get(-1);
  for (const { rule } of READY_RULES) expect((await host.preview(rule, null)).ok).toBe(true);
});

test("the model keeps the rows, saves marks and takes the last move back", async () => {
  const model = new ProgramsModel(new ExampleProgramsHost());
  await model.load();
  const paths = model.rows.slice(0, 3).map(entry => entry.path), first = model.rows;
  await model.mark(paths, false);
  expect(model.rows).toBe(first);
  expect(model.state!.decisions.slice(0, 4).map(decision => decision[0])).toEqual([false, false, false, true]);
  await model.undo();
  expect(model.state!.decisions.slice(0, 3)).toEqual([[true, "system", 0], [true, "system", 0], [true, "system", 0]]);
  await model.wantIcons(paths);
  expect(Object.keys(model.icons)).toEqual(paths);
  model.close();
});

test("short names and the use change in one call, and a taken name says whose it is", async () => {
  const model = new ProgramsModel(new ExampleProgramsHost());
  await model.load();
  const [paint, notes] = model.rows.map(entry => entry.path) as [string, string];
  expect(await model.saveShortNames(notes, "no  PT")).toEqual({ ok: false, error: `pt is a short name of Paint already (${paint}).` });
  expect(model.error).toBe("");
  await model.saveShortNames(paint, "");
  expect((await model.saveShortNames(notes, "no;PT no")).ok).toBe(true);
  expect([model.state!.shortNames[paint], model.state!.shortNames[notes]]).toEqual([undefined, "no, PT"]);
  await model.forgetUse(paint);
  expect([model.state!.uses[paint], model.state!.hasUse]).toEqual([undefined, true]);
  await model.forgetAllUse();
  expect(model.state!.hasUse).toBe(false);
  model.close();
});

test("a refused change shows its reason and keeps the state", async () => {
  const host = new ExampleProgramsHost();
  const model = new ProgramsModel(host);
  await model.load();
  const before = model.state;
  host.mark = async () => ({ ok: false, error: "programs.json has an error" }) as ProgramsReply;
  expect((await model.mark(["x"], true)).ok).toBe(false);
  expect(model.error).toBe("programs.json has an error");
  expect(model.state).toBe(before);
  model.close();
});
