import { describe, expect, test } from "bun:test";
import { SettingsStore, PLUGINS_PAGE, pluginPageKey } from "./store.svelte";
import { createFakeBridge, sampleState } from "../../test/fake-bridge";

describe("SettingsStore", () => {
  test("a failed general save restores the old value and shows the error", async () => {
    const bridge = createFakeBridge({ saveGeneralSetting: async () => ({ ok: false, error: "Disk is full." }) });
    const store = new SettingsStore(bridge);
    store.applyState(sampleState());
    const field = store.state!.generalPage!.sections![0].fields![0];
    expect(await store.saveGeneralField(field, "Changed")).toBe(false);
    expect(field.value).toBe("Haribol!");
    expect(store.errors["general:WelcomeMessage"]).toBe("Disk is full.");
  });

  test("a thrown host call counts as a failed save", async () => {
    const bridge = createFakeBridge({ savePluginSetting: async () => { throw new Error("Host is gone."); } });
    const store = new SettingsStore(bridge);
    store.applyState(sampleState());
    const field = store.state!.plugins!.pages[0].sections![0].fields![0];
    expect(await store.savePluginField("First", field, "2")).toBe(false);
    expect(field.value).toBe(1);
    expect(store.errors["plugin:First:Option"]).toBe("Host is gone.");
  });

  test("a disabled selected page returns to Plugins and keeps the exact payload", async () => {
    const store = new SettingsStore(createFakeBridge());
    store.applyState(sampleState());
    store.page = pluginPageKey("First");
    expect(await store.togglePlugin("First", false)).toBe(true);
    expect(store.page).toBe(PLUGINS_PAGE);
    expect(store.visiblePluginPages.map(page => page.id)).toEqual(["Second"]);
    expect(store.state!.plugins!.pages.length).toBe(2);
  });

  test("preserveView keeps the page; a normal state push opens the requested page", () => {
    const store = new SettingsStore(createFakeBridge());
    store.applyState({ ...sampleState(), openPage: pluginPageKey("Second") });
    expect(store.page).toBe(pluginPageKey("Second"));
    store.applyState({ ...sampleState(), openPage: "general" }, { preserveView: true });
    expect(store.page).toBe(pluginPageKey("Second"));
  });

  test("log level -1 removes the plugin override", async () => {
    const store = new SettingsStore(createFakeBridge());
    store.applyState(sampleState());
    await store.setPluginDebugLevel("First", 4);
    expect(store.state!.plugins!.debugLevels.First).toBe(4);
    await store.setPluginDebugLevel("First", -1);
    expect(Object.hasOwn(store.state!.plugins!.debugLevels, "First")).toBe(false);
  });
});
