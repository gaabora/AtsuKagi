import { expect, test } from "bun:test";
import { automationIssues, conditionIssue, cronPreview, cronToSelection, emptyTimetable, exampleAutomation, nextRunPreview, parseCron, scheduleFields, selectionToCron, stripUiFields, triggerIssue, validateAutomation } from "./rules";
import { AutomationsModel } from "./automations.svelte";
import { SettingsStore } from "../settings/store.svelte";
import { createFakeBridge } from "../../test/fake-bridge";

test("cron parsing and readable previews match the current page", () => {
  expect([...parseCron("0 9 * * 7").fields[4].values]).toEqual([0]);
  expect(() => parseCron("0 9 * *")).toThrow("five fields");
  expect(cronPreview("0 9 * * *")).toBe("At 09:00, every day");
  expect(cronPreview("* 8-17 * * 1-5")).toBe("Every minute from 08:00 to 17:59, Mon, Tue, Wed, Thu, Fri");
  expect(cronPreview("*/15 * 1 * *")).toBe("Minute 0,15,30,45, all day, on day 1 of month");
  expect(cronPreview("0 25 * * *")).toBe(`Not a valid schedule: "0 25 * * *"`);
  expect(scheduleFields({ value: "30 6 * * 1,3" })).toEqual({ mode: "time", time: "06:30", start: "6", end: "6", days: [1, 3] });
});

test("the weekly grid round-trips through cron", () => {
  const selection = emptyTimetable();
  cronToSelection("* 8-17 * * 1-5", selection);
  selection[6][10] = true;
  expect(selectionToCron(selection)).toEqual(["* 8-17 * * 1-5", "* 10 * * 0"]);
  expect(cronToSelection("0 9 1 * *", emptyTimetable())).toBe(false);
});

test("validation links each problem to its field and explains the fix", () => {
  const context = { availableActions: ["PreventSleep"], existing: [], adding: true };
  const rule = exampleAutomation("keep-awake");
  expect(validateAutomation(rule, context)).toEqual([]);
  rule.name = "";
  rule.action = "Missing()";
  rule.triggers = [{ type: "interval", value: 500 }];
  rule.conditions = [{ type: "or", value: [], _uiId: "group-1" }, { type: "battery-percent-at-most", value: 150, _uiId: "leaf-1" }];
  rule.options!.conditionMode = "on-enter";
  const issues = automationIssues(rule, context);
  expect(issues.map(issue => issue.field)).toEqual(["name", "action", "trigger:0", "condition:group-1", "condition:leaf-1"]);
  expect(issues[0]).toEqual({ field: "name", required: true, text: `Name is empty. Type a short name, for example "Keep awake at work".` });
  expect(issues[1].text).toBe(`Action "Missing" is not available. Turn on the plugin that has it, or choose another action.`);
  expect(issues[2].text).toContain("Interval 0.5 s is out of range. Use 1 to 59.999 s, for example 5 s.");
  expect(issues[4].text).toBe("Battery level 150 % is out of range. Use 0 to 100 %, for example 15 %.");
  rule.conditions = [];
  expect(automationIssues(rule, context).at(-1)?.field).toBe("conditionMode");
  expect(nextRunPreview({ ...rule, triggers: [{ type: "interval", value: 2000 }] })).toBe("Next interval check in about 2 seconds after the rule starts.");
  expect(stripUiFields({ a: 1, _uiId: "x", list: [{ _mode: "time", b: 2 }] })).toEqual({ a: 1, list: [{ b: 2 }] });
});

test("trigger and condition problems name the value and a valid example", () => {
  expect(triggerIssue({ type: "schedule", value: "* 18-8 * * 1", _schedule: { mode: "hours", start: 18, end: 8, days: [1] } })).toBe("Hours 18 to 8 are not valid: the first hour is after the last hour. Change them, for example to 8 to 17.");
  expect(triggerIssue({ type: "schedule", value: "0 9 * * -", _schedule: { mode: "time", time: "09:00", days: [] } })).toBe("No day is selected. Select at least one day, for example Mon to Fri.");
  expect(triggerIssue({ type: "schedule", value: "0 9 * *" })).toBe(`Schedule "0 9 * *" is not valid: it must have five fields. Use five parts (minute hour day month weekday), for example "0 9 * * 1-5" for 09:00 from Mon to Fri.`);
  expect(triggerIssue({ type: "schedule", value: "0 9 * * *", expires: "2026-02-30" })).toContain(`Stop date "2026-02-30" is not a valid date.`);
  expect(triggerIssue({ type: "interval", value: 5000 })).toBe("");
  expect(conditionIssue({ type: "window-active", value: " " })).toMatchObject({ required: true, text: `Window selector is empty. Type a title or a selector, for example "ahk_exe notepad.exe".` });
  expect(conditionIssue({ type: "idle", value: 10000 })).toBeNull();
});

test("an empty required field shows only after a save attempt, and Save sends nothing while problems remain", async () => {
  let saves = 0;
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [], availableActions: ["PreventSleep"], runtime: {} }),
    saveAutomations: async () => { saves += 1; return { ok: true }; },
  }));
  await model.load();
  model.add();
  model.draft!.triggers[0] = { type: "interval", value: 100 };
  expect(model.issueFor("name")).toBe("");
  expect(model.issueFor("trigger:0")).toContain("Interval 0.1 s");
  expect(await model.saveEditor()).toBe(false);
  expect(saves).toBe(0);
  expect(model.issueFor("name")).toContain("Name is empty.");
  expect(model.issueFor("action")).toContain("No action is chosen.");
  model.draft!.name = "Awake";
  model.draft!.action = "PreventSleep()";
  model.draft!.triggers[0].value = 5000;
  expect(model.issues).toEqual([]);
  expect(await model.saveEditor()).toBe(true);
  expect(saves).toBe(1);
  expect(model.draft).toBeNull();
});

test("a required value of the action is a problem at its field, shown after a save attempt", async () => {
  const actions = { DismissMatchingWindows: { action: "DismissMatchingWindows", params: [{ key: "windowSelector", type: "string" }, { key: "hotkey", type: "key", default: "{Escape}" }] } };
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [], availableActions: ["DismissMatchingWindows"], runtime: {} }),
    saveAutomations: async () => ({ ok: true }),
  }), name => actions[name as keyof typeof actions]);
  await model.load();
  model.fromTemplate("dismiss-popup");
  expect(model.issues).toEqual([]);
  model.draft!.action = "DismissMatchingWindows(, {Escape})";
  expect(model.actionProblems).toEqual([]);
  expect(await model.saveEditor()).toBe(false);
  expect(model.actionProblems.map(problem => problem.path)).toEqual(["windowSelector"]);
  model.draft!.action = "DismissMatchingWindows(windowSelector=ahk_exe a.exe)";
  expect(await model.saveEditor()).toBe(true);
});

test("a page request asks first when the list has changed values", async () => {
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [{ ...exampleAutomation("keep-awake"), id: "rule-1" }], availableActions: ["PreventSleep"], runtime: {} }),
  }));
  await model.load();
  model.listChanged = () => true;
  model.confirmDiscard = async () => false;
  model.applyState({ pageRequest: { kind: "automation", token: "t3", mode: "edit", automationId: "rule-1" } });
  await new Promise(resolve => setTimeout(resolve, 0));
  expect(model.draft).toBeNull();
});

test("the draft knows when it has unsaved changes", async () => {
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [{ ...exampleAutomation("keep-awake"), id: "rule-1" }], availableActions: ["PreventSleep"], runtime: {} }),
  }));
  await model.load();
  model.edit("rule-1");
  expect(model.dirty).toBe(false);
  model.draft!.name = "Changed";
  expect(model.dirty).toBe(true);
  model.draft!.name = "Keep awake during work hours";
  expect(model.dirty).toBe(false);
  model.addTopCondition("leaf");
  expect(model.dirty).toBe(true);
});

test("a saved rule with host problems opens with its problems shown", async () => {
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [{ ...exampleAutomation("keep-awake"), id: "rule-1", name: "", validationErrors: ["Name is empty."] }], availableActions: ["PreventSleep"], runtime: {} }),
  }));
  await model.load();
  model.edit("rule-1");
  expect(model.showErrors).toBe(true);
  expect(model.issueFor("name")).toContain("Name is empty.");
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

test("the weekly grid shows its problems next to the grid or the stop date", async () => {
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [exampleAutomation("keep-awake")], availableActions: ["PreventSleep"], runtime: {} }),
  }));
  await model.load();
  model.edit(model.automations[0].id);
  model.openTimetable(-1, "extend");
  expect(model.applyTimetable(new Date(2026, 11, 16))).toBe(false);
  expect(model.timetable!.errorField).toBe("grid");
  model.paint(0, 9, true);
  expect(model.timetable!.error).toBe("");
  expect(model.applyTimetable(new Date(2026, 11, 16))).toBe(false);
  expect(model.timetable!.error).toBe("Extend needs a stop date. Pick the last day of the extra hours, for example 2026-12-16.");
  model.setTimetableExpiry("2026-12-15");
  expect(model.timetable!.errorField).toBe("");
  expect(model.applyTimetable(new Date(2026, 11, 16))).toBe(false);
  expect(model.timetable!.error).toBe("Stop date 2026-12-15 is in the past. Pick today (2026-12-16) or a later day.");
  model.setTimetableExpiry("2026-12-31");
  expect(model.applyTimetable(new Date(2026, 11, 16))).toBe(true);
  expect(model.draft!.triggers.at(-1)).toEqual({ type: "schedule", value: "* 9 * * 1", expires: "2026-12-31" });
  expect(model.dirty).toBe(true);

  model.openTimetable(0, "edit");
  model.clearTimetable();
  model.fillTimetable([0, 1, 2, 3, 4], 9, 17);
  expect(selectionToCron(model.timetable!.selection)).toEqual(["* 9-17 * * 1-5"]);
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

test("a page request for another rule keeps a changed draft when the user keeps editing", async () => {
  const model = new AutomationsModel(createFakeBridge({
    getAutomations: async () => ({ ok: true, automations: [{ ...exampleAutomation("keep-awake"), id: "rule-1" }, { ...exampleAutomation("low-battery"), id: "rule-2" }], availableActions: ["PreventSleep", "ShowLowBatteryOsd"], runtime: {} }),
  }));
  await model.load();
  model.edit("rule-1");
  model.draft!.name = "Changed";
  model.confirmDiscard = async () => false;
  model.applyState({ pageRequest: { kind: "automation", token: "t2", mode: "edit", automationId: "rule-2" } });
  await new Promise(resolve => setTimeout(resolve, 0));
  expect(model.draft?.name).toBe("Changed");
});

test("closing the window asks the leave guard first", async () => {
  let closed = 0;
  const store = new SettingsStore(createFakeBridge({ closeSettings: async () => { closed += 1; } }));
  store.leaveGuard = async () => false;
  await store.closeSettings();
  expect(closed).toBe(0);
  store.leaveGuard = async () => true;
  await store.closeSettings();
  expect(closed).toBe(1);
});
