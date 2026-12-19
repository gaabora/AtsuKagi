import { intersects, rectFields, type Gesture, type Monitor, type Rect, type Snap } from './geometry';
import { parseTileRoot, type TileRoot } from './tile-layout';

export const slots = ['nw', 'n', 'ne', 'w', 'center', 'e', 'sw', 's', 'se'] as const;
export type Slot = typeof slots[number];
export type WindowMode = 'off' | 'resize' | 'slow';
export const directions = ['north', 'south', 'west', 'east'] as const;
export type Direction = typeof directions[number];
// WASD selects a window, Alt+WASD a workspace, Shift+WASD moves the window in its workspace, and Shift+Alt+WASD sends it to the next workspace.
export const inputModes = ['space', 'move', 'send'] as const;
export type Input = Direction | 'confirm' | 'back' | `${typeof inputModes[number]}-${Direction}`;
export const inputs: readonly string[] = [...directions, 'confirm', 'back', ...inputModes.flatMap(mode => directions.map(direction => mode + '-' + direction))];
export type WindowCard = {
  id: string; title: string; appName: string; color: string; icon: string; frame: Rect; active: boolean; lastActive: boolean; focusRank: number;
  outlineOverride: string; borderColor: string; outlineSaveEligible: boolean; outlineSessionOnly: boolean;
  canPlace: boolean; canResize: boolean; unsupported: boolean; thumbnailAppId: string; thumbnailMode: WindowMode;
  maximized?: boolean; notResponding?: boolean; stagedMove?: boolean; fullscreenMonitorKey?: string; topmost?: boolean; normalFrame?: Rect;
  // The frame of a tiled window before it took its tile.
  floatFrame?: Rect;
};
export type Space = { id: string; slot: Slot; name: string; direction: string; color: string; active: boolean; tiledMonitorKeys: string[]; cards: WindowCard[]; focusedWindow: string; tilePreview?: { root: TileRoot; mode: TileMode };
  appearance?: { name: string; color: string; defaultColor: string; wallpaper: string } };
export type Snapshot = {
  modelRevision: number; commandRevision: number; session: number; open: boolean; switching: boolean; activeSpace: string; activeWindow: string;
  monitor: Monitor | null; spaces: Space[]; snap: Snap; resizeGesture: Gesture; confirmKeys: string[]; backKeys: string[]; ownedCodes: string[]; error: string;
  thumbnailAvailable: boolean; draftCount: number; tileEditingEnabled: boolean;
};
export type Activity = { sequence: number; busy: boolean; switching: boolean };
export type Envelope = { requestId: string; basedOnRevision: number };
type FrameRequest = { monitorKey: string } & Rect;
export type TileUpdate = { workspaceId: string; enabled: boolean; root: TileRoot; mode?: TileMode };
export type TileMove = { runtimeRecordId: string; workspaceId: string; placement?: FrameRequest };
export type Command =
  | { name: 'GetWorkspaceOverviewState'; payload: { requestId: string } }
  | { name: 'SwitchWorkspace'; payload: Envelope & { workspaceId: string } }
  | { name: 'FocusWorkspaceWindow'; payload: Envelope & { runtimeRecordId: string } }
  | { name: 'MoveWorkspaceWindow'; payload: Envelope & { overviewSessionId: number; runtimeRecordId: string; workspaceId: string; placement: FrameRequest } }
  | { name: 'ResizeWorkspaceWindow'; payload: Envelope & { overviewSessionId: number; runtimeRecordId: string; workspaceId: string; resize: FrameRequest & { expected: Rect } } }
  | { name: 'StageWorkspaceLayout'; payload: Envelope & { overviewSessionId: number; monitorKey: string; updates: TileUpdate[]; move?: TileMove } }
  | { name: 'CloseWorkspaceOverview'; payload: Envelope }
  | { name: 'SetWindowOutlineColor'; payload: Envelope & { overviewSessionId: number; runtimeRecordId: string; color: string } }
  // wallpaper: a new picture path, or '' to drop it. pickWallpaper: the host opens a file dialog and saves the chosen picture later.
  | { name: 'SetWorkspaceAppearance'; payload: Envelope & { overviewSessionId: number; workspaceId: string; customName: string; customColor: string; wallpaper?: string; pickWallpaper?: true } }
  | { name: 'SetWorkspaceThumbnailMode'; payload: Envelope & { runtimeRecordId: string; thumbnailMode: WindowMode } };
export type Reply = { requestId: string; modelRevision: number; ok: boolean; state: Snapshot | null; error: string; busy?: boolean };
export type Packet = Record<string, unknown>;

const slotColors = { nw: '#3F97A2', n: '#49A84A', ne: '#8DA63E', w: '#3D70C4', center: '#10151B', e: '#D48A33', sw: '#8556B4', s: '#C84C61', se: '#D25B42' };
const slotNames = { nw: 'Top Left', n: 'Top', ne: 'Top Right', w: 'Left', center: 'Control Center', e: 'Right', sw: 'Bottom Left', s: 'Bottom', se: 'Bottom Right' };
export const packet = (value: unknown): Packet | null => value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Packet : null;
export const whole = (value: unknown): value is number => typeof value === 'number' && Number.isSafeInteger(value);
export const natural = (value: unknown): value is number => whole(value) && value >= 0;
const boolean = (value: unknown) => value === true || value === 1;
const isBoolean = (value: unknown) => value === true || value === false || value === 1 || value === 0;
export const text = (value: unknown, length = 300): string => typeof value === 'string' ? value.slice(0, length) : '';
export const id = (value: unknown): string => typeof value === 'string' && /^[A-Za-z0-9_:-]{1,128}$/.test(value) ? value : '';
export function isColor(value: unknown): value is string { return typeof value === 'string' && /^#[A-Fa-f0-9]{6}$/.test(value); }
function color(value: unknown, fallback: string) { return isColor(value) ? value : fallback; }
function icon(value: unknown) { return typeof value === 'string' && value.length < 524288 && /^data:image\/(png|x-icon|vnd\.microsoft\.icon);base64,[A-Za-z0-9+/=\r\n]+$/.test(value) ? value : ''; }
function isSlot(value: unknown): value is Slot { return slots.some(slot => slot === value); }
export function isMode(value: unknown): value is WindowMode { return value === 'off' || value === 'resize' || value === 'slow'; }
function keys(value: unknown) { return Array.isArray(value) ? value.slice(0, 40).map(item => text(item, 24)).filter(Boolean) : []; }

function rectangle(value: unknown): Rect | null {
  const raw = packet(value);
  if (!raw || !rectFields.every(field => whole(raw[field]) && Math.abs(raw[field] as number) <= 1000000) || Number(raw.width) <= 0 || Number(raw.height) <= 0) return null;
  return { left: Number(raw.left), top: Number(raw.top), width: Number(raw.width), height: Number(raw.height) };
}

function monitor(value: unknown): Monitor | null {
  const raw = packet(value);
  const frame = rectangle(raw);
  if (!raw || !frame || typeof raw.key !== 'string' || !raw.key || raw.key.length > 1024) return null;
  const work = rectangle({ left: raw.workLeft, top: raw.workTop, width: raw.workWidth, height: raw.workHeight }) || frame;
  return { ...frame, key: raw.key, workLeft: work.left, workTop: work.top, workWidth: work.width, workHeight: work.height };
}

function windowCard(value: unknown, fallback: string): WindowCard | null {
  const raw = packet(value);
  const runtimeId = id(raw?.runtimeRecordId);
  const frame = rectangle(raw?.geometry);
  if (!raw || !runtimeId || !frame) return null;
  return { id: runtimeId, title: text(raw.title) || 'Untitled window', appName: text(raw.appName), color: color(raw.color, fallback), icon: icon(raw.icon), frame,
    outlineOverride: color(raw.outlineOverride, ''), borderColor: color(raw.borderColor, ''), outlineSaveEligible: boolean(raw.outlineSaveEligible), outlineSessionOnly: boolean(raw.outlineSessionOnly),
    active: boolean(raw.isActive), lastActive: boolean(raw.isLastActive), focusRank: natural(raw.focusRank) ? raw.focusRank : 0, canPlace: boolean(raw.canPlace), canResize: boolean(raw.canResize),
    maximized: boolean(raw.maximized), notResponding: boolean(raw.notResponding), stagedMove: boolean(raw.stagedMove), fullscreenMonitorKey: text(raw.fullscreenMonitorKey, 1024), topmost: boolean(raw.topmost), normalFrame: rectangle(raw.normalGeometry) ?? undefined, floatFrame: rectangle(raw.floatGeometry) ?? undefined,
    unsupported: boolean(raw.unsupported), thumbnailAppId: id(raw.thumbnailAppId), thumbnailMode: isMode(raw.thumbnailMode) ? raw.thumbnailMode : 'resize' };
}

function focusedWindow(cards: WindowCard[]) {
  let ranked: WindowCard | undefined;
  let legacy: WindowCard | undefined;
  for (const card of cards) {
    if (card.unsupported) continue;
    if (card.active) return card.id;
    if (card.focusRank > 0 && (!ranked || card.focusRank < ranked.focusRank)) ranked = card;
    if (card.lastActive && !legacy) legacy = card;
  }
  return ranked?.id || legacy?.id || '';
}

export type TileMode = 'overlap' | 'strict';
function parseTilePreview(space: Packet, scopedMonitor: Monitor, cards: WindowCard[]): { root: TileRoot; mode: TileMode } | undefined {
  const layouts = Array.isArray(space.tileLayouts) ? space.tileLayouts.slice(0, 32) : [space.tilePreview];
  const raw = layouts.map(packet).find(layout => layout?.monitorKey === scopedMonitor.key);
  if (!raw) return;
  const cardIds = new Set(cards.map(card => card.id));
  const root = parseTileRoot(raw.root, value => cardIds.has(id(value)) ? id(value) : '');
  return root === null ? undefined : { root, mode: raw.mode === 'strict' ? 'strict' : 'overlap' };
}

export function parseSnapshot(value: unknown): Snapshot | null {
  const source = packet(value);
  const raw = packet(source?.state) || source;
  if (!raw || !natural(raw.modelRevision) || !natural(raw.commandRevision) || !natural(raw.overviewSessionId) || !isBoolean(raw.isOpen) || !Array.isArray(raw.workspaces)) return null;
  const scopedMonitor = Object.hasOwn(raw, 'previewMonitor') ? monitor(raw.previewMonitor) : Array.isArray(raw.monitors) ? monitor(raw.monitors[0]) : null;
  const tileEditingEnabled = boolean(raw.tileEditingEnabled);
  const usedSlots = new Set<Slot>();
  const usedIds = new Set<string>();
  const usedCards = new Set<string>();
  const spaces: Space[] = [];
  for (const item of raw.workspaces.slice(0, 16)) {
    const space = packet(item);
    if (!space || !isSlot(space.slot) || space.slot === 'center' || usedSlots.has(space.slot) || !Array.isArray(space.windows)) continue;
    const workspaceId = id(space.id);
    if (!workspaceId || usedIds.has(workspaceId)) continue;
    usedSlots.add(space.slot);
    usedIds.add(workspaceId);
    const fallback = slotColors[space.slot];
    const cards: WindowCard[] = [];
    for (const rawCard of space.windows.slice(0, 4096)) {
      const card = windowCard(rawCard, fallback);
      if (!card || usedCards.has(card.id) || !scopedMonitor || !intersects(card.frame, scopedMonitor)) continue;
      usedCards.add(card.id);
      cards.push(card);
    }
    const name = text(space.label);
    const tiledMonitorKeys = Array.isArray(space.tiledMonitorKeys) ? space.tiledMonitorKeys.filter((item): item is string => typeof item === 'string' && item.length <= 1024).slice(0, 32) : [];
    const tilePreview = tileEditingEnabled && scopedMonitor ? parseTilePreview(space, scopedMonitor, cards) : undefined;
    const appearance = isColor(space.defaultColor) && typeof space.customName === 'string' && typeof space.customColor === 'string'
      ? { name: text(space.customName, 4096), color: color('#' + space.customColor, ''), defaultColor: space.defaultColor, wallpaper: text(space.wallpaper, 1024) } : undefined;
    spaces.push({ id: workspaceId, slot: space.slot, name: name === text(space.badge) ? '' : name, direction: text(space.directionLabel) || slotNames[space.slot],
      color: color(space.color, fallback), active: boolean(space.isActive), tiledMonitorKeys, cards, focusedWindow: focusedWindow(cards), ...(tilePreview ? { tilePreview } : {}), ...(appearance ? { appearance } : {}) });
  }
  const rawSnap = packet(raw.moveSnap);
  const gesture = raw.resizeGesture;
  const input = packet(raw.input);
  return { modelRevision: raw.modelRevision, commandRevision: raw.commandRevision, session: raw.overviewSessionId, open: boolean(raw.isOpen), switching: boolean(raw.switchingEnabled),
    activeSpace: id(raw.activeWorkspaceId), activeWindow: id(raw.activeWindowRuntimeId), monitor: scopedMonitor, spaces, tileEditingEnabled, draftCount: natural(raw.draftCount) ? raw.draftCount : 0,
    snap: { enabled: boolean(rawSnap?.enabled), distance: natural(rawSnap?.distance) ? Math.min(100, rawSnap.distance) : 10,
      neighborEnabled: boolean(rawSnap?.neighborEnabled), neighborDistance: natural(rawSnap?.neighborDistance) ? Math.min(100, rawSnap.neighborDistance) : 20 },
    resizeGesture: gesture === 'right' || gesture === 'alt-right' || gesture === 'ctrl-right' || gesture === 'shift-right' ? gesture : 'off',
    confirmKeys: keys(input?.confirmKeys), backKeys: keys(input?.backKeys), ownedCodes: keys(input?.ownedCodes), error: text(raw.lastError), thumbnailAvailable: raw.thumbnailCaptureAvailable !== false && raw.thumbnailCaptureAvailable !== 0 };
}

export function parseActivity(value: unknown): Activity | null {
  const raw = packet(value);
  return raw && natural(raw.sequence) && isBoolean(raw.busy) && isBoolean(raw.switchingEnabled) ? { sequence: raw.sequence, busy: boolean(raw.busy), switching: boolean(raw.switchingEnabled) } : null;
}

export function parseReply(value: unknown, request: Command): Reply | null {
  if (typeof value === 'string') {
    try { value = JSON.parse(value); } catch { return null; }
  }
  const raw = packet(value);
  if (!raw || raw.requestId !== request.payload.requestId || !natural(raw.modelRevision) || !isBoolean(raw.ok)) return null;
  return { requestId: request.payload.requestId, modelRevision: raw.modelRevision, ok: boolean(raw.ok), state: parseSnapshot(raw.state), error: text(packet(raw.error)?.message),
    busy: packet(raw.error)?.code === 'workspace-busy' };
}
