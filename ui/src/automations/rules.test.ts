import { expect, test } from "bun:test";
import { cronPreview, cronToSelection, emptyTimetable, exampleAutomation, nextRunPreview, parseCron, scheduleFields, selectionToCron, stripUiFields, validateAutomation } from "./rules";
import { AutomationsModel } from "./automations.svelte";
import { createFakeBridge } from "../../test/fake-bridge";

test("cron parsing and readable previews match the current page", () => {
  expect([...parseCron("0 9 * * 7").fields[4].values]).toEqual([0]);
  expect(() => parseCron("0 9 * *")).toThrow("five fields");
  expect(cronPreview("0 9 * * *")).toBe("At 09:00, every day");
  expect(cronPreview("* 8-17 * * 1-5")).toBe("Every minute from 08:00 to 17:59, Mon, Tue, Wed, Thu, Fri");
  expect(cronPreview("*/15 * 1 * *")).toBe("Minute 0,15,30,45, all day, on day 1 of month");
  expect(scheduleFields({ value: "30 6 * * 1,3" })).toEqual({ mode: "time", time: "06:30", start: "6", end: "6", days: [1, 3] });
});

test("the weekly grid round-trips through cron", () => {
  const selection = emptyTimetable();
  cronToSelection("* 8-17 * * 1-5", selection);
  selection[6][10] = true;
  expect(selectionToCron(selection)).toEqual(["* 8-17 * * 1-5", "* 10 * * 0"]);
  expect(cronToSelection("0 9 1 * *", emptyTimetable())).toBe(false);
});

test("validation reports the same errors", () => {
  const rule = exampleAutomation("keep-awake");
  expect(validateAutomation(rule, { availableActions: ["PreventSleep"], existing: [], adding: true })).toEqual([]);
  rule.name = "";
  rule.action = "Missing()";
  rule.triggers = [{ type: "interval", value: 500 }];
  rule.conditions = [{ type: "or", value: [] }];
  expect(validateAutomation(rule, { availableActions: ["PreventSleep"], existing: [], adding: true })).toEqual([
    "Name cannot be empty.", "Unknown action: Missing.", "Trigger 1: interval must be 1000-59999 ms.", "Condition 1 OR group needs a condition.",
  ]);
  expect(nextRunPreview({ ...rule, triggers: [{ type: "interval", value: 2000 }] })).toBe("Next interval check in about 2 seconds after the rule starts.");
  expect(stripUiFields({ a: 1, _uiId: "x", list: [{ _mode: "time", b: 2 }] })).toEqual({ a: 1, list: [{ b: 2 }] });
});

test("a failed save keeps the editor open with the host problems", async () => {
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [], availableActions: ["PreventSleep"], runtime: {} }),
    saveAutomations: async () => ({ ok: false, problems: [{ errors: ["Bad cron."] }, { errors: ["Bad action."] }] }),
  }));
  await model.load();
  model.fromTemplate("keep-awake");
  expect(await model.saveEditor()).toBe(false);
  expect(model.draft).not.toBeNull();
  expect(model.message).toBe("Bad cron.; Bad action.");
});

test("an invalid draft is not sent and Extend needs a stop date from today", async () => {
  let saves = 0;
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [exampleAutomation("keep-awake")], availableActions: ["PreventSleep"], runtime: {} }),
    saveAutomations: async () => { saves += 1; return { ok: true }; },
  }));
  await model.load();
  model.add();
  expect(await model.saveEditor()).toBe(false);
  expect(saves).toBe(0);
  expect(model.message).toBe("Check the rule below before saving.");

  model.edit(model.automations[0].id);
  model.openTimetable(-1, "extend");
  model.paint(0, 9, true);
  expect(model.applyTimetable(new Date(2026, 11, 16))).toBe(false);
  model.timetable!.expiry = "2026-12-15";
  expect(model.applyTimetable(new Date(2026, 11, 16))).toBe(false);
  model.timetable!.expiry = "2026-12-31";
  expect(model.applyTimetable(new Date(2026, 11, 16))).toBe(true);
  expect(model.draft!.triggers.at(-1)).toEqual({ type: "schedule", value: "* 9 * * 1", expires: "2026-12-31" });
  expect(model.dirty).toBe(true);
});

test("a page request opens the rule once", async () => {
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [{ ...exampleAutomation("keep-awake"), id: "rule-1" }], availableActions: ["PreventSleep"], runtime: {} }),
  }));
  await model.load();
  model.applyState({ pageRequest: { kind: "automation", token: "t1", mode: "edit", automationId: "rule-1" } });
  await Promise.resolve();
  expect(model.draft?.id).toBe("rule-1");
  model.closeEditor();
  model.applyState({ pageRequest: { kind: "automation", token: "t1", mode: "edit", automationId: "rule-1" } });
  await Promise.resolve();
  expect(model.draft).toBeNull();
});
