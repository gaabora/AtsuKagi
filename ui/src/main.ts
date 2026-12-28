import { mount } from "svelte";
import "@karatala/ui-theme/komandir.css";
import "@karatala/ui/controls.css";
import "@karatala/ui-theme/tokens.css";
import "./styles.css";
import App from "./App.svelte";
import HotkeyModeSample from "./hotkeys/modes/HotkeyModeSample.svelte";
import { applyTheme } from "./theme";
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
  /** AKGui calls it after a window color changed, also from the dock or the stash, so the Window colors page reads them again. */
  windowColorsChanged(): void;
}
declare global {
  interface Window { SettingsPageBridge?: SettingsPageBridgeApi }
}

const params = new URLSearchParams(location.search);
const requestedScenario = params.get("scenario");
/**
 * The browser preview shows the running app: the snapshot that AKGui writes to _debug.js, with the rules, metrics and disks that
 * scripts/dev.ts reads from the same folder. Changes work as in the app, but only in this page; a reload reads the snapshot again.
 * Any address shows it. Invented data shows only with ?scenario=... (tests and error states, labelled "Examples")
 * or when there is no snapshot, and the title bar says so.
 */
const wantsExamples = requestedScenario !== null;
// The old ?source=examples and ?source=debug addresses open the same page; the address drops the word.
if (params.has("source")) { params.delete("source"); history.replaceState(null, "", `${location.pathname}${params.size ? `?${params}` : ""}${location.hash}`); }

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

/** "App 12:51, not saved", with the day when it is not today. */
function snapshotNote(modifiedAt: string): string {
  const date = new Date(modifiedAt);
  if (Number.isNaN(date.getTime())) return "App, not saved";
  const today = date.toDateString() === new Date().toDateString();
  const time = new Intl.DateTimeFormat(undefined, today ? { hour: "2-digit", minute: "2-digit" } : { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }).format(date);
  return `App ${time}, not saved`;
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
    windowColorsChanged: () => store.windowColorsChanged(),
  };

  const target = document.getElementById("root");
  if (!target) throw new Error("The settings window could not start. Reload the window.");
  const resetPreview = !mock ? undefined : mock.fromApp ? () => location.reload() : () => { mock.resetExamples(); location.reload(); };
  const resetLabel = mock?.fromApp ? "Undo changes" : "Reset examples";
  const previewNote = !mock ? undefined : snapshot ? snapshotNote(snapshot.modifiedAt) : wantsExamples ? "Examples" : `Examples: no app snapshot (${snapshotProblem || "_debug.js"}). Open the settings in Haribol once to write it.`;
  mount(App, { target, props: { store, onResetPreview: resetPreview, resetLabel, previewNote } });

  // The browser preview plays the part of AKGui._populateSettingsPage.
  if (mock) window.SettingsPageBridge.applyState(structuredClone(mock.data));
}

/** ?scenario=hotkey-mode shows only the sample of a hotkey mode, in the browser preview. &theme=light shows it light. */
function startHotkeyModeSample(): void {
  applyTheme(params.get("theme") === "light" ? "light" : "komandir");
  document.title = "Hotkey mode sample";
  const target = document.getElementById("root");
  if (target) mount(HotkeyModeSample, { target });
}

// In WebView2 the page starts at once, so an early applyState from AHK is never lost. Only the snapshot preview waits for the snapshot.
if (!hasWebViewHost() && requestedScenario === "hotkey-mode") startHotkeyModeSample();
else if (!hasWebViewHost() && !wantsExamples) void readSnapshot().then(start);
else start();