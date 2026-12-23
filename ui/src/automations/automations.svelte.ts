// Automations page state: the saved list, the rule editor draft and the weekly timetable.
// Port of includes/ui/classes/AutomationsController.js without DOM work; texts match it.
import type { HostBridge, HostResult } from "../host/HostBridge";
import type { ActionLookup } from "../actions/actionForm";
import type { SaveResult } from "../settings/store.svelte";
import type { ParameterProblem, SettingsState } from "../settings/types";
import type { Automation, AutomationPageRequest, AutomationRuntime, AutomationsResult, Condition, Trigger, TriggerMode } from "./types";
import {
  automationIssues, clone, cronToSelection, defaultConditionValue, emptyAutomation, emptyTimetable, ensureConditionUiIds, exampleAutomation,
  localDateText, newAutomationId, newLeafCondition, newNotCondition, newOrCondition, newUiId, selectionToCron, stripUiFields, validDate,
  withDefaultOptions, type Issue, type Timetable,
} from "./rules";

export type MessageKind = "info" | "success" | "error";
/** error and errorField show a problem next to the grid or the stop date. */
export interface TimetableState { mode: "edit" | "extend"; triggerIndex: number; selection: Timetable; expiry: string; error: string; errorField: "" | "grid" | "expiry" }

function failureText(result: HostResult | null | undefined, fallback: string): string {
  const problems = Array.isArray(result?.problems) ? (result!.problems as { errors?: string[] }[]).flatMap(problem => problem.errors ?? []).join("; ") : "";
  return problems || `${result?.error || fallback}`;
}

export class AutomationsModel {
  loaded = $state(false);
  schemaVersion = 1;
  automations = $state<Automation[]>([]);
  runtime = $state<AutomationRuntime>({});
  availableActions = $state<string[]>([]);
  actionLabels = $state<Record<string, string>>({});
  draft = $state<Automation | null>(null);
  editorMode = $state<"" | "add" | "edit">("");
  showErrors = $state(false);
  message = $state("");
  messageKind = $state<MessageKind>("info");
  timetable = $state<TimetableState | null>(null);
  private initialDraft = "";
  private lastRequestToken = "";
  private pendingRequest: AutomationPageRequest | null = null;

  /** lookup describes the actions, so a required value that is empty is a problem of the draft. */
  constructor(private readonly host: HostBridge, private readonly lookup: ActionLookup = () => undefined) {}

  get dirty(): boolean { return Boolean(this.draft) && this.initialDraft !== JSON.stringify(stripUiFields(this.draft)); }

  /** All problems of the draft, linked to their fields. */
  get issues(): Issue[] {
    return this.draft ? automationIssues(this.draft, { availableActions: this.availableActions, existing: this.automations, adding: this.editorMode === "add", lookup: this.lookup }) : [];
  }

  /** Problems the editor shows now. An empty required value shows only after a save attempt, so a new rule does not start with errors. */
  get visibleIssues(): Issue[] { return this.issues.filter(issue => this.showErrors || !issue.required); }

  /** The first visible problem of one field, or "". */
  issueFor(field: string): string { return this.visibleIssues.find(issue => issue.field === field)?.text ?? ""; }

  /** The visible problems of the action, for the action editor. A problem of one value has the path of its field. */
  get actionProblems(): ParameterProblem[] {
    return this.visibleIssues.filter(issue => issue.field === "action").map(issue => ({ parameter: issue.path ?? "", path: issue.path ?? "", message: issue.text }));
  }

  /** Problems with no control of their own in the editor: a missing ID, or a damaged condition that has no UI id. */
  get otherIssues(): string[] {
    return this.visibleIssues.filter(issue => issue.field === "id" || issue.field.startsWith("condition:Condition ")).map(issue => issue.text);
  }

  setMessage(message: string, kind: MessageKind = "info"): void { this.message = message; this.messageKind = kind; }
  clearMessage(): void { this.setMessage(""); }

  /** Action names and labels from the plugin pages, and an AHK request to open one rule. */
  applyState(state: SettingsState | null): void {
    const pages = state?.plugins?.pages ?? [];
    this.actionLabels = Object.fromEntries([...(state?.generalPage ? [state.generalPage] : []), ...pages].flatMap(page => (page.actions ?? []).filter(action => action.action && action.label).map(action => [action.action, `${action.label}`])));
    if (!this.loaded) this.availableActions = [...new Set(pages.flatMap(page => (page.actions ?? []).map(action => `${action.action ?? ""}`.trim()).filter(Boolean)))].sort((first, second) => first.localeCompare(second));
    const request = state?.pageRequest as AutomationPageRequest | undefined;
    if (request?.kind === "automation" && request.token && request.token !== this.lastRequestToken) this.pendingRequest = { ...request, token: `${request.token}`, mode: `${request.mode ?? ""}`, automationId: `${request.automationId ?? ""}` };
    if (this.loaded) void this.applyPageRequest();
  }

  async load(): Promise<void> {
    try {
      const result = (await this.host.getAutomations()) as AutomationsResult;
      if (!result?.ok) throw new Error(result?.error || "Could not load automations");
      this.schemaVersion = Number(result.schemaVersion || 1);
      this.automations = Array.isArray(result.automations) ? result.automations : [];
      this.runtime = result.runtime ?? {};
      if (Array.isArray(result.availableActions)) this.availableActions = [...new Set(result.availableActions.map(action => `${action}`.trim()).filter(Boolean))].sort((first, second) => first.localeCompare(second));
      this.loaded = true;
      if (result.loadError) this.setMessage(result.loadError, "error");
      else await this.applyPageRequest();
    } catch (error) {
      this.automations = [];
      this.runtime = {};
      this.loaded = true;
      this.setMessage((error as Error).message || `${error}`, "error");
    }
  }

  /** Opens the rule AHK asked for. A changed draft of another rule asks first through confirmDiscard. */
  confirmDiscard: () => Promise<boolean> = async () => true;
  /** Whether the list has an editor with changed values. */
  listChanged: () => boolean = () => false;

  private async applyPageRequest(): Promise<void> {
    const request = this.pendingRequest;
    if (!request) return;
    this.pendingRequest = null;
    this.lastRequestToken = request.token;
    const automation = this.automations.find(entry => entry.id === request.automationId);
    if (!automation) {
      this.draft = null;
      this.timetable = null;
      this.setMessage(`Automation was not found: ${request.automationId}`, "error");
      return;
    }
    if ((this.draft ? this.draft.id !== request.automationId && this.dirty : this.listChanged()) && !(await this.confirmDiscard())) return;
    if (request.mode === "edit") {
      if (!this.draft || this.draft.id !== request.automationId) this.openEditor(automation, "edit");
      else this.timetable = null;
    } else if (request.mode === "extend") {
      if (!this.draft || this.draft.id !== request.automationId) this.openEditor(automation, "edit");
      this.openTimetable(-1, "extend");
    }
  }

  openEditor(automation: Automation, mode: "add" | "edit"): void {
    const draft = withDefaultOptions(clone(automation));
    ensureConditionUiIds(draft.conditions);
    this.draft = draft;
    this.editorMode = mode;
    this.initialDraft = JSON.stringify(stripUiFields(draft));
    // A saved rule with host problems shows them at once, so the user sees what to fix.
    this.showErrors = Boolean(automation.validationErrors?.length);
    this.timetable = null;
    this.clearMessage();
  }

  add(): void { this.openEditor(emptyAutomation(), "add"); }
  fromTemplate(templateId: string): void { this.openEditor(exampleAutomation(templateId), "add"); }
  edit(automationId: string): void {
    const automation = this.automations.find(entry => entry.id === automationId);
    if (automation) this.openEditor(automation, "edit");
  }

  /** Leaves the editor. Call it after the discard confirmation when the draft changed. */
  closeEditor(): void {
    this.draft = null;
    this.editorMode = "";
    this.timetable = null;
    this.clearMessage();
  }

  /** Validates and saves the draft. With problems it sends nothing, shows every problem next to its field and returns false. */
  async saveEditor(): Promise<boolean> {
    if (!this.draft) return false;
    if (this.issues.length) {
      this.showErrors = true;
      return false;
    }
    const saved = stripUiFields(this.draft);
    const automations = this.automations.map(entry => entry.id === saved.id ? saved : entry);
    if (!automations.some(entry => entry.id === saved.id)) automations.push(saved);
    return (await this.saveCollection(automations, "Automation saved.")).ok;
  }

  async duplicate(automationId: string): Promise<SaveResult> {
    const source = this.automations.find(entry => entry.id === automationId);
    if (!source) return { ok: false, error: "Automation not found" };
    const copy = clone(source);
    copy.id = newAutomationId();
    copy.name = `${copy.name} copy`;
    copy.enabled = false;
    delete copy.validationErrors;
    return this.saveCollection([...this.automations, copy], "Automation duplicated.");
  }

  async remove(automationId: string): Promise<SaveResult> {
    if (!this.automations.some(entry => entry.id === automationId)) return { ok: false, error: "Automation not found" };
    return this.saveCollection(this.automations.filter(entry => entry.id !== automationId), "Automation deleted.");
  }

  async toggle(automationId: string, enabled: boolean): Promise<void> {
    try {
      const result = await (enabled ? this.host.enableAutomation(automationId) : this.host.disableAutomation(automationId));
      if (!result?.ok) throw new Error(result?.error || "Could not change automation state");
      this.setMessage(enabled ? "Automation enabled." : "Automation disabled.", "success");
    } catch (error) {
      this.setMessage((error as Error).message || `${error}`, "error");
    }
    await this.reload();
  }

  /** run uses triggers' conditions; test runs the action without them. */
  async runCommand(command: "run" | "test", automationId: string): Promise<SaveResult> {
    try {
      const result = await (command === "test" ? this.host.testAutomationAction(automationId) : this.host.runAutomation(automationId));
      if (!result?.ok) throw new Error(result?.error || "Automation action failed");
      this.setMessage(command === "test" ? "Action test completed." : "Automation run completed.", "success");
      await this.reload();
      return { ok: true };
    } catch (error) {
      this.setMessage((error as Error).message || `${error}`, "error");
      await this.reload();
      return { ok: true };
    }
  }

  async showOsd(kind: "battery" | "sleep"): Promise<void> {
    try {
      const result = await (kind === "battery" ? this.host.showLowBatteryOsd() : this.host.showTimeUntilSleep());
      if (!result?.ok) throw new Error(result?.error || "Could not show OSD");
      this.setMessage("OSD shown.", "success");
    } catch (error) {
      this.setMessage((error as Error).message || `${error}`, "error");
    }
  }

  /** Reloads the list and keeps the current message. */
  private async reload(): Promise<void> {
    const message = this.message;
    const kind = this.messageKind;
    await this.load();
    if (this.messageKind !== "error" || !this.message) this.setMessage(message, kind);
  }

  async saveCollection(automations: Automation[], successMessage: string): Promise<SaveResult> {
    try {
      const payload = { schemaVersion: this.schemaVersion || 1, automations: automations.map(entry => stripUiFields(entry)) };
      const result = await this.host.saveAutomations(payload);
      if (!result?.ok) throw new Error(failureText(result, "Could not save automations"));
      this.draft = null;
      this.editorMode = "";
      this.timetable = null;
      this.setMessage(successMessage, "success");
      await this.reload();
      return { ok: true };
    } catch (error) {
      const text = (error as Error).message || `${error}`;
      this.setMessage(text, "error");
      return { ok: false, error: text };
    }
  }

  // Draft triggers.
  addTrigger(type: "schedule" | "interval"): void {
    this.draft?.triggers.push(type === "interval" ? { type: "interval", value: 1000 } : { type: "schedule", value: "0 9 * * *" });
  }

  duplicateTrigger(idx: number): void {
    const trigger = this.draft?.triggers[idx];
    if (trigger) this.draft!.triggers.splice(idx + 1, 0, clone(trigger));
  }

  deleteTrigger(idx: number): void { this.draft?.triggers.splice(idx, 1); }

  setTriggerMode(trigger: Trigger, mode: TriggerMode): void {
    trigger.type = mode === "interval" ? "interval" : "schedule";
    trigger.value = mode === "interval" ? 1000 : mode === "hours" ? "* 8-17 * * 1-5" : "0 9 * * *";
    trigger._mode = mode;
    delete trigger._schedule;
  }

  /** The simple schedule editor: one time or an hour range, on the checked days. No days keeps an invalid "-" so validation reports it. */
  setSchedule(trigger: Trigger, fields: { time?: string; start?: string; end?: string; days: number[] }): void {
    const days = fields.days.join(",");
    const time = fields.time?.split(":");
    trigger._schedule = { mode: time ? "time" : "hours", time: fields.time, start: fields.start, end: fields.end, days: fields.days };
    trigger.value = time ? `${Number(time[1])} ${Number(time[0])} * * ${days || "-"}` : `* ${fields.start}-${fields.end} * * ${days || "-"}`;
  }

  // Draft conditions. Group ids are UI-only and are removed on save.
  addTopCondition(kind: "leaf" | "or" | "not"): void {
    this.draft?.conditions.push(kind === "or" ? newOrCondition() : kind === "not" ? newNotCondition() : newLeafCondition());
  }

  private findCondition(uiId: string): { condition: Condition; parentArray: Condition[] | null; index: number; parent: Condition | null } | null {
    const visit = (condition: Condition, parentArray: Condition[] | null, index: number, parent: Condition | null): ReturnType<AutomationsModel["findCondition"]> => {
      if (condition?._uiId === uiId) return { condition, parentArray, index, parent };
      if (condition?.type === "or" && Array.isArray(condition.value)) {
        for (let childIdx = 0; childIdx < condition.value.length; childIdx += 1) {
          const match = visit(condition.value[childIdx] as Condition, condition.value as Condition[], childIdx, condition);
          if (match) return match;
        }
      } else if (condition?.type === "not" && condition.value && typeof condition.value === "object") {
        return visit(condition.value as Condition, null, 0, condition);
      }
      return null;
    };
    for (let idx = 0; idx < (this.draft?.conditions.length ?? 0); idx += 1) {
      const match = visit(this.draft!.conditions[idx], this.draft!.conditions, idx, null);
      if (match) return match;
    }
    return null;
  }

  addConditionChild(uiId: string): void {
    const match = this.findCondition(uiId);
    if (match?.condition.type === "or") (match.condition.value as Condition[]).push(newLeafCondition());
  }

  wrapConditionNot(uiId: string): void {
    const match = this.findCondition(uiId);
    if (!match) return;
    const wrapped: Condition = { type: "not", value: match.condition, _uiId: newUiId() };
    if (match.parentArray) match.parentArray[match.index] = wrapped;
    else if (match.parent?.type === "not") match.parent.value = wrapped;
  }

  deleteCondition(uiId: string): void {
    const match = this.findCondition(uiId);
    if (!match) return;
    if (match.parentArray) match.parentArray.splice(match.index, 1);
    else if (match.parent?.type === "not") match.parent.value = newLeafCondition();
  }

  setConditionType(condition: Condition, type: string): void {
    condition.type = type;
    condition.value = defaultConditionValue(type);
  }

  // Weekly timetable.
  openTimetable(triggerIndex: number, mode: "edit" | "extend"): void {
    const selection = emptyTimetable();
    let expiry = "";
    if (mode === "edit" && triggerIndex >= 0) {
      const trigger = this.draft?.triggers[triggerIndex];
      expiry = trigger?.expires ?? "";
      cronToSelection(`${trigger?.value ?? ""}`, selection);
    }
    this.timetable = { mode, triggerIndex, selection, expiry, error: "", errorField: "" };
  }

  closeTimetable(): void { this.timetable = null; }
  clearTimetable(): void { if (this.timetable) { this.timetable.selection = emptyTimetable(); this.clearTimetableError("grid"); } }
  private clearTimetableError(field: "grid" | "expiry"): void {
    if (this.timetable?.errorField === field) { this.timetable.error = ""; this.timetable.errorField = ""; }
  }
  paint(day: number, hour: number, on: boolean): void {
    if (!this.timetable || day < 0 || day > 6 || hour < 0 || hour > 23) return;
    this.timetable.selection[day][hour] = on;
    if (on) this.clearTimetableError("grid");
  }
  toggleDay(day: number): void {
    const row = this.timetable?.selection[day];
    if (row) { row.fill(row.some(on => !on)); this.clearTimetableError("grid"); }
  }
  toggleHour(hour: number): void {
    const selection = this.timetable?.selection;
    if (!selection) return;
    const on = selection.some(day => !day[hour]);
    selection.forEach(day => { day[hour] = on; });
    this.clearTimetableError("grid");
  }
  /** Selects the hours from firstHour to lastHour (included) on the given grid rows (0 is Monday). */
  fillTimetable(rows: number[], firstHour: number, lastHour: number): void {
    for (const row of rows) for (let hour = firstHour; hour <= lastHour; hour += 1) this.paint(row, hour, true);
  }
  setTimetableExpiry(expiry: string): void {
    if (!this.timetable) return;
    this.timetable.expiry = expiry;
    this.clearTimetableError("expiry");
  }

  /** Replaces the edited trigger, or adds triggers for Extend. Extend needs a stop date from today on. */
  applyTimetable(now = new Date()): boolean {
    const table = this.timetable;
    if (!table || !this.draft) return false;
    const expressions = selectionToCron(table.selection);
    const fail = (errorField: "grid" | "expiry", error: string) => { table.error = error; table.errorField = errorField; return false; };
    const today = localDateText(now);
    if (!expressions.length) return fail("grid", "No hour is selected. Click or drag over the hours when the rule may run, for example Mon to Fri from 9 to 17.");
    if (table.expiry && !validDate(table.expiry)) return fail("expiry", `Stop date "${table.expiry}" is not a valid date. Pick a date in the calendar, for example ${today}.`);
    if (table.mode === "extend" && !table.expiry) return fail("expiry", `Extend needs a stop date. Pick the last day of the extra hours, for example ${today}.`);
    if (table.mode === "extend" && table.expiry < today) return fail("expiry", `Stop date ${table.expiry} is in the past. Pick today (${today}) or a later day.`);
    const triggers: Trigger[] = expressions.map(value => ({ type: "schedule", value, ...(table.expiry ? { expires: table.expiry } : {}) }));
    if (table.mode === "extend") this.draft.triggers.push(...triggers);
    else this.draft.triggers.splice(table.triggerIndex, 1, ...triggers);
    this.timetable = null;
    this.setMessage("Timetable applied. Save the automation to keep it.", "info");
    return true;
  }
}
