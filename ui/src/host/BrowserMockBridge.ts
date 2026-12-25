// Browser preview host. It keeps example data in localStorage and never calls AHK or changes real settings.
// Simulated system actions are written to the Logs page through SettingsPageBridge.appendLogs.
import { createStoredThemeFolder } from "@karatala/karatala-ts/app-theme";
import type { HostBridge, HostResult, ThemeFilesReply, WorkspaceCommand } from "./HostBridge";
import { createSettingsDevData, exampleAutomations, exampleOpenWindows, exampleRuntime, type BrowserScenario } from "./fixtures";
import { exampleActionProblems } from "./actionCheck";
import { actionCatalog } from "../actions/actionForm";
import type { FieldDescriptor, HotkeyEntry, OpenWindowsReply, SettingsState, WindowExclusions } from "../settings/types";
import { hasExclusions } from "../windows/exclusions";
import { listNameProblem, renameList } from "../windows/lists";
import type { Automation, AutomationRuntime } from "../automations/types";
import type { MetricsReply, MetricsRequest } from "../metrics/history";
import { exampleDriveVolumes, exampleMetrics } from "../metrics/examples";
import type { DriveVolumesReply } from "../metrics/drives";
import { riskyHotkeyMessage, riskyHotkeyReason } from "../settings/hotkeys";
import { checkRules, rulesValid, type SwapRule, type SwapRulesReply } from "../swap/rules";
import { isOk } from "./HostBridge";
import { programName, readRows, type WindowColorRow, type WindowColorsReply } from "../windowColors/colors";
import { EXAMPLE_AUTO_COLORS, exampleWindowColors } from "../windowColors/examples";

interface PreviewData { state: SettingsState; automations: Automation[]; runtime: AutomationRuntime; logId: number; pluginReloadPending?: boolean; swapRules?: SwapRule[] }

/** Example theme files, one localStorage entry each. */
const themeFolder = createStoredThemeFolder({ keys: () => Object.keys(localStorage), getItem: key => localStorage.getItem(key), setItem: (key, value) => localStorage.setItem(key, value), removeItem: key => localStorage.removeItem(key) }, "haribol.ui.preview.theme-file.");

export class BrowserMockBridge implements HostBridge {
  readonly kind = "browser";
  readonly scenario: BrowserScenario;
  private readonly storageKey: string;
  private store: PreviewData;
  /** A copy of the running app (_debug.js and the other read-only sources of scripts/dev.ts). Edits work in memory only: nothing is written. */
  readonly fromApp: boolean;
  private appAutomationsRead = false;

  constructor(scenario: BrowserScenario, snapshot?: SettingsState) {
    this.scenario = scenario;
    this.storageKey = `haribol.ui.preview.v2.${scenario}`;
    this.fromApp = !!snapshot;
    // _debug.js holds no automations and no runtime: getAutomations reads the rules from automations.json, and there is no runtime and no battery.
    this.store = snapshot ? { state: snapshot, automations: [], runtime: { running: false, automations: {} }, logId: 1_000_000 } : this.readStorage() ?? { state: createSettingsDevData(scenario), automations: exampleAutomations(scenario), runtime: exampleRuntime(), logId: 100 };
    this.applyReload();
  }

  get data(): SettingsState { return this.store.state; }

  /** Same as an app reload: plugin pages and workspaces follow the saved enable state, and the theme follows DarkTheme. */
  private applyReload(): void {
    const plugins = this.data.plugins;
    plugins?.pages.forEach(page => { page.enabled = !plugins.disabled.includes(page.id); });
    const settings = this.data.syntheticWorkspaces;
    if (settings && this.store.pluginReloadPending) {
      const enabled = !plugins?.disabled.includes("SyntheticWorkspaces");
      const failed = this.scenario === "workspaces-error";
      const loading = this.scenario === "workspaces-loading";
      const running = enabled && !failed && !loading;
      Object.assign(settings, {
        enabled, loaded: running, running, switchingEnabled: running, canEdit: enabled, canOpenOverview: running, canRestoreWindows: running,
        status: !enabled ? "disabled" : failed ? "error" : loading ? "loading" : "running",
        message: !enabled ? "The plugin is disabled." : loading ? "The app is loading plugins. Wait for startup to finish." : failed ? "The workspace engine could not start." : "Workspace switching is running.",
        actionReason: running ? "" : loading ? "Wait for startup to finish before using window actions." : "Start the plugin before using window actions.",
      });
    }
    delete this.store.pluginReloadPending;
    this.data.theme = this.resolveTheme();
  }

  private resolveTheme(): "dark" | "light" {
    const value = Number(this.findGeneralField("DarkTheme")?.value ?? -1);
    if (value > 0) return "dark";
    if (value === 0) return "light";
    return window.matchMedia?.("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }

  private readStorage(): PreviewData | null {
    try {
      const saved = JSON.parse(localStorage.getItem(this.storageKey) || "null") as PreviewData | null;
      return saved?.state ? saved : null;
    } catch (error) {
      console.warn("Could not read browser preview data", error);
      return null;
    }
  }

  private persist(): HostResult {
    // The copy of the app stays in memory: a reload shows the current snapshot again, and the examples stay as they were.
    if (this.fromApp) return { ok: true };
    try {
      localStorage.setItem(this.storageKey, JSON.stringify(this.store));
      return { ok: true };
    } catch (error) {
      return { ok: false, error: `Could not save browser data: ${(error as Error).message}` };
    }
  }

  /** Runs a change on a copy and keeps it only when it was saved. */
  private change(mutate: (data: PreviewData) => HostResult | void): HostResult {
    const previous = structuredClone(this.store);
    const failure = mutate(this.store);
    if (failure && !failure.ok) { this.store = previous; return failure; }
    const result = this.persist();
    if (!result.ok) this.store = previous;
    return result;
  }

  private saveError(text = "The value was not saved."): HostResult | null {
    return this.scenario === "save-error" ? { ok: false, error: `Example save failure. ${text}` } : null;
  }

  private findGeneralField(key: string): FieldDescriptor | undefined {
    return this.data.generalPage?.sections?.flatMap(section => section.fields ?? []).find(entry => entry.key === key);
  }

  private pushState(): void {
    window.SettingsPageBridge?.applyState(structuredClone(this.data), { preserveView: true });
  }

  private simulate(label: string): HostResult {
    console.info(`[Browser preview] ${label}. No system action was run.`);
    const entry = { id: ++this.store.logId, level: 3, time: new Date().toLocaleTimeString(), text: `[Browser preview] ${label}` };
    this.store.state.logs = [...(this.store.state.logs ?? []), entry].slice(-500);
    this.persist();
    window.SettingsPageBridge?.appendLogs([entry]);
    return { ok: true };
  }

  /** Clears stored example data. Used by the preview reset button. */
  resetExamples(): void {
    localStorage.removeItem(this.storageKey);
  }

  async saveGeneralSetting(key: string, value: unknown): Promise<HostResult> {
    const failure = this.saveError();
    if (failure) return failure;
    if (!this.findGeneralField(key)) return { ok: false, error: "Preview field not found" };
    const result = this.change(data => {
      this.findGeneralField(key)!.value = value as FieldDescriptor["value"];
      if (key === "DebugLevel" && data.state.plugins) data.state.plugins.globalDebugLevel = Number(value);
      if (key === "DarkTheme") data.state.theme = this.resolveTheme();
    });
    if (result.ok && key === "DarkTheme") this.pushState();
    return result;
  }

  async savePluginSetting(pluginId: string, key: string, value: unknown): Promise<HostResult> {
    const failure = this.saveError();
    if (failure) return failure;
    const find = (data: PreviewData) => data.state.plugins?.pages.find(entry => entry.id === pluginId)?.sections?.flatMap(section => section.fields ?? []).find(entry => entry.key === key);
    if (!find(this.store)) return { ok: false, error: "Preview field not found" };
    return this.change(data => {
      find(data)!.value = value as FieldDescriptor["value"];
      if (pluginId === "Automations" && key === "SchedulerEnabled") data.runtime.running = Boolean(value);
    });
  }

  async togglePlugin(pluginId: string, enabled: boolean): Promise<HostResult> {
    const failure = this.saveError();
    if (failure) return failure;
    if (!this.data.plugins) return { ok: false, error: "Preview plugin list not found" };
    return this.change(data => {
      const plugins = data.state.plugins!;
      plugins.disabled = plugins.disabled.filter(entry => entry !== pluginId);
      if (!enabled) plugins.disabled.push(pluginId);
      const settings = data.state.syntheticWorkspaces;
      if (pluginId === "SyntheticWorkspaces" && settings) {
        settings.canEdit = enabled;
        if (enabled && !settings.running) { settings.status = "stopped"; settings.message = "The enable change is saved. Reload the browser example to start the plugin."; }
      }
      data.pluginReloadPending = true;
    });
  }

  async setPluginDebugLevel(pluginId: string, level: number): Promise<HostResult> {
    const failure = this.saveError();
    if (failure) return failure;
    if (!this.data.plugins) return { ok: false, error: "Preview plugin list not found" };
    return this.change(data => {
      if (level < 0) delete data.state.plugins!.debugLevels[pluginId];
      else data.state.plugins!.debugLevels[pluginId] = level;
    });
  }

  /** The snapshot preview reads the real history through scripts/dev.ts; the examples make their own. */
  async getDriveVolumes(): Promise<DriveVolumesReply> {
    if (!this.fromApp) return exampleDriveVolumes();
    try {
      return await fetch("/__dev/drives", { cache: "no-store" }).then(response => response.json()) as DriveVolumesReply;
    } catch (error) {
      return { ok: false, error: `The preview server did not return the disks: ${(error as Error).message}` };
    }
  }

  async getMetricsHistory(request: MetricsRequest): Promise<MetricsReply> {
    if (!this.fromApp) return exampleMetrics(request);
    try {
      return await fetch(`/__dev/metrics?request=${encodeURIComponent(JSON.stringify(request))}`, { cache: "no-store" }).then(response => response.json()) as MetricsReply;
    } catch (error) {
      return { ok: false, error: `The preview server did not return the metrics history: ${(error as Error).message}` };
    }
  }

  private suspendHotkey(): string { return `${this.findGeneralField("SuspendAppHotkey")?.value ?? ""}`; }

  private checkedSwapRules(rules: SwapRule[]) { return checkRules(rules, (this.store.state.hotkeys ?? []).map(entry => ({ hotKey: entry.hotKey, action: entry.action })), this.suspendHotkey()); }

  async getSwapRules(): Promise<SwapRulesReply> {
    return structuredClone({ ok: true, rules: this.checkedSwapRules(this.store.swapRules ?? []), paused: false, suspendHotkey: this.suspendHotkey() });
  }

  async saveSwapRules(rules: SwapRule[]): Promise<SwapRulesReply> {
    const checked = this.checkedSwapRules(rules);
    if (!rulesValid(checked)) return { ok: false, error: "Nothing was saved. Fix the rules marked in red.", rules: checked, paused: false, suspendHotkey: this.suspendHotkey() };
    const result = this.change(data => { data.swapRules = checked.map(({ errors, warnings, ...rule }) => rule); });
    if (!result.ok) return { ok: false, error: result.error ?? "The rules were not saved." };
    return { ok: true, rules: checked, paused: false, suspendHotkey: this.suspendHotkey() };
  }

  async getAutomations(): Promise<HostResult> {
    // The copy of the app reads the real rules from automations.json once; later edits stay in memory. The run times are not known there.
    if (this.fromApp && !this.appAutomationsRead) {
      try {
        const reply = await fetch("/__dev/automations", { cache: "no-store" }).then(response => response.json()) as { ok: boolean; automations?: Automation[]; error?: string };
        if (reply.ok) { this.store.automations = reply.automations ?? []; this.appAutomationsRead = true; }
        else return { ok: false, error: `The rules of the app could not be read: ${reply.error ?? "no reply"}` };
      } catch (error) {
        return { ok: false, error: `The rules of the app could not be read: ${(error as Error).message}` };
      }
    }
    return structuredClone({ ok: true, schemaVersion: 1, automations: this.store.automations, availableActions: this.catalog().map(item => item.key), runtime: this.store.runtime });
  }

  async saveAutomations(payload: unknown): Promise<HostResult> {
    const failure = this.saveError("Your changes were not saved.");
    if (failure) return failure;
    const automations = (payload as { automations?: Automation[] })?.automations;
    if (!Array.isArray(automations)) return { ok: false, error: "Automation data is missing." };
    return this.change(data => { data.automations = structuredClone(automations); });
  }

  private async setEnabled(automationId: string, enabled: boolean): Promise<HostResult> {
    const collection = structuredClone(this.store.automations);
    const automation = collection.find(entry => entry.id === automationId);
    if (!automation) return { ok: false, error: "Automation not found" };
    automation.enabled = enabled;
    return this.saveAutomations({ automations: collection });
  }

  async enableAutomation(automationId: string) { return this.setEnabled(automationId, true); }
  async disableAutomation(automationId: string) { return this.setEnabled(automationId, false); }
  async toggleAutomation(automationId: string) { return this.setEnabled(automationId, !this.store.automations.find(entry => entry.id === automationId)?.enabled); }
  async runAutomation(automationId: string) { return this.simulate(`Run ${automationId}`); }
  async testAutomationAction(automationId: string) { return this.simulate(`Test action ${automationId}`); }
  async showLowBatteryOsd() { return this.simulate("Show battery OSD"); }
  async showTimeUntilSleep() { return this.simulate("Show sleep countdown"); }

  async saveSyntheticWorkspaceAppearance(workspaceId: string, customName: string, customColor: string): Promise<HostResult> {
    const failure = this.saveError("The workspace was not changed.");
    if (failure) return failure;
    const settings = this.data.syntheticWorkspaces;
    if (!settings?.canEdit || !(settings.workspaces ?? []).some(entry => entry.id === workspaceId)) return { ok: false, error: "Workspace settings are not available." };
    if (typeof customName !== "string" || typeof customColor !== "string" || !/^(?:[0-9a-f]{6})?$/i.test(customColor)) return { ok: false, error: "Use six HEX digits for the color, or leave it empty." };
    const result = this.change(data => {
      const workspace = data.state.syntheticWorkspaces!.workspaces!.find(entry => entry.id === workspaceId)!;
      Object.assign(workspace, { customName, customColor: customColor.toUpperCase(), label: customName || workspace.badge, color: customColor ? `#${customColor.toUpperCase()}` : workspace.defaultColor });
    });
    return { ...result, settings: structuredClone(this.data.syntheticWorkspaces) };
  }

  async resetSyntheticWorkspaceAppearance(workspaceId: string) { return this.saveSyntheticWorkspaceAppearance(workspaceId, "", ""); }

  async runSyntheticWorkspaceSettingsAction(command: WorkspaceCommand): Promise<HostResult> {
    const settings = this.data.syntheticWorkspaces;
    if (!["overview", "restore"].includes(command)) return { ok: false, error: "Unknown workspace command." };
    if (!(command === "overview" ? settings?.canOpenOverview : settings?.canRestoreWindows)) return { ok: false, error: settings?.actionReason || "Workspace actions are not available." };
    return this.simulate(command === "overview" ? "Open workspace overview" : "Restore all workspace windows");
  }

  /** Blocks a new risky hotkey as AKApp._validateHotkeyEntry does. Keeping a hotkey that was already saved is never blocked. */
  private riskyFailure(hotKey: string, allowRisky: boolean | undefined, ...kept: string[]): HostResult | null {
    const reason = allowRisky || kept.some(entry => entry && entry.toLowerCase() === hotKey.toLowerCase()) ? "" : riskyHotkeyReason(hotKey);
    return reason ? { ok: false, error: "Hotkey validation failed", problems: [riskyHotkeyMessage(reason)] } : null;
  }

  private catalog() { return actionCatalog(this.data.generalPage, this.data.plugins?.pages ?? []); }
  private actionProblems(action: string) { return exampleActionProblems(action, this.catalog()); }

  /** Refuses wrong action values in the shape of AKApp._hotkeyProblemsResult. */
  private actionFailure(action: string): HostResult | null {
    const parameterProblems = this.actionProblems(action);
    return parameterProblems.length ? { ok: false, error: "Hotkey validation failed", problems: parameterProblems.map(problem => problem.message), parameterProblems } : null;
  }

  async checkAction(action: string): Promise<HostResult> {
    const parameterProblems = this.actionProblems(action);
    return { ok: !parameterProblems.length, parameterProblems };
  }

  /** The saved entry: given exclusions win, else the old hotkey keeps its own. */
  private hotkeyEntry(oldHotKey: string, hotKey: string, action: string, given?: WindowExclusions): HotkeyEntry {
    const exclusions = given ?? (oldHotKey ? this.data.hotkeys?.find(entry => entry.hotKey === oldHotKey)?.exclusions : undefined);
    return { hotKey, action, ...(hasExclusions(exclusions) ? { exclusions: structuredClone(exclusions) } : {}) };
  }

  /** Example windows, also for the snapshot of the running app: the preview never shows the real windows. */
  async getOpenWindows(): Promise<OpenWindowsReply> { return { ok: true, windows: exampleOpenWindows() }; }

  /** Puts the changed lists and the hotkeys that use changedName in one save, as AKApp._saveWindowLists. An action text keeps the old name in the preview. */
  private changeWindowLists(changedName: string, newName: string, windows: string[] | null): HostResult {
    const result = this.change(data => {
      const lists = (data.state.windowLists ?? []).filter(list => list.name !== changedName);
      if (windows) lists.push({ name: newName, windows: [...windows], usedBy: data.state.windowLists?.find(list => list.name === changedName)?.usedBy ?? "" });
      data.state.windowLists = lists.sort((first, second) => Number(!!first.builtIn) - Number(!!second.builtIn) || (first.name < second.name ? -1 : 1));
      for (const entry of data.state.hotkeys ?? []) {
        if (!entry.exclusions?.lists.includes(changedName)) continue;
        const exclusions = renameList(entry.exclusions, changedName, newName);
        if (hasExclusions(exclusions)) entry.exclusions = exclusions; else delete entry.exclusions;
      }
    });
    return result.ok ? structuredClone({ ok: true, windowLists: this.data.windowLists, hotkeys: this.data.hotkeys }) : result;
  }

  async saveWindowList(oldName: string, name: string, windows: string[]): Promise<HostResult> {
    const failure = this.saveError("The list was not saved.");
    if (failure) return failure;
    if (this.isBuiltInList(oldName)) return { ok: false, error: "This list is built in and cannot change." };
    const problem = listNameProblem(name, oldName, this.data.windowLists ?? []);
    return problem ? { ok: false, error: problem } : this.changeWindowLists(oldName || name, name, windows);
  }

  async deleteWindowList(name: string): Promise<HostResult> {
    return this.saveError("The list was not deleted.") ?? (this.isBuiltInList(name) ? { ok: false, error: "This list is built in and cannot be deleted." } : this.changeWindowLists(name, "", null));
  }

  private isBuiltInList(name: string): boolean { return !!this.data.windowLists?.some(list => list.builtIn && list.name === name); }

  /**
   * Window colors stay in memory, also for the examples. The copy of the app reads window-colors.ini once through scripts/dev.ts (read only): it has the
   * saved colors but no open windows and no icons, because the preview never reads the real windows. Auto without a window has no color.
   */
  private windowColors: { rows: WindowColorRow[]; auto: Map<string, string> } | null = null;

  async getWindowColors(): Promise<WindowColorsReply> {
    if (!this.windowColors) {
      if (this.fromApp) {
        try {
          const reply = await fetch("/__dev/window-colors", { cache: "no-store" }).then(response => response.json()) as WindowColorsReply;
          if (!isOk(reply)) return reply;
          this.windowColors = { rows: readRows(reply), auto: new Map() };
        } catch (error) {
          return { ok: false, error: `window-colors.ini could not be read: ${(error as Error).message}` };
        }
      } else {
        const rows = exampleWindowColors();
        this.windowColors = { rows, auto: new Map(rows.filter(row => row.hasWindow).map(row => [row.program, EXAMPLE_AUTO_COLORS[row.program] ?? "#6B8AFD"])) };
      }
    }
    return { ok: true, programs: structuredClone(this.windowColors.rows) };
  }

  async setWindowColor(program: string, color: string): Promise<HostResult> {
    const failure = this.saveError("The color was not saved.");
    if (failure) return failure;
    const name = programName(program);
    if (name.error) return { ok: false, error: name.error };
    if (color !== "auto" && !/^#[0-9a-f]{6}$/i.test(color)) return { ok: false, error: `Cannot use the color "${color}". Use #RRGGBB, for example "#3A7BD5".` };
    if (!this.windowColors) await this.getWindowColors();
    const colors = this.windowColors!;
    const row = colors.rows.find(item => item.program === name.program);
    if (color === "auto") {
      if (row?.hasWindow) Object.assign(row, { source: "auto", color: colors.auto.get(row.program) ?? "" });
      else colors.rows = colors.rows.filter(item => item !== row);
    } else if (row) Object.assign(row, { source: "own", color: color.toUpperCase() });
    else colors.rows.push({ program: name.program, title: "", hasWindow: false, canPick: false, source: "own", color: color.toUpperCase(), icon: "" });
    this.simulate(`Window color of ${name.program}: ${color}`);
    return { ok: true };
  }

  async pickWindowColor(): Promise<HostResult> { return { ok: false, error: "Picking from a window works only in the app, not in the browser preview." }; }

  async getThemeFiles(): Promise<ThemeFilesReply> { return { ok: true, themes: this.fromApp ? [] : await themeFolder.list() }; }
  async saveThemeFile(name: string, text: string): Promise<HostResult> {
    const failure = this.saveError("The theme was not saved.");
    if (failure) return failure;
    await themeFolder.write(name, text);
    return { ok: true };
  }
  async deleteThemeFile(name: string): Promise<HostResult> {
    const failure = this.saveError("The theme was not deleted.");
    if (failure) return failure;
    await themeFolder.remove(name);
    return { ok: true };
  }
  async saveOwnTheme(text: string): Promise<HostResult> { return this.saveError() ?? this.change(data => { data.state.ownTheme = text; }); }

  async saveHotkey(oldHotKey: string, hotKey: string, action: string, allowRiskyHotkeys?: boolean, exclusions?: WindowExclusions): Promise<HostResult> {
    const failure = this.saveError("The hotkey was not saved.") ?? this.riskyFailure(hotKey, allowRiskyHotkeys, oldHotKey) ?? this.actionFailure(action);
    if (failure) return failure;
    return this.change(data => {
      // A changed entry keeps its place in the list, as SaveHotkey in AKApp.ahk.
      const list = data.state.hotkeys ?? [];
      const idx = oldHotKey ? list.findIndex(entry => entry.hotKey === oldHotKey) : -1;
      const kept = list.filter((entry, at) => at === idx || entry.hotKey !== hotKey);
      const place = idx >= 0 ? kept.findIndex(entry => entry.hotKey === oldHotKey) : -1;
      const saved = this.hotkeyEntry(oldHotKey, hotKey, action, exclusions);
      if (place >= 0) kept[place] = saved; else kept.push(saved);
      data.state.hotkeys = kept;
    });
  }

  async addHotkey(hotKey: string, action: string, allowRiskyHotkeys?: boolean, exclusions?: WindowExclusions) { return this.saveHotkey("", hotKey, action, allowRiskyHotkeys, exclusions); }

  async removeHotkey(hotKey: string): Promise<HostResult> {
    const failure = this.saveError("The hotkey was not removed.");
    if (failure) return failure;
    return this.change(data => { data.state.hotkeys = (data.state.hotkeys ?? []).filter(entry => entry.hotKey !== hotKey); });
  }

  async replaceHotkey(oldHotKey: string, hotKey: string, action: string, takeFromHotKey: string, allowRiskyHotkeys?: boolean, exclusions?: WindowExclusions): Promise<HostResult> {
    const failure = this.saveError("The hotkey was not moved.") ?? this.riskyFailure(hotKey, allowRiskyHotkeys, oldHotKey, takeFromHotKey) ?? this.actionFailure(action);
    if (failure) return failure;
    return this.change(data => {
      const saved = this.hotkeyEntry(oldHotKey, hotKey, action, exclusions);
      data.state.hotkeys = (data.state.hotkeys ?? []).filter(entry => entry.hotKey !== oldHotKey && entry.hotKey !== takeFromHotKey && entry.hotKey !== hotKey);
      data.state.hotkeys.push(saved);
    });
  }

  async setCloseGuard() {}

  async startHotkeyRecording() { return { ok: false, success: false, error: "Key recording is available in the application. Use Manual Setup in the browser preview." }; }
  async stopHotkeyRecording() { return { ok: true }; }
  async clearLogs() { this.change(data => { data.state.logs = []; }); }
  async setLogPageActive() {}
  async closeSettings() { this.simulate("Close settings"); }
  async minimize() { this.simulate("Minimize settings"); }
  async browseForFile(currentPath = "") { this.simulate("Open the file dialog"); return currentPath; }
  async openDevTools() { this.simulate("Open developer tools (use F12)"); return true; }
}
