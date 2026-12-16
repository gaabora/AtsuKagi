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

export type ToolbarIcon = { text: string } | { image: string } | null;

export type ToolbarItem = {
  kind: 'command' | 'group';
  id: string;
  label: string;
  tooltip: string;
  icon: ToolbarIcon;
  display: 'icons' | 'text' | 'both';
  row: '' | 'top' | 'bottom';
};

export type TrayIcon = { id: string; tip: string; icon: string };

export type PanelState = {
  revision: number;
  toolbar: ToolbarItem[];
  tray: TrayIcon[];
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
const displays = new Set(['icons', 'text', 'both']);
const rows = new Set(['', 'top', 'bottom']);

function toolbarIcon(value: unknown): ToolbarIcon {
  if (!isRecord(value)) return null;
  if (typeof value.image === 'string' && /^data:image\/png;base64,[A-Za-z0-9+/=\r\n]+$/i.test(value.image)) return { image: value.image };
  if (typeof value.text === 'string' && value.text.length > 0) return { text: value.text.slice(0, 4) };
  return null;
}

function toolbarItems(value: unknown): ToolbarItem[] {
  if (!Array.isArray(value)) return [];
  const items: ToolbarItem[] = [];
  for (const item of value.slice(0, 64)) {
    if (!isRecord(item) || (item.kind !== 'command' && item.kind !== 'group') || typeof item.id !== 'string') continue;
    items.push({
      kind: item.kind, id: item.id, label: text(item.label, 64), tooltip: text(item.tooltip, 256), icon: toolbarIcon(item.icon),
      display: displays.has(item.display as string) ? item.display as ToolbarItem['display'] : 'icons',
      row: rows.has(item.row as string) ? item.row as ToolbarItem['row'] : ''
    });
  }
  return items;
}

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
    toolbar: toolbarItems(raw.toolbar),
    tray: Array.isArray(raw.tray) ? raw.tray.filter(isRecord).filter(item => typeof item.id === 'string').slice(0, 256)
      .map(item => ({ id: item.id as string, tip: text(item.tip, 128), icon: typeof item.icon === 'string' && /^data:image\/png;base64,[A-Za-z0-9+/=\r\n]+$/i.test(item.icon) ? item.icon : '' })) : [],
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
  toolbarRows: ToolbarItem[][];
};

// A horizontal panel of 56 px or more has two toolbar rows, as KoMandir does: an item without a row goes to the bottom row when there are more than 4 items and it is in the second half.
export function toolbarRows(items: ToolbarItem[], vertical: boolean, size: number): ToolbarItem[][] {
  if (vertical || size < 56) return items.length ? [items] : [];
  const row = (item: ToolbarItem, index: number) => item.row || (items.length > 4 && index >= Math.ceil(items.length / 2) ? 'bottom' : 'top');
  const top = items.filter((item, index) => row(item, index) === 'top');
  const bottom = items.filter((item, index) => row(item, index) === 'bottom');
  return [top, bottom].filter(list => list.length);
}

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
    showTitles: state.settings.showTitles && !vertical,
    toolbarRows: toolbarRows(state.toolbar, vertical, state.settings.size)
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
