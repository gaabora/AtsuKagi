import { describe, expect, test } from "bun:test";
import { createSettingsDevData } from "../host/fixtures";
import { isOk } from "../host/HostBridge";
import { ExampleDeviceHost } from "./ExampleDeviceHost";
import { axisSources, bitPlace, canBeOwn, emptyProfile, fieldAt, gestureOf, newAxis, newField, newRuleId, ruleWords } from "./profile";
import { DeviceStore } from "./store.svelte";

globalThis.document ??= { hidden: false } as Document;

async function open(scenario?: "default" | "k20" | "empty"): Promise<{ store: DeviceStore; host: ExampleDeviceHost }> {
  const host = new ExampleDeviceHost(scenario, () => store.catalog), store: DeviceStore = new DeviceStore(host);
  store.look = createSettingsDevData("default");
  await store.read();
  return { store, host };
}

describe("profile rules", () => {
  test("a new rule gets a free name, also when an axis has the first one", () => {
    const profile = emptyProfile();
    profile.axes.push(newAxis(profile, "HID.R03.P0001.L0000.U0037"));
    expect(newRuleId(profile)).toBe("Control2");
    expect(newField(profile, 3)).toMatchObject({ id: "Control2", reportId: 3, offset: 8, bits: 1, pressed: 1, guardByte: -1 });
  });

  test("a learned button has the bit of the samples, and a used bit is found", () => {
    const profile = emptyProfile(), candidate = { reportId: 3, offset: 18, pressed: 0 };
    const field = newField(profile, 0, candidate);
    expect(field).toMatchObject({ id: "LearnedR3B18", label: "Button 1", reportId: 3, offset: 18, pressed: 0 });
    profile.fields.push({ ...field, offset: 16, bits: 4 });
    expect(fieldAt(profile, candidate)?.id).toBe("LearnedR3B18");
    expect(fieldAt(profile, { ...candidate, offset: 20 })).toBeUndefined();
    expect(fieldAt(profile, { ...candidate, reportId: 4 })).toBeUndefined();
  });

  test("an axis rule can read the live axis, positions of the profile and its saved source", () => {
    const profile = emptyProfile();
    profile.fields.push({ ...newField(profile, 3), label: "Slider", kind: "absolute" }, { ...newField(profile, 3), id: "Other", kind: "button" });
    expect(axisSources(profile, { axis: "HID.A", axisLabel: "Dial" }, "HID.Old")).toEqual([{ value: "HID.A", label: "Dial" }, { value: "Custom.Control1", label: "Slider" }, { value: "HID.Old", label: "HID.Old" }]);
    expect(axisSources(emptyProfile(), undefined)).toEqual([]);
  });

  test("words of a rule", () => {
    expect(bitPlace(18)).toBe("byte 2, bit 2");
    expect(ruleWords({ ...newField(emptyProfile(), 1), kind: "absolute", offset: 16, bits: 8 })).toBe("position, byte 2, bit 0, 8 bits");
    expect(ruleWords({ ...newAxis(emptyProfile(), "HID.A"), step: 5 })).toBe("a step for each 5");
  });
});

describe("device store", () => {
  test("a call shows its result at once, and an old state is not sent again", async () => {
    const { store } = await open();
    expect(store.group?.id).toBe("k20");
    expect(store.isGroupRunning).toBe(false);
    const before = store.state;
    await store.read();
    expect(store.state).toBe(before);
    expect((await store.call("Start")).error).toContain("raw mode");
    expect(isOk(await store.call("UseK20Raw"))).toBe(true);
    expect(store.isGroupRunning).toBe(true);
  });

  test("the keys of a device are only for Haribol while it runs", async () => {
    const { store } = await open();
    await store.select("mouse");
    expect((await store.call("SetOwnKeys", true)).error).toContain("Start");
    await store.call("Start");
    await store.call("SetOwnKeys", true);
    expect(store.group).toMatchObject({ canOwnKeys: true, hasOwnKeys: true, areKeysHeld: true });
    await store.call("StopDevice");
    expect(store.group).toMatchObject({ hasOwnKeys: true, areKeysHeld: false });
    expect(["Custom.Chord_Win_D.press", "HID.R03.P000C.L0000.U0223.press", "Key.SC001E.VK41.E0.press", "Custom.Dial.press"].map(canBeOwn)).toEqual([true, true, false, false]);
  });

  test("only a single button has a gesture to choose", async () => {
    expect(["K20.Button01.press", "K20.Button01.hold", "Custom.Chord_Win_D.double", "K20.WheelPositive.step", "K20.Button01+K20.Button02.press", ""].map(gestureOf)).toEqual(["press", "hold", "double", undefined, undefined, undefined]);
    const { store } = await open();
    expect(isOk(await store.call("SetGesture", "hold"))).toBe(false);
  });

  test("RemapKeyTo is called Send a key for a device", async () => {
    const { store } = await open();
    const names = store.catalog.filter(item => item.key === "RemapKeyTo").map(item => item.label);
    for (const name of names) expect(name).toBe("Send a key");
    expect(store.catalog.length).toBeGreaterThan(0);
  });

  test("an unsaved draft can keep the user on the device, and the host hears about the guard once", async () => {
    const { store, host } = await open();
    store.setLeaveGuard(async () => false);
    store.setLeaveGuard(async () => false);
    await store.select("pad");
    await store.show("diagnostics");
    await store.close();
    expect([store.state?.selected, store.section]).toEqual(["k20", "devices"]);
    store.setLeaveGuard(null);
    await store.select("pad");
    expect(store.state?.selected).toBe("pad");
    expect(host.calls).toEqual([["SetCloseGuard", true], ["SetCloseGuard", false], ["Select", "pad"]]);
  });

  test("leaving the diagnostics ends finding and watching", async () => {
    const { store, host } = await open();
    await store.show("diagnostics");
    expect(store.state?.diagnostics?.rows.length).toBe(6);
    await store.show("devices");
    expect(host.calls).toEqual([["Find", ""], ["StopWatching"]]);
    expect(store.state?.diagnostics).toBeUndefined();
  });

  test("a failed call gives its problem", async () => {
    const store = new DeviceStore({ isExample: true, call: async () => { throw new Error("The window is gone"); } });
    expect(await store.call("Start")).toEqual({ ok: false, error: "The window is gone" });
    expect(store.error).toBe("The window is gone");
  });
});
