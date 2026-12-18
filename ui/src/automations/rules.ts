// Pure automation rules: cron parsing, readable previews, validation and the weekly timetable.
// Port of includes/ui/classes/AutomationsController.js; texts and limits match it.
import type { Automation, Condition, ScheduleFields, Trigger } from "./types";

export interface CronField { values: Set<number>; restricted: boolean }
export interface ParsedCron { expression: string; fields: [CronField, CronField, CronField, CronField, CronField] }

export const CONDITION_TYPES = [
  { value: "idle", label: "No input for at least, seconds" },
  { value: "window-exists", label: "Window exists" },
  { value: "window-active", label: "Window is active" },
  { value: "window-topmost", label: "Window is topmost" },
  { value: "power-source", label: "Power source" },
  { value: "battery-percent-at-most", label: "Battery percent at most" },
  { value: "battery-minutes-at-most", label: "Battery minutes at most" },
  { value: "charging", label: "Charging" },
] as const;

export const SIMPLE_ACTIONS = ["PreventSleep", "ShowLowBatteryOsd", "ShowTimeUntilSleep", "StartFakeScreensaver", "StopFakeScreensaver"];
const BUILTIN_LABELS: Record<string, string> = { PreventSleep: "Keep the computer awake", ShowLowBatteryOsd: "Show battery information", ShowTimeUntilSleep: "Show time until sleep", StartFakeScreensaver: "Start the black screensaver", StopFakeScreensaver: "Stop the screensaver", DismissMatchingWindows: "Dismiss matching windows" };
const DEFAULT_OPTIONS = { catchUp: false, conditionMode: "each-trigger", logRuns: true, notifyOnError: false, showInTray: false };
const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

export const conditionUsesNumber = (type: string) => ["idle", "battery-percent-at-most", "battery-minutes-at-most"].includes(type);

export function defaultConditionValue(type: string): unknown {
  if (type === "idle") return 1000;
  if (type === "battery-percent-at-most" || type === "battery-minutes-at-most") return 15;
  if (type === "power-source") return "battery";
  if (type === "charging") return true;
  return "";
}

let uiCounter = 0;
export const newUiId = () => `condition-${Date.now().toString(36)}-${(uiCounter++).toString(36)}`;
export const newAutomationId = () => `automation-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
export const newLeafCondition = (): Condition => ({ type: "idle", value: 1000, _uiId: newUiId() });
export const newOrCondition = (): Condition => ({ type: "or", value: [newLeafCondition()], _uiId: newUiId() });
export const newNotCondition = (): Condition => ({ type: "not", value: newLeafCondition(), _uiId: newUiId() });

export function clone<T>(value: T): T { return JSON.parse(JSON.stringify(value)) as T; }

export function ensureConditionUiIds(value: unknown): void {
  if (Array.isArray(value)) { value.forEach(ensureConditionUiIds); return; }
  if (!value || typeof value !== "object") return;
  const condition = value as Condition;
  condition._uiId ||= newUiId();
  if (condition.type === "or" && Array.isArray(condition.value)) condition.value.forEach(ensureConditionUiIds);
  if (condition.type === "not") ensureConditionUiIds(condition.value);
}

/** Removes the editor-only fields and host validation messages before saving or comparing. */
export function stripUiFields<T>(value: T): T {
  if (Array.isArray(value)) return value.map(stripUiFields) as T;
  if (!value || typeof value !== "object") return value;
  return Object.fromEntries(Object.entries(value).filter(([key]) => !["_uiId", "_mode", "_schedule", "validationErrors"].includes(key)).map(([key, entry]) => [key, stripUiFields(entry)])) as T;
}

export function withDefaultOptions(automation: Automation): Automation {
  return { ...automation, conditions: automation.conditions ?? [], triggers: automation.triggers ?? [], options: { ...DEFAULT_OPTIONS, ...(automation.options ?? {}) } };
}

export function emptyAutomation(): Automation {
  return { id: newAutomationId(), name: "", enabled: true, triggers: [{ type: "schedule", value: "0 9 * * *" }], conditions: [], action: "", options: { ...DEFAULT_OPTIONS } };
}

export const TEMPLATES = [["keep-awake", "Keep awake during work hours"], ["low-battery", "Low battery warning"], ["fake-screensaver", "Start a screensaver"], ["dismiss-popup", "Dismiss a popup"]] as const;

export function exampleAutomation(exampleId: string): Automation {
  const base = emptyAutomation();
  if (exampleId === "dismiss-popup") {
    Object.assign(base, { name: "Dismiss matching popup", triggers: [{ type: "interval", value: 1000 }], conditions: [{ type: "window-exists", value: "ahk_class TRegCheckDlg" }], action: "DismissMatchingWindows(ahk_class TRegCheckDlg, {Escape})" });
  } else if (exampleId === "low-battery") {
    Object.assign(base, { name: "Low battery warning", triggers: [{ type: "interval", value: 30000 }], conditions: [{ type: "power-source", value: "battery" }, { type: "battery-percent-at-most", value: 15 }], action: "ShowLowBatteryOsd()" });
    base.options!.conditionMode = "on-enter";
  } else if (exampleId === "fake-screensaver") {
    Object.assign(base, { name: "Start fake screensaver at night", triggers: [{ type: "schedule", value: "0 23 * * *" }], action: "StartFakeScreensaver()" });
  } else {
    Object.assign(base, { name: "Keep awake during work hours", triggers: [{ type: "schedule", value: "* 8-17 * * 1-5" }], conditions: [{ type: "idle", value: 10000 }], action: "PreventSleep()" });
  }
  return base;
}

export function actionName(action: string): string {
  return `${action ?? ""}`.trim().match(/^([A-Za-z_][A-Za-z0-9_]*)\s*\(/)?.[1] ?? "";
}

export function actionLabel(action: string, labels: Record<string, string> = {}): string {
  const name = actionName(action);
  return labels[name] || BUILTIN_LABELS[name] || name.replace(/([a-z])([A-Z])/g, "$1 $2") || "Choose an action";
}

export function dismissArguments(action: string): [string, string] | null {
  const match = `${action}`.match(/^DismissMatchingWindows\(([^,()]*),\s*([^,()]*)\)$/);
  return match ? [match[1].trim(), match[2].trim()] : null;
}

export function parseCronField(text: string, minimum: number, maximum: number, normalizeSunday = false): CronField {
  const values = new Set<number>();
  for (const itemText of `${text}`.split(",")) {
    const parts = itemText.trim().split("/");
    if (!parts[0] || parts.length > 2) throw new Error(`invalid cron item ${itemText}`);
    const step = parts.length === 2 ? Number(parts[1]) : 1;
    if (!Number.isInteger(step) || step <= 0) throw new Error(`invalid cron step ${itemText}`);
    let start: number;
    let end: number;
    if (parts[0] === "*") { start = minimum; end = maximum; }
    else if (parts[0].includes("-")) {
      const range = parts[0].split("-");
      if (range.length !== 2) throw new Error(`invalid cron range ${itemText}`);
      start = Number(range[0]);
      end = Number(range[1]);
    } else {
      start = Number(parts[0]);
      end = parts.length === 2 ? maximum : start;
    }
    if (!Number.isInteger(start) || !Number.isInteger(end) || start < minimum || end > maximum || start > end) throw new Error(`cron value is outside ${minimum}-${maximum}`);
    for (let current = start; current <= end; current += step) values.add(normalizeSunday && current === 7 ? 0 : current);
  }
  return { values, restricted: text !== "*" };
}

export function parseCron(expression: string): ParsedCron {
  const fields = `${expression ?? ""}`.trim().split(/\s+/);
  if (fields.length !== 5) throw new Error("cron schedule must contain five fields");
  return { expression, fields: [parseCronField(fields[0], 0, 59), parseCronField(fields[1], 0, 23), parseCronField(fields[2], 1, 31), parseCronField(fields[3], 1, 12), parseCronField(fields[4], 0, 7, true)] };
}

/** Simple editor fields for a schedule: one time, or every minute in an hour range, on chosen weekdays. Anything else is custom. */
export function scheduleFields(trigger: Pick<Trigger, "value" | "_schedule">): ScheduleFields {
  const match = `${trigger.value}`.match(/^(\d+|\*) (\*|\d+(?:-\d+)?) \* \* (\*|[0-7](?:[-,][0-7])*)$/);
  if (!match || Number(match[2].split("-").pop()) > 23 || (match[1] !== "*" && (Number(match[1]) > 59 || match[2] === "*" || match[2].includes("-")))) return trigger._schedule ?? { mode: "custom" };
  const hours = match[2] === "*" ? ["0", "23"] : match[2].split("-");
  let days: number[];
  try { days = [...parseCron(`${trigger.value}`).fields[4].values]; } catch { return { mode: "custom" }; }
  return { mode: match[1] === "*" ? "hours" : "time", time: `${hours[0].padStart(2, "0")}:${match[1].padStart(2, "0")}`, start: hours[0], end: hours[1] ?? hours[0], days };
}

export function compactNumbers(values: number[]): string {
  if (!values.length) return "*";
  const sorted = [...new Set(values)].sort((first, second) => first - second);
  const parts: string[] = [];
  let start = sorted[0];
  let previous = sorted[0];
  for (let idx = 1; idx <= sorted.length; idx += 1) {
    const current = sorted[idx];
    if (current === previous + 1) { previous = current; continue; }
    parts.push(start === previous ? `${start}` : `${start}-${previous}`);
    start = current;
    previous = current;
  }
  return parts.join(",");
}

export const weekdayNames = (values: Iterable<number>) => [...values].sort((first, second) => first - second).map(day => WEEKDAYS[day]).join(", ");

export function cronPreview(expression: string): string {
  try {
    const parsed = parseCron(expression);
    const fields = scheduleFields({ value: expression });
    if (fields.mode !== "custom") {
      const days = fields.days!.length === 7 ? "every day" : weekdayNames(new Set(fields.days));
      return fields.mode === "time" ? `At ${fields.time}, ${days}` : `Every minute from ${`${fields.start}`.padStart(2, "0")}:00 to ${`${fields.end}`.padStart(2, "0")}:59, ${days}`;
    }
    const [minutes, hours, dom, months, weekdays] = parsed.fields;
    const minuteText = minutes.values.size === 60 ? "Every minute" : `Minute ${compactNumbers([...minutes.values])}`;
    const hourText = hours.values.size === 24 ? "all day" : `at hour ${compactNumbers([...hours.values])}`;
    const domText = dom.restricted ? `day ${compactNumbers([...dom.values])} of month` : "";
    const weekdayText = weekdays.restricted ? weekdayNames(weekdays.values) : "";
    const dayText = domText && weekdayText ? `on ${domText} or ${weekdayText}` : domText ? `on ${domText}` : weekdayText ? `on ${weekdayText}` : "every day";
    const monthText = months.restricted ? ` in month ${compactNumbers([...months.values])}` : "";
    return `${minuteText}, ${hourText}, ${dayText}${monthText}`;
  } catch (error) {
    return (error as Error).message;
  }
}

export function intervalPreview(value: unknown): string {
  const interval = Number(value);
  return Number.isInteger(interval) && interval >= 1000 && interval < 60000 ? `Every ${interval / 1000} ${interval === 1000 ? "second" : "seconds"}` : "Use an interval from 1 to 59.999 seconds";
}

export const localDateText = (date: Date) => `${date.getFullYear()}-${`${date.getMonth() + 1}`.padStart(2, "0")}-${`${date.getDate()}`.padStart(2, "0")}`;

export function validDate(value: unknown): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(`${value ?? ""}`)) return false;
  const parsed = new Date(`${value}T00:00:00`);
  return !Number.isNaN(parsed.getTime()) && localDateText(parsed) === value;
}

export function triggerError(trigger: Trigger): string {
  if (trigger.expires && !validDate(trigger.expires)) return "Choose a valid stop date.";
  if (trigger.type === "interval") {
    const interval = Number(trigger.value);
    return Number.isInteger(interval) && interval >= 1000 && interval < 60000 ? "" : "Use an interval from 1 to 59.999 seconds.";
  }
  try { parseCron(`${trigger.value}`); }
  catch (error) { return trigger._schedule?.days?.length === 0 ? "Select at least one day." : (error as Error).message; }
  return "";
}

export function triggerSummary(triggers: Trigger[]): string {
  if (!triggers.length) return "No trigger";
  return triggers.map(trigger => `${trigger.type === "schedule" ? cronPreview(`${trigger.value}`) : intervalPreview(trigger.value)}${trigger.expires ? ` (through ${trigger.expires})` : ""}`).join(" or ");
}

export function conditionSummary(condition: Condition): string {
  if (condition.type === "or") return `(${((condition.value as Condition[]) ?? []).map(conditionSummary).join(" or ")})`;
  if (condition.type === "not") return `not (${conditionSummary((condition.value as Condition) ?? { type: "", value: "" })})`;
  if (condition.type === "idle") return `no input for at least ${Number(condition.value) / 1000} seconds`;
  if (condition.type === "battery-percent-at-most") return `battery is at ${condition.value}% or below`;
  if (condition.type === "battery-minutes-at-most") return `${condition.value} minutes of battery or less remain`;
  if (condition.type === "charging") return condition.value ? "the battery is charging" : "the battery is not charging";
  if (condition.type === "power-source") return condition.value === "ac" ? "the computer is plugged in" : "the computer is on battery";
  const label = CONDITION_TYPES.find(entry => entry.value === condition.type)?.label ?? condition.type;
  return `${label} ${condition.value}`;
}

export const conditionSummaryList = (conditions: Condition[]) => conditions.map(conditionSummary).join(" and ");

export function automationPreview(automation: Automation, labels: Record<string, string> = {}): string {
  const conditions = conditionSummaryList(automation.conditions ?? []);
  return `${triggerSummary(automation.triggers ?? [])}${conditions ? `, only if ${conditions}` : ""}. Then: ${actionLabel(automation.action, labels)}.`;
}

export function findNextCron(parsed: ParsedCron, now = new Date()): Date | null {
  const candidate = new Date(now);
  candidate.setSeconds(0, 0);
  candidate.setMinutes(candidate.getMinutes() + 1);
  const [minutes, hours, dom, months, weekdays] = parsed.fields;
  for (let offset = 0; offset < 527040; offset += 1) {
    const base = minutes.values.has(candidate.getMinutes()) && hours.values.has(candidate.getHours()) && months.values.has(candidate.getMonth() + 1);
    const domMatch = dom.values.has(candidate.getDate());
    const weekdayMatch = weekdays.values.has(candidate.getDay());
    const dayMatch = dom.restricted && weekdays.restricted ? domMatch || weekdayMatch : domMatch && weekdayMatch;
    if (base && dayMatch) return new Date(candidate);
    candidate.setMinutes(candidate.getMinutes() + 1);
  }
  return null;
}

export function nextRunPreview(automation: Automation, now = new Date()): string {
  let nextDate: Date | null = null;
  let nextInterval: number | null = null;
  for (const trigger of automation.triggers ?? []) {
    try {
      const interval = Number(trigger.value);
      if (trigger.type === "interval" && (!Number.isInteger(interval) || interval < 1000 || interval >= 60000)) continue;
      const candidate = trigger.type === "interval" ? new Date(now.getTime() + interval) : findNextCron(parseCron(`${trigger.value}`), now);
      if (!candidate || (trigger.expires && (!validDate(trigger.expires) || candidate > new Date(`${trigger.expires}T23:59:59`)))) continue;
      if (!nextDate || candidate < nextDate) {
        nextDate = candidate;
        nextInterval = trigger.type === "interval" ? interval : null;
      }
    } catch { /* An invalid trigger has no next run. */ }
  }
  if (nextInterval !== null) return `Next interval check in about ${nextInterval / 1000} seconds after the rule starts.`;
  return nextDate ? `Next schedule match: ${nextDate.toLocaleString()}.` : "No upcoming check with the current triggers.";
}

function validateCondition(condition: Condition | null | undefined, depth: number, path: string, errors: string[]): void {
  if (!condition || typeof condition !== "object") { errors.push(`${path} must be an object.`); return; }
  if (depth > 3) errors.push(`${path} exceeds nesting depth 3.`);
  if (condition.type === "or") {
    const children = condition.value as Condition[];
    if (!Array.isArray(children) || !children.length) errors.push(`${path} OR group needs a condition.`);
    (children ?? []).forEach((child, idx) => validateCondition(child, depth + 1, `${path}.OR ${idx + 1}`, errors));
    return;
  }
  if (condition.type === "not") { validateCondition(condition.value as Condition, depth + 1, `${path}.NOT`, errors); return; }
  if (!CONDITION_TYPES.some(entry => entry.value === condition.type)) errors.push(`${path} has unsupported type.`);
  if (["window-exists", "window-active", "window-topmost"].includes(condition.type) && !`${condition.value ?? ""}`.trim()) errors.push(`${path} window selector cannot be empty.`);
  if (condition.type === "power-source" && !["ac", "battery"].includes(`${condition.value}`)) errors.push(`${path} power source must be AC or battery.`);
  const ranges: Record<string, [number, number]> = { idle: [0, 2147483647], "battery-percent-at-most": [0, 100], "battery-minutes-at-most": [0, 10080] };
  const range = ranges[condition.type];
  if (range) {
    const numeric = Number(condition.value);
    if (!Number.isInteger(numeric) || numeric < range[0] || numeric > range[1]) errors.push(`${path} value must be ${range[0]}-${range[1]}.`);
  }
}

/** The same checks as the current page. availableActions is empty when the host did not send the list. */
export function validateAutomation(automation: Automation, context: { availableActions: string[]; existing: Automation[]; adding: boolean }): string[] {
  const errors: string[] = [];
  if (!`${automation.id ?? ""}`.trim()) errors.push("ID cannot be empty.");
  if (!`${automation.name ?? ""}`.trim()) errors.push("Name cannot be empty.");
  const name = actionName(automation.action);
  if (!`${automation.action ?? ""}`.trim()) errors.push("Action cannot be empty.");
  else if (context.availableActions.length && !context.availableActions.includes(name)) errors.push(`Unknown action: ${name || automation.action}.`);
  const args = dismissArguments(automation.action);
  if (args && !args[0]) errors.push("Window selector cannot be empty.");
  if (args && !args[1]) errors.push("Choose a key to send to the matching windows.");
  if (!Array.isArray(automation.triggers) || !automation.triggers.length) errors.push("At least one trigger is required.");
  (automation.triggers ?? []).forEach((trigger, idx) => {
    if (trigger.type === "interval") {
      const interval = Number(trigger.value);
      if (!Number.isInteger(interval) || interval < 1000 || interval >= 60000) errors.push(`Trigger ${idx + 1}: interval must be 1000-59999 ms.`);
    } else if (trigger.type === "schedule") {
      try { parseCron(`${trigger.value ?? ""}`); } catch (error) { errors.push(`Trigger ${idx + 1}: ${(error as Error).message}.`); }
      if (trigger.expires && !validDate(trigger.expires)) errors.push(`Trigger ${idx + 1}: expiry date is invalid.`);
    } else errors.push(`Trigger ${idx + 1}: unsupported type.`);
  });
  (automation.conditions ?? []).forEach((condition, idx) => validateCondition(condition, 1, `Condition ${idx + 1}`, errors));
  if (automation.options?.conditionMode === "on-enter" && !(automation.conditions ?? []).length) errors.push("Only when conditions become true requires a condition.");
  if (context.adding && context.existing.some(entry => entry.id === automation.id && entry !== automation)) errors.push("Automation ID must be unique.");
  return errors;
}

// Weekly timetable: rows are Monday..Sunday, columns are hours 0..23.
export type Timetable = boolean[][];
export const emptyTimetable = (): Timetable => Array.from({ length: 7 }, () => Array<boolean>(24).fill(false));
const DAY_TO_ROW: Record<number, number> = { 1: 0, 2: 1, 3: 2, 4: 3, 5: 4, 6: 5, 0: 6 };
const ROW_TO_DAY = [1, 2, 3, 4, 5, 6, 0];

/** Fills the grid from a cron expression. Returns false when the expression limits days of month or months. */
export function cronToSelection(expression: string, selection: Timetable): boolean {
  try {
    const parsed = parseCron(expression);
    if (parsed.fields[2].restricted || parsed.fields[3].restricted) return false;
    const days = parsed.fields[4].restricted ? [...parsed.fields[4].values] : [0, 1, 2, 3, 4, 5, 6];
    for (const day of days) for (const hour of parsed.fields[1].values) selection[DAY_TO_ROW[day]][hour] = true;
    return true;
  } catch {
    return false;
  }
}

function compactDays(rows: number[]): string {
  if (rows.length === 7) return "*";
  const days = rows.map(row => ROW_TO_DAY[row]);
  const weekdays = days.filter(day => day !== 0);
  const text = compactNumbers(weekdays);
  if (!days.includes(0)) return text;
  return weekdays.length ? `${text},0` : "0";
}

/** One cron expression per group of days with the same hours. */
export function selectionToCron(selection: Timetable): string[] {
  const groups = new Map<string, { hours: number[]; days: number[] }>();
  selection.forEach((hours, row) => {
    const enabled = hours.flatMap((on, hour) => on ? [hour] : []);
    if (!enabled.length) return;
    const key = enabled.join(",");
    if (!groups.has(key)) groups.set(key, { hours: enabled, days: [] });
    groups.get(key)!.days.push(row);
  });
  return [...groups.values()].map(group => `* ${compactNumbers(group.hours)} * * ${compactDays(group.days)}`);
}

export function formatDuration(totalSeconds: unknown): string {
  const safe = Math.max(0, Math.floor(Number(totalSeconds) || 0));
  return `${Math.floor(safe / 3600)}:${`${Math.floor((safe % 3600) / 60)}`.padStart(2, "0")}:${`${safe % 60}`.padStart(2, "0")}`;
}

export function formatTimestamp(timestamp: unknown): string {
  const text = `${timestamp ?? ""}`;
  return /^\d{14}$/.test(text) ? `${text.slice(0, 4)}-${text.slice(4, 6)}-${text.slice(6, 8)} ${text.slice(8, 10)}:${text.slice(10, 12)}:${text.slice(12, 14)}` : text;
}
