class SyntheticWorkspacesController {
  constructor(hostBridge) {
    this.hostBridge = hostBridge;
    this.root = null;
    this.settings = null;
    this.rows = new Map();
    this.nextRowId = 1;
    this.actionPending = false;
    this.actionError = '';
  }

  applyState(state) {
    const section = document.getElementById('section-plugin-SyntheticWorkspaces');
    const page = state?.plugins?.pages?.find((entry) => entry.id === 'SyntheticWorkspaces');
    const disabled = page?.enabled === false || page?.enabled === 0 || (state?.plugins?.disabled || []).some((pluginId) => `${pluginId}`.toLowerCase() === 'syntheticworkspaces');
    if (!section || disabled || state?.syntheticWorkspaces?.enabled === false || state?.syntheticWorkspaces?.enabled === 0) {
      this._discardView();
      return;
    }
    if (!this.root || this.root.parentElement !== section) {
      this.root = document.createElement('div');
      this.root.className = 'setting-group synthetic-workspaces-settings';
      this.root.setAttribute('data-synthetic-workspaces-controller', '');
      this.root.innerHTML = '<h3>Workspaces</h3><p data-sw-status role="status"></p><p data-sw-message class="field-description"></p><p data-sw-error class="ui-field-error" role="alert"></p><div class="synthetic-workspaces-toolbar"><button type="button" class="app-btn app-btn-primary" data-sw-action="overview">Open overview</button><button type="button" class="app-btn" data-sw-action="restore">Restore all windows</button></div><p data-sw-action-reason class="field-description"></p><div data-sw-rows class="synthetic-workspaces-rows"><div class="synthetic-workspace-center" aria-hidden="true">Control Center</div></div>';
      this.root.insertAdjacentHTML?.('beforeend', '<details><summary>Automatic window exclusions</summary><p class="field-description">Child controls, internal windows, hidden and tool windows, windows without a usable frame, and windows that cannot be read or do not respond are not placed. Edit your own rules under Window exclusions below.</p><p data-sw-exclusions></p></details>');
      section.insertBefore(this.root, section.querySelector('[data-plugin-slot="sections"]'));
      this.rows.clear();
      this.root.addEventListener('input', (event) => this._onInput(event));
      this.root.addEventListener('change', (event) => this._onChange(event));
      this.root.addEventListener('click', (event) => this._onClick(event));
    }
    this.actionError = '';
    this._applySettings(state?.syntheticWorkspaces);
  }

  _discardView() {
    for (const row of this.rows.values()) row.queuedRequest = null;
    this.root?.remove();
    this.root = null;
    this.settings = null;
    this.rows.clear();
    this.actionPending = false;
    this.actionError = '';
  }

  _applySettings(settings) {
    this.settings = settings && Array.isArray(settings.workspaces) ? settings : null;
    const list = this.root.querySelector('[data-sw-rows]');
    const workspaces = this.settings?.workspaces || [];
    const wantedIds = new Set(workspaces.map((workspace) => workspace.id));
    for (const [workspaceId, row] of this.rows) {
      if (!wantedIds.has(workspaceId)) {
        row.element.remove();
        this.rows.delete(workspaceId);
      }
    }
    for (const workspace of workspaces) {
      let row = this.rows.get(workspace.id);
      if (!row) {
        row = this._createRow(workspace.id);
        this.rows.set(workspace.id, row);
        list.append(row.element);
      }
      this._updateRow(row, workspace);
    }
    const labels = { loading: 'Workspaces are starting.', disabled: 'Plugin is disabled.', running: 'Workspaces are running.', stopped: 'Workspaces are stopped.', error: 'Workspaces need attention.' };
    this.root.querySelector('[data-sw-status]').textContent = this.settings ? labels[this.settings.status] || 'Workspace status is not available.' : 'Workspace details are not in this snapshot.';
    const exclusions = this.root.querySelector('[data-sw-exclusions]');
    if (exclusions) {
      const counts = Object.entries(this.settings?.windowExclusions || {}).filter(([, count]) => Number.isSafeInteger(count) && count > 0);
      exclusions.textContent = counts.length ? counts.map(([reason, count]) => `${reason}: ${count}`).join(' · ')
        : this.settings?.running ? 'No excluded windows in the last scan.' : 'Counts are available while workspaces are running.';
    }
    this._updateMessages();
    this._updateButtons();
    SettingsUi.prepare(this.root);
  }

  _updateMessages() {
    const errors = [...new Set([this.actionError, this.settings?.error].map((value) => `${value || ''}`.trim()).filter(Boolean))];
    const shown = new Set(errors);
    this.root.querySelector('[data-sw-error]').textContent = errors.join('\n');
    const reason = this.hostBridge.readOnly ? 'This browser snapshot is read-only. Open the application to change settings or run actions.'
      : this.settings?.actionReason || (this.settings?.status === 'loading' ? 'Wait for startup to finish before using window actions.' : '');
    for (const [selector, value] of [['[data-sw-message]', this.settings?.message], ['[data-sw-action-reason]', reason]]) {
      const text = `${value || ''}`.trim();
      const paragraph = this.root.querySelector(selector);
      paragraph.textContent = shown.has(text) ? '' : text;
      paragraph.hidden = !paragraph.textContent;
      if (text) shown.add(text);
    }
  }

  _createRow(workspaceId) {
    const inputPrefix = `synthetic-workspace-${this.nextRowId++}`;
    const element = document.createElement('div');
    element.className = 'synthetic-workspace-row';
    element.dataset.workspaceId = workspaceId;
    const nameId = `${inputPrefix}-name`;
    const colorId = `${inputPrefix}-color`;
    const swatchId = `${inputPrefix}-swatch`;
    const errorId = `${inputPrefix}-error`;
    const nameControl = `<input type="text" class="app-input-text" id="${nameId}" data-sw-field="customName" aria-describedby="${errorId}">`;
    const colorControl = `<div class="field-with-actions"><input type="text" class="app-input-text" id="${colorId}" data-sw-field="customColor" data-color-swatch-id="${swatchId}" aria-describedby="${errorId}"><div class="field-actions"><button type="button" class="app-btn app-btn-subtle field-btn" data-color-input-id="${colorId}" data-color-swatch-id="${swatchId}" data-win-toggle="modal" data-win-target="#ColorPickerDialog" aria-label="Choose workspace color"><span id="${swatchId}" class="color-swatch-small" aria-hidden="true"></span></button></div></div>`;
    // One compact cell of the 3 x 3 map: direction and reset on top, then the name and the color. Empty fields use the defaults, shown as placeholders.
    element.innerHTML = `<div class="synthetic-workspace-head"><span data-sw-direction></span><button type="button" class="app-btn app-btn-subtle synthetic-workspace-reset" data-sw-reset title="Reset name and color" aria-label="Reset name and color">&#x21BA;</button></div><label class="visually-hidden" for="${nameId}">Name</label>${nameControl}<label class="visually-hidden" for="${colorId}">Color</label>${colorControl}<p class="ui-field-error" id="${errorId}" data-sw-row-error role="alert"></p>`;
    return { element, workspaceId, name: element.querySelector('[data-sw-field="customName"]'), color: element.querySelector('[data-sw-field="customColor"]'),
      swatch: element.querySelector('.color-swatch-small'), direction: element.querySelector('[data-sw-direction]'), error: element.querySelector('[data-sw-row-error]'),
      saved: { customName: '', customColor: '' }, versions: { customName: 0, customColor: 0 }, dirty: new Set(), pending: false, queuedRequest: null, defaultColor: '' };
  }

  _updateRow(row, workspace) {
    row.saved = { customName: `${workspace.customName || ''}`, customColor: `${workspace.customColor || ''}` };
    row.defaultColor = workspace.defaultColor || '';
    row.direction.textContent = `${workspace.badge || ''} ${workspace.directionLabel || workspace.slot || ''}`.trim();
    // The slot places the cell in the 3 x 3 map, as in the overview.
    if (row.element.style && /^(?:nw|n|ne|w|e|sw|s|se)$/.test(`${workspace.slot}`)) {
      row.element.style.gridArea = workspace.slot;
      row.element.style.setProperty?.('--sw-color', `${workspace.color || workspace.defaultColor || 'transparent'}`);
    }
    row.name.placeholder = workspace.badge || workspace.directionLabel || '';
    row.color.placeholder = row.defaultColor;
    row.color.dataset.colorDefault = row.defaultColor;
    for (const [field, input] of [['customName', row.name], ['customColor', row.color]]) {
      if (!row.dirty.has(field) && document.activeElement !== input) this._setValue(input, row.saved[field]);
    }
    this._paintSwatch(row);
  }

  _updateButtons() {
    if (!this.root) return;
    const editable = !!this.settings?.canEdit && !this.hostBridge.readOnly;
    for (const row of this.rows.values()) {
      row.name.disabled = !editable;
      row.color.disabled = !editable;
      row.element.querySelectorAll('button').forEach((button) => { button.disabled = !editable; });
    }
    const loading = this.settings?.status === 'loading';
    this.root.querySelector('[data-sw-action="overview"]').disabled = loading || !this.settings?.canOpenOverview || !!this.hostBridge.readOnly || this.actionPending;
    this.root.querySelector('[data-sw-action="restore"]').disabled = loading || !this.settings?.canRestoreWindows || !!this.hostBridge.readOnly || this.actionPending;
  }

  _rowForInput(input) {
    const element = input?.closest('[data-workspace-id]');
    return element ? this.rows.get(element.dataset.workspaceId) : null;
  }

  _onInput(event) {
    const field = event.target?.dataset?.swField;
    if (field !== 'customName' && field !== 'customColor') return;
    const row = this._rowForInput(event.target);
    if (!row) return;
    row.versions[field] += 1;
    row.dirty.add(field);
    row.error.textContent = '';
    if (field === 'customColor') this._paintSwatch(row);
  }

  _onChange(event) {
    if (!event.target?.dataset?.swField) return;
    this._onInput(event);
    const row = this._rowForInput(event.target);
    if (row) void this._saveRow(row);
  }

  _onClick(event) {
    const action = event.target.closest('[data-sw-action]');
    if (action) {
      void this._runAction(action.dataset.swAction);
      return;
    }
    const reset = event.target.closest('[data-sw-reset]');
    const row = reset ? this._rowForInput(reset) : null;
    if (row) void this._saveRow(row, true);
  }

  _saveRow(row, reset = false) {
    if (!this.settings?.canEdit || this.hostBridge.readOnly) return;
    const customColor = reset ? '' : this._normalizeColor(row.color.value);
    if (customColor === null) {
      row.error.textContent = 'Use six hex digits for the color, or leave it empty.';
      return;
    }
    const request = { reset, customName: reset ? '' : row.name.value, customColor, versions: { ...row.versions } };
    if (row.pending) {
      row.queuedRequest = request;
      return;
    }
    return this._saveRequest(row, request);
  }

  async _saveRequest(row, request) {
    row.pending = true;
    try {
      const result = await (request.reset ? this.hostBridge.resetSyntheticWorkspaceAppearance(row.workspaceId)
        : this.hostBridge.saveSyntheticWorkspaceAppearance(row.workspaceId, request.customName, request.customColor));
      if (this.rows.get(row.workspaceId) !== row) return;
      if (!result?.ok) throw new Error(result?.error || 'Could not save workspace settings.');
      if (!result.settings || !Array.isArray(result.settings.workspaces)) throw new Error('The application did not return updated workspace settings.');
      for (const field of ['customName', 'customColor']) {
        if (row.versions[field] === request.versions[field]) row.dirty.delete(field);
      }
      row.error.textContent = '';
      this._applySettings(result.settings);
    } catch (error) {
      for (const [field, input] of [['customName', row.name], ['customColor', row.color]]) {
        if (row.versions[field] !== request.versions[field]) continue;
        row.dirty.delete(field);
        this._setValue(input, row.saved[field]);
      }
      this._paintSwatch(row);
      row.error.textContent = error.message || 'Could not save workspace settings.';
    } finally {
      row.pending = false;
      const queued = row.queuedRequest;
      row.queuedRequest = null;
      if (queued && this.rows.get(row.workspaceId) === row && this.settings?.canEdit && !this.hostBridge.readOnly) void this._saveRequest(row, queued);
    }
  }

  async _runAction(command) {
    const allowed = command === 'overview' ? this.settings?.canOpenOverview : command === 'restore' && this.settings?.canRestoreWindows;
    if (!allowed || this.settings?.status === 'loading' || this.hostBridge.readOnly || this.actionPending) return;
    const requestRoot = this.root;
    this.actionPending = true;
    this.actionError = '';
    this._updateMessages();
    this._updateButtons();
    try {
      const result = await this.hostBridge.runSyntheticWorkspaceSettingsAction(command);
      if (this.root !== requestRoot) return;
      if (result?.settings) this._applySettings(result.settings);
      if (!result?.ok) throw new Error(result?.error || 'The workspace action could not run.');
    } catch (error) {
      if (this.root === requestRoot) {
        this.actionError = error.message || 'The workspace action could not run.';
        this._updateMessages();
      }
    } finally {
      if (this.root === requestRoot) {
        this.actionPending = false;
        this._updateButtons();
      }
    }
  }

  _normalizeColor(value) {
    const text = `${value || ''}`.trim();
    if (!text) return '';
    const match = /^(?:#|0x)?([0-9a-f]{6})$/i.exec(text);
    return match ? match[1].toUpperCase() : null;
  }

  _paintSwatch(row) {
    const color = this._normalizeColor(row.color.value) || this._normalizeColor(row.defaultColor);
    row.swatch.style.background = color ? `#${color}` : 'transparent';
  }

  _setValue(input, value) {
    if (input.value === value) return;
    const selectionStart = input.selectionStart;
    const selectionEnd = input.selectionEnd;
    input.value = value;
    if (document.activeElement === input && typeof selectionStart === 'number') {
      input.setSelectionRange(Math.min(selectionStart, value.length), Math.min(selectionEnd, value.length));
    }
  }
}
