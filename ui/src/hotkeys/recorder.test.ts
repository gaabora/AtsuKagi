// Port of includes/ui/dev/browser.test.js "action recorder repairs a bare navigation shortcut".
import { expect, test } from "bun:test";
import { ESCAPE_GRACE_MS, HotkeyRecorderModel, singleKeyOf, type RecorderRequest } from "./recorder.svelte";
import { fieldControl, keyListOf } from "../settings/keyFields";
import { findHotkeyOwner, hotkeyIdentity } from "./conflicts";
import type { FieldDescriptor, SettingsPageDescriptor } from "../settings/types";
import { readFileSync } from "node:fs";
import { RISKY_KEYS, SHIFT_RISKY_KEYS, actionChoiceFor, composeManualHotkey, humanizeHotkey, isRiskyHotkey, riskyHotkeyReason, withHotkeyFlags } from "../settings/hotkeys";
import { createFakeBridge } from "../../test/fake-bridge";

const NAV = "RachanaCommand";
const CHOICES = ["play", "stop", "record-midi", "toggle-metronome", "toggle-loop", "undo", "redo", "track-previous", "track-next", "toggle-control-surface-screen"];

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

  recorder.choiceValue = "play";
  expect(await recorder.apply()).toBe(true);
  expect(calls.pop()).toEqual(["^CapsLock", false, `${NAV}(play)`]);

  open(recorder, "F24", `${NAV}(stop,q)`, CHOICES, calls);
  expect(recorder.choiceValue).toBe("stop");
  recorder.choiceValue = "undo";
  await recorder.apply();
  expect(calls.pop()![2]).toBe(`${NAV}(undo, q)`);
});

test("an action without choices saves its own handler", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const calls: unknown[][] = [];
  open(recorder, "^CapsLock", "ToggleWorkspaceOverview", [], calls);
  expect(recorder.choice).toBeNull();
  await recorder.apply();
  expect(calls.pop()![2]).toBe("ToggleWorkspaceOverview");
});

test("risky keys need the explicit option, and keys outside recording are ignored", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const calls: unknown[][] = [];
  // A new Esc hotkey: the action had F2 before.
  open(recorder, "F2", "ToggleWorkspaceOverview", [], calls);
  recorder.pendingRaw = "Esc";
  expect(await recorder.apply()).toBe(false);
  expect(recorder.error).toContain("Risky hotkey blocked: Esc alone");
  expect(calls.length).toBe(0);
  recorder.setOption("allowRisky", true);
  expect(await recorder.apply()).toBe(true);
  expect(calls.pop()).toEqual(["Esc", true, "ToggleWorkspaceOverview"]);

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
  expect(isRiskyHotkey("XButton2")).toBe(false);
  expect(withHotkeyFlags("^F1", true, true)).toBe("~*^F1");
  expect(composeManualHotkey({ modifiers: ["Ctrl", "Shift"], sideSpecific: false, key: "F9", prefixKey: "", useCustomModifier: false, modifiersOnly: false })).toBe("+^F9");
  expect(actionChoiceFor(NAV, `${NAV}(redo)`, CHOICES)).toEqual({ choices: CHOICES, selected: "redo", suffix: "" });
  expect(actionChoiceFor(NAV, NAV, [])).toBeNull();
});

test("Escape first cancels recording and keeps the old hotkey, then the next Escape closes the window", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge({ kind: "ahk", startHotkeyRecording: async () => ({ success: true }) }));
  recorder.open({ title: "Assign", hotkey: "^F2", defaultHotkey: "", trigger: null, save: async () => ({ ok: true }) });
  expect(recorder.tab).toBe("auto");
  await recorder.toggleRecording();
  expect(recorder.recording).toBe(true);
  // A held modifier shows live and changes nothing yet.
  recorder.onRecorded({ raw: "!", display: "Alt", final: false });
  expect(recorder.liveRaw).toBe("!");
  expect(recorder.pendingRaw).toBe("^F2");

  // AHK reports the Escape: recording stops, the old value returns and the window stays open.
  recorder.onRecorded({ raw: "Escape" });
  expect(recorder.recording).toBe(false);
  expect(recorder.pendingRaw).toBe("^F2");
  expect(recorder.request).not.toBeNull();
  // The same key press also reaches the page: the window keeps it.
  expect(recorder.takeEscape()).toBe(true);
  // A later Escape is for the window.
  expect(recorder.takeEscape()).toBe(false);

  // Escape in the page while recording cancels too, and a late one after the grace time goes to the window.
  await recorder.toggleRecording();
  expect(recorder.takeEscape()).toBe(true);
  expect(recorder.recording).toBe(false);
  expect(recorder.takeEscape(Date.now() + ESCAPE_GRACE_MS + 1)).toBe(false);
  recorder.close();
});

test("the browser preview opens on Manual Setup", () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  recorder.open({ title: "Assign", hotkey: "", defaultHotkey: "", trigger: null, save: async () => ({ ok: true }) });
  expect(recorder.canRecord).toBe(false);
  expect(recorder.tab).toBe("manual");
});

test("hotkey identity ignores flags, case and modifier order", () => {
  expect(hotkeyIdentity("~*!^w")).toBe(hotkeyIdentity("^!W"));
  expect(hotkeyIdentity("CapsLock & w")).toBe(hotkeyIdentity("capslock & W"));
  expect(hotkeyIdentity("#Escape")).toBe(hotkeyIdentity("#Esc"));
  expect(hotkeyIdentity("#Left")).not.toBe(hotkeyIdentity("#!Left"));
  expect(hotkeyIdentity("")).toBe("");
});

test("a conflict names the other action or field and skips the edited assignment", () => {
  const field: FieldDescriptor = { key: "ToggleKey", label: "Toggle", control: "hotkey", value: "#F5" };
  const pages: SettingsPageDescriptor[] = [{ id: "Workspaces", title: "Workspaces", actions: [{ action: "Move", label: "Move window" }], sections: [{ fields: [field] }] }];
  const sources = { entries: [{ hotKey: "^!Left", action: "Move(west)" }], pluginPages: pages };
  expect(findHotkeyOwner(sources, "!^left")).toEqual({ label: "Workspaces: Move window (west)", hotkey: "^!Left" });
  expect(findHotkeyOwner(sources, "^!Left", { hotkey: "^!Left" })).toBeNull();
  expect(findHotkeyOwner(sources, "~#F5")?.field).toEqual({ scope: "plugin", pluginId: "Workspaces", field });
  expect(findHotkeyOwner(sources, "#F5", { field })).toBeNull();
  expect(findHotkeyOwner(sources, "F7")).toBeNull();
});

test("Replace removes the other assignment first and stops when that fails", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const steps: string[] = [];
  let removeResult = { ok: false, error: "Hotkey to remove was not found: ^w" };
  recorder.open({
    title: "Assign", hotkey: "", defaultHotkey: "", trigger: null,
    save: async hotkey => { steps.push(`save ${hotkey}`); return { ok: true }; },
    findConflict: hotkey => hotkeyIdentity(hotkey) === hotkeyIdentity("^w") ? { owner: "Workspaces: Close", replace: async () => { steps.push("remove"); return removeResult; } } : null,
  });
  recorder.chooseKey("W");
  recorder.toggleModifier("Ctrl");
  expect(recorder.conflict?.owner).toBe("Workspaces: Close");
  expect(await recorder.apply()).toBe(false);
  expect(steps).toEqual(["remove"]);
  expect(recorder.error).toContain("Could not remove Ctrl + W from Workspaces: Close");

  removeResult = { ok: true, error: "" };
  expect(await recorder.apply()).toBe(true);
  expect(steps).toEqual(["remove", "remove", "save ^W"]);
});

test("Replace of another action entry is one save call that takes the hotkey (ReplaceHotkey)", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const steps: string[] = [];
  recorder.open({
    title: "Assign", hotkey: "", defaultHotkey: "", trigger: null, canTake: true,
    save: async (hotkey, _allowRisky, _handler, takeFrom) => { steps.push(`save ${hotkey} from ${takeFrom}`); return { ok: false, error: "Hotkey bind failed" }; },
    findConflict: hotkey => hotkeyIdentity(hotkey) === hotkeyIdentity("^w") ? { owner: "Workspaces: Close", takeFrom: "^w", replace: async () => { steps.push("remove"); return { ok: true }; } } : null,
  });
  recorder.chooseKey("W");
  recorder.toggleModifier("Ctrl");
  expect(await recorder.apply()).toBe(false);
  expect(steps).toEqual(["save ^W from ^w"]);
  expect(recorder.error).toBe("Hotkey bind failed");
});
test("keys that AHK reports while recording are kept as they are: mouse buttons 4 and 5, the wheel, F24, NumPad keys and media keys", async () => {
  const saved: string[] = [];
  const recorder = new HotkeyRecorderModel(createFakeBridge({ kind: "ahk", startHotkeyRecording: async () => ({ success: true }) }));
  recorder.open({ title: "Assign", hotkey: "", defaultHotkey: "", trigger: null, save: async next => { saved.push(next); return { ok: true }; } });
  for (const raw of ["XButton1", "^XButton2", "WheelLeft", "+WheelRight", "F24", "NumpadEnd", "^NumpadEnter", "Media_Play_Pause", "Browser_Back", "AppsKey", "PrintScreen", "<^>!K"]) {
    await recorder.toggleRecording();
    recorder.onRecorded({ raw });
    recorder.stopRecording();
    expect(recorder.pendingRaw).toBe(raw);
    expect(await recorder.apply()).toBe(true);
    expect(saved.pop()).toBe(raw);
  }
});

test("a custom combination is recorded as held key & key", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge({ kind: "ahk", startHotkeyRecording: async () => ({ success: true }) }));
  recorder.open({ title: "Assign", hotkey: "", defaultHotkey: "", trigger: null, save: async () => ({ ok: true }) });
  recorder.setOption("customModifier", true);
  await recorder.toggleRecording();
  recorder.onRecorded({ raw: "CapsLock" });
  recorder.onRecorded({ raw: "XButton1" });
  expect(recorder.pendingRaw).toBe("CapsLock & XButton1");
});

test("risky hotkeys: keys people need alone, the same list as the host", () => {
  for (const hotkey of ["LButton", "RButton", "Space", "Enter", "NumpadEnter", "Esc", "Tab", "BS", "Delete", "Up", "WheelDown", "a", "vk41", "1", "/", "Numpad5", "LCtrl", "Shift", "LWin", "*Space", "+a", "+Left", "$Enter up"]) expect({ hotkey, risky: isRiskyHotkey(hotkey) }).toEqual({ hotkey, risky: true });
  for (const hotkey of ["XButton1", "XButton2", "MButton", "WheelLeft", "WheelRight", "F1", "F24", "Media_Play_Pause", "Browser_Back", "Launch_App2", "CapsLock", "PrintScreen", "Pause", "ScrollLock", "AppsKey", "NumpadAdd", "^a", "#Space", "!Esc", "^+a", "CapsLock & w", "~Space", "~*RButton", "+F1", ""]) expect({ hotkey, risky: isRiskyHotkey(hotkey) }).toEqual({ hotkey, risky: false });
  expect(riskyHotkeyReason("Space")).toContain("Space alone");
  // The host list in includes/AKApp.ahk and this copy must match, with the same reasons.
  const source = readFileSync(new URL("../../../includes/AKApp.ahk", import.meta.url), "utf8");
  const maps = new Map([...source.matchAll(/static (\w+) := Map\(([\s\S]*?)\)\r?\n/g)].map(match => [match[1]!, match[2]!]));
  const pairs = (text: string) => [...text.matchAll(/"([^"]+)",\s*(?:"([^"]*)"|true)/g)].map(match => [match[1]!, match[2] ?? true] as const);
  expect(Object.fromEntries(pairs(maps.get("RISKY_KEYS") ?? ""))).toEqual(RISKY_KEYS);
  expect(pairs(maps.get("SHIFT_RISKY_KEYS") ?? "").map(([key]) => key).sort()).toEqual([...SHIFT_RISKY_KEYS].sort());
});

test("an old risky hotkey can keep its key; a new one needs the option", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const calls: unknown[][] = [];
  open(recorder, "XButton2", "ToggleWorkspaceOverview", [], calls);
  expect(await recorder.apply()).toBe(true);
  recorder.open({ title: "Assign", hotkey: "", defaultHotkey: "", trigger: null, save: async () => ({ ok: true }) });
  recorder.pendingRaw = "RButton";
  expect(await recorder.apply()).toBe(false);
  recorder.open({ title: "Assign", hotkey: "RButton", defaultHotkey: "", trigger: null, save: async () => ({ ok: true }) });
  expect(await recorder.apply()).toBe(true);
});

test("a modifiers setting saves only modifier keys, with no risky check and no conflicts", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const saved: string[] = [];
  recorder.open({ title: "Choose Switch keys", hotkey: "!+", defaultHotkey: "!+", trigger: null, kind: "modifiers", save: async value => { saved.push(value); return { ok: true }; } });
  expect(recorder.options.modifiersOnly).toBe(true);
  expect(recorder.modifiers).toEqual(["Alt", "Shift"]);
  recorder.toggleModifier("Alt");
  recorder.toggleModifier("Ctrl");
  expect(await recorder.apply()).toBe(true);
  expect(saved.pop()).toBe("+^");
  recorder.open({ title: "Choose", hotkey: "^", defaultHotkey: "", trigger: null, kind: "modifiers", save: async value => { saved.push(value); return { ok: true }; } });
  recorder.toggleModifier("Ctrl");
  expect(await recorder.apply()).toBe(false);
  expect(recorder.error).toMatch(/No modifier keys/);
  expect(saved.length).toBe(0);
});

test("a held key setting takes one key, a modifier alone with its side, and no risky check", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const saved: string[] = [];
  recorder.open({ title: "Choose Sticky resize modifier", hotkey: "LShift", defaultHotkey: "LShift", trigger: null, kind: "key", save: async value => { saved.push(value); return { ok: true }; } });
  expect(recorder.options.sideModifiers).toBe(true);
  expect(recorder.modifiers).toEqual(["LShift"]);
  recorder.toggleModifier("RCtrl");
  expect(recorder.pendingRaw).toBe("RCtrl");
  expect(await recorder.apply()).toBe(true);
  expect(saved.pop()).toBe("RCtrl");
  recorder.open({ title: "Choose", hotkey: "LCtrl", defaultHotkey: "", trigger: null, kind: "key", save: async value => { saved.push(value); return { ok: true }; } });
  recorder.chooseKey("CapsLock");
  expect(recorder.modifiers).toEqual([]);
  expect(await recorder.apply()).toBe(true);
  expect(saved.pop()).toBe("CapsLock");
  expect(singleKeyOf("<+")).toBe("LShift");
  expect(singleKeyOf(">^")).toBe("RCtrl");
  expect(singleKeyOf("e")).toBe("e");
  expect(singleKeyOf("^e")).toBe("");
  expect(singleKeyOf("<+<^")).toBe("");
});

test("key fields: keyKind wins over control, and a key list splits on commas", () => {
  expect(fieldControl({ control: "hotkey", keyKind: "key" })).toBe("key");
  expect(fieldControl({ control: "text", keyKind: "other" })).toBe("text");
  expect(fieldControl({ control: "Modifiers" })).toBe("modifiers");
  expect(keyListOf(" e, f,, q ")).toEqual(["e", "f", "q"]);
  expect(keyListOf("")).toEqual([]);
});

test("keys for an action without its values are not saved, and the other owner keeps them until the caller saves", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge());
  const steps: string[] = [];
  const conflict = { owner: "A field", replace: async () => { steps.push("replace"); return { ok: true }; } };
  const open = (defers: boolean) => recorder.open({
    title: "Assign", hotkey: "", defaultHotkey: "", trigger: null, findConflict: () => conflict, defers: () => defers,
    save: async (hotkey, _risky, _handler, _takeFrom, waiting) => { steps.push(`save ${hotkey} ${waiting ? waiting.owner : "free"}`); return { ok: true }; },
  });
  open(true);
  recorder.pendingRaw = "^F8";
  expect(await recorder.apply()).toBe(true);
  expect(steps.splice(0)).toEqual(["save ^F8 A field"]);
  open(false);
  recorder.pendingRaw = "^F8";
  expect(await recorder.apply()).toBe(true);
  expect(steps).toEqual(["replace", "save ^F8 free"]);
});
test("the first complete combination ends the recording at once, with no timer", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge({ kind: "ahk", startHotkeyRecording: async () => ({ success: true }) }));
  recorder.open({ title: "Assign", hotkey: "F2", defaultHotkey: "", trigger: null, save: async () => ({ ok: true }) });
  await recorder.startOnOpen();
  expect(recorder.recording).toBe(true);
  recorder.onRecorded({ raw: "^", final: false });
  recorder.onRecorded({ raw: "^+", final: false });
  expect(recorder.liveRaw).toBe("^+");
  recorder.onRecorded({ raw: "^+K", final: true });
  expect(recorder.recording).toBe(false);
  expect(recorder.pendingRaw).toBe("^+K");
  // A host without the final flag: a report with a key is final.
  await recorder.toggleRecording();
  recorder.onRecorded({ raw: "!F3" });
  expect([recorder.recording, recorder.pendingRaw]).toEqual([false, "!F3"]);
});

test("mouse buttons count only over the recording area, never the left and right buttons", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge({ kind: "ahk", startHotkeyRecording: async () => ({ success: true }) }));
  recorder.open({ title: "Assign", hotkey: "F2", defaultHotkey: "", trigger: null, save: async () => ({ ok: true }) });
  await recorder.startOnOpen();
  const none = { ctrlKey: false, altKey: false, shiftKey: false, metaKey: false };
  expect(recorder.recordMouse(0, none)).toBe(false);
  expect(recorder.recordMouse(2, none)).toBe(false);
  expect(recorder.recording).toBe(true);
  expect(recorder.recordMouse(3, { ...none, ctrlKey: true })).toBe(true);
  expect([recorder.recording, recorder.pendingRaw]).toEqual([false, "^XButton1"]);
  // Not recording: the wheel scrolls as usual.
  expect(recorder.recordMouse("WheelUp", none)).toBe(false);
  await recorder.toggleRecording();
  recorder.setOption("sideModifiers", true);
  recorder.onRecorded({ raw: ">^", final: false });
  expect(recorder.recordMouse("WheelDown", { ...none, ctrlKey: true })).toBe(true);
  expect(recorder.pendingRaw).toBe(">^WheelDown");
});

test("the left and right buttons count over the recording area when a modifier is held", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge({ kind: "ahk", startHotkeyRecording: async () => ({ success: true }) }));
  recorder.open({ title: "Assign", hotkey: "F2", defaultHotkey: "", trigger: null, save: async () => ({ ok: true }) });
  await recorder.startOnOpen();
  const none = { ctrlKey: false, altKey: false, shiftKey: false, metaKey: false };
  expect(recorder.recordMouse(0, { ...none, ctrlKey: true, shiftKey: true })).toBe(true);
  expect([recorder.recording, recorder.pendingRaw]).toEqual([false, "^+LButton"]);
  await recorder.toggleRecording();
  // The modifiers that the host reports win over the flags of the mouse event.
  recorder.onRecorded({ raw: "!", final: false });
  expect(recorder.recordMouse(2, none)).toBe(true);
  expect(recorder.pendingRaw).toBe("!RButton");
  await recorder.toggleRecording();
  expect(recorder.recordMouse(1, none)).toBe(true);
  expect(recorder.pendingRaw).toBe("MButton");
});

test("focus loss and Save stop the recording and keep the hotkey from before", async () => {
  const saved: string[] = [];
  const recorder = new HotkeyRecorderModel(createFakeBridge({ kind: "ahk", startHotkeyRecording: async () => ({ success: true }) }));
  recorder.open({ title: "Assign", hotkey: "F2", defaultHotkey: "", trigger: null, save: async next => { saved.push(next); return { ok: true }; } });
  await recorder.startOnOpen();
  recorder.onRecorded({ raw: "^", final: false });
  recorder.onBlur();
  expect([recorder.recording, recorder.pendingRaw, recorder.liveRaw]).toEqual([false, "F2", ""]);
  await recorder.toggleRecording();
  expect(await recorder.apply()).toBe(true);
  expect(saved).toEqual(["F2"]);
});

test("modifiers alone end when the last one goes up, and a key setting retries a wrong combination", async () => {
  const recorder = new HotkeyRecorderModel(createFakeBridge({ kind: "ahk", startHotkeyRecording: async () => ({ success: true }) }));
  recorder.open({ title: "Choose", hotkey: "!", defaultHotkey: "", trigger: null, kind: "modifiers", save: async () => ({ ok: true }) });
  await recorder.startOnOpen();
  recorder.onRecorded({ raw: "!+", final: false });
  recorder.onRecorded({ raw: "!", final: false });
  expect(recorder.recording).toBe(true);
  recorder.onRecorded({ raw: "!+", final: true });
  expect([recorder.recording, recorder.pendingRaw]).toEqual([false, "!+"]);
  recorder.open({ title: "Choose", hotkey: "LShift", defaultHotkey: "", trigger: null, kind: "key", save: async () => ({ ok: true }) });
  await recorder.startOnOpen();
  recorder.onRecorded({ raw: "<^E", final: true });
  expect(recorder.recording).toBe(true);
  expect(recorder.error).toContain("one key only");
  recorder.onRecorded({ raw: ">+", final: true });
  expect([recorder.recording, recorder.pendingRaw]).toEqual([false, "RShift"]);
});

test("a key shows and compares by its place on the keyboard, in every layout", () => {
  expect(humanizeHotkey("!у")).toBe("Alt + E");
  expect(humanizeHotkey("^vk45")).toBe("Ctrl + E");
  expect(["1Joy2", "1JoyPadUp", "2joystickleft", "^1JoyUMax", "1JoyPOV"].map(humanizeHotkey)).toEqual(["Gamepad 1 Button 2", "Gamepad 1 D-Pad Up", "Gamepad 2 Stick Left", "Ctrl + Gamepad 1 Axis U High", "Gamepad 1 D-Pad"]);
  expect(humanizeHotkey("#vkBA")).toBe("Win + ;");
  expect(humanizeHotkey("+ж")).toBe("Shift + ;");
  expect(humanizeHotkey("!e")).toBe("Alt + E");
  expect(hotkeyIdentity("!у")).toBe(hotkeyIdentity("!E"));
  expect(hotkeyIdentity("^vk45")).toBe(hotkeyIdentity("^e"));
  expect(hotkeyIdentity("^б")).toBe(hotkeyIdentity("^,"));
  expect(hotkeyIdentity("CapsLock & ц")).toBe(hotkeyIdentity("CapsLock & w"));
  expect(hotkeyIdentity("!у")).not.toBe(hotkeyIdentity("!y"));
});
