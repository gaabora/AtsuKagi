function startOverview(root) {
  'use strict';

  const SLOT_GRID = ['nw', 'n', 'ne', 'w', 'center', 'e', 'sw', 's', 'se'];
  const SLOT_DETAILS = {
    n: { badge: '⬆️', color: '#49A84A', label: 'Top' },
    ne: { badge: '↗️', color: '#8DA63E', label: 'Top Right' },
    e: { badge: '➡️', color: '#D48A33', label: 'Right' },
    se: { badge: '↘️', color: '#D25B42', label: 'Bottom Right' },
    s: { badge: '⬇️', color: '#C84C61', label: 'Bottom' },
    sw: { badge: '↙️', color: '#8556B4', label: 'Bottom Left' },
    w: { badge: '⬅️', color: '#3D70C4', label: 'Left' },
    nw: { badge: '↖️', color: '#3F97A2', label: 'Top Left' }
  };
  const COMMANDS = new Set(['GetWorkspaceOverviewState', 'SwitchWorkspace', 'FocusWorkspaceWindow', 'MoveWorkspaceWindow', 'CloseWorkspaceOverview', 'SetWorkspaceThumbnailMode']);
  const WINDOW_COMMANDS = new Set(['SwitchWorkspace', 'FocusWorkspaceWindow', 'MoveWorkspaceWindow', 'SetWorkspaceThumbnailMode']);
  const THUMBNAIL_MODES = new Set(['resize', 'off', 'slow']);

  function validRect(rectangle) {
    return rectangle && ['left', 'top', 'width', 'height'].every(field => Number.isFinite(rectangle[field])) && rectangle.width > 0 && rectangle.height > 0;
  }

  function intersects(rectangle, monitor) {
    return validRect(rectangle) && validRect(monitor) && rectangle.left < monitor.left + monitor.width && rectangle.left + rectangle.width > monitor.left && rectangle.top < monitor.top + monitor.height && rectangle.top + rectangle.height > monitor.top;
  }

  function projectScreen(state) {
    const monitor = Object.hasOwn(state, 'previewMonitor') ? state.previewMonitor : state.monitors.find(candidate => candidate.primary && validRect(candidate)) || state.monitors.find(validRect);
    return { ...state, previewMonitor: monitor || null, workspaces: state.workspaces.map(workspace => {
      const windows = workspace.windows.filter(windowRecord => intersects(windowRecord.geometry, monitor));
      return { ...workspace, windows, windowCount: windows.length };
    }) };
  }

  function rectPercent(rectangle, bounds) {
    if (!validRect(rectangle) || !validRect(bounds)) return null;
    return {
      left: (rectangle.left - bounds.left) / bounds.width * 100,
      top: (rectangle.top - bounds.top) / bounds.height * 100,
      width: rectangle.width / bounds.width * 100,
      height: rectangle.height / bounds.height * 100
    };
  }

  function nextSlot(slot, direction) {
    const position = Math.max(0, SLOT_GRID.indexOf(slot));
    const column = position % 3;
    const row = Math.floor(position / 3);
    const offsets = { north: [0, -1], south: [0, 1], west: [-1, 0], east: [1, 0] };
    if (!offsets[direction]) return slot;
    const [columnOffset, rowOffset] = offsets[direction];
    const nextColumn = Math.min(2, Math.max(0, column + columnOffset));
    const nextRow = Math.min(2, Math.max(0, row + rowOffset));
    return SLOT_GRID[nextRow * 3 + nextColumn];
  }

  function nearestWindow(windows, currentId, direction) {
    const current = windows.find(windowRecord => windowRecord.runtimeRecordId === currentId);
    if (!current || !validRect(current.geometry)) return windows[0]?.runtimeRecordId || '';
    const currentCenter = { left: current.geometry.left + current.geometry.width / 2, top: current.geometry.top + current.geometry.height / 2 };
    let bestId = currentId;
    let bestDistance = Infinity;
    for (const windowRecord of windows) {
      if (windowRecord.runtimeRecordId === currentId || !validRect(windowRecord.geometry)) continue;
      const horizontal = windowRecord.geometry.left + windowRecord.geometry.width / 2 - currentCenter.left;
      const vertical = windowRecord.geometry.top + windowRecord.geometry.height / 2 - currentCenter.top;
      if ((direction === 'north' && vertical >= 0) || (direction === 'south' && vertical <= 0) || (direction === 'west' && horizontal >= 0) || (direction === 'east' && horizontal <= 0)) continue;
      if (!['north', 'south', 'west', 'east'].includes(direction)) continue;
      const distance = horizontal * horizontal + vertical * vertical;
      if (distance < bestDistance || (distance === bestDistance && windowRecord.runtimeRecordId < bestId)) {
        bestDistance = distance;
        bestId = windowRecord.runtimeRecordId;
      }
    }
    return bestId;
  }

  function safeColor(color, fallback = '#526D8B') {
    return typeof color === 'string' && /^#?[a-f\d]{6}$/i.test(color) ? '#' + color.replace(/^#/, '') : fallback;
  }

  function textColor(color) {
    const normalized = safeColor(color).slice(1);
    const channels = [0, 2, 4].map(offset => parseInt(normalized.slice(offset, offset + 2), 16));
    return (channels[0] * 299 + channels[1] * 587 + channels[2] * 114) / 1000 > 155 ? '#101820' : '#ffffff';
  }

  function safeIcon(icon) {
    return typeof icon === 'string' && /^data:image\/(?:png|x-icon|vnd\.microsoft\.icon);base64,[a-z\d+/=\r\n]+$/i.test(icon) ? icon : '';
  }

  function safeThumbnail(uri) {
    return typeof uri === 'string' && uri.length <= 349551 && /^data:image\/jpeg;base64,\/9j\/[A-Za-z0-9+/]*={0,2}(?![\s\S])/.test(uri);
  }

  function workspaceHeading(workspace) {
    const details = SLOT_DETAILS[workspace.slot];
    const badge = workspace.badge || details.badge;
    return { name: workspace.label && workspace.label !== badge ? workspace.label : '', directionLabel: workspace.directionLabel || details.label };
  }

  class OverviewJournal {
    constructor(now = () => Date.now()) {
      this.now = now;
      this.entries = [];
      this.hostSequence = 0;
      this.dropped = 0;
      this.nextOrder = 1;
    }

    append(stage, details = {}, elapsedMs = 0, origin = 'UI', timeMs = this.now(), level = 'info') {
      const safeDetails = {};
      for (const [field, value] of Object.entries(details || {}).slice(0, 24)) {
        if (!/^[a-z][a-z\d]*$/i.test(field) || !['string', 'number', 'boolean'].includes(typeof value)) continue;
        safeDetails[field] = String(value).replace(/\s+/g, ' ').slice(0, 300);
      }
      const duration = Number(elapsedMs);
      const entry = { order: this.nextOrder++, timeMs, origin, stage: String(stage).replace(/\s+/g, ' ').slice(0, 80), details: safeDetails, elapsedMs: Number.isFinite(duration) && duration >= 0 ? Math.round(duration) : -1, level };
      this.entries.push(entry);
      this.entries.sort((first, second) => first.timeMs - second.timeMs || first.order - second.order);
      if (this.entries.length > 300) this.entries.splice(0, this.entries.length - 300);
      return entry;
    }

    receiveDiagnostics(snapshot) {
      if (!snapshot || !Number.isInteger(snapshot.sequence) || snapshot.sequence < this.hostSequence || !Array.isArray(snapshot.entries)) return false;
      const nowMs = this.now();
      const clockValid = Number.isFinite(snapshot.nowMs) && snapshot.nowMs >= 0;
      const previousSequence = this.hostSequence;
      const receivedSequences = new Set();
      let changed = false;
      for (const entry of snapshot.entries) {
        if (!entry || !Number.isInteger(entry.sequence) || entry.sequence <= previousSequence || entry.sequence > snapshot.sequence || receivedSequences.has(entry.sequence)) continue;
        receivedSequences.add(entry.sequence);
        const timeMs = clockValid && Number.isFinite(entry.timeMs) && entry.timeMs >= 0 && entry.timeMs <= snapshot.nowMs ? nowMs - snapshot.nowMs + entry.timeMs : nowMs;
        this.append(entry.stage, entry.details, entry.elapsedMs ?? -1, 'HOST', timeMs, entry.level);
        changed = true;
      }
      this.hostSequence = snapshot.sequence;
      if (Number.isInteger(snapshot.dropped) && snapshot.dropped >= 0 && snapshot.dropped !== this.dropped) {
        this.dropped = snapshot.dropped;
        changed = true;
      }
      return changed;
    }

    recordReply(request, reply, sourceWorkspaceId, elapsedMs, stateIgnored = false) {
      const actualWorkspace = reply.state?.workspaces?.find(workspace => workspace.windows.some(record => record.runtimeRecordId === request.payload.runtimeRecordId));
      const sourceWorkspace = reply.state?.workspaces?.find(workspace => workspace.id === sourceWorkspaceId);
      const destinationWorkspace = reply.state?.workspaces?.find(workspace => workspace.id === request.payload.workspaceId);
      const details = { requestId: request.payload.requestId, command: request.command, runtimeRecordId: request.payload.runtimeRecordId || '', sourceWorkspaceId, sourceSlot: sourceWorkspace?.slot?.toUpperCase() || '', destinationWorkspaceId: request.payload.workspaceId || '', destinationSlot: destinationWorkspace?.slot?.toUpperCase() || '', actualWorkspaceId: actualWorkspace?.id || '', actualSlot: actualWorkspace?.slot?.toUpperCase() || '', currentRevision: reply.state?.commandRevision ?? '', displayRevision: reply.modelRevision, stateResult: stateIgnored ? 'older state ignored by UI' : 'current reply' };
      if (!reply.ok) {
        this.append(stateIgnored ? 'OLDER REPLY' : 'REJECT', { ...details, result: 'rejected by host', errorCode: reply.error?.code || 'bridge-error', reason: reply.error?.message || 'The command failed' }, elapsedMs);
        return;
      }
      let confirmed = false;
      if (request.command === 'MoveWorkspaceWindow') confirmed = actualWorkspace?.id === request.payload.workspaceId;
      else if (request.command === 'SwitchWorkspace') confirmed = reply.state?.activeWorkspaceId === request.payload.workspaceId;
      else if (request.command === 'FocusWorkspaceWindow') confirmed = reply.state?.activeWindowRuntimeId === request.payload.runtimeRecordId;
      else if (request.command === 'CloseWorkspaceOverview') confirmed = !!reply.state && !reply.state.isOpen;
      else if (request.command === 'SetWorkspaceThumbnailMode') confirmed = actualWorkspace?.windows.some(record => record.runtimeRecordId === request.payload.runtimeRecordId && record.thumbnailMode === request.payload.thumbnailMode);
      else confirmed = !!reply.state;
      this.append(stateIgnored ? 'OLDER REPLY' : confirmed ? 'CONFIRMED' : 'REPLY', { ...details, result: confirmed ? 'confirmed by host state' : 'accepted; state not confirmed' }, elapsedMs);
    }

    clearView() {
      this.entries = [];
    }

    text() {
      return this.entries.map(entry => {
        const date = new Date(entry.timeMs);
        const time = [date.getHours(), date.getMinutes(), date.getSeconds()].map(value => String(value).padStart(2, '0')).join(':') + '.' + String(date.getMilliseconds()).padStart(3, '0');
        const details = Object.entries(entry.details).filter(([, value]) => value !== '').map(([field, value]) => field + '=' + value).join(' | ');
        const level = ['warn', 'warning', 'error'].includes(entry.level) ? ' ' + entry.level.toUpperCase() : '';
        return time + ' ' + entry.origin + level + ' ' + entry.stage + (details ? ' | ' + details : '') + ' | ' + (entry.elapsedMs < 0 ? '? ms' : entry.elapsedMs + ' ms');
      }).join('\n');
    }
  }

  async function copyJournalText(text, navigator, document) {
    try {
      if (navigator?.clipboard?.writeText) {
        await navigator.clipboard.writeText(text);
        return true;
      }
    } catch (error) { /* Use the local user-gesture fallback. */ }
    const focused = document.activeElement;
    const field = document.createElement('textarea');
    field.value = text;
    field.readOnly = true;
    field.style.position = 'fixed';
    field.style.opacity = '0';
    document.body.append(field);
    try {
      field.select();
      return !!document.execCommand('copy');
    } catch (error) {
      return false;
    } finally {
      field.remove();
      focused?.focus({ preventScroll: true });
    }
  }

  class OverviewModel {
    constructor(requestPrefix = Date.now().toString(36) + Math.random().toString(36).slice(2)) {
      this.state = null;
      this.revision = -1;
      this.commandRevision = -1;
      this.activity = { sequence: -1, busy: true, phase: '', attempt: 0, switchingEnabled: false };
      this.selectedSlot = 'n';
      this.selectedWindowId = '';
      this.level = 'space';
      this.pending = new Map();
      this.lastError = '';
      this.requestPrefix = requestPrefix;
      this.nextRequest = 1;
    }

    receiveState(value) {
      const state = value?.state || value;
      if (!state || !Number.isInteger(state.modelRevision) || state.modelRevision < this.revision || !Number.isInteger(state.commandRevision) || state.commandRevision < 0 || !Array.isArray(state.workspaces) || !Array.isArray(state.monitors)) return false;
      const opening = this.state === null || (Object.hasOwn(state, 'overviewSessionId') && state.overviewSessionId !== this.state.overviewSessionId) || (Object.hasOwn(this.state, 'isOpen') && !this.state.isOpen && !!state.isOpen);
      this.state = projectScreen(state);
      this.revision = state.modelRevision;
      this.commandRevision = state.commandRevision;
      if (opening) {
        this.selectedSlot = state.workspaces.find(workspace => workspace.id === state.activeWorkspaceId)?.slot || 'n';
        this.selectedWindowId = '';
        this.level = 'space';
        this.lastError = '';
        this.pending.clear();
      }
      if (this.selectedSlot !== 'center' && !this.workspaceForSlot(this.selectedSlot)) this.selectedSlot = state.workspaces[0]?.slot || 'n';
      const windows = this.workspaceForSlot(this.selectedSlot)?.windows || [];
      if (this.level === 'window' && !windows.some(windowRecord => windowRecord.runtimeRecordId === this.selectedWindowId)) {
        this.selectedWindowId = this.defaultWindow(windows);
        if (!this.selectedWindowId) this.level = 'space';
      }
      return true;
    }

    workspaceForSlot(slot) { return this.state?.workspaces.find(workspace => workspace.slot === slot); }
    workspaceForWindow(runtimeRecordId) { return this.state?.workspaces.find(workspace => workspace.windows.some(windowRecord => windowRecord.runtimeRecordId === runtimeRecordId)); }
    defaultWindow(windows) { return (windows.find(windowRecord => windowRecord.isActive) || windows.find(windowRecord => windowRecord.isLastActive) || windows[0])?.runtimeRecordId || ''; }
    receiveActivity(activity) {
      if (!activity || !Number.isInteger(activity.sequence) || activity.sequence < 0 || ![true, false, 0, 1].includes(activity.busy) || ![true, false, 0, 1].includes(activity.switchingEnabled) || typeof activity.phase !== 'string' || !Number.isInteger(activity.attempt) || activity.attempt < 0) return false;
      if (activity.sequence > this.activity.sequence) this.activity = { sequence: activity.sequence, busy: !!activity.busy, phase: activity.phase.slice(0, 80), attempt: activity.attempt, switchingEnabled: !!activity.switchingEnabled };
      return true;
    }
    hasWindowCapability() { return this.state?.switchingEnabled === true || this.state?.switchingEnabled === 1; }
    pendingAction() { return [...this.pending.values()].find(request => request.command !== 'GetWorkspaceOverviewState'); }
    canChangeWindows() { return this.hasWindowCapability() && this.activity.sequence >= 0 && this.activity.switchingEnabled && !this.activity.busy && !this.pendingAction(); }
    windowActionReason() {
      if (!this.hasWindowCapability()) return this.state?.lastError || 'Window actions are unavailable';
      if (this.activity.sequence < 0) return 'Waiting for engine status';
      if (!this.activity.switchingEnabled) return 'Window actions are unavailable';
      const pending = this.pendingAction();
      if (pending) return ({ MoveWorkspaceWindow: 'Moving window…', FocusWorkspaceWindow: 'Opening window…', SwitchWorkspace: 'Switching workspace…', CloseWorkspaceOverview: 'Closing overview…', SetWorkspaceThumbnailMode: 'Saving thumbnail setting…' })[pending.command];
      return this.activity.busy ? 'Updating workspaces…' : '';
    }
    errorMessage() { return (this.hasWindowCapability() ? this.lastError || this.state?.lastError : this.state?.lastError || this.lastError) || ''; }
    selectSlot(slot) {
      if (!SLOT_GRID.includes(slot)) return;
      this.selectedSlot = slot;
      this.level = 'space';
      this.selectedWindowId = '';
      this.lastError = '';
    }

    input(action) {
      if (!this.state || (Object.hasOwn(this.state, 'isOpen') && !this.state.isOpen)) return null;
      if (action === 'back') {
        if (this.level === 'window') {
          this.level = 'space';
          this.selectedWindowId = '';
          this.lastError = '';
          return null;
        }
        return this.createRequest('CloseWorkspaceOverview');
      }
      const workspace = this.workspaceForSlot(this.selectedSlot);
      if (action === 'confirm') {
        if (!workspace) return null;
        if (this.level === 'window' && this.selectedWindowId) return this.createRequest('FocusWorkspaceWindow', { runtimeRecordId: this.selectedWindowId });
        if (!workspace.windows.length) return this.createRequest('SwitchWorkspace', { workspaceId: workspace.id });
        this.level = 'window';
        this.selectedWindowId = this.defaultWindow(workspace.windows);
        this.lastError = '';
        return null;
      }
      if (!['north', 'south', 'west', 'east'].includes(action)) return null;
      if (this.level === 'window') {
        this.selectedWindowId = nearestWindow(workspace?.windows || [], this.selectedWindowId, action);
        this.lastError = '';
      }
      else this.selectSlot(nextSlot(this.selectedSlot, action));
      return null;
    }

    activateSlot(slot) { this.selectSlot(slot); return this.switchSelected(); }

    activateWindow(runtimeRecordId) {
      const workspace = this.workspaceForWindow(runtimeRecordId);
      if (!workspace) return null;
      this.selectedSlot = workspace.slot;
      this.level = 'window';
      this.selectedWindowId = runtimeRecordId;
      this.lastError = '';
      return this.input('confirm');
    }

    switchSelected() {
      const workspace = this.workspaceForSlot(this.selectedSlot);
      return workspace ? this.createRequest('SwitchWorkspace', { workspaceId: workspace.id }) : null;
    }

    moveWindow(runtimeRecordId, workspaceId) {
      const source = this.workspaceForWindow(runtimeRecordId);
      const destination = this.state?.workspaces.find(workspace => workspace.id === workspaceId);
      if (!source || !destination || source.id === destination.id) return null;
      return this.createRequest('MoveWorkspaceWindow', { workspaceId, runtimeRecordId });
    }

    createRequest(command, fields = {}) {
      if (!COMMANDS.has(command)) throw new Error('Unknown overview command');
      if (WINDOW_COMMANDS.has(command) && !this.canChangeWindows()) return null;
      if (command === 'SetWorkspaceThumbnailMode' && !THUMBNAIL_MODES.has(fields.thumbnailMode)) return null;
      if (command === 'CloseWorkspaceOverview' && this.pendingAction()) return null;
      const order = this.nextRequest++;
      const payload = { requestId: this.requestPrefix + '-' + order };
      if (command !== 'GetWorkspaceOverviewState') payload.basedOnRevision = Math.max(0, this.commandRevision);
      for (const field of ['workspaceId', 'runtimeRecordId']) {
        if (Object.hasOwn(fields, field)) payload[field] = fields[field];
      }
      if (command === 'SetWorkspaceThumbnailMode') payload.thumbnailMode = fields.thumbnailMode;
      const request = { command, payload };
      this.pending.set(payload.requestId, request);
      return request;
    }

    applyReply(reply) {
      if (!reply || !this.pending.has(reply.requestId)) return false;
      this.pending.delete(reply.requestId);
      const isCurrent = Number.isInteger(reply.modelRevision) && reply.modelRevision >= this.revision;
      if (isCurrent && reply.state) this.receiveState(reply.state);
      if (isCurrent) this.lastError = reply.ok ? '' : (reply.error?.message || String(reply.error || 'The command was rejected'));
      return true;
    }

  }

  if (!root.document) return { SLOT_GRID, SLOT_DETAILS, OverviewModel, OverviewJournal, copyJournalText, nextSlot, nearestWindow, projectScreen, rectPercent, safeColor, textColor, safeIcon, workspaceHeading };

  const document = root.document;
  const model = new OverviewModel();
  const journal = new OverviewJournal();
  const journalLines = document.getElementById('journal-lines');
  const grid = document.getElementById('workspace-grid');
  const thumbnailPanel = document.getElementById('thumbnail-panel');
  const thumbnailApp = document.getElementById('thumbnail-app');
  const thumbnailMode = document.getElementById('thumbnail-mode');
  const thumbnailHelperStatus = document.getElementById('thumbnail-helper-status');
  const cells = [...grid.querySelectorAll('[data-slot]')];
  const workspaceCells = cells.filter(cell => cell.dataset.slot !== 'center');
  let drag = null;
  let ghost = null;
  let renderScheduled = false;
  let journalTimer = null;
  let encodedState = null;
  let displayedWorkspaces = new Map();
  let thumbnailProjection = null;
  let thumbnailSession = 0;
  let closedThumbnailSession = 0;
  let windowById = new Map();
  let thumbnailApps = new Map();
  let thumbnailOptionsKey = '';
  const thumbnails = new Map();
  const renderedKeys = new Map();
  const renderStats = { frames: 0, gridBuilds: 0, lastRenderMs: 0, totalRenderMs: 0 };

  function renderJournal() {
    const scrollTop = journalLines.scrollTop;
    const followEnd = journalLines.scrollHeight - scrollTop - journalLines.clientHeight < 16;
    journalLines.textContent = journal.text();
    journalLines.scrollTop = followEnd ? journalLines.scrollHeight : scrollTop;
    document.getElementById('journal-count').textContent = journal.entries.length + ' / 300' + (journal.dropped ? ' · ' + journal.dropped + ' host rows dropped' : '');
  }

  function trace(stage, details = {}, elapsedMs = 0) {
    journal.append(stage, details, elapsedMs);
    scheduleJournal();
  }

  function scheduleJournal() {
    if (journalTimer !== null) return;
    journalTimer = root.setTimeout(() => {
      journalTimer = null;
      renderJournal();
    }, 50);
  }

  function performAction(action, choose, details = {}) {
    trace('ACTION', { action, ...details });
    const request = choose();
    if (!request) trace('LOCAL', { action, selectedSlot: model.selectedSlot.toUpperCase(), level: model.level, runtimeRecordId: model.selectedWindowId, result: 'view only; no command sent', reason: model.windowActionReason() });
    send(request);
  }

  function element(tag, className, text) {
    const created = document.createElement(tag);
    if (className) created.className = className;
    if (text !== undefined) created.textContent = text;
    return created;
  }

  function applyRect(target, rectangle, bounds) {
    const percentages = rectPercent(rectangle, bounds);
    if (!percentages) return false;
    for (const field of ['left', 'top', 'width', 'height']) target.style[field] = percentages[field] + '%';
    return true;
  }

  function attachThumbnail(card, uri) {
    const existing = card.querySelector('.window-thumbnail');
    if (!uri) { existing?.remove(); return; }
    if (existing?.src === uri) return;
    if (existing) { existing.src = uri; return; }
    const image = element('img', 'window-thumbnail');
    image.alt = '';
    image.draggable = false;
    image.addEventListener('error', () => image.remove());
    image.src = uri;
    card.append(image);
  }

  function clearThumbnailImages() {
    thumbnails.clear();
    for (const card of grid.querySelectorAll('.window-rect')) attachThumbnail(card, '');
    if (ghost) attachThumbnail(ghost, '');
  }

  function refreshThumbnailProjection() {
    if (thumbnailProjection === model.state) return;
    thumbnailProjection = model.state;
    const sessionId = model.state?.isOpen ? model.state.overviewSessionId : 0;
    if (sessionId !== thumbnailSession) {
      thumbnailSession = sessionId;
      clearThumbnailImages();
    }
    windowById = new Map((model.state?.workspaces || []).flatMap(workspace => workspace.windows.map(record => [record.runtimeRecordId, record])));
    function hidesThumbnail(record) { return !record || !['resize', 'slow'].includes(record.thumbnailMode); }
    if (thumbnails.size) {
      for (const [runtimeRecordId, frame] of thumbnails) {
        if (hidesThumbnail(windowById.get(runtimeRecordId))) {
          // Keep the generation for a visible card so an older delivery cannot restore a cleared frame.
          if (windowById.has(runtimeRecordId)) frame.dataUri = '';
          else thumbnails.delete(runtimeRecordId);
        }
      }
      for (const card of grid.querySelectorAll('.window-rect')) {
        if (hidesThumbnail(windowById.get(card.dataset.runtimeRecordId))) attachThumbnail(card, '');
      }
      if (ghost && hidesThumbnail(windowById.get(drag?.runtimeRecordId))) attachThumbnail(ghost, '');
    }
    thumbnailApps = new Map();
    if (sessionId) {
      for (const record of windowById.values()) {
        if (!THUMBNAIL_MODES.has(record.thumbnailMode) || !((typeof record.thumbnailAppId === 'string' && record.thumbnailAppId.length <= 128) || Number.isSafeInteger(record.thumbnailAppId))) continue;
        const appId = String(record.thumbnailAppId);
        if (appId && !thumbnailApps.has(appId)) thumbnailApps.set(appId, record);
      }
    }
    const choices = [...thumbnailApps].map(([appId, record]) => [appId, record.appName || 'Unnamed app']);
    const optionsKey = JSON.stringify(choices);
    if (optionsKey !== thumbnailOptionsKey) {
      thumbnailOptionsKey = optionsKey;
      const current = thumbnailApp.value;
      const options = choices.map(([appId, appName]) => {
        const option = element('option', '', appName);
        option.value = appId;
        return option;
      });
      thumbnailApp.replaceChildren(...options);
      thumbnailApp.value = thumbnailApps.has(current) ? current : choices[0]?.[0] || '';
    }
  }

  function refreshThumbnailControls() {
    refreshThumbnailProjection();
    const record = thumbnailApps.get(thumbnailApp.value);
    thumbnailPanel.hidden = !record;
    thumbnailMode.disabled = !record || !model.canChangeWindows() || !!drag;
    thumbnailMode.value = record?.thumbnailMode || 'resize';
    thumbnailHelperStatus.hidden = !record || ![false, 0].includes(model.state?.thumbnailCaptureAvailable);
  }

  function renderWindow(windowRecord, bounds) {
    const rectangle = element('div', 'window-rect');
    rectangle.dataset.runtimeRecordId = windowRecord.runtimeRecordId;
    rectangle.setAttribute('role', 'button');
    rectangle.setAttribute('aria-disabled', String(!model.canChangeWindows()));
    rectangle.setAttribute('aria-label', [windowRecord.title, windowRecord.appName, windowRecord.saveStatus].filter(Boolean).join('. '));
    rectangle.classList.toggle('is-active-window', !!windowRecord.isActive);
    rectangle.classList.toggle('is-last-active', !!windowRecord.isLastActive && !windowRecord.isActive);
    rectangle.classList.toggle('is-selected-window', model.level === 'window' && model.selectedWindowId === windowRecord.runtimeRecordId);
    rectangle.style.backgroundColor = safeColor(windowRecord.color);
    rectangle.style.color = textColor(windowRecord.color);
    applyRect(rectangle, windowRecord.geometry, bounds);
    rectangle.title = [windowRecord.title, windowRecord.appName, windowRecord.identityReason, windowRecord.saveStatus].filter(Boolean).join('\n');
    const titleLine = element('div', 'window-title-line');
    titleLine.append(element('span', 'window-title', windowRecord.title || 'Untitled window'));
    rectangle.append(titleLine);
    const iconUri = safeIcon(windowRecord.icon);
    if (iconUri) {
      const icon = element('img', 'window-icon');
      icon.src = iconUri;
      icon.alt = '';
      icon.draggable = false;
      rectangle.append(icon);
    } else rectangle.append(element('span', 'window-icon-fallback', (windowRecord.appName || '?').slice(0, 1).toUpperCase()));
    const markers = element('div', 'window-markers');
    if (windowRecord.isActive) markers.append(element('span', '', 'Active'));
    else if (windowRecord.isLastActive) markers.append(element('span', '', 'Last used'));
    if (windowRecord.sessionLabel) markers.append(element('span', '', windowRecord.sessionLabel.replace(' of ', '/')));
    if (windowRecord.unsupported) markers.append(element('span', '', '! Unsupported'));
    if (windowRecord.needsIdentityRule) markers.append(element('span', '', '! Identity'));
    rectangle.append(markers);
    attachThumbnail(rectangle, thumbnails.get(windowRecord.runtimeRecordId)?.dataUri);
    return rectangle;
  }

  function renderWorkspace(workspace, cell) {
    const details = SLOT_DETAILS[workspace.slot];
    cell.dataset.workspaceId = workspace.id;
    const label = workspaceHeading(workspace);
    cell.setAttribute('aria-label', [label.name || label.directionLabel, workspace.isActive ? 'Active' : '', workspace.windows.length + ' windows'].filter(Boolean).join(', '));
    cell.style.setProperty('--workspace-color', safeColor(workspace.color, details.color));
    cell.classList.toggle('is-active', !!workspace.isActive);
    cell.classList.toggle('is-selected', model.selectedSlot === workspace.slot);
    const preview = element('div', 'workspace-preview');
    for (const windowRecord of workspace.windows) preview.append(renderWindow(windowRecord, model.state.previewMonitor));
    cell.replaceChildren(preview);
    if (label.name || workspace.isActive) {
      const heading = element('header', 'workspace-heading');
      if (label.name) heading.append(element('h2', '', label.name));
      if (workspace.isActive) heading.append(element('span', 'cell-state', 'Active'));
      cell.append(heading);
    }
  }

  function render() {
    if (renderScheduled) return;
    renderScheduled = true;
    root.requestAnimationFrame(flushRender);
  }

  function updateAvailability() {
    const available = model.canChangeWindows();
    const busy = model.activity.busy || !!model.pendingAction();
    const status = document.getElementById('activity-status');
    const message = model.errorMessage();
    status.textContent = !model.state ? 'Loading workspaces…' : available || (message && !model.hasWindowCapability()) ? '' : model.windowActionReason();
    document.getElementById('message').textContent = message;
    grid.setAttribute('aria-busy', String(busy));
    grid.classList.toggle('actions-unavailable', !available);
    for (const rectangle of grid.querySelectorAll('.window-rect')) rectangle.setAttribute('aria-disabled', String(!available));
    const input = model.state?.input || {};
    const keyLabels = values => (values || []).map(value => String(value).length === 1 ? String(value).toUpperCase() : String(value)).join(' / ');
    document.getElementById('key-hints').textContent = 'Click a workspace or window · Drag to move · WASD: select · ' + (keyLabels(input.confirmKeys) || 'Enter') + ': confirm · ' + (keyLabels(input.backKeys) || 'Escape') + ': back';
    refreshThumbnailControls();
  }

  function flushRender() {
    renderScheduled = false;
    if (!model.state) return;
    refreshThumbnailProjection();
    const startedAt = root.performance.now();
    if (encodedState !== model.state) {
      encodedState = model.state;
      const monitorKey = JSON.stringify(model.state.previewMonitor);
      displayedWorkspaces = new Map(model.state.workspaces.map(workspace => [workspace.slot, { workspace, key: monitorKey + JSON.stringify(workspace) }]));
    }
    let rebuildGrid = false;
    if (!drag) {
      for (const cell of workspaceCells) {
        const slot = cell.dataset.slot;
        const display = displayedWorkspaces.get(slot);
        if (display && display.key !== renderedKeys.get(slot)) {
          renderWorkspace(display.workspace, cell);
          renderedKeys.set(slot, display.key);
          rebuildGrid = true;
        } else if (!display && renderedKeys.delete(slot)) {
          delete cell.dataset.workspaceId;
          cell.classList.remove('is-active');
          cell.replaceChildren();
          rebuildGrid = true;
        }
      }
    }
    if (rebuildGrid) renderStats.gridBuilds += 1;
    for (const cell of cells) {
      const selected = cell.dataset.slot === model.selectedSlot;
      cell.tabIndex = selected ? 0 : -1;
      cell.setAttribute('aria-selected', String(selected));
      cell.classList.toggle('is-selected', selected);
    }
    for (const rectangle of grid.querySelectorAll('.window-rect')) rectangle.classList.toggle('is-selected-window', model.level === 'window' && rectangle.dataset.runtimeRecordId === model.selectedWindowId);
    updateAvailability();
    renderStats.frames += 1;
    renderStats.lastRenderMs = Math.max(0, root.performance.now() - startedAt);
    renderStats.totalRenderMs += renderStats.lastRenderMs;
    if (renderStats.lastRenderMs >= 16) trace('UI RENDER', { phase: rebuildGrid ? 'grid rebuild' : 'selection and controls', windowCount: model.state.workspaces.reduce((count, item) => count + item.windows.length, 0) }, renderStats.lastRenderMs);
  }

  async function send(request) {
    if (!request) { render(); return; }
    const startedAt = root.performance.now();
    const sourceWorkspace = model.workspaceForWindow(request.payload.runtimeRecordId) || model.state?.workspaces.find(workspace => workspace.id === model.state.activeWorkspaceId);
    const sourceWorkspaceId = sourceWorkspace?.id || '';
    const destinationWorkspace = model.state?.workspaces.find(workspace => workspace.id === request.payload.workspaceId);
    trace('SENT', { requestId: request.payload.requestId, command: request.command, runtimeRecordId: request.payload.runtimeRecordId || '', sourceWorkspaceId, sourceSlot: sourceWorkspace?.slot.toUpperCase() || '', destinationWorkspaceId: request.payload.workspaceId || '', destinationSlot: destinationWorkspace?.slot.toUpperCase() || '', requestedRevision: request.payload.basedOnRevision ?? '' });
    render();
    try {
      const hostObjects = root.chrome?.webview?.hostObjects;
      if (!hostObjects) throw new Error('The overview host is not available');
      const host = hostObjects[request.command] ? hostObjects : hostObjects.sync;
      let response = await host[request.command](JSON.stringify(request.payload));
      if (typeof response === 'string') response = JSON.parse(response);
      if (!response || response.requestId !== request.payload.requestId || ![true, false, 0, 1].includes(response.ok) || !Number.isInteger(response.modelRevision)) throw new Error('The overview host returned an invalid response');
      const stateIgnored = response.modelRevision < model.revision;
      model.applyReply(response);
      journal.recordReply(request, response, sourceWorkspaceId, root.performance.now() - startedAt, stateIgnored);
      scheduleJournal();
    } catch (error) {
      const response = { ok: false, requestId: request.payload.requestId, modelRevision: model.revision, error: { message: error.message || 'The overview command failed' } };
      model.applyReply(response);
      journal.recordReply(request, response, sourceWorkspaceId, root.performance.now() - startedAt);
      scheduleJournal();
    }
    render();
  }

  function finishDrag(reason = '') {
    const previous = drag;
    drag = null;
    if (previous) {
      if (reason) trace('DRAG CANCEL', { runtimeRecordId: previous.runtimeRecordId, sourceWorkspaceId: previous.sourceWorkspaceId, destinationWorkspaceId: previous.targetWorkspaceId, reason });
      try { previous.element.releasePointerCapture(previous.pointerId); } catch (error) { /* The pointer can already be released. */ }
    }
    ghost?.remove();
    ghost = null;
    document.body.classList.remove('is-dragging');
    for (const target of grid.querySelectorAll('.is-drop-target')) target.classList.remove('is-drop-target');
    if (previous) render();
  }

  function dragSourceIsCurrent(gesture) {
    const source = model.workspaceForWindow(gesture.runtimeRecordId);
    return model.state.isOpen !== false && model.state.isOpen !== 0 && gesture.sessionId === model.state.overviewSessionId && source?.id === gesture.sourceWorkspaceId && source.slot === gesture.sourceSlot;
  }

  function dropCellAt(event, gesture) {
    const cell = document.elementFromPoint(event.clientX, event.clientY)?.closest('[data-workspace-id]');
    if (!cell || cell.dataset.workspaceId === gesture.sourceWorkspaceId) return null;
    return model.workspaceForSlot(cell.dataset.slot)?.id === cell.dataset.workspaceId ? cell : null;
  }

  grid.addEventListener('click', event => {
    if (event.target.closest('.window-rect, button, summary, #journal-panel, #thumbnail-panel') || drag) return;
    const cell = event.target.closest('[data-slot]');
    if (cell) performAction('click-workspace', () => model.activateSlot(cell.dataset.slot), { target: cell.dataset.slot.toUpperCase() });
  });
  grid.addEventListener('pointerdown', event => {
    const rectangle = event.target.closest('.window-rect');
    if (!rectangle || drag || event.button !== 0 || !event.isPrimary) return;
    if (!model.canChangeWindows()) {
      performAction('click-window', () => model.activateWindow(rectangle.dataset.runtimeRecordId), { runtimeRecordId: rectangle.dataset.runtimeRecordId });
      return;
    }
    event.preventDefault();
    const source = model.workspaceForWindow(rectangle.dataset.runtimeRecordId);
    if (!source) return;
    drag = { pointerId: event.pointerId, element: rectangle, runtimeRecordId: rectangle.dataset.runtimeRecordId, sourceWorkspaceId: source.id, sourceSlot: source.slot, sessionId: model.state.overviewSessionId, startX: event.clientX, startY: event.clientY, moved: false, targetWorkspaceId: '', basedOnRevision: model.commandRevision };
    trace('ACTION', { action: 'window-press', runtimeRecordId: drag.runtimeRecordId, sourceWorkspaceId: drag.sourceWorkspaceId });
    rectangle.setPointerCapture(event.pointerId);
  });
  grid.addEventListener('pointermove', event => {
    if (!drag || event.pointerId !== drag.pointerId) return;
    if (!drag.moved && Math.hypot(event.clientX - drag.startX, event.clientY - drag.startY) < 6) return;
    if (!drag.moved) trace('DRAG START', { runtimeRecordId: drag.runtimeRecordId, sourceWorkspaceId: drag.sourceWorkspaceId, requestedRevision: drag.basedOnRevision });
    drag.moved = true;
    if (!ghost) {
      const workspace = model.workspaceForWindow(drag.runtimeRecordId);
      const bounds = drag.element.getBoundingClientRect();
      drag.offsetX = drag.startX - bounds.left;
      drag.offsetY = drag.startY - bounds.top;
      ghost = drag.element.cloneNode(true);
      ghost.className = 'window-rect drag-ghost';
      ghost.removeAttribute('data-runtime-record-id');
      ghost.setAttribute('aria-hidden', 'true');
      ghost.style.left = '0px';
      ghost.style.top = '0px';
      ghost.style.width = bounds.width + 'px';
      ghost.style.height = bounds.height + 'px';
      ghost.style.setProperty('--drag-color', safeColor(workspace?.color));
      document.body.append(ghost);
      document.body.classList.add('is-dragging');
    }
    ghost.style.transform = 'translate(' + (event.clientX - drag.offsetX) + 'px, ' + (event.clientY - drag.offsetY) + 'px)';
    const destination = dropCellAt(event, drag);
    if (drag.targetWorkspaceId === (destination?.dataset.workspaceId || '')) return;
    for (const target of grid.querySelectorAll('.is-drop-target')) target.classList.remove('is-drop-target');
    drag.targetWorkspaceId = destination?.dataset.workspaceId || '';
    if (drag.targetWorkspaceId) destination.classList.add('is-drop-target');
  });
  grid.addEventListener('pointerup', event => {
    if (!drag || event.pointerId !== drag.pointerId) return;
    const completed = drag;
    const moved = completed.moved || Math.hypot(event.clientX - completed.startX, event.clientY - completed.startY) >= 6;
    const destination = moved ? dropCellAt(event, completed) : null;
    const reason = !dragSourceIsCurrent(completed) ? 'The source window changed. Try again.' : !model.canChangeWindows() ? model.windowActionReason() + ' Try again.' : '';
    if (reason || (moved && !destination)) {
      finishDrag(reason || 'Drop outside a different workspace');
      if (reason) model.lastError = reason;
      return;
    }
    finishDrag();
    if (moved) {
      trace('DROP', { runtimeRecordId: completed.runtimeRecordId, sourceWorkspaceId: completed.sourceWorkspaceId, destinationWorkspaceId: destination.dataset.workspaceId });
      const request = model.moveWindow(completed.runtimeRecordId, destination.dataset.workspaceId);
      if (request) model.lastError = '';
      send(request);
    } else performAction('click-window', () => model.activateWindow(completed.runtimeRecordId), { runtimeRecordId: completed.runtimeRecordId });
  });
  grid.addEventListener('pointercancel', event => { if (drag?.pointerId === event.pointerId) finishDrag('Pointer was cancelled'); });
  grid.addEventListener('lostpointercapture', event => { if (drag?.pointerId === event.pointerId) finishDrag('Pointer capture was lost'); });
  grid.addEventListener('dragstart', event => event.preventDefault());
  root.addEventListener('blur', () => finishDrag('Overview lost focus'));
  document.addEventListener('keydown', event => {
    if ((model.state?.input?.ownedCodes || []).includes(event.code)) event.preventDefault();
  }, true);
  document.getElementById('close-button').addEventListener('click', () => performAction('close', () => model.createRequest('CloseWorkspaceOverview'), { target: 'Close button' }));
  document.getElementById('journal-clear').addEventListener('click', () => {
    journal.clearView();
    document.getElementById('journal-status').textContent = 'View cleared';
    renderJournal();
  });
  document.getElementById('journal-copy').addEventListener('click', async () => {
    const copied = await copyJournalText(journal.text(), root.navigator, document);
    document.getElementById('journal-status').textContent = copied ? 'Copied' : 'Copy failed. Select the text and copy it.';
  });
  thumbnailApp.addEventListener('change', refreshThumbnailControls);
  thumbnailMode.addEventListener('change', () => {
    const record = thumbnailApps.get(thumbnailApp.value);
    const mode = thumbnailMode.value;
    if (drag || !record || !THUMBNAIL_MODES.has(mode) || mode === record.thumbnailMode) { refreshThumbnailControls(); return; }
    performAction('app-thumbnail-mode', () => model.createRequest('SetWorkspaceThumbnailMode', { runtimeRecordId: record.runtimeRecordId, thumbnailMode: mode }));
  });
  root.WorkspaceOverview = {
    receiveState(state) {
      const previousSession = model.state?.overviewSessionId;
      const previousAvailability = model.canChangeWindows();
      if (!model.receiveState(state)) return;
      if (thumbnails.size || ghost) refreshThumbnailProjection();
      if (previousSession !== model.state.overviewSessionId) trace('VIEW OPEN', { session: model.state.overviewSessionId, currentRevision: model.commandRevision });
      if (previousAvailability !== model.canChangeWindows()) trace('AVAILABILITY', { result: model.canChangeWindows() ? 'Window actions are available' : 'Window actions are unavailable', reason: model.state.lastError || '' });
      if (drag && (!model.hasWindowCapability() || !dragSourceIsCurrent(drag))) {
        finishDrag(model.hasWindowCapability() ? 'The source window or overview changed' : 'Window actions are unavailable');
        if (previousSession === model.state.overviewSessionId && model.hasWindowCapability()) model.lastError = 'The source window changed. Try again.';
      }
      render();
    },
    receiveDiagnostics(snapshot) {
      if (!snapshot || !Number.isInteger(snapshot.sequence) || snapshot.sequence < 0 || !Array.isArray(snapshot.entries)) return false;
      const changed = journal.receiveDiagnostics(snapshot);
      if (changed) scheduleJournal();
      return true;
    },
    receiveThumbnail(frame) {
      if (!frame || !Number.isSafeInteger(frame.sessionId) || !Number.isSafeInteger(frame.generation) || frame.generation <= 0 || typeof frame.runtimeRecordId !== 'string' || frame.runtimeRecordId.length > 128 || !/^[A-Za-z0-9:-]+$/.test(frame.runtimeRecordId) || (frame.dataUri !== '' && !safeThumbnail(frame.dataUri))) return false;
      refreshThumbnailProjection();
      if (frame.sessionId <= 0 || frame.sessionId !== thumbnailSession || frame.sessionId === closedThumbnailSession) return true;
      const { runtimeRecordId, generation, dataUri } = frame;
      const record = windowById.get(runtimeRecordId);
      if (!record || (dataUri && !['resize', 'slow'].includes(record.thumbnailMode))) return true;
      const previous = thumbnails.get(runtimeRecordId);
      if (previous && (previous.generation > generation || (previous.generation === generation && dataUri))) return true;
      thumbnails.set(runtimeRecordId, { generation, dataUri });
      for (const card of grid.querySelectorAll('.window-rect')) {
        if (card.dataset.runtimeRecordId === runtimeRecordId) attachThumbnail(card, dataUri);
      }
      if (ghost && drag.runtimeRecordId === runtimeRecordId && !dataUri) attachThumbnail(ghost, '');
      return true;
    },
    clearThumbnails(sessionId) {
      if (!Number.isSafeInteger(sessionId) || sessionId <= 0) return false;
      refreshThumbnailProjection();
      if (sessionId === thumbnailSession) {
        closedThumbnailSession = sessionId;
        clearThumbnailImages();
      }
      return true;
    },
    receiveActivity(activity) {
      const previousSequence = model.activity.sequence;
      if (!model.receiveActivity(activity)) return false;
      if (model.activity.sequence === previousSequence) return true;
      updateAvailability();
      return true;
    },
    getRenderStats() { return { ...renderStats }; },
    input(action, keyId = '') {
      if (!['north', 'south', 'west', 'east', 'confirm', 'back'].includes(action)) return;
      if (action !== 'back' && (document.activeElement === thumbnailApp || document.activeElement === thumbnailMode)) return;
      if (drag) finishDrag('Another overview action was selected');
      if (action === 'confirm' && document.activeElement?.matches('.overview-shell button')) {
        document.activeElement.click();
        return;
      }
      if (action === 'confirm' && document.activeElement?.matches('#journal-panel > summary, #thumbnail-panel > summary')) {
        const panel = document.activeElement.parentElement;
        panel.open = !panel.open;
        return;
      }
      performAction(action, () => model.input(action), { keyId });
      if (['north', 'south', 'west', 'east'].includes(action)) grid.querySelector('[data-slot="' + model.selectedSlot + '"]')?.focus({ preventScroll: true });
    }
  };
  send(model.createRequest('GetWorkspaceOverviewState'));
}

module.exports = { ...startOverview({}), startOverview };
