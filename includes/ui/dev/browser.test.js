const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const source = readFileSync(join(__dirname, 'browser.js'), 'utf8');

test('action recorder repairs a bare navigation shortcut without changing other actions', () => {
  const recorderSource = readFileSync(join(__dirname, '../classes/HotkeyRecorderController.js'), 'utf8');
  const Recorder = vm.runInNewContext(recorderSource + '\nHotkeyRecorderController', { Option: class { constructor(text, value) { this.value = value; } } });
  const recorder = Object.create(Recorder.prototype);
  const select = { value: '', replaceChildren(...options) { this.options = options; } };
  const row = { classList: { toggle(name, hidden) { row.hidden = hidden; } } };
  const fields = { hotkeyActionChoice: select, hotkeyActionChoiceRow: row, hotkeyActionChoiceHelp: {} };
  const calls = [];
  recorder._el = id => fields[id];
  recorder._stopAhkRecording = () => {};
  recorder._setError = message => { recorder.error = message; };
  recorder.onActionHotkeyApplied = (...args) => { calls.push(args); return { ok: true }; };

  const actionName = 'NavigateSyntheticWorkspaceOverview';
  const actionRow = { getAttribute: () => 'north,south,west,east,confirm,back', querySelector: () => ({ textContent: 'Use Toggle to open or close the overview.' }) };
  recorder.actionTarget = { actionName, fullActionHandler: actionName, replaceHotkeyRaw: '^CapsLock' };
  recorder._setupActionChoice(actionRow);
  assert.equal(row.hidden, false);
  assert.deepEqual(select.options.map(item => item.value), ['', 'north', 'south', 'west', 'east', 'confirm', 'back']);
  assert.equal(recorder._applyToAction('^CapsLock', false), false);
  assert.match(recorder.error, /choose/i);
  assert.equal(calls.length, 0);
  select.value = 'confirm';
  assert.equal(recorder._applyToAction('^CapsLock', false), true);
  assert.deepEqual(calls.pop(), [actionName, '^CapsLock', '^CapsLock', false, actionName + '(confirm)']);
  recorder.actionTarget = { actionName, fullActionHandler: actionName + '(back,q)' };
  recorder._setupActionChoice(actionRow);
  assert.equal(select.value, 'back');
  select.value = 'north';
  recorder._applyToAction('F24', false);
  assert.equal(calls.pop()[4], actionName + '(north,q)');

  const toggle = 'ToggleSyntheticWorkspaceOverview';
  recorder.actionTarget = { actionName: toggle, fullActionHandler: toggle };
  recorder._setupActionChoice(null);
  assert.equal(row.hidden, true);
  recorder._applyToAction('^CapsLock', false);
  assert.equal(calls.pop()[4], toggle);
});

function exampleData() {
  return {
    state: {
      syntheticWorkspaces: {
        canEdit: true, canOpenOverview: true, canRestoreWindows: true, actionReason: '',
        workspaces: [{ id: 'workspace-1', badge: '⬆️', defaultColor: '#49A84A', label: '⬆️', color: '#49A84A', customName: '', customColor: '' }]
      },
      generalPage: { sections: [{ fields: [{ key: 'DebugLevel', value: 3 }] }] },
      plugins: {
        available: ['TestPlugin'], disabled: [], debugLevels: {},
        pages: [{ id: 'TestPlugin', sections: [{ fields: [{ key: 'TestOption', value: 1 }] }], actions: [{ action: 'TestAction' }] }]
      },
      hotkeys: [{ hotKey: 'F1', action: 'TestAction()' }], logs: [], theme: 'light'
    },
    automations: [{ id: 'test-rule', enabled: false }], runtime: { running: false }
  };
}

class PreviewElement {
  constructor(tagName = 'div') {
    this.tagName = tagName;
    this.children = [];
    this.selectors = new Map();
    this.listeners = new Map();
    this.textContent = '';
    this.innerHTML = '';
    this.dataset = {};
    this.style = {};
    this.disabled = false;
    this.scrollTop = 0;
  }

  addEventListener(eventName, callback) { this.listeners.set(eventName, callback); }
  append(...elements) { this.children.push(...elements); }
  prepend(...elements) { this.children.unshift(...elements); }
  setAttribute(name, value) { this[name] = value; }
  querySelector(selector) {
    if (!this.selectors.has(selector)) this.selectors.set(selector, new PreviewElement());
    return this.selectors.get(selector);
  }
  querySelectorAll() { return []; }
}

function createPreview({ search = '?source=debug', cachedData = null, fetchResult = null, fetchError = null } = {}) {
  const calls = { localReads: 0, localWrites: 0, sessionReads: 0, sessionWrites: 0, fixtures: 0, reloads: 0, applied: [], logs: [], fetches: [], observers: [] };
  const callbacks = new Map();
  const elements = new Map();
  const controls = [new PreviewElement('input'), new PreviewElement('select'), new PreviewElement('button')];
  const hiddenSections = [new PreviewElement(), new PreviewElement(), new PreviewElement()];
  const localStorage = {
    getItem() { calls.localReads += 1; return cachedData ? JSON.stringify(cachedData) : null; },
    setItem() { calls.localWrites += 1; }, removeItem() { calls.localWrites += 1; }
  };
  const sessionStorage = {
    getItem() { calls.sessionReads += 1; return null; },
    setItem() { calls.sessionWrites += 1; }, removeItem() { calls.sessionWrites += 1; }
  };
  const document = {
    documentElement: { dataset: { theme: 'light' } },
    body: new PreviewElement('body'),
    addEventListener(eventName, callback) { callbacks.set(eventName, callback); },
    createElement(tagName) { return new PreviewElement(tagName); },
    querySelector(selector) {
      if (!elements.has(selector)) elements.set(selector, new PreviewElement());
      return elements.get(selector);
    },
    querySelectorAll(selector) {
      if (selector.includes('.settings-section:not')) return controls;
      if (selector === '.settings-section, .settings-sidebar-shell, #settings-search') return hiddenSections;
      return [];
    }
  };
  const page = {
    applyState(state) { calls.applied.push(structuredClone(state)); },
    automations: { load() {}, _openEditor() {}, render() {} }
  };
  const context = {
    document, localStorage, sessionStorage, URLSearchParams, structuredClone, Date,
    location: { search, reload() { calls.reloads += 1; } },
    console: { warn() {}, info() {}, error() {} },
    requestAnimationFrame(callback) { callback(); }, queueMicrotask,
    SettingsUi: { prepare() {} }, alert() {},
    EventSource: class { addEventListener() {} },
    MutationObserver: class {
      constructor(callback) { this.callback = callback; }
      observe(target) { calls.observers.push({ callback: this.callback, target }); }
    },
    async fetch(path) {
      calls.fetches.push(path);
      if (fetchError) throw fetchError;
      return { ok: true, async json() { return fetchResult; } };
    },
    window: {
      createSettingsDevData() { calls.fixtures += 1; return exampleData(); },
      settingsPage: page,
      SettingsPageBridge: { appendLogs(entries) { calls.logs.push(...entries); } },
      addEventListener() {}
    }
  };
  vm.runInNewContext(`${source}\n;globalThis.PreviewBridge = BrowserMockBridge;`, context, { filename: 'browser.js' });
  return {
    calls, context, document, controls, hiddenSections,
    bridge: context.window.settingsDevHostBridge,
    ready: () => callbacks.get('DOMContentLoaded')(),
    toolbar: () => document.querySelector('.settings-content').children[0]
  };
}

test('debug starts with no cached state, fixtures, or mock actions', () => {
  const preview = createPreview({ cachedData: exampleData() });
  assert.equal(preview.bridge.readOnly, true);
  assert.equal(preview.bridge.data.state, null);
  assert.equal(preview.bridge.availableActions.length, 0);
  assert.equal(preview.calls.localReads, 0);
  assert.equal(preview.calls.fixtures, 0);
});

test('debug rejects settings, hotkey, automation, and action changes before mutation', () => {
  const preview = createPreview();
  preview.bridge.data = exampleData();
  const before = JSON.stringify(preview.bridge.data);
  const mutations = [
    ['persist', []],
    ['finishExampleReload', []],
    ['saveAutomations', [{ automations: [] }]],
    ['setEnabled', ['test-rule', true]],
    ['enableAutomation', ['test-rule']],
    ['disableAutomation', ['test-rule']],
    ['toggleAutomation', ['test-rule']],
    ['simulate', ['Test action']],
    ['runAutomation', ['test-rule']],
    ['testAutomationAction', ['test-rule']],
    ['showLowBatteryOsd', []],
    ['showTimeUntilSleep', []],
    ['clearLogs', []],
    ['closeSettings', []],
    ['minimize', []],
    ['startHotkeyRecording', []],
    ['savePluginSetting', ['TestPlugin', 'TestOption', 2]],
    ['saveGeneralSetting', ['DebugLevel', 5]],
    ['saveHotkey', ['F1', 'F2', 'OtherAction()']],
    ['addHotkey', ['F2', 'OtherAction()']],
    ['removeHotkey', ['F1']],
    ['togglePlugin', ['TestPlugin', false]],
    ['setPluginDebugLevel', ['TestPlugin', 5]],
    ['saveSyntheticWorkspaceAppearance', ['workspace-1', 'Work', '112233']],
    ['resetSyntheticWorkspaceAppearance', ['workspace-1']],
    ['runSyntheticWorkspaceSettingsAction', ['restore']]
  ];
  for (const [methodName, args] of mutations) {
    const result = preview.bridge[methodName](...args);
    assert.equal(result.ok, false, methodName);
    assert.match(result.error, /read-only/i, methodName);
    assert.equal(JSON.stringify(preview.bridge.data), before, methodName);
  }
  assert.equal(preview.calls.localWrites, 0);
  assert.equal(preview.calls.sessionWrites, 0);
  assert.equal(preview.calls.logs.length, 0);
});

test('debug does not report example automations as real app data', () => {
  const preview = createPreview();
  const result = preview.bridge.getAutomations();
  assert.equal(result.ok, false);
  assert.match(result.error, /not part of this snapshot/i);
  assert.equal(result.automations, undefined);
  assert.equal(preview.calls.fixtures, 0);
});

test('example mode still edits and stores mock settings', () => {
  const preview = createPreview({ search: '?source=examples' });
  const bridge = preview.bridge;
  assert.equal(bridge.readOnly, false);
  assert.equal(preview.calls.fixtures, 1);
  assert.equal(bridge.saveGeneralSetting('DebugLevel', 5).ok, true);
  assert.equal(bridge.savePluginSetting('TestPlugin', 'TestOption', 2).ok, true);
  assert.equal(bridge.addHotkey('F2', 'OtherAction()').ok, true);
  assert.equal(bridge.togglePlugin('TestPlugin', false).ok, true);
  assert.equal(bridge.setPluginDebugLevel('TestPlugin', 4).ok, true);
  assert.equal(bridge.enableAutomation('test-rule').ok, true);
  assert.equal(bridge.data.state.generalPage.sections[0].fields[0].value, 5);
  assert.equal(bridge.data.state.plugins.pages[0].sections[0].fields[0].value, 2);
  assert.equal(bridge.data.state.hotkeys.length, 2);
  assert.equal(bridge.data.state.plugins.disabled[0], 'TestPlugin');
  assert.equal(bridge.data.automations[0].enabled, true);
  assert.equal(preview.calls.localWrites, 6);
  assert.equal(bridge.runAutomation('test-rule').ok, true);
  assert.equal(preview.calls.logs.length, 1);
});

test('snapshot request failure never applies cached or example state', async () => {
  const preview = createPreview({ cachedData: exampleData(), fetchResult: { ok: false, error: 'Snapshot missing' } });
  await preview.ready();
  assert.equal(preview.calls.applied.length, 0);
  assert.equal(preview.calls.fixtures, 0);
  assert.equal(preview.calls.localReads, 0);
  assert.equal(preview.bridge.data.state, null);
  assert.match(preview.toolbar().children[0].textContent, /Snapshot missing/);
  assert.ok(preview.hiddenSections.every((element) => element.style.display === 'none'));
});

test('snapshot network failure never applies cached or example state', async () => {
  const preview = createPreview({ cachedData: exampleData(), fetchError: new Error('Network unavailable') });
  await preview.ready();
  assert.equal(preview.calls.applied.length, 0);
  assert.equal(preview.calls.fixtures, 0);
  assert.equal(preview.calls.localReads, 0);
  assert.match(preview.toolbar().children[0].textContent, /Network unavailable/);
});

test('an invalid snapshot never applies a partial state', async () => {
  const preview = createPreview({ fetchResult: { ok: true, state: { plugins: { pages: null } } } });
  await preview.ready();
  assert.equal(preview.calls.applied.length, 0);
  assert.equal(preview.bridge.data.state, null);
  assert.equal(preview.calls.fixtures, 0);
  assert.match(preview.toolbar().children[0].textContent, /snapshot is not valid/);
});

test('debug applies the current snapshot, not an older browser copy', async () => {
  const currentState = exampleData().state;
  currentState.generalPage.sections[0].fields[0].value = 5;
  const modifiedAt = '2026-11-30T12:30:00.000Z';
  const preview = createPreview({ cachedData: exampleData(), fetchResult: { ok: true, state: currentState, snapshotModifiedAt: modifiedAt } });
  await preview.ready();
  assert.equal(preview.calls.applied.length, 1);
  assert.equal(preview.calls.applied[0].generalPage.sections[0].fields[0].value, 5);
  assert.equal(preview.calls.fixtures, 0);
  assert.equal(preview.calls.localReads, 0);
  assert.equal(preview.calls.localWrites, 0);
  assert.equal(preview.calls.sessionReads, 0);
  assert.equal(preview.calls.sessionWrites, 0);
  assert.equal(preview.toolbar().children[0].textContent, `Snapshot time: ${modifiedAt}`);
  assert.match(preview.toolbar().innerHTML, /Read-only application snapshot\. Not a live connection\./);
  assert.doesNotMatch(preview.toolbar().innerHTML, /Automation example/);
  assert.ok(preview.controls.every((control) => control.disabled));
  assert.equal(preview.calls.observers.length, 1);
  const newControl = new PreviewElement('input');
  preview.controls.push(newControl);
  preview.calls.observers[0].callback();
  assert.equal(newControl.disabled, true);
  preview.toolbar().querySelector('button').listeners.get('click')();
  assert.equal(preview.calls.reloads, 1);
  assert.equal(preview.calls.localWrites, 0);
  assert.equal(preview.calls.sessionWrites, 0);
});

test('a snapshot with no timestamp shows that its time is unavailable', async () => {
  const preview = createPreview({ fetchResult: { ok: true, state: exampleData().state } });
  await preview.ready();
  assert.equal(preview.calls.applied.length, 1);
  assert.equal(preview.toolbar().children[0].textContent, 'Snapshot time: not available');
});

test('workspace example saves and resets appearance without replacing other settings', () => {
  const preview = createPreview({ search: '?source=examples&scenario=workspaces' });
  const bridge = preview.bridge;
  const previousPlugins = JSON.stringify(bridge.data.state.plugins);
  const saved = bridge.saveSyntheticWorkspaceAppearance('workspace-1', 'Work <test>', 'aabbcc');
  assert.equal(saved.ok, true);
  assert.equal(saved.settings.workspaces[0].customName, 'Work <test>');
  assert.equal(saved.settings.workspaces[0].color, '#AABBCC');
  assert.equal(JSON.stringify(bridge.data.state.plugins), previousPlugins);
  assert.equal(bridge.saveSyntheticWorkspaceAppearance('workspace-1', 'Invalid', 'bad-color').ok, false);
  assert.equal(bridge.data.state.syntheticWorkspaces.workspaces[0].customName, 'Work <test>');
  const reset = bridge.resetSyntheticWorkspaceAppearance('workspace-1');
  assert.equal(reset.ok, true);
  assert.equal(reset.settings.workspaces[0].customName, '');
  assert.equal(reset.settings.workspaces[0].color, '#49A84A');
  assert.equal(preview.calls.localWrites, 2);
});

test('workspace example failures keep the previous data and unavailable actions stay off', () => {
  const preview = createPreview({ search: '?source=examples&scenario=save-error' });
  const bridge = preview.bridge;
  const before = JSON.stringify(bridge.data.state.syntheticWorkspaces);
  assert.equal(bridge.saveSyntheticWorkspaceAppearance('workspace-1', 'Unsaved', '112233').ok, false);
  assert.equal(bridge.resetSyntheticWorkspaceAppearance('workspace-1').ok, false);
  assert.equal(JSON.stringify(bridge.data.state.syntheticWorkspaces), before);
  assert.equal(preview.calls.localWrites, 0);
  assert.equal(bridge.runSyntheticWorkspaceSettingsAction('not-an-action').ok, false);
  bridge.data.state.syntheticWorkspaces.canRestoreWindows = false;
  assert.equal(bridge.runSyntheticWorkspaceSettingsAction('restore').ok, false);
  assert.equal(preview.calls.logs.length, 0);
  assert.equal(bridge.runSyntheticWorkspaceSettingsAction('overview').ok, true);
  assert.equal(preview.calls.logs.length, 1);
});

test('workspace examples keep stable identities and truthful off/loading flags', () => {
  const context = { window: {} };
  vm.runInNewContext(readFileSync(join(__dirname, 'fixtures.js'), 'utf8'), context);
  for (const scenario of ['workspaces', 'workspaces-disabled', 'workspaces-error', 'workspaces-loading']) {
    const data = context.window.createSettingsDevData(scenario);
    const settings = data.state.syntheticWorkspaces;
    assert.equal(settings.workspaces.length, 8);
    assert.equal(new Set(settings.workspaces.map((workspace) => workspace.id)).size, 8);
    assert.equal(settings.canEdit, scenario !== 'workspaces-disabled');
    assert.equal(settings.canOpenOverview, scenario === 'workspaces');
    assert.equal(settings.canRestoreWindows, scenario === 'workspaces');
    assert.equal(data.state.plugins.pages.some((page) => page.id === 'SyntheticWorkspaces'), true);
    assert.equal(data.state.plugins.pages.find((page) => page.id === 'SyntheticWorkspaces').enabled, scenario !== 'workspaces-disabled');
  }
});

test('example plugin enable keeps the Plugins switch and simulates startup on reload', () => {
  const fixturesContext = { window: {} };
  vm.runInNewContext(readFileSync(join(__dirname, 'fixtures.js'), 'utf8'), fixturesContext);
  const cached = structuredClone(fixturesContext.window.createSettingsDevData('workspaces-disabled'));
  const preview = createPreview({ search: '?source=examples&scenario=workspaces-disabled', cachedData: cached });
  assert.equal(preview.bridge.togglePlugin('SyntheticWorkspaces', true).ok, true);
  assert.equal(preview.bridge.data.state.plugins.available.includes('SyntheticWorkspaces'), true);
  assert.equal(preview.bridge.data.state.syntheticWorkspaces.status, 'stopped');
  assert.equal(preview.bridge.data.state.syntheticWorkspaces.canOpenOverview, false);
  const reloaded = createPreview({ search: '?source=examples&scenario=workspaces-disabled', cachedData: preview.bridge.data });
  assert.equal(reloaded.bridge.data.state.syntheticWorkspaces.status, 'running');
  assert.equal(reloaded.bridge.data.state.syntheticWorkspaces.canOpenOverview, true);
  assert.equal(reloaded.calls.logs.length, 0);
});
