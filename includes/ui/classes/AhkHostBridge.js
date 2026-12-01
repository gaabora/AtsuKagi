class AhkHostBridge {
  constructor() {
    this.host = this._resolveHost();
    this._workspaceActionRequests = new Map();
    this._workspaceActionSequence = 0;
    this._workspaceActionChannel = null;
  }

  _resolveHost() {
    try {
      if (window.chrome && window.chrome.webview && window.chrome.webview.hostObjects) {
        return window.chrome.webview.hostObjects.sync;
      }
    } catch (error) {
      console.error('Error accessing host objects:', error);
    }
    return null;
  }

  _checkHostFunction(funcName) { if (!this.host || typeof this.host[funcName] !== 'function') throw new Error(`${funcName} is not available on host object`); }

  _parseHostResult(result) {
    if (result == null) return { ok: false, error: 'Empty host response' };
    if (typeof result === 'string') {
      const txt = result.trim();
      if (!txt) return { ok: false, error: 'Empty host response' };
      try {
        return JSON.parse(txt);
      } catch (error) {
        return { ok: false, error: txt };
      }
    }
    if (typeof result === 'object') {
      return result;
    }
    return { ok: !!result };
  }



  saveGeneralSetting(key, value) {
    this._checkHostFunction('SaveGeneralSetting');
    return this._parseHostResult(this.host.SaveGeneralSetting(`${key || ''}`, JSON.stringify(value)));
  }

  savePluginSetting(pluginId, key, value) {
    this._checkHostFunction('SavePluginSetting');
    return this._parseHostResult(this.host.SavePluginSetting(`${pluginId || ''}`, `${key || ''}`, JSON.stringify(value)));
  }

  getAutomations() {
    this._checkHostFunction('GetAutomations');
    return this._parseHostResult(this.host.GetAutomations());
  }

  saveSyntheticWorkspaceAppearance(workspaceId, customName, customColor) {
    this._checkHostFunction('SaveSyntheticWorkspaceAppearance');
    return this._parseHostResult(this.host.SaveSyntheticWorkspaceAppearance(JSON.stringify({ workspaceId, customName, customColor })));
  }

  resetSyntheticWorkspaceAppearance(workspaceId) {
    this._checkHostFunction('ResetSyntheticWorkspaceAppearance');
    return this._parseHostResult(this.host.ResetSyntheticWorkspaceAppearance(workspaceId));
  }

  runSyntheticWorkspaceSettingsAction(command) {
    return new Promise((resolve) => {
      let requestId = '';
      try {
        if (command !== 'overview' && command !== 'restore') throw new Error('Unknown workspace action.');
        this._checkHostFunction('RunSyntheticWorkspaceSettingsAction');
        if (!this._workspaceActionChannel) {
          const channel = window.chrome?.webview;
          if (typeof channel?.addEventListener !== 'function') throw new Error('The workspace result channel is not available.');
          channel.addEventListener('message', (event) => this._handleWorkspaceActionResult(event));
          this._workspaceActionChannel = channel;
        }
        requestId = `sw_${Date.now().toString(36)}_${++this._workspaceActionSequence}`;
        const pending = { resolve, acknowledged: false, resultReceived: false, result: null, timer: null };
        this._workspaceActionRequests.set(requestId, pending);
        pending.timer = setTimeout(() => this._finishWorkspaceAction(requestId, { ok: false, error: 'The workspace action did not reply in time.' }), 20000);
        const ack = this._parseHostResult(this.host.RunSyntheticWorkspaceSettingsAction(command, requestId));
        if (ack?.ok !== true && ack?.ok !== 1) {
          this._finishWorkspaceAction(requestId, { ok: false, error: ack?.error || 'The workspace action was not queued.' });
          return;
        }
        if ((ack.queued !== true && ack.queued !== 1) || ack.requestId !== requestId) throw new Error('The application returned an invalid workspace queue reply.');
        pending.acknowledged = true;
        if (pending.resultReceived) this._finishWorkspaceAction(requestId, pending.result);
      } catch (error) {
        const result = { ok: false, error: error.message || 'The workspace action could not be queued.' };
        if (requestId) this._finishWorkspaceAction(requestId, result);
        else resolve(result);
      }
    });
  }

  _handleWorkspaceActionResult(event) {
    const message = event?.data;
    if (message?.type !== 'synthetic-workspace-settings-result' || typeof message.requestId !== 'string') return;
    const pending = this._workspaceActionRequests.get(message.requestId);
    if (!pending || pending.resultReceived) return;
    let result;
    try {
      if (typeof message.result !== 'string') throw new Error('Invalid result');
      result = JSON.parse(message.result);
      if (!result || typeof result !== 'object' || Array.isArray(result) || ![true, false, 0, 1].includes(result.ok)) throw new Error('Invalid result');
    } catch (error) {
      result = { ok: false, error: 'The application sent an invalid workspace action result.' };
    }
    pending.resultReceived = true;
    pending.result = result;
    if (pending.acknowledged) this._finishWorkspaceAction(message.requestId, result);
  }

  _finishWorkspaceAction(requestId, result) {
    const pending = this._workspaceActionRequests.get(requestId);
    if (!pending) return;
    this._workspaceActionRequests.delete(requestId);
    if (pending.timer !== null) clearTimeout(pending.timer);
    pending.resolve(result);
  }

  saveAutomations(automationData) {
    this._checkHostFunction('SaveAutomations');
    return this._parseHostResult(this.host.SaveAutomations(JSON.stringify(automationData)));
  }

  runAutomation(automationId) {
    this._checkHostFunction('RunAutomation');
    return this._parseHostResult(this.host.RunAutomation(`${automationId || ''}`));
  }

  testAutomationAction(automationId) {
    this._checkHostFunction('TestAutomationAction');
    return this._parseHostResult(this.host.TestAutomationAction(`${automationId || ''}`));
  }

  enableAutomation(automationId) {
    this._checkHostFunction('EnableAutomation');
    return this._parseHostResult(this.host.EnableAutomation(`${automationId || ''}`));
  }

  disableAutomation(automationId) {
    this._checkHostFunction('DisableAutomation');
    return this._parseHostResult(this.host.DisableAutomation(`${automationId || ''}`));
  }

  toggleAutomation(automationId) {
    this._checkHostFunction('ToggleAutomation');
    return this._parseHostResult(this.host.ToggleAutomation(`${automationId || ''}`));
  }

  showLowBatteryOsd() {
    this._checkHostFunction('ShowLowBatteryOsd');
    return this._parseHostResult(this.host.ShowLowBatteryOsd());
  }

  showTimeUntilSleep() {
    this._checkHostFunction('ShowTimeUntilSleep');
    return this._parseHostResult(this.host.ShowTimeUntilSleep());
  }

  saveHotkey(oldHotKey, hotKey, action, allowRiskyHotkeys = false) {
    this._checkHostFunction('SaveHotkey');
    return this._parseHostResult(this.host.SaveHotkey(`${oldHotKey || ''}`, `${hotKey || ''}`, `${action || ''}`, allowRiskyHotkeys ? 1 : 0));
  }

  removeHotkey(hotKey) {
    this._checkHostFunction('RemoveHotkey');
    return this._parseHostResult(this.host.RemoveHotkey(`${hotKey || ''}`));
  }

  startHotkeyRecording(options) {
    this._checkHostFunction('StartHotkeyRecording');
    return this._parseHostResult(this.host.StartHotkeyRecording(JSON.stringify(options)));
  }

  stopHotkeyRecording() {
    this._checkHostFunction('StopHotkeyRecording');
    return this.host.StopHotkeyRecording();
  }

  addHotkey(hotKey, action, allowRiskyHotkeys = false) {
    this._checkHostFunction('AddHotkey');
    return this._parseHostResult(this.host.AddHotkey(`${hotKey || ''}`, `${action || ''}`, allowRiskyHotkeys ? 1 : 0));
  }

  togglePlugin(pluginId, enabled) {
    this._checkHostFunction('TogglePlugin');
    return this._parseHostResult(this.host.TogglePlugin(`${pluginId || ''}`, enabled ? 1 : 0));
  }

  setPluginDebugLevel(pluginId, level) {
    this._checkHostFunction('SetPluginDebugLevel');
    return this._parseHostResult(this.host.SetPluginDebugLevel(`${pluginId || ''}`, JSON.stringify(Number(level))));
  }

  clearLogs() {
    this._checkHostFunction('ClearLogs');
    this.host.ClearLogs();
  }

  setLogPageActive(active) {
    this._checkHostFunction('SetLogPageActive');
    this.host.SetLogPageActive(active ? 1 : 0);
  }

  closeSettings() {
    this._checkHostFunction('CloseSettings');
    this.host.CloseSettings();
  }

  browseForFile(currentPath = '') {
    this._checkHostFunction('BrowseForFile');
    return this.host.BrowseForFile(currentPath);
  }

  openDevTools() {
    this._checkHostFunction('OpenDevTools');
    return !!this.host.OpenDevTools();
  }

  minimize() {
    if (this.host && this.host.gui && typeof this.host.gui.Minimize === 'function') {
      this.host.gui.Minimize();
    }
  }
}
