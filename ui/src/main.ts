import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "@karatala/ui-theme/tokens.css";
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

const params = new URLSearchParams(location.search);
const requestedScenario = params.get("scenario");
/**
 * The browser preview shows the real settings of the running app by default: the snapshot that AKGui writes to _debug.js, read only
 * (scripts/dev.ts serves it). The examples show only with ?source=examples or ?scenario=..., so they are never taken for real data.
 * The mode is in the address, so a reload keeps it. Without a snapshot the examples show, and the title bar says so.
 */
const wantsExamples = params.get("source") === "examples" || requestedScenario !== null;

interface Snapshot { state: SettingsState; modifiedAt: string }
let snapshotProblem = "";
async function readSnapshot(): Promise<Snapshot | undefined> {
  if (hasWebViewHost() || wantsExamples) return undefined;
  try {
    const reply = await fetch("/__dev/state", { cache: "no-store" }).then(response => response.json()) as { ok: boolean; state?: SettingsState; snapshotModifiedAt?: string; error?: string };
    if (reply.ok && reply.state) return { state: reply.state, modifiedAt: reply.snapshotModifiedAt ?? "" };
    snapshotProblem = reply.error ?? "unknown error";
  } catch (error) {
    snapshotProblem = (error as Error).message;
  }
  console.warn(`No app snapshot: ${snapshotProblem}. The examples are shown.`);
  return undefined;
}

/** "Snapshot of the app from 12:51, read only", with the day when it is not today. */
function snapshotNote(modifiedAt: string): string {
  const date = new Date(modifiedAt);
  if (Number.isNaN(date.getTime())) return "Snapshot of the app, read only";
  const today = date.toDateString() === new Date().toDateString();
  const time = new Intl.DateTimeFormat(undefined, today ? { hour: "2-digit", minute: "2-digit" } : { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }).format(date);
  return `Snapshot of the app from ${time}, read only`;
}
function start(snapshot?: Snapshot): void {
  const mock = hasWebViewHost() ? null : new BrowserMockBridge(isBrowserScenario(requestedScenario) ? requestedScenario : "default", snapshot?.state);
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
  const resetPreview = mock && !mock.readOnly ? () => { mock.resetExamples(); location.reload(); } : undefined;
  mount(App, { target, props: { store, onResetPreview: resetPreview, previewNote: !mock ? undefined : snapshot ? snapshotNote(snapshot.modifiedAt) : wantsExamples ? "Examples" : "Examples: no app snapshot (_debug.js)" } });

  // The browser preview plays the part of AKGui._populateSettingsPage.
  if (mock) window.SettingsPageBridge.applyState(structuredClone(mock.data));
}

// In WebView2 the page starts at once, so an early applyState from AHK is never lost. Only the snapshot preview waits for the snapshot.
if (!hasWebViewHost() && !wantsExamples) void readSnapshot().then(start);
else start();