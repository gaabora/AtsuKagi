// Settings state and atomic saves. Each save changes the shown value first and restores it when the host rejects the change.
import { createThemeList, type ThemeList } from "@karatala/ui/theme-list.ts";
import type { AppThemePalette } from "@karatala/karatala-ts/app-theme";
import { isOk, type HostBridge, type HostResult } from "../host/HostBridge";
import { resolveTheme } from "../theme";
import { formatOwnTheme, hostThemeFolder, readOwnTheme, type ThemeSelection } from "../themes/ownThemes";
import { actionCatalog, catalogLookup } from "../actions/actionForm";
import { hasExclusions, readExclusions } from "../windows/exclusions";
import { actionNameOf } from "./actionText";
import { readRows, type WindowColorRow } from "../windowColors/colors";
import type { ApplyStateOptions, FieldDescriptor, FieldValue, HotkeyEntry, LogEntry, ParameterProblem, SettingsPageDescriptor, SettingsState, WindowExclusions, WindowList } from "./types";

export const GENERAL_PAGE = "general";
export const PLUGINS_PAGE = "plugins";
export const HOTKEYS_PAGE = "hotkeys";
export const LOGS_PAGE = "logs";
/** The shared window lists ([BLOCKLISTS]): hotkeys and plugins use them to be off in some windows. */
export const EXCLUSIONS_PAGE = "exclusions";
export const pluginPageKey = (pluginId: string) => `plugin-${pluginId}`;
/** One color for each program (lib/WindowLook.ahk, window-colors.ini): the dock of Workspaces and the Window Stash handles use it. */
export const WINDOW_COLORS_PAGE = "window-colors";
/** The programs of the program search, only in the Rust version (state.hasPrograms). */
export const PROGRAMS_PAGE = "programs";
const FIXED_PAGES = new Set([GENERAL_PAGE, PLUGINS_PAGE, HOTKEYS_PAGE, EXCLUSIONS_PAGE, WINDOW_COLORS_PAGE, LOGS_PAGE]);

/** The General setting with the built-in theme. The own colors over it are in theme.ini (state.ownTheme). */
export const THEME_FIELD = "DarkTheme";

/** Most log entries kept in the window, as LogsController.appendLogs does. */
export const LOG_BUFFER_SIZE = 500;

/** problems: what is wrong with the values of an action, for the fields of its form. */
export interface SaveResult { ok: boolean; error?: string; problems?: ParameterProblem[] }

function isEnabledPage(page: SettingsPageDescriptor, disabled: Set<string>): boolean {
  return Boolean(page?.id) && page.enabled !== false && page.enabled !== 0 && !disabled.has(`${page.id}`.toLowerCase());
}

function navOrder(page: SettingsPageDescriptor): number {
  return Number.isFinite(Number(page.navOrder)) ? Number(page.navOrder) : 100;
}

function hostError(result: HostResult | null | undefined, fallback: string): string {
  const problems = Array.isArray(result?.problems) ? (result.problems as unknown[]).map(problem => `${problem ?? ""}`.trim()).filter(Boolean) : [];
  return problems.length ? problems.join("; ") : `${result?.error || fallback}`;
}

/** The problems of the action values in a host reply. */
export function parameterProblems(result: HostResult | null | undefined): ParameterProblem[] {
  return Array.isArray(result?.parameterProblems) ? (result.parameterProblems as ParameterProblem[]).map(problem => ({ parameter: `${problem?.parameter ?? ""}`, path: `${problem?.path ?? ""}`, message: `${problem?.message ?? ""}` })) : [];
}

export class SettingsStore {
  state = $state<SettingsState | null>(null);
  page = $state<string>(GENERAL_PAGE);
  /** Last save error per field key, for example "general:DebugLevel" or "plugin:WinDrag:OverlayColor". */
  errors = $state<Record<string, string>>({});
  /** Plugins whose enable switch changed in this window. The change needs an app reload. */
  changedPlugins = $state<Record<string, boolean>>({});
  /** The rows of the Window colors page. They are not in the state: the page and the search read them when they need them. null before the first read. */
  windowColors = $state.raw<WindowColorRow[] | null>(null);
  windowColorsError = $state("");
  private windowColorsReading: Promise<void> | null = null;
  /** A request to show one setting, consumed by the App after the page renders. */
  reveal = $state<SettingRef | null>(null);

  /** The app mode of Windows, for the theme Auto. App.svelte keeps it current. */
  systemDark = $state(false);
  themeEditorOpen = $state(false);
  /** Colors that the theme editor shows before the user chooses them. */
  themePreview = $state.raw<ThemeSelection | null>(null);
  readonly themeList: ThemeList;
  themeField = $derived(this.state?.generalPage?.sections?.flatMap(section => section.fields ?? []).find(entry => entry.key === THEME_FIELD));
  themeModes = $derived((this.themeField?.options ?? []).map(option => ({ value: `${option.value ?? ""}`, label: `${option.label ?? option.value ?? ""}` })));
  theme = $derived<ThemeSelection>({ mode: `${this.themeField?.value ?? ""}`, ...readOwnTheme(this.state?.ownTheme) });

  /** Plugin pages shown in navigation. Disabled plugins have no page. */
  visiblePluginPages = $derived.by(() => {
    const plugins = this.state?.plugins;
    if (!plugins) return [];
    const disabled = new Set(plugins.disabled.map(pluginId => `${pluginId}`.toLowerCase()));
    return plugins.pages.filter(page => isEnabledPage(page, disabled)).sort((first, second) => navOrder(first) - navOrder(second) || `${first.title || first.id}`.localeCompare(`${second.title || second.id}`));
  });

  /** Assigned hotkeys with both parts present. */
  hotkeyEntries = $derived<HotkeyEntry[]>((this.state?.hotkeys ?? []).map(entry => ({ hotKey: `${entry?.hotKey ?? ""}`, action: `${entry?.action ?? ""}`, exclusions: readExclusions(entry?.exclusions), routed: !!entry?.routed })).filter(entry => entry.hotKey && entry.action));

  constructor(private readonly bridge: HostBridge) { this.themeList = createThemeList(hostThemeFolder(bridge)); }

  themePalette(mode: string): AppThemePalette { return resolveTheme(mode, this.state?.theme, this.systemDark); }

  /** Saves the built-in theme when it changes, then the own colors over it. */
  async saveTheme(selection: ThemeSelection): Promise<boolean> {
    const { themeField } = this;
    if (!themeField) return false;
    if (selection.mode !== `${themeField.value ?? ""}` && !await this.saveGeneralField(themeField, selection.mode)) return false;
    // The host can send a new state after the first save, so the state is read here.
    const state = this.state!, previous = state.ownTheme, next = formatOwnTheme(this.themePalette(selection.mode), selection);
    return (await this.runSave(`general:${THEME_FIELD}`, () => { state.ownTheme = next; }, () => { state.ownTheme = previous; }, () => this.bridge.saveOwnTheme(next), "The theme colors were not saved.")).ok;
  }

  /** Reads the window colors once; force reads them again. Two calls at the same time share one read. */
  loadWindowColors(force = false): Promise<void> {
    if (this.windowColorsReading) return this.windowColorsReading;
    if (this.windowColors && !force) return Promise.resolve();
    this.windowColorsReading = (async () => {
      try {
        const reply = await this.bridge.getWindowColors();
        if (isOk(reply)) { this.windowColors = readRows(reply); this.windowColorsError = ""; }
        else this.windowColorsError = reply?.error || "The window colors could not be read.";
      } catch (error) {
        this.windowColorsError = `The window colors could not be read: ${(error as Error).message}`;
      } finally {
        this.windowColorsReading = null;
      }
    })();
    return this.windowColorsReading;
  }

  /** The host says that a color changed (on the page, in the dock or on a stash handle). Rows that were read are read again. */
  windowColorsChanged(): void { if (this.windowColors) void this.loadWindowColors(true); }

  /** color is "auto" or "#RRGGBB". The rows are read again after a good save. */
  async setWindowColor(program: string, color: string): Promise<SaveResult> {
    try {
      const result = await this.bridge.setWindowColor(program, color);
      if (!isOk(result)) return { ok: false, error: hostError(result, "The color was not saved.") };
    } catch (error) {
      return { ok: false, error: `The color was not saved: ${(error as Error).message}` };
    }
    await this.loadWindowColors(true);
    return { ok: true };
  }

  async pickWindowColor(program: string): Promise<SaveResult> {
    try {
      const result = await this.bridge.pickWindowColor(program);
      return isOk(result) ? { ok: true } : { ok: false, error: hostError(result, "The picture of the window could not be opened.") };
    } catch (error) {
      return { ok: false, error: `The picture of the window could not be opened: ${(error as Error).message}` };
    }
  }

  get hostKind() { return this.bridge.kind; }
  get host() { return this.bridge; }

  applyState(next: SettingsState, options: ApplyStateOptions = {}): void {
    this.state = next;
    if (!options.preserveView && next.openPage) this.page = `${next.openPage}`;
    this.ensureVisiblePage();
  }

  appendLogs(entries: LogEntry[]): void {
    if (!this.state || !Array.isArray(entries) || !entries.length) return;
    const logs = [...(this.state.logs ?? []), ...entries];
    this.state.logs = logs.length > LOG_BUFFER_SIZE ? logs.slice(logs.length - LOG_BUFFER_SIZE) : logs;
  }

  async clearLogs(): Promise<void> {
    try {
      await this.bridge.clearLogs();
    } catch (error) {
      console.error("Failed to clear logs on host", error);
    }
    if (this.state) this.state.logs = [];
  }

  /** A hidden or unknown page returns to Plugins, as the current WebView does. */
  ensureVisiblePage(): void {
    if (FIXED_PAGES.has(this.page) || this.page === PROGRAMS_PAGE && this.state?.hasPrograms) return;
    if (!this.visiblePluginPages.some(page => pluginPageKey(page.id) === this.page)) this.page = PLUGINS_PAGE;
  }

  /**
   * A page with an unsaved draft can ask before navigation. It resolves true to continue.
   * The Automations editor uses it to confirm discarding a changed rule.
   */
  leaveGuard: ((target: SettingRef) => Promise<boolean>) | null = null;

  /** Opens a page, after the leave guard agrees. */
  async openPage(page: string): Promise<void> {
    if (page === this.page) return;
    if (this.leaveGuard && !(await this.leaveGuard({ page }))) return;
    this.page = page;
    this.ensureVisiblePage();
  }

  /** Opens a page and asks the App to reveal one setting on it. */
  async goTo(ref: SettingRef): Promise<void> {
    if (!ref?.page) return;
    if (this.leaveGuard && !(await this.leaveGuard(ref))) return;
    this.page = ref.page;
    this.ensureVisiblePage();
    if (this.page === ref.page) this.reveal = { ...ref };
  }

  private async runSave(errorKey: string, apply: () => void, restore: () => void, call: () => Promise<HostResult>, fallback = "The setting was not saved."): Promise<SaveResult> {
    apply();
    let result: HostResult;
    try {
      result = await call();
    } catch (error) {
      result = { ok: false, error: (error as Error).message };
    }
    if (isOk(result)) {
      delete this.errors[errorKey];
      return { ok: true };
    }
    restore();
    const error = hostError(result, fallback);
    this.errors[errorKey] = error;
    console.error("Failed to save setting", { errorKey, error });
    return { ok: false, error, problems: parameterProblems(result) };
  }

  async saveGeneralField(field: FieldDescriptor, value: FieldValue): Promise<boolean> {
    return (await this.saveGeneralFieldResult(field, value)).ok;
  }

  saveGeneralFieldResult(field: FieldDescriptor, value: FieldValue): Promise<SaveResult> {
    const previous = field.value;
    return this.runSave(`general:${field.key}`, () => { field.value = value; }, () => { field.value = previous; }, async () => {
      const result = await this.bridge.saveGeneralSetting(field.key, value);
      if (isOk(result) && field.key === "DebugLevel" && this.state?.plugins) this.state.plugins.globalDebugLevel = Number(value);
      return result;
    });
  }

  async savePluginField(pluginId: string, field: FieldDescriptor, value: FieldValue): Promise<boolean> {
    return (await this.savePluginFieldResult(pluginId, field, value)).ok;
  }

  savePluginFieldResult(pluginId: string, field: FieldDescriptor, value: FieldValue): Promise<SaveResult> {
    const previous = field.value;
    return this.runSave(`plugin:${pluginId}:${field.key}`, () => { field.value = value; }, () => { field.value = previous; }, () => this.bridge.savePluginSetting(pluginId, field.key, value));
  }

  /** Saves every field that differs from its default. Fields without a default stay unchanged. Returns the number of failed fields. */
  async resetPluginFields(page: SettingsPageDescriptor): Promise<number> {
    let failed = 0;
    for (const field of (page.sections ?? []).flatMap(section => section.fields ?? [])) {
      if (field.default === undefined || `${field.value ?? ""}` === `${field.default}`) continue;
      if (!(await this.savePluginField(page.id, field, field.default))) failed += 1;
    }
    return failed;
  }

  togglePlugin(pluginId: string, enabled: boolean): Promise<boolean> {
    const plugins = this.state?.plugins;
    if (!plugins) return Promise.resolve(false);
    const previous = [...plugins.disabled];
    const apply = () => {
      plugins.disabled = plugins.disabled.filter(entry => entry !== pluginId);
      if (!enabled) plugins.disabled.push(pluginId);
    };
    return this.runSave(`plugin-toggle:${pluginId}`, apply, () => { plugins.disabled = previous; }, async () => {
      const result = await this.bridge.togglePlugin(pluginId, enabled);
      if (isOk(result)) {
        this.changedPlugins[pluginId] = !this.changedPlugins[pluginId];
        this.ensureVisiblePage();
      }
      return result;
    }).then(result => result.ok);
  }

  /** level -1 removes the plugin override, so the plugin uses the global debug level. */
  setPluginDebugLevel(pluginId: string, level: number): Promise<boolean> {
    const plugins = this.state?.plugins;
    if (!plugins) return Promise.resolve(false);
    const hadOverride = Object.hasOwn(plugins.debugLevels, pluginId);
    const previous = plugins.debugLevels[pluginId];
    const write = (next: number | undefined) => {
      if (next === undefined || next < 0) delete plugins.debugLevels[pluginId];
      else plugins.debugLevels[pluginId] = next;
    };
    return this.runSave(`plugin-debug:${pluginId}`, () => write(level), () => write(hadOverride ? previous : undefined), () => this.bridge.setPluginDebugLevel(pluginId, level)).then(result => result.ok);
  }

  // --- Action hotkeys ---

  /** Every action that can be chosen: General first, then the visible plugins in navigation order. */
  actionCatalog = $derived(actionCatalog(this.state?.generalPage, this.visiblePluginPages));
  actionLookup = $derived(catalogLookup(this.actionCatalog));

  /** Checks an action text on the host and saves nothing. */
  async checkAction(text: string): Promise<ParameterProblem[]> {
    try {
      const result = await this.bridge.checkAction(text);
      return isOk(result) ? [] : parameterProblems(result).length ? parameterProblems(result) : [{ parameter: "", path: "", message: hostError(result, "The action could not be checked.") }];
    } catch (error) {
      return [{ parameter: "", path: "", message: (error as Error).message }];
    }
  }

  /** Hotkeys assigned to an action. The action text may carry arguments, for example "Navigate(north)". */
  hotkeysForAction(actionName: string): string[] {
    const wanted = `${actionName ?? ""}`.trim();
    if (!wanted) return [];
    return this.hotkeyEntries.filter(entry => actionNameOf(entry.action) === wanted).map(entry => entry.hotKey);
  }

  handlerForHotkey(hotkey: string): string {
    const wanted = `${hotkey ?? ""}`.trim();
    return wanted ? `${this.hotkeyEntries.find(entry => entry.hotKey.trim() === wanted)?.action ?? ""}`.trim() : "";
  }

  defaultHotkeyForAction(actionName: string): string {
    const values = this.state?.defaultActionHotkeys?.[`${actionName ?? ""}`.trim()];
    return Array.isArray(values) ? `${values.map(value => `${value ?? ""}`.trim()).find(Boolean) ?? ""}` : "";
  }

  /**
   * Saves an action hotkey through the host, then updates the local list.
   * A replaced hotkey uses SaveHotkey; an action with an existing hotkey replaces that one; otherwise AddHotkey.
   * takeFrom is another action entry that has the hotkey now: ReplaceHotkey moves it in one step, or changes nothing.
   * addNew adds one more entry for the action and keeps the hotkeys it has.
   * exclusions are the windows where the hotkey is off; without them it keeps the ones it has.
   */
  async applyActionHotkey(actionName: string, hotkey: string, replaceHotkey: string, allowRisky: boolean, handler: string, takeFrom = "", addNew = false, exclusions?: WindowExclusions): Promise<SaveResult> {
    const newRaw = `${hotkey ?? ""}`.trim();
    const replaceRaw = `${replaceHotkey ?? ""}`.trim();
    const action = `${handler || actionName || ""}`.trim();
    if (!newRaw) return { ok: false, error: "Hotkey cannot be empty." };
    const takeRaw = `${takeFrom ?? ""}`.trim();
    const existing = replaceRaw || addNew ? "" : this.hotkeyEntries.find(entry => actionNameOf(entry.action) === actionName)?.hotKey ?? "";
    let result: HostResult;
    try {
      result = takeRaw ? await this.bridge.replaceHotkey(replaceRaw || existing, newRaw, action, takeRaw, allowRisky, exclusions) : replaceRaw || existing ? await this.bridge.saveHotkey(replaceRaw || existing, newRaw, action, allowRisky, exclusions) : await this.bridge.addHotkey(newRaw, action, allowRisky, exclusions);
    } catch (error) {
      result = { ok: false, error: (error as Error).message };
    }
    if (!isOk(result)) {
      const error = hostError(result, "Failed to save hotkey.");
      console.error("Failed to save action hotkey", { actionName, hotkey: newRaw, error });
      return { ok: false, error, problems: parameterProblems(result) };
    }
    const oldRaw = replaceRaw || existing;
    const oldEntry = oldRaw ? this.state?.hotkeys?.find(entry => `${entry.hotKey}`.trim() === oldRaw) : undefined;
    const saved = this.savedEntry(newRaw, action, exclusions ?? oldEntry?.exclusions, result);
    const entries = (this.state?.hotkeys ?? []).filter(entry => `${entry.hotKey}`.trim() !== newRaw && (!takeRaw || `${entry.hotKey}`.trim() !== takeRaw));
    const idx = oldRaw ? entries.findIndex(entry => `${entry.hotKey}`.trim() === oldRaw) : -1;
    if (idx >= 0) entries[idx] = saved;
    else entries.push(saved);
    if (this.state) this.state.hotkeys = entries;
    return { ok: true };
  }

  private savedEntry(hotKey: string, action: string, exclusions: WindowExclusions | undefined, result: HostResult): HotkeyEntry {
    return { hotKey, action, ...(hasExclusions(exclusions) ? { exclusions } : {}), ...(result.routed ? { routed: true } : {}) };
  }

  /** Gives an assigned hotkey another action or other excluded windows (SaveHotkey with the same key). The list changes only after the host agrees. */
  async changeHotkeyAction(hotkey: string, handler: string, exclusions?: WindowExclusions): Promise<SaveResult> {
    const raw = `${hotkey ?? ""}`.trim();
    const action = `${handler ?? ""}`.trim();
    if (!raw || !action) return { ok: false, error: "Choose an action." };
    let result: HostResult;
    try {
      result = await this.bridge.saveHotkey(raw, raw, action, true, exclusions);
    } catch (error) {
      result = { ok: false, error: (error as Error).message };
    }
    if (!isOk(result)) return { ok: false, error: hostError(result, "Could not change the action. Try again."), problems: parameterProblems(result) };
    if (this.state) this.state.hotkeys = (this.state.hotkeys ?? []).map(entry => `${entry.hotKey}`.trim() === raw ? this.savedEntry(entry.hotKey, action, exclusions ?? entry.exclusions, result) : entry);
    return { ok: true };
  }

  /** Removes an assigned hotkey through the host first; the local list changes only after success. */
  async removeHotkey(hotkey: string): Promise<SaveResult> {
    const raw = `${hotkey ?? ""}`.trim();
    if (!raw) return { ok: false, error: "No hotkey to remove." };
    let result: HostResult;
    try {
      result = await this.bridge.removeHotkey(raw);
    } catch (error) {
      result = { ok: false, error: (error as Error).message };
    }
    if (!isOk(result)) return { ok: false, error: hostError(result, "Could not remove the hotkey. Try again.") };
    if (this.state) this.state.hotkeys = (this.state.hotkeys ?? []).filter(entry => `${entry.hotKey}`.trim() !== raw);
    return { ok: true };
  }

  // --- Shared window lists ---

  /** The reply of the host has the lists and the hotkeys after the change. */
  private async changeLists(call: () => Promise<HostResult>, fallback: string): Promise<SaveResult> {
    let result: HostResult;
    try {
      result = await call();
    } catch (error) {
      result = { ok: false, error: (error as Error).message };
    }
    if (!isOk(result)) return { ok: false, error: hostError(result, fallback) };
    if (this.state && Array.isArray(result.windowLists)) this.state.windowLists = result.windowLists as WindowList[];
    if (this.state && Array.isArray(result.hotkeys)) this.state.hotkeys = result.hotkeys as HotkeyEntry[];
    return { ok: true };
  }

  /** oldName "" adds a list. */
  saveWindowList(oldName: string, name: string, windows: string[]) { return this.changeLists(() => this.bridge.saveWindowList(oldName, name, windows), "The list was not saved. Try again."); }
  deleteWindowList(name: string) { return this.changeLists(() => this.bridge.deleteWindowList(name), "The list was not deleted. Try again."); }

  /** Closes the window after the leave guard agrees, so an unsaved draft is not lost. */
  async closeSettings(): Promise<void> {
    if (this.leaveGuard && !(await this.leaveGuard({ page: this.page }))) return;
    await this.bridge.closeSettings();
  }
  minimize() { return this.bridge.minimize(); }
}

/** A target for search results and log links. Logs from AHK use hotKey; search uses hotkey. */
export interface SettingRef { page: string; key?: string; action?: string; hotkey?: string; hotKey?: string; index?: number | string }
