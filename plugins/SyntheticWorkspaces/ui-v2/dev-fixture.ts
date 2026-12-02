import { equalRect, intersects, type Monitor, type Rect } from './geometry';
import { id, isMode, natural, packet, type Command, type Slot, type WindowMode } from './protocol';

type Options = { screen: 'left' | 'right'; shell: boolean; snap: boolean; delay: number; reject: boolean; busy: number };
type Card = {
  runtimeRecordId: string; workspaceId: string; title: string; appName: string; color: string; icon: string; geometry: Rect; isActive: boolean;
  isLastActive: boolean; focusRank: number; canPlace: boolean; canResize: boolean; thumbnailMode: WindowMode; thumbnailAppId: string;
};
type Space = { id: string; slot: Slot; label: string; directionLabel: string; color: string; windows: Card[]; isActive: boolean; tiledMonitorKeys: string[] };
type StagedFrame = { runtimeRecordId: string; workspaceId: string; frame: Rect };
type Delivery = {
  receiveActivity(data: unknown): boolean;
  receiveDiagnostics(data: unknown): boolean;
  receiveThumbnail(data: unknown): boolean;
  receiveState(data: unknown): boolean;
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
const inBounds = (frame: Rect, monitor: Monitor) => frame.width > 0 && frame.height > 0 && frame.left >= monitor.workLeft && frame.top >= monitor.workTop &&
  frame.left + frame.width <= monitor.workLeft + monitor.workWidth && frame.top + frame.height <= monitor.workTop + monitor.workHeight;

export function fixtureOptions(url: URL): Options {
  const query = url.searchParams;
  const milliseconds = (key: string) => Math.min(5000, Math.max(0, Math.round(Number(query.get(key)) || 0)));
  return { screen: query.get('screen') === 'right' ? 'right' : 'left', shell: query.get('focus') === 'shell', snap: query.get('snap') === 'on',
    delay: milliseconds('delay'), reject: query.get('result') === 'reject', busy: milliseconds('busy') };
}

export function makeFixture(options: Options, buildIcon = (_color: string, _letter: string) => '') {
  const previewMonitor = monitors[options.screen === 'right' ? 1 : 0];
  const workspaces: Space[] = descriptors.map(([slot, label, color]) => ({ id: 'preview-' + slot, slot, label, directionLabel: label, color, windows: [], isActive: slot === 'n', tiledMonitorKeys: [] }));
  const confirmed = {
    isOpen: true, modelRevision: 1, commandRevision: 1, overviewSessionId: 1, switchingEnabled: true, previewMonitor, monitors, workspaces, resizeGesture: 'right', draftCount: 0,
    activeWorkspaceId: 'preview-n', activeWindowRuntimeId: options.shell ? '' : 'sample-editor', thumbnailCaptureAvailable: true,
    moveSnap: { enabled: options.snap, neighborEnabled: options.snap, distance: 18, neighborDistance: 24 },
    input: { confirmKeys: ['Enter', 'E'], backKeys: ['Escape', 'Q'], ownedCodes: ['KeyW', 'KeyA', 'KeyS', 'KeyD', 'Enter', 'Escape', 'KeyE', 'KeyQ'] }, lastError: ''
  };
  const add = (slot: Slot, name: string, title: string, frame: Rect, color: string, focusRank = 0, icon = true) => {
    const workspace = workspaces.find(item => item.slot === slot)!;
    const windowId = 'sample-' + name;
    workspace.windows.push({ runtimeRecordId: windowId, workspaceId: workspace.id, title, appName: name, color, geometry: frame, icon: icon ? buildIcon(color, name[0].toUpperCase()) : '',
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
  add('e', 'project', 'Project - snap neighbor', rect(700, 268, 540, 401), '#834FCE', 1);
  add('s', 'media', 'Media - no history yet', rect(146, 210, 880, 480), '#9D57CE');
  add('se', 'archive', 'Archive on right screen', rect(1790, 160, 720, 435), '#B46A31', 1);

  const history: Command[] = [];
  const drafts = new Map<string, StagedFrame>();
  const appliedFrames = new Map(workspaces.flatMap(space => space.windows.map(card => [card.runtimeRecordId, card.geometry] as const)));
  let commits = 0;
  type State = typeof confirmed;
  const owner = (state: State, runtimeRecordId: string) => state.workspaces.find(space => space.windows.some(card => card.runtimeRecordId === runtimeRecordId));
  const find = (state: State, runtimeRecordId: string) => owner(state, runtimeRecordId)?.windows.find(card => card.runtimeRecordId === runtimeRecordId);
  const revise = () => { confirmed.modelRevision += 1; confirmed.commandRevision += 1; };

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
    state.draftCount = drafts.size;
    return state;
  }

  function apply(workspaceId: string, runtimeRecordId: string) {
    if (drafts.size) {
      for (const edit of drafts.values()) setFrame(confirmed, edit);
      drafts.clear();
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
    if (command.name === 'MoveWorkspaceWindow' || command.name === 'ResizeWorkspaceWindow') {
      const frame = command.name === 'MoveWorkspaceWindow' ? command.payload.placement : command.payload.resize;
      if (command.payload.overviewSessionId !== confirmed.overviewSessionId) return reply(false, 'The fixture overview session changed.');
      if (!source || !target || !card || !intersects(card.geometry, previewMonitor) || frame.monitorKey !== previewMonitor.key || !inBounds(frame, previewMonitor)) {
        return reply(false, 'The fixture frame is outside this monitor.');
      }
      if (command.name === 'MoveWorkspaceWindow') {
        if (card.geometry.width !== frame.width || card.geometry.height !== frame.height) return reply(false, 'A move must keep the displayed size.');
      } else if (source !== target || !equalRect(command.payload.resize.expected, card.geometry)) return reply(false, 'The fixture resize source changed.');
      const next = rect(frame.left, frame.top, frame.width, frame.height);
      const original = find(confirmed, runtimeRecordId)!;
      if (original.workspaceId === target.id && equalRect(original.geometry, next)) drafts.delete(runtimeRecordId);
      else drafts.set(runtimeRecordId, { runtimeRecordId, workspaceId: target.id, frame: next });
    } else if (command.name === 'SetWorkspaceThumbnailMode') {
      const original = find(confirmed, runtimeRecordId);
      if (!original || !isMode(command.payload.thumbnailMode)) return reply(false, 'The mock thumbnail option is invalid.');
      original.thumbnailMode = command.payload.thumbnailMode;
    } else {
      const destination = command.name === 'CloseWorkspaceOverview' ? confirmed.activeWorkspaceId : target?.id;
      if (!destination || (command.name === 'FocusWorkspaceWindow' && !card)) return reply(false, 'The fixture window or workspace is missing.');
      if (options.reject && drafts.size) return reply(false, 'Fixture refused to apply the draft. The real app was not called.');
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
  const options = fixtureOptions(new URL(location.href));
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
  const names: Command['name'][] = ['GetWorkspaceOverviewState', 'SwitchWorkspace', 'FocusWorkspaceWindow', 'MoveWorkspaceWindow', 'ResizeWorkspaceWindow', 'CloseWorkspaceOverview', 'SetWorkspaceThumbnailMode'];
  const bridge = () => (window as unknown as { WorkspaceOverview?: Delivery }).WorkspaceOverview;
  let sequence = 0;
  let busy = options.busy > 0;
  const activity = () => bridge()?.receiveActivity({ sequence: ++sequence, busy, switchingEnabled: fixture.state.switchingEnabled, phase: busy ? 'preview' : 'idle' });
  const frameKeys = new Map<string, number>();
  const sendImage = (record: Card) => {
    const { canvas, brush } = draw(240, 150);
    brush.fillStyle = record.runtimeRecordId === 'sample-terminal' ? '#1A2030' : '#F6F5EE';
    brush.fillRect(0, 0, 240, 150);
    brush.fillStyle = record.color;
    brush.fillRect(0, 0, 240, 24);
    for (let idx = 0; idx < 6; idx += 1) {
      brush.fillStyle = idx % 2 ? '#8294AE' : '#4F6082';
      brush.fillRect(22 + idx % 3 * 10, 40 + idx * 14, 70 + idx % 4 * 28, 4);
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
    const applying = fixture.state.draftCount > 0 && (name === 'CloseWorkspaceOverview' || name === 'SwitchWorkspace' || name === 'FocusWorkspaceWindow');
    if (applying) {
      busy = true;
      activity();
      if (options.delay) await new Promise(resolve => setTimeout(resolve, options.delay));
    }
    const reply = fixture.model(request);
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
    bridge()?.receiveState(fixture.reopen());
    activity();
    for (const card of fixture.state.workspaces.flatMap(space => space.windows)) {
      if (intersects(card.geometry, fixture.state.previewMonitor) && card.runtimeRecordId !== 'sample-tool') sendImage(card);
    }
  };
  Object.defineProperty(window, 'WorkspaceOverviewFixture', { value: {
    snapshot: () => fixture.state, commands: () => structuredClone(fixture.history), confirmed: fixture.confirmed, applied: fixture.applied, reopen
  } });
  document.addEventListener('DOMContentLoaded', () => {
    bridge()?.receiveState(fixture.state);
    activity();
    const now = Math.round(performance.now());
    bridge()?.receiveDiagnostics({ sequence: 1, nowMs: now, entries: [{ sequence: 1, timeMs: now, elapsedMs: 0, stage: 'fixture.ready',
      details: { monitor: options.screen, focus: options.shell ? 'history' : 'live', snap: options.snap, delay: options.delay, reject: options.reject } }] });
    for (const card of fixture.state.workspaces.flatMap(space => space.windows)) {
      if (intersects(card.geometry, fixture.state.previewMonitor) && card.runtimeRecordId !== 'sample-tool') sendImage(card);
    }
    if (busy) setTimeout(() => { busy = false; activity(); }, options.busy);
    const bindings: Record<string, string> = { KeyW: 'north', KeyA: 'west', KeyS: 'south', KeyD: 'east', Enter: 'confirm', Escape: 'back', KeyE: 'confirm', KeyQ: 'back' };
    document.addEventListener('keydown', event => {
      if (event.repeat) return;
      if (event.code === 'F2' && !fixture.state.isOpen) { event.preventDefault(); reopen(); }
      else if (bindings[event.code]) { event.preventDefault(); bridge()?.input(bindings[event.code], event.key); }
    });
  }, { once: true });
}

if (typeof window !== 'undefined') install();
