import { equalRect, intersects, isReachable, type Monitor, type Rect } from './geometry';
import { id, isColor, isMode, natural, packet, type Command, type Slot, type TileUpdate, type WindowMode } from './protocol';
import { hasTile, parseTileRoot, tileArea, tileFrames, type TileRoot } from './tile-layout';

type Options = { screen: 'left' | 'right'; shell: boolean; snap: boolean; delay: number; reject: boolean; busy: number; tiles?: true; pendingProfile?: true };
type Card = {
  runtimeRecordId: string; workspaceId: string; title: string; appName: string; color: string; icon: string; geometry: Rect; isActive: boolean;
  isLastActive: boolean; focusRank: number; canPlace: boolean; canResize: boolean; thumbnailMode: WindowMode; thumbnailAppId: string;
  outlineOverride: string; borderColor: string; outlineSaveEligible: boolean; outlineSessionOnly: boolean;
  unsupported?: true;
};
type Space = { id: string; slot: Slot; label: string; directionLabel: string; color: string; windows: Card[]; isActive: boolean; tiledMonitorKeys: string[];
  customName: string; customColor: string; defaultColor: string; wallpaper?: string;
  tilePreview?: { monitorKey: string; root: TileRoot; mode?: 'overlap' | 'strict' } };
type StagedFrame = { runtimeRecordId: string; workspaceId: string; frame: Rect; tile?: boolean };
type Delivery = {
  receiveActivity(data: unknown): boolean;
  receiveDiagnostics(data: unknown): boolean;
  receiveThumbnail(data: unknown): boolean;
  receiveState(data: unknown, warm?: unknown): boolean;
  prepareOpen(data: unknown, warm: unknown, milliseconds: number): boolean;
  playZoomIn(milliseconds: number): boolean;
  prepareExitMotion(workspaceId: string, milliseconds: number, warm: unknown): string;
  resetZoom(): boolean;
  input(action: string, key: string): boolean;
};

const monitors: Monitor[] = [
  { key: 'preview-left', left: 0, top: 0, width: 1440, height: 900, workLeft: 0, workTop: 0, workWidth: 1440, workHeight: 860 },
  { key: 'preview-right', left: 1440, top: 40, width: 1280, height: 800, workLeft: 1440, workTop: 40, workWidth: 1280, workHeight: 760 }
];
const descriptors = [
  ['nw', 'Notes', '#3F97A2'], ['n', 'Work', '#49A84A'], ['ne', 'Research', '#8DA63E'], ['w', 'Reading', '#3D70C4'],
  ['e', 'Projects', '#D48A33'], ['sw', 'Desk', '#8556B4'], ['s', 'Media', '#C84C61'], ['se', 'Archive', '#D25B42']
] as const;
const rect = (left: number, top: number, width: number, height: number): Rect => ({ left, top, width, height });
// The host accepts a frame that hangs partly outside the work area while it stays reachable.
const inBounds = (frame: Rect, monitor: Monitor) => frame.width > 0 && frame.height > 0 && isReachable(frame, monitor);

export function fixtureOptions(url: URL): Options {
  const query = url.searchParams;
  const milliseconds = (key: string) => Math.min(5000, Math.max(0, Math.round(Number(query.get(key)) || 0)));
  return { screen: query.get('screen') === 'right' ? 'right' : 'left', shell: query.get('focus') === 'shell', snap: query.get('snap') === 'on',
    delay: milliseconds('delay'), reject: query.get('result') === 'reject', busy: milliseconds('busy'), ...(query.get('tiles') === 'on' ? { tiles: true } : {}),
    ...(query.get('outline') === 'profile' ? { pendingProfile: true } : {}) };
}

export function makeFixture(options: Options, buildIcon = (_color: string, _letter: string) => '') {
  const previewMonitor = monitors[options.screen === 'right' ? 1 : 0];
  const workspaces: Space[] = descriptors.map(([slot, label, color]) => ({ id: 'preview-' + slot, slot, label, directionLabel: label, color, customName: label, customColor: '', defaultColor: color,
    windows: [], isActive: slot === 'n', tiledMonitorKeys: [] }));
  const confirmed = {
    isOpen: true, modelRevision: 1, commandRevision: 1, overviewSessionId: 1, switchingEnabled: true, previewMonitor, monitors, workspaces, resizeGesture: 'right', draftCount: 0, tileEditingEnabled: !!options.tiles,
    activeWorkspaceId: 'preview-n', activeWindowRuntimeId: options.shell ? '' : 'sample-editor', thumbnailCaptureAvailable: true,
    moveSnap: { enabled: options.snap, neighborEnabled: options.snap, distance: 18, neighborDistance: 24 },
    input: { confirmKeys: ['Enter', 'E'], backKeys: ['Escape', 'Q'], ownedCodes: ['KeyW', 'KeyA', 'KeyS', 'KeyD', 'Enter', 'Escape', 'KeyE', 'KeyQ'] }, lastError: ''
  };
  const add = (slot: Slot, name: string, title: string, frame: Rect, color: string, focusRank = 0, icon = true) => {
    const workspace = workspaces.find(item => item.slot === slot)!;
    const windowId = 'sample-' + name;
    workspace.windows.push({ runtimeRecordId: windowId, workspaceId: workspace.id, title, appName: name, color, geometry: frame, icon: icon ? buildIcon(color, name[0].toUpperCase()) : '',
      outlineOverride: options.pendingProfile && name === 'terminal' ? '#D585F2' : '', borderColor: name === 'editor' ? '#85BBF2' : '', outlineSaveEligible: name !== 'tool',
      outlineSessionOnly: !!options.pendingProfile && (name === 'terminal' || name === 'reader'),
      isActive: confirmed.activeWindowRuntimeId === windowId, isLastActive: focusRank === 1 && workspace.id !== confirmed.activeWorkspaceId, focusRank,
      canPlace: true, canResize: true, thumbnailMode: 'resize', thumbnailAppId: 'app-' + name });
  };
  add('n', 'editor', 'Editor - bright preview', rect(84, 105, 778, 475), '#2D83EF', 2);
  add('n', 'terminal', 'Terminal', rect(830, 230, 510, 387), '#9676F4', 3);
  add('n', 'browser', 'Browser on right screen', rect(1570, 130, 800, 475), '#EB913D', 1);
  add('nw', 'notes', 'Notes - previous focus', rect(160, 130, 680, 436), '#C28E2F', 2);
  add('nw', 'calendar', 'Calendar on right screen', rect(1640, 155, 710, 510), '#A863EC', 1);
  add('ne', 'tool', 'Small card', rect(190, 245, 180, 130), '#16B1AB', 1, false);
  add('w', 'reader', 'Reader', rect(228, 90, 730, 540), '#DC625F', 1);
  add('e', 'project', options.tiles ? 'Project' : 'Project - snap neighbor', options.tiles ? rect(previewMonitor.workLeft + 100, previewMonitor.workTop + 100, 540, 401) : rect(700, 268, 540, 401), '#834FCE', 1);
  add('s', 'media', 'Media - no history yet', rect(146, 210, 880, 480), '#9D57CE');
  add('se', 'archive', 'Archive on right screen', rect(1790, 160, 720, 435), '#B46A31', 1);

  if (options.pendingProfile) {
    add('sw', 'offline', 'Unavailable window', rect(180, 110, 640, 430), '#788391', 0, false);
    const offline = workspaces.find(space => space.slot === 'sw')!.windows[0];
    offline.unsupported = true;
    offline.canPlace = offline.canResize = offline.outlineSaveEligible = false;
    offline.thumbnailAppId = '';
  }
  if (options.tiles) add('e', 'project-log', 'Project log', rect(previewMonitor.workLeft + 480, previewMonitor.workTop + 190, 450, 320), '#257DAD');
  const history: Command[] = [];
  const drafts = new Map<string, StagedFrame>();
  const layouts = new Map<string, TileUpdate>();
  const freeformFrames = new Map(workspaces.flatMap(space => space.windows.map(card => [card.runtimeRecordId, card.geometry] as const)));
  let commits = 0;
  type State = typeof confirmed;
  const owner = (state: State, runtimeRecordId: string) => state.workspaces.find(space => space.windows.some(card => card.runtimeRecordId === runtimeRecordId));
  const find = (state: State, runtimeRecordId: string) => owner(state, runtimeRecordId)?.windows.find(card => card.runtimeRecordId === runtimeRecordId);
  const revise = () => { confirmed.modelRevision += 1; confirmed.commandRevision += 1; };
  if (options.tiles) {
    const root: TileRoot = { axis: 'x', share: 500, first: { windowId: 'sample-project-log' }, second: { windowId: 'sample-project' } };
    setLayout(confirmed, { workspaceId: 'preview-e', enabled: true, root });
    for (const [runtimeRecordId, frame] of tileFrames(root, tileArea(previewMonitor))) setFrame(confirmed, { runtimeRecordId, workspaceId: 'preview-e', frame, tile: true });
  }
  const appliedFrames = new Map(workspaces.flatMap(space => space.windows.map(card => [card.runtimeRecordId, card.geometry] as const)));

  function setLayout(state: State, update: TileUpdate) {
    const space = state.workspaces.find(item => item.id === update.workspaceId)!;
    space.tiledMonitorKeys = update.enabled ? [previewMonitor.key] : [];
    space.tilePreview = update.enabled ? { monitorKey: previewMonitor.key, root: update.root, mode: update.mode ?? space.tilePreview?.mode ?? 'overlap' } : undefined;
  }

  function setFrame(state: State, edit: StagedFrame) {
    const source = owner(state, edit.runtimeRecordId)!;
    const card = find(state, edit.runtimeRecordId)!;
    const target = state.workspaces.find(space => space.id === edit.workspaceId)!;
    if (source !== target) {
      source.windows = source.windows.filter(item => item !== card);
      target.windows.push(card);
      card.workspaceId = target.id;
      card.isActive = false;
      card.isLastActive = false;
      card.focusRank = 0;
      if (state.activeWindowRuntimeId === card.runtimeRecordId) state.activeWindowRuntimeId = '';
    }
    card.geometry = { ...edit.frame };
  }

  function projected() {
    const state = structuredClone(confirmed);
    for (const edit of drafts.values()) setFrame(state, edit);
    for (const update of layouts.values()) setLayout(state, update);
    state.draftCount = drafts.size + layouts.size;
    return state;
  }

  function stageFrame(edit: StagedFrame) {
    const original = find(confirmed, edit.runtimeRecordId)!;
    if (original.workspaceId === edit.workspaceId && equalRect(original.geometry, edit.frame)) drafts.delete(edit.runtimeRecordId);
    else drafts.set(edit.runtimeRecordId, edit);
  }

  function apply(workspaceId: string, runtimeRecordId: string) {
    if (drafts.size || layouts.size) {
      for (const edit of drafts.values()) {
        setFrame(confirmed, edit);
        if (!edit.tile) freeformFrames.set(edit.runtimeRecordId, edit.frame);
      }
      for (const update of layouts.values()) setLayout(confirmed, update);
      drafts.clear();
      layouts.clear();
      commits += 1;
    }
    const target = confirmed.workspaces.find(space => space.id === workspaceId)!;
    const card = find(confirmed, runtimeRecordId || confirmed.activeWindowRuntimeId);
    const active = card?.workspaceId === workspaceId ? card : undefined;
    confirmed.activeWorkspaceId = workspaceId;
    confirmed.activeWindowRuntimeId = active?.runtimeRecordId || '';
    for (const space of confirmed.workspaces) {
      space.isActive = space === target;
      for (const item of space.windows) {
        item.isActive = item === active;
        if (active && space === target && runtimeRecordId) item.focusRank = item === active ? 1 : item.focusRank ? item.focusRank + 1 : 0;
        item.isLastActive = space !== target && item.focusRank === 1;
      }
    }
    for (const item of target.windows) appliedFrames.set(item.runtimeRecordId, item.geometry);
    confirmed.isOpen = false;
    confirmed.lastError = 'Preview closed. Press F2 to reopen this test.';
  }

  function stageLayout(payload: Extract<Command, { name: 'StageWorkspaceLayout' }>['payload'], state: State) {
    if (!options.tiles || payload.overviewSessionId !== confirmed.overviewSessionId || payload.monitorKey !== previewMonitor.key ||
      !Array.isArray(payload.updates) || !payload.updates.length || payload.updates.length > 2) return 'The layout request does not match this view.';
    const moved = payload.move;
    const source = moved && owner(state, moved.runtimeRecordId);
    const moving = moved && find(state, moved.runtimeRecordId);
    const destination = moved && state.workspaces.find(space => space.id === moved.workspaceId);
    if (moved && (!source || !moving?.canPlace || !destination || !intersects(moving.geometry, previewMonitor))) return 'The moved card is no longer available.';
    const updates = new Map<string, TileUpdate>();
    const edits = new Map<string, StagedFrame>();
    const area = tileArea(previewMonitor);
    const fits = (card: Card, frame: Rect) => {
      const before = freeformFrames.get(card.runtimeRecordId) ?? card.geometry;
      return card.canPlace && card.canResize && intersects(card.geometry, previewMonitor) && inBounds(frame, previewMonitor) &&
        frame.width >= Math.min(160, before.width) && frame.height >= Math.min(64, before.height);
    };
    for (const update of payload.updates) {
      const space = state.workspaces.find(item => item.id === update?.workspaceId);
      const root = parseTileRoot(update?.root, id);
      if (!space || updates.has(space.id) || typeof update.enabled !== 'boolean' || root === null || (!update.enabled && root) ||
        (update.mode !== undefined && update.mode !== 'overlap' && update.mode !== 'strict')) return 'The layout tree is invalid.';
      for (const [runtimeRecordId, frame] of tileFrames(root, area)) {
        const card = find(state, runtimeRecordId);
        const intended = runtimeRecordId === moved?.runtimeRecordId ? destination : owner(state, runtimeRecordId);
        if (edits.has(runtimeRecordId) || !card || intended !== space || !fits(card, frame)) return 'A card does not fit the requested tile.';
        edits.set(runtimeRecordId, { runtimeRecordId, workspaceId: space.id, frame, tile: true });
      }
      if (!update.enabled && space.tilePreview) {
        for (const [runtimeRecordId] of tileFrames(space.tilePreview.root, area)) {
          const frame = freeformFrames.get(runtimeRecordId);
          if (frame && runtimeRecordId !== moved?.runtimeRecordId) edits.set(runtimeRecordId, { runtimeRecordId, workspaceId: space.id, frame });
        }
      }
      updates.set(space.id, { workspaceId: space.id, root, enabled: update.enabled, mode: update.mode ?? space.tilePreview?.mode ?? 'overlap' });
    }
    if (moved && moving && source && destination) {
      const from = updates.get(source.id)?.root ?? source.tilePreview?.root ?? '';
      if (source !== destination && hasTile(from, moved.runtimeRecordId)) return 'Remove the card from its old tile first.';
      if (moved.placement) {
        const destRoot = updates.get(destination.id)?.root ?? destination.tilePreview?.root ?? '';
        if ((updates.get(destination.id)?.mode ?? destination.tilePreview?.mode) === 'strict' && (updates.get(destination.id)?.enabled ?? !!destination.tilePreview))
          return 'This workspace uses strict tiles. Drop the window on a tile.';
        const frame = moved.placement;
        if (frame.monitorKey !== previewMonitor.key || hasTile(destRoot, moved.runtimeRecordId) || !fits(moving, frame) ||
          ![frame.left, frame.top, frame.width, frame.height].every(Number.isInteger)) return 'The floating card does not fit this monitor.';
        edits.set(moved.runtimeRecordId, { runtimeRecordId: moved.runtimeRecordId, workspaceId: destination.id, frame: rect(frame.left, frame.top, frame.width, frame.height) });
      } else if (edits.get(moved.runtimeRecordId)?.workspaceId !== destination.id) return 'The moved card has no target tile.';
    }
    for (const edit of edits.values()) stageFrame(edit);
    for (const update of updates.values()) {
      const before = confirmed.workspaces.find(space => space.id === update.workspaceId)?.tilePreview;
      if (!!before === update.enabled && JSON.stringify(before?.root ?? '') === JSON.stringify(update.root) && (!before || before.mode === update.mode)) layouts.delete(update.workspaceId);
      else layouts.set(update.workspaceId, update);
    }
    return '';
  }

  function model(command: Command) {
    const requestId = command.payload.requestId;
    const reply = (ok: boolean, message = '') => ({ ok, requestId, modelRevision: confirmed.modelRevision, state: projected(), error: message ? { message } : undefined });
    history.push(command);
    if (command.name === 'GetWorkspaceOverviewState') return reply(true);
    if (!confirmed.isOpen || command.payload.basedOnRevision !== confirmed.commandRevision) return reply(false, 'The fixture request is stale.');
    const state = projected();
    const payload = command.payload;
    const runtimeRecordId = 'runtimeRecordId' in payload ? payload.runtimeRecordId : '';
    const source = owner(state, runtimeRecordId);
    const card = find(state, runtimeRecordId);
    const target = 'workspaceId' in payload ? state.workspaces.find(space => space.id === payload.workspaceId) : source;
    if (command.name === 'StageWorkspaceLayout') {
      const problem = stageLayout(command.payload, state);
      if (problem) return reply(false, problem);
    } else if (command.name === 'MoveWorkspaceWindow' || command.name === 'ResizeWorkspaceWindow') {
      const frame = command.name === 'MoveWorkspaceWindow' ? command.payload.placement : command.payload.resize;
      if (command.payload.overviewSessionId !== confirmed.overviewSessionId) return reply(false, 'The fixture overview session changed.');
      if (!source || !target || !card || !intersects(card.geometry, previewMonitor) || frame.monitorKey !== previewMonitor.key || !inBounds(frame, previewMonitor)) {
        return reply(false, 'The fixture frame is outside this monitor.');
      }
      if (hasTile(source.tilePreview?.root ?? '', runtimeRecordId) || (source !== target && target.tilePreview)) return reply(false, 'Use a layout edit to place this card.');
      if (command.name === 'MoveWorkspaceWindow') {
        if (card.geometry.width !== frame.width || card.geometry.height !== frame.height) return reply(false, 'A move must keep the displayed size.');
      } else if (source !== target || !equalRect(command.payload.resize.expected, card.geometry)) return reply(false, 'The fixture resize source changed.');
      stageFrame({ runtimeRecordId, workspaceId: target.id, frame: rect(frame.left, frame.top, frame.width, frame.height) });
    } else if (command.name === 'SetWindowOutlineColor') {
      const { color, overviewSessionId } = command.payload;
      const original = find(confirmed, runtimeRecordId);
      if (!original || !card || card.unsupported || !intersects(card.geometry, previewMonitor) || overviewSessionId !== confirmed.overviewSessionId ||
        (color !== '' && !isColor(color))) return reply(false, 'The fixture window or color is not available.');
      if (original.outlineOverride === color.toUpperCase() && (original.outlineSaveEligible ? !original.outlineSessionOnly : !color || original.outlineSessionOnly)) return reply(true);
      original.outlineOverride = color.toUpperCase();
      original.outlineSessionOnly = !original.outlineSaveEligible;
      confirmed.modelRevision++;
      return reply(true);
    } else if (command.name === 'SetWorkspaceThumbnailMode') {
      const original = find(confirmed, runtimeRecordId);
      if (!original || !isMode(command.payload.thumbnailMode)) return reply(false, 'The mock thumbnail option is invalid.');
      original.thumbnailMode = command.payload.thumbnailMode;
    } else if (command.name === 'SetWorkspaceAppearance') {
      const { workspaceId, customName, customColor, overviewSessionId } = command.payload;
      const space = confirmed.workspaces.find(item => item.id === workspaceId);
      if (!space || overviewSessionId !== confirmed.overviewSessionId || typeof customName !== 'string' || (customColor !== '' && !isColor('#' + customColor)))
        return reply(false, 'The fixture workspace or color is not available.');
      space.customName = customName;
      space.customColor = customColor.toUpperCase();
      space.label = customName || space.directionLabel;
      space.color = customColor ? '#' + space.customColor : space.defaultColor;
      // The real host opens a file dialog. The fixture picks a sample path at once.
      if (command.payload.pickWallpaper) space.wallpaper = 'C:\\Pictures\\' + space.slot + '.jpg';
      else if (typeof command.payload.wallpaper === 'string') space.wallpaper = command.payload.wallpaper;
      confirmed.modelRevision++;
      return reply(true);
    } else {
      const destination = command.name === 'CloseWorkspaceOverview' ? confirmed.activeWorkspaceId : target?.id;
      if (!destination || (command.name === 'FocusWorkspaceWindow' && !card)) return reply(false, 'The fixture window or workspace is missing.');
      if (options.reject && state.draftCount) return reply(false, 'Fixture refused to apply the draft. The real app was not called.');
      apply(destination, command.name === 'FocusWorkspaceWindow' ? runtimeRecordId : '');
    }
    revise();
    return reply(true);
  }

  function reopen() {
    if (!confirmed.isOpen) {
      confirmed.isOpen = true;
      confirmed.overviewSessionId += 1;
      confirmed.lastError = '';
      revise();
    }
    return projected();
  }

  return { get state() { return projected(); }, model, history, reopen, confirmed: () => structuredClone(confirmed),
    applied: () => ({ commits, frames: Object.fromEntries([...appliedFrames].map(([runtimeId, frame]) => [runtimeId, { ...frame }])) }) };
}

function install() {
  const url = new URL(location.href);
  const options = fixtureOptions(url);
  const showZoom = url.searchParams.get('zoom') === 'on';
  const draw = (width: number, height: number) => {
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    return { canvas, brush: canvas.getContext('2d')! };
  };
  const fixture = makeFixture(options, (color, letter) => {
    const { canvas, brush } = draw(48, 48);
    brush.fillStyle = '#10151B';
    brush.beginPath(); brush.roundRect(0, 0, 48, 48, 9); brush.fill();
    brush.fillStyle = color;
    brush.font = 'bold 28px Segoe UI';
    brush.textAlign = 'center';
    brush.textBaseline = 'middle';
    brush.fillText(letter, 24, 25);
    return canvas.toDataURL('image/png');
  });
  const names: Command['name'][] = ['GetWorkspaceOverviewState', 'SwitchWorkspace', 'FocusWorkspaceWindow', 'MoveWorkspaceWindow', 'ResizeWorkspaceWindow', 'CloseWorkspaceOverview', 'SetWorkspaceThumbnailMode', 'SetWindowOutlineColor', 'SetWorkspaceAppearance'];
  if (options.tiles) names.push('StageWorkspaceLayout');
  const bridge = () => (window as unknown as { WorkspaceOverview?: Delivery }).WorkspaceOverview;
  let sequence = 0;
  let busy = options.busy > 0;
  const activity = () => bridge()?.receiveActivity({ sequence: ++sequence, busy, switchingEnabled: fixture.state.switchingEnabled, phase: busy ? 'preview' : 'idle' });
  const frameKeys = new Map<string, number>();
  const openView = (state: unknown, warm: unknown[] = []) => {
    const receiver = bridge();
    if (showZoom && receiver?.prepareOpen(state, warm, 150)) receiver.playZoomIn(150);
    else receiver?.receiveState(state, warm);
  };
  const sendImage = (record: Card) => {
    const { canvas, brush } = draw(240, 150);
    const app = record.appName;
    const dark = ['editor', 'terminal', 'project', 'archive'].includes(app);
    brush.fillStyle = dark ? '#151B25' : '#F3F4F7';
    brush.fillRect(0, 0, 240, 150);
    brush.fillStyle = record.color;
    brush.fillRect(0, 0, 240, 3);
    brush.fillStyle = dark ? '#263040' : '#E5E9F0';
    brush.fillRect(0, 3, 240, 24);
    if (app === 'project') {
      for (let column = 0; column < 3; column += 1) {
        const left = 10 + column * 76;
        brush.fillStyle = '#222B3A';
        brush.fillRect(left, 36, 68, 104);
        brush.fillStyle = record.color;
        brush.fillRect(left + 8, 43, 26, 3);
        for (let idx = 0; idx < 3 - column; idx += 1) {
          brush.fillStyle = '#39465B';
          brush.fillRect(left + 7, 54 + idx * 25, 54, 18);
        }
      }
    } else {
      const sidebar = app === 'editor' || app === 'archive' || app === 'browser';
      if (sidebar) {
        brush.fillStyle = dark ? '#202A38' : '#E5E9F0';
        brush.fillRect(0, 27, 55, 123);
      }
      for (let idx = 0; idx < 7; idx += 1) {
        brush.fillStyle = idx % 3 === 0 ? record.color : dark ? '#677B9A' : '#9AA8BC';
        brush.fillRect((sidebar ? 68 : 16) + idx % 3 * 8, 39 + idx * 13, 46 + idx % 4 * 23, 3);
      }
    }
    const generation = (frameKeys.get(record.runtimeRecordId) || 0) + 1;
    frameKeys.set(record.runtimeRecordId, generation);
    const dataUri = record.thumbnailMode === 'off' ? '' : canvas.toDataURL('image/jpeg', 0.6);
    bridge()?.receiveThumbnail({ sessionId: fixture.state.overviewSessionId, runtimeRecordId: record.runtimeRecordId, generation, dataUri });
  };

  const hostObjects = Object.fromEntries(names.map(name => [name, async (json: string) => {
    let raw: ReturnType<typeof packet>;
    try { raw = packet(JSON.parse(json)); } catch { raw = null; }
    if (!raw || !id(raw.requestId) || (name !== 'GetWorkspaceOverviewState' && !natural(raw.basedOnRevision))) throw new Error('Invalid fixture request');
    const request = { name, payload: raw } as Command;
    if (name === 'GetWorkspaceOverviewState') return fixture.model(request);
    const exiting = name === 'CloseWorkspaceOverview' || name === 'SwitchWorkspace' || name === 'FocusWorkspaceWindow';
    const applying = fixture.state.draftCount > 0 && exiting;
    if (showZoom && exiting) {
      const state = fixture.state;
      const workspaceId = name === 'SwitchWorkspace' ? id(raw.workspaceId) : name === 'FocusWorkspaceWindow'
        ? state.workspaces.find(space => space.windows.some(card => card.runtimeRecordId === raw.runtimeRecordId))?.id || state.activeWorkspaceId
        : state.activeWorkspaceId;
      bridge()?.prepareExitMotion(workspaceId, 150, [...frameKeys].map(([runtimeRecordId, generation]) => ({ runtimeRecordId, generation })));
      if (!matchMedia('(prefers-reduced-motion: reduce)').matches) await new Promise(resolve => setTimeout(resolve, 150));
    }
    if (applying) {
      busy = true;
      activity();
      if (options.delay) await new Promise(resolve => setTimeout(resolve, options.delay));
    }
    const reply = fixture.model(request);
    if (showZoom && exiting) bridge()?.resetZoom();
    if (applying) { busy = false; activity(); }
    if (name === 'SetWorkspaceThumbnailMode') {
      const card = fixture.state.workspaces.flatMap(space => space.windows).find(item => item.runtimeRecordId === raw.runtimeRecordId);
      if (card && reply.ok) setTimeout(() => sendImage(card), 20);
    }
    return reply;
  }]));
  const browser = window as unknown as { chrome?: object };
  const chrome = browser.chrome || {};
  if ('webview' in chrome) throw new Error('The preview refuses a real WebView bridge');
  if (!browser.chrome) Object.defineProperty(window, 'chrome', { value: chrome });
  Object.defineProperty(chrome, 'webview', { value: { hostObjects } });
  const reopen = () => {
    if (fixture.state.isOpen) return;
    const state = fixture.reopen();
    const visible = state.workspaces.flatMap(space => space.windows).filter(card =>
      card.thumbnailMode !== 'off' && intersects(card.geometry, state.previewMonitor) && card.runtimeRecordId !== 'sample-tool');
    const warm = visible.flatMap(card => {
      const generation = frameKeys.get(card.runtimeRecordId);
      return generation ? [{ runtimeRecordId: card.runtimeRecordId, generation }] : [];
    });
    const receiver = bridge();
    openView(state, warm);
    activity();
    for (const card of visible) {
      const runtimeRecordId = card.runtimeRecordId;
      const generation = frameKeys.get(runtimeRecordId);
      if (!generation || !receiver?.receiveThumbnail({ runtimeRecordId, generation, sessionId: state.overviewSessionId, reuse: true })) sendImage(card);
    }
  };
  Object.defineProperty(window, 'WorkspaceOverviewFixture', { value: {
    snapshot: () => fixture.state, commands: () => structuredClone(fixture.history), confirmed: fixture.confirmed, applied: fixture.applied, reopen
  } });
  document.addEventListener('DOMContentLoaded', () => {
    openView(fixture.state);
    activity();
    const now = Math.round(performance.now());
    bridge()?.receiveDiagnostics({ sequence: 1, nowMs: now, entries: [{ sequence: 1, timeMs: now, elapsedMs: 0, stage: 'fixture.ready',
      details: { monitor: options.screen, focus: options.shell ? 'history' : 'live', snap: options.snap, tiles: !!options.tiles, delay: options.delay, reject: options.reject } }] });
    for (const card of fixture.state.workspaces.flatMap(space => space.windows)) {
      if (intersects(card.geometry, fixture.state.previewMonitor) && card.runtimeRecordId !== 'sample-tool') sendImage(card);
    }
    if (busy) setTimeout(() => { busy = false; activity(); }, options.busy);
    const bindings: Record<string, string> = { KeyW: 'north', KeyA: 'west', KeyS: 'south', KeyD: 'east', Enter: 'confirm', Escape: 'back', KeyE: 'confirm', KeyQ: 'back' };
    document.addEventListener('keydown', event => {
      if (event.repeat) return;
      if (event.code === 'F2' && !fixture.state.isOpen) { event.preventDefault(); reopen(); }
      else if (bindings[event.code] && !(event.target instanceof HTMLInputElement && event.target.type === 'color')) { event.preventDefault(); bridge()?.input(bindings[event.code], event.key); }
    });
  }, { once: true });
}

if (typeof window !== 'undefined') install();
