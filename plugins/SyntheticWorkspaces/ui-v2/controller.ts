import { equalRect, fitToWorkArea, matchesResizeGesture, moveCandidate, nearestEdges, project, resizeCandidate, type Candidate, type Edges, type Monitor, type Point, type Rect } from './geometry';
import { inputs, id, natural, packet, parseActivity, parseReply, parseSnapshot, slots, text, isColor, isMode, type Activity, type Command, type Direction, type Input, type Reply, type Slot, type Snapshot, type Space, type WindowCard } from './protocol';
import { decodeImage, Thumbnails } from './thumbnails';
import { addToStrict, evenSeam, fitIncoming, moveSeam, resizeTiled, sameHit, settleMs, strictDock, strictHit, type StrictHit } from './strict-tiles';
import { exitMap, playZoomOut, prepareZoomIn, reducedMotion, zoomOut } from './zoom';
import { autoTileRoot, dockTile, hasTile, parseTileRoot, removeTile, tileArea, tileFrames, tileHit, type TileDivider, type TileEdge, type TileRoot } from './tile-layout';

export type RefusalCode = 'tile-too-small' | 'tile-split-limit' | 'no-drop-target' | 'action-unavailable' | 'source-changed' | 'tile-changed' | 'resize-blocked' | 'move-blocked' | 'fixed-layout' | 'maximized-same-workspace' | 'other';

export function refusalCode(reason: string): RefusalCode {
  if (reason.startsWith('A window does not fit')) return 'tile-too-small';
  if (reason.startsWith('This tile cannot be split')) return 'tile-split-limit';
  if (reason.startsWith('Drop the window')) return 'no-drop-target';
  if (reason.startsWith('The source window changed')) return 'source-changed';
  if (reason.startsWith('The tile layout changed')) return 'tile-changed';
  if (reason.startsWith('Resize is not available')) return 'resize-blocked';
  if (reason.startsWith('Move is not available')) return 'move-blocked';
  if (reason.startsWith('This workspace uses a fixed layout')) return 'fixed-layout';
  if (reason.startsWith('A maximized window stays')) return 'maximized-same-workspace';
  if (reason.startsWith('The window action is unavailable') || reason.startsWith('Wait for') || reason.startsWith('Workspace switching is stopped') || reason.startsWith('Loading')) return 'action-unavailable';
  return 'other';
}
// Say why a card cannot be resized here, or return an empty string. resizableHere is false when the card is in a tile or the workspace uses a tile template.
export function resizeBlock(card: WindowCard, resizableHere: boolean): string {
  if (card.canResize && !resizableHere) return 'Resize is not available for a tiled window. Drag a divider between tiles.';
  if (!card.canResize) return 'Resize is not available: the window does not allow it now.';
  return '';
}

// Say why a card cannot move at all, or return an empty string.
// Haribol cannot move this window now (an elevated, unsupported, hung or minimized window). The map draws only its colored outline below all other cards, and clicks go through it, so it does not hide or block the cards below it.
export function isUnavailableCard(card: WindowCard): boolean {
  return !!card.unsupported || !card.canPlace;
}

// Draw the outline-only cards first, so that every other card is above them.
export function paintOrder(cards: readonly WindowCard[]): WindowCard[] {
  return [...cards.filter(isUnavailableCard), ...cards.filter(card => !isUnavailableCard(card))];
}

export function moveBlock(card: WindowCard): string {
  if (!card.canPlace) return 'Move is not available: the window cannot be placed now.';
  return '';
}

// The pointer shows the edge or corner that a resize gesture moves.
export function resizeCursor(edges: Edges): string {
  if (edges.horizontal && edges.vertical) return (edges.horizontal === 'left') === (edges.vertical === 'top') ? 'nwse-resize' : 'nesw-resize';
  return edges.horizontal ? 'ew-resize' : 'ns-resize';
}

type Transport = (command: Command) => Promise<unknown>;
type JournalRow = { at: number; line: string };
type Gesture = {
  // The button is up and the drop waits for a running action.
  released?: boolean;
  kind: 'move' | 'resize'; pointerId: number; card: WindowCard; source: Space; session: number; element: HTMLElement;
  start: Point; grab: Point; bounds: Rect; edges: Edges; moved: boolean;
  // Strict tiles: the shown drop target, and a new target that waits until it stays the same for the settle time.
  shown?: StrictHit | null; waiting?: StrictHit | null; waitTimer?: ReturnType<typeof setTimeout>; lastMove?: PointerEvent;
};
type SplitEdit = Pick<Extract<Command, { name: 'StageWorkspaceLayout' }>['payload'], 'updates' | 'move'>;
type FrameShift = Map<string, { from: Rect; to: Rect }>;
type TileHover = { hit: { targetId: string; edge: TileEdge }; problem: string };
type Target = { space: Space; candidate: Candidate; tile?: TileHover; layout?: SplitEdit; shifts?: FrameShift };
type Ghost = { kind: 'move' | 'resize'; card: WindowCard; workspaceId: string; candidate: Candidate; pending: boolean; tile?: TileHover; landing?: Rect; shifts?: FrameShift; problem?: string };
type DividerGesture = { pointerId: number; session: number; monitorKey: string; workspaceId: string; root: TileRoot; rootKey: string; divider: TileDivider; element: HTMLElement; cell: HTMLElement; grabOffset: number };
type DividerPreview = { workspaceId: string; root: TileRoot; share: number; shifts: FrameShift; requestId?: string };
// What a click on the tiling badge would do, shown while the pointer is on the badge.
type TilingPreview = { workspaceId: string; root: TileRoot; shifts: FrameShift };
type Drop = { session: number; requestId?: string; response?: Reply; animation?: Animation };
type View = {
  state: Snapshot | null; selected: Slot; selectedWindow: string; available: boolean; message: string; ghost: Ghost | null;
  divider: DividerPreview | null; tiling: TilingPreview | null; thumbnails: Map<string, HTMLImageElement>; journal: JournalRow[]; notice: Notice | null;
};
// A short message next to the pointer. It says why a gesture did nothing, so a card never jumps back without a reason.
export type Notice = { text: string; x: number; y: number; id: number };
const noticeMs = 3200;
// Most actions take about 100 ms. Only a busy time longer than this shows the wait text and the disabled controls, so they do not blink after each action.
export const busyShowMs = 700;
// A click, a drop or a command that comes while a short action runs waits for it at most this long.
export const busyWaitMs = 3000;
const busyPollMs = 25;
const exitsOverview = (name: Command['name']) => name === 'SwitchWorkspace' || name === 'FocusWorkspaceWindow' || name === 'CloseWorkspaceOverview';
const threshold = 5;
const point = (event: PointerEvent): Point => ({ x: event.clientX, y: event.clientY });
const dragVisual = (cursor: Point, gesture: Gesture): Rect => ({ left: cursor.x - gesture.grab.x, top: cursor.y - gesture.grab.y, width: gesture.bounds.width, height: gesture.bounds.height });
const displayTime = (at: number) => new Date(at).toLocaleTimeString();

// The next cell of the 3x3 grid in a direction. It stays at the edge of the grid.
export function neighborSlot(slot: Slot, direction: Direction): Slot {
  const index = slots.indexOf(slot);
  const column = Math.max(0, Math.min(2, index % 3 + (direction === 'west' ? -1 : direction === 'east' ? 1 : 0)));
  const row = Math.max(0, Math.min(2, Math.floor(index / 3) + (direction === 'north' ? -1 : direction === 'south' ? 1 : 0)));
  return slots[row * 3 + column];
}

// Shift+WASD stops for one axis: an edge of the window on a line that cuts the work area in eighths, or the window in the middle. Returns the next stop in the direction (sign -1 or 1) that is at least 1/24 of the work area away (a smaller step is hard to see), or the same position.
export function snapStep(position: number, size: number, start: number, length: number, sign: -1 | 1) {
  const stops = [Math.round(start + (length - size) / 2)];
  for (let part = 0; part <= 8; part++) {
    const line = Math.round(start + part * length / 8);
    stops.push(line, line - size);
  }
  const inside = stops.filter(stop => stop >= start && stop + size <= start + length && (stop - position) * sign >= Math.max(8, length / 24));
  if (!inside.length) return Math.max(start, Math.min(start + length - size, position));
  return sign > 0 ? Math.min(...inside) : Math.max(...inside);
}

// The window whose center is nearest in that direction (ties: the lower id).
export function nearestCard(cards: WindowCard[], from: WindowCard, direction: Direction) {
  let best: WindowCard | undefined;
  let distance = Infinity;
  for (const card of cards) {
    if (card.id === from.id) continue;
    const horizontal = card.frame.left + card.frame.width / 2 - from.frame.left - from.frame.width / 2;
    const vertical = card.frame.top + card.frame.height / 2 - from.frame.top - from.frame.height / 2;
    if (direction === 'north' && vertical >= 0 || direction === 'south' && vertical <= 0 || direction === 'west' && horizontal >= 0 || direction === 'east' && horizontal <= 0) continue;
    const score = horizontal ** 2 + vertical ** 2;
    if (score < distance || score === distance && best && card.id < best.id) { distance = score; best = card; }
  }
  return best;
}

export class Controller {
  private state: Snapshot | null = null;
  private activity: Activity | null = null;
  private selected: Slot = 'n';
  private selectedWindow = '';
  private localError = '';
  private sequence = 0;
  private readonly prefix = 'v2-' + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  private request: Command | null = null;
  private gesture: Gesture | null = null;
  private dividerGesture: DividerGesture | null = null;
  private dividerPreview: DividerPreview | null = null;
  private tilingPreview: TilingPreview | null = null;
  private ghost: Ghost | null = null;
  private drop: Drop | null = null;
  private journal: JournalRow[] = [];
  private notice: Notice | null = null;
  private lastCursor: Point | null = null;
  private diagnosticSequence = 0;
  private scheduled = false;
  private settling = false;
  private finishedMotion: Animation | null = null;
  private closeSettingsPopup?: () => void;
  private listeners = new Set<(value: View) => void>();
  private thumbs = new Thumbnails(decodeImage, () => this.render());

  constructor(private readonly transport: Transport, private readonly editorFocus?: (session: number, focused: boolean) => void,
    private readonly reportRefusal?: (session: number, gesture: string, reason: RefusalCode, runtimeRecordId: string) => void) {}

  private showNotice(text: string, at: Point | null = this.lastCursor) {
    if (!text || !at) return;
    const notice = { text, x: at.x, y: at.y, id: (this.notice?.id ?? 0) + 1 };
    this.notice = notice;
    setTimeout(() => { if (this.notice === notice) { this.notice = null; this.render(); } }, noticeMs);
  }

  // Tell the host why a gesture was refused before any command was sent. Only a fixed code goes out, never a title or a frame.
  private refused(gesture: string, reason: string, runtimeRecordId = '') {
    if (!reason || !this.state) return;
    try { this.reportRefusal?.(this.state.session, gesture, refusalCode(reason), runtimeRecordId); } catch { /* Diagnostics must not break the gesture. */ }
  }

  subscribe = (listener: (value: View) => void) => {
    this.listeners.add(listener);
    listener(this.view());
    return () => this.listeners.delete(listener);
  };

  private busyTimer: ReturnType<typeof setTimeout> | null = null;
  private busyShown = false;

  // True while a short action is busy and the user must not see it yet. A click or a drop in this time waits for the action (whenReady).
  private quietBusy() {
    const busyOnly = !!this.state?.open && this.state.switching && this.activity?.switching !== false && !this.available();
    if (!busyOnly) {
      if (this.busyTimer) clearTimeout(this.busyTimer);
      this.busyTimer = null;
      this.busyShown = false;
      return false;
    }
    if (!this.busyShown && !this.busyTimer) this.busyTimer = setTimeout(() => { this.busyTimer = null; this.busyShown = true; this.render(); }, busyShowMs);
    return !this.busyShown;
  }

  private view(): View {
    const quiet = this.quietBusy();
    const reason = quiet ? '' : this.blockReason();
    return { state: this.state, selected: this.selected, selectedWindow: this.selectedWindow, available: this.available() || quiet,
      message: !this.state?.switching || !this.activity?.switching ? this.state?.error || reason : this.localError || this.state.error || reason,
      ghost: this.ghost, divider: this.dividerPreview, tiling: this.tilingPreview, thumbnails: this.thumbs.displayed(), journal: this.journal, notice: this.notice };
  }

  private render() {
    if (this.scheduled) return;
    this.scheduled = true;
    requestAnimationFrame(() => {
      this.scheduled = false;
      const view = this.view();
      for (const listener of this.listeners) listener(view);
      const motion = this.finishedMotion;
      this.finishedMotion = null;
      if (motion) queueMicrotask(() => motion.cancel());
      if (this.drop && (!this.drop.requestId || this.drop.response) && !this.drop.animation && !this.settling) {
        this.settling = true;
        // Svelte flushes keyed nodes before measuring the authoritative card.
        queueMicrotask(() => { this.settling = false; this.settleDrop(); });
      }
    });
  }

  private blockReason() {
    if (!this.state?.open) return 'Loading workspaces…';
    if (!this.state.switching || this.activity?.switching === false) return 'Workspace switching is stopped. Restore the windows or reload the app.';
    if (!this.activity || this.activity.busy || this.request || this.dropIsPending()) return 'Wait for the current workspace action to finish.';
    return '';
  }

  private available() { return !!this.state?.open && this.state.switching && !!this.activity?.switching && !this.activity.busy && !this.request && !this.dropIsPending(); }

  // True when only a short action is in the way. An action that leaves the overview makes every later click pointless.
  private canWait() {
    return !!this.state?.open && this.state.switching && this.activity?.switching !== false && !(this.request && exitsOverview(this.request.name));
  }

  private waiting: ReturnType<typeof setInterval> | null = null;

  // Run the action now, or as soon as the running action ends. A newer action replaces one that waits.
  private whenReady(run: () => void, giveUp?: () => void) {
    if (this.waiting) clearInterval(this.waiting);
    this.waiting = null;
    if (this.available()) { run(); return; }
    if (!this.canWait()) { giveUp?.(); return; }
    const session = this.state!.session;
    const started = performance.now();
    const timer = setInterval(() => {
      const current = this.canWait() && this.state!.session === session && performance.now() - started < busyWaitMs;
      if (current && !this.available()) return;
      clearInterval(timer);
      if (this.waiting === timer) this.waiting = null;
      if (current) run(); else giveUp?.();
    }, busyPollMs);
    this.waiting = timer;
  }

  receiveState = (value: unknown, warm: unknown = undefined) => {
    const state = parseSnapshot(value);
    if (!state) return false;
    this.applyState(state, warm);
    return true;
  };

  prepareOpen = (value: unknown, warm: unknown) => {
    const state = parseSnapshot(value);
    if (!state?.open || state.modelRevision < (this.state?.modelRevision ?? 0)) return false;
    this.applyState(state, warm);
    const view = this.view();
    for (const listener of this.listeners) listener(view);
    return true;
  };

  prepareOpenMotion = (milliseconds: unknown) => { prepareZoomIn(this.state, milliseconds); return true; };
  prepareExitMotion = (workspaceId: unknown, milliseconds: unknown, allowed: unknown) =>
    zoomOut(this.state, this.thumbs.verifiedForZoom(allowed), workspaceId, milliseconds);
  playExitMotion = (workspaceId: unknown, milliseconds: unknown) => playZoomOut(this.state, workspaceId, milliseconds);

  // The host cannot ask the view for the map while it runs a view command, so the view paints the map of the destination before it sends an exit command.
  exitMapFor = (command: Command) => {
    const state = this.state;
    if (!state?.open) return null;
    const workspaceId = command.name === 'SwitchWorkspace' ? id(command.payload.workspaceId)
      : command.name === 'FocusWorkspaceWindow' ? state.spaces.find(space => space.cards.some(card => card.id === command.payload.runtimeRecordId))?.id ?? ''
      : command.name === 'CloseWorkspaceOverview' ? state.activeSpace : '';
    if (!workspaceId) return null;
    const frame = exitMap(state, this.thumbs.forExitMap(), workspaceId);
    return frame && !frame.startsWith('error:') ? { session: state.session, workspaceId, frame } : null;
  };

  private applyState(state: Snapshot, warm?: unknown) {
    const previous = this.state;
    if (previous && state.modelRevision < previous.modelRevision) return;
    const newSession = previous?.session !== state.session;
    this.state = state;
    this.thumbs.update(state, warm);
    // A badge preview follows the new layout while the pointer stays on the badge.
    if (this.tilingPreview) this.tilingPreview = this.planTiling(this.tilingPreview.workspaceId);
    if (newSession || !state.open) {
      this.cancel();
      this.dividerPreview = null;
      this.clearDrop();
      this.request = null;
      this.selected = state.spaces.find(space => space.id === state.activeSpace)?.slot || 'n';
      this.selectedWindow = '';
      this.localError = '';
    } else {
      if (this.gesture && !this.sourceIsCurrent(this.gesture)) this.cancel('The source window changed. Try again.');
      if (this.dividerGesture && !this.dividerIsCurrent(this.dividerGesture)) this.cancel('The tile layout changed. Try again.');
      if (this.drop && this.ghost && !this.findCard(this.ghost.card.id)) this.clearDrop();
      if (this.selectedWindow && !this.space(this.selected)?.cards.some(card => card.id === this.selectedWindow)) this.selectedWindow = '';
    }
    this.render();
  }

  receiveActivity = (value: unknown) => {
    const activity = parseActivity(value);
    if (!activity) return false;
    if (activity.sequence > (this.activity?.sequence ?? -1)) {
      this.activity = activity;
      if (!activity.switching) this.cancel();
      this.render();
    }
    return true;
  };

  receiveThumbnail = (value: unknown) => this.thumbs.receive(value);
  clearThumbnails = (session: unknown) => this.thumbs.clear(session);
  forgetThumbnail = (value: unknown) => this.thumbs.forget(value);
  getThumbnailStats = () => this.thumbs.stats();

  receiveDiagnostics = (value: unknown) => {
    const raw = packet(value);
    if (!raw || !natural(raw.sequence) || !Array.isArray(raw.entries)) return false;
    if (raw.sequence <= this.diagnosticSequence) return true;
    const now = Date.now();
    for (const value of raw.entries.slice(-300)) {
      const entry = packet(value);
      if (!entry || !natural(entry.sequence) || entry.sequence <= this.diagnosticSequence || entry.sequence > raw.sequence) continue;
      const at = natural(raw.nowMs) && natural(entry.timeMs) && entry.timeMs <= raw.nowMs ? now - (raw.nowMs - entry.timeMs) : now;
      const details = Object.entries(packet(entry.details) || {}).slice(0, 24).filter(([, value]) => ['string', 'number', 'boolean'].includes(typeof value));
      const fields = details.map(([name, value]) => text(name, 50) + '=' + text(String(value))).join(' | ');
      this.journal.push({ at, line: 'HOST ' + text(entry.stage, 80) + (fields ? ' | ' + fields : '') + (natural(entry.elapsedMs) ? ' | ' + entry.elapsedMs + ' ms' : '') });
    }
    this.diagnosticSequence = raw.sequence;
    this.trimJournal();
    return true;
  };

  private trimJournal() {
    this.journal = this.journal.sort((first, second) => first.at - second.at).slice(-300);
    this.render();
  }

  private log(line: string) { this.journal.push({ at: Date.now(), line }); this.trimJournal(); }
  clearJournal = () => { this.journal = []; this.render(); };
  journalText = () => this.journal.map(row => displayTime(row.at) + ' ' + row.line).join('\n');

  private space(slot: Slot) { return this.state?.spaces.find(space => space.slot === slot); }
  private findCard(runtimeId: string) {
    for (const space of this.state?.spaces || []) {
      const card = space.cards.find(item => item.id === runtimeId);
      if (card) return { card, space };
    }
    return undefined;
  }

  private envelope() { return { requestId: this.prefix + '-' + ++this.sequence, basedOnRevision: this.state?.commandRevision ?? 0 }; }
  start() { void this.send({ name: 'GetWorkspaceOverviewState', payload: { requestId: this.envelope().requestId } }); }

  // True between two attempts of a request that the host refused as busy.
  private repeating = false;

  private async send(request: Command) {
    const read = request.name === 'GetWorkspaceOverviewState';
    const staging = request.name === 'MoveWorkspaceWindow' || request.name === 'ResizeWorkspaceWindow' || request.name === 'StageWorkspaceLayout';
    const applying = (this.state?.draftCount ?? 0) > 0 && exitsOverview(request.name);
    if (!read) {
      if (this.request) return;
      if (this.drop && !this.dropIsPending()) this.clearDrop();
      this.request = request;
      this.repeating = false;
      this.localError = '';
    }
    const started = performance.now();
    this.log('SENT ' + request.name + ' | ' + request.payload.requestId);
    let response: Reply;
    try {
      const session = this.state?.session;
      for (let pause = 4 * busyPollMs; ; pause = Math.min(2 * pause, 800)) {
        const reply = parseReply(await this.transport(request), request);
        if (!reply) throw new Error('Invalid response');
        response = reply;
        // The host did nothing yet: it was still busy. Ask again with the same request ID.
        if (read || reply.ok || !reply.busy || this.request !== request || this.state?.session !== session || performance.now() - started > busyWaitMs) break;
        // Ask less often each time, so that the requests do not take the time that the host needs.
        this.repeating = true;
        await new Promise(resolve => setTimeout(resolve, pause));
        if (this.request !== request) break;
        this.repeating = false;
      }
    } catch {
      response = { requestId: request.payload.requestId, modelRevision: this.state?.modelRevision ?? 0, ok: false, state: null, error: 'The overview command failed. Open the Journal for details.' };
    }
    const currentRequest = this.request === request;
    if (currentRequest) this.request = null;
    const currentState = response.modelRevision >= (this.state?.modelRevision ?? 0);
    if (currentState && (read || currentRequest) && response.state) this.applyState(response.state);
    if (this.drop?.requestId === response.requestId) {
      this.drop.response = response;
      if (!response.ok && this.ghost) this.ghost = { ...this.ghost, tile: undefined, shifts: undefined };
      if (!response.ok) this.showNotice(response.error || 'The workspace command was rejected.');
    }
    if (this.dividerPreview?.requestId === response.requestId) this.dividerPreview = null;
    if (currentState && (read || currentRequest) && !response.ok) this.localError = response.error || 'The workspace command was rejected.';
    const result = response.ok ? (staging ? 'STAGED ' : applying ? 'APPLIED ' : 'ACCEPTED ') : 'REJECTED ';
    this.log(result + request.name + ' | ' + response.requestId + ' | ' + Math.round(performance.now() - started) + ' ms' + (response.error ? ' | ' + response.error : ''));
  }

  openSpace = (workspaceId: string) => {
    this.whenReady(() => {
      if (!this.state?.spaces.some(space => space.id === workspaceId)) return;
      void this.send({ name: 'SwitchWorkspace', payload: { ...this.envelope(), workspaceId } });
    });
  };

  focusWindow = (runtimeRecordId: string) => {
    this.whenReady(() => {
      if (!this.findCard(runtimeRecordId)) return;
      void this.send({ name: 'FocusWorkspaceWindow', payload: { ...this.envelope(), runtimeRecordId } });
    });
  };

  close = () => {
    // Escape takes back a click that still waits for the host.
    if (this.repeating && this.request) { this.request = null; this.clearDrop(); }
    if (!this.state?.open || this.request || this.dropIsPending()) return;
    this.cancel();
    void this.send({ name: 'CloseWorkspaceOverview', payload: this.envelope() });
  };

  setThumbnailMode = (runtimeRecordId: string, thumbnailMode: unknown) => {
    if (!this.available() || !this.findCard(runtimeRecordId)?.card.thumbnailAppId || !isMode(thumbnailMode)) return;
    void this.send({ name: 'SetWorkspaceThumbnailMode', payload: { ...this.envelope(), runtimeRecordId, thumbnailMode } });
  };

  setOutlineColor = (runtimeRecordId: string, color: string, saveToProfile = false) => {
    const card = this.findCard(runtimeRecordId)?.card;
    if (!this.state || !this.available() || !card || card.unsupported || (color !== '' && !isColor(color))) return;
    const same = card.outlineOverride.toUpperCase() === color.toUpperCase();
    if (saveToProfile ? !(same && card.outlineSessionOnly && card.outlineSaveEligible) : same) return;
    void this.send({ name: 'SetWindowOutlineColor', payload: { ...this.envelope(), overviewSessionId: this.state.session, runtimeRecordId, color } });
  };

  setTiling = (workspaceId: string, enabled: boolean) => {
    const state = this.state;
    const space = state?.spaces.find(item => item.id === workspaceId);
    if (!state?.tileEditingEnabled || !state.monitor || !space || !this.canMoveFrom(space) || !this.available() || this.gesture || this.dividerGesture || !!space.tilePreview === enabled) return;
    void this.send({ name: 'StageWorkspaceLayout', payload: { ...this.envelope(), overviewSessionId: state.session, monitorKey: state.monitor.key,
      updates: [{ workspaceId, enabled, root: '' }] } });
  };

  // The tiling state of a workspace on this monitor, for the cell badge.
  tilingMode(space: Space): 'tiles' | 'strict' | 'freeform' | 'fixed' | 'off' {
    const state = this.state;
    if (!state?.monitor) return 'off';
    if (space.tilePreview) return space.tilePreview.mode === 'strict' ? 'strict' : 'tiles';
    if (space.tiledMonitorKeys.includes(state.monitor.key)) return 'fixed';
    return state.tileEditingEnabled ? 'freeform' : 'off';
  }

  // The badge goes freeform, then tiles with overlap, then strict tiles, then freeform again. Each click is a draft like any other edit.
  // Overlap: up to four recent windows of this monitor take tiles, other windows float over them. Strict: every window that can take a tile is in a tile.
  quickTiling = (workspaceId: string) => {
    const state = this.state;
    const space = state?.spaces.find(item => item.id === workspaceId);
    if (!state?.monitor || !space) return;
    const mode = this.tilingMode(space);
    this.tilingPreview = null;
    if (mode === 'strict') { this.setTiling(workspaceId, false); return; }
    if ((mode !== 'freeform' && mode !== 'tiles') || !this.available() || this.gesture || this.dividerGesture) return;
    const next = this.nextTiling(space);
    if (!next) return;
    this.log((next.mode === 'strict' ? 'STRICT ' : 'TILES ') + workspaceId + ' | ' + next.count);
    void this.send({ name: 'StageWorkspaceLayout', payload: { ...this.envelope(), overviewSessionId: state.session, monitorKey: state.monitor.key,
      updates: [{ workspaceId, enabled: true, root: next.root, mode: next.mode }] } });
  };

  // Show the tiles that a click on the badge would make. The cards move to their new tiles until the pointer leaves the badge.
  previewTiling = (workspaceId: string, show: boolean) => {
    const before = this.tilingPreview;
    this.tilingPreview = show ? this.planTiling(workspaceId) : null;
    if (before || this.tilingPreview) this.render();
  };

  private planTiling(workspaceId: string): TilingPreview | null {
    const state = this.state;
    const space = state?.spaces.find(item => item.id === workspaceId);
    const mode = space ? this.tilingMode(space) : 'off';
    if (!state?.monitor || !space || (mode !== 'freeform' && mode !== 'tiles') || !this.available() || this.gesture || this.dividerGesture) return null;
    const next = this.nextTiling(space);
    const shifts = next ? this.tileShifts(space, next.root, state.monitor) : null;
    return next && shifts ? { workspaceId, root: next.root, shifts } : null;
  }

  private nextTiling(space: Space) {
    const monitor = this.state?.monitor;
    if (!monitor) return null;
    const inside = (card: WindowCard) => {
      const x = card.frame.left + card.frame.width / 2;
      const y = card.frame.top + card.frame.height / 2;
      return x >= monitor.left && x < monitor.left + monitor.width && y >= monitor.top && y < monitor.top + monitor.height;
    };
    const rank = (card: WindowCard) => card.focusRank || Number.MAX_SAFE_INTEGER;
    const ranked = space.cards.filter(card => card.canPlace && card.canResize && !card.notResponding && !card.fullscreenMonitorKey && inside(card))
      .sort((first, second) => rank(first) - rank(second)).map(card => card.id);
    const strict = !!space.tilePreview;
    const sizes = new Map(space.cards.map(card => [card.id, this.preferredSize(card)]));
    const root = strict ? addToStrict(space.tilePreview?.root ?? '', ranked, tileArea(monitor), sizes) : addToStrict('', ranked.slice(0, 4), tileArea(monitor), sizes);
    return { root, mode: strict ? 'strict' as const : 'overlap' as const, count: ranked.length };
  }

  setAppearance = (workspaceId: string, customName: string, color: string) => {
    const state = this.state;
    if (!state?.spaces.some(space => space.id === workspaceId && space.appearance) || !this.available() || (color && !isColor(color))) return;
    void this.send({ name: 'SetWorkspaceAppearance', payload: { ...this.envelope(), overviewSessionId: state.session, workspaceId, customName: customName.trim(), customColor: color.slice(1) } });
  };

  // Saves the name and color, then the host asks for a picture file (pick), or drops the picture ('').
  setWallpaper = (workspaceId: string, customName: string, color: string, pick: boolean) => {
    const state = this.state;
    if (!state?.spaces.some(space => space.id === workspaceId && space.appearance) || !this.available() || (color && !isColor(color))) return;
    const choice = pick ? { pickWallpaper: true as const } : { wallpaper: '' };
    void this.send({ name: 'SetWorkspaceAppearance', payload: { ...this.envelope(), overviewSessionId: state.session, workspaceId, customName: customName.trim(), customColor: color.slice(1), ...choice } });
  };

  setEditorFocus = (focused: boolean) => { if (this.state?.open) this.editorFocus?.(this.state.session, focused); };

  setSettingsPopup = (close?: () => void) => { this.closeSettingsPopup = close; };

  keyDown = (event: KeyboardEvent) => { if (this.state?.ownedCodes.includes(event.code) && !(event.target instanceof HTMLInputElement && ['text', 'color'].includes(event.target.type))) event.preventDefault(); };
  input = (value: unknown, key: unknown = '') => {
    if (!this.state?.open || typeof value !== 'string' || !inputs.includes(value)) return false;
    const action = value as Input;
    const active = document.activeElement;
    if (active instanceof HTMLButtonElement && active.closest('.workspace-options, .workspace-gear') && action === 'confirm') {
      active.click();
      return true;
    }
    if (this.closeSettingsPopup) {
      if (action === 'back') this.closeSettingsPopup();
      return true;
    }
    if (active?.matches('input[type=color]')) {
      if (action === 'back') (active as HTMLElement).blur();
      else if (action === 'confirm') (active as HTMLElement).click();
      return true;
    }
    if (action !== 'back' && active?.matches('select')) return true;
    if (this.gesture) {
      if (action === 'back') { this.returnGhost(this.gesture); return true; }
      this.cancel();
    }
    if (this.dividerGesture) {
      this.cancel();
      if (action === 'back') return true;
    }
    this.localError = '';
    this.log('ACTION ' + action + (text(key, 24) ? ' | ' + text(key, 24) : ''));
    if (action === 'back') {
      if (this.selectedWindow) this.selectedWindow = '';
      else this.close();
    } else if (action === 'confirm') {
      if (active instanceof HTMLButtonElement && active.closest('.controls')) active.click();
      else if (this.selectedWindow) this.focusWindow(this.selectedWindow);
      else {
        const space = this.space(this.selected);
        if (space?.cards.length) this.selectedWindow = space.focusedWindow || space.cards[0].id;
        else if (space) this.openSpace(space.id);
        else if (this.selected === 'center' && this.state.draftCount) this.close();
      }
    } else {
      const [mode, direction] = action.includes('-') ? action.split('-') as [string, Direction] : ['window', action as Direction];
      if (mode === 'space') {
        this.selectedWindow = '';
        this.selected = neighborSlot(this.selected, direction);
      } else if (mode === 'move') this.keyboardMove(direction);
      else if (mode === 'send') this.keyboardSend(direction);
      else this.selectWindowToward(direction);
    }
    this.render();
    return true;
  };

  // WASD: the nearest window in that direction. With no selected window, take the focused one. A workspace without windows lets WASD go to the next workspace.
  private selectWindowToward(direction: Direction) {
    const cards = this.space(this.selected)?.cards || [];
    const selected = cards.find(card => card.id === this.selectedWindow);
    if (!selected) {
      const space = this.space(this.selected);
      if (space?.cards.length) this.selectedWindow = space.focusedWindow && cards.some(card => card.id === space.focusedWindow) ? space.focusedWindow : cards[0].id;
      else { this.selectedWindow = ''; this.selected = neighborSlot(this.selected, direction); }
      return;
    }
    this.selectedWindow = nearestCard(cards, selected, direction)?.id ?? selected.id;
  }

  // Shift+WASD: a tiled window changes places with the nearest tiled window. A free window moves to the next stop of snapStep: halves, quarters and eighths of the work area, its edges and its middle.
  private keyboardMove(direction: Direction) {
    const monitor = this.state?.monitor;
    const current = this.selectedWindow ? this.findCard(this.selectedWindow) : undefined;
    if (!monitor || !current) { this.showNotice('Select a window with WASD first.', null); return; }
    if (!this.available()) { this.showNotice(this.blockReason() || 'The window action is unavailable.', null); return; }
    const { card, space } = current;
    if (!card.canPlace || !this.canMoveFrom(space)) { this.refused('keyboard-move', 'Move is not available for this window.', card.id); this.showNotice('Move is not available for this window.', null); return; }
    const root = space.tilePreview?.root ?? '';
    if (space.tilePreview && hasTile(root, card.id)) {
      const neighbor = nearestCard(space.cards.filter(item => item.id !== card.id && hasTile(root, item.id)), card, direction);
      if (!neighbor) return;
      const swapped = dockTile(root, card.id, neighbor.id, 'center');
      const parsed = swapped !== null ? parseTileRoot(swapped, id) : null;
      const next = parsed !== null ? this.layoutMove(card, space, space, parsed, monitor) : null;
      if (!next) { this.showNotice('A window does not fit in the tile.', null); return; }
      this.log('KEY MOVE swap | ' + card.id + ' | ' + neighbor.id);
      void this.send({ name: 'StageWorkspaceLayout', payload: { ...this.envelope(), overviewSessionId: this.state!.session, monitorKey: monitor.key, ...next.layout } });
      return;
    }
    if (card.maximized) { this.showNotice('A maximized window stays maximized. Use Shift+Alt+WASD to send it to another workspace.', null); return; }
    const frame = card.frame;
    const horizontal = direction === 'west' || direction === 'east';
    const sign = direction === 'west' || direction === 'north' ? -1 : 1;
    const left = horizontal ? snapStep(frame.left, frame.width, monitor.workLeft, monitor.workWidth, sign) : frame.left;
    const top = horizontal ? frame.top : snapStep(frame.top, frame.height, monitor.workTop, monitor.workHeight, sign);
    if (left === frame.left && top === frame.top) return;
    const placement = { ...frame, left, top };
    this.log('KEY MOVE step | ' + card.id + ' | ' + [left, top, frame.width, frame.height].join(','));
    if (space.tilePreview) {
      const next = this.layoutMove(card, space, space, root, monitor, placement);
      if (next) void this.send({ name: 'StageWorkspaceLayout', payload: { ...this.envelope(), overviewSessionId: this.state!.session, monitorKey: monitor.key, ...next.layout } });
      return;
    }
    void this.send({ name: 'MoveWorkspaceWindow', payload: { ...this.envelope(), overviewSessionId: this.state!.session, runtimeRecordId: card.id, workspaceId: space.id, placement: { monitorKey: monitor.key, ...placement } } });
  }

  // Shift+Alt+WASD: send the window to the next workspace in that direction. It keeps its frame there, or takes a new tile when that workspace uses strict tiles (the largest tile splits, as for a new window). The selection goes with it.
  private keyboardSend(direction: Direction) {
    const monitor = this.state?.monitor;
    const current = this.selectedWindow ? this.findCard(this.selectedWindow) : undefined;
    if (!monitor || !current) { this.showNotice('Select a window with WASD first.', null); return; }
    if (!this.available()) { this.showNotice(this.blockReason() || 'The window action is unavailable.', null); return; }
    const { card, space: from } = current;
    let slot = from.slot;
    let target: Space | undefined;
    for (let step = 0; step < 2 && !target; step++) {
      const next = neighborSlot(slot, direction);
      if (next === slot) break;
      slot = next;
      target = this.space(slot);
    }
    if (!target || target === from) return;
    const reason = !card.canPlace ? 'Move is not available for this window.'
      : !this.canMoveFrom(from) || !this.canMoveFrom(target) ? 'This workspace uses a fixed layout.'
      : !card.topmost && target.cards.some(item => item.fullscreenMonitorKey === monitor.key) ? 'A full-screen window covers this workspace.'
      : this.strict(target) && !card.canResize ? 'This window cannot be resized, so it cannot take a tile.' : '';
    if (reason) { this.refused('keyboard-send', reason, card.id); this.showNotice(reason, null); return; }
    const tiled = !!from.tilePreview && hasTile(from.tilePreview.root, card.id);
    const frame = card.maximized ? card.frame : tiled ? this.floatFrame(card.floatFrame ?? card.frame, monitor) : fitToWorkArea(card.frame, monitor);
    this.log('KEY SEND | ' + card.id + ' | ' + target.id);
    this.selected = target.slot;
    if (!this.strict(target) && (card.maximized || (!from.tilePreview && !target.tilePreview))) {
      void this.send({ name: 'MoveWorkspaceWindow', payload: { ...this.envelope(), overviewSessionId: this.state!.session, runtimeRecordId: card.id, workspaceId: target.id, placement: { monitorKey: monitor.key, ...frame } } });
      return;
    }
    const strictRoot = this.strict(target) ? addToStrict(target.tilePreview!.root, [card.id], tileArea(monitor), new Map([[card.id, this.preferredSize(card)]])) : null;
    const next = strictRoot !== null ? this.layoutMove(card, from, target, strictRoot, monitor) : this.layoutMove(card, from, target, target.tilePreview?.root ?? '', monitor, frame);
    if (!next) { this.selected = from.slot; this.showNotice('A window does not fit in the tile.', null); return; }
    void this.send({ name: 'StageWorkspaceLayout', payload: { ...this.envelope(), overviewSessionId: this.state!.session, monitorKey: monitor.key, ...next.layout } });
  }

  private sourceIsCurrent(gesture: Gesture) {
    const current = this.findCard(gesture.card.id);
    return !!this.state?.open && this.state.switching && this.state.session === gesture.session && current?.space.id === gesture.source.id;
  }

  private freeform(space: Space) { return !!this.state?.monitor && !space.tiledMonitorKeys.includes(this.state.monitor.key); }
  private canMoveFrom(space: Space) { return this.freeform(space) || !!(this.state?.tileEditingEnabled && space.tilePreview); }
  // A tiled window can be resized too: it leaves its tile and floats at the new size.
  private canResizeIn(space: Space, _runtimeId: string) {
    return this.freeform(space) || !!(this.state?.tileEditingEnabled && space.tilePreview);
  }

  pointerDown = (event: PointerEvent, runtimeId: string) => {
    // A drag can start while a short action runs; its drop waits for the action. Only the card that still waits for its own drop cannot be taken.
    const dropping = this.dropIsPending();
    if (!event.isPrimary || this.gesture || this.dividerGesture || !(this.available() || this.canWait()) || !this.state?.monitor || !(event.currentTarget instanceof HTMLElement)
      || dropping && this.ghost?.card.id === runtimeId) return;
    const current = this.findCard(runtimeId);
    if (!current) return;
    const { card, space } = current;
    const resize = matchesResizeGesture(this.state.resizeGesture, event);
    if (event.button !== 0) {
      if (!resize) return;
      const blocked = resizeBlock(card, this.canResizeIn(space, card.id));
      if (blocked) {
        event.preventDefault();
        this.localError = blocked;
        this.log('CANCEL resize | ' + blocked);
        this.refused('resize', blocked, card.id);
        this.showNotice(blocked, point(event));
        this.render();
        return;
      }
    }
    if (this.drop && !dropping) { this.clearDrop(); this.render(); }
    event.preventDefault();
    const element = event.currentTarget;
    const bounds = element.getBoundingClientRect();
    const start = point(event);
    this.gesture = { kind: resize ? 'resize' : 'move', pointerId: event.pointerId, card, source: space, session: this.state.session, element, start,
      grab: { x: start.x - bounds.left, y: start.y - bounds.top }, bounds, edges: nearestEdges(bounds, start), moved: false };
    if (resize) element.style.cursor = resizeCursor(this.gesture.edges);
    try { element.setPointerCapture(event.pointerId); } catch { /* The pointer can already be released. */ }
  };

  // Explain a missing drop target with the first rule that fails, in the same order as candidate().
  private noTargetReason(event: PointerEvent, gesture: Gesture): string {
    const monitor = this.state?.monitor;
    const current = this.findCard(gesture.card.id);
    if (!monitor || !current || !this.sourceIsCurrent(gesture)) return 'The source window changed. Try again.';
    const blocked = gesture.kind === 'move' ? moveBlock(current.card) : resizeBlock(current.card, this.canResizeIn(current.space, current.card.id));
    if (blocked) return blocked;
    if (!this.canMoveFrom(current.space)) return 'This workspace uses a fixed layout. Its windows cannot move here.';
    const cursor = point(event);
    const cell = document.elementFromPoint(cursor.x, cursor.y)?.closest<HTMLElement>('[data-cell]');
    const space = this.state!.spaces.find(space => space.id === cell?.dataset.cell);
    if (!cell || !space) return 'Drop the window on a workspace.';
    if (!this.canMoveFrom(space)) return 'This workspace uses a fixed layout. Drop the window on another workspace.';
    if (space !== current.space && !current.card.topmost && space.cards.some(card => card.fullscreenMonitorKey === monitor.key)) return 'A full-screen window covers this workspace.';
    if (gesture.kind === 'move' && current.card.maximized && space === current.space) return 'A maximized window stays maximized. Drop it on a tile or on another workspace.';
    if (gesture.kind === 'resize' && space.id !== current.space.id) return 'Resize the window on its own workspace.';
    return this.state!.spaces.some(space => space.tilePreview) ? 'Drop the window in a tile or a reachable freeform position.' : 'Drop the window in a reachable freeform workspace position.';
  }

  private candidate(event: PointerEvent, gesture: Gesture): Target | null {
    const monitor = this.state?.monitor;
    const current = this.findCard(gesture.card.id);
    if (!monitor || !current || !this.sourceIsCurrent(gesture) || !this.canMoveFrom(current.space)) return null;
    const cursor = point(event);
    const cell = document.elementFromPoint(cursor.x, cursor.y)?.closest<HTMLElement>('[data-cell]');
    const space = this.state!.spaces.find(space => space.id === cell?.dataset.cell);
    if (!cell || !space || !this.canMoveFrom(space)) return null;
    if (space !== current.space && !current.card.topmost && space.cards.some(card => card.fullscreenMonitorKey === monitor.key)) return null;
    const cellRect = cell.getBoundingClientRect();
    if (gesture.kind === 'resize') {
      if (!current.card.canResize || space.id !== current.space.id || !this.canResizeIn(space, current.card.id) || !equalRect(current.card.frame, gesture.card.frame)) return null;
      const candidate = resizeCandidate(current.card.maximized ? tileArea(monitor) : gesture.card.frame, monitor, cellRect, { x: cursor.x - gesture.start.x, y: cursor.y - gesture.start.y }, gesture.edges);
      if (!candidate) return null;
      const move = { runtimeRecordId: current.card.id, workspaceId: space.id, placement: { monitorKey: monitor.key, ...candidate.frame } };
      // In strict tiles a resize moves the dividers at the edges that moved. The window keeps its tile.
      if (this.strict(space) && space.tilePreview && hasTile(space.tilePreview.root, current.card.id)) {
        const root = resizeTiled(space.tilePreview.root, tileArea(monitor), current.card.id, candidate.frame);
        const next = root !== null ? this.layoutMove(current.card, space, space, root, monitor) : null;
        const frame = root !== null ? tileFrames(root, tileArea(monitor)).get(current.card.id) : undefined;
        return next && frame ? { space, candidate: { ...candidate, frame, visual: project(frame, monitor, cellRect) }, layout: next.layout, shifts: next.shifts } : null;
      }
      if (space.tilePreview && !current.card.maximized && hasTile(space.tilePreview.root, current.card.id)) {
        const next = this.layoutMove(current.card, space, space, removeTile(space.tilePreview.root, current.card.id), monitor, candidate.frame);
        return next ? { space, candidate, layout: next.layout, shifts: next.shifts } : null;
      }
      return { space, candidate, layout: space.tilePreview && !current.card.maximized ? { updates: [this.tileUpdate(space, space.tilePreview.root)], move } : undefined };
    }
    if (!current.card.canPlace || current.card.frame.width !== gesture.card.frame.width || current.card.frame.height !== gesture.card.frame.height) return null;
    const from = current.space;
    const sourceTree = from.tilePreview?.root ?? '';
    const sourceTiled = hasTile(sourceTree, current.card.id);
    const targetTree = space.tilePreview?.root ?? '';
    if (this.strict(space)) return this.strictCandidate(event, gesture, current.card, from, space, cellRect, monitor);
    const previous = this.ghost?.workspaceId === space.id ? this.ghost.tile?.hit : undefined;
    const hit = space.tilePreview && !event.altKey ? tileHit(targetTree, monitor, cellRect, cursor, current.card.id, previous) : null;
    // A maximized card dropped on a tile is restored to normal and takes the tile. Anywhere else it stays maximized.
    if (current.card.maximized && !(current.card.canResize && hit && (hit.edge !== 'center' || !hit.targetId))) {
      if (space === current.space) return null;
      const frame = current.card.frame;
      return { space, candidate: { frame, visual: project(frame, monitor, cellRect), guideX: null, guideY: null } };
    }
    // A drop on a tile edge docks the window. A tiled window dropped on the middle of another tile swaps with it. A drop on the middle of its own tile makes it float there.
    if (hit && hit.targetId !== current.card.id && (hit.edge !== 'center' || !hit.targetId || from === space && sourceTiled)) {
      const proposal = dockTile(targetTree, current.card.id, hit.targetId, hit.edge);
      const parsed = parseTileRoot(proposal, id);
      // A docked window keeps about its own size. A swap keeps the tile sizes.
      const root = parsed !== null && hit.edge !== 'center' ? fitIncoming(parsed, tileArea(monitor), current.card.id, this.preferredSize(current.card, gesture)) : parsed;
      const next = root !== null ? this.layoutMove(current.card, from, space, root, monitor) : null;
      const frame = next?.shifts.get(current.card.id)?.to ?? (root !== null ? tileFrames(root, tileArea(monitor)).get(current.card.id) : undefined);
      const cue = frame ?? tileFrames(targetTree, tileArea(monitor)).get(hit.targetId) ?? tileArea(monitor);
      return { space, candidate: { frame: cue, visual: dragVisual(cursor, gesture), guideX: null, guideY: null },
        tile: { hit, problem: next && frame ? '' : root === null ? 'This tile cannot be split again.' : 'A window does not fit in the tile.' }, layout: next?.layout, shifts: next?.shifts };
    }
    // A window that leaves its tile gets back the size it had before it took the tile.
    const frame = sourceTiled ? this.floatFrame(current.card.floatFrame ?? gesture.card.frame, monitor) : current.card.canResize ? fitToWorkArea(gesture.card.frame, monitor) : gesture.card.frame;
    const grab = { x: gesture.grab.x * frame.width / gesture.card.frame.width, y: gesture.grab.y * frame.height / gesture.card.frame.height };
    const neighbors = space.cards.filter(card => card.id !== gesture.card.id && card.canPlace).map(card => card.frame);
    const candidate = moveCandidate(frame, monitor, cellRect, cursor, grab, neighbors, this.state!.snap);
    if (!candidate) return null;
    if (!from.tilePreview && !space.tilePreview) return { space, candidate };
    const root = from === space ? removeTile(targetTree, current.card.id) : targetTree;
    const next = this.layoutMove(current.card, from, space, root, monitor, candidate.frame);
    return next ? { space, candidate, layout: next.layout, shifts: next.shifts } : null;
  }

  // A drop in strict tiles always takes a tile. The target must stay the same for the settle time before the preview moves to it, so a fast sweep over tiles does not shake the layout.
  // On release the drop goes where the pointer is, also when the preview did not catch up yet.
  private strictCandidate(event: PointerEvent, gesture: Gesture, card: WindowCard, from: Space, space: Space, cellRect: Rect, monitor: Monitor): Target | null {
    const original = space.tilePreview?.root ?? '';
    const area = tileArea(monitor);
    const collapsed = removeTile(original, card.id);
    const raw = strictHit(collapsed, monitor, cellRect, point(event));
    if (!raw) return null;
    let hit = raw;
    if (event.type === 'pointermove' && gesture.shown !== undefined && !sameHit(raw, gesture.shown)) {
      if (!sameHit(raw, gesture.waiting)) {
        gesture.waiting = raw;
        clearTimeout(gesture.waitTimer);
        gesture.waitTimer = setTimeout(() => {
          if (this.gesture !== gesture || !gesture.lastMove) return;
          gesture.shown = gesture.waiting;
          this.pointerMove(gesture.lastMove);
        }, settleMs);
      }
      if (gesture.shown) hit = gesture.shown;
    } else if (event.type === 'pointermove') {
      gesture.shown = raw;
      gesture.waiting = null;
      clearTimeout(gesture.waitTimer);
    }
    const cue: TileHover['hit'] = hit.kind === 'tile' ? { targetId: hit.targetId, edge: hit.edge } : { targetId: '', edge: hit.kind === 'frame' ? hit.edge : 'center' };
    const visual = dragVisual(point(event), gesture);
    if (!card.canResize) return { space, candidate: { frame: area, visual, guideX: null, guideY: null }, tile: { hit: cue, problem: 'This window cannot be resized, so it cannot take a tile.' } };
    const root = strictDock(original, card.id, hit, area, this.preferredSize(card, gesture));
    const next = root !== null ? this.layoutMove(card, from, space, root, monitor) : null;
    const frame = next?.shifts.get(card.id)?.to ?? (root !== null ? tileFrames(root, area).get(card.id) : undefined);
    return { space, candidate: { frame: frame ?? area, visual, guideX: null, guideY: null },
      tile: { hit: cue, problem: next && frame ? '' : root === null ? 'This tile cannot be split again.' : 'A window does not fit in the tile.' }, layout: next?.layout, shifts: next?.shifts };
  }

  // The size a window wants in a tile: its size before the drag, or its normal size when it is maximized.
  private preferredSize(card: WindowCard, gesture?: Gesture) {
    const frame = card.maximized ? card.normalFrame ?? card.frame : card.floatFrame ?? gesture?.card.frame ?? card.frame;
    return { width: frame.width, height: frame.height };
  }

  private floatFrame(frame: Rect, monitor: Monitor): Rect {
    return { ...frame, width: Math.min(frame.width, Math.max(160, Math.floor(monitor.workWidth * .64))),
      height: Math.min(frame.height, Math.max(64, Math.floor(monitor.workHeight * .72))) };
  }

  private tileUpdate(space: Space, root: TileRoot) { return { workspaceId: space.id, enabled: true, root, mode: space.tilePreview?.mode ?? 'overlap' }; }
  private strict(space: Space) { return space.tilePreview?.mode === 'strict'; }

  private tileShifts(space: Space, root: TileRoot, monitor: Monitor, incoming?: WindowCard): FrameShift | null {
    const cards = new Map(space.cards.map(card => [card.id, card]));
    if (incoming) cards.set(incoming.id, incoming);
    const shifts: FrameShift = new Map();
    for (const [runtimeId, frame] of tileFrames(root, tileArea(monitor))) {
      const card = cards.get(runtimeId);
      // Only the incoming card may be maximized: the host restores it before it takes the tile.
      if (!card?.canPlace || !card.canResize || (card.maximized && card.id !== incoming?.id) || frame.width < Math.min(160, card.frame.width) || frame.height < Math.min(64, card.frame.height)) return null;
      if (!equalRect(card.frame, frame)) shifts.set(runtimeId, { from: card.frame, to: frame });
    }
    return shifts;
  }

  private layoutMove(card: WindowCard, from: Space, target: Space, root: TileRoot, monitor: Monitor, floating?: Rect) {
    const updates: SplitEdit['updates'] = [];
    const shifts: FrameShift = new Map();
    if (from !== target && from.tilePreview) {
      const source = removeTile(from.tilePreview.root, card.id);
      const sourceShifts = this.tileShifts(from, source, monitor);
      if (!sourceShifts) return null;
      updates.push(this.tileUpdate(from, source));
      for (const [runtimeId, shift] of sourceShifts) shifts.set(runtimeId, shift);
    }
    if (target.tilePreview) {
      const targetShifts = this.tileShifts(target, root, monitor, card);
      if (!targetShifts) return null;
      updates.push(this.tileUpdate(target, root));
      for (const [runtimeId, shift] of targetShifts) shifts.set(runtimeId, shift);
    }
    const move = { runtimeRecordId: card.id, workspaceId: target.id, ...(floating ? { placement: { monitorKey: monitor.key, ...floating } } : {}) };
    const layout: SplitEdit = { updates, ...(floating || from !== target ? { move } : {}) };
    return { layout, shifts };
  }

  private dragGhost(gesture: Gesture, cursor: Point, target: Target | null, pending: boolean): Ghost {
    const candidate = target?.candidate || { frame: gesture.card.frame, visual: gesture.bounds, guideX: null, guideY: null };
    const visual = gesture.kind === 'move' ? dragVisual(cursor, gesture) : candidate.visual;
    const landing = target && !target.tile && gesture.kind === 'move' ? candidate.visual : undefined;
    return { kind: gesture.kind, card: gesture.card, workspaceId: target?.space.id || '', candidate: { ...candidate, visual }, pending, tile: target?.tile, landing, shifts: target?.shifts };
  }

  private dividerIsCurrent(gesture: DividerGesture) {
    const state = this.state;
    const space = state?.spaces.find(item => item.id === gesture.workspaceId);
    return !!(state?.open && state.tileEditingEnabled && state.switching && state.session === gesture.session && state.monitor?.key === gesture.monitorKey &&
      space?.tilePreview && JSON.stringify(space.tilePreview.root) === gesture.rootKey);
  }

  dividerDown = (event: PointerEvent, workspaceId: string, divider: TileDivider) => {
    const state = this.state;
    const space = state?.spaces.find(item => item.id === workspaceId);
    const element = event.currentTarget;
    if (!event.isPrimary || event.button !== 0 || !state?.tileEditingEnabled || !state.monitor || !space?.tilePreview || !this.available() ||
      this.gesture || this.dividerGesture || !(element instanceof HTMLElement)) return;
    const cell = element.closest<HTMLElement>('[data-cell]');
    if (!cell) return;
    event.preventDefault();
    if (this.drop) this.clearDrop();
    const bounds = element.getBoundingClientRect();
    const grabOffset = divider.axis === 'x' ? event.clientX - bounds.left - bounds.width / 2 : event.clientY - bounds.top - bounds.height / 2;
    const root = space.tilePreview.root;
    this.dividerGesture = { pointerId: event.pointerId, session: state.session, monitorKey: state.monitor.key, workspaceId, root, rootKey: JSON.stringify(root), divider, element, cell, grabOffset };
    this.dividerPreview = { workspaceId, root, share: divider.share, shifts: new Map() };
    try { element.setPointerCapture(event.pointerId); } catch { /* The pointer can already be released. */ }
    this.render();
  };

  private moveDivider(event: PointerEvent, gesture: DividerGesture) {
    const monitor = this.state?.monitor;
    const space = this.state?.spaces.find(item => item.id === gesture.workspaceId);
    if (!monitor || !space || !this.dividerIsCurrent(gesture)) return false;
    const cell = gesture.cell.getBoundingClientRect();
    if (!cell.width || !cell.height) return false;
    const { axis, bounds, path } = gesture.divider;
    const screenPoint = axis === 'x' ? monitor.left + (event.clientX - gesture.grabOffset - cell.left) * monitor.width / cell.width
      : monitor.top + (event.clientY - gesture.grabOffset - cell.top) * monitor.height / cell.height;
    const priorPixel = (axis === 'x' ? bounds.left + Math.floor(bounds.width * gesture.divider.share / 1000) : bounds.top + Math.floor(bounds.height * gesture.divider.share / 1000));
    // The divider stops where a tile reaches its minimum size. The dividers beyond that tile are pushed and keep their place on screen otherwise.
    const root = Math.round(screenPoint) === priorPixel ? gesture.root : moveSeam(gesture.root, tileArea(monitor), path, screenPoint);
    const shifts = root !== null ? this.tileShifts(space, root, monitor) : null;
    if (root !== null && shifts) this.dividerPreview = { workspaceId: space.id, root, share: JSON.stringify(root) === gesture.rootKey ? gesture.divider.share : -1, shifts };
    this.render();
    return true;
  }

  // A double-click on a divider gives the tiles on both sides the same size.
  evenDivider = (workspaceId: string, divider: TileDivider) => {
    const state = this.state;
    const space = state?.spaces.find(item => item.id === workspaceId);
    if (!state?.tileEditingEnabled || !state.monitor || !space?.tilePreview || !this.available() || this.gesture || this.dividerGesture) return;
    const root = evenSeam(space.tilePreview.root, tileArea(state.monitor), divider.path);
    if (root === null || JSON.stringify(root) === JSON.stringify(space.tilePreview.root) || !this.tileShifts(space, root, state.monitor)) return;
    this.log('EVEN ' + workspaceId + ' | ' + divider.path);
    void this.send({ name: 'StageWorkspaceLayout', payload: { ...this.envelope(), overviewSessionId: state.session, monitorKey: state.monitor.key, updates: [this.tileUpdate(space, root)] } });
  };

  private releaseDivider() {
    const gesture = this.dividerGesture;
    this.dividerGesture = null;
    if (gesture) {
      gesture.element.style.cursor = '';
      try { gesture.element.releasePointerCapture(gesture.pointerId); } catch { /* The pointer can already be released. */ }
    }
  }

  // The card tooltip adds the reason when the resize gesture is on and the card cannot be resized here.
  cardTitle(card: WindowCard, space: Space) {
    const blocked = this.state && this.state.resizeGesture !== 'off' ? resizeBlock(card, this.canResizeIn(space, card.id)) : '';
    return blocked ? card.title + '\n' + blocked : card.title;
  }

  pointerMove = (event: PointerEvent) => {
    const divider = this.dividerGesture;
    if (divider?.pointerId === event.pointerId) {
      if (!(event.buttons & 1) || !this.moveDivider(event, divider)) this.cancel();
      return;
    }
    const gesture = this.gesture;
    if (!gesture || gesture.released || event.pointerId !== gesture.pointerId) return;
    if (!(event.buttons & (gesture.kind === 'resize' ? 2 : 1))) { this.cancel(); return; }
    if (!gesture.moved && Math.hypot(event.clientX - gesture.start.x, event.clientY - gesture.start.y) < threshold) return;
    if (!gesture.moved) {
      this.log('START ' + gesture.kind + ' | ' + gesture.card.id + ' | ' + gesture.source.id);
      // The picture of an earlier drop that still waits for its reply makes room for this one.
      if (this.drop) this.clearDrop();
    }
    gesture.moved = true;
    gesture.lastMove = event;
    const target = this.candidate(event, gesture);
    if (target || gesture.kind === 'move') {
      this.ghost = this.dragGhost(gesture, point(event), target, false);
      // Show why the drop would fail while the pointer is still down, not only after release.
      if (!target) this.ghost = { ...this.ghost, problem: this.noTargetReason(event, gesture) };
    }
    this.render();
  };

  private release() {
    const gesture = this.gesture;
    this.gesture = null;
    if (gesture) {
      clearTimeout(gesture.waitTimer);
      try { gesture.element.releasePointerCapture(gesture.pointerId); } catch { /* The pointer can already be released. */ }
    }
  }

  cancel = (reason = '') => {
    if (this.dividerGesture) {
      this.releaseDivider();
      this.dividerPreview = null;
      if (reason) { this.localError = reason; this.log('CANCEL divider | ' + reason); this.refused('divider', reason); }
      this.render();
      return;
    }
    const gesture = this.gesture;
    if (!gesture) {
      if (this.drop && !this.dropIsPending()) { this.clearDrop(); this.render(); }
      return;
    }
    this.release();
    if (!this.drop) this.ghost = null;
    if (reason) { this.localError = reason; this.log('CANCEL ' + gesture.kind + ' | ' + reason); this.refused(gesture.kind, reason, gesture.card.id); this.showNotice(reason); }
    this.render();
  };

  private returnGhost(gesture: Gesture, reason = '', cursor?: Point) {
    const ghost = this.ghost;
    if (!ghost || !this.sourceIsCurrent(gesture) || reducedMotion()) { this.cancel(reason); return; }
    const visual = cursor && gesture.kind === 'move' ? dragVisual(cursor, gesture) : ghost.candidate.visual;
    this.ghost = { ...ghost, workspaceId: '', candidate: { ...ghost.candidate, visual }, pending: true, tile: undefined, landing: undefined, shifts: undefined };
    this.drop = { session: gesture.session };
    this.release();
    if (reason) { this.localError = reason; this.log('CANCEL ' + gesture.kind + ' | ' + reason); this.refused(gesture.kind, reason, gesture.card.id); this.showNotice(reason, cursor ?? this.lastCursor); }
    this.render();
  }

  pointerCancel = (event: PointerEvent) => { if (this.gesture?.released) return; if (this.gesture?.pointerId === event.pointerId || this.dividerGesture?.pointerId === event.pointerId) this.cancel(); };

  restoreWindow(runtimeId: string) {
    const current = this.findCard(runtimeId);
    const monitor = this.state?.monitor;
    if (!this.available() || !this.state || !monitor || !current?.card.maximized || !current.card.canResize || !current.card.normalFrame || !this.canResizeIn(current.space, runtimeId)) return;
    const area = tileArea(monitor);
    const normal = current.card.normalFrame;
    const width = Math.min(normal.width, area.width);
    const height = Math.min(normal.height, area.height);
    const left = Math.max(area.left, Math.min(normal.left, area.left + area.width - width));
    const top = Math.max(area.top, Math.min(normal.top, area.top + area.height - height));
    void this.send({ name: 'ResizeWorkspaceWindow', payload: { ...this.envelope(), overviewSessionId: this.state.session, runtimeRecordId: runtimeId, workspaceId: current.space.id,
      resize: { monitorKey: monitor.key, left, top, width, height, expected: current.card.frame } } });
  }

  pointerUp = (event: PointerEvent) => {
    const divider = this.dividerGesture;
    if (divider?.pointerId === event.pointerId) {
      if (!this.available() || !this.moveDivider(event, divider)) { this.cancel(); return; }
      const preview = this.dividerPreview;
      if (!preview || JSON.stringify(preview.root) === divider.rootKey) { this.cancel(); return; }
      this.releaseDivider();
      const envelope = this.envelope();
      this.dividerPreview = { ...preview, requestId: envelope.requestId };
      this.log('DIVIDE ' + divider.workspaceId + ' | ' + divider.divider.path);
      const space = this.state?.spaces.find(item => item.id === divider.workspaceId);
      void this.send({ name: 'StageWorkspaceLayout', payload: { ...envelope, overviewSessionId: divider.session, monitorKey: divider.monitorKey,
        updates: [{ workspaceId: divider.workspaceId, enabled: true, root: preview.root, mode: space?.tilePreview?.mode ?? 'overlap' }] } });
      return;
    }
    const gesture = this.gesture;
    if (!gesture || gesture.released || event.pointerId !== gesture.pointerId) return;
    const moved = gesture.moved || Math.hypot(event.clientX - gesture.start.x, event.clientY - gesture.start.y) >= threshold;
    if (!moved) { this.cancel(); if (gesture.kind === 'move') this.focusWindow(gesture.card.id); return; }
    const cursor = point(event);
    this.lastCursor = cursor;
    gesture.moved = true;
    gesture.released = true;
    this.whenReady(() => { if (this.gesture === gesture) this.finishDrop(event, gesture, cursor); },
      () => { if (this.gesture === gesture) this.returnGhost(gesture, this.blockReason() || 'The window action is unavailable.', cursor); });
  };

  private finishDrop(event: PointerEvent, gesture: Gesture, cursor: Point) {
    if (!this.state?.monitor) { this.returnGhost(gesture, 'The window action is unavailable.', cursor); return; }
    if (gesture.kind === 'resize' && !matchesResizeGesture(this.state.resizeGesture, event)) { this.returnGhost(gesture); return; }
    const target = this.candidate(event, gesture);
    if (!target) {
      this.returnGhost(gesture, this.noTargetReason(event, gesture), cursor);
      return;
    }
    if (target.tile?.problem) { this.returnGhost(gesture, target.tile.problem, cursor); return; }
    if (target.space.id === gesture.source.id && equalRect(target.candidate.frame, gesture.card.frame) && !target.shifts?.size &&
      (!target.layout || target.layout.updates.every(update => JSON.stringify(update.root) === JSON.stringify(gesture.source.tilePreview?.root ?? '')))) {
      this.returnGhost(gesture, '', cursor); return;
    }
    const frame = { monitorKey: this.state.monitor.key, ...target.candidate.frame };
    const scope = { ...this.envelope(), overviewSessionId: gesture.session, runtimeRecordId: gesture.card.id, workspaceId: target.space.id };
    const request: Command = target.layout
      ? { name: 'StageWorkspaceLayout', payload: { requestId: scope.requestId, basedOnRevision: scope.basedOnRevision, overviewSessionId: scope.overviewSessionId,
        monitorKey: frame.monitorKey, ...target.layout } }
      : gesture.kind === 'resize'
      ? { name: 'ResizeWorkspaceWindow', payload: { ...scope, resize: { ...frame, expected: gesture.card.frame } } }
      : { name: 'MoveWorkspaceWindow', payload: { ...scope, placement: frame } };
    this.ghost = this.dragGhost(gesture, cursor, target, true);
    this.drop = { requestId: scope.requestId, session: gesture.session };
    this.release();
    this.log('DROP ' + (target.tile ? 'tile ' + target.tile.hit.edge : target.layout ? 'float' : gesture.kind) + ' | ' + gesture.card.id + ' | ' + target.space.id + ' | ' + [frame.left, frame.top, frame.width, frame.height].join(','));
    void this.send(request);
  }

  private dropIsPending() { return !!this.drop?.requestId && !this.drop.animation; }

  private clearDrop() {
    const drop = this.drop;
    this.drop = null;
    this.ghost = null;
    // Keep the last frame until Svelte reveals the authoritative card.
    if (drop?.animation) this.finishedMotion = drop.animation;
  }

  private settleDrop() {
    const drop = this.drop;
    const ghost = this.ghost;
    if (!drop || (drop.requestId && !drop.response) || !ghost || !this.state?.open || drop.session !== this.state.session) return;
    const current = this.findCard(ghost.card.id);
    if (!current) { this.clearDrop(); this.render(); return; }
    if (drop.response?.ok && this.state.modelRevision <= drop.response.modelRevision &&
      (current.space.id !== ghost.workspaceId || !drop.response.state && !equalRect(current.card.frame, ghost.candidate.frame))) return;
    const card = document.querySelector<HTMLElement>('[data-runtime-record-id="' + id(ghost.card.id) + '"]');
    const image = document.querySelector<HTMLElement>('[data-ghost]');
    const bounds = card?.getBoundingClientRect();
    const start = ghost.candidate.visual;
    if (!bounds || !image?.animate || reducedMotion() ||
      ['left', 'top', 'width', 'height'].every(field => Math.abs(bounds[field as keyof Rect] - start[field as keyof Rect]) < .75)) {
      this.clearDrop(); this.render(); return;
    }
    const motion = `translate3d(${bounds.left - start.left}px, ${bounds.top - start.top}px, 0) scale(${bounds.width / start.width}, ${bounds.height / start.height})`;
    drop.animation = image.animate([{ transform: 'none' }, { transform: motion }], { duration: drop.response?.ok ? 190 : 165, easing: 'cubic-bezier(.16, .86, .28, 1)', fill: 'forwards' });
    const finish = () => { if (this.drop === drop) { this.clearDrop(); this.render(); } };
    void drop.animation.finished.then(finish, finish);
    this.render();
  }
}
