// Port of includes/ui/dev/browser.test.js "action recorder repairs a bare navigation shortcut".
import { expect, test } from "bun:test";
import { HotkeyRecorderModel, type RecorderRequest } from "./recorder.svelte";
import { actionChoiceFor, composeManualHotkey, humanizeHotkey, isRiskyHotkey, withHotkeyFlags } from "../settings/hotkeys";
import { createFakeBridge } from "../../test/fake-bridge";

const NAV = "NavigateSyntheticWorkspaceOverview";
const CHOICES = ["north", "south", "west", "east", "confirm", "back"];

function open(recorder: HotkeyRecorderModel, hotkey: string, handler: string, choices: string[], calls: unknown[][]): void {
  const request: RecorderRequest = {
    title: "Assign", hotkey, defaultHotkey: "", trigger: null,
    action: { name: handler.split("(")[0], handler, choices, help: "" },
    save: async (next, allowRisky, nextHandler) => { calls.push([next, allowRisky, nextHandler]); return { ok: true }; },
  };
  recorder.open(request);
}

test("an action with first-argument choices needs a choice and keeps the other arguments", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const calls: unknown[][] = [];
  open(recorder, "^CapsLock", NAV, CHOICES, calls);
  expect(recorder.choice?.choices).toEqual(CHOICES);
  expect(recorder.choiceValue).toBe("");
  expect(await recorder.apply()).toBe(false);
  expect(recorder.error).toMatch(/choose/i);
  expect(calls.length).toBe(0);

  recorder.choiceValue = "confirm";
  expect(await recorder.apply()).toBe(true);
  expect(calls.pop()).toEqual(["^CapsLock", false, `${NAV}(confirm)`]);

  open(recorder, "F24", `${NAV}(back,q)`, CHOICES, calls);
  expect(recorder.choiceValue).toBe("back");
  recorder.choiceValue = "north";
  await recorder.apply();
  expect(calls.pop()![2]).toBe(`${NAV}(north,q)`);
});

test("an action without choices saves its own handler", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const calls: unknown[][] = [];
  open(recorder, "^CapsLock", "ToggleSyntheticWorkspaceOverview", [], calls);
  expect(recorder.choice).toBeNull();
  await recorder.apply();
  expect(calls.pop()![2]).toBe("ToggleSyntheticWorkspaceOverview");
});

test("risky keys need the explicit option, and keys outside recording are ignored", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const calls: unknown[][] = [];
  open(recorder, "Esc", "ToggleSyntheticWorkspaceOverview", [], calls);
  expect(await recorder.apply()).toBe(false);
  expect(calls.length).toBe(0);
  recorder.setOption("allowRisky", true);
  expect(await recorder.apply()).toBe(true);
  expect(calls.pop()).toEqual(["Esc", true, "ToggleSyntheticWorkspaceOverview"]);

  // A key reported while not recording is ignored.
  recorder.onRecorded({ raw: "F5", display: "F5" });
  expect(recorder.pendingRaw).toBe("Esc");
});

test("a failed host save keeps the recorder open with the error", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  recorder.open({ title: "Assign", hotkey: "F2", defaultHotkey: "", trigger: null, save: async () => ({ ok: false, error: "Hotkey is in use." }) });
  expect(await recorder.apply()).toBe(false);
  expect(recorder.error).toBe("Hotkey is in use.");
  expect(recorder.request).not.toBeNull();
});

test("hotkey helpers keep the AHK format", () => {
  expect(humanizeHotkey("^#!Backspace")).toBe("Ctrl + Win + Alt + Backspace");
  expect(isRiskyHotkey("enter")).toBe(true);
  expect(withHotkeyFlags("^F1", true, true)).toBe("~*^F1");
  expect(composeManualHotkey({ modifiers: ["Ctrl", "Shift"], sideSpecific: false, key: "F9", prefixKey: "", useCustomModifier: false, modifiersOnly: false })).toBe("+^F9");
  expect(actionChoiceFor(NAV, `${NAV}(west)`, CHOICES)).toEqual({ choices: CHOICES, selected: "west", suffix: "" });
  expect(actionChoiceFor(NAV, NAV, [])).toBeNull();
});
