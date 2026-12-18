// Synthetic Workspaces panel state. Port of includes/ui/classes/SyntheticWorkspacesController.js:
// per-row versions so a late failure does not undo newer typing, one queued save per row,
// and saves that must return the updated workspace list.
import type { HostBridge, WorkspaceCommand } from "../host/HostBridge";
import type { WorkspaceInfo, WorkspaceSettings } from "../settings/types";

type RowField = "customName" | "customColor";
interface SaveRequest { reset: boolean; customName: string; customColor: string; versions: Record<RowField, number> }

export interface WorkspaceRow {
  id: string;
  /** Direction slot from the plugin: n, ne, e, se, s, sw, w or nw. */
  slot: string;
  badge: string;
  label: string;
  title: string;
  namePlaceholder: string;
  defaultColor: string;
  name: string;
  color: string;
  saved: Record<RowField, string>;
  versions: Record<RowField, number>;
  dirty: RowField[];
  focused: RowField | null;
  pending: boolean;
  queued: SaveRequest | null;
  error: string;
}

const STATUS_LABELS: Record<string, string> = { loading: "Workspaces are starting.", disabled: "Plugin is disabled.", running: "Workspaces are running.", stopped: "Workspaces are stopped.", error: "Workspaces need attention." };
export const COLOR_ERROR = "Use six hex digits for the color, or leave it empty.";

/** "" for empty, six uppercase hex digits for #RRGGBB, 0xRRGGBB or RRGGBB, otherwise null. */
export function normalizeWorkspaceColor(value: unknown): string | null {
  const text = `${value ?? ""}`.trim();
  if (!text) return "";
  const match = /^(?:#|0x)?([0-9a-f]{6})$/i.exec(text);
  return match ? match[1].toUpperCase() : null;
}

/** Cells of the 3 x 3 map, by rows, as in the overview. null is the middle cell (Control Center), which holds no workspace. */
export const GRID_SLOTS: (string | null)[] = ["nw", "n", "ne", "w", null, "e", "sw", "s", "se"];

/** Places rows in the 3 x 3 map by their slot. A row with an unknown or repeated slot takes the next free workspace cell. */
export function gridCells<T extends { slot: string }>(rows: T[]): (T | null)[] {
  const cells: (T | null)[] = GRID_SLOTS.map(() => null);
  const rest: T[] = [];
  for (const row of rows) {
    const index = GRID_SLOTS.indexOf(row.slot);
    if (index >= 0 && !cells[index]) cells[index] = row; else rest.push(row);
  }
  for (let index = 0; index < cells.length && rest.length; index += 1) if (GRID_SLOTS[index] && !cells[index]) cells[index] = rest.shift()!;
  return cells;
}

/** The cell reached from a cell with an arrow key, skipping the middle cell; null at the edge. */
export function neighborCell(index: number, key: "ArrowUp" | "ArrowDown" | "ArrowLeft" | "ArrowRight"): number | null {
  const [dr, dc] = key === "ArrowUp" ? [-1, 0] : key === "ArrowDown" ? [1, 0] : key === "ArrowLeft" ? [0, -1] : [0, 1];
  let row = Math.floor(index / 3) + dr, col = (index % 3) + dc;
  while (row >= 0 && row < 3 && col >= 0 && col < 3) {
    if (GRID_SLOTS[row * 3 + col]) return row * 3 + col;
    row += dr; col += dc;
  }
  return null;
}

export class WorkspacesModel {
  settings = $state<WorkspaceSettings | null>(null);
  rows = $state<WorkspaceRow[]>([]);
  actionPending = $state(false);
  actionError = $state("");
  /** False while the plugin is disabled: the panel is not shown. */
  visible = $state(false);
  /** False after the plugin is disabled: queued saves are dropped and results are ignored. */
  private alive = true;
  private generation = 0;

  constructor(private readonly host: HostBridge) {}

  get status(): string {
    return this.settings ? STATUS_LABELS[`${this.settings.status}`] ?? "Workspace status is not available." : "Workspace details are not in this snapshot.";
  }

  get editable(): boolean { return Boolean(this.settings?.canEdit); }
  get loading(): boolean { return this.settings?.status === "loading"; }
  canRun(command: WorkspaceCommand): boolean {
    return !this.loading && !this.actionPending && Boolean(command === "overview" ? this.settings?.canOpenOverview : this.settings?.canRestoreWindows);
  }

  /** Errors first; the message and the action reason are hidden when they repeat a text shown above them. */
  get messages(): { errors: string[]; message: string; reason: string } {
    const errors = [...new Set([this.actionError, this.settings?.error].map(value => `${value ?? ""}`.trim()).filter(Boolean))];
    const shown = new Set(errors);
    const pick = (value: unknown) => {
      const text = `${value ?? ""}`.trim();
      const result = shown.has(text) ? "" : text;
      if (text) shown.add(text);
      return result;
    };
    const message = pick(this.settings?.message);
    const reason = pick(this.settings?.actionReason || (this.loading ? "Wait for startup to finish before using window actions." : ""));
    return { errors, message, reason };
  }

  get exclusionsText(): string {
    const counts = Object.entries(this.settings?.windowExclusions ?? {}).filter(([, count]) => Number.isSafeInteger(count) && count > 0);
    if (counts.length) return counts.map(([reason, count]) => `${reason}: ${count}`).join(" · ");
    return this.settings?.running ? "No excluded windows in the last scan." : "Counts are available while workspaces are running.";
  }

  /** A new state from the host. The view is discarded when the plugin is disabled. */
  applyState(settings: WorkspaceSettings | null | undefined, pluginEnabled: boolean): void {
    if (!pluginEnabled || settings?.enabled === false || settings?.enabled === 0) { this.discard(); return; }
    if (!this.alive) { this.alive = true; this.generation += 1; }
    this.visible = true;
    this.actionError = "";
    this.applySettings(settings);
  }

  discard(): void {
    for (const row of this.rows) row.queued = null;
    this.alive = false;
    this.visible = false;
    this.generation += 1;
    this.settings = null;
    this.rows = [];
    this.actionPending = false;
    this.actionError = "";
  }

  private applySettings(settings: WorkspaceSettings | null | undefined): void {
    this.settings = settings && Array.isArray(settings.workspaces) ? settings : null;
    const previous = new Map(this.rows.map(row => [row.id, row]));
    this.rows = (this.settings?.workspaces ?? []).map(workspace => this.updateRow(previous.get(workspace.id) ?? this.createRow(workspace.id), workspace));
  }

  private createRow(id: string): WorkspaceRow {
    return { id, slot: "", badge: "", label: "", title: "", namePlaceholder: "", defaultColor: "", name: "", color: "", saved: { customName: "", customColor: "" }, versions: { customName: 0, customColor: 0 }, dirty: [], focused: null, pending: false, queued: null, error: "" };
  }

  private updateRow(row: WorkspaceRow, workspace: WorkspaceInfo): WorkspaceRow {
    row.saved = { customName: `${workspace.customName ?? ""}`, customColor: `${workspace.customColor ?? ""}` };
    row.defaultColor = `${workspace.defaultColor ?? ""}`;
    row.slot = `${workspace.slot ?? ""}`.toLowerCase();
    row.badge = `${workspace.badge ?? ""}`;
    row.label = `${workspace.directionLabel || workspace.slot || ""}`;
    row.title = `${workspace.badge ?? ""}${workspace.directionLabel || workspace.slot || ""}`.trim();
    row.namePlaceholder = `${workspace.badge || workspace.directionLabel || ""}`;
    if (!row.dirty.includes("customName") && row.focused !== "customName") row.name = row.saved.customName;
    if (!row.dirty.includes("customColor") && row.focused !== "customColor") row.color = row.saved.customColor;
    return row;
  }

  row(id: string): WorkspaceRow | undefined { return this.rows.find(entry => entry.id === id); }

  /** The swatch color: the typed color, otherwise the default one. */
  swatch(row: WorkspaceRow): string {
    const color = normalizeWorkspaceColor(row.color) || normalizeWorkspaceColor(row.defaultColor);
    return color ? `#${color}` : "transparent";
  }

  input(id: string, field: RowField, value: string): void {
    const row = this.row(id);
    if (!row) return;
    if (field === "customName") row.name = value; else row.color = value;
    row.versions[field] += 1;
    if (!row.dirty.includes(field)) row.dirty.push(field);
    row.error = "";
  }

  /** The change event of a field: the typed value is saved. */
  commit(id: string, field: RowField, value: string): Promise<void> | void {
    this.input(id, field, value);
    return this.save(id);
  }

  save(id: string, reset = false): Promise<void> | void {
    const row = this.row(id);
    if (!row || !this.editable) return;
    const customColor = reset ? "" : normalizeWorkspaceColor(row.color);
    if (customColor === null) { row.error = COLOR_ERROR; return; }
    const request: SaveRequest = { reset, customName: reset ? "" : row.name, customColor, versions: { ...row.versions } };
    if (row.pending) { row.queued = request; return; }
    return this.send(row, request);
  }

  private async send(row: WorkspaceRow, request: SaveRequest): Promise<void> {
    const generation = this.generation;
    row.pending = true;
    try {
      const result = await (request.reset ? this.host.resetSyntheticWorkspaceAppearance(row.id) : this.host.saveSyntheticWorkspaceAppearance(row.id, request.customName, request.customColor));
      if (generation !== this.generation || this.row(row.id) !== row) return;
      if (!result?.ok) throw new Error(result?.error || "Could not save workspace settings.");
      const settings = result.settings as WorkspaceSettings | undefined;
      if (!settings || !Array.isArray(settings.workspaces)) throw new Error("The application did not return updated workspace settings.");
      for (const field of ["customName", "customColor"] as RowField[]) {
        if (row.versions[field] === request.versions[field]) row.dirty = row.dirty.filter(entry => entry !== field);
      }
      row.error = "";
      this.applySettings(settings);
    } catch (error) {
      if (generation !== this.generation) return;
      for (const field of ["customName", "customColor"] as RowField[]) {
        if (row.versions[field] !== request.versions[field]) continue;
        row.dirty = row.dirty.filter(entry => entry !== field);
        if (field === "customName") row.name = row.saved.customName; else row.color = row.saved.customColor;
      }
      row.error = (error as Error).message || "Could not save workspace settings.";
    } finally {
      row.pending = false;
      const queued = row.queued;
      row.queued = null;
      if (queued && generation === this.generation && this.row(row.id) === row && this.editable) await this.send(row, queued);
    }
  }

  async runAction(command: WorkspaceCommand): Promise<void> {
    if (!this.canRun(command)) return;
    const generation = this.generation;
    this.actionPending = true;
    this.actionError = "";
    try {
      const result = await this.host.runSyntheticWorkspaceSettingsAction(command);
      if (generation !== this.generation) return;
      if (result?.settings) this.applySettings(result.settings as WorkspaceSettings);
      if (!result?.ok) throw new Error(result?.error || "The workspace action could not run.");
    } catch (error) {
      if (generation === this.generation) this.actionError = (error as Error).message || "The workspace action could not run.";
    } finally {
      if (generation === this.generation) this.actionPending = false;
    }
  }
}
