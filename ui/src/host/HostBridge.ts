// Typed port of includes/ui/classes/AhkHostBridge.js.
// Host method names must stay equal to the callbacks that includes/AKGui.ahk registers with AddCallbackToScript.

import type { MetricsReply, MetricsRequest } from "../metrics/history";
import type { DriveVolumesReply } from "../metrics/drives";
import type { SwapRule, SwapRulesReply } from "../swap/rules";
import type { OpenWindowsReply, WindowExclusions } from "../settings/types";
import type { ThemeFile } from "@karatala/karatala-ts/app-theme";
import type { WindowColorsReply } from "../windowColors/colors";

export interface HostResult { ok?: boolean | number; success?: boolean | number; error?: string; [key: string]: unknown }

export interface ThemeFilesReply extends HostResult { themes?: ThemeFile[] }

export type WorkspaceCommand = "overview" | "restore";

export interface HostBridge {
  readonly kind: "ahk" | "browser";
  saveGeneralSetting(key: string, value: unknown): Promise<HostResult>;
  savePluginSetting(pluginId: string, key: string, value: unknown): Promise<HostResult>;
  togglePlugin(pluginId: string, enabled: boolean): Promise<HostResult>;
  setPluginDebugLevel(pluginId: string, level: number): Promise<HostResult>;
  getAutomations(): Promise<HostResult>;
  /** Reads the Metrics Logger history (read only, one period of at most 32 days). */
  getMetricsHistory(request: MetricsRequest): Promise<MetricsReply>;
  /** Disks and volumes now (Metrics Logger, read only). */
  getDriveVolumes(): Promise<DriveVolumesReply>;
  /** Swap Buttons Handler rules with their errors and warnings. */
  getSwapRules(): Promise<SwapRulesReply>;
  /** Saves the rules only when all are valid; otherwise ok is false and each rule carries its errors. */
  saveSwapRules(rules: SwapRule[]): Promise<SwapRulesReply>;
  saveAutomations(automationData: unknown): Promise<HostResult>;
  runAutomation(automationId: string): Promise<HostResult>;
  testAutomationAction(automationId: string): Promise<HostResult>;
  enableAutomation(automationId: string): Promise<HostResult>;
  disableAutomation(automationId: string): Promise<HostResult>;
  toggleAutomation(automationId: string): Promise<HostResult>;
  showLowBatteryOsd(): Promise<HostResult>;
  showTimeUntilSleep(): Promise<HostResult>;
  saveSyntheticWorkspaceAppearance(workspaceId: string, customName: string, customColor: string): Promise<HostResult>;
  resetSyntheticWorkspaceAppearance(workspaceId: string): Promise<HostResult>;
  runSyntheticWorkspaceSettingsAction(command: WorkspaceCommand): Promise<HostResult>;
  /** Without exclusions the hotkey keeps the windows it has. Empty lists remove them. */
  saveHotkey(oldHotKey: string, hotKey: string, action: string, allowRiskyHotkeys?: boolean, exclusions?: WindowExclusions): Promise<HostResult>;
  addHotkey(hotKey: string, action: string, allowRiskyHotkeys?: boolean, exclusions?: WindowExclusions): Promise<HostResult>;
  removeHotkey(hotKey: string): Promise<HostResult>;
  /** Moves takeFromHotKey from its action to this action in one step; oldHotKey is this action's hotkey or "". Nothing changes on failure. */
  replaceHotkey(oldHotKey: string, hotKey: string, action: string, takeFromHotKey: string, allowRiskyHotkeys?: boolean, exclusions?: WindowExclusions): Promise<HostResult>;
  /** The open programs, one entry for each (read only). */
  getOpenWindows(): Promise<OpenWindowsReply>;
  /** Saves a shared window list; oldName "" adds one. A new name goes to every hotkey that uses the list. The reply has the new windowLists and hotkeys. */
  saveWindowList(oldName: string, name: string, windows: string[]): Promise<HostResult>;
  /** Deletes a shared window list, also from the hotkeys that use it. The reply is the same. */
  deleteWindowList(name: string): Promise<HostResult>;
  /** One color for each program (lib/WindowLook.ahk): programs with a saved color or an open window, with icons (read only). */
  getWindowColors(): Promise<WindowColorsReply>;
  /** color is "auto" or "#RRGGBB". The program needs no open window. The dock and the stash handles change at once. */
  setWindowColor(program: string, color: string): Promise<HostResult>;
  /** Opens the picture of a window of the program; a click there saves the color, and the host calls SettingsPageBridge.windowColorsChanged. */
  pickWindowColor(program: string): Promise<HostResult>;
  /** The own themes: the files themes/<name>.ini beside the app config. */
  getThemeFiles(): Promise<ThemeFilesReply>;
  saveThemeFile(name: string, text: string): Promise<HostResult>;
  deleteThemeFile(name: string): Promise<HostResult>;
  /** Saves theme.ini, the colors in use. Empty text means no own colors. */
  saveOwnTheme(text: string): Promise<HostResult>;
  /** Checks an action text and saves nothing. ok is false when parameterProblems has entries. */
  checkAction(action: string): Promise<HostResult>;
  startHotkeyRecording(options: unknown): Promise<HostResult>;
  stopHotkeyRecording(): Promise<unknown>;
  clearLogs(): Promise<void>;
  setLogPageActive(active: boolean): Promise<void>;
  closeSettings(): Promise<void>;
  /** Tells the host that the page has unsaved changes, so a window close asks the page first. */
  setCloseGuard(active: boolean): Promise<void>;
  minimize(): Promise<void>;
  /** Opens the file dialog of Windows. kind "program" lists programs, otherwise sound files. Returns "" when cancelled. */
  browseForFile(currentPath?: string, kind?: "program"): Promise<string>;
  openDevTools(): Promise<boolean>;
}

export function isOk(result: HostResult | null | undefined): boolean {
  return result?.ok === true || result?.ok === 1;
}

/** Same normalization as AhkHostBridge._parseHostResult: JSON text, plain error text, objects and truthy values. */
export function parseHostResult(result: unknown): HostResult {
  if (result == null) return { ok: false, error: "Empty host response" };
  if (typeof result === "string") {
    const text = result.trim();
    if (!text) return { ok: false, error: "Empty host response" };
    try {
      return JSON.parse(text) as HostResult;
    } catch {
      return { ok: false, error: text };
    }
  }
  if (typeof result === "object") return result as HostResult;
  return { ok: !!result };
}

type HostFunction = (...args: unknown[]) => unknown;
type HostObject = Record<string, HostFunction | undefined> & { gui?: { Minimize?: () => void } };
interface WebViewMessageEvent { data?: unknown }
interface WebViewChannel {
  hostObjects?: { sync?: HostObject };
  addEventListener?(type: "message", listener: (event: WebViewMessageEvent) => void): void;
}
declare global {
  interface Window { chrome?: { webview?: WebViewChannel } }
}

interface PendingWorkspaceAction {
  resolve(result: HostResult): void;
  acknowledged: boolean;
  resultReceived: boolean;
  result: HostResult | null;
  timer: ReturnType<typeof setTimeout> | null;
}

const WORKSPACE_ACTION_TIMEOUT_MS = 20000;

export function hasWebViewHost(): boolean {
  try {
    return Boolean(window.chrome?.webview?.hostObjects);
  } catch {
    return false;
  }
}

/** Calls the AHK host objects that WebView2 exposes as window.chrome.webview.hostObjects.sync. */
export class AhkHostBridge implements HostBridge {
  readonly kind = "ahk";
  private host: HostObject | null;
  private workspaceActionRequests = new Map<string, PendingWorkspaceAction>();
  private workspaceActionSequence = 0;
  private workspaceActionChannel: WebViewChannel | null = null;

  constructor() {
    this.host = this.resolveHost();
  }

  private resolveHost(): HostObject | null {
    try {
      return window.chrome?.webview?.hostObjects?.sync ?? null;
    } catch (error) {
      console.error("Error accessing host objects:", error);
      return null;
    }
  }

  private call(name: string, ...args: unknown[]): unknown {
    const fn = this.host?.[name];
    if (typeof fn !== "function") throw new Error(`${name} is not available on host object`);
    return fn.apply(this.host, args);
  }

  private async callParsed(name: string, ...args: unknown[]): Promise<HostResult> {
    return parseHostResult(this.call(name, ...args));
  }

  saveGeneralSetting(key: string, value: unknown) { return this.callParsed("SaveGeneralSetting", `${key || ""}`, JSON.stringify(value)); }
  savePluginSetting(pluginId: string, key: string, value: unknown) { return this.callParsed("SavePluginSetting", `${pluginId || ""}`, `${key || ""}`, JSON.stringify(value)); }
  togglePlugin(pluginId: string, enabled: boolean) { return this.callParsed("TogglePlugin", `${pluginId || ""}`, enabled ? 1 : 0); }
  setPluginDebugLevel(pluginId: string, level: number) { return this.callParsed("SetPluginDebugLevel", `${pluginId || ""}`, JSON.stringify(Number(level))); }
  getAutomations() { return this.callParsed("GetAutomations"); }
  async getMetricsHistory(request: MetricsRequest): Promise<MetricsReply> { return await this.callParsed("GetMetricsHistory", JSON.stringify(request)) as MetricsReply; }
  async getDriveVolumes(): Promise<DriveVolumesReply> { return await this.callParsed("GetDriveVolumes") as DriveVolumesReply; }
  async getSwapRules(): Promise<SwapRulesReply> { return await this.callParsed("GetSwapRules") as SwapRulesReply; }
  async saveSwapRules(rules: SwapRule[]): Promise<SwapRulesReply> { return await this.callParsed("SaveSwapRules", JSON.stringify({ rules })) as SwapRulesReply; }
  saveAutomations(automationData: unknown) { return this.callParsed("SaveAutomations", JSON.stringify(automationData)); }
  runAutomation(automationId: string) { return this.callParsed("RunAutomation", `${automationId || ""}`); }
  testAutomationAction(automationId: string) { return this.callParsed("TestAutomationAction", `${automationId || ""}`); }
  enableAutomation(automationId: string) { return this.callParsed("EnableAutomation", `${automationId || ""}`); }
  disableAutomation(automationId: string) { return this.callParsed("DisableAutomation", `${automationId || ""}`); }
  toggleAutomation(automationId: string) { return this.callParsed("ToggleAutomation", `${automationId || ""}`); }
  showLowBatteryOsd() { return this.callParsed("ShowLowBatteryOsd"); }
  showTimeUntilSleep() { return this.callParsed("ShowTimeUntilSleep"); }
  saveSyntheticWorkspaceAppearance(workspaceId: string, customName: string, customColor: string) { return this.callParsed("SaveSyntheticWorkspaceAppearance", JSON.stringify({ workspaceId, customName, customColor })); }
  resetSyntheticWorkspaceAppearance(workspaceId: string) { return this.callParsed("ResetSyntheticWorkspaceAppearance", workspaceId); }
  saveHotkey(oldHotKey: string, hotKey: string, action: string, allowRiskyHotkeys = false, exclusions?: WindowExclusions) { return this.callParsed("SaveHotkey", `${oldHotKey || ""}`, `${hotKey || ""}`, `${action || ""}`, allowRiskyHotkeys ? 1 : 0, exclusions ? JSON.stringify(exclusions) : ""); }
  addHotkey(hotKey: string, action: string, allowRiskyHotkeys = false, exclusions?: WindowExclusions) { return this.callParsed("AddHotkey", `${hotKey || ""}`, `${action || ""}`, allowRiskyHotkeys ? 1 : 0, exclusions ? JSON.stringify(exclusions) : ""); }
  removeHotkey(hotKey: string) { return this.callParsed("RemoveHotkey", `${hotKey || ""}`); }
  replaceHotkey(oldHotKey: string, hotKey: string, action: string, takeFromHotKey: string, allowRiskyHotkeys = false, exclusions?: WindowExclusions) { return this.callParsed("ReplaceHotkey", `${oldHotKey || ""}`, `${hotKey || ""}`, `${action || ""}`, `${takeFromHotKey || ""}`, allowRiskyHotkeys ? 1 : 0, exclusions ? JSON.stringify(exclusions) : ""); }
  async getOpenWindows(): Promise<OpenWindowsReply> { return await this.callParsed("GetOpenWindows") as OpenWindowsReply; }
  saveWindowList(oldName: string, name: string, windows: string[]) { return this.callParsed("SaveWindowList", oldName, name, JSON.stringify(windows)); }
  deleteWindowList(name: string) { return this.callParsed("DeleteWindowList", name); }
  async getWindowColors(): Promise<WindowColorsReply> { return await this.callParsed("GetWindowColors") as WindowColorsReply; }
  setWindowColor(program: string, color: string) { return this.callParsed("SetWindowColor", program, color); }
  pickWindowColor(program: string) { return this.callParsed("PickWindowColor", program); }
  async getThemeFiles(): Promise<ThemeFilesReply> { return await this.callParsed("GetThemeFiles") as ThemeFilesReply; }
  saveThemeFile(name: string, text: string) { return this.callParsed("SaveThemeFile", name, text); }
  deleteThemeFile(name: string) { return this.callParsed("DeleteThemeFile", name); }
  saveOwnTheme(text: string) { return this.callParsed("SaveOwnTheme", text); }
  checkAction(action: string) { return this.callParsed("CheckAction", `${action || ""}`); }
  startHotkeyRecording(options: unknown) { return this.callParsed("StartHotkeyRecording", JSON.stringify(options)); }
  async stopHotkeyRecording() { return this.call("StopHotkeyRecording"); }
  async clearLogs() { this.call("ClearLogs"); }
  async setLogPageActive(active: boolean) { this.call("SetLogPageActive", active ? 1 : 0); }
  async closeSettings() { this.call("CloseSettings"); }
  async setCloseGuard(active: boolean) { this.call("SetCloseGuard", active ? 1 : 0); }
  async browseForFile(currentPath = "", kind = "") { return `${this.call("BrowseForFile", currentPath, kind) ?? ""}`; }
  async openDevTools() { return !!this.call("OpenDevTools"); }
  async minimize() { this.host?.gui?.Minimize?.(); }

  /**
   * Resolves with the typed completion message, not with the queue reply.
   * The pending request is registered before the host call, so an early result waits for its acknowledgement.
   */
  runSyntheticWorkspaceSettingsAction(command: WorkspaceCommand): Promise<HostResult> {
    return new Promise(resolve => {
      let requestId = "";
      try {
        if (command !== "overview" && command !== "restore") throw new Error("Unknown workspace action.");
        if (typeof this.host?.RunSyntheticWorkspaceSettingsAction !== "function") throw new Error("RunSyntheticWorkspaceSettingsAction is not available on host object");
        if (!this.workspaceActionChannel) {
          const channel = window.chrome?.webview;
          if (typeof channel?.addEventListener !== "function") throw new Error("The workspace result channel is not available.");
          channel.addEventListener("message", event => this.handleWorkspaceActionResult(event));
          this.workspaceActionChannel = channel;
        }
        requestId = `sw_${Date.now().toString(36)}_${++this.workspaceActionSequence}`;
        const pending: PendingWorkspaceAction = { resolve, acknowledged: false, resultReceived: false, result: null, timer: null };
        this.workspaceActionRequests.set(requestId, pending);
        pending.timer = setTimeout(() => this.finishWorkspaceAction(requestId, { ok: false, error: "The workspace action did not reply in time." }), WORKSPACE_ACTION_TIMEOUT_MS);
        const ack = parseHostResult(this.call("RunSyntheticWorkspaceSettingsAction", command, requestId));
        if (!isOk(ack)) {
          this.finishWorkspaceAction(requestId, { ok: false, error: ack?.error || "The workspace action was not queued." });
          return;
        }
        if ((ack.queued !== true && ack.queued !== 1) || ack.requestId !== requestId) throw new Error("The application returned an invalid workspace queue reply.");
        pending.acknowledged = true;
        if (pending.resultReceived && pending.result) this.finishWorkspaceAction(requestId, pending.result);
      } catch (error) {
        const result = { ok: false, error: (error as Error).message || "The workspace action could not be queued." };
        if (requestId) this.finishWorkspaceAction(requestId, result);
        else resolve(result);
      }
    });
  }

  private handleWorkspaceActionResult(event: WebViewMessageEvent): void {
    const message = event?.data as { type?: unknown; requestId?: unknown; result?: unknown } | undefined;
    if (message?.type !== "synthetic-workspace-settings-result" || typeof message.requestId !== "string") return;
    const pending = this.workspaceActionRequests.get(message.requestId);
    if (!pending || pending.resultReceived) return;
    let result: HostResult;
    try {
      if (typeof message.result !== "string") throw new Error("Invalid result");
      result = JSON.parse(message.result) as HostResult;
      if (!result || typeof result !== "object" || Array.isArray(result) || ![true, false, 0, 1].includes(result.ok as boolean | number)) throw new Error("Invalid result");
    } catch {
      result = { ok: false, error: "The application sent an invalid workspace action result." };
    }
    pending.resultReceived = true;
    pending.result = result;
    if (pending.acknowledged) this.finishWorkspaceAction(message.requestId, result);
  }

  private finishWorkspaceAction(requestId: string, result: HostResult): void {
    const pending = this.workspaceActionRequests.get(requestId);
    if (!pending) return;
    this.workspaceActionRequests.delete(requestId);
    if (pending.timer !== null) clearTimeout(pending.timer);
    pending.resolve(result);
  }
}
