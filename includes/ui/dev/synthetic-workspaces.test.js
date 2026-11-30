const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const classesDirectory = path.join(__dirname, '..', 'classes');
const controllerSource = readFileSync(path.join(classesDirectory, 'SyntheticWorkspacesController.js'), 'utf8');
const bridgeSource = readFileSync(path.join(classesDirectory, 'AhkHostBridge.js'), 'utf8');
const pickerSource = readFileSync(path.join(classesDirectory, 'ColorPickerController.js'), 'utf8');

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
  const root = { parentElement: null, innerHTML: '', setAttribute() {}, addEventListener() {}, querySelector(selector) { return nodes.get(selector); }, querySelectorAll() { return []; } };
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
  const settings = createSettings({ enabled: false, loaded: false, running: false, switchingEnabled: false, status: 'error', error: '<failed>', canEdit: false, canOpenOverview: false, canRestoreWindows: false });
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

test('the AHK bridge keeps one exact typed payload and normalizes replies', () => {
  const calls = [];
  const host = {
    SaveSyntheticWorkspaceAppearance(payload) { calls.push(JSON.parse(payload)); return '{"ok":true,"settings":{"workspaces":[]}}'; },
    ResetSyntheticWorkspaceAppearance(workspaceId) { return JSON.stringify({ ok: true, id: workspaceId }); },
    RunSyntheticWorkspaceSettingsAction(command) { return JSON.stringify({ ok: true, command }); }
  };
  const context = vm.createContext({ window: { chrome: { webview: { hostObjects: { sync: host } } } }, console });
  vm.runInContext(`${bridgeSource}\nthis.Bridge = AhkHostBridge;`, context);
  const bridge = new context.Bridge();
  assert.equal(bridge.saveSyntheticWorkspaceAppearance('workspace-1', 'Имя, "one"', 'AABBCC').ok, true);
  assert.deepEqual(calls, [{ workspaceId: 'workspace-1', customName: 'Имя, "one"', customColor: 'AABBCC' }]);
  assert.equal(bridge.resetSyntheticWorkspaceAppearance('workspace-2').id, 'workspace-2');
  assert.equal(bridge.runSyntheticWorkspaceSettingsAction('restore').command, 'restore');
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
