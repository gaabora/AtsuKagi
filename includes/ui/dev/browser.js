class BrowserMockBridge {
  constructor(scenario, source) {
    this.scenario = scenario;
    this.readOnly = source === 'debug';
    this.storageKey = `haribol.ui-dev.data.v1.${source}.${scenario}`;
    this.data = this.readOnly ? { state: null, automations: [], runtime: {} } : this.readStorage(localStorage, this.storageKey) || window.createSettingsDevData(scenario);
    if (!this.readOnly && this.data.pluginReloadPending) this.finishExampleReload();
    this.availableActions = this.readOnly ? [] : ['PreventSleep', 'DismissMatchingWindows', 'ShowLowBatteryOsd', 'ShowTimeUntilSleep', 'StartFakeScreensaver', 'StopFakeScreensaver'];
    this.logId = 0;
  }

  readStorage(storage, key) {
    if (this.readOnly) return null;
    try { return JSON.parse(storage.getItem(key) || 'null'); }
    catch (error) { console.warn('Could not read browser preview data', error); return null; }
  }

  persist() {
    if (this.readOnly) return this.readOnlyFailure();
    try { localStorage.setItem(this.storageKey, JSON.stringify(this.data)); }
    catch (error) { return { ok: false, error: `Could not save browser data: ${error.message}` }; }
    return { ok: true };
  }

  getAutomations() {
    if (this.readOnly) return { ok: false, error: 'Automation data is not part of this snapshot. This view is read-only.' };
    return structuredClone({
      ok: true, schemaVersion: 1, automations: this.data.automations, availableActions: this.availableActions,
      runtime: { ...this.data.runtime, enabledAutomations: this.data.automations.filter((automation) => automation.enabled).length }
    });
  }

  saveAutomations(payload) {
    if (this.readOnly) return this.readOnlyFailure();
    if (this.scenario === 'save-error') return { ok: false, error: 'Example save failure. Your changes were not saved.' };
    const previous = this.data.automations;
    this.data.automations = structuredClone(payload.automations);
    const result = this.persist();
    if (!result.ok) this.data.automations = previous;
    return result;
  }

  setEnabled(automationId, enabled) {
    if (this.readOnly) return this.readOnlyFailure();
    const collection = structuredClone(this.data.automations);
    const automation = collection.find((entry) => entry.id === automationId);
    if (!automation) return { ok: false, error: 'Automation not found' };
    automation.enabled = enabled;
    return this.saveAutomations({ automations: collection });
  }

  enableAutomation(automationId) { return this.setEnabled(automationId, true); }
  disableAutomation(automationId) { return this.setEnabled(automationId, false); }
  toggleAutomation(automationId) {
    if (this.readOnly) return this.readOnlyFailure();
    const automation = this.data.automations.find((entry) => entry.id === automationId);
    return this.setEnabled(automationId, !automation?.enabled);
  }

  simulate(label) {
    if (this.readOnly) return this.readOnlyFailure();
    console.info(`[Browser preview] ${label}. No system action was run.`);
    window.SettingsPageBridge?.appendLogs([{ id: ++this.logId, level: 3, time: new Date().toLocaleTimeString(), text: `[Browser preview] ${label}` }]);
    return { ok: true };
  }

  runAutomation(automationId) { return this.simulate(`Run ${automationId}`); }
  testAutomationAction(automationId) { return this.simulate(`Test action ${automationId}`); }
  showLowBatteryOsd() { return this.simulate('Show battery OSD'); }
  showTimeUntilSleep() { return this.simulate('Show sleep countdown'); }
  clearLogs() { return this.readOnly ? this.readOnlyFailure() : { ok: true }; }
  setLogPageActive() { return { ok: true }; }
  closeSettings() { return this.simulate('Close settings'); }
  minimize() { return this.simulate('Minimize settings'); }
  openDevTools() { alert('Open browser developer tools with F12.'); return true; }
  browseForFile(currentPath) { return this.readOnly ? '' : currentPath; }
  startHotkeyRecording() {
    return this.readOnly ? this.readOnlyFailure() : { success: false, error: 'Key recording is available in the application. Use Manual Setup in the browser preview.' };
  }
  stopHotkeyRecording() { return this.readOnly ? this.readOnlyFailure() : { ok: true }; }

  readOnlyFailure() {
    return { ok: false, success: false, error: 'This snapshot is read-only. Open the application to change settings or run actions.' };
  }

  finishExampleReload() {
    if (this.readOnly) return this.readOnlyFailure();
    const disabled = this.data.state.plugins.disabled;
    (this.data.state.plugins.pages || []).forEach((page) => { page.enabled = !disabled.includes(page.id); });
    const settings = this.data.state.syntheticWorkspaces;
    if (settings) {
      const enabled = !disabled.includes('SyntheticWorkspaces');
      const failed = this.scenario === 'workspaces-error';
      const loading = this.scenario === 'workspaces-loading';
      const running = enabled && !failed && !loading;
      Object.assign(settings, { enabled, loaded: running, running, switchingEnabled: running, canEdit: enabled,
        status: !enabled ? 'disabled' : failed ? 'error' : loading ? 'loading' : 'running', canOpenOverview: running, canRestoreWindows: running });
      settings.message = !enabled ? 'The plugin is disabled.' : loading ? 'The app is loading plugins. Wait for startup to finish.' : failed ? 'The workspace engine could not start.' : 'Workspace switching is running.';
      settings.actionReason = running ? '' : loading ? 'Wait for startup to finish before using window actions.' : 'Start the plugin before using window actions.';
    }
    delete this.data.pluginReloadPending;
  }

  savePluginSetting(pluginId, key, value) {
    if (this.readOnly) return this.readOnlyFailure();
    const page = this.data.state.plugins.pages.find((entry) => entry.id === pluginId);
    const field = page?.sections.flatMap((section) => section.fields).find((entry) => entry.key === key);
    if (!field) return { ok: false, error: 'Preview field not found' };
    const previous = field.value;
    const previousRunning = this.data.runtime.running;
    field.value = value;
    if (key === 'SchedulerEnabled') this.data.runtime.running = Boolean(value);
    const result = this.persist();
    if (!result.ok) {
      field.value = previous;
      this.data.runtime.running = previousRunning;
    }
    if (result.ok && key === 'SchedulerEnabled') {
      window.settingsPage.automations.load();
    }
    return result;
  }

  saveGeneralSetting(key, value) {
    if (this.readOnly) return this.readOnlyFailure();
    const field = this.data.state.generalPage?.sections.flatMap((section) => section.fields).find((entry) => entry.key === key);
    if (!field) return { ok: false, error: 'Preview field not found' };
    const previous = field.value;
    field.value = value;
    const result = this.persist();
    if (!result.ok) field.value = previous;
    return result;
  }

  saveHotkey(oldHotkey, hotkey, action) {
    if (this.readOnly) return this.readOnlyFailure();
    const previous = this.data.state.hotkeys;
    this.data.state.hotkeys = previous.filter((entry) => entry.hotKey !== oldHotkey && entry.hotKey !== hotkey);
    this.data.state.hotkeys.push({ hotKey: hotkey, action });
    const result = this.persist();
    if (!result.ok) this.data.state.hotkeys = previous;
    return result;
  }

  addHotkey(hotkey, action) { return this.saveHotkey('', hotkey, action); }

  removeHotkey(hotkey) {
    if (this.readOnly) return this.readOnlyFailure();
    if (this.scenario === 'save-error') return { ok: false, error: 'Example save failure. The hotkey was not removed.' };
    const previous = this.data.state.hotkeys;
    this.data.state.hotkeys = previous.filter((entry) => entry.hotKey !== hotkey);
    const result = this.persist();
    if (!result.ok) this.data.state.hotkeys = previous;
    return result;
  }

  togglePlugin(pluginId, enabled) {
    if (this.readOnly) return this.readOnlyFailure();
    const previous = structuredClone(this.data.state);
    this.data.state.plugins.disabled = this.data.state.plugins.disabled.filter((entry) => entry !== pluginId);
    if (!enabled) this.data.state.plugins.disabled.push(pluginId);
    const page = this.data.state.plugins.pages.find((entry) => entry.id === pluginId);
    if (page) page.enabled = enabled;
    if (pluginId === 'SyntheticWorkspaces' && this.data.state.syntheticWorkspaces) {
      const settings = this.data.state.syntheticWorkspaces;
      settings.enabled = enabled;
      settings.canEdit = enabled;
      if (enabled && !settings.running) {
        settings.status = 'stopped';
        settings.message = 'The enable change is saved. Reload the browser example to start the plugin.';
      }
    }
    this.data.pluginReloadPending = true;
    const result = this.persist();
    if (!result.ok) {
      this.data.state = previous;
      delete this.data.pluginReloadPending;
    } else window.settingsPage?.applyState(this.data.state, { preserveView: true });
    return result;
  }

  setPluginDebugLevel(pluginId, level) {
    if (this.readOnly) return this.readOnlyFailure();
    this.data.state.plugins.debugLevels[pluginId] = level;
    return this.persist();
  }

  saveSyntheticWorkspaceAppearance(workspaceId, customName, customColor) {
    if (this.readOnly) return this.readOnlyFailure();
    if (this.scenario === 'save-error') return { ok: false, error: 'Example save failure. The workspace was not changed.' };
    const settings = this.data.state.syntheticWorkspaces;
    const workspace = settings?.workspaces.find((entry) => entry.id === workspaceId);
    if (!workspace || !settings.canEdit) return { ok: false, error: 'Workspace settings are not available.' };
    if (typeof customName !== 'string' || typeof customColor !== 'string' || !/^(?:[0-9a-f]{6})?$/i.test(customColor)) return { ok: false, error: 'Use six HEX digits for the color, or leave it empty.' };
    const previous = structuredClone(settings);
    Object.assign(workspace, { customName, customColor: customColor.toUpperCase(), label: customName || workspace.badge, color: customColor ? `#${customColor.toUpperCase()}` : workspace.defaultColor });
    const result = this.persist();
    if (!result.ok) this.data.state.syntheticWorkspaces = previous;
    return { ...result, settings: structuredClone(this.data.state.syntheticWorkspaces) };
  }

  resetSyntheticWorkspaceAppearance(workspaceId) {
    if (this.readOnly) return this.readOnlyFailure();
    return this.saveSyntheticWorkspaceAppearance(workspaceId, '', '');
  }

  runSyntheticWorkspaceSettingsAction(command) {
    if (this.readOnly) return this.readOnlyFailure();
    const settings = this.data.state.syntheticWorkspaces;
    if (!['overview', 'restore'].includes(command)) return { ok: false, error: 'Unknown workspace command.' };
    if (!(command === 'overview' ? settings?.canOpenOverview : settings?.canRestoreWindows)) return { ok: false, error: settings?.actionReason || 'Workspace actions are not available.' };
    return this.simulate(command === 'overview' ? 'Open workspace overview' : 'Restore all workspace windows');
  }
}

(() => {
  const params = new URLSearchParams(location.search);
  const scenarios = ['normal', 'empty', 'long', 'invalid', 'save-error', 'window-highlights', 'workspaces', 'workspaces-disabled', 'workspaces-error', 'workspaces-loading'];
  const scenario = scenarios.includes(params.get('scenario')) ? params.get('scenario') : 'normal';
  const source = params.get('source') === 'debug' ? 'debug' : 'examples';
  const bridge = new BrowserMockBridge(scenario, source);
  const sessionKey = `haribol.ui-dev.session.v1.${source}.${scenario}`;
  let sessionSavingEnabled = !bridge.readOnly;
  window.settingsDevHostBridge = bridge;

  const saveSession = () => {
    const page = window.settingsPage;
    if (!page || !sessionSavingEnabled) return;
    const content = document.querySelector('.settings-page-shell');
    try {
      sessionStorage.setItem(sessionKey, JSON.stringify({
        section: page._currentSection, draft: page.automations.draft, editorMode: page.automations.editorMode,
        timetable: page.automations.timetable, initialDraft: page.automations.initialDraft, scrollTop: content?.scrollTop || 0
      }));
    } catch (error) { console.warn('Could not save browser preview draft', error); }
  };

  document.addEventListener('DOMContentLoaded', async () => {
    let sourceError = '';
    let snapshotModifiedAt = '';
    if (bridge.readOnly) {
      try {
        const response = await fetch('/__dev/state');
        const result = await response.json();
        if (!result.ok) throw new Error(result.error);
        if (!result.state || !Array.isArray(result.state.plugins?.pages)) throw new Error('The settings snapshot is not valid.');
        bridge.data.state = result.state;
        snapshotModifiedAt = typeof result.snapshotModifiedAt === 'string' ? result.snapshotModifiedAt : '';
        const actions = bridge.data.state.plugins.pages.flatMap((page) => (page.actions || []).map((action) => action.action));
        bridge.availableActions = [...new Set(actions)].sort();
      } catch (error) { sourceError = `Could not load _debug.js: ${error.message}`; }
    }
    const saved = bridge.readOnly ? null : bridge.readStorage(sessionStorage, sessionKey);
    const page = window.settingsPage;
    if (!sourceError) {
      page.applyState({ ...bridge.data.state, theme: params.has('theme') ? (params.get('theme') === 'dark' ? 'dark' : 'light') : bridge.data.state.theme,
        openPage: saved?.section || params.get('page') || (bridge.readOnly ? bridge.data.state.openPage || 'plugins' : scenario.startsWith('workspaces') ? 'plugin-SyntheticWorkspaces' : 'plugin-Automations') });
    } else {
      document.querySelectorAll('.settings-section, .settings-sidebar-shell, #settings-search').forEach((element) => { element.style.display = 'none'; });
      if (params.has('theme')) document.documentElement.dataset.theme = params.get('theme') === 'dark' ? 'dark' : 'light';
    }
    if (saved?.draft) {
      page.automations._openEditor(saved.draft, saved.editorMode || 'edit');
      if (saved.initialDraft) page.automations.initialDraft = saved.initialDraft;
      page.automations.timetable = saved.timetable || null;
      page.automations.render();
    }
    requestAnimationFrame(() => { document.querySelector('.settings-page-shell').scrollTop = saved?.scrollTop || 0; });

    const toolbar = document.createElement('div');
    toolbar.className = 'ui-preview-toolbar';
    const scenarioControl = bridge.readOnly ? '' : `<label>UI example <select data-preview-scenario>${scenarios.map((entry) => `<option ${entry === scenario ? 'selected' : ''}>${entry}</option>`).join('')}</select></label>`;
    toolbar.innerHTML = `<strong>Browser preview</strong><span>${bridge.readOnly ? 'Read-only application snapshot. Not a live connection.' : 'Browser changes only'}</span><label>Settings source <select data-preview-source><option value="examples" ${source === 'examples' ? 'selected' : ''}>Examples</option><option value="debug" ${source === 'debug' ? 'selected' : ''}>_debug.js</option></select></label>${scenarioControl}<label>Dark theme <input type="checkbox" ${document.documentElement.dataset.theme === 'dark' ? 'checked' : ''}></label><button type="button">${bridge.readOnly ? 'Reload snapshot' : 'Reset example'}</button>`;
    document.querySelector('.settings-content').prepend(toolbar);
    SettingsUi.prepare(toolbar);
    toolbar.querySelector('[data-preview-source]').addEventListener('change', (event) => {
      params.set('source', event.target.value);
      location.search = params.toString();
    });
    if (sourceError) {
      const error = document.createElement('p');
      error.className = 'ui-field-error';
      error.textContent = sourceError;
      toolbar.append(error);
    } else if (bridge.readOnly) {
      const timestamp = document.createElement('span');
      timestamp.textContent = `Snapshot time: ${snapshotModifiedAt || 'not available'}`;
      toolbar.append(timestamp);
    }
    toolbar.querySelector('[data-preview-scenario]')?.addEventListener('change', (event) => {
      params.set('scenario', event.target.value);
      location.search = params.toString();
    });
    toolbar.querySelector('input').addEventListener('change', (event) => {
      params.set('theme', event.target.checked ? 'dark' : 'light');
      location.search = params.toString();
    });
    toolbar.querySelector('button').addEventListener('click', () => {
      sessionSavingEnabled = false;
      if (!bridge.readOnly) {
        localStorage.removeItem(bridge.storageKey);
        sessionStorage.removeItem(sessionKey);
      }
      location.reload();
    });

    if (bridge.readOnly) {
      const disableEditing = () => {
        const selector = '.settings-section:not(#section-logs) input, .settings-section:not(#section-logs) select, .settings-section:not(#section-logs) textarea, .settings-section:not(#section-logs) button, .title-btn, #logs-clear';
        document.querySelectorAll(selector).forEach((control) => {
          control.disabled = true;
          control.title = 'Read-only application snapshot';
        });
      };
      disableEditing();
      new MutationObserver(disableEditing).observe(document.body, { childList: true, subtree: true });
    }

    for (const eventName of ['input', 'change', 'click']) document.addEventListener(eventName, () => queueMicrotask(saveSession));
    window.addEventListener('beforeunload', saveSession);

    const events = new EventSource('/__dev/events');
    let serverRevision = null;
    events.addEventListener('ready', (event) => {
      if (serverRevision && serverRevision !== event.data) location.reload();
      serverRevision = event.data;
    });
    events.addEventListener('reload', () => { saveSession(); location.reload(); });
  });
})();
