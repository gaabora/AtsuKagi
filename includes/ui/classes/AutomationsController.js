class AutomationsController {
  constructor(hostBridge) {
    this.hostBridge = hostBridge;
    this.root = null;
    this.data = null;
    this.availableActions = [];
    this.actionLabels = {};
    this.draft = null;
    this.editorMode = '';
    this.message = '';
    this.messageKind = 'info';
    this.timetable = null;
    this.pointerPaint = null;
    this.pendingPageRequest = null;
    this.lastPageRequestToken = '';
    this.initialDraft = '';
    this.showErrors = false;
    this.pendingConfirmation = null;
  }

  applyState(state) {
    this.actionLabels = Object.fromEntries((state?.plugins?.pages || []).flatMap((page) => (page.actions || []).filter((action) => action.action && action.label).map((action) => [action.action, action.label])));
    this.availableActions = this._collectAvailableActions(state);
    this._capturePageRequest(state?.pageRequest);
    const section = document.getElementById('section-plugin-Automations');
    if (!section) return;

    let root = section.querySelector(':scope > [data-automations-controller]');
    if (!root) {
      root = document.createElement('div');
      root.setAttribute('data-automations-controller', '1');
      const actionsSlot = section.querySelector(':scope > [data-plugin-slot="actions"]');
      section.insertBefore(root, actionsSlot || null);
      this.root = root;
      this._bindEvents();
      this.load();
      return;
    }
    this.root = root;
    if (this.data) {
      this.render();
      this._applyPageRequest();
    }
  }

  load() {
    if (!this.root) return;
    try {
      const result = this.hostBridge.getAutomations();
      if (!result?.ok) throw new Error(result?.error || 'Could not load automations');
      this.data = {
        schemaVersion: Number(result.schemaVersion || 1),
        automations: Array.isArray(result.automations) ? result.automations : [],
        runtime: result.runtime || {}
      };
      if (Array.isArray(result.availableActions)) this.availableActions = [...new Set(result.availableActions.map((action) => `${action}`.trim()).filter(Boolean))].sort((firstAction, secondAction) => firstAction.localeCompare(secondAction));
      if (result.loadError) this._setMessage(result.loadError, 'error');
      this.render();
      if (!result.loadError) this._applyPageRequest();
    } catch (error) {
      this.data = { schemaVersion: 1, automations: [], runtime: {} };
      this._setMessage(error.message || `${error}`, 'error');
      this.render();
    }
  }

  _capturePageRequest(request) {
    if (!request || request.kind !== 'automation') return;
    const token = `${request.token || ''}`;
    if (!token || token === this.lastPageRequestToken) return;
    this.pendingPageRequest = { token, mode: `${request.mode || ''}`, automationId: `${request.automationId || ''}` };
  }

  _applyPageRequest() {
    if (!this.data || !this.pendingPageRequest) return;
    const request = this.pendingPageRequest;
    this.pendingPageRequest = null;
    this.lastPageRequestToken = request.token;
    const automation = this.data.automations.find((entry) => entry.id === request.automationId);
    if (!automation) {
      this.draft = null;
      this.timetable = null;
      this._setMessage(`Automation was not found: ${request.automationId}`, 'error');
      this.render();
      return;
    }

    if (this.draft && this.draft.id !== request.automationId && this.initialDraft !== JSON.stringify(this._stripUiFields(this.draft))) {
      this._requestConfirmation('switch', request.automationId);
      this.pendingConfirmation.request = request;
      return;
    }
    if (request.mode === 'edit') {
      if (!this.draft || this.draft.id !== request.automationId) this._openEditor(automation, 'edit');
      else {
        this.timetable = null;
        this.render();
      }
      return;
    }
    if (request.mode === 'extend') {
      if (!this.draft || this.draft.id !== request.automationId) this._openEditor(automation, 'edit');
      this._openTimetable(-1, 'extend');
    }
  }

  render() {
    if (!this.root || !this.data) return;
    const active = document.activeElement;
    const focusAttributes = this.root.contains(active) ? [...active.attributes].filter((attribute) => attribute.name.startsWith('data-') && !attribute.name.startsWith('data-win-')) : [];
    const focusScope = active?.closest('[data-trigger-index], [data-condition-id]');
    const scopeAttribute = focusScope?.hasAttribute('data-condition-id') ? 'data-condition-id' : 'data-trigger-index';
    const scopeSelector = focusScope ? `[${scopeAttribute}="${CSS.escape(focusScope.getAttribute(scopeAttribute))}"] ` : '';
    const focusSelector = focusAttributes.length ? scopeSelector + active.tagName.toLowerCase() + focusAttributes.map((attribute) => `[${attribute.name}="${CSS.escape(attribute.value)}"]`).join('') : '';
    const openDetails = [...this.root.querySelectorAll('details[open][data-detail-key]')].map((element) => element.dataset.detailKey);
    const schedulerSlots = [...this.root.closest('.settings-section').querySelectorAll('[data-plugin-slot="sections"], [data-plugin-slot="actions"], [data-plugin-slot="footer"]')];
    this.root.closest('.settings-section').classList.toggle('automation-is-editing', !!this.draft);
    this.root.innerHTML = `
      <div class="automation-runner">
        ${this.draft ? '<div id="automation-scheduler-settings" class="automation-scheduler-settings"></div>' : this._renderStatus()}
        ${this.message ? `<div role="status" class="automation-message automation-message-${this._escape(this.messageKind)}">${this._escape(this.message)}</div>` : ''}
        ${this.draft ? this._renderEditor() : this._renderToolbar() + this._renderList()}
        ${this.timetable?.open ? this._renderTimetable() : ''}
        ${this.pendingConfirmation ? this._renderConfirmation() : ''}
      </div>`;
    const schedulerPanel = this.root.querySelector('#automation-scheduler-settings');
    schedulerSlots.forEach((slot) => {
      if (slot.dataset.pluginSlot === 'actions' && slot.childElementCount) {
        const details = document.createElement('details');
        details.className = 'automation-details';
        details.dataset.detailKey = 'scheduler-actions';
        details.innerHTML = '<summary>Actions and hotkeys</summary>';
        details.append(slot);
        schedulerPanel.append(details);
      } else schedulerPanel.append(slot);
    });
    SettingsUi.prepare(this.root);
    this.root.querySelectorAll('details[data-detail-key]').forEach((element) => { if (openDetails.includes(element.dataset.detailKey)) element.open = true; });
    if (focusSelector) this.root.querySelector(focusSelector)?.focus({ preventScroll: true });
  }

  _renderStatus() {
    const runtime = this.data.runtime || {};
    const enabled = this.data.automations.filter((automation) => automation.enabled).length;
    const battery = runtime.battery || {};
    const batteryLabel = battery.hasBattery ? `${battery.percent}% ${battery.charging ? 'charging' : battery.powerSource || ''}` : 'No battery';
    const nextLabel = runtime.nextDue?.known ? `Next: ${runtime.nextDue.name} in ${this._formatDuration(runtime.nextDue.secondsUntil)}` : 'No known next run';
    return `<div class="automation-page-heading"><div><h2>Automations</h2><p class="automation-muted">Small rules that take care of everyday tasks.</p></div><button type="button" class="app-btn" data-automation-action="settings" aria-controls="automation-scheduler-settings" aria-expanded="${this.root.closest('.settings-section').classList.contains('show-automation-settings')}">Scheduler settings</button></div>
      <div id="automation-scheduler-settings" class="automation-scheduler-settings"></div>
      <div class="automation-status-bar"><span class="ui-status ${runtime.running ? 'is-on' : ''}">${runtime.running ? 'Scheduler on' : 'Scheduler off'}</span><span>${enabled} of ${this.data.automations.length} rules enabled</span>${!runtime.running ? '<span>Scheduled rules will not run.</span>' : ''}</div><div class="automation-quick-actions"><span>${this._escape(nextLabel)} · ${this._escape(batteryLabel)}</span><button type="button" class="app-btn" data-automation-action="show-battery-osd">Show battery information</button><button type="button" class="app-btn" data-automation-action="show-sleep-osd">Show sleep countdown</button></div>`;
  }

  _renderConfirmation() {
    const type = this.pendingConfirmation.type;
    const discards = type === 'discard' || type === 'switch';
    const title = discards ? 'Discard unsaved changes?' : type === 'delete' ? 'Delete this automation?' : 'Run without conditions?';
    const text = discards ? 'Your edits have not been saved.' : type === 'delete' ? 'This removes the saved rule.' : 'This performs the action now. Triggers and conditions are ignored.';
    return SettingsUi.dialog('automation-confirm', title, `<p id="automation-confirm-text">${text}</p>`, `<button type="button" class="app-btn" data-automation-action="dismiss-confirm">${discards ? 'Keep editing' : 'Cancel'}</button><button type="button" class="app-btn app-btn-primary" data-automation-action="accept-confirm">${discards ? 'Discard changes' : type === 'delete' ? 'Delete rule' : 'Run action'}</button>`);
  }

  _requestConfirmation(type, automationId = '') {
    this.pendingConfirmation = { type, automationId };
    this.render();
    this.root.querySelector('[data-automation-action="dismiss-confirm"]')?.focus();
  }

  _renderToolbar() {
    return `<div class="automation-toolbar"><button type="button" class="app-btn app-btn-primary" data-automation-action="add">+ New automation</button><details class="ui-menu automation-templates"><summary>Start from a template</summary><div class="ui-menu-items">
      ${[['keep-awake', 'Keep awake during work hours'], ['low-battery', 'Low battery warning'], ['fake-screensaver', 'Start a screensaver'], ['dismiss-popup', 'Dismiss a popup']].map(([key, label]) => `<button type="button" data-automation-action="template" data-template="${key}">${label}</button>`).join('')}
      </div></details></div>`;
  }

  _renderList() {
    const automations = this.data.automations || [];
    if (!automations.length) return `<div class="automation-empty"><span class="automation-empty-icon" aria-hidden="true">✦</span><h3>Your first automation starts here</h3><p>Choose when to run, add a condition, and pick an action.</p><button type="button" class="app-btn" data-automation-action="starter">Try a keep-awake rule</button></div>`;
    return `<div class="automation-cards">${automations.map((automation) => this._renderAutomationRow(automation)).join('')}</div>`;
  }

  _renderAutomationRow(automation) {
    const runtime = this.data.runtime?.automations?.[automation.id] || {};
    const errors = automation.validationErrors || [];
    const lastResult = runtime.lastResult;
    const lastLabel = runtime.running ? 'Running now' : lastResult?.time ? `Last run: ${lastResult.ok ? 'completed' : 'failed'} · ${this._formatTimestamp(lastResult.time)}` : 'No runs yet';
    return `<article class="automation-card ${errors.length ? 'is-invalid' : ''}" data-automation-id="${this._escape(automation.id)}">
      <div class="automation-card-top"><h3>${this._escape(automation.name)}</h3><label class="app-switch"><input type="checkbox" role="switch" aria-label="Enable ${this._escape(automation.name)}" data-automation-toggle="${this._escape(automation.id)}" ${automation.enabled ? 'checked' : ''}><span class="app-switch-view" aria-hidden="true"></span></label></div>
      <div class="automation-rule-summary"><p><span>When</span>${this._escape(this._triggerSummary(automation.triggers || []))}</p>${automation.conditions?.length ? `<p><span>Only if</span>${this._escape(this._conditionSummaryList(automation.conditions))}</p>` : ''}<p><span>Do</span>${this._escape(this._actionLabel(automation.action))}</p></div>
      ${errors.length ? `<p class="automation-field-error">${this._escape(errors.join(' '))}</p>` : ''}
      <div class="automation-card-bottom"><small>${this._escape(runtime.nextDue?.known && automation.enabled && this.data.runtime.running ? `Next check in ${this._formatDuration(runtime.nextDue.secondsUntil)}` : lastLabel)}</small><div class="automation-row-actions"><button type="button" class="app-btn" data-automation-action="edit" data-id="${this._escape(automation.id)}">Edit</button><button type="button" class="app-btn" title="Run now if the conditions pass" data-automation-action="run" data-id="${this._escape(automation.id)}">Run now</button><details class="ui-menu"><summary aria-label="More options for ${this._escape(automation.name)}">•••</summary><div class="ui-menu-items">
        ${[['duplicate', 'Make a copy'], ['extend', 'Extend schedule'], ['test', 'Run action without conditions'], ['delete', 'Delete automation']].map(([key, label]) => `<button type="button" ${key === 'delete' ? 'class="automation-danger"' : ''} data-automation-action="${key}" data-id="${this._escape(automation.id)}">${label}</button>`).join('')}
      </div></details></div></div></article>`;
  }

  _renderEditor() {
    const nameError = this.showErrors && !this.draft.name.trim();
    return `<div class="automation-editor" data-automation-editor>
      <div class="automation-editor-heading"><div><p class="automation-eyebrow">${this.editorMode === 'add' ? 'NEW RULE' : 'YOUR RULE'}</p><h2>${this.editorMode === 'add' ? 'Create an automation' : 'Edit automation'}</h2></div><button type="button" class="app-btn" data-automation-action="cancel-editor">Back to list</button></div>
      <section class="automation-editor-panel"><div class="automation-form-grid">${SettingsUi.field('automation-name', 'Name', `<input id="automation-name" class="app-input-text" aria-describedby="automation-name-error" placeholder="e.g. Keep awake at work" aria-label="Name" data-draft-field="name" aria-invalid="${!!nameError}" value="${this._escape(this.draft.name)}">`, '', nameError ? 'Give this automation a name.' : '')}<div class="automation-enable-field"><span id="automation-enabled-label">Enable this rule</span><label class="app-switch"><input type="checkbox" role="switch" aria-labelledby="automation-enabled-label" data-draft-field="enabled" ${this.draft.enabled ? 'checked' : ''}><span class="app-switch-view" aria-hidden="true"></span></label></div></div></section>
      <section class="automation-editor-panel"><div class="automation-section-heading"><h3><span class="automation-step">1</span>When</h3><button type="button" class="app-btn" data-automation-action="add-schedule">+ Add trigger</button></div><p class="automation-muted">Run when any of these triggers is due. Times use your computer's local time.</p><div class="automation-trigger-list">${this.draft.triggers.map((trigger, idx) => this._renderTrigger(trigger, idx)).join('') || '<p class="automation-field-error">Add at least one trigger.</p>'}</div></section>
      <section class="automation-editor-panel"><div class="automation-section-heading"><h3><span class="automation-step">2</span>Only if <small>optional</small></h3><button type="button" class="app-btn" data-automation-action="add-condition">+ Add condition</button></div><p class="automation-muted">All conditions below must be true. Leave empty to run without conditions.</p><div class="automation-condition-list">${this.draft.conditions.map((condition) => this._renderCondition(condition, 0)).join('')}</div><details data-detail-key="condition-tools" class="automation-details"><summary>More condition options</summary><div class="automation-inline-actions"><button type="button" class="app-btn" data-automation-action="add-or">Any of a group</button><button type="button" class="app-btn" data-automation-action="add-not">Exclude a condition</button></div></details></section>
      <section class="automation-editor-panel"><h3><span class="automation-step">3</span>Do this</h3>${this._renderActionPicker()}</section>
      <details data-detail-key="rule-options" class="automation-editor-panel automation-details"><summary>More settings</summary><div class="automation-options-grid">${this._renderOption('logRuns', 'Keep a run log')}${this._renderOption('notifyOnError', 'Notify me if the action fails')}${this._renderOption('catchUp', 'Run a missed schedule after startup or wake')}${this._renderOption('showInTray', 'Show in tray menu')}<label><span>When conditions stay true</span><select class="app-input-text" data-draft-option="conditionMode"><option value="each-trigger" ${this.draft.options.conditionMode === 'each-trigger' ? 'selected' : ''}>Run at every matching trigger</option><option value="on-enter" ${this.draft.options.conditionMode === 'on-enter' ? 'selected' : ''}>Run once, then wait for conditions to become false</option></select></label></div></details>
      <div class="automation-preview" aria-live="polite">${this._renderPreview()}</div>
      <div class="automation-editor-footer"><span>Changes apply after saving.</span><div><button type="button" class="app-btn" data-automation-action="cancel-editor">Cancel</button><button type="button" class="app-btn app-btn-primary" data-automation-action="save-editor">Save automation</button></div></div>
    </div>`;
  }

  _renderPreview() {
    const errors = this._validateAutomation(this.draft);
    return `<strong>Your rule</strong><p>${this._escape(this._automationPreview(this.draft))}</p><p class="automation-muted">${this._escape(this._nextRunPreview(this.draft))}${!this.draft.enabled ? ' This rule will be saved as off.' : ''}</p>${this.showErrors && errors.length ? `<div class="automation-validation">${errors.map((errorText) => `<div>${this._escape(errorText)}</div>`).join('')}</div>` : ''}`;
  }

  _scheduleFields(trigger) {
    const match = `${trigger.value}`.match(/^(\d+|\*) (\*|\d+(?:-\d+)?) \* \* (\*|[0-7](?:[-,][0-7])*)$/);
    if (!match || Number(match[2].split('-').pop()) > 23 || (match[1] !== '*' && (Number(match[1]) > 59 || match[2] === '*' || match[2].includes('-')))) return trigger._schedule || { mode: 'custom' };
    const hours = match[2] === '*' ? ['0', '23'] : match[2].split('-');
    let days;
    try { days = [...this._parseCron(trigger.value).fields[4].values]; } catch { return { mode: 'custom' }; }
    return { mode: match[1] === '*' ? 'hours' : 'time', time: `${hours[0].padStart(2, '0')}:${match[1].padStart(2, '0')}`, start: hours[0], end: hours[1] || hours[0], days };
  }

  _renderTrigger(trigger, idx) {
    const schedule = trigger.type === 'schedule';
    const fields = schedule ? this._scheduleFields(trigger) : { mode: 'interval' };
    const mode = trigger._mode || fields.mode;
    let inputs = '';
    if (mode === 'interval') inputs = `<label><span>Check every, seconds</span><input class="app-input-text" type="number" min="1" max="59.999" step="0.001" data-trigger-seconds value="${Number(trigger.value) / 1000}"></label><p class="automation-muted">For checks faster than a minute. For longer intervals, use a schedule.</p>`;
    else if (mode === 'custom') inputs = `<label><span>Cron expression</span><input class="app-input-text" data-trigger-field="value" value="${this._escape(trigger.value)}" placeholder="minute hour day month weekday"></label><p class="automation-muted">Five fields: minute, hour, day of month, month, weekday.</p>`;
    else inputs = `${mode === 'time' ? `<label><span>At local time</span><input class="app-input-text" type="time" data-schedule-field="time" value="${fields.time || '09:00'}"></label>` : `<div class="automation-two-columns"><label><span>From hour</span><input class="app-input-text" type="number" min="0" max="23" data-schedule-field="start" value="${fields.start ?? 8}"></label><label><span>Through hour (included)</span><input class="app-input-text" type="number" min="0" max="23" data-schedule-field="end" value="${fields.end ?? 17}"></label></div>`}${SettingsUi.dayPicker(fields.days)}`;
    const error = this._triggerError(trigger);
    return `<div class="automation-trigger" data-trigger-index="${idx}"><div class="automation-section-heading"><strong>Trigger ${idx + 1}</strong><button type="button" class="app-btn" data-automation-action="delete-trigger" data-trigger-index="${idx}" aria-label="Remove trigger ${idx + 1}">Remove</button></div><label><span>When to check</span><select class="app-input-text" aria-label="When to check" data-trigger-mode>${[['time', 'At a set time'], ['hours', 'Every minute during selected hours'], ['interval', 'Every few seconds'], ['custom', 'Custom schedule (cron)']].map(([key, label]) => `<option value="${key}" ${mode === key ? 'selected' : ''}>${label}</option>`).join('')}</select></label>${inputs}<p class="automation-trigger-preview ${error ? 'automation-field-error' : 'automation-muted'}">${this._escape(error || (schedule ? this._cronPreview(trigger.value) : this._intervalPreview(trigger.value)))}</p><details class="automation-details" data-detail-key="trigger-${idx}"><summary>More trigger options</summary><label><span>Stop after this date (optional)</span><input class="app-input-text" type="date" data-trigger-field="expires" value="${this._escape(trigger.expires || '')}"></label><div class="automation-inline-actions">${schedule ? `<button type="button" class="app-btn" data-automation-action="timetable" data-trigger-index="${idx}">Weekly grid</button>` : ''}<button type="button" class="app-btn" data-automation-action="duplicate-trigger" data-trigger-index="${idx}">Copy trigger</button></div></details></div>`;
  }

  _triggerError(trigger) {
    if (trigger.expires && !this._validDate(trigger.expires)) return 'Choose a valid stop date.';
    if (trigger.type === 'interval') {
      const interval = Number(trigger.value);
      return Number.isInteger(interval) && interval >= 1000 && interval < 60000 ? '' : 'Use an interval from 1 to 59.999 seconds.';
    }
    try { this._parseCron(trigger.value); }
    catch (error) { return trigger._schedule?.days?.length === 0 ? 'Select at least one day.' : error.message; }
    return '';
  }

  _actionLabel(actionString) {
    const labels = { PreventSleep: 'Keep the computer awake', ShowLowBatteryOsd: 'Show battery information', ShowTimeUntilSleep: 'Show time until sleep', StartFakeScreensaver: 'Start the black screensaver', StopFakeScreensaver: 'Stop the screensaver', DismissMatchingWindows: 'Dismiss matching windows' };
    const name = this._actionName(actionString);
    return this.actionLabels[name] || labels[name] || name.replace(/([a-z])([A-Z])/g, '$1 $2') || 'Choose an action';
  }

  _renderActionPicker() {
    const name = this._actionName(this.draft.action);
    const simpleActions = ['PreventSleep', 'ShowLowBatteryOsd', 'ShowTimeUntilSleep', 'StartFakeScreensaver', 'StopFakeScreensaver'];
    const isSimple = simpleActions.includes(name) && this.draft.action === `${name}()`;
    const args = this._dismissArguments(this.draft.action);
    const actionError = this._actionError();
    const unavailable = name && !this.availableActions.includes(name) ? `<option selected data-unavailable-action value="${this._escape(name)}">${this._escape(name)} (unavailable)</option>` : '';
    const parameters = this._renderActionParameters(args);
    return `<label><span>Action</span><select class="app-input-text" aria-label="Action" aria-invalid="${!!actionError}" data-action-choice>${unavailable}<option value="">Choose an action</option>${this.availableActions.map((action) => `<option value="${this._escape(action)}" ${name === action ? 'selected' : ''}>${this._escape(this._actionLabel(`${action}()`))}</option>`).join('')}</select></label><div data-action-parameters>${parameters}</div><details class="automation-details" data-detail-key="action-command" ${this.draft.action && !isSimple && !args ? 'open' : ''}><summary>Action command and parameters</summary><p class="automation-muted">Other actions with parameters use the same command format as hotkeys. Existing commands are kept as entered.</p><label><span>Command</span><input class="app-input-text" data-draft-field="action" value="${this._escape(this.draft.action)}" placeholder="ActionName()"></label></details><small class="automation-field-error" data-action-error>${this._escape(actionError)}</small>`;
  }

  _actionError() {
    return this.showErrors ? this._validateAutomation(this.draft).find((errorText) => /^(Action|Unknown action|Window selector|Choose a key)/.test(errorText)) || '' : '';
  }

  _renderActionParameters(args) {
    return args ? `<label><span>Window selector</span><input class="app-input-text" data-action-param="0" value="${this._escape(args[0])}" placeholder="e.g. ahk_exe notepad.exe"></label><label><span>Key to send</span><input class="app-input-text" data-action-param="1" value="${this._escape(args[1])}" placeholder="{Escape}"></label><p class="automation-muted">Sends the key to matching windows without bringing them to the front.</p>` : '';
  }

  _dismissArguments(action) {
    const match = `${action}`.match(/^DismissMatchingWindows\(([^,()]*),\s*([^,()]*)\)$/);
    return match ? [match[1].trim(), match[2].trim()] : null;
  }

  _renderCondition(condition, depth) {
    this._ensureConditionUiIds(condition);
    const conditionId = condition._uiId;
    if (condition.type === 'or') {
      const children = Array.isArray(condition.value) ? condition.value.map((child) => this._renderCondition(child, depth + 1)).join('') : '';
      return `<div class="automation-condition automation-condition-group" data-condition-id="${conditionId}" style="--condition-depth:${depth}"><div class="automation-condition-title"><strong>Any of these is true</strong><div><button type="button" data-automation-action="add-condition-child" data-condition-id="${conditionId}">Add condition</button><button type="button" data-automation-action="wrap-condition-not" data-condition-id="${conditionId}">Exclude group</button><button type="button" data-automation-action="delete-condition" data-condition-id="${conditionId}">Remove</button></div></div>${children || '<p class="automation-muted">Add at least one condition.</p>'}</div>`;
    }
    if (condition.type === 'not') {
      const child = condition.value && typeof condition.value === 'object' ? this._renderCondition(condition.value, depth + 1) : '';
      return `<div class="automation-condition automation-condition-group" data-condition-id="${conditionId}" style="--condition-depth:${depth}"><div class="automation-condition-title"><strong>This must be false</strong><button type="button" data-automation-action="delete-condition" data-condition-id="${conditionId}">Remove</button></div>${child}</div>`;
    }

    const typeOptions = this._conditionTypes().map((entry) => `<option value="${entry.value}" ${condition.type === entry.value ? 'selected' : ''}>${this._escape(entry.label)}</option>`).join('');
    const input = condition.type === 'charging'
      ? `<label class="automation-check"><input type="checkbox" data-condition-field="value" ${condition.value ? 'checked' : ''}><span>Required</span></label>`
      : condition.type === 'power-source'
        ? `<select class="app-input-text" data-condition-field="value"><option value="battery" ${condition.value === 'battery' ? 'selected' : ''}>Battery</option><option value="ac" ${condition.value === 'ac' ? 'selected' : ''}>AC power</option></select>`
        : `<input class="app-input-text" aria-label="${this._escape(this._conditionTypes().find((entry) => entry.value === condition.type)?.label || 'Condition value')}" data-condition-field="value" ${condition.type === 'idle' ? 'data-condition-seconds step="0.001"' : ''} type="${this._conditionUsesNumber(condition.type) ? 'number' : 'text'}" ${this._conditionUsesNumber(condition.type) ? 'min="0"' : 'placeholder="e.g. ahk_exe notepad.exe"'} value="${this._escape(condition.type === 'idle' ? Number(condition.value) / 1000 : condition.value ?? '')}">`;
    return `<div class="automation-condition" data-condition-id="${conditionId}" style="--condition-depth:${depth}"><select class="app-input-text" aria-label="Condition type" data-condition-field="type">${typeOptions}</select>${input}<button type="button" data-automation-action="wrap-condition-not" data-condition-id="${conditionId}">Exclude</button><button type="button" data-automation-action="delete-condition" data-condition-id="${conditionId}">Remove</button></div>`;
  }

  _renderOption(key, label) {
    return `<label class="automation-check"><input type="checkbox" data-draft-option="${this._escape(key)}" ${this.draft.options[key] ? 'checked' : ''}><span>${this._escape(label)}</span></label>`;
  }

  _renderTimetable() {
    const expressions = this._selectionToCron(this.timetable.selection);
    return SettingsUi.dialog('automation-timetable', this.timetable.mode === 'extend' ? 'Extend schedule' : 'Weekly timetable', `
      <p>Select hours with the pointer, Enter, or Space. Day and hour headers toggle a full row or column.</p>
      <p class="field-description">Checks run every minute in selected hours. Applying replaces the current trigger and its minute setting.</p>
      ${SettingsUi.weeklyGrid(this.timetable.selection)}
      <label class="ui-field"><span>Stop date ${this.timetable.mode === 'extend' ? '(required)' : '(optional)'}</span><input class="app-input-text" type="date" data-timetable-expiry value="${this._escape(this.timetable.expiry || '')}"></label>
      <div class="automation-timetable-footer"><strong>Generated cron</strong><code>${this._escape(expressions.join(' | ') || 'Select at least one hour')}</code></div>`, `
      <button type="button" class="app-btn" data-automation-action="close-timetable">Cancel</button>
      <button type="button" class="app-btn" data-automation-action="clear-timetable">Clear</button>
      <button type="button" class="app-btn app-btn-primary" data-automation-action="apply-timetable">Apply</button>`, true);
  }


  _bindEvents() {
    this.root.addEventListener('click', (event) => this._handleClick(event));
    this.root.addEventListener('input', (event) => this._handleInput(event));
    this.root.addEventListener('change', (event) => this._handleChange(event));
    this.root.addEventListener('pointerdown', (event) => this._handlePointerDown(event));
    this.root.addEventListener('pointerover', (event) => this._handlePointerOver(event));
    document.addEventListener('pointerup', () => { this.pointerPaint = null; });
    this.root.addEventListener('keydown', (event) => {
      SettingsUi.trapModalFocus(this.root, event);
      if (event.key !== 'Escape') return;
      if (this.pendingConfirmation) { this.pendingConfirmation = null; this.render(); }
      else if (this.timetable) this._closeTimetable();
      else this.root.querySelectorAll('.ui-menu[open]').forEach((element) => { element.open = false; });
    });
  }

  _handleClick(event) {
    this.root.querySelectorAll('.ui-menu[open]').forEach((element) => { if (!element.contains(event.target)) element.open = false; });
    const timeCell = event.target.closest('.ui-week-cell');
    if (timeCell && this.timetable) {
      if (event.detail === 0) {
        const dayIdx = Number(timeCell.dataset.timeDay);
        const hour = Number(timeCell.dataset.timeHour);
        this._paintTimetableCell(dayIdx, hour, !this.timetable.selection[dayIdx][hour]);
      }
      return;
    }
    const dayHeader = event.target.closest('.ui-week-day[data-time-day]');
    if (dayHeader && this.timetable) {
      event.preventDefault();
      const dayIdx = Number(dayHeader.dataset.timeDay);
      const enabled = this.timetable.selection[dayIdx].some((cellEnabled) => !cellEnabled);
      this.timetable.selection[dayIdx].fill(enabled);
      this.render();
      return;
    }
    const hourHeader = event.target.closest('.ui-week-hour[data-time-hour]');
    if (hourHeader && this.timetable) {
      event.preventDefault();
      const hour = Number(hourHeader.dataset.timeHour);
      const enabled = this.timetable.selection.some((day) => !day[hour]);
      this.timetable.selection.forEach((day) => { day[hour] = enabled; });
      this.render();
      return;
    }
    const actionButton = event.target.closest('[data-automation-action]');
    if (!actionButton || !this.root.contains(actionButton)) return;
    event.preventDefault();
    const action = actionButton.dataset.automationAction;
    const automationId = actionButton.dataset.id || '';
    const triggerIndex = Number(actionButton.dataset.triggerIndex);
    const conditionId = actionButton.dataset.conditionId || '';
    const actions = {
      'dismiss-confirm': () => { this.pendingConfirmation = null; this.render(); },
      'accept-confirm': () => {
        const pending = this.pendingConfirmation;
        this.pendingConfirmation = null;
        if (pending.type === 'discard') this._closeEditor(true);
        else if (pending.type === 'switch') {
          this.pendingPageRequest = pending.request;
          this.draft = null;
          this._applyPageRequest();
        }
        else if (pending.type === 'delete') this._deleteAutomation(pending.automationId, true);
        else this._runCommand('test', pending.automationId, true);
        pending.afterAccept?.();
      },
      settings: () => {
        const section = this.root.closest('.settings-section');
        section.classList.toggle('show-automation-settings');
        actionButton.setAttribute('aria-expanded', section.classList.contains('show-automation-settings'));
      },
      template: () => this._openEditor(this._exampleAutomation(actionButton.dataset.template), 'add'),
      starter: () => this._openEditor(this._exampleAutomation('keep-awake'), 'add'),
      add: () => this._openEditor(this._emptyAutomation(), 'add'),
      edit: () => this._editAutomation(automationId),
      duplicate: () => this._duplicateAutomation(automationId),
      run: () => this._runCommand('run', automationId),
      test: () => this._runCommand('test', automationId),
      extend: () => this._extendAutomation(automationId),
      delete: () => this._deleteAutomation(automationId),
      'save-editor': () => this._saveEditor(),
      'cancel-editor': () => this._closeEditor(),
      'add-schedule': () => this._addTrigger('schedule'),
      'add-interval': () => this._addTrigger('interval'),
      timetable: () => this._openTimetable(triggerIndex, 'edit'),
      'duplicate-trigger': () => this._duplicateTrigger(triggerIndex),
      'delete-trigger': () => this._deleteTrigger(triggerIndex),
      'add-condition': () => this._addTopCondition(this._newLeafCondition()),
      'add-or': () => this._addTopCondition(this._newOrCondition()),
      'add-not': () => this._addTopCondition(this._newNotCondition()),
      'add-condition-child': () => this._addConditionChild(conditionId),
      'wrap-condition-not': () => this._wrapConditionNot(conditionId),
      'delete-condition': () => this._deleteCondition(conditionId),
      'close-timetable': () => this._closeTimetable(),
      'apply-timetable': () => this._applyTimetable(),
      'clear-timetable': () => this._clearTimetable(),
      'show-battery-osd': () => this._showOsd('battery'),
      'show-sleep-osd': () => this._showOsd('sleep')
    };
    if (actions[action]) actions[action]();
  }

  _handleInput(event) {
    if (event.target.matches('[data-timetable-expiry]') && this.timetable) {
      this.timetable.expiry = event.target.value;
      return;
    }
    if (!this.draft) return;
    this._syncDraftInput(event.target);
    this._refreshEditorPreview(event.target);
  }

  _handleChange(event) {
    if (event.target.matches('[data-timetable-expiry]') && this.timetable) {
      this.timetable.expiry = event.target.value;
      return;
    }
    const toggle = event.target.closest('[data-automation-toggle]');
    if (toggle) {
      this._toggleAutomation(toggle.dataset.automationToggle, toggle.checked);
      return;
    }
    if (!this.draft) return;
    this._syncDraftInput(event.target);
    if (event.target.matches('select, [data-day-value]')) this.render();
  }

  _handlePointerDown(event) {
    const cell = event.target.closest('[data-time-day][data-time-hour]');
    if (!cell || !this.timetable) return;
    event.preventDefault();
    const dayIdx = Number(cell.dataset.timeDay);
    const hour = Number(cell.dataset.timeHour);
    const enabled = !this.timetable.selection[dayIdx][hour];
    this.pointerPaint = { enabled };
    this._paintTimetableCell(dayIdx, hour, enabled);
  }

  _handlePointerOver(event) {
    if (!this.pointerPaint || !this.timetable) return;
    const cell = event.target.closest('[data-time-day][data-time-hour]');
    if (!cell) return;
    this._paintTimetableCell(Number(cell.dataset.timeDay), Number(cell.dataset.timeHour), this.pointerPaint.enabled);
  }

  _syncDraftInput(target) {
    if (target.matches('[data-action-choice]')) {
      this.draft.action = target.value === 'DismissMatchingWindows' ? 'DismissMatchingWindows(, {Escape})' : target.value ? `${target.value}()` : '';
      return;
    }
    if (target.hasAttribute('data-action-param')) {
      const args = [...this.root.querySelectorAll('[data-action-param]')].map((element) => element.value);
      this.draft.action = `DismissMatchingWindows(${args.join(', ')})`;
      const command = this.root.querySelector('[data-draft-field="action"]');
      if (command) command.value = this.draft.action;
      return;
    }
    const triggerRow = target.closest('[data-trigger-index]');
    if (triggerRow && target.matches('[data-trigger-mode], [data-trigger-seconds], [data-schedule-field], [data-day-value]')) {
      const trigger = this.draft.triggers[Number(triggerRow.dataset.triggerIndex)];
      if (target.matches('[data-trigger-mode]')) {
        trigger.type = target.value === 'interval' ? 'interval' : 'schedule';
        trigger.value = target.value === 'interval' ? 1000 : target.value === 'hours' ? '* 8-17 * * 1-5' : '0 9 * * *';
        trigger._mode = target.value;
        delete trigger._schedule;
      } else if (target.matches('[data-trigger-seconds]')) trigger.value = Math.round(Number(target.value) * 1000);
      else {
        const days = [...triggerRow.querySelectorAll('[data-day-value]:checked')].map((element) => element.dataset.dayValue).join(',');
        const time = triggerRow.querySelector('[data-schedule-field="time"]')?.value.split(':');
        const start = triggerRow.querySelector('[data-schedule-field="start"]')?.value;
        const end = triggerRow.querySelector('[data-schedule-field="end"]')?.value;
        trigger._schedule = { mode: time ? 'time' : 'hours', time: time?.join(':'), start, end, days: days ? days.split(',').map(Number) : [] };
        trigger.value = time ? `${Number(time[1])} ${Number(time[0])} * * ${days || '-'}` : `* ${start}-${end} * * ${days || '-'}`;
      }
      return;
    }
    if (target.dataset.draftField) {
      this.draft[target.dataset.draftField] = target.type === 'checkbox' ? target.checked : target.value;
      return;
    }
    if (target.dataset.draftOption) {
      this.draft.options[target.dataset.draftOption] = target.type === 'checkbox' ? target.checked : target.value;
      return;
    }
    const triggerElement = target.closest('[data-trigger-index]');
    if (triggerElement && target.dataset.triggerField) {
      const trigger = this.draft.triggers[Number(triggerElement.dataset.triggerIndex)];
      const field = target.dataset.triggerField;
      trigger[field] = field === 'value' && trigger.type === 'interval' ? Number(target.value) : target.value;
      if (field === 'type') {
        trigger.value = target.value === 'interval' ? 1000 : '* * * * *';
        delete trigger.expires;
      }
      if (field === 'expires' && !target.value) delete trigger.expires;
      return;
    }
    const conditionElement = target.closest('[data-condition-id]');
    if (conditionElement && target.dataset.conditionField) {
      const condition = this._findCondition(conditionElement.dataset.conditionId)?.condition;
      if (!condition) return;
      if (target.dataset.conditionField === 'type') {
        condition.type = target.value;
        condition.value = this._defaultConditionValue(target.value);
      } else {
        condition.value = target.hasAttribute('data-condition-seconds') ? Math.round(Number(target.value) * 1000) : target.type === 'checkbox' ? target.checked : this._conditionUsesNumber(condition.type) ? Number(target.value) : target.value;
      }
    }
  }

  _refreshEditorPreview(target) {
    const triggerElement = target.closest('[data-trigger-index]');
    if (triggerElement) {
      const trigger = this.draft.triggers[Number(triggerElement.dataset.triggerIndex)];
      const previewElement = triggerElement.querySelector('.automation-trigger-preview');
      if (previewElement) {
        const error = this._triggerError(trigger);
        previewElement.textContent = error || (trigger.type === 'schedule' ? this._cronPreview(trigger.value) : this._intervalPreview(trigger.value));
        previewElement.classList.toggle('automation-field-error', !!error);
        previewElement.classList.toggle('automation-muted', !error);
      }
    }
    const previewRoot = this.root.querySelector('.automation-preview');
    if (!previewRoot) return;
    previewRoot.innerHTML = this._renderPreview();
    if (this.message === 'Check the rule below before saving.' && !this._validateAutomation(this.draft).length) {
      this._clearMessage();
      this.root.querySelector('.automation-message')?.remove();
    }
    const nameError = this.root.querySelector('#automation-name-error');
    if (nameError) nameError.textContent = this.showErrors && !this.draft.name.trim() ? 'Give this automation a name.' : '';
    const nameInput = this.root.querySelector('[data-draft-field="name"]');
    nameInput?.setAttribute('aria-invalid', this.showErrors && !this.draft.name.trim());
    const actionSelect = this.root.querySelector('[data-action-choice]');
    const actionError = this._actionError();
    const actionName = this._actionName(this.draft.action);
    if (target.matches('[data-draft-field="action"]')) {
      actionSelect.querySelectorAll('[data-unavailable-action]').forEach((option) => option.remove());
      if (actionName && ![...actionSelect.options].some((option) => option.value === actionName)) {
        const option = new Option(`${actionName} (unavailable)`, actionName);
        option.setAttribute('data-unavailable-action', '');
        actionSelect.add(option);
      }
      actionSelect.value = actionName;
      this.root.querySelector('[data-action-parameters]').innerHTML = this._renderActionParameters(this._dismissArguments(this.draft.action));
    }
    actionSelect?.setAttribute('aria-invalid', !!actionError);
    this.root.querySelector('[data-action-error]').textContent = actionError;
  }

  _openEditor(automation, mode) {
    this.draft = this._clone(automation);
    this.draft.options = { catchUp: false, conditionMode: 'each-trigger', logRuns: true, notifyOnError: false, showInTray: false, ...(this.draft.options || {}) };
    this._ensureConditionUiIds(this.draft.conditions || []);
    this.editorMode = mode;
    this.initialDraft = JSON.stringify(this._stripUiFields(this.draft));
    this.showErrors = false;
    this.timetable = null;
    this._clearMessage();
    this.render();
  }

  _editAutomation(automationId) {
    const automation = this.data.automations.find((entry) => entry.id === automationId);
    if (automation) this._openEditor(automation, 'edit');
  }

  _closeEditor(confirmed = false) {
    if (!confirmed && this.draft && this.initialDraft !== JSON.stringify(this._stripUiFields(this.draft))) return this._requestConfirmation('discard');
    this.draft = null;
    this.editorMode = '';
    this.timetable = null;
    this._clearMessage();
    this.render();
  }

  _saveEditor() {
    const errors = this._validateAutomation(this.draft);
    if (errors.length) {
      this.showErrors = true;
      this._setMessage('Check the rule below before saving.', 'error');
      this.render();
      const invalid = this.root.querySelector('[aria-invalid="true"]');
      invalid?.focus();
      invalid?.scrollIntoView({ block: 'center' });
      return;
    }
    const persistedDraft = this._stripUiFields(this.draft);
    const automations = this.data.automations.map((automation) => automation.id === persistedDraft.id ? persistedDraft : automation);
    if (!automations.some((automation) => automation.id === persistedDraft.id)) automations.push(persistedDraft);
    this._saveCollection(automations, 'Automation saved.');
  }

  _duplicateAutomation(automationId) {
    const source = this.data.automations.find((entry) => entry.id === automationId);
    if (!source) return;
    const copy = this._clone(source);
    copy.id = this._newId();
    copy.name = `${copy.name} copy`;
    copy.enabled = false;
    delete copy.validationErrors;
    this._saveCollection([...this.data.automations, copy], 'Automation duplicated.');
  }

  _deleteAutomation(automationId, confirmed = false) {
    const automation = this.data.automations.find((entry) => entry.id === automationId);
    if (!automation) return;
    if (!confirmed) return this._requestConfirmation('delete', automationId);
    this._saveCollection(this.data.automations.filter((entry) => entry.id !== automationId), 'Automation deleted.');
  }

  _toggleAutomation(automationId, enabled) {
    try {
      const result = enabled ? this.hostBridge.enableAutomation(automationId) : this.hostBridge.disableAutomation(automationId);
      if (!result?.ok) throw new Error(result?.error || 'Could not change automation state');
      this._setMessage(enabled ? 'Automation enabled.' : 'Automation disabled.', 'success');
      this.load();
    } catch (error) {
      this._setMessage(error.message || `${error}`, 'error');
      this.load();
    }
  }

  _runCommand(command, automationId, confirmed = false) {
    if (command === 'test' && !confirmed) return this._requestConfirmation('test', automationId);
    try {
      const result = command === 'test' ? this.hostBridge.testAutomationAction(automationId) : this.hostBridge.runAutomation(automationId);
      if (!result?.ok) throw new Error(result?.error || 'Automation action failed');
      this._setMessage(command === 'test' ? 'Action test completed.' : 'Automation run completed.', 'success');
      this.load();
    } catch (error) {
      this._setMessage(error.message || `${error}`, 'error');
      this.load();
    }
  }

  _showOsd(kind) {
    try {
      const result = kind === 'battery' ? this.hostBridge.showLowBatteryOsd() : this.hostBridge.showTimeUntilSleep();
      if (!result?.ok) throw new Error(result?.error || 'Could not show OSD');
      this._setMessage('OSD shown.', 'success');
    } catch (error) {
      this._setMessage(error.message || `${error}`, 'error');
    }
    this.render();
  }

  _saveCollection(automations, successMessage) {
    try {
      const payload = { schemaVersion: this.data.schemaVersion || 1, automations: automations.map((automation) => this._stripUiFields(automation)) };
      const result = this.hostBridge.saveAutomations(payload);
      if (!result?.ok) {
        const problemText = Array.isArray(result?.problems) ? result.problems.flatMap((problem) => problem.errors || []).join('; ') : '';
        throw new Error(problemText || result?.error || 'Could not save automations');
      }
      this.draft = null;
      this.editorMode = '';
      this.timetable = null;
      this._setMessage(successMessage, 'success');
      this.load();
    } catch (error) {
      this._setMessage(error.message || `${error}`, 'error');
      this.render();
    }
  }

  _addTrigger(type) {
    this.draft.triggers.push(type === 'interval' ? { type: 'interval', value: 1000 } : { type: 'schedule', value: '0 9 * * *' });
    this.render();
  }

  _duplicateTrigger(triggerIndex) {
    const trigger = this.draft.triggers[triggerIndex];
    if (trigger) this.draft.triggers.splice(triggerIndex + 1, 0, this._clone(trigger));
    this.render();
  }

  _deleteTrigger(triggerIndex) {
    this.draft.triggers.splice(triggerIndex, 1);
    this.render();
  }

  _addTopCondition(condition) {
    this._ensureConditionUiIds(condition);
    this.draft.conditions.push(condition);
    this.render();
  }

  _addConditionChild(conditionId) {
    const match = this._findCondition(conditionId);
    if (match?.condition?.type !== 'or') return;
    match.condition.value.push(this._newLeafCondition());
    this.render();
  }

  _wrapConditionNot(conditionId) {
    const match = this._findCondition(conditionId);
    if (!match) return;
    const wrapped = { type: 'not', value: match.condition, _uiId: this._newUiId() };
    if (match.parentArray) match.parentArray[match.index] = wrapped;
    else if (match.parentCondition?.type === 'not') match.parentCondition.value = wrapped;
    this.render();
  }

  _deleteCondition(conditionId) {
    const match = this._findCondition(conditionId);
    if (!match) return;
    if (match.parentArray) match.parentArray.splice(match.index, 1);
    else if (match.parentCondition?.type === 'not') match.parentCondition.value = this._newLeafCondition();
    this.render();
  }

  _findCondition(conditionId) {
    const visit = (condition, parentArray, index, parentCondition) => {
      if (condition?._uiId === conditionId) return { condition, parentArray, index, parentCondition };
      if (condition?.type === 'or' && Array.isArray(condition.value)) {
        for (let childIdx = 0; childIdx < condition.value.length; childIdx += 1) {
          const match = visit(condition.value[childIdx], condition.value, childIdx, condition);
          if (match) return match;
        }
      } else if (condition?.type === 'not' && condition.value && typeof condition.value === 'object') {
        return visit(condition.value, null, 0, condition);
      }
      return null;
    };
    for (let conditionIdx = 0; conditionIdx < this.draft.conditions.length; conditionIdx += 1) {
      const match = visit(this.draft.conditions[conditionIdx], this.draft.conditions, conditionIdx, null);
      if (match) return match;
    }
    return null;
  }

  _extendAutomation(automationId) {
    const automation = this.data.automations.find((entry) => entry.id === automationId);
    if (!automation) return;
    this._openEditor(automation, 'edit');
    this._openTimetable(-1, 'extend');
  }

  _openTimetable(triggerIndex, mode) {
    const selection = Array.from({ length: 7 }, () => Array(24).fill(false));
    let expiry = '';
    if (mode === 'edit' && triggerIndex >= 0) {
      const trigger = this.draft.triggers[triggerIndex];
      expiry = trigger?.expires || '';
      this._cronToSelection(trigger?.value || '', selection);
    }
    this.timetable = { open: true, mode, triggerIndex, selection, expiry };
    this.render();
    this.root.querySelector('[data-automation-action="close-timetable"]')?.focus();
  }

  _closeTimetable() {
    this.timetable = null;
    this.pointerPaint = null;
    this.render();
  }

  _clearTimetable() {
    this.timetable.selection = Array.from({ length: 7 }, () => Array(24).fill(false));
    this.render();
  }

  _paintTimetableCell(dayIdx, hour, enabled) {
    if (dayIdx < 0 || dayIdx > 6 || hour < 0 || hour > 23) return;
    this.timetable.selection[dayIdx][hour] = enabled;
    const cell = this.root.querySelector(`[data-time-day="${dayIdx}"][data-time-hour="${hour}"]`);
    cell?.classList.toggle('is-active', enabled);
    cell?.setAttribute('aria-pressed', enabled);
    const code = this.root.querySelector('.automation-timetable-footer code');
    if (code) code.textContent = this._selectionToCron(this.timetable.selection).join(' | ') || 'Select at least one hour';
  }

  _applyTimetable() {
    const expressions = this._selectionToCron(this.timetable.selection);
    if (!expressions.length) {
      this._setMessage('Select at least one timetable cell.', 'error');
      this.render();
      return;
    }
    if (this.timetable.mode === 'extend' && !this._validDate(this.timetable.expiry)) {
      this._setMessage('A valid expiry date is required for Extend.', 'error');
      this.render();
      return;
    }
    if (this.timetable.mode === 'extend' && this.timetable.expiry < this._localDateText(new Date())) {
      this._setMessage('Extend expiry cannot be before today.', 'error');
      this.render();
      return;
    }
    const triggers = expressions.map((expression) => ({ type: 'schedule', value: expression, ...(this.timetable.expiry ? { expires: this.timetable.expiry } : {}) }));
    if (this.timetable.mode === 'extend') this.draft.triggers.push(...triggers);
    else this.draft.triggers.splice(this.timetable.triggerIndex, 1, ...triggers);
    this.timetable = null;
    this._setMessage('Timetable applied. Save the automation to keep it.', 'info');
    this.render();
  }

  _cronToSelection(expression, selection) {
    try {
      const parsed = this._parseCron(expression);
      if (parsed.fields[2].restricted || parsed.fields[3].restricted) return false;
      const days = parsed.fields[4].restricted ? [...parsed.fields[4].values] : [0, 1, 2, 3, 4, 5, 6];
      const dayToRow = { 1: 0, 2: 1, 3: 2, 4: 3, 5: 4, 6: 5, 0: 6 };
      days.forEach((dayValue) => parsed.fields[1].values.forEach((hour) => { selection[dayToRow[dayValue]][hour] = true; }));
      return true;
    } catch (error) {
      return false;
    }
  }

  _selectionToCron(selection) {
    const groups = new Map();
    selection.forEach((hours, dayIdx) => {
      const enabledHours = hours.map((enabled, hour) => enabled ? hour : -1).filter((hour) => hour >= 0);
      if (!enabledHours.length) return;
      const key = enabledHours.join(',');
      if (!groups.has(key)) groups.set(key, { hours: enabledHours, days: [] });
      groups.get(key).days.push(dayIdx);
    });
    return [...groups.values()].map((group) => `* ${this._compactNumbers(group.hours)} * * ${this._compactDays(group.days)}`);
  }

  _compactNumbers(values) {
    if (!values.length) return '*';
    const sortedValues = [...new Set(values)].sort((firstValue, secondValue) => firstValue - secondValue);
    const parts = [];
    let rangeStart = sortedValues[0];
    let previousValue = sortedValues[0];
    for (let valueIdx = 1; valueIdx <= sortedValues.length; valueIdx += 1) {
      const currentValue = sortedValues[valueIdx];
      if (currentValue === previousValue + 1) {
        previousValue = currentValue;
        continue;
      }
      parts.push(rangeStart === previousValue ? `${rangeStart}` : `${rangeStart}-${previousValue}`);
      rangeStart = currentValue;
      previousValue = currentValue;
    }
    return parts.join(',');
  }

  _compactDays(dayRows) {
    if (dayRows.length === 7) return '*';
    const cronDays = dayRows.map((dayIdx) => [1, 2, 3, 4, 5, 6, 0][dayIdx]);
    const weekdayValues = cronDays.filter((dayValue) => dayValue !== 0);
    const weekdayText = this._compactNumbers(weekdayValues);
    if (!cronDays.includes(0)) return weekdayText;
    return weekdayValues.length ? `${weekdayText},0` : '0';
  }

  _exampleAutomation(exampleId) {
    const base = this._emptyAutomation();
    if (exampleId === 'dismiss-popup') {
      base.name = 'Dismiss matching popup';
      base.triggers = [{ type: 'interval', value: 1000 }];
      base.conditions = [{ type: 'window-exists', value: 'ahk_class TRegCheckDlg' }];
      base.action = 'DismissMatchingWindows(ahk_class TRegCheckDlg, {Escape})';
    } else if (exampleId === 'low-battery') {
      base.name = 'Low battery warning';
      base.triggers = [{ type: 'interval', value: 30000 }];
      base.conditions = [{ type: 'power-source', value: 'battery' }, { type: 'battery-percent-at-most', value: 15 }];
      base.action = 'ShowLowBatteryOsd()';
      base.options.conditionMode = 'on-enter';
    } else if (exampleId === 'fake-screensaver') {
      base.name = 'Start fake screensaver at night';
      base.triggers = [{ type: 'schedule', value: '0 23 * * *' }];
      base.action = 'StartFakeScreensaver()';
    } else {
      base.name = 'Keep awake during work hours';
      base.triggers = [{ type: 'schedule', value: '* 8-17 * * 1-5' }];
      base.conditions = [{ type: 'idle', value: 10000 }];
      base.action = 'PreventSleep()';
    }
    return base;
  }

  _emptyAutomation() {
    return { id: this._newId(), name: '', enabled: true, triggers: [{ type: 'schedule', value: '0 9 * * *' }], conditions: [], action: '', options: { catchUp: false, conditionMode: 'each-trigger', logRuns: true, notifyOnError: false, showInTray: false } };
  }

  _newLeafCondition() {
    return { type: 'idle', value: 1000, _uiId: this._newUiId() };
  }

  _newOrCondition() {
    return { type: 'or', value: [this._newLeafCondition()], _uiId: this._newUiId() };
  }

  _newNotCondition() {
    return { type: 'not', value: this._newLeafCondition(), _uiId: this._newUiId() };
  }

  _conditionTypes() {
    return [
      { value: 'idle', label: 'No input for at least, seconds' },
      { value: 'window-exists', label: 'Window exists' },
      { value: 'window-active', label: 'Window is active' },
      { value: 'window-topmost', label: 'Window is topmost' },
      { value: 'power-source', label: 'Power source' },
      { value: 'battery-percent-at-most', label: 'Battery percent at most' },
      { value: 'battery-minutes-at-most', label: 'Battery minutes at most' },
      { value: 'charging', label: 'Charging' }
    ];
  }

  _defaultConditionValue(type) {
    if (type === 'idle') return 1000;
    if (type === 'battery-percent-at-most') return 15;
    if (type === 'battery-minutes-at-most') return 15;
    if (type === 'power-source') return 'battery';
    if (type === 'charging') return true;
    return '';
  }

  _conditionUsesNumber(type) {
    return ['idle', 'battery-percent-at-most', 'battery-minutes-at-most'].includes(type);
  }

  _validateAutomation(automation) {
    const errors = [];
    if (!`${automation.id || ''}`.trim()) errors.push('ID cannot be empty.');
    if (!`${automation.name || ''}`.trim()) errors.push('Name cannot be empty.');
    if (!`${automation.action || ''}`.trim()) errors.push('Action cannot be empty.');
    else if (this.availableActions.length && !this.availableActions.includes(this._actionName(automation.action))) errors.push(`Unknown action: ${this._actionName(automation.action) || automation.action}.`);
    const args = this._dismissArguments(automation.action);
    if (args && !args[0]) errors.push('Window selector cannot be empty.');
    if (args && !args[1]) errors.push('Choose a key to send to the matching windows.');
    if (!Array.isArray(automation.triggers) || !automation.triggers.length) errors.push('At least one trigger is required.');
    (automation.triggers || []).forEach((trigger, idx) => {
      if (trigger.type === 'interval') {
        const interval = Number(trigger.value);
        if (!Number.isInteger(interval) || interval < 1000 || interval >= 60000) errors.push(`Trigger ${idx + 1}: interval must be 1000-59999 ms.`);
      } else if (trigger.type === 'schedule') {
        try { this._parseCron(`${trigger.value || ''}`); } catch (error) { errors.push(`Trigger ${idx + 1}: ${error.message}.`); }
        if (trigger.expires && !this._validDate(trigger.expires)) errors.push(`Trigger ${idx + 1}: expiry date is invalid.`);
      } else errors.push(`Trigger ${idx + 1}: unsupported type.`);
    });
    (automation.conditions || []).forEach((condition, idx) => this._validateCondition(condition, 1, `Condition ${idx + 1}`, errors));
    if (automation.options?.conditionMode === 'on-enter' && !(automation.conditions || []).length) errors.push('Only when conditions become true requires a condition.');
    const duplicates = this.data.automations.filter((entry) => entry.id === automation.id && entry !== automation);
    if (this.editorMode === 'add' && duplicates.length) errors.push('Automation ID must be unique.');
    return errors;
  }

  _validateCondition(condition, depth, path, errors) {
    if (!condition || typeof condition !== 'object') {
      errors.push(`${path} must be an object.`);
      return;
    }
    if (depth > 3) errors.push(`${path} exceeds nesting depth 3.`);
    if (condition.type === 'or') {
      if (!Array.isArray(condition.value) || !condition.value.length) errors.push(`${path} OR group needs a condition.`);
      (condition.value || []).forEach((child, idx) => this._validateCondition(child, depth + 1, `${path}.OR ${idx + 1}`, errors));
      return;
    }
    if (condition.type === 'not') {
      this._validateCondition(condition.value, depth + 1, `${path}.NOT`, errors);
      return;
    }
    const knownTypes = this._conditionTypes().map((entry) => entry.value);
    if (!knownTypes.includes(condition.type)) errors.push(`${path} has unsupported type.`);
    if (['window-exists', 'window-active', 'window-topmost'].includes(condition.type) && !`${condition.value || ''}`.trim()) errors.push(`${path} window selector cannot be empty.`);
    if (condition.type === 'power-source' && !['ac', 'battery'].includes(condition.value)) errors.push(`${path} power source must be AC or battery.`);
    const ranges = { idle: [0, 2147483647], 'battery-percent-at-most': [0, 100], 'battery-minutes-at-most': [0, 10080] };
    if (ranges[condition.type]) {
      const numericValue = Number(condition.value);
      const [minimum, maximum] = ranges[condition.type];
      if (!Number.isInteger(numericValue) || numericValue < minimum || numericValue > maximum) errors.push(`${path} value must be ${minimum}-${maximum}.`);
    }
  }

  _parseCron(expression) {
    const fields = `${expression || ''}`.trim().split(/\s+/);
    if (fields.length !== 5) throw new Error('cron schedule must contain five fields');
    return { expression, fields: [this._parseCronField(fields[0], 0, 59), this._parseCronField(fields[1], 0, 23), this._parseCronField(fields[2], 1, 31), this._parseCronField(fields[3], 1, 12), this._parseCronField(fields[4], 0, 7, true)] };
  }

  _parseCronField(text, minimum, maximum, normalizeSunday = false) {
    const values = new Set();
    `${text}`.split(',').forEach((itemText) => {
      const itemParts = itemText.trim().split('/');
      if (!itemParts[0] || itemParts.length > 2) throw new Error(`invalid cron item ${itemText}`);
      const step = itemParts.length === 2 ? Number(itemParts[1]) : 1;
      if (!Number.isInteger(step) || step <= 0) throw new Error(`invalid cron step ${itemText}`);
      let rangeStart;
      let rangeEnd;
      if (itemParts[0] === '*') {
        rangeStart = minimum;
        rangeEnd = maximum;
      } else if (itemParts[0].includes('-')) {
        const rangeParts = itemParts[0].split('-');
        if (rangeParts.length !== 2) throw new Error(`invalid cron range ${itemText}`);
        rangeStart = Number(rangeParts[0]);
        rangeEnd = Number(rangeParts[1]);
      } else {
        rangeStart = Number(itemParts[0]);
        rangeEnd = itemParts.length === 2 ? maximum : rangeStart;
      }
      if (!Number.isInteger(rangeStart) || !Number.isInteger(rangeEnd) || rangeStart < minimum || rangeEnd > maximum || rangeStart > rangeEnd) throw new Error(`cron value is outside ${minimum}-${maximum}`);
      for (let currentValue = rangeStart; currentValue <= rangeEnd; currentValue += step) values.add(normalizeSunday && currentValue === 7 ? 0 : currentValue);
    });
    return { values, restricted: text !== '*' };
  }

  _cronPreview(expression) {
    try {
      const parsed = this._parseCron(expression);
      const fields = this._scheduleFields({ value: expression });
      if (fields.mode !== 'custom') {
        const days = fields.days.length === 7 ? 'every day' : this._weekdayNames(new Set(fields.days));
        return fields.mode === 'time' ? `At ${fields.time}, ${days}` : `Every minute from ${`${fields.start}`.padStart(2, '0')}:00 to ${`${fields.end}`.padStart(2, '0')}:59, ${days}`;
      }
      const minuteText = parsed.fields[0].values.size === 60 ? 'Every minute' : `Minute ${this._compactNumbers([...parsed.fields[0].values])}`;
      const hourText = parsed.fields[1].values.size === 24 ? 'all day' : `at hour ${this._compactNumbers([...parsed.fields[1].values])}`;
      const dayOfMonthText = parsed.fields[2].restricted ? `day ${this._compactNumbers([...parsed.fields[2].values])} of month` : '';
      const weekdayText = parsed.fields[4].restricted ? this._weekdayNames(parsed.fields[4].values) : '';
      const dayText = dayOfMonthText && weekdayText ? `on ${dayOfMonthText} or ${weekdayText}` : dayOfMonthText ? `on ${dayOfMonthText}` : weekdayText ? `on ${weekdayText}` : 'every day';
      const monthText = parsed.fields[3].restricted ? ` in month ${this._compactNumbers([...parsed.fields[3].values])}` : '';
      return `${minuteText}, ${hourText}, ${dayText}${monthText}`;
    } catch (error) {
      return error.message;
    }
  }

  _nextRunPreview(automation) {
    const now = new Date();
    let nextDate = null;
    let nextInterval = null;
    (automation.triggers || []).forEach((trigger) => {
      try {
        const interval = Number(trigger.value);
        if (trigger.type === 'interval' && (!Number.isInteger(interval) || interval < 1000 || interval >= 60000)) return;
        const candidate = trigger.type === 'interval' ? new Date(now.getTime() + interval) : this._findNextCron(this._parseCron(trigger.value));
        if (!candidate || (trigger.expires && (!this._validDate(trigger.expires) || candidate > new Date(`${trigger.expires}T23:59:59`)))) return;
        if (!nextDate || candidate < nextDate) {
          nextDate = candidate;
          nextInterval = trigger.type === 'interval' ? interval : null;
        }
      } catch (error) {
      }
    });
    if (nextInterval !== null) return `Next interval check in about ${nextInterval / 1000} seconds after the rule starts.`;
    return nextDate ? `Next schedule match: ${nextDate.toLocaleString()}.` : 'No upcoming check with the current triggers.';
  }

  _findNextCron(parsed) {
    const candidate = new Date();
    candidate.setSeconds(0, 0);
    candidate.setMinutes(candidate.getMinutes() + 1);
    for (let minuteOffset = 0; minuteOffset < 527040; minuteOffset += 1) {
      const fields = parsed.fields;
      const baseMatches = fields[0].values.has(candidate.getMinutes()) && fields[1].values.has(candidate.getHours()) && fields[3].values.has(candidate.getMonth() + 1);
      const dayOfMonthMatches = fields[2].values.has(candidate.getDate());
      const weekdayMatches = fields[4].values.has(candidate.getDay());
      const dayMatches = fields[2].restricted && fields[4].restricted ? dayOfMonthMatches || weekdayMatches : dayOfMonthMatches && weekdayMatches;
      if (baseMatches && dayMatches) return new Date(candidate);
      candidate.setMinutes(candidate.getMinutes() + 1);
    }
    return null;
  }

  _automationPreview(automation) {
    const triggerText = this._triggerSummary(automation.triggers || []);
    const conditionText = this._conditionSummaryList(automation.conditions || []);
    return `${triggerText}${conditionText ? `, only if ${conditionText}` : ''}. Then: ${this._actionLabel(automation.action)}.`;
  }

  _triggerSummary(triggers) {
    if (!triggers.length) return 'No trigger';
    return triggers.map((trigger) => `${trigger.type === 'schedule' ? this._cronPreview(trigger.value) : this._intervalPreview(trigger.value)}${trigger.expires ? ` (through ${trigger.expires})` : ''}`).join(' or ');
  }

  _intervalPreview(value) {
    const interval = Number(value);
    return Number.isInteger(interval) && interval >= 1000 && interval < 60000 ? `Every ${interval / 1000} ${interval === 1000 ? 'second' : 'seconds'}` : 'Use an interval from 1 to 59.999 seconds';
  }

  _conditionSummaryList(conditions) {
    return conditions.map((condition) => this._conditionSummary(condition)).join(' and ');
  }

  _conditionSummary(condition) {
    if (condition.type === 'or') return `(${(condition.value || []).map((child) => this._conditionSummary(child)).join(' or ')})`;
    if (condition.type === 'not') return `not (${this._conditionSummary(condition.value || {})})`;
    if (condition.type === 'idle') return `no input for at least ${Number(condition.value) / 1000} seconds`;
    if (condition.type === 'battery-percent-at-most') return `battery is at ${condition.value}% or below`;
    if (condition.type === 'battery-minutes-at-most') return `${condition.value} minutes of battery or less remain`;
    if (condition.type === 'charging') return condition.value ? 'the battery is charging' : 'the battery is not charging';
    if (condition.type === 'power-source') return condition.value === 'ac' ? 'the computer is plugged in' : 'the computer is on battery';
    const labels = Object.fromEntries(this._conditionTypes().map((entry) => [entry.value, entry.label]));
    return `${labels[condition.type] || condition.type} ${condition.value}`;
  }

  _weekdayNames(values) {
    const names = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    return [...values].sort((firstValue, secondValue) => firstValue - secondValue).map((dayValue) => names[dayValue]).join(', ');
  }

  _validDate(value) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(`${value || ''}`)) return false;
    const parsed = new Date(`${value}T00:00:00`);
    return !Number.isNaN(parsed.getTime()) && this._localDateText(parsed) === value;
  }

  _localDateText(date) {
    return `${date.getFullYear()}-${`${date.getMonth() + 1}`.padStart(2, '0')}-${`${date.getDate()}`.padStart(2, '0')}`;
  }

  _collectAvailableActions(state) {
    const actions = [];
    (state?.plugins?.pages || []).forEach((page) => (page.actions || []).forEach((action) => {
      const actionName = `${action.action || ''}`.trim();
      if (actionName && !actions.includes(actionName)) actions.push(actionName);
    }));
    return actions.sort((firstAction, secondAction) => firstAction.localeCompare(secondAction));
  }

  _actionName(actionString) {
    return `${actionString || ''}`.trim().match(/^([A-Za-z_][A-Za-z0-9_]*)\s*\(/)?.[1] || '';
  }

  _ensureConditionUiIds(value) {
    if (Array.isArray(value)) {
      value.forEach((condition) => this._ensureConditionUiIds(condition));
      return;
    }
    if (!value || typeof value !== 'object') return;
    if (!value._uiId) value._uiId = this._newUiId();
    if (value.type === 'or' && Array.isArray(value.value)) value.value.forEach((condition) => this._ensureConditionUiIds(condition));
    if (value.type === 'not') this._ensureConditionUiIds(value.value);
  }

  _stripUiFields(value) {
    if (Array.isArray(value)) return value.map((entry) => this._stripUiFields(entry));
    if (!value || typeof value !== 'object') return value;
    const result = {};
    Object.entries(value).forEach(([key, entry]) => {
      if (!['_uiId', '_mode', '_schedule', 'validationErrors'].includes(key)) result[key] = this._stripUiFields(entry);
    });
    return result;
  }

  _newId() {
    return `automation-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
  }

  _newUiId() {
    return `condition-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
  }

  _clone(value) {
    return JSON.parse(JSON.stringify(value));
  }

  _setMessage(message, kind = 'info') {
    this.message = `${message || ''}`;
    this.messageKind = kind;
  }

  _clearMessage() {
    this.message = '';
    this.messageKind = 'info';
  }

  _formatDuration(totalSeconds) {
    const safeSeconds = Math.max(0, Math.floor(Number(totalSeconds) || 0));
    const hours = Math.floor(safeSeconds / 3600);
    const minutes = Math.floor((safeSeconds % 3600) / 60);
    const seconds = safeSeconds % 60;
    return `${hours}:${`${minutes}`.padStart(2, '0')}:${`${seconds}`.padStart(2, '0')}`;
  }

  _formatTimestamp(timestamp) {
    const text = `${timestamp || ''}`;
    if (!/^\d{14}$/.test(text)) return text;
    return `${text.slice(0, 4)}-${text.slice(4, 6)}-${text.slice(6, 8)} ${text.slice(8, 10)}:${text.slice(10, 12)}:${text.slice(12, 14)}`;
  }

  _escape(value) {
    return `${value ?? ''}`.replace(/[&<>"']/g, (character) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[character]));
  }
}
