// Shapes of the settings payload that AKGui._populateSettingsPage sends through SettingsPageBridge.applyState.

export type FieldValue = string | number | boolean;

export interface FieldOption { value: FieldValue; label?: string }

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

export interface HotkeyEntry { hotKey: string; action: string }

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
  generalPage?: SettingsPageDescriptor;
  plugins?: PluginsState;
  hotkeys?: HotkeyEntry[];
  defaultActionHotkeys?: Record<string, string[]>;
  logs?: LogEntry[];
  logLevelFilter?: number[];
  syntheticWorkspaces?: WorkspaceSettings | null;
  openPage?: string;
  pageRequest?: unknown;
}

export interface ApplyStateOptions { preserveView?: boolean }

export interface WorkspaceInfo { id: string; slot?: string; badge?: string; directionLabel?: string; defaultColor?: string; customName?: string; customColor?: string; label?: string; color?: string }

/** Synthetic Workspaces snapshot from AKApp.GetSyntheticWorkspaceSettingsSnapshot. */
export interface WorkspaceSettings {
  enabled?: boolean | number;
  loaded?: boolean;
  running?: boolean;
  switchingEnabled?: boolean;
  status?: "loading" | "disabled" | "running" | "stopped" | "error" | string;
  message?: string;
  error?: string;
  canEdit?: boolean;
  canOpenOverview?: boolean;
  canRestoreWindows?: boolean;
  actionReason?: string;
  windowExclusions?: Record<string, number>;
  workspaces?: WorkspaceInfo[];
}

export const LOG_LEVELS = ["Error", "Warning", "Notice", "Info", "Debug", "Trace"] as const;
