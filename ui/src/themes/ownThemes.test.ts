import { describe, expect, test } from "bun:test";
import { createFakeBridge, sampleState } from "../../test/fake-bridge";
import { SettingsStore } from "../settings/store.svelte";
import { themeColors } from "../theme";
import { formatOwnTheme, modeForPalette, readOwnTheme } from "./ownThemes";

function stateWithTheme() {
  const state = sampleState();
  state.generalPage!.sections![0].fields!.push({ key: "DarkTheme", control: "select", value: 1, options: [{ value: -1, label: "Auto" }, { value: 1, label: "KoMandir" }, { value: 0, label: "Light" }] });
  return state;
}

describe("own themes", () => {
  test("theme.ini keeps the colors and the name of the chosen theme", () => {
    const selection = { colors: { accent: "#112233", "status.left": "#445566" }, name: "My theme" };
    expect(readOwnTheme(formatOwnTheme("komandir", selection))).toEqual(selection);
    expect(formatOwnTheme("komandir", { colors: {} })).toBe("");
    expect(readOwnTheme("accent=red")).toEqual({ colors: {} });
    expect(modeForPalette("shravanam")).toBe("3");
  });

  test("changed colors go over the theme, and the accent also colors the selected row", () => {
    expect(themeColors("komandir").selection).toBe("#ffb22e");
    const colors = themeColors("komandir", { accent: "#112233", "status.left": "#445566" });
    expect(colors["status.left"]).toBe("#445566");
    expect(colors.selection).toBe("#112233");
    expect(colors["list.selectionBackground"]).toBe("#112233");
  });

  test("a chosen theme saves the built-in theme and theme.ini, and a failed save restores the colors", async () => {
    const saved: string[] = [];
    let fails = false;
    const store = new SettingsStore(createFakeBridge({ saveGeneralSetting: async (key, value) => { saved.push(`${key}=${value}`); return { ok: true }; }, saveOwnTheme: async text => { if (fails) return { ok: false, error: "Disk is full." }; saved.push(text); return { ok: true }; } }));
    store.applyState(stateWithTheme());
    expect(await store.saveTheme({ mode: "0", colors: { accent: "#112233" } })).toBe(true);
    expect(saved).toEqual(["DarkTheme=0", formatOwnTheme("light", { colors: { accent: "#112233" } })]);
    fails = true;
    expect(await store.saveTheme({ mode: "0", colors: { accent: "#445566" } })).toBe(false);
    expect(store.theme.colors).toEqual({ accent: "#112233" });
    expect(store.errors["general:DarkTheme"]).toBe("Disk is full.");
  });
});
