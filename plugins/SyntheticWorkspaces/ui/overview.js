(function (root) {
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
  const COMMANDS = new Set(['GetWorkspaceOverviewState', 'SwitchWorkspace', 'FocusWorkspaceWindow', 'MoveWorkspaceWindow', 'CloseWorkspaceOverview']);

  function validRect(rectangle) {
    return rectangle && ['left', 'top', 'width', 'height'].every(field => Number.isFinite(rectangle[field])) && rectangle.width > 0 && rectangle.height > 0;
  }

  function previewBounds(monitors, windows) {
    const rectangles = [...monitors, ...windows.map(windowRecord => windowRecord.geometry)].filter(validRect);
    if (!rectangles.length) return { left: 0, top: 0, width: 1, height: 1 };
    const left = Math.min(...rectangles.map(rectangle => rectangle.left));
    const top = Math.min(...rectangles.map(rectangle => rectangle.top));
    return {
      left, top,
      width: Math.max(...rectangles.map(rectangle => rectangle.left + rectangle.width)) - left,
      height: Math.max(...rectangles.map(rectangle => rectangle.top + rectangle.height)) - top
    };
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

  function fitPreview(bounds, availableWidth, availableHeight) {
    const scale = Math.max(0, Math.min(availableWidth / bounds.width, availableHeight / bounds.height));
    return { width: bounds.width * scale, height: bounds.height * scale, scale };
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

  function workspaceHeading(workspace) {
    const details = SLOT_DETAILS[workspace.slot];
    const badge = workspace.badge || details.badge;
    return { badge, name: workspace.label && workspace.label !== badge ? workspace.label : '', directionLabel: workspace.directionLabel || details.label };
  }

  class OverviewModel {
    constructor(requestPrefix = Date.now().toString(36) + Math.random().toString(36).slice(2)) {
      this.state = null;
      this.revision = -1;
      this.commandRevision = -1;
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
      this.state = state;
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
    canChangeWindows() { return this.state?.switchingEnabled === true || this.state?.switchingEnabled === 1; }
    errorMessage() { return (this.canChangeWindows() ? this.lastError || this.state?.lastError : this.state?.lastError || this.lastError) || ''; }
    canConfirm() {
      const workspace = this.workspaceForSlot(this.selectedSlot);
      return !!workspace && (this.canChangeWindows() || (this.level === 'space' && workspace.windows.length > 0));
    }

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

    activateSlot(slot) { this.selectSlot(slot); return this.input('confirm'); }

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
      if (['SwitchWorkspace', 'FocusWorkspaceWindow', 'MoveWorkspaceWindow'].includes(command) && !this.canChangeWindows()) return null;
      const order = this.nextRequest++;
      const payload = { requestId: this.requestPrefix + '-' + order };
      if (command !== 'GetWorkspaceOverviewState') payload.basedOnRevision = Math.max(0, this.commandRevision);
      for (const field of ['workspaceId', 'runtimeRecordId']) {
        if (Object.hasOwn(fields, field)) payload[field] = fields[field];
      }
      const request = { command, payload, order };
      this.pending.set(payload.requestId, request);
      return request;
    }

    applyReply(reply) {
      if (!reply || !this.pending.has(reply.requestId)) return false;
      const completed = this.pending.get(reply.requestId);
      this.pending.delete(reply.requestId);
      const isCurrent = Number.isInteger(reply.modelRevision) && reply.modelRevision >= this.revision;
      if (isCurrent && reply.state) this.receiveState(reply.state);
      if (isCurrent && reply.ok && completed.payload.runtimeRecordId) {
        for (const [requestId, pending] of this.pending) {
          if (pending.payload.runtimeRecordId === completed.payload.runtimeRecordId && pending.order < completed.order) this.pending.delete(requestId);
        }
      }
      if (isCurrent) this.lastError = reply.ok ? '' : (reply.error?.message || String(reply.error || 'The command was rejected'));
      return true;
    }

    displayWorkspaces() {
      const workspaces = (this.state?.workspaces || []).map(workspace => ({ ...workspace, windows: [...workspace.windows] }));
      for (const request of this.pending.values()) {
        if (request.command !== 'MoveWorkspaceWindow') continue;
        const source = workspaces.find(workspace => workspace.windows.some(windowRecord => windowRecord.runtimeRecordId === request.payload.runtimeRecordId));
        const target = workspaces.find(workspace => workspace.id === request.payload.workspaceId);
        if (!source || !target || source === target) continue;
        const recordIndex = source.windows.findIndex(windowRecord => windowRecord.runtimeRecordId === request.payload.runtimeRecordId);
        target.windows.push(source.windows.splice(recordIndex, 1)[0]);
      }
      return workspaces;
    }
  }

  const exported = { SLOT_GRID, SLOT_DETAILS, OverviewModel, nextSlot, nearestWindow, previewBounds, rectPercent, fitPreview, safeColor, textColor, safeIcon, workspaceHeading };
  if (typeof module !== 'undefined' && module.exports) module.exports = exported;
  if (!root.document) return;

  const document = root.document;
  const model = new OverviewModel();
  const grid = document.getElementById('workspace-grid');
  let drag = null;
  let ghost = null;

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
    const iconUri = safeIcon(windowRecord.icon);
    if (iconUri) {
      const icon = element('img', 'window-icon');
      icon.src = iconUri;
      icon.alt = '';
      titleLine.append(icon);
    } else titleLine.append(element('span', 'window-icon-fallback', (windowRecord.appName || '?').slice(0, 1).toUpperCase()));
    titleLine.append(element('span', 'window-title', windowRecord.title || 'Untitled window'));
    rectangle.append(titleLine, element('div', 'window-app', windowRecord.appName || 'Application'));
    const markers = element('div', 'window-markers');
    if (windowRecord.isActive) markers.append(element('span', '', 'Active'));
    else if (windowRecord.isLastActive) markers.append(element('span', '', 'Last active'));
    if (windowRecord.sessionLabel) markers.append(element('span', '', windowRecord.sessionLabel.replace(' of ', '/')));
    if (windowRecord.unsupported) markers.append(element('span', '', '! Unsupported'));
    if (windowRecord.needsIdentityRule) markers.append(element('span', '', '! Identity'));
    rectangle.append(markers);
    return rectangle;
  }

  function renderWorkspace(workspace) {
    const details = SLOT_DETAILS[workspace.slot];
    const cell = element('article', 'workspace-cell');
    cell.dataset.slot = workspace.slot;
    cell.dataset.workspaceId = workspace.id;
    cell.tabIndex = model.selectedSlot === workspace.slot ? 0 : -1;
    cell.setAttribute('role', 'gridcell');
    cell.setAttribute('aria-selected', String(model.selectedSlot === workspace.slot));
    cell.setAttribute('aria-label', (workspace.label === workspace.badge ? details.label : workspace.label) + ', ' + workspace.windows.length + ' windows');
    cell.style.setProperty('--workspace-color', safeColor(workspace.color, details.color));
    cell.classList.toggle('is-active', !!workspace.isActive);
    cell.classList.toggle('is-selected', model.selectedSlot === workspace.slot);
    cell.classList.toggle('is-pending', [...model.pending.values()].some(request => request.payload.workspaceId === workspace.id));
    const heading = element('header', 'workspace-heading');
    const label = workspaceHeading(workspace);
    heading.append(element('span', 'slot-badge', label.badge));
    if (label.name) heading.append(element('h2', '', label.name));
    heading.title = label.directionLabel;
    if (workspace.isActive) heading.append(element('span', 'cell-state', 'ACTIVE'));
    const preview = element('div', 'workspace-preview');
    const surface = element('div', 'preview-surface');
    const bounds = previewBounds(model.state.monitors, workspace.windows);
    surface.dataset.previewWidth = bounds.width;
    surface.dataset.previewHeight = bounds.height;
    model.state.monitors.forEach((monitor, idx) => {
      const boundary = element('div', 'monitor-boundary');
      if (applyRect(boundary, monitor, bounds)) {
        boundary.append(element('span', 'monitor-label', 'Monitor ' + (idx + 1)));
        surface.append(boundary);
      }
    });
    for (const windowRecord of workspace.windows) surface.append(renderWindow(windowRecord, bounds));
    preview.append(surface);
    if (!workspace.windows.length) preview.append(element('span', 'empty-workspace', 'No windows'));
    const summary = element('div', 'workspace-summary');
    summary.append(element('span', '', (workspace.layoutName || 'Freeform') + ' · ' + workspace.windows.length + (workspace.windows.length === 1 ? ' window' : ' windows')));
    const warnings = [];
    if (workspace.windows.some(windowRecord => windowRecord.unsupported)) warnings.push('! Unsupported');
    if (workspace.windows.some(windowRecord => windowRecord.needsIdentityRule)) warnings.push('! Needs identity rule');
    summary.append(element('span', 'workspace-warning', warnings.join(' · ')));
    cell.append(heading, preview, summary);
    return cell;
  }

  function resizePreviews() {
    for (const surface of grid.querySelectorAll('.preview-surface')) {
      const bounds = { width: Number(surface.dataset.previewWidth), height: Number(surface.dataset.previewHeight) };
      const dimensions = fitPreview(bounds, Math.max(0, surface.parentElement.clientWidth - 12), Math.max(0, surface.parentElement.clientHeight - 8));
      surface.style.width = dimensions.width + 'px';
      surface.style.height = dimensions.height + 'px';
    }
  }

  function render() {
    if (!model.state) return;
    const focusedSlot = document.activeElement?.closest('[data-slot]')?.dataset.slot;
    const fragment = document.createDocumentFragment();
    const workspaces = model.displayWorkspaces();
    for (const slot of SLOT_GRID) {
      if (slot === 'center') {
        const center = element('article', 'workspace-cell control-center');
        center.dataset.slot = 'center';
        center.tabIndex = model.selectedSlot === slot ? 0 : -1;
        center.setAttribute('role', 'gridcell');
        center.setAttribute('aria-selected', String(model.selectedSlot === slot));
        center.classList.toggle('is-selected', model.selectedSlot === slot);
        center.append(element('span', 'placeholder-label', 'Placeholder'), element('h2', '', 'Control Center'), element('p', '', 'Search, launches and settings are not part of this version.'));
        fragment.append(center);
      } else {
        const workspace = workspaces.find(candidate => candidate.slot === slot);
        if (workspace) fragment.append(renderWorkspace(workspace));
      }
    }
    grid.replaceChildren(fragment);
    if (focusedSlot) grid.querySelector('[data-slot="' + model.selectedSlot + '"]')?.focus({ preventScroll: true });
    const workspace = model.workspaceForSlot(model.selectedSlot);
    const selectedWindow = workspace?.windows.find(windowRecord => windowRecord.runtimeRecordId === model.selectedWindowId);
    document.getElementById('selection-info').textContent = selectedWindow ? 'Window: ' + selectedWindow.title : workspace ? 'Workspace: ' + (workspace.label === workspace.badge ? workspace.directionLabel : workspace.label) : 'Control Center placeholder';
    document.getElementById('message').textContent = model.errorMessage();
    document.getElementById('revision-info').textContent = 'Revision ' + model.revision + (model.pending.size ? ' · ' + model.pending.size + ' pending' : '');
    document.getElementById('confirm-button').textContent = model.level === 'window' ? 'Switch to window' : 'Choose';
    document.getElementById('confirm-button').disabled = !model.canConfirm();
    document.getElementById('switch-button').disabled = !workspace || !model.canChangeWindows();
    const input = model.state.input || {};
    const keyLabels = values => (values || []).map(value => String(value).length === 1 ? String(value).toUpperCase() : String(value)).join(' / ');
    document.getElementById('key-hints').textContent = 'W A S D: select · ' + (keyLabels(input.confirmKeys) || 'Enter') + ': confirm · ' + (keyLabels(input.backKeys) || 'Escape') + ': back · ' + (model.canChangeWindows() ? 'Drag a window to move it' : 'Window actions are unavailable');
    root.requestAnimationFrame(resizePreviews);
  }

  async function send(request) {
    if (!request) { render(); return; }
    render();
    try {
      const hostObjects = root.chrome?.webview?.hostObjects;
      if (!hostObjects) throw new Error('The overview host is not available');
      const host = hostObjects[request.command] ? hostObjects : hostObjects.sync;
      let response = await host[request.command](JSON.stringify(request.payload));
      if (typeof response === 'string') response = JSON.parse(response);
      if (!response || response.requestId !== request.payload.requestId || ![true, false, 0, 1].includes(response.ok) || !Number.isInteger(response.modelRevision)) throw new Error('The overview host returned an invalid response');
      model.applyReply(response);
    } catch (error) {
      model.applyReply({ ok: false, requestId: request.payload.requestId, modelRevision: model.revision, error: { message: error.message || 'The overview command failed' } });
    }
    render();
  }

  function finishDrag() {
    const hadDrag = !!drag;
    if (drag) {
      try { drag.element.releasePointerCapture(drag.pointerId); } catch (error) { /* The pointer can already be released. */ }
    }
    drag = null;
    ghost?.remove();
    ghost = null;
    document.body.classList.remove('is-dragging');
    for (const target of grid.querySelectorAll('.is-drop-target')) target.classList.remove('is-drop-target');
    if (hadDrag) render();
  }

  grid.addEventListener('click', event => {
    if (event.target.closest('.window-rect') || drag) return;
    const cell = event.target.closest('[data-slot]');
    if (cell) send(model.activateSlot(cell.dataset.slot));
  });
  grid.addEventListener('pointerdown', event => {
    const rectangle = event.target.closest('.window-rect');
    if (!rectangle || event.button !== 0 || !event.isPrimary) return;
    if (!model.canChangeWindows()) {
      model.activateWindow(rectangle.dataset.runtimeRecordId);
      render();
      return;
    }
    event.preventDefault();
    drag = { pointerId: event.pointerId, element: rectangle, runtimeRecordId: rectangle.dataset.runtimeRecordId, startX: event.clientX, startY: event.clientY, moved: false, targetWorkspaceId: '', basedOnRevision: model.commandRevision };
    rectangle.setPointerCapture(event.pointerId);
  });
  grid.addEventListener('pointermove', event => {
    if (!drag || event.pointerId !== drag.pointerId) return;
    if (!model.canChangeWindows()) { finishDrag(); return; }
    if (!drag.moved && Math.hypot(event.clientX - drag.startX, event.clientY - drag.startY) < 6) return;
    drag.moved = true;
    if (!ghost) {
      const workspace = model.workspaceForWindow(drag.runtimeRecordId);
      ghost = element('div', 'drag-ghost', workspace?.windows.find(windowRecord => windowRecord.runtimeRecordId === drag.runtimeRecordId)?.title || 'Move window');
      document.body.append(ghost);
      document.body.classList.add('is-dragging');
    }
    ghost.style.transform = 'translate(' + (event.clientX + 12) + 'px, ' + (event.clientY + 12) + 'px)';
    for (const target of grid.querySelectorAll('.is-drop-target')) target.classList.remove('is-drop-target');
    const destination = document.elementFromPoint(event.clientX, event.clientY)?.closest('[data-workspace-id]');
    const source = model.workspaceForWindow(drag.runtimeRecordId);
    drag.targetWorkspaceId = destination && destination.dataset.workspaceId !== source?.id ? destination.dataset.workspaceId : '';
    if (drag.targetWorkspaceId) destination.classList.add('is-drop-target');
  });
  grid.addEventListener('pointerup', event => {
    if (!drag || event.pointerId !== drag.pointerId) return;
    const completed = drag;
    finishDrag();
    if (completed.moved) {
      const request = model.moveWindow(completed.runtimeRecordId, completed.targetWorkspaceId);
      if (request) request.payload.basedOnRevision = completed.basedOnRevision;
      send(request);
    } else send(model.activateWindow(completed.runtimeRecordId));
  });
  grid.addEventListener('pointercancel', finishDrag);
  root.addEventListener('blur', finishDrag);
  document.addEventListener('keydown', event => {
    if ((model.state?.input?.ownedCodes || []).includes(event.code)) event.preventDefault();
  }, true);
  document.getElementById('back-button').addEventListener('click', () => send(model.input('back')));
  document.getElementById('confirm-button').addEventListener('click', () => send(model.input('confirm')));
  document.getElementById('switch-button').addEventListener('click', () => send(model.switchSelected()));
  document.getElementById('close-button').addEventListener('click', () => send(model.createRequest('CloseWorkspaceOverview')));
  new ResizeObserver(resizePreviews).observe(grid);
  root.WorkspaceOverview = {
    receiveState(state) {
      if (!model.receiveState(state)) return;
      if (drag && model.canChangeWindows() && model.workspaceForWindow(drag.runtimeRecordId)) return;
      if (drag) finishDrag();
      render();
    },
    input(action) {
      if (drag) finishDrag();
      if (action === 'confirm' && document.activeElement?.matches('.overview-controls button')) {
        document.activeElement.click();
        return;
      }
      send(model.input(action));
      if (['north', 'south', 'west', 'east'].includes(action)) grid.querySelector('[data-slot="' + model.selectedSlot + '"]')?.focus({ preventScroll: true });
    }
  };
  send(model.createRequest('GetWorkspaceOverviewState'));
})(typeof window !== 'undefined' ? window : globalThis);
