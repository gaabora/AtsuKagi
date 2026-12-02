import { equalRect, matchesResizeGesture, moveCandidate, nearestEdges, resizeCandidate, type Candidate, type Edges, type Point, type Rect } from './geometry';
import { directions, id, natural, packet, parseActivity, parseReply, parseSnapshot, slots, text, isMode, type Activity, type Command, type Input, type Reply, type Slot, type Snapshot, type Space, type WindowCard } from './protocol';
import { decodeImage, Thumbnails } from './thumbnails';

type Transport = (command: Command) => Promise<unknown>;
type JournalRow = { at: number; line: string };
type Gesture = {
  kind: 'move' | 'resize'; pointerId: number; card: WindowCard; source: Space; session: number; element: HTMLElement;
  start: Point; grab: Point; bounds: Rect; edges: Edges; moved: boolean;
};
type Ghost = { kind: 'move' | 'resize'; card: WindowCard; workspaceId: string; candidate: Candidate; pending: boolean };
type Drop = { requestId: string; session: number; response?: Reply; animation?: Animation };
type View = {
  state: Snapshot | null; selected: Slot; selectedWindow: string; available: boolean; message: string; ghost: Ghost | null;
  thumbnails: Map<string, HTMLImageElement>; journal: JournalRow[];
};
const threshold = 5;
const point = (event: PointerEvent): Point => ({ x: event.clientX, y: event.clientY });
const displayTime = (at: number) => new Date(at).toLocaleTimeString();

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
  private ghost: Ghost | null = null;
  private drop: Drop | null = null;
  private journal: JournalRow[] = [];
  private diagnosticSequence = 0;
  private scheduled = false;
  private settling = false;
  private listeners = new Set<(value: View) => void>();
  private thumbs = new Thumbnails(decodeImage, () => this.render());

  constructor(private readonly transport: Transport) {}

  subscribe = (listener: (value: View) => void) => {
    this.listeners.add(listener);
    listener(this.view());
    return () => this.listeners.delete(listener);
  };

  private view(): View {
    return { state: this.state, selected: this.selected, selectedWindow: this.selectedWindow, available: this.available(),
      message: !this.state?.switching || !this.activity?.switching ? this.state?.error || this.blockReason() : this.localError || this.state.error || this.blockReason(),
      ghost: this.ghost, thumbnails: this.thumbs.displayed(), journal: this.journal };
  }

  private render() {
    if (this.scheduled) return;
    this.scheduled = true;
    requestAnimationFrame(() => {
      this.scheduled = false;
      const view = this.view();
      for (const listener of this.listeners) listener(view);
      if (this.drop?.response && !this.drop.animation && !this.settling) {
        this.settling = true;
        // Svelte flushes keyed nodes before measuring the authoritative card.
        queueMicrotask(() => { this.settling = false; this.settleDrop(); });
      }
    });
  }

  private blockReason() {
    if (!this.state?.open) return 'Loading workspaces…';
    if (!this.state.switching || this.activity?.switching === false) return 'Workspace switching is stopped. Restore the windows or reload the app.';
    if (!this.activity || this.activity.busy || this.request || this.drop) return 'Wait for the current workspace action to finish.';
    return '';
  }

  private available() { return !!this.state?.open && this.state.switching && !!this.activity?.switching && !this.activity.busy && !this.request && !this.drop; }

  receiveState = (value: unknown) => {
    const state = parseSnapshot(value);
    if (!state) return false;
    this.applyState(state);
    return true;
  };

  private applyState(state: Snapshot) {
    const previous = this.state;
    if (previous && state.modelRevision < previous.modelRevision) return;
    const newSession = previous?.session !== state.session;
    this.state = state;
    this.thumbs.update(state);
    if (newSession || !state.open) {
      this.cancel();
      this.clearDrop();
      this.request = null;
      this.selected = state.spaces.find(space => space.id === state.activeSpace)?.slot || 'n';
      this.selectedWindow = '';
      this.localError = '';
    } else {
      if (this.gesture && !this.sourceIsCurrent(this.gesture)) this.cancel('The source window changed. Try again.');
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

  private async send(request: Command) {
    const read = request.name === 'GetWorkspaceOverviewState';
    const staging = request.name === 'MoveWorkspaceWindow' || request.name === 'ResizeWorkspaceWindow';
    const applying = (this.state?.draftCount ?? 0) > 0 && (request.name === 'SwitchWorkspace' || request.name === 'FocusWorkspaceWindow' || request.name === 'CloseWorkspaceOverview');
    if (!read) {
      if (this.request) return;
      this.request = request;
      this.localError = '';
    }
    const started = performance.now();
    this.log('SENT ' + request.name + ' | ' + request.payload.requestId);
    let response: Reply;
    try {
      const raw = await this.transport(request);
      const reply = parseReply(raw, request);
      if (!reply) throw new Error('Invalid response');
      response = reply;
    } catch {
      response = { requestId: request.payload.requestId, modelRevision: this.state?.modelRevision ?? 0, ok: false, state: null, error: 'The overview command failed. Open the Journal for details.' };
    }
    const currentRequest = this.request === request;
    if (currentRequest) this.request = null;
    const currentState = response.modelRevision >= (this.state?.modelRevision ?? 0);
    if (currentState && (read || currentRequest) && response.state) this.applyState(response.state);
    if (this.drop?.requestId === response.requestId) this.drop.response = response;
    if (currentState && (read || currentRequest) && !response.ok) this.localError = response.error || 'The workspace command was rejected.';
    const result = response.ok ? (staging ? 'STAGED ' : applying ? 'APPLIED ' : 'ACCEPTED ') : 'REJECTED ';
    this.log(result + request.name + ' | ' + response.requestId + ' | ' + Math.round(performance.now() - started) + ' ms' + (response.error ? ' | ' + response.error : ''));
  }

  openSpace = (workspaceId: string) => {
    if (!this.available() || !this.state?.spaces.some(space => space.id === workspaceId)) return;
    void this.send({ name: 'SwitchWorkspace', payload: { ...this.envelope(), workspaceId } });
  };

  focusWindow = (runtimeRecordId: string) => {
    if (!this.available() || !this.findCard(runtimeRecordId)) return;
    void this.send({ name: 'FocusWorkspaceWindow', payload: { ...this.envelope(), runtimeRecordId } });
  };

  close = () => {
    if (!this.state?.open || this.request || this.drop) return;
    this.cancel();
    void this.send({ name: 'CloseWorkspaceOverview', payload: this.envelope() });
  };

  setThumbnailMode = (runtimeRecordId: string, thumbnailMode: unknown) => {
    if (!this.available() || !this.findCard(runtimeRecordId)?.card.thumbnailAppId || !isMode(thumbnailMode)) return;
    void this.send({ name: 'SetWorkspaceThumbnailMode', payload: { ...this.envelope(), runtimeRecordId, thumbnailMode } });
  };

  keyDown = (event: KeyboardEvent) => { if (this.state?.ownedCodes.includes(event.code)) event.preventDefault(); };
  input = (value: unknown, key: unknown = '') => {
    if (!this.state?.open || ![...directions, 'confirm', 'back'].some(action => action === value)) return false;
    const action = value as Input;
    const active = document.activeElement;
    if (action !== 'back' && active?.matches('select')) return true;
    if (this.gesture) {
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
    } else if (this.selectedWindow) {
      const cards = this.space(this.selected)?.cards || [];
      const selected = cards.find(card => card.id === this.selectedWindow);
      if (!selected) return true;
      let distance = Infinity;
      let closest = selected.id;
      for (const card of cards) {
        if (card === selected) continue;
        const horizontal = card.frame.left + card.frame.width / 2 - selected.frame.left - selected.frame.width / 2;
        const vertical = card.frame.top + card.frame.height / 2 - selected.frame.top - selected.frame.height / 2;
        if (action === 'north' && vertical >= 0 || action === 'south' && vertical <= 0 || action === 'west' && horizontal >= 0 || action === 'east' && horizontal <= 0) continue;
        const score = horizontal ** 2 + vertical ** 2;
        if (score < distance || score === distance && card.id < closest) { distance = score; closest = card.id; }
      }
      this.selectedWindow = closest;
    } else {
      const index = slots.indexOf(this.selected);
      const column = Math.max(0, Math.min(2, index % 3 + (action === 'west' ? -1 : action === 'east' ? 1 : 0)));
      const row = Math.max(0, Math.min(2, Math.floor(index / 3) + (action === 'north' ? -1 : action === 'south' ? 1 : 0)));
      this.selected = slots[row * 3 + column];
    }
    this.render();
    return true;
  };

  private sourceIsCurrent(gesture: Gesture) {
    const current = this.findCard(gesture.card.id);
    return !!this.state?.open && this.state.switching && this.state.session === gesture.session && current?.space.id === gesture.source.id;
  }

  private freeform(space: Space) { return !!this.state?.monitor && !space.tiledMonitorKeys.includes(this.state.monitor.key); }

  pointerDown = (event: PointerEvent, runtimeId: string) => {
    if (!event.isPrimary || this.gesture || !this.available() || !this.state?.monitor || !(event.currentTarget instanceof HTMLElement)) return;
    const current = this.findCard(runtimeId);
    if (!current) return;
    const { card, space } = current;
    const resize = matchesResizeGesture(this.state.resizeGesture, event);
    if (event.button !== 0 && (!resize || !card.canResize || !this.freeform(space))) return;
    event.preventDefault();
    const element = event.currentTarget;
    const bounds = element.getBoundingClientRect();
    const start = point(event);
    this.gesture = { kind: resize ? 'resize' : 'move', pointerId: event.pointerId, card, source: space, session: this.state.session, element, start,
      grab: { x: start.x - bounds.left, y: start.y - bounds.top }, bounds, edges: nearestEdges(bounds, start), moved: false };
    try { element.setPointerCapture(event.pointerId); } catch { /* The pointer can already be released. */ }
  };

  private candidate(event: PointerEvent, gesture: Gesture): { space: Space; candidate: Candidate } | null {
    const monitor = this.state?.monitor;
    const current = this.findCard(gesture.card.id);
    if (!monitor || !current || !this.sourceIsCurrent(gesture) || !this.freeform(current.space)) return null;
    const cursor = point(event);
    const cell = document.elementFromPoint(cursor.x, cursor.y)?.closest<HTMLElement>('[data-cell]');
    const space = this.state!.spaces.find(space => space.id === cell?.dataset.cell);
    if (!cell || !space || !this.freeform(space)) return null;
    const cellRect = cell.getBoundingClientRect();
    let candidate: Candidate | null;
    if (gesture.kind === 'resize') {
      if (!current.card.canResize || space.id !== current.space.id || !equalRect(current.card.frame, gesture.card.frame)) return null;
      candidate = resizeCandidate(gesture.card.frame, monitor, cellRect, { x: cursor.x - gesture.start.x, y: cursor.y - gesture.start.y }, gesture.edges);
    } else {
      if (!current.card.canPlace || current.card.frame.width !== gesture.card.frame.width || current.card.frame.height !== gesture.card.frame.height) return null;
      const neighbors = space.cards.filter(card => card.id !== gesture.card.id && card.canPlace).map(card => card.frame);
      candidate = moveCandidate(gesture.card.frame, monitor, cellRect, cursor, gesture.grab, neighbors, this.state!.snap);
    }
    return candidate ? { space, candidate } : null;
  }

  pointerMove = (event: PointerEvent) => {
    const gesture = this.gesture;
    if (!gesture || event.pointerId !== gesture.pointerId) return;
    if (!(event.buttons & (gesture.kind === 'resize' ? 2 : 1))) { this.cancel(); return; }
    if (!gesture.moved && Math.hypot(event.clientX - gesture.start.x, event.clientY - gesture.start.y) < threshold) return;
    if (!gesture.moved) this.log('START ' + gesture.kind + ' | ' + gesture.card.id + ' | ' + gesture.source.id);
    gesture.moved = true;
    const target = this.candidate(event, gesture);
    if (target) this.ghost = { kind: gesture.kind, card: gesture.card, workspaceId: target.space.id, candidate: target.candidate, pending: false };
    else if (gesture.kind === 'move' && gesture.card.canPlace && this.freeform(gesture.source)) {
      const visual = { left: event.clientX - gesture.grab.x, top: event.clientY - gesture.grab.y, width: gesture.bounds.width, height: gesture.bounds.height };
      this.ghost = { kind: gesture.kind, card: gesture.card, workspaceId: '', candidate: { frame: gesture.card.frame, visual, guideX: null, guideY: null }, pending: false };
    }
    this.render();
  };

  private release() {
    const gesture = this.gesture;
    this.gesture = null;
    if (gesture) {
      try { gesture.element.releasePointerCapture(gesture.pointerId); } catch { /* The pointer can already be released. */ }
    }
  }

  cancel = (reason = '') => {
    const gesture = this.gesture;
    if (!gesture) return;
    this.release();
    if (!this.drop) this.ghost = null;
    if (reason) { this.localError = reason; this.log('CANCEL ' + gesture.kind + ' | ' + reason); }
    this.render();
  };

  pointerCancel = (event: PointerEvent) => { if (this.gesture?.pointerId === event.pointerId) this.cancel(); };

  pointerUp = (event: PointerEvent) => {
    const gesture = this.gesture;
    if (!gesture || event.pointerId !== gesture.pointerId) return;
    const moved = gesture.moved || Math.hypot(event.clientX - gesture.start.x, event.clientY - gesture.start.y) >= threshold;
    if (!moved) { this.cancel(); if (gesture.kind === 'move') this.focusWindow(gesture.card.id); return; }
    if (!this.available() || !this.state?.monitor) { this.cancel(this.blockReason() || 'The window action is unavailable.'); return; }
    if (gesture.kind === 'resize' && !matchesResizeGesture(this.state.resizeGesture, event)) { this.cancel(); return; }
    const target = this.candidate(event, gesture);
    if (!target) { this.cancel('Drop the window in a reachable freeform workspace position.'); return; }
    if (target.space.id === gesture.source.id && equalRect(target.candidate.frame, gesture.card.frame)) { this.cancel(); return; }
    const frame = { monitorKey: this.state.monitor.key, ...target.candidate.frame };
    const scope = { ...this.envelope(), overviewSessionId: gesture.session, runtimeRecordId: gesture.card.id, workspaceId: target.space.id };
    const request: Command = gesture.kind === 'resize'
      ? { name: 'ResizeWorkspaceWindow', payload: { ...scope, resize: { ...frame, expected: gesture.card.frame } } }
      : { name: 'MoveWorkspaceWindow', payload: { ...scope, placement: frame } };
    this.ghost = { kind: gesture.kind, card: gesture.card, workspaceId: target.space.id, candidate: target.candidate, pending: true };
    this.drop = { requestId: scope.requestId, session: gesture.session };
    this.release();
    this.log('DROP ' + gesture.kind + ' | ' + gesture.card.id + ' | ' + target.space.id + ' | ' + [frame.left, frame.top, frame.width, frame.height].join(','));
    void this.send(request);
  };

  private clearDrop() {
    const drop = this.drop;
    this.drop = null;
    this.ghost = null;
    drop?.animation?.cancel();
  }

  private settleDrop() {
    const drop = this.drop;
    const ghost = this.ghost;
    if (!drop?.response || !ghost || !this.state?.open || drop.session !== this.state.session) return;
    const current = this.findCard(ghost.card.id);
    if (!current) { this.clearDrop(); this.render(); return; }
    if (drop.response.ok && this.state.modelRevision <= drop.response.modelRevision &&
      (current.space.id !== ghost.workspaceId || !drop.response.state && !equalRect(current.card.frame, ghost.candidate.frame))) return;
    const card = document.querySelector<HTMLElement>('[data-runtime-record-id="' + id(ghost.card.id) + '"]');
    const image = document.querySelector<HTMLElement>('[data-ghost]');
    const bounds = card?.getBoundingClientRect();
    const start = ghost.candidate.visual;
    if (!bounds || !image?.animate || matchMedia('(prefers-reduced-motion: reduce)').matches ||
      ['left', 'top', 'width', 'height'].every(field => Math.abs(bounds[field as keyof Rect] - start[field as keyof Rect]) < .75)) {
      this.clearDrop(); this.render(); return;
    }
    const offset = 'translate(' + (bounds.left - start.left) + 'px, ' + (bounds.top - start.top) + 'px)';
    drop.animation = image.animate([{ transform: 'none' }, { transform: offset + ' scale(' + bounds.width / start.width + ', ' + bounds.height / start.height + ')' }], { duration: 150, easing: 'ease-out', fill: 'forwards' });
    void drop.animation.finished.then(() => { if (this.drop === drop) { this.clearDrop(); this.render(); } }, () => {});
  }
}
