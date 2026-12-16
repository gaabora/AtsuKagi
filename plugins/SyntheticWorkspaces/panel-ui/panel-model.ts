// Typed panel packets and the pure layout rules of the panel. No DOM here, so tests can run them.

export type PanelEdge = 'bottom' | 'top' | 'left' | 'right';
export type OtherWorkspaces = 'groups' | 'windows' | 'hidden';

export type PanelWindow = {
  runtimeRecordId: string;
  title: string;
  appName: string;
  icon: string;
  color: string;
  isActive: boolean;
  minimized: boolean;
  notResponding: boolean;
};

export type PanelWorkspace = {
  id: string;
  slot: string;
  badge: string;
  label: string;
  color: string;
  isActive: boolean;
  windows: PanelWindow[];
};

export type PanelSettings = {
  edge: PanelEdge;
  size: number;
  showTitles: boolean;
  otherWorkspaces: OtherWorkspaces;
  buttonWidth: number;
};

export type PanelState = {
  revision: number;
  activeWorkspaceId: string;
  activeWindowId: string;
  switchingEnabled: boolean;
  settings: PanelSettings;
  workspaces: PanelWorkspace[];
};

const edges = new Set(['bottom', 'top', 'left', 'right']);
const otherModes = new Set(['groups', 'windows', 'hidden']);
const isRecord = (value: unknown): value is Record<string, unknown> => typeof value === 'object' && value !== null && !Array.isArray(value);
const text = (value: unknown, limit = 512) => typeof value === 'string' ? value.slice(0, limit) : '';
const color = (value: unknown) => typeof value === 'string' && /^#[0-9a-f]{6}$/i.test(value) ? value : '#808080';
const icon = (value: unknown) => typeof value === 'string' && /^data:image\/(png|x-icon|vnd\.microsoft\.icon);base64,[A-Za-z0-9+/=\r\n]+$/i.test(value) ? value : '';
const flag = (value: unknown) => value === true || value === 1;
const number = (value: unknown, minimum: number, maximum: number, fallback: number) => typeof value === 'number' && Number.isFinite(value) ? Math.min(maximum, Math.max(minimum, Math.round(value))) : fallback;

// Accept a host packet only when it has the expected shape. Unknown fields are dropped.
export function parseState(raw: unknown): PanelState | null {
  if (!isRecord(raw) || !Array.isArray(raw.workspaces) || !isRecord(raw.settings)) return null;
  const settings = raw.settings;
  const workspaces: PanelWorkspace[] = [];
  for (const item of raw.workspaces) {
    if (!isRecord(item) || typeof item.id !== 'string' || !Array.isArray(item.windows)) return null;
    const windows: PanelWindow[] = [];
    for (const window of item.windows) {
      if (!isRecord(window) || typeof window.runtimeRecordId !== 'string') return null;
      windows.push({
        runtimeRecordId: window.runtimeRecordId, title: text(window.title), appName: text(window.appName, 128), icon: icon(window.icon), color: color(window.color),
        isActive: flag(window.isActive), minimized: flag(window.minimized), notResponding: flag(window.notResponding)
      });
    }
    workspaces.push({ id: item.id, slot: text(item.slot, 4), badge: text(item.badge, 16), label: text(item.label, 64), color: color(item.color), isActive: flag(item.isActive), windows });
  }
  return {
    revision: number(raw.revision, 0, Number.MAX_SAFE_INTEGER, 0),
    activeWorkspaceId: text(raw.activeWorkspaceId, 128),
    activeWindowId: text(raw.activeWindowId, 128),
    switchingEnabled: flag(raw.switchingEnabled),
    settings: {
      edge: edges.has(settings.edge as string) ? settings.edge as PanelEdge : 'bottom',
      size: number(settings.size, 24, 120, 40),
      showTitles: flag(settings.showTitles),
      otherWorkspaces: otherModes.has(settings.otherWorkspaces as string) ? settings.otherWorkspaces as OtherWorkspaces : 'groups',
      buttonWidth: number(settings.buttonWidth, 80, 400, 200)
    },
    workspaces
  };
}

export type PanelLayout = {
  vertical: boolean;
  active: PanelWorkspace | null;
  windows: PanelWindow[];
  groups: PanelWorkspace[];
  otherWindows: { workspace: PanelWorkspace; window: PanelWindow }[];
  showTitles: boolean;
};

// What the bar shows: the windows of the active workspace, then the other workspaces as groups, as windows, or not at all.
export function panelLayout(state: PanelState): PanelLayout {
  const vertical = state.settings.edge === 'left' || state.settings.edge === 'right';
  const active = state.workspaces.find(workspace => workspace.isActive) ?? null;
  const others = state.workspaces.filter(workspace => !workspace.isActive && workspace.windows.length);
  const mode = state.settings.otherWorkspaces;
  return {
    vertical,
    active,
    windows: active?.windows ?? [],
    groups: mode === 'groups' ? others : [],
    otherWindows: mode === 'windows' ? others.flatMap(workspace => workspace.windows.map(window => ({ workspace, window }))) : [],
    showTitles: state.settings.showTitles && !vertical
  };
}

// The 3 x 3 workspace map: the center is empty.
export const mapCells: Record<string, [number, number]> = { nw: [0, 0], n: [1, 0], ne: [2, 0], w: [0, 1], e: [2, 1], sw: [0, 2], s: [1, 2], se: [2, 2] };

// Where a native menu opens for a button: on the side of the button that faces the screen.
export function menuPoint(edge: PanelEdge, rect: { left: number; top: number; right: number; bottom: number }, scale: number) {
  const x = edge === 'right' ? rect.left : edge === 'left' ? rect.right : rect.left;
  const y = edge === 'bottom' ? rect.top : edge === 'top' ? rect.bottom : rect.top;
  return { x: Math.round(x * scale), y: Math.round(y * scale) };
}
