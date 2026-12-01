const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const classesDirectory = path.join(__dirname, '..', 'classes');
const controllerSource = readFileSync(path.join(classesDirectory, 'SyntheticWorkspacesController.js'), 'utf8');
const bridgeSource = readFileSync(path.join(classesDirectory, 'AhkHostBridge.js'), 'utf8');
const pickerSource = readFileSync(path.join(classesDirectory, 'ColorPickerController.js'), 'utf8');
const rendererSource = readFileSync(path.join(classesDirectory, 'SettingsFormPluginPagesRenderer.js'), 'utf8');
const searchSource = readFileSync(path.join(classesDirectory, 'SettingsSearchController.js'), 'utf8');
const pageSource = readFileSync(path.join(classesDirectory, '..', 'Pages', 'SettingsPage.js'), 'utf8');

function createSettings(overrides = {}) {
  return {
    enabled: true, loaded: true, running: true, switchingEnabled: true, status: 'running', message: '', error: '',
    canEdit: true, canOpenOverview: true, canRestoreWindows: true, actionReason: '',
    workspaces: ['n', 'ne', 'e', 'se', 's', 'sw', 'w', 'nw'].map((slot, idx) => ({
      id: `workspace-${idx + 1}`, slot, badge: '↑', directionLabel: slot.toUpperCase(), customName: '', customColor: '', defaultColor: '#49A84A', label: '↑', color: '#49A84A'
    })), ...overrides
  };
}

function withAppearance(settings, workspaceId, customName, customColor) {
  const result = structuredClone(settings);
  Object.assign(result.workspaces.find((workspace) => workspace.id === workspaceId), { customName, customColor });
  return result;
}

function createInput() {
  return { value: '', disabled: false, dataset: {}, selectionStart: 0, selectionEnd: 0, setSelectionRange(start, end) { this.selectionStart = start; this.selectionEnd = end; } };
}

function createRow(workspaceId) {
  const buttons = [{ disabled: false }, { disabled: false }];
  const element = { dataset: { workspaceId }, removed: false, remove() { this.removed = true; }, querySelectorAll() { return buttons; } };
  const name = createInput();
  const color = createInput();
  name.dataset.swField = 'customName';
  color.dataset.swField = 'customColor';
  name.closest = color.closest = () => element;
  return { element, workspaceId, name, color, buttons, swatch: { style: {} }, direction: { textContent: '' }, error: { textContent: '' },
    saved: { customName: '', customColor: '' }, versions: { customName: 0, customColor: 0 }, dirty: new Set(), pending: false, queuedRequest: null, defaultColor: '' };
}

function createHarness(hostBridge = {}) {
  const nodes = new Map();
  for (const selector of ['[data-sw-status]', '[data-sw-message]', '[data-sw-error]', '[data-sw-action-reason]', '[data-sw-action="overview"]', '[data-sw-action="restore"]']) {
    nodes.set(selector, { textContent: '', disabled: false });
  }
  nodes.set('[data-sw-rows]', { children: [], append(element) { this.children.push(element); } });
  const root = { parentElement: null, innerHTML: '', remove() { this.parentElement = null; }, setAttribute() {}, addEventListener() {}, querySelector(selector) { return nodes.get(selector); }, querySelectorAll() { return []; } };
  const section = { querySelector() { return null; }, insertBefore(element) { element.parentElement = this; } };
  const document = { activeElement: null, getElementById(id) { return id === 'section-plugin-SyntheticWorkspaces' ? section : null; }, createElement() { return root; } };
  const context = vm.createContext({ document, window: {}, SettingsUi: { prepare() {} }, console });
  vm.runInContext(`${controllerSource}\nthis.Controller = SyntheticWorkspacesController;`, context);
  const controller = new context.Controller(hostBridge);
  controller._createRow = createRow;
  return { controller, document, nodes, root, context };
}

function markInput(controller, input, value) {
  input.value = value;
  controller._onInput({ target: input });
}

test('an old snapshot does not invent workspace data or usable actions', () => {
  const { controller, nodes } = createHarness();
  controller.applyState({});
  assert.equal(controller.rows.size, 0);
  assert.match(nodes.get('[data-sw-status]').textContent, /not in this snapshot/);
  assert.equal(nodes.get('[data-sw-action="overview"]').disabled, true);
  assert.equal(nodes.get('[data-sw-action="restore"]').disabled, true);
});

test('eight real rows use host permissions and metadata stays text', () => {
  const { controller, nodes, root } = createHarness();
  const settings = createSettings({ loaded: false, running: false, switchingEnabled: false, status: 'error', error: '<failed>', canEdit: false, canOpenOverview: false, canRestoreWindows: false });
  settings.workspaces[0].directionLabel = '<img src=x onerror=fail()>';
  controller.applyState({ syntheticWorkspaces: settings });
  assert.equal(controller.rows.size, 8);
  assert.equal(controller.rows.get('workspace-1').name.disabled, true);
  assert.match(controller.rows.get('workspace-1').direction.textContent, /<img/);
  assert.equal(nodes.get('[data-sw-error]').textContent, '<failed>');
  assert.equal(root.innerHTML.includes('<img'), false);
  assert.equal(nodes.get('[data-sw-action="overview"]').disabled, true);
});

test('state pushes keep focused edits, selection, and existing input nodes', () => {
  const { controller, document } = createHarness();
  const settings = createSettings();
  controller.applyState({ syntheticWorkspaces: settings });
  const row = controller.rows.get('workspace-1');
  document.activeElement = row.name;
  markInput(controller, row.name, 'Current draft');
  row.name.setSelectionRange(3, 7);
  controller.applyState({ syntheticWorkspaces: withAppearance(settings, 'workspace-1', 'Host value', '123456') });
  assert.equal(controller.rows.get('workspace-1'), row);
  assert.equal(row.name.value, 'Current draft');
  assert.equal(row.name.selectionStart, 3);
  assert.equal(row.name.selectionEnd, 7);
  assert.equal(row.color.value, '123456');
});

test('appearance saves use canonical hex and returned settings', async () => {
  const settings = createSettings();
  const calls = [];
  const { controller } = createHarness({ saveSyntheticWorkspaceAppearance(workspaceId, customName, customColor) {
    calls.push({ workspaceId, customName, customColor });
    return { ok: true, settings: withAppearance(settings, workspaceId, customName, customColor) };
  } });
  controller.applyState({ syntheticWorkspaces: settings });
  const row = controller.rows.get('workspace-1');
  markInput(controller, row.name, 'Project, A');
  markInput(controller, row.color, '0xab12ef');
  await controller._saveRow(row);
  assert.deepEqual(calls, [{ workspaceId: 'workspace-1', customName: 'Project, A', customColor: 'AB12EF' }]);
  assert.equal(row.saved.customName, 'Project, A');
  assert.equal(row.color.value, 'AB12EF');
  assert.equal(row.dirty.size, 0);
});

test('invalid colors remain editable and never reach the host', () => {
  let calls = 0;
  const { controller } = createHarness({ saveSyntheticWorkspaceAppearance() { calls += 1; } });
  controller.applyState({ syntheticWorkspaces: createSettings() });
  const row = controller.rows.get('workspace-1');
  markInput(controller, row.color, 'not a color');
  controller._saveRow(row);
  assert.equal(calls, 0);
  assert.equal(row.color.value, 'not a color');
  assert.match(row.error.textContent, /six hex digits/);
});

test('a failed save rolls back unchanged fields and keeps focus selection', async () => {
  const { controller, document } = createHarness({ saveSyntheticWorkspaceAppearance() { return { ok: false, error: '<write failed>' }; } });
  controller.applyState({ syntheticWorkspaces: withAppearance(createSettings(), 'workspace-1', 'Saved name', '') });
  const row = controller.rows.get('workspace-1');
  document.activeElement = row.name;
  markInput(controller, row.name, 'Bad value');
  row.name.setSelectionRange(1, 4);
  await controller._saveRow(row);
  assert.equal(row.name.value, 'Saved name');
  assert.equal(row.name.selectionStart, 1);
  assert.equal(row.name.selectionEnd, 4);
  assert.equal(row.error.textContent, '<write failed>');
});

test('queued saves keep later drafts and changes in another row', async () => {
  let finishFirst;
  const calls = [];
  const settings = createSettings();
  const { controller, document } = createHarness({ saveSyntheticWorkspaceAppearance(workspaceId, customName, customColor) {
    calls.push(customName);
    const response = { ok: true, settings: withAppearance(settings, workspaceId, customName, customColor) };
    return calls.length === 1 ? new Promise((resolve) => { finishFirst = () => resolve(response); }) : response;
  } });
  controller.applyState({ syntheticWorkspaces: settings });
  const row = controller.rows.get('workspace-1');
  const other = controller.rows.get('workspace-2');
  document.activeElement = row.name;
  markInput(controller, row.name, 'First');
  const firstSave = controller._saveRow(row);
  markInput(controller, row.name, 'Second');
  controller._saveRow(row);
  markInput(controller, row.name, 'Still typing');
  markInput(controller, other.name, 'Other draft');
  finishFirst();
  await firstSave;
  await Promise.resolve();
  assert.deepEqual(calls, ['First', 'Second']);
  assert.equal(row.saved.customName, 'Second');
  assert.equal(row.name.value, 'Still typing');
  assert.equal(other.name.value, 'Other draft');
  assert.equal(row.dirty.has('customName'), true);
});

test('a failure cannot roll back a newer draft', async () => {
  let rejectSave;
  const { controller } = createHarness({ saveSyntheticWorkspaceAppearance() { return new Promise((resolve) => { rejectSave = resolve; }); } });
  controller.applyState({ syntheticWorkspaces: createSettings() });
  const row = controller.rows.get('workspace-1');
  markInput(controller, row.name, 'Submitted');
  const saving = controller._saveRow(row);
  markInput(controller, row.name, 'New draft');
  rejectSave({ ok: false, error: 'Denied' });
  await saving;
  assert.equal(row.name.value, 'New draft');
  assert.equal(row.dirty.has('customName'), true);
  assert.equal(row.error.textContent, 'Denied');
});

test('reset uses its own host call and restores inherited colors', async () => {
  const calls = [];
  const settings = createSettings();
  const { controller } = createHarness({ resetSyntheticWorkspaceAppearance(workspaceId) { calls.push(workspaceId); return { ok: true, settings }; } });
  controller.applyState({ syntheticWorkspaces: withAppearance(settings, 'workspace-1', 'Custom', 'AABBCC') });
  const row = controller.rows.get('workspace-1');
  await controller._saveRow(row, true);
  assert.deepEqual(calls, ['workspace-1']);
  assert.equal(row.name.value, '');
  assert.equal(row.color.value, '');
  assert.equal(row.swatch.style.background, '#49A84A');
});

test('read-only snapshots and unavailable actions never call the host', async () => {
  let calls = 0;
  const host = { readOnly: true, saveSyntheticWorkspaceAppearance() { calls += 1; }, resetSyntheticWorkspaceAppearance() { calls += 1; }, runSyntheticWorkspaceSettingsAction() { calls += 1; } };
  const { controller, nodes } = createHarness(host);
  controller.applyState({ syntheticWorkspaces: createSettings() });
  await controller._saveRow(controller.rows.get('workspace-1'));
  await controller._saveRow(controller.rows.get('workspace-1'), true);
  await controller._runAction('overview');
  await controller._runAction('restore');
  assert.equal(calls, 0);
  assert.equal(controller.rows.get('workspace-1').name.disabled, true);
  assert.match(nodes.get('[data-sw-action-reason]').textContent, /read-only/);
  host.readOnly = false;
  controller.applyState({ syntheticWorkspaces: createSettings({ canOpenOverview: false, canRestoreWindows: false }) });
  await controller._runAction('overview');
  await controller._runAction('restore');
  assert.equal(calls, 0);
});

test('only an explicit action calls the host and errors stay inline', async () => {
  const calls = [];
  const { controller, nodes } = createHarness({ runSyntheticWorkspaceSettingsAction(command) { calls.push(command); return { ok: false, error: '<action failed>' }; } });
  controller.applyState({ syntheticWorkspaces: createSettings() });
  assert.equal(calls.length, 0);
  await controller._runAction('overview');
  assert.deepEqual(calls, ['overview']);
  assert.equal(nodes.get('[data-sw-error]').textContent, '<action failed>');
});

test('repeated workspace failure text appears once in its alert after trimming', () => {
  const { controller, nodes, root } = createHarness();
  controller.applyState({ syntheticWorkspaces: createSettings({ status: 'error', message: '  Same failure ', error: 'Same failure', actionReason: '\tSame failure\n' }) });
  assert.equal(nodes.get('[data-sw-error]').textContent, 'Same failure');
  assert.equal(nodes.get('[data-sw-message]').textContent, '');
  assert.equal(nodes.get('[data-sw-action-reason]').textContent, '');
  assert.equal(nodes.get('[data-sw-message]').hidden, true);
  assert.equal(nodes.get('[data-sw-action-reason]').hidden, true);
  assert.match(root.innerHTML, /data-sw-error[^>]*role="alert"/);
});

test('distinct workspace errors and help are not removed as duplicates', async () => {
  const { controller, nodes } = createHarness({ runSyntheticWorkspaceSettingsAction() { return { ok: false, error: 'Action failed.' }; } });
  controller.applyState({ syntheticWorkspaces: createSettings({ message: 'Runtime failed.', error: ' Runtime failed. ', actionReason: 'Use recovery before switching.' }) });
  await controller._runAction('overview');
  assert.equal(nodes.get('[data-sw-error]').textContent, 'Action failed.\nRuntime failed.');
  assert.equal(nodes.get('[data-sw-message]').textContent, '');
  assert.equal(nodes.get('[data-sw-action-reason]').textContent, 'Use recovery before switching.');
  controller.applyState({ syntheticWorkspaces: createSettings({ message: 'Status detail.', error: 'Disk error.', actionReason: 'Recovery detail.' }) });
  assert.equal(nodes.get('[data-sw-error]').textContent, 'Disk error.');
  assert.equal(nodes.get('[data-sw-message]').textContent, 'Status detail.');
  assert.equal(nodes.get('[data-sw-action-reason]').textContent, 'Recovery detail.');
  assert.equal(nodes.get('[data-sw-message]').hidden, false);
  assert.equal(nodes.get('[data-sw-action-reason]').hidden, false);
});

test('read-only help remains visible beside a deduplicated runtime error', () => {
  const { controller, nodes } = createHarness({ readOnly: true });
  controller.applyState({ syntheticWorkspaces: createSettings({ message: 'Same failure', error: 'Same failure', actionReason: 'Same failure' }) });
  assert.equal(nodes.get('[data-sw-error]').textContent, 'Same failure');
  assert.equal(nodes.get('[data-sw-message]').textContent, '');
  assert.match(nodes.get('[data-sw-action-reason]').textContent, /read-only/);
});

test('the appearance AHK bridge keeps one exact typed payload and normalizes replies', () => {
  const calls = [];
  const host = {
    SaveSyntheticWorkspaceAppearance(payload) { calls.push(JSON.parse(payload)); return '{"ok":true,"settings":{"workspaces":[]}}'; },
    ResetSyntheticWorkspaceAppearance(workspaceId) { return JSON.stringify({ ok: true, id: workspaceId }); }
  };
  const context = vm.createContext({ window: { chrome: { webview: { hostObjects: { sync: host } } } }, console });
  vm.runInContext(`${bridgeSource}\nthis.Bridge = AhkHostBridge;`, context);
  const bridge = new context.Bridge();
  assert.equal(bridge.saveSyntheticWorkspaceAppearance('workspace-1', 'Имя, "one"', 'AABBCC').ok, true);
  assert.deepEqual(calls, [{ workspaceId: 'workspace-1', customName: 'Имя, "one"', customColor: 'AABBCC' }]);
  assert.equal(bridge.resetSyntheticWorkspaceAppearance('workspace-2').id, 'workspace-2');
});

function createQueuedBridge(queue = null, withChannel = true) {
  const harness = { calls: [], listeners: [], timers: new Map(), delays: [], timerId: 0 };
  harness.post = (message) => harness.listeners.forEach((listener) => listener({ data: message }));
  harness.reply = (requestId, result) => harness.post({ type: 'synthetic-workspace-settings-result', requestId, result: JSON.stringify(result) });
  const host = { RunSyntheticWorkspaceSettingsAction(command, requestId) {
    harness.calls.push({ command, requestId });
    return queue ? queue(command, requestId, harness) : JSON.stringify({ ok: true, queued: true, requestId });
  } };
  const channel = { hostObjects: { sync: host } };
  if (withChannel) channel.addEventListener = (name, listener) => { assert.equal(name, 'message'); harness.listeners.push(listener); };
  const context = vm.createContext({ window: { chrome: { webview: channel } }, console,
    setTimeout(callback, delay) { const timerId = ++harness.timerId; harness.timers.set(timerId, callback); harness.delays.push(delay); return timerId; },
    clearTimeout(timerId) { harness.timers.delete(timerId); }
  });
  vm.runInContext(`${bridgeSource}\nthis.Bridge = AhkHostBridge;`, context);
  harness.bridge = new context.Bridge();
  return harness;
}

test('queue acknowledgement is not workspace action success', async () => {
  const harness = createQueuedBridge();
  let settled = false;
  const pending = harness.bridge.runSyntheticWorkspaceSettingsAction('overview');
  pending.then(() => { settled = true; });
  await Promise.resolve();
  assert.equal(settled, false);
  assert.equal(harness.calls.length, 1);
  const requestId = harness.calls[0].requestId;
  assert.match(requestId, /^[A-Za-z0-9_-]{1,64}$/);
  assert.deepEqual(harness.delays, [20000]);
  harness.post({ type: 'other-message', requestId, result: '{"ok":true}' });
  harness.reply('unknown-request', { ok: true });
  await Promise.resolve();
  assert.equal(settled, false);
  harness.reply(requestId, { ok: 1, settings: { status: 'running' } });
  const result = await pending;
  assert.equal(result.ok, 1);
  assert.equal(result.settings.status, 'running');
  assert.equal(harness.bridge._workspaceActionRequests.size, 0);
  assert.equal(harness.timers.size, 0);
});

test('workspace results are matched out of order and duplicate replies are ignored', async () => {
  const harness = createQueuedBridge();
  let firstSettled = false;
  const first = harness.bridge.runSyntheticWorkspaceSettingsAction('overview');
  first.then(() => { firstSettled = true; });
  const second = harness.bridge.runSyntheticWorkspaceSettingsAction('restore');
  const firstId = harness.calls[0].requestId;
  const secondId = harness.calls[1].requestId;
  assert.notEqual(firstId, secondId);
  assert.equal(harness.listeners.length, 1);
  harness.reply(secondId, { ok: false, error: 'Restore failed.' });
  assert.equal((await second).error, 'Restore failed.');
  harness.reply(secondId, { ok: true });
  await Promise.resolve();
  assert.equal(firstSettled, false);
  assert.equal(harness.bridge._workspaceActionRequests.size, 1);
  harness.reply(firstId, { ok: true });
  assert.equal((await first).ok, true);
  assert.equal(harness.timers.size, 0);
});

test('the request exists before the queue call and an early result waits for a valid ack', async () => {
  const harness = createQueuedBridge((command, requestId, services) => {
    assert.equal(services.bridge._workspaceActionRequests.has(requestId), true);
    services.reply(requestId, { ok: true, command });
    return JSON.stringify({ ok: 1, queued: 1, requestId });
  });
  assert.equal((await harness.bridge.runSyntheticWorkspaceSettingsAction('overview')).command, 'overview');
  assert.equal(harness.bridge._workspaceActionRequests.size, 0);
  assert.equal(harness.timers.size, 0);
  const invalid = createQueuedBridge((command, requestId, services) => {
    services.reply(requestId, { ok: true });
    return JSON.stringify({ ok: true, queued: true, requestId: 'different-request' });
  });
  assert.equal((await invalid.bridge.runSyntheticWorkspaceSettingsAction('overview')).ok, false);
});

test('invalid queue replies fail closed without an inline success fallback', async () => {
  const replies = [
    () => '{"ok":true,"command":"overview"}',
    (requestId) => JSON.stringify({ ok: true, queued: false, requestId }),
    () => '{"ok":true,"queued":true,"requestId":"wrong"}',
    () => 'not JSON',
    () => '{"ok":false,"error":"Queue is full."}'
  ];
  for (const reply of replies) {
    const harness = createQueuedBridge((command, requestId) => reply(requestId));
    const result = await harness.bridge.runSyntheticWorkspaceSettingsAction('overview');
    assert.equal(result.ok, false);
    assert.equal(typeof result.error, 'string');
    assert.equal(harness.calls.length, 1);
    assert.equal(harness.bridge._workspaceActionRequests.size, 0);
    assert.equal(harness.timers.size, 0);
  }
});

test('a malformed matching result resolves an error and releases its timer', async () => {
  for (const result of ['not JSON', 'null', '{}', { ok: true }]) {
    const harness = createQueuedBridge();
    const pending = harness.bridge.runSyntheticWorkspaceSettingsAction('overview');
    harness.post({ type: 'synthetic-workspace-settings-result', requestId: harness.calls[0].requestId, result });
    assert.equal((await pending).ok, false);
    assert.equal(harness.bridge._workspaceActionRequests.size, 0);
    assert.equal(harness.timers.size, 0);
  }
});

test('an unanswered workspace action times out and late results stay ignored', async () => {
  const harness = createQueuedBridge();
  const pending = harness.bridge.runSyntheticWorkspaceSettingsAction('overview');
  const requestId = harness.calls[0].requestId;
  [...harness.timers.values()][0]();
  const result = await pending;
  assert.equal(result.ok, false);
  assert.match(result.error, /reply in time/);
  harness.reply(requestId, { ok: true });
  assert.equal(harness.bridge._workspaceActionRequests.size, 0);
  assert.equal(harness.timers.size, 0);
});

test('missing result channels, invalid commands, and queue exceptions cannot run inline', async () => {
  const noChannel = createQueuedBridge(null, false);
  assert.match((await noChannel.bridge.runSyntheticWorkspaceSettingsAction('overview')).error, /channel/);
  assert.equal(noChannel.calls.length, 0);
  const unknown = createQueuedBridge();
  assert.equal((await unknown.bridge.runSyntheticWorkspaceSettingsAction('unknown')).ok, false);
  assert.equal(unknown.calls.length, 0);
  const broken = createQueuedBridge(() => { throw new Error('Queue failed.'); });
  assert.equal((await broken.bridge.runSyntheticWorkspaceSettingsAction('overview')).error, 'Queue failed.');
  assert.equal(broken.bridge._workspaceActionRequests.size, 0);
  assert.equal(broken.timers.size, 0);
});

test('the workspace controller stays pending until the queued action result arrives', async () => {
  const harness = createQueuedBridge();
  const { controller, nodes } = createHarness(harness.bridge);
  controller.applyState({ syntheticWorkspaces: createSettings() });
  const action = controller._runAction('overview');
  await Promise.resolve();
  assert.equal(controller.actionPending, true);
  assert.equal(nodes.get('[data-sw-action="overview"]').disabled, true);
  assert.equal(nodes.get('[data-sw-error]').textContent, '');
  harness.reply(harness.calls[0].requestId, { ok: false, error: 'Overview could not open.' });
  await action;
  assert.equal(controller.actionPending, false);
  assert.equal(nodes.get('[data-sw-error]').textContent, 'Overview could not open.');
  assert.equal(nodes.get('[data-sw-action="overview"]').disabled, false);
});

test('the shared picker uses an inherited default without writing the input', () => {
  const context = vm.createContext({ window: {}, document: { getElementById() { return null; } }, console });
  vm.runInContext(`${pickerSource}\nthis.Picker = ColorPickerController;`, context);
  const picker = new context.Picker({ getField() { return null; } });
  picker.targetInput = { value: '', dataset: { colorDefault: '#49A84A' } };
  picker.targetSwatch = { style: {} };
  picker.dialogHex = { value: '' };
  picker.dialogPreview = { style: {} };
  picker.colorWheel = { rgb: [], redraw() {} };
  picker.syncFromTarget();
  assert.equal(picker.targetInput.value, '');
  assert.equal(picker.dialogHex.value, '#49A84A');
  assert.deepEqual(Array.from(picker.colorWheel.rgb), [73, 168, 74]);
  assert.equal(picker.targetSwatch.style.background, '#49A84A');
});

test('turning the plugin off removes only its owned view and drops queued writes', async () => {
  let finishSave;
  let calls = 0;
  const settings = createSettings();
  const { controller } = createHarness({ saveSyntheticWorkspaceAppearance() { calls += 1; return new Promise((resolve) => { finishSave = resolve; }); } });
  controller.applyState({ syntheticWorkspaces: settings });
  const row = controller.rows.get('workspace-1');
  markInput(controller, row.name, 'First');
  const saving = controller._saveRow(row);
  markInput(controller, row.name, 'Queued');
  controller._saveRow(row);
  controller.applyState({ syntheticWorkspaces: settings, plugins: { disabled: ['SyntheticWorkspaces'] } });
  assert.equal(controller.root, null);
  assert.equal(controller.rows.size, 0);
  assert.equal(controller.settings, null);
  finishSave({ ok: true, settings });
  await saving;
  assert.equal(calls, 1);
  assert.equal(controller.root, null);
});

test('a historical disabled workspace page cannot create rows', () => {
  for (const state of [
    { syntheticWorkspaces: createSettings({ enabled: false }) },
    { syntheticWorkspaces: createSettings(), plugins: { pages: [{ id: 'SyntheticWorkspaces', enabled: 0 }] } }
  ]) {
    const { controller } = createHarness();
    controller.applyState(state);
    assert.equal(controller.rows.size, 0);
    assert.equal(controller.root, null);
  }
});

test('loading status shows startup help and cannot run window actions', async () => {
  let calls = 0;
  const { controller, nodes } = createHarness({ runSyntheticWorkspaceSettingsAction() { calls += 1; } });
  controller.applyState({ syntheticWorkspaces: createSettings({ status: 'loading', message: 'Loading plugins.' }) });
  assert.equal(nodes.get('[data-sw-status]').textContent, 'Workspaces are starting.');
  assert.equal(nodes.get('[data-sw-message]').textContent, 'Loading plugins.');
  assert.match(nodes.get('[data-sw-action-reason]').textContent, /startup/);
  assert.equal(nodes.get('[data-sw-action="overview"]').disabled, true);
  assert.equal(nodes.get('[data-sw-action="restore"]').disabled, true);
  await controller._runAction('overview');
  await controller._runAction('restore');
  assert.equal(calls, 0);
  const row = controller.rows.get('workspace-1');
  markInput(controller, row.name, 'Draft during startup');
  controller.applyState({ syntheticWorkspaces: createSettings() });
  assert.equal(controller.rows.get('workspace-1'), row);
  assert.equal(row.name.value, 'Draft during startup');
  assert.equal(nodes.get('[data-sw-status]').textContent, 'Workspaces are running.');
});

function createRendererHarness() {
  const links = new Map();
  const sections = new Map();
  const pluginsSlot = {};
  const nav = {
    querySelector(selector) {
      if (selector === '[data-section="plugins"]') return { closest() { return pluginsSlot; } };
      if (selector === '[data-section="hotkeys"]') return null;
      const match = /data-section="([^"]+)"/.exec(selector);
      return match ? links.get(match[1]) : null;
    },
    querySelectorAll() { return [...links.values()]; },
    appendChild(wrapper) { const link = wrapper.children[0]; links.set(link.getAttribute('data-section'), link); }
  };
  const content = { querySelectorAll() { return [...sections.values()]; }, appendChild(section) { sections.set(section.id, section); } };
  const document = {
    querySelector(selector) { return selector === '.settings-nav' ? nav : content; },
    getElementById(id) { return sections.get(id); },
    createElement() {
      return {
        children: [], attributes: {}, dataset: {}, className: '',
        setAttribute(name, value) { this.attributes[name] = value; }, getAttribute(name) { return this.attributes[name]; },
        appendChild(child) { this.children.push(child); child.parentElement = this; },
        matches(selector) { return selector === '.nav-item' && this.className === 'nav-item'; },
        querySelector() { return this.children[0] || null; }, closest() { return this.parentElement || this; },
        remove() { sections.delete(this.id); links.delete(this.getAttribute('data-section') || this.children[0]?.getAttribute('data-section')); }
      };
    }
  };
  const context = vm.createContext({ document, CSS: { escape: String }, SettingsFormSerializer: { signature: JSON.stringify } });
  vm.runInContext(`${rendererSource}\nthis.Renderer = SettingsFormPluginPagesRenderer;`, context);
  const renderer = new context.Renderer({ _escapeHtml: String, _isPluginResetAllBound: true });
  renderer._upsertPluginPage = () => {};
  return { renderer, links, sections };
}

test('the renderer removes disabled pages and navigation, then adds late enabled pages', () => {
  const { renderer, links, sections } = createRendererHarness();
  renderer.renderPluginSettingsPages([{ id: 'First', enabled: true }]);
  assert.equal(links.has('plugin-First'), true);
  assert.equal(sections.has('section-plugin-First'), true);
  renderer.renderPluginSettingsPages([{ id: 'First', enabled: false }, { id: 'Late', enabled: true }, { id: 'Blocked', enabled: true }], ['blocked']);
  assert.equal(links.has('plugin-First'), false);
  assert.equal(sections.has('section-plugin-First'), false);
  assert.equal(links.has('plugin-Late'), true);
  assert.equal(sections.has('section-plugin-Late'), true);
  assert.equal(links.has('plugin-Blocked'), false);
  assert.equal(sections.has('section-plugin-Blocked'), false);
});

test('search never targets a disabled page, but global hotkey repairs remain available', () => {
  const context = vm.createContext({ document: { getElementById() { return null; } }, CSS: { escape: String } });
  vm.runInContext(`${searchSource}\nthis.Search = SettingsSearchController;`, context);
  const search = Object.create(context.Search.prototype);
  search.state = { plugins: { disabled: ['First'], pages: [
    { id: 'First', enabled: true, sections: [{ fields: [{ key: 'Hidden' }] }], actions: [{ action: 'HiddenAction' }] },
    { id: 'Off', enabled: false, sections: [{ fields: [{ key: 'AlsoHidden' }] }] },
    { id: 'Visible', enabled: true, sections: [{ fields: [{ key: 'Shown' }] }], actions: [{ action: 'VisibleAction' }] }
  ] } };
  search.form = { _hotkeyEntries: [{ hotKey: 'F1', action: 'HiddenAction()' }], getHotkeysForAction(action) { return action === 'HiddenAction' ? ['F1'] : []; } };
  const entries = search._entries();
  assert.equal(entries.some((entry) => entry.page === 'plugin-First' || entry.page === 'plugin-Off'), false);
  assert.equal(entries.some((entry) => entry.page === 'plugin-Visible'), true);
  assert.equal(entries.some((entry) => entry.page === 'hotkeys' && entry.hotkey === 'F1'), true);
});

test('quiet refresh preserves navigation, focus, and exact replay while late pages arrive', () => {
  const shell = { scrollTop: 72 };
  const document = { activeElement: null, querySelector(selector) { return selector === '.settings-page-shell' ? shell : null; } };
  const context = vm.createContext({ document, CSS: { escape: String }, performance: { now() { return 0; } }, SettingsUi: { prepare() {} }, console });
  vm.runInContext(`${pageSource}\nthis.Page = SettingsPage;`, context);
  const page = Object.create(context.Page.prototype);
  const applied = [];
  const navigated = [];
  const control = { isConnected: true, disabled: false, selectionStart: 2, selectionEnd: 4, selectionDirection: 'backward',
    closest() { return { id: 'section-plugin-First' }; }, focus() { document.activeElement = this; },
    setSelectionRange(start, end, direction) { this.selectionStart = start; this.selectionEnd = end; this.selectionDirection = direction; } };
  document.activeElement = control;
  Object.assign(page, {
    _currentSection: 'plugin-First', _lastAppliedState: { plugins: { pages: [{ id: 'First', enabled: true }], disabled: [] } },
    form: { applyState(state) { applied.push(state); document.activeElement = null; shell.scrollTop = 0; return {}; } },
    automations: { applyState() {} }, syntheticWorkspaces: { applyState() {} }, search: { applyState() {} },
    _applyUIScaling() {}, _isVerboseUiDebug() { return false; }, dom: { getNavItem() { return null; } },
    _showSection(name) { navigated.push(name); this._currentSection = name; }
  });
  const state = { openPage: 'logs', pageRequest: { kind: 'automation' }, plugins: { disabled: [], pages: [{ id: 'First', enabled: true }, { id: 'Late', enabled: true }] } };
  page.applyState(state, { preserveView: 1 });
  assert.equal(applied[0].openPage, 'plugin-First');
  assert.equal(applied[0].pageRequest, undefined);
  assert.equal(applied[0].plugins.pages.length, 2);
  assert.equal(document.activeElement, control);
  assert.equal(control.selectionDirection, 'backward');
  assert.equal(shell.scrollTop, 72);
  assert.equal(navigated.length, 0);
  assert.equal(JSON.stringify(page._lastAppliedState), JSON.stringify(state));
  const disabled = structuredClone(state);
  disabled.plugins.disabled = ['First'];
  page.applyState(disabled, { preserveView: 1 });
  assert.equal(applied[1].plugins.pages.some((entry) => entry.id === 'First'), false);
  assert.deepEqual(navigated, ['plugins']);
  assert.equal(document.activeElement, null);
  assert.equal(shell.scrollTop, 0);
});
