// Shapes of the settings payload that AKGui._populateSettingsPage sends through SettingsPageBridge.applyState.

export type FieldValue = string | number | boolean;

/**
 * One choice of a field. label is the full name: the tooltip and the name for screen readers.
 * icon (optional) names an icon of fields/choices.ts, shown in a segment instead of the text. short (optional) is a shorter text for a segment.
 */
export interface FieldOption { value: FieldValue; label?: string; icon?: string; short?: string }

export interface FieldDescriptor {
  key: string;
  label?: string;
  description?: string;
  type?: string;
  control?: string;
  /** A key control that the old settings window does not know: "modifiers" ("!+"), "key" (one held key, "LShift") or "keys" ("e, f"). It wins over control here. */
  keyKind?: string;
  value?: FieldValue;
  default?: FieldValue;
  options?: FieldOption[];
  /** "list" keeps the dropdown for a list that can grow, such as installed layouts; "segments" asks for segments when they fit. Without it fields/choices.ts decides. */
  choice?: string;
  validation?: { min?: number; max?: number; step?: number; required?: boolean };
  step?: number;
  section?: string;
  scope?: string;
  pluginId?: string;
  /** Action parameters: the name of the default value, such as "From settings" or "Normal click". */
  defaultLabel?: string;
  /** Action parameters: words for the row of a hotkey, "{}" is the value: "starts after {} px". */
  rowText?: string;
  /** Action parameters: the result of this action is a yes or no, so the Is... actions come first in its list. */
  condition?: boolean | number;
}

export interface SettingsSection { id?: string; title?: string; fields?: FieldDescriptor[] }

export interface SettingsPageDescriptor {
  id: string;
  title?: string;
  description?: string;
  icon?: string;
  navOrder?: number;
  enabled?: boolean | number;
  sections?: SettingsSection[];
  actions?: PluginAction[];
}

/**
 * One plugin action that can have hotkeys. firstArgChoices lists commands for its first argument. params describe all arguments in their order,
 * with the keys of config fields; one without "default" is required. target "cursor": the action always uses the window under the cursor.
 */
export interface PluginAction { action: string; label?: string; description?: string; category?: string; firstArgChoices?: string[]; params?: FieldDescriptor[]; target?: string }

/** A problem of one argument in a save reply (parameterProblems). path is "outer.inner" in a nested action; parameter is "" for the whole action. */
export interface ParameterProblem { parameter: string; path: string; message: string }

/** The windows where a hotkey is off. lists are names of shared window lists, windows are patterns such as "exe:reaper.exe" (includes/HotkeyExclusions.ahk). */
export interface WindowExclusions { check: "auto" | "cursor" | "active" | "either"; lists: string[]; windows: string[] }

/** routed: an input router owns the keys, so there are no window exclusions. */
export interface HotkeyEntry { hotKey: string; action: string; exclusions?: WindowExclusions; routed?: boolean | number }

/** A shared window list ([BLOCKLISTS]). usedBy says which part of the app needs the list by its name, so the name stays; "" for the lists of the user. */
/** usedBy: why the list keeps its name. builtIn: a list of the app that cannot change. */
export interface WindowList { name: string; windows: string[]; usedBy?: string; builtIn?: boolean }

/** One open program. pattern is ready for a list: "exe:notepad.exe", or "title:..." for a store app. */
export interface OpenWindow { program: string; title: string; pattern: string }
export interface OpenWindowsReply { ok?: boolean | number; error?: string; windows?: OpenWindow[] }

export interface PluginsState {
  available: string[];
  disabled: string[];
  debugLevels: Record<string, number>;
  globalDebugLevel: number;
  pages: SettingsPageDescriptor[];
}

export interface LogEntry { id?: number; level?: number; time?: string; text?: string; source?: string; settingRef?: Record<string, unknown>; [key: string]: unknown }

export interface SettingsState {
  title?: string;
  theme?: "dark" | "light";
  /** The text of theme.ini: the colors that the user changed in the theme editor. */
  ownTheme?: string;
  generalPage?: SettingsPageDescriptor;
  plugins?: PluginsState;
  hotkeys?: HotkeyEntry[];
  windowLists?: WindowList[];
  /** Only the Rust version has the Programs page. */
  hasPrograms?: boolean;
  defaultActionHotkeys?: Record<string, string[]>;
  logs?: LogEntry[];
  logLevelFilter?: number[];
  openPage?: string;
  pageRequest?: unknown;
}

export interface ApplyStateOptions { preserveView?: boolean }

export const LOG_LEVELS = ["Error", "Warning", "Notice", "Info", "Debug", "Trace"] as const;
