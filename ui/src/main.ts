import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "./styles.css";
import App from "./App.svelte";
import { AhkHostBridge, hasWebViewHost, type HostBridge } from "./host/HostBridge";
import { BrowserMockBridge } from "./host/BrowserMockBridge";
import { isBrowserScenario } from "./host/fixtures";
import { SettingsStore } from "./settings/store.svelte";
import type { ApplyStateOptions, LogEntry, SettingsState } from "./settings/types";

/** Global entry for AKGui. It keeps the protocol of includes/ui/app.js: applyState, refresh and appendLogs. */
export interface SettingsPageBridgeApi {
  applyState(state: SettingsState, options?: ApplyStateOptions): void;
  refresh(): void;
  appendLogs(entries: LogEntry[]): void;
  /** AKGui calls it on Alt+F4 or a tray close while the page has unsaved changes (SetCloseGuard). The page asks, then closes or stays. */
  requestClose(): void;
}
declare global {
  interface Window { SettingsPageBridge?: SettingsPageBridgeApi }
}

const requestedScenario = new URLSearchParams(location.search).get("scenario");
const mock = hasWebViewHost() ? null : new BrowserMockBridge(isBrowserScenario(requestedScenario) ? requestedScenario : "default");
const bridge: HostBridge = mock ?? new AhkHostBridge();
const store = new SettingsStore(bridge);

// Install the bridge before mount, so a state push that comes early is kept in the store.
window.SettingsPageBridge = {
  applyState: (state, options) => store.applyState(state, options),
  refresh: () => store.ensureVisiblePage(),
  appendLogs: entries => store.appendLogs(entries),
  requestClose: () => { void store.closeSettings(); },
};

const target = document.getElementById("root");
if (!target) throw new Error("The settings window could not start. Reload the window.");
const resetPreview = mock ? () => { mock.resetExamples(); location.reload(); } : undefined;
mount(App, { target, props: { store, onResetPreview: resetPreview } });

// The browser preview plays the part of AKGui._populateSettingsPage.
if (mock) window.SettingsPageBridge.applyState(structuredClone(mock.data));
