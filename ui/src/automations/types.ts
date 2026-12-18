// Automation records as plugins/Automations stores them. UI-only fields start with an underscore and are removed before saving.

export interface Trigger {
  type: "schedule" | "interval" | string;
  /** A five-field cron expression for schedule, milliseconds for interval. */
  value: string | number;
  /** Local date YYYY-MM-DD; the trigger stops after it. */
  expires?: string;
  _mode?: TriggerMode;
  _schedule?: ScheduleFields;
}

export type TriggerMode = "time" | "hours" | "interval" | "custom";

export interface ScheduleFields { mode: TriggerMode; time?: string; start?: string | number; end?: string | number; days?: number[] }

export interface Condition {
  type: string;
  value: unknown;
  _uiId?: string;
}

export interface AutomationOptions {
  catchUp?: boolean;
  conditionMode?: "each-trigger" | "on-enter" | string;
  logRuns?: boolean;
  notifyOnError?: boolean;
  showInTray?: boolean;
}

export interface Automation {
  id: string;
  name: string;
  enabled: boolean;
  triggers: Trigger[];
  conditions: Condition[];
  action: string;
  options?: AutomationOptions;
  validationErrors?: string[];
}

export interface AutomationRunState {
  running?: boolean;
  lastResult?: { ok?: boolean; time?: string; error?: string };
  nextDue?: { known?: boolean; secondsUntil?: number };
}

export interface AutomationRuntime {
  running?: boolean;
  battery?: { hasBattery?: boolean; percent?: number; charging?: boolean; powerSource?: string };
  nextDue?: { known?: boolean; name?: string; secondsUntil?: number };
  automations?: Record<string, AutomationRunState>;
}

export interface AutomationsResult {
  ok: boolean;
  error?: string;
  schemaVersion?: number;
  automations?: Automation[];
  runtime?: AutomationRuntime;
  availableActions?: string[];
  loadError?: string;
  problems?: { errors?: string[] }[];
}

/** A request from AHK (tray menu or OSD) to open one automation for editing or extending. */
export interface AutomationPageRequest { kind: "automation"; token: string; mode: "edit" | "extend" | string; automationId: string }
