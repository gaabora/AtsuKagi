'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const uiPath = path.join(__dirname, '..', 'plugins', 'SyntheticWorkspaces', 'ui');
const controllerPath = path.join(uiPath, 'overview-controller.js');
const { SLOT_GRID, SLOT_DETAILS, OverviewModel, OverviewJournal, copyJournalText, nextSlot, nearestWindow, projectScreen, rectPercent, planFreeformDrop, safeColor, textColor, safeIcon, workspaceHeading, startOverview } = require(controllerPath);
let passedChecks = 0;
const asyncChecks = [];

function test(name, callback) {
  function pass() {
    passedChecks += 1;
    process.stdout.write('PASS: SyntheticWorkspacesOverviewUiTests.' + name + '\n');
  }
  function fail(error) {
    process.exitCode = 1;
    process.stdout.write('FAIL: SyntheticWorkspacesOverviewUiTests.' + name + '\n' + error.stack + '\n');
  }
  try {
    const result = callback();
    if (result?.then) asyncChecks.push(result.then(pass, fail));
    else pass();
  } catch (error) { fail(error); }
}

function rectangle(left, top, width = 120, height = 80) { return { left, top, width, height }; }
function clone(value) { return JSON.parse(JSON.stringify(value)); }
function windowRecord(runtimeRecordId, left, top, fields = {}) { return { runtimeRecordId, title: runtimeRecordId, appName: 'Editor', canPlace: true, geometry: rectangle(left, top), ...fields }; }
function state(revision = 1) {
  return {
    modelRevision: revision, commandRevision: revision, overviewSessionId: 1, activeWorkspaceId: 'workspace-n', activeWindowRuntimeId: 'window-one', isOpen: true, switchingEnabled: true,
    input: { confirmKeys: ['Enter', 'E'], backKeys: ['Escape', 'Q'], ownedCodes: ['Enter', 'KeyE', 'Escape', 'KeyQ'] },
    monitors: [{ key: 'monitor-a', ...rectangle(0, 0, 1000, 800) }, { key: 'monitor-b', ...rectangle(-800, 50, 800, 600) }],
    workspaces: Object.entries(SLOT_DETAILS).map(([slot, details]) => ({
      id: 'workspace-' + slot, slot, badge: details.badge, label: details.badge, directionLabel: details.label,
      color: details.color, layoutName: 'Freeform', isActive: slot === 'n', windowCount: slot === 'n' ? 2 : 0,
      windows: slot === 'n' ? [windowRecord('window-one', 20, 30, { isActive: true }), windowRecord('window-two', 400, 200)] : []
    }))
  };
}
function activity(sequence = 0, busy = false, fields = {}) { return { sequence, busy, phase: busy ? 'verify' : 'idle', attempt: busy ? 1 : 0, switchingEnabled: true, ...fields }; }
function readyModel() { const model = new OverviewModel('test'); model.receiveActivity(activity()); model.receiveState(state()); return model; }
function requestFields(request) { return { command: request.command, workspaceId: request.payload.workspaceId, runtimeRecordId: request.payload.runtimeRecordId }; }

test('T01_NineCellsUseTheFixedSlotPositions', () => {
  assert.deepEqual(SLOT_GRID, ['nw', 'n', 'ne', 'w', 'center', 'e', 'sw', 's', 'se']);
  assert.equal(new Set(SLOT_GRID).size, 9);
  assert.equal(Object.keys(SLOT_DETAILS).length, 8);
});

test('T02_DefaultBadgesAndColorsMatchTheSpecification', () => {
  assert.deepEqual(SLOT_DETAILS.n, { badge: '⬆️', color: '#49A84A', label: 'Top' });
  assert.equal(SLOT_DETAILS.ne.color, '#8DA63E');
  assert.equal(SLOT_DETAILS.e.color, '#D48A33');
  assert.equal(SLOT_DETAILS.se.color, '#D25B42');
  assert.equal(SLOT_DETAILS.s.color, '#C84C61');
  assert.equal(SLOT_DETAILS.sw.color, '#8556B4');
  assert.equal(SLOT_DETAILS.w.color, '#3D70C4');
  assert.equal(SLOT_DETAILS.nw.color, '#3F97A2');
});

test('T03_DisplayKeepsCustomNamesWithoutABadge', () => {
  assert.deepEqual(workspaceHeading({ slot: 'n', badge: '⬆️', label: '⬆️' }), { name: '', directionLabel: 'Top' });
  assert.deepEqual(workspaceHeading({ slot: 'n', label: 'Work' }), { name: 'Work', directionLabel: 'Top' });
});

test('T04_GridNavigationIncludesCenterAndDoesNotWrap', () => {
  assert.equal(nextSlot('n', 'south'), 'center');
  assert.equal(nextSlot('center', 'west'), 'w');
  assert.equal(nextSlot('w', 'west'), 'w');
  assert.equal(nextSlot('nw', 'north'), 'nw');
  assert.equal(nextSlot('se', 'east'), 'se');
  assert.equal(nextSlot('n', 'invalid'), 'n');
});

test('T05_PreviewOnlyIncludesWindowsIntersectingTheSelectedMonitor', () => {
  const sample = state();
  sample.previewMonitor = sample.monitors[1];
  const workspace = sample.workspaces[0];
  workspace.windows.push(windowRecord('spanning', -80, 90), windowRecord('other-monitor', -450, 200), windowRecord('touches-monitor-edge', 0, 200));
  const projected = projectScreen(sample);
  assert.equal(projected.previewMonitor.key, 'monitor-b');
  assert.deepEqual(projected.workspaces[0].windows.map(record => record.runtimeRecordId), ['spanning', 'other-monitor']);
  assert.equal(projected.workspaces[0].windowCount, 2);
  assert.equal(workspace.windows.length, 5);
  assert.deepEqual(rectPercent(projected.workspaces[0].windows[0].geometry, projected.previewMonitor), { left: 90, top: 40 / 600 * 100, width: 15, height: 80 / 600 * 100 });
});

test('T06_RectangleProjectionUsesOneSharedCoordinateSpace', () => {
  assert.deepEqual(rectPercent(rectangle(-400, 100, 400, 200), rectangle(-800, 0, 2000, 1000)), { left: 20, top: 10, width: 20, height: 20 });
  assert.equal(rectPercent(rectangle(0, 0, 0, 1), rectangle(0, 0)), null);
});

test('T07_KeyboardSelectsOnlyWindowsOnTheCurrentMonitor', () => {
  const model = readyModel();
  const sample = { ...state(2), previewMonitor: state().monitors[1] };
  sample.workspaces[0].windows.push(windowRecord('on-left', -450, 150));
  assert.equal(model.receiveState(sample), true);
  assert.equal(model.activateWindow('window-one'), null);
  assert.equal(model.input('confirm'), null);
  assert.equal(model.selectedWindowId, 'on-left');
  assert.equal(model.input('confirm').payload.runtimeRecordId, 'on-left');
});

test('T08_WindowNavigationUsesNearestCenterInTheDirection', () => {
  const windows = [windowRecord('current', 200, 200), windowRecord('far-east', 600, 200), windowRecord('near-east', 350, 250), windowRecord('north', 210, 10), windowRecord('west', 0, 200)];
  assert.equal(nearestWindow(windows, 'current', 'east'), 'near-east');
  assert.equal(nearestWindow(windows, 'current', 'north'), 'north');
  assert.equal(nearestWindow(windows, 'current', 'west'), 'west');
  assert.equal(nearestWindow(windows, 'far-east', 'east'), 'far-east');
  assert.equal(nearestWindow([], '', 'north'), '');
});

test('T09_WindowDistanceTiesUseStableIdsNotFileOrder', () => {
  const windows = [windowRecord('current', 0, 0), windowRecord('window-z', 200, 50), windowRecord('window-a', 200, -50)];
  assert.equal(nearestWindow(windows, 'current', 'east'), 'window-a');
  assert.equal(nearestWindow([...windows].reverse(), 'current', 'east'), 'window-a');
});

test('T10_SelectionStartsAtTheActiveWorkspace', () => {
  const candidate = state();
  candidate.activeWorkspaceId = 'workspace-sw';
  const model = new OverviewModel('test');
  assert.equal(model.receiveState(candidate), true);
  assert.equal(model.selectedSlot, 'sw');
  assert.equal(model.level, 'space');
});

test('T11_ConfirmFirstEntersWindowsThenFocuses', () => {
  const model = readyModel();
  assert.equal(model.input('confirm'), null);
  assert.equal(model.level, 'window');
  assert.equal(model.selectedWindowId, 'window-one');
  const request = model.input('confirm');
  assert.deepEqual(requestFields(request), { command: 'FocusWorkspaceWindow', workspaceId: undefined, runtimeRecordId: 'window-one' });
  assert.deepEqual(Object.keys(request.payload), ['requestId', 'basedOnRevision', 'runtimeRecordId']);
});

test('T12_EmptyWorkspaceConfirmSwitchesDirectly', () => {
  const model = readyModel();
  model.selectSlot('e');
  assert.deepEqual(requestFields(model.input('confirm')), { command: 'SwitchWorkspace', workspaceId: 'workspace-e', runtimeRecordId: undefined });
});

test('T13_BackLeavesWindowLevelBeforeClosing', () => {
  const model = readyModel();
  model.input('confirm');
  assert.equal(model.input('back'), null);
  assert.equal(model.level, 'space');
  assert.equal(model.selectedWindowId, '');
  assert.equal(model.input('back').command, 'CloseWorkspaceOverview');
});

test('T14_PointerAndKeyboardUseTheSameFocusCommand', () => {
  const keyboard = readyModel();
  keyboard.input('confirm');
  keyboard.input('east');
  const pointer = readyModel();
  assert.deepEqual(requestFields(pointer.activateWindow('window-two')), requestFields(keyboard.input('confirm')));
  assert.deepEqual(requestFields(readyModel().activateSlot('e')), requestFields((() => { const model = readyModel(); model.selectSlot('e'); return model.input('confirm'); })()));
  assert.deepEqual(requestFields(readyModel().activateSlot('n')), { command: 'SwitchWorkspace', workspaceId: 'workspace-n', runtimeRecordId: undefined });
});

test('T15_ControlCenterIsFocusableButDoesNotSwitch', () => {
  const model = readyModel();
  model.input('south');
  assert.equal(model.selectedSlot, 'center');
  assert.equal(model.input('confirm'), null);
  assert.equal(model.switchSelected(), null);
  assert.equal(model.pending.size, 0);
});

test('T16_CrossWorkspaceMoveRequiresKnownDifferentTarget', () => {
  const model = readyModel();
  assert.equal(model.moveWindow('unknown', 'workspace-e'), null);
  assert.equal(model.moveWindow('window-one', 'missing'), null);
  assert.equal(model.moveWindow('window-one', 'workspace-n'), null);
  const request = model.moveWindow('window-one', 'workspace-e');
  assert.deepEqual(requestFields(request), { command: 'MoveWorkspaceWindow', workspaceId: 'workspace-e', runtimeRecordId: 'window-one' });
  assert.equal(request.payload.basedOnRevision, 1);
  assert.equal(model.pending.size, 1);
});

test('T17_CommandsHaveUniqueIdsAndNoRawWindowOrActionFields', () => {
  const model = readyModel();
  const first = model.createRequest('MoveWorkspaceWindow', { workspaceId: 'workspace-e', runtimeRecordId: 'window-one', hwnd: 1234, action: 'Run anything', executablePath: 'secret' });
  assert.equal(model.moveWindow('window-two', 'workspace-w'), null);
  model.applyReply({ requestId: first.payload.requestId, ok: true, modelRevision: 1 });
  const second = model.createRequest('MoveWorkspaceWindow', { workspaceId: 'workspace-w', runtimeRecordId: 'window-two' });
  assert.notEqual(first.payload.requestId, second.payload.requestId);
  assert.deepEqual(Object.keys(first.payload), ['requestId', 'basedOnRevision', 'workspaceId', 'runtimeRecordId']);
  assert.throws(() => model.createRequest('RunAction'));
});

test('T18_MoveKeepsTheWindowInItsSourceUntilTheHostConfirms', () => {
  const model = readyModel();
  const original = clone(model.state);
  model.moveWindow('window-one', 'workspace-e');
  assert.equal(model.workspaceForWindow('window-one').slot, 'n');
  assert.deepEqual(model.state, original);
});

test('T19_RejectedMoveDoesNotChangeAssignmentAndUnblocksTheNextAction', () => {
  const model = readyModel();
  const first = model.moveWindow('window-one', 'workspace-e');
  assert.equal(model.moveWindow('window-two', 'workspace-w'), null);
  model.applyReply({ ok: false, requestId: first.payload.requestId, modelRevision: 1, error: { message: 'Window changed' }, state: state() });
  assert.equal(model.workspaceForWindow('window-one').slot, 'n');
  assert.equal(model.workspaceForWindow('window-two').slot, 'n');
  assert.equal(model.canChangeWindows(), true);
  assert.equal(model.lastError, 'Window changed');
});

test('T20_OldReplyCannotUndoANewerAcceptedMove', () => {
  const model = readyModel();
  const first = model.moveWindow('window-one', 'workspace-e');
  const newest = state(3);
  newest.workspaces.find(workspace => workspace.slot === 'w').windows.push(newest.workspaces[0].windows.shift());
  model.receiveState(newest);
  assert.equal(model.workspaceForWindow('window-one').slot, 'w');
  model.applyReply({ ok: false, requestId: first.payload.requestId, modelRevision: 2, error: { message: 'Old failure' }, state: state(2) });
  assert.equal(model.revision, 3);
  assert.equal(model.workspaceForWindow('window-one').slot, 'w');
  assert.equal(model.lastError, '');
  assert.equal(model.pending.size, 0);
});

test('T21_OlderPushedStatesAreIgnored', () => {
  const model = readyModel();
  const newer = state(5);
  newer.activeWorkspaceId = 'workspace-e';
  assert.equal(model.receiveState(newer), true);
  assert.equal(model.receiveState(state(4)), false);
  assert.equal(model.state.activeWorkspaceId, 'workspace-e');
  assert.equal(model.revision, 5);
});

test('T22_UnknownRepliesDoNotReplaceHostState', () => {
  const model = readyModel();
  assert.equal(model.applyReply({ ok: true, requestId: 'not-ours', modelRevision: 100, state: state(100) }), false);
  assert.equal(model.revision, 1);
});

test('T23_ClosedWindowSelectionFallsBackSafely', () => {
  const model = readyModel();
  model.input('confirm');
  const newer = state(2);
  newer.workspaces[0].windows.shift();
  model.receiveState(newer);
  assert.equal(model.selectedWindowId, 'window-two');
  newer.modelRevision = 3;
  newer.workspaces[0].windows = [];
  model.receiveState(newer);
  assert.equal(model.level, 'space');
  assert.equal(model.selectedWindowId, '');
});

test('T24_ColorsAndIconsCannotInjectExternalContent', () => {
  assert.equal(safeColor('49A84A'), '#49A84A');
  assert.equal(safeColor('url(https://invalid/)'), '#526D8B');
  assert.equal(textColor('#FFFFFF'), '#101820');
  assert.equal(textColor('#000000'), '#ffffff');
  assert.equal(safeIcon('data:image/png;base64,YQ=='), 'data:image/png;base64,YQ==');
  assert.equal(safeIcon('https://invalid/icon.png'), '');
  assert.equal(safeIcon('data:image/svg+xml;base64,YQ=='), '');
  assert.equal(safeIcon('file:///private/icon.ico'), '');
});

test('T25_FrontendDoesNotDispatchKeyboardActionsTwice', () => {
  const source = fs.readFileSync(controllerPath, 'utf8');
  const listener = source.slice(source.indexOf("document.addEventListener('keydown'"), source.indexOf("document.getElementById('close-button').addEventListener"));
  assert.match(listener, /ownedCodes/);
  assert.match(listener, /preventDefault/);
  assert.doesNotMatch(listener, /model\.input|send\(|\.click\(/);
  assert.match(source, /input\(action\)/);
});

test('T26_FrontendUsesSafeTextAndFixedAssets', () => {
  const source = fs.readFileSync(controllerPath, 'utf8');
  const html = fs.readFileSync(path.join(uiPath, 'overview.html'), 'utf8');
  const css = fs.readFileSync(path.join(uiPath, 'overview-shell.css'), 'utf8');
  assert.doesNotMatch(source, /innerHTML|outerHTML|document\.write/);
  assert.match(source, /dataset\.slot/);
  assert.match(source, /dataset\.workspaceId/);
  assert.match(html, /connect-src 'none'/);
  assert.match(html, /script-src 'self'/);
  assert.match(html, /overview\.css/);
  assert.match(html, /overview\.js/);
  assert.match(css, /grid-template-columns: repeat\(3, minmax\(0, 1fr\)\)/);
  assert.match(css, /grid-template-rows: repeat\(3, minmax\(0, 1fr\)\)/);
});

test('T27_FullStateEnvelopeAndConfiguredKeyLabelsArePreserved', () => {
  const model = new OverviewModel('test');
  const candidate = state();
  candidate.input = { confirmKeys: ['Enter', 'R'], backKeys: ['Escape', 'F'], ownedCodes: ['Enter', 'KeyR', 'Escape', 'KeyF'] };
  assert.equal(model.receiveState({ state: candidate }), true);
  assert.deepEqual(model.state.input.confirmKeys, ['Enter', 'R']);
  assert.deepEqual(model.state.input.backKeys, ['Escape', 'F']);
});

test('T28_ReadRequestsDoNotSendMutationFields', () => {
  const model = readyModel();
  const request = model.createRequest('GetWorkspaceOverviewState');
  assert.deepEqual(request.payload, { requestId: 'test-1' });
  assert.equal(model.pending.has(request.payload.requestId), true);
});

test('T29_ReopeningStartsAtTheCurrentActiveWorkspace', () => {
  const model = readyModel();
  model.input('confirm');
  const closed = state(2);
  closed.isOpen = false;
  model.receiveState(closed);
  const reopened = state(3);
  reopened.activeWorkspaceId = 'workspace-w';
  model.receiveState(reopened);
  assert.equal(model.selectedSlot, 'w');
  assert.equal(model.level, 'space');
  assert.equal(model.selectedWindowId, '');
  assert.equal(model.pending.size, 0);
});

test('T30_NumericClosedStateBlocksInput', () => {
  const model = readyModel();
  const candidate = state(2);
  candidate.isOpen = 0;
  model.receiveState(candidate);
  assert.equal(model.input('confirm'), null);
  assert.equal(model.input('back'), null);
  assert.equal(model.pending.size, 0);
  candidate.isOpen = 1;
  candidate.modelRevision = 3;
  model.receiveState(candidate);
  model.input('confirm');
  assert.equal(model.level, 'window');
});

test('T31_NewSessionResetsSelectionWithoutACloseReply', () => {
  const model = readyModel();
  model.input('confirm');
  model.moveWindow('window-one', 'workspace-e');
  const reopened = state(2);
  reopened.overviewSessionId = 2;
  reopened.activeWorkspaceId = 'workspace-w';
  model.receiveState(reopened);
  assert.equal(model.selectedSlot, 'w');
  assert.equal(model.level, 'space');
  assert.equal(model.pending.size, 0);
});

test('T32_DisabledOrMissingAvailabilityCannotCreateWindowActions', () => {
  for (const available of [false, 0, undefined, 'true', 2]) {
    const model = new OverviewModel('blocked');
    const candidate = state();
    if (available === undefined) delete candidate.switchingEnabled;
    else candidate.switchingEnabled = available;
    model.receiveState(candidate);
    assert.equal(model.canChangeWindows(), false);
    assert.equal(model.moveWindow('window-one', 'workspace-e'), null);
    assert.equal(model.activateWindow('window-one'), null);
    assert.equal(model.switchSelected(), null);
    for (const command of ['SwitchWorkspace', 'FocusWorkspaceWindow', 'MoveWorkspaceWindow']) assert.equal(model.createRequest(command), null);
    assert.equal(model.pending.size, 0);
    assert.equal(model.workspaceForSlot('n').windows.length, 2);
    assert.equal(model.workspaceForSlot('e').windows.length, 0);
  }
});

test('T33_BlockedOverviewStillAllowsBrowsingBackAndClose', () => {
  const model = readyModel();
  model.receiveState({ ...state(2), switchingEnabled: 0, lastError: 'Window actions are stopped.' });
  assert.equal(model.input('confirm'), null);
  assert.equal(model.level, 'window');
  model.input('east');
  assert.equal(model.selectedWindowId, 'window-two');
  assert.equal(model.input('confirm'), null);
  assert.equal(model.pending.size, 0);
  assert.equal(model.input('back'), null);
  model.selectSlot('e');
  assert.equal(model.input('confirm'), null);
  assert.equal(model.input('back').command, 'CloseWorkspaceOverview');
  assert.equal(model.createRequest('GetWorkspaceOverviewState').command, 'GetWorkspaceOverviewState');
  assert.equal(model.state.lastError, 'Window actions are stopped.');
});

test('T34_NumericAvailabilityCanReenableVerifiedWindowRequests', () => {
  const model = readyModel();
  model.receiveState({ ...state(2), switchingEnabled: 0 });
  assert.equal(model.moveWindow('window-one', 'workspace-e'), null);
  model.receiveState({ ...state(3), switchingEnabled: 1 });
  assert.equal(model.canChangeWindows(), true);
  const request = model.moveWindow('window-one', 'workspace-e');
  assert.equal(request.command, 'MoveWorkspaceWindow');
  assert.equal(request.payload.basedOnRevision, 3);
  assert.equal(model.workspaceForWindow('window-one').slot, 'n');
});

test('T35_DOMDragChecksAvailabilityAtPressAndRelease', () => {
  const source = fs.readFileSync(controllerPath, 'utf8');
  const pointerDown = source.slice(source.indexOf("grid.addEventListener('pointerdown'"), source.indexOf("grid.addEventListener('pointermove'"));
  assert.ok(pointerDown.indexOf('if (!model.canChangeWindows())') < pointerDown.indexOf('drag = {'));
  assert.match(pointerDown, /if \(!model\.canChangeWindows\(\)\)[\s\S]*return;/);
  assert.match(source, /aria-disabled.*String\(!available\)/);
  assert.match(source, /!dragSourceIsCurrent\(completed\).* !model\.canChangeWindows\(\)/);
});

test('T36_ASecondCommandWaitsForTheFirstReply', () => {
  const model = readyModel();
  const request = model.moveWindow('window-one', 'workspace-e');
  assert.equal(model.windowActionReason(), 'Moving window…');
  assert.equal(model.activateSlot('e'), null);
  assert.equal(model.activateWindow('window-two'), null);
  assert.equal(model.createRequest('CloseWorkspaceOverview'), null);
  model.applyReply({ ok: true, requestId: request.payload.requestId, modelRevision: 1 });
  assert.equal(model.activateSlot('e').command, 'SwitchWorkspace');
});

test('T37_StoppedReasonTakesPriorityOverAnOldCommandError', () => {
  const model = readyModel();
  model.lastError = 'Old stale-revision reply.';
  model.receiveState({ ...state(2), switchingEnabled: 0, lastError: 'Switching stopped after verification failed.' });
  assert.equal(model.errorMessage(), 'Switching stopped after verification failed.');
  model.receiveState({ ...state(3), switchingEnabled: 1, lastError: 'State notice.' });
  model.lastError = 'Current command failed.';
  assert.equal(model.errorMessage(), 'Current command failed.');
  model.lastError = '';
  assert.equal(model.errorMessage(), 'State notice.');
});

test('T38_DisplayUpdatesKeepClickAndDropCommandPinsStable', () => {
  const model = new OverviewModel('separate-revisions');
  model.receiveActivity(activity());
  model.receiveState({ ...state(10), commandRevision: 4 });
  const dragRevision = model.commandRevision;
  const newer = { ...state(11), commandRevision: 4, lastError: 'Changes are not saved.' };
  newer.workspaces[0].windows[0].title = 'A new tab';
  newer.workspaces[0].windows[0].geometry.left = 300;
  model.receiveState(newer);
  assert.equal(model.revision, 11);
  assert.equal(model.commandRevision, dragRevision);
  for (const choose of [() => model.activateSlot('e'), () => model.activateWindow('window-one'), () => model.moveWindow('window-two', 'workspace-e')]) {
    const request = choose();
    assert.equal(request.payload.basedOnRevision, dragRevision);
    model.applyReply({ ok: true, requestId: request.payload.requestId, modelRevision: 11 });
  }
  model.receiveState({ ...state(12), commandRevision: 5 });
  assert.equal(model.switchSelected().payload.basedOnRevision, 5);
});

test('T39_HostSnapshotsRequireAnExplicitValidCommandRevision', () => {
  const model = readyModel();
  for (const commandRevision of [undefined, -1, 1.5, '2', null]) {
    const candidate = { ...state(9), commandRevision };
    if (commandRevision === undefined) delete candidate.commandRevision;
    assert.equal(model.receiveState(candidate), false);
  }
  assert.equal(model.revision, 1);
  assert.equal(model.commandRevision, 1);
  assert.equal(model.receiveState({ ...state(10), commandRevision: 0 }), true);
  assert.equal(model.switchSelected().payload.basedOnRevision, 0);
});

test('T40_NewViewSelectionsClearOnlyOldLocalCommandErrors', () => {
  const model = readyModel();
  model.state.lastError = 'Changes are not saved.';
  model.lastError = 'The workspace state changed. Select the item again';
  model.selectSlot('n');
  assert.equal(model.input('confirm'), null);
  assert.equal(model.level, 'window');
  assert.equal(model.lastError, '');
  assert.equal(model.errorMessage(), 'Changes are not saved.');
  model.lastError = 'Old failure';
  model.input('east');
  assert.equal(model.lastError, '');
  model.lastError = 'Old failure';
  model.input('back');
  assert.equal(model.lastError, '');
  model.lastError = 'Old failure';
  model.selectSlot('center');
  assert.equal(model.lastError, '');
  assert.equal(model.pending.size, 0);
});

test('T41_JournalKeepsAtMost300CombinedRows', () => {
  const journal = new OverviewJournal(() => 10000);
  for (let idx = 1; idx <= 305; idx += 1) journal.append('ACTION', { action: 'confirm', number: idx });
  assert.equal(journal.entries.length, 300);
  assert.equal(journal.entries[0].details.number, '6');
  journal.receiveDiagnostics({ sequence: 2, nowMs: 2000, entries: [1, 2].map(sequence => ({ sequence, timeMs: 2000, stage: 'host-result', details: { requestId: 'host-' + sequence } })) });
  assert.equal(journal.entries.length, 300);
  assert.equal(journal.entries.filter(entry => entry.origin === 'HOST').length, 2);
});

test('T42_HostRowsMergeOnceWithTheirMappedTime', () => {
  const journal = new OverviewJournal(() => 10000);
  const first = { sequence: 1, timeMs: 900, stage: 'command-rejected', elapsedMs: 14.6, details: { requestId: 'request-one', errorCode: 'stale-revision' } };
  const snapshot = { sequence: 1, nowMs: 1000, entries: [first, first], dropped: 0 };
  assert.equal(journal.receiveDiagnostics(snapshot), true);
  assert.equal(journal.entries.length, 1);
  assert.equal(journal.entries[0].timeMs, 9900);
  assert.equal(journal.entries[0].elapsedMs, 15);
  assert.equal(journal.receiveDiagnostics(snapshot), false);
  assert.equal(journal.receiveDiagnostics({ sequence: 0, entries: [] }), false);
  assert.equal(journal.entries.length, 1);
  assert.equal(journal.receiveDiagnostics({ sequence: 2, nowMs: 1000, entries: [], dropped: 5 }), true);
  assert.equal(journal.dropped, 5);
});

test('T43_ClearViewDoesNotRestoreOlderHostRows', () => {
  const journal = new OverviewJournal(() => 10000);
  const entry = sequence => ({ sequence, timeMs: 1000, stage: 'event-' + sequence, details: {} });
  journal.receiveDiagnostics({ sequence: 2, nowMs: 1000, entries: [entry(1), entry(2)] });
  journal.append('ACTION', { action: 'confirm' });
  journal.clearView();
  assert.equal(journal.entries.length, 0);
  assert.equal(journal.hostSequence, 2);
  journal.receiveDiagnostics({ sequence: 2, nowMs: 1000, entries: [entry(1), entry(2)] });
  assert.equal(journal.entries.length, 0);
  journal.receiveDiagnostics({ sequence: 3, nowMs: 1000, entries: [entry(1), entry(2), entry(3)] });
  assert.equal(journal.entries.length, 1);
  assert.equal(journal.entries[0].stage, 'event-3');
});

test('T44_JournalUsesBoundedScalarTextOnly', () => {
  const journal = new OverviewJournal(() => 10000);
  const entry = journal.append('REJECT\nnext', { reason: '<img>\nA'.repeat(100), nested: { secret: true }, list: ['key'], valid: true });
  assert.equal(entry.stage, 'REJECT next');
  assert.equal(entry.details.reason.length, 300);
  assert.equal(entry.details.valid, 'true');
  assert.equal(Object.hasOwn(entry.details, 'nested'), false);
  assert.equal(Object.hasOwn(entry.details, 'list'), false);
  assert.equal(journal.text().split('\n').length, 1);
  assert.match(journal.text(), /UI REJECT next/);
});

test('T45_MoveIsConfirmedOnlyByReturnedHostAssignment', () => {
  const model = readyModel();
  const journal = new OverviewJournal(() => 10000);
  const request = model.moveWindow('window-one', 'workspace-e');
  assert.equal(model.workspaceForSlot('e').windows.length, 0);
  journal.recordReply(request, { ok: true, modelRevision: 1, state: state() }, 'workspace-n', 82);
  assert.equal(journal.entries[0].stage, 'REPLY');
  assert.equal(journal.entries[0].details.actualWorkspaceId, 'workspace-n');
  const confirmed = state(2);
  confirmed.workspaces.find(workspace => workspace.slot === 'e').windows.push(confirmed.workspaces[0].windows.shift());
  journal.recordReply(request, { ok: true, modelRevision: 2, state: confirmed }, 'workspace-n', 93);
  assert.equal(journal.entries[1].stage, 'CONFIRMED');
  assert.equal(journal.entries[1].details.sourceWorkspaceId, 'workspace-n');
  assert.equal(journal.entries[1].details.sourceSlot, 'N');
  assert.equal(journal.entries[1].details.destinationSlot, 'E');
  assert.equal(journal.entries[1].details.actualWorkspaceId, 'workspace-e');
  assert.equal(journal.entries[1].details.actualSlot, 'E');
  assert.equal(journal.entries[1].elapsedMs, 93);
  journal.recordReply(request, { ok: false, modelRevision: 3, error: { code: 'stale-revision', message: 'Select the item again' } }, 'workspace-n', 101);
  assert.equal(journal.entries[2].stage, 'REJECT');
  assert.equal(journal.entries[2].details.requestId, request.payload.requestId);
  assert.equal(journal.entries[2].details.errorCode, 'stale-revision');
});

test('T46_JournalSurvivesViewSessionsWithoutChangingModelRevisions', () => {
  const model = readyModel();
  const journal = new OverviewJournal(() => 10000);
  const original = clone(model.state);
  journal.append('ACTION', { action: 'confirm' });
  journal.receiveDiagnostics({ sequence: 1, nowMs: 1000, entries: [{ sequence: 1, timeMs: 1000, stage: 'background-failure', details: { reason: 'Stack verification failed' } }] });
  assert.deepEqual(model.state, original);
  assert.equal(model.revision, 1);
  assert.equal(model.commandRevision, 1);
  model.receiveState({ ...state(2), isOpen: false });
  model.receiveState({ ...state(3), overviewSessionId: 2 });
  assert.equal(journal.entries.length, 2);
});

function journalDom({ animate = false, reducedMotion = false } = {}) {
  const elements = new Map();
  const frames = [];
  const timers = new Map();
  const replies = new Map();
  const animations = [];
  let nextTimer = 1;
  let gridRenders = 0;
  let journalRenders = 0;
  let focusCalls = 0;
  let copiedText = '';
  function makeElement(id = '', tag = 'div') {
    const node = {
      id, tag, listeners: {}, children: [], attributes: {}, className: '', scrollTop: 0, scrollHeight: 0, clientHeight: 50, clientWidth: 100, dataset: {}, style: { setProperty(field, value) { this[field] = value; } }, disabled: false,
      addEventListener(name, callback) { this.listeners[name] = callback; },
      matches(selector) {
        if (selector.includes(',')) return selector.split(',').some(item => this.matches(item.trim()));
        if (selector === '.overview-shell button') return this.id.endsWith('-button') || ['journal-copy', 'journal-clear'].includes(this.id);
        if (selector.startsWith('#')) return this.id === selector.slice(1);
        if (selector === this.tag) return true;
        if (selector.startsWith('.')) return this.className.split(' ').includes(selector.slice(1));
        if (selector === '[data-slot]') return this.dataset.slot !== undefined;
        if (selector === '[data-workspace-id]') return this.dataset.workspaceId !== undefined;
        const slot = selector.match(/^\[data-slot="([^"]+)"\]$/);
        return !!slot && this.dataset.slot === slot[1];
      },
      closest(selector) { return this.matches(selector) ? this : this.parentElement?.closest(selector) || null; },
      click() { if (!this.disabled) return this.listeners.click?.(); },
      focus() { focusCalls += 1; document.activeElement = this; },
      querySelector(selector) { return this.querySelectorAll(selector)[0] || null; },
      querySelectorAll(selector) {
        const result = [];
        for (const child of this.children) {
          if (child.matches(selector)) result.push(child);
          result.push(...child.querySelectorAll(selector));
        }
        return result;
      },
      append(...children) {
        for (const child of children) {
          if (child.tag === 'fragment') this.append(...child.children);
          else { child.remove(); child.parentElement = this; this.children.push(child); }
        }
      },
      replaceChildren(...children) {
        if (this.id === 'workspace-grid') gridRenders += 1;
        for (const child of [...this.children]) child.remove();
        this.append(...children);
      },
      setAttribute(field, value) { this.attributes[field] = String(value); },
      removeAttribute(field) { delete this.attributes[field]; if (field === 'data-runtime-record-id') delete this.dataset.runtimeRecordId; },
      getBoundingClientRect() {
        if (this.matches('.workspace-preview')) return this.parentElement.layoutRect || rectangle(10, 20, 1000, 800);
        if (this.matches('.window-rect') && this.parentElement?.matches('.workspace-preview')) {
          const preview = this.parentElement.getBoundingClientRect();
          return rectangle(preview.left + parseFloat(this.style.left) / 100 * preview.width, preview.top + parseFloat(this.style.top) / 100 * preview.height, parseFloat(this.style.width) / 100 * preview.width, parseFloat(this.style.height) / 100 * preview.height);
        }
        return rectangle(10, 20);
      },
      cloneNode(deep) {
        const copy = makeElement(this.id, this.tag);
        copy.className = this.className;
        copy.src = this.src;
        Object.assign(copy.style, this.style);
        Object.assign(copy.attributes, this.attributes);
        Object.assign(copy.dataset, this.dataset);
        copy.textContent = this.textContent;
        if (deep) copy.append(...this.children.map(child => child.cloneNode(true)));
        return copy;
      },
      setPointerCapture() {}, releasePointerCapture() {},
      remove() {
        if (!this.parentElement) return;
        this.parentElement.children = this.parentElement.children.filter(child => child !== this);
        this.parentElement = null;
      },
      set textContent(value) { if (this.id === 'journal-lines') journalRenders += 1; this.content = String(value); this.scrollHeight = this.content.split('\n').length * 18; },
      get textContent() { return this.content || ''; }
    };
    node.classList = {
      toggle(name, enabled) { const classes = new Set(node.className.split(' ').filter(Boolean)); if (enabled) classes.add(name); else classes.delete(name); node.className = [...classes].join(' '); },
      add(name) { this.toggle(name, true); }, remove(name) { this.toggle(name, false); }
    };
    if (animate) node.animate = (keyFrames, options) => {
      let finish;
      const finished = new Promise(resolve => { finish = resolve; });
      const animation = { keyFrames, options, finished, finish, cancel() {} };
      animations.push(animation);
      return animation;
    };
    return node;
  }
  const document = {
    activeElement: null,
    getElementById(id) { if (!elements.has(id)) elements.set(id, makeElement(id)); return elements.get(id); },
    createElement(tag) { return makeElement('', tag); }, createDocumentFragment() { return makeElement('', 'fragment'); },
    addEventListener() {}, body: makeElement('body')
  };
  const commands = [];
  const holdReply = command => input => {
    const payload = JSON.parse(input);
    commands.push({ command, payload });
    return new Promise(resolve => replies.set(payload.requestId, resolve));
  };
  const window = {
    document, navigator: { clipboard: { async writeText(text) { copiedText = text; } } },
    performance: { now: () => 10 },
    chrome: { webview: { hostObjects: Object.fromEntries(['GetWorkspaceOverviewState', 'MoveWorkspaceWindow', 'FocusWorkspaceWindow', 'SwitchWorkspace', 'CloseWorkspaceOverview', 'SetWorkspaceThumbnailMode'].map(command => [command, holdReply(command)])) } },
    matchMedia: () => ({ matches: reducedMotion }),
    addEventListener() {}, requestAnimationFrame(callback) { frames.push(callback); },
    setTimeout(callback) { const timerId = nextTimer++; timers.set(timerId, callback); return timerId; },
    clearTimeout(timerId) { timers.delete(timerId); }
  };
  const grid = document.getElementById('workspace-grid');
  for (const slot of SLOT_GRID) {
    const cell = makeElement('', 'article');
    cell.className = 'workspace-cell';
    cell.dataset.slot = slot;
    if (slot === 'center') cell.append(document.getElementById('journal-panel'), document.getElementById('close-button'));
    grid.append(cell);
  }
  startOverview(window);
  const fixture = {
    window, document, elements, commands, animations, counts: () => ({ gridRenders, focusCalls }), copied: () => copiedText,
    journalRenders: () => journalRenders, pendingFrames: () => frames.length, pendingTimers: () => timers.size,
    flushFrames() { for (const callback of frames.splice(0)) callback(); },
    flushTimers() { const callbacks = [...timers.values()]; timers.clear(); for (const callback of callbacks) callback(); },
    respond(request, reply) { replies.get(request.payload.requestId)({ requestId: request.payload.requestId, ...reply }); },
    ready() { window.WorkspaceOverview.receiveActivity(activity()); window.WorkspaceOverview.receiveState(state()); this.flushFrames(); this.flushTimers(); }
  };
  return fixture;
}

test('T47_DiagnosticsUpdateOnlyJournalAndKeepManualScrollAndFocus', () => {
  const fixture = journalDom();
  const lines = fixture.elements.get('journal-lines');
  lines.scrollTop = 42;
  lines.scrollHeight = 900;
  fixture.document.activeElement = lines;
  const before = fixture.counts();
  const snapshot = { sequence: 1, nowMs: 1000, entries: [{ sequence: 1, timeMs: 900, stage: 'background-failure', details: { reason: 'Apply failed' } }] };
  assert.equal(fixture.window.WorkspaceOverview.receiveDiagnostics(snapshot), true);
  fixture.flushTimers();
  assert.match(lines.textContent, /background-failure/);
  assert.equal(lines.scrollTop, 42);
  assert.equal(fixture.document.activeElement, lines);
  assert.deepEqual(fixture.counts(), before);
  assert.equal(fixture.window.WorkspaceOverview.receiveDiagnostics(snapshot), true);
  assert.equal(fixture.window.WorkspaceOverview.receiveDiagnostics({ sequence: 0, entries: [] }), true);
  assert.equal(fixture.window.WorkspaceOverview.receiveDiagnostics({ sequence: 2 }), false);
  assert.deepEqual(fixture.counts(), before);
});

test('T48_ConfirmOnClearViewDoesNotSendAWorkspaceCommand', () => {
  const fixture = journalDom();
  fixture.window.WorkspaceOverview.receiveDiagnostics({ sequence: 1, entries: [{ sequence: 1, stage: 'background-failure', details: {} }] });
  fixture.document.activeElement = fixture.elements.get('journal-clear');
  fixture.window.WorkspaceOverview.input('confirm', 'Enter');
  assert.equal(fixture.elements.get('journal-lines').textContent, '');
  assert.equal(fixture.elements.get('journal-status').textContent, 'View cleared');
  fixture.window.WorkspaceOverview.receiveDiagnostics({ sequence: 1, entries: [{ sequence: 1, stage: 'background-failure', details: {} }] });
  assert.equal(fixture.elements.get('journal-lines').textContent, '');
  assert.equal(fixture.counts().gridRenders, 0);
});

test('T49_ActionLoggingDoesNotObservePassiveKeysOrFloodPointerMoves', () => {
  const source = fs.readFileSync(controllerPath, 'utf8');
  const keyListener = source.slice(source.indexOf("document.addEventListener('keydown'"), source.indexOf("document.getElementById('close-button').addEventListener"));
  assert.doesNotMatch(keyListener, /trace\(|journal\./);
  assert.match(source, /if \(!drag\.moved\) trace\('DRAG START'/);
  assert.match(source, /finishDrag\('Pointer was cancelled'\)/);
  assert.match(source, /finishDrag\('Overview lost focus'\)/);
  const fixture = journalDom();
  const before = fixture.elements.get('journal-lines').textContent;
  fixture.window.WorkspaceOverview.input('random-text-key', 'KeyX');
  assert.equal(fixture.elements.get('journal-lines').textContent, before);
  fixture.window.WorkspaceOverview.input('north', 'KeyW');
  fixture.flushTimers();
  assert.match(fixture.elements.get('journal-lines').textContent, /ACTION.*action=north.*keyId=KeyW/);
  assert.match(fixture.elements.get('journal-lines').textContent, /LOCAL.*no command sent/);
});

test('T50_InvalidHostClockUsesTheReceiveTime', () => {
  const journal = new OverviewJournal(() => 10000);
  journal.receiveDiagnostics({ sequence: 1, nowMs: 'bad-clock', entries: [{ sequence: 1, timeMs: 123, stage: 'failure', details: {} }] });
  assert.equal(journal.entries[0].timeMs, 10000);
  journal.receiveDiagnostics({ sequence: 2, nowMs: 1000, entries: [{ sequence: 2, timeMs: 1001, stage: 'failure', details: {} }] });
  assert.equal(journal.entries[1].timeMs, 10000);
  assert.equal(journal.entries[0].elapsedMs, -1);
  assert.match(journal.text(), /\? ms/);
  assert.doesNotMatch(journal.text(), /\| 0 ms/);
});

test('T51_OlderRepliesKeepTheirRealResultButDoNotClaimCurrentUiState', () => {
  const model = readyModel();
  const request = model.moveWindow('window-one', 'workspace-e');
  const journal = new OverviewJournal(() => 10000);
  const original = clone(model.state);
  journal.recordReply(request, { ok: true, modelRevision: 1, state: state() }, 'workspace-n', 50, true);
  journal.recordReply(request, { ok: false, modelRevision: 1, error: { code: 'stale-revision', message: 'Old rejection' } }, 'workspace-n', 51, true);
  assert.equal(journal.entries[0].stage, 'OLDER REPLY');
  assert.equal(journal.entries[0].details.result, 'accepted; state not confirmed');
  assert.equal(journal.entries[0].details.stateResult, 'older state ignored by UI');
  assert.equal(journal.entries[1].stage, 'OLDER REPLY');
  assert.equal(journal.entries[1].details.result, 'rejected by host');
  assert.equal(journal.entries[1].details.errorCode, 'stale-revision');
  assert.deepEqual(model.state, original);
});

test('T52_UnknownHostDurationIsNotShownAsZero', () => {
  const journal = new OverviewJournal(() => 10000);
  journal.receiveDiagnostics({ sequence: 1, nowMs: -1, entries: [{ sequence: 1, timeMs: -1, elapsedMs: -1, stage: 'failure', details: {} }] });
  assert.equal(journal.entries[0].elapsedMs, -1);
  assert.match(journal.text(), /failure \| \? ms/);
  journal.append('LOCAL', { action: 'confirm' });
  assert.equal(journal.entries[1].elapsedMs, 0);
  assert.match(journal.text(), /LOCAL.*\| 0 ms/);
});

test('T55_UnknownActivityIsFailClosedWithoutChangingWorkspaceState', () => {
  const model = new OverviewModel('unknown-activity');
  model.receiveState(state());
  const before = clone(model.state);
  assert.equal(model.canChangeWindows(), false);
  assert.equal(model.switchSelected(), null);
  assert.equal(model.moveWindow('window-one', 'workspace-e'), null);
  assert.equal(model.activateWindow('window-one'), null);
  assert.match(model.windowActionReason(), /Waiting for engine status/);
  for (const invalid of [{}, activity(-1), activity(1, 'true'), activity(1, false, { switchingEnabled: undefined }), activity(1, false, { attempt: -1 })]) assert.equal(model.receiveActivity(invalid), false);
  assert.deepEqual(model.state, before);
  assert.equal(model.commandRevision, 1);
  assert.equal(model.revision, 1);
  const shell = fs.readFileSync(path.join(uiPath, 'OverviewShell.svelte'), 'utf8');
  assert.doesNotMatch(shell, /id="(?:confirm|switch|back)-button"/);
  assert.match(shell, /id="close-button"/);
});

test('T56_BusyBlocksAllWindowActionsButKeepsViewBackAndClose', () => {
  const model = readyModel();
  const before = clone(model.state);
  model.receiveActivity(activity(1, true));
  assert.equal(model.canChangeWindows(), false);
  assert.equal(model.moveWindow('window-one', 'workspace-e'), null);
  assert.equal(model.activateWindow('window-one'), null);
  assert.equal(model.switchSelected(), null);
  for (const command of ['SwitchWorkspace', 'FocusWorkspaceWindow', 'MoveWorkspaceWindow']) assert.equal(model.createRequest(command), null);
  assert.equal(model.input('back'), null);
  assert.equal(model.level, 'space');
  assert.equal(model.input('confirm'), null);
  assert.equal(model.level, 'window');
  model.input('east');
  assert.equal(model.selectedWindowId, 'window-two');
  assert.equal(model.input('back'), null);
  assert.equal(model.input('back').command, 'CloseWorkspaceOverview');
  assert.deepEqual(model.state, before);
  assert.equal(model.commandRevision, 1);
  assert.equal(model.revision, 1);
});

test('T57_IdleNeedsBothCapabilitiesAndCannotUseAnOlderActivity', () => {
  const model = readyModel();
  model.receiveActivity(activity(2, true));
  assert.equal(model.receiveActivity(activity(1, false)), true);
  assert.equal(model.canChangeWindows(), false);
  model.receiveActivity(activity(3, false, { switchingEnabled: 0 }));
  assert.equal(model.canChangeWindows(), false);
  model.receiveActivity(activity(4, false));
  assert.equal(model.canChangeWindows(), true);
  model.receiveState({ ...state(2), switchingEnabled: 0, lastError: 'Stopped after a real failure.' });
  model.receiveActivity(activity(5, false));
  assert.equal(model.canChangeWindows(), false);
  assert.equal(model.errorMessage(), 'Stopped after a real failure.');
  model.receiveState(state(3));
  model.receiveActivity(activity(6, 0, { switchingEnabled: 1 }));
  assert.equal(model.canChangeWindows(), true);
});

test('T58_BusyUpdatesStatusButOnlyBlocksTheDropIfItIsStillBusy', () => {
  const fixture = journalDom();
  fixture.ready();
  fixture.window.WorkspaceOverview.input('confirm', 'Enter');
  fixture.flushFrames();
  fixture.flushTimers();
  const before = fixture.counts();
  const priorText = fixture.elements.get('journal-lines').textContent;
  assert.equal(fixture.window.WorkspaceOverview.receiveActivity(activity(1, true)), true);
  assert.equal(fixture.elements.get('workspace-grid').attributes['aria-busy'], 'true');
  assert.match(fixture.elements.get('activity-status').textContent, /Updating workspaces/);
  assert.deepEqual(fixture.counts(), before);
  assert.equal(fixture.elements.get('journal-lines').textContent, priorText);
  fixture.window.WorkspaceOverview.receiveActivity(activity(2));
  const grid = fixture.elements.get('workspace-grid');
  const rectangle = grid.querySelector('.window-rect');
  const pointer = { target: rectangle, button: 0, isPrimary: true, pointerId: 7, clientX: 0, clientY: 0, preventDefault() {} };
  grid.listeners.pointerdown(pointer);
  fixture.document.elementFromPoint = () => grid.querySelector('[data-slot="e"]');
  grid.listeners.pointermove({ ...pointer, clientX: 20, clientY: 20 });
  fixture.window.WorkspaceOverview.receiveActivity(activity(3, true));
  grid.listeners.pointerup({ ...pointer, clientX: 20, clientY: 20 });
  fixture.flushFrames();
  fixture.flushTimers();
  assert.match(fixture.elements.get('journal-lines').textContent, /DRAG CANCEL.*Updating workspaces/);
  assert.match(fixture.elements.get('message').textContent, /Try again/);
  assert.equal(fixture.commands.filter(request => request.command === 'MoveWorkspaceWindow').length, 0);
  assert.equal(fixture.counts().gridRenders, before.gridRenders);
});

test('T59_RepeatedDisplayPushesAndSelectionInputsShareOneFrameWithoutGridReplacement', () => {
  const fixture = journalDom();
  fixture.ready();
  const grid = fixture.elements.get('workspace-grid');
  const originalCell = grid.children[0];
  const before = fixture.window.WorkspaceOverview.getRenderStats();
  for (let idx = 2; idx <= 101; idx += 1) {
    fixture.window.WorkspaceOverview.receiveState({ ...state(idx), commandRevision: 1 });
    fixture.window.WorkspaceOverview.input('east', 'KeyD');
  }
  assert.equal(fixture.pendingFrames(), 1);
  fixture.flushFrames();
  const after = fixture.window.WorkspaceOverview.getRenderStats();
  assert.equal(after.frames, before.frames + 1);
  assert.equal(after.gridBuilds, before.gridBuilds);
  assert.equal(grid.children[0], originalCell);
  assert.equal(grid.querySelector('[data-slot="ne"]').attributes['aria-selected'], 'true');
  const latest = state(102);
  latest.workspaces[0].windows[0].title = 'Changed preview';
  fixture.window.WorkspaceOverview.receiveState(latest);
  fixture.flushFrames();
  assert.equal(fixture.window.WorkspaceOverview.getRenderStats().gridBuilds, before.gridBuilds + 1);
});

test('T60_JournalBurstUsesOneTimerAndDoesNotDelayCommands', () => {
  const fixture = journalDom();
  fixture.ready();
  const journalRenders = fixture.journalRenders();
  for (let idx = 1; idx <= 50; idx += 1) fixture.window.WorkspaceOverview.receiveDiagnostics({ sequence: idx, nowMs: 1000, entries: [{ sequence: idx, timeMs: 1000, stage: 'phase', details: {} }] });
  assert.equal(fixture.pendingTimers(), 1);
  assert.equal(fixture.journalRenders(), journalRenders);
  const grid = fixture.elements.get('workspace-grid');
  grid.listeners.click({ target: grid.querySelector('[data-slot="n"]') });
  assert.equal(fixture.commands.filter(request => request.command === 'SwitchWorkspace').length, 1);
  assert.equal(fixture.journalRenders(), journalRenders);
  fixture.flushTimers();
  assert.equal(fixture.journalRenders(), journalRenders + 1);
  assert.equal(fixture.window.WorkspaceOverview.receiveDiagnostics({ sequence: 50, entries: [] }), true);
  assert.equal(fixture.pendingTimers(), 0);
});

test('T61_RenderTimingIsDetachedAndDoesNotCreateAnotherGridFrame', () => {
  const fixture = journalDom();
  let timeMs = 0;
  fixture.window.performance.now = () => { timeMs += 20; return timeMs; };
  fixture.ready();
  const stats = fixture.window.WorkspaceOverview.getRenderStats();
  assert.equal(stats.lastRenderMs, 20);
  assert.equal(stats.gridBuilds, 1);
  stats.gridBuilds = 999;
  assert.equal(fixture.window.WorkspaceOverview.getRenderStats().gridBuilds, 1);
  assert.equal(fixture.pendingFrames(), 0);
  assert.match(fixture.elements.get('journal-lines').textContent, /UI RENDER.*20 ms/);
  process.stdout.write('PROFILE: Overview UI fake DOM: one initial grid build; 20 ms injected frame; no render loop\n');
});

test('T62_UnrelatedUpdatesAndTransientBusyKeepDragAndUseTheLatestRevision', () => {
  const fixture = journalDom();
  fixture.ready();
  const grid = fixture.elements.get('workspace-grid');
  const rectangle = grid.querySelector('.window-rect');
  const originalCell = grid.children[0];
  const pointer = { target: rectangle, button: 0, isPrimary: true, pointerId: 9, clientX: 0, clientY: 0, preventDefault() {} };
  grid.listeners.pointerdown(pointer);
  fixture.document.elementFromPoint = () => grid.querySelector('[data-slot="e"]');
  grid.listeners.pointermove({ ...pointer, clientX: 20, clientY: 20 });
  fixture.window.WorkspaceOverview.receiveActivity(activity(1, true));
  const updated = { ...state(4), commandRevision: 2 };
  updated.workspaces[0].windows[0].title = 'A new title while dragging';
  fixture.window.WorkspaceOverview.receiveState(updated);
  fixture.flushFrames();
  assert.equal(grid.children[0], originalCell);
  fixture.window.WorkspaceOverview.receiveActivity(activity(2));
  grid.listeners.pointerup({ ...pointer, clientX: 20, clientY: 20 });
  const moves = fixture.commands.filter(request => request.command === 'MoveWorkspaceWindow');
  assert.equal(moves.length, 1);
  assert.equal(moves[0].payload.basedOnRevision, 2);
  assert.equal(moves[0].payload.workspaceId, 'workspace-e');
  assert.equal(fixture.pendingFrames(), 1);
  fixture.flushFrames();
  assert.equal(fixture.window.WorkspaceOverview.getRenderStats().gridBuilds, 2);
});

test('T63_DropUsesTheReleasePointAndRejectsAChangedSource', () => {
  for (const changedSource of [false, true]) {
    const fixture = journalDom();
    fixture.ready();
    const grid = fixture.elements.get('workspace-grid');
    const pointer = { target: grid.querySelector('.window-rect'), button: 0, isPrimary: true, pointerId: 10, clientX: 0, clientY: 0, preventDefault() {} };
    grid.listeners.pointerdown(pointer);
    fixture.document.elementFromPoint = () => grid.querySelector('[data-slot="e"]');
    grid.listeners.pointermove({ ...pointer, clientX: 20 });
    if (changedSource) {
      const updated = state(2);
      updated.workspaces.find(workspace => workspace.slot === 'w').windows.push(updated.workspaces[0].windows.shift());
      fixture.window.WorkspaceOverview.receiveState(updated);
    }
    fixture.document.elementFromPoint = () => grid.querySelector('[data-slot="se"]');
    grid.listeners.pointerup({ ...pointer, clientX: 40 });
    const moves = fixture.commands.filter(request => request.command === 'MoveWorkspaceWindow');
    assert.equal(moves.length, changedSource ? 0 : 1);
    if (!changedSource) assert.equal(moves[0].payload.workspaceId, 'workspace-se');
  }
});

test('T64_PointerClickSendsOneDirectCommandForTheClickedTarget', () => {
  const workspaceView = journalDom();
  workspaceView.ready();
  const workspaceGrid = workspaceView.elements.get('workspace-grid');
  const workspace = workspaceGrid.querySelector('[data-slot="n"]');
  workspaceGrid.listeners.click({ target: workspace });
  workspaceGrid.listeners.click({ target: workspace });
  assert.deepEqual(workspaceView.commands.slice(1).map(requestFields), [{ command: 'SwitchWorkspace', workspaceId: 'workspace-n', runtimeRecordId: undefined }]);

  const windowView = journalDom();
  windowView.ready();
  const windowGrid = windowView.elements.get('workspace-grid');
  const rectangle = windowGrid.querySelector('.window-rect');
  const pointer = { target: rectangle, button: 0, isPrimary: true, pointerId: 11, clientX: 20, clientY: 20, preventDefault() {} };
  windowGrid.listeners.pointerdown(pointer);
  windowGrid.listeners.pointerup(pointer);
  windowGrid.listeners.click({ target: rectangle });
  assert.deepEqual(windowView.commands.slice(1).map(requestFields), [{ command: 'FocusWorkspaceWindow', workspaceId: undefined, runtimeRecordId: 'window-one' }]);
});

test('T65_DragKeepsFullCardAtThePointerAndClearsItOnCancel', () => {
  const fixture = journalDom();
  fixture.ready();
  const grid = fixture.elements.get('workspace-grid');
  const card = grid.querySelector('.window-rect');
  const pointer = { target: card, button: 0, isPrimary: true, pointerId: 12, clientX: 38, clientY: 58, preventDefault() {} };
  fixture.document.elementFromPoint = () => grid.querySelector('[data-slot="e"]');
  grid.listeners.pointerdown(pointer);
  grid.listeners.pointermove({ ...pointer, clientX: 60, clientY: 80 });
  const ghost = fixture.document.body.querySelector('.drag-ghost');
  assert.equal(ghost.querySelector('.window-title').textContent, card.querySelector('.window-title').textContent);
  assert.ok(ghost.querySelector('.window-icon-fallback'));
  assert.equal(ghost.style.width, '120px');
  assert.equal(ghost.style.height, '80px');
  assert.equal(ghost.style.transform, 'translate(52px, 72px)');
  assert.equal(ghost.getAttribute?.('data-runtime-record-id') ?? ghost.dataset.runtimeRecordId, undefined);
  grid.listeners.pointercancel(pointer);
  assert.equal(fixture.document.body.querySelector('.drag-ghost'), null);
  assert.equal(fixture.commands.filter(request => request.command === 'MoveWorkspaceWindow').length, 0);
});

function thumbnailState(revision = 1, mode = 'resize') {
  const snapshot = state(revision);
  snapshot.thumbnailCaptureAvailable = true;
  for (const window of snapshot.workspaces[0].windows) Object.assign(window, { thumbnailAppId: 'app-editor', thumbnailMode: mode });
  return snapshot;
}

test('T66_ThumbnailPatchesTheExistingCardAndRejectsLateOrUnsafeFrames', () => {
  const fixture = journalDom();
  fixture.ready();
  const receiver = fixture.window.WorkspaceOverview;
  receiver.receiveState(thumbnailState(2));
  fixture.flushFrames();
  const grid = fixture.elements.get('workspace-grid');
  const card = grid.querySelector('.window-rect');
  const frame = { sessionId: 1, runtimeRecordId: 'window-one', generation: 3, dataUri: 'data:image/jpeg;base64,/9j/AAAA' };
  const before = receiver.getRenderStats();
  assert.equal(receiver.receiveThumbnail({ ...frame, dataUri: 'https://bad.invalid/image.jpeg' }), false);
  assert.equal(receiver.receiveThumbnail({ ...frame, dataUri: 'data:image/jpeg;base64,/9j/' + 'A'.repeat(349552) }), false);
  assert.equal(receiver.receiveThumbnail(frame), true);
  assert.equal(card.querySelector('.window-thumbnail').src, frame.dataUri);
  assert.equal(card.querySelector('.window-thumbnail').draggable, false);
  assert.equal(card.querySelector('.window-thumbnail').alt, '');
  assert.equal(grid.querySelector('.window-rect'), card);
  assert.deepEqual(receiver.getRenderStats(), before);
  assert.equal(fixture.pendingFrames(), 0);
  receiver.receiveThumbnail({ ...frame, generation: 2, dataUri: '' });
  assert.equal(card.querySelector('.window-thumbnail').src, frame.dataUri);
  receiver.receiveThumbnail({ ...frame, generation: 4, dataUri: '' });
  receiver.receiveThumbnail(frame);
  assert.equal(card.querySelector('.window-thumbnail'), null);
  receiver.receiveThumbnail({ ...frame, generation: 5 });
  assert.equal(receiver.clearThumbnails(1), true);
  receiver.receiveThumbnail({ ...frame, generation: 6 });
  assert.equal(card.querySelector('.window-thumbnail'), null, 'a late frame must not restore a hidden image');
  receiver.receiveState({ ...thumbnailState(3), overviewSessionId: 2 });
  receiver.receiveThumbnail({ ...frame, sessionId: 1, generation: 7 });
  assert.equal(card.querySelector('.window-thumbnail'), null);
  receiver.receiveThumbnail({ ...frame, sessionId: 2, generation: 7 });
  assert.equal(card.querySelector('.window-thumbnail').src, frame.dataUri);
});

test('T67_PolicyOptionsAreDeduplicatedAndSendOnlyTypedFields', () => {
  const fixture = journalDom();
  fixture.ready();
  fixture.window.WorkspaceOverview.receiveState(thumbnailState(2));
  fixture.flushFrames();
  const app = fixture.elements.get('thumbnail-app');
  const mode = fixture.elements.get('thumbnail-mode');
  assert.equal(app.children.length, 1, 'two windows of one app share one setting');
  assert.equal(app.value, 'app-editor');
  assert.equal(mode.value, 'resize');
  fixture.document.activeElement = mode;
  fixture.window.WorkspaceOverview.input('confirm', 'Enter');
  assert.equal(fixture.commands.length, 1, 'a focused select must not confirm a workspace action');
  mode.value = 'off';
  mode.listeners.change();
  const last = fixture.commands.at(-1);
  assert.equal(last.command, 'SetWorkspaceThumbnailMode');
  assert.deepEqual(Object.keys(last.payload).sort(), ['basedOnRevision', 'requestId', 'runtimeRecordId', 'thumbnailMode']);
  assert.equal(last.payload.runtimeRecordId, 'window-one');
  assert.equal(last.payload.thumbnailMode, 'off');
});

test('T68_DragClonesTheImageButPolicyOffClearsTheOriginalAndGhost', () => {
  const fixture = journalDom();
  fixture.ready();
  const receiver = fixture.window.WorkspaceOverview;
  receiver.receiveState(thumbnailState(2));
  fixture.flushFrames();
  const frame = { sessionId: 1, runtimeRecordId: 'window-one', generation: 5, dataUri: 'data:image/jpeg;base64,/9j/AAAA' };
  receiver.receiveThumbnail(frame);
  const grid = fixture.elements.get('workspace-grid');
  const card = grid.querySelector('.window-rect');
  const pointer = { target: card, button: 0, isPrimary: true, pointerId: 13, clientX: 38, clientY: 58, preventDefault() {} };
  fixture.document.elementFromPoint = () => grid.querySelector('[data-slot="e"]');
  grid.listeners.pointerdown(pointer);
  grid.listeners.pointermove({ ...pointer, clientX: 60, clientY: 80 });
  const ghost = fixture.document.body.querySelector('.drag-ghost');
  assert.equal(ghost.querySelector('.window-thumbnail').src, frame.dataUri);
  receiver.receiveState({ ...thumbnailState(3, 'off'), commandRevision: 2 });
  assert.equal(ghost.querySelector('.window-thumbnail'), null);
  assert.equal(card.querySelector('.window-thumbnail'), null);
  grid.listeners.pointercancel(pointer);
});

test('T69_FreeformDropUsesFullMonitorCoordinatesAndClampsOnlyPosition', () => {
  const cell = rectangle(300, 200, 320, 210);
  const monitor = { key: 'left', ...rectangle(-1280, 80, 1280, 840), workLeft: -1240, workTop: 80, workWidth: 1240, workHeight: 800 };
  const grab = { offsetX: 20, offsetY: 10 };
  const window = rectangle(-1200, 100, 460, 340);
  const noSnap = { enabled: 0, neighborEnabled: false };
  const inside = planFreeformDrop({ clientX: 420, clientY: 260 }, grab, window, cell, monitor, [], noSnap);
  assert.deepEqual(inside, { placement: { monitorKey: 'left', ...rectangle(-880, 280, 460, 340) }, visual: rectangle(400, 250, 115, 85), guideX: null, guideY: null });
  const edge = planFreeformDrop({ clientX: 310, clientY: 406 }, grab, window, cell, monitor, [], noSnap);
  assert.deepEqual(edge.placement, { monitorKey: 'left', ...rectangle(-1240, 540, 460, 340) });
  assert.equal(planFreeformDrop({ clientX: 420, clientY: 260 }, grab, { ...window, width: 1241 }, cell, monitor), null);
});

test('T70_SnapChoosesTheNearestAllowedEdgeAndUsesStableTies', () => {
  const cell = rectangle(0, 0, 1000, 800);
  const monitor = { key: 'monitor-a', ...cell, workLeft: 0, workTop: 30, workWidth: 1000, workHeight: 740 };
  const grab = { offsetX: 0, offsetY: 0 };
  const window = rectangle(0, 0);
  const neighbors = [rectangle(8, 42, 500, 300), rectangle(8, 760, 500, 100)];
  const move = planFreeformDrop({ clientX: 6, clientY: 36 }, grab, window, cell, monitor, neighbors);
  assert.deepEqual(move.placement, { monitorKey: 'monitor-a', ...rectangle(8, 30) });
  assert.equal(move.guideX, 0.8);
  assert.equal(move.guideY, 3.75);
  const atEdge = planFreeformDrop({ clientX: 890, clientY: 690 }, grab, window, cell, monitor, neighbors);
  assert.deepEqual(atEdge.placement, { monitorKey: 'monitor-a', ...rectangle(880, 690) });
  const ties = [rectangle(204, 500, 30, 30), rectangle(316, 700, 20, 20)];
  for (const order of [ties, [...ties].reverse()]) {
    const tie = planFreeformDrop({ clientX: 200, clientY: 360 }, grab, window, cell, monitor, order);
    assert.equal(tie.placement.left, 204);
    assert.equal(tie.guideX, 20.4);
  }
});

test('T71_APlacementCommandIsTypedAndAllowsAChangeWithinOneWorkspace', () => {
  const model = readyModel();
  const placement = { monitorKey: 'monitor-a', ...rectangle(170, 140), title: 'Ignored' };
  assert.equal(model.moveWindow('window-one', 'workspace-n'), null);
  assert.equal(model.moveWindow('window-one', 'workspace-n', { ...placement, left: 10.1 }), null);
  assert.deepEqual(model.moveWindow('window-one', 'workspace-n', placement).payload.placement, { monitorKey: 'monitor-a', ...rectangle(170, 140) });
  const unsupported = readyModel();
  const snapshot = state(2);
  snapshot.workspaces[0].windows[0].canPlace = false;
  unsupported.receiveState(snapshot);
  assert.equal(unsupported.moveWindow('window-one', 'workspace-e', placement), null);
  assert.equal(unsupported.activateWindow('window-one').command, 'FocusWorkspaceWindow');
});

function moveCardToRight(fixture) {
  const grid = fixture.elements.get('workspace-grid');
  const card = grid.querySelector('.window-rect');
  const destination = grid.querySelector('[data-slot="e"]');
  destination.layoutRect = rectangle(330, 120, 1000, 800);
  fixture.document.elementFromPoint = () => destination;
  const pointer = { target: card, button: 0, isPrimary: true, pointerId: 14, clientX: 38, clientY: 58, preventDefault() {} };
  grid.listeners.pointerdown(pointer);
  const release = { ...pointer, clientX: 366, clientY: 165 };
  grid.listeners.pointermove(release);
  grid.listeners.pointerup(release);
  fixture.flushFrames();
  return { grid, card, destination, ghost: fixture.document.body.querySelector('.drag-ghost'), request: fixture.commands.at(-1) };
}

test('T72_DropHoldsOneGhostUntilTheDestinationCardIsRendered', async () => {
  const fixture = journalDom({ animate: true });
  fixture.ready();
  const { card, destination, ghost, request } = moveCardToRight(fixture);
  assert.equal(request.command, 'MoveWorkspaceWindow');
  assert.deepEqual(request.payload.placement, { monitorKey: 'monitor-a', ...rectangle(28, 37) });
  assert.equal(ghost.style.transform, 'translate(358px, 157px)');
  assert.ok(ghost.matches('.is-pending-drop') && card.matches('.is-drag-shadowed'));
  const accepted = state(2);
  const moved = accepted.workspaces[0].windows.shift();
  moved.geometry = request.payload.placement;
  accepted.workspaces.find(workspace => workspace.slot === 'e').windows.push(moved);
  fixture.window.WorkspaceOverview.receiveState(accepted);
  fixture.flushFrames();
  assert.equal(fixture.document.body.querySelector('.drag-ghost'), ghost);
  assert.ok(destination.querySelector('.window-rect').matches('.is-drag-shadowed'));
  fixture.respond(request, { ok: true, modelRevision: 2, state: accepted });
  await Promise.resolve();
  fixture.flushFrames();
  assert.equal(fixture.document.body.querySelector('.drag-ghost'), null);
  assert.ok(!destination.querySelector('.window-rect').matches('.is-drag-shadowed'));
  assert.equal(fixture.animations.length, 0, 'matching screen positions need no motion');
});

test('T73_RejectedDropRollsBackAndReducedMotionUsesAnImmediateHandoff', async () => {
  for (const reducedMotion of [false, true]) {
    const fixture = journalDom({ animate: true, reducedMotion });
    fixture.ready();
    const { card, ghost, request } = moveCardToRight(fixture);
    fixture.respond(request, { ok: false, modelRevision: 1, error: { code: 'stale-revision', message: 'Window changed' } });
    await Promise.resolve();
    fixture.flushFrames();
    if (!reducedMotion) {
      assert.equal(fixture.animations.length, 1);
      assert.deepEqual(fixture.animations[0].keyFrames, [{ transform: 'translate(358px, 157px)' }, { transform: 'translate(30px, 50px) scale(1, 1)' }]);
      assert.equal(fixture.document.body.querySelector('.drag-ghost'), ghost);
      assert.ok(card.matches('.is-drag-shadowed'));
      fixture.animations[0].finish();
      await Promise.resolve();
    } else assert.equal(fixture.animations.length, 0);
    assert.equal(fixture.document.body.querySelector('.drag-ghost'), null);
    assert.ok(!card.matches('.is-drag-shadowed'));
    assert.equal(fixture.elements.get('message').textContent, 'Window changed');
  }
});

test('T74_ClosingTheSessionDuringADropClearsTheGhostAndIgnoresOldFrames', async () => {
  const fixture = journalDom({ animate: true });
  fixture.ready();
  const receiver = fixture.window.WorkspaceOverview;
  receiver.receiveState(thumbnailState(2));
  fixture.flushFrames();
  const frame = { sessionId: 1, runtimeRecordId: 'window-one', generation: 1, dataUri: 'data:image/jpeg;base64,/9j/AAAA' };
  receiver.receiveThumbnail(frame);
  const { request, ghost } = moveCardToRight(fixture);
  assert.ok(ghost.querySelector('.window-thumbnail'));
  receiver.receiveThumbnail({ ...frame, generation: 2, dataUri: '' });
  assert.equal(ghost.querySelector('.window-thumbnail'), null);
  receiver.receiveState({ ...thumbnailState(4), overviewSessionId: 2 });
  fixture.flushFrames();
  assert.equal(fixture.document.body.querySelector('.drag-ghost'), null);
  fixture.respond(request, { ok: false, modelRevision: 2, error: { message: 'Old rejection' } });
  await Promise.resolve();
  fixture.flushFrames();
  assert.equal(fixture.document.body.querySelector('.drag-ghost'), null);
  assert.equal(fixture.elements.get('message').textContent, '');
});

test('T75_DragGuidesFollowTheResolvedPlacementAndIgnoreProtectedWindows', () => {
  const fixture = journalDom();
  fixture.ready();
  const updated = state(2);
  updated.workspaces.find(workspace => workspace.slot === 'e').windows.push(windowRecord('neighbor', 130, 125), windowRecord('protected', 128, 128, { canPlace: false }));
  fixture.window.WorkspaceOverview.receiveState(updated);
  fixture.flushFrames();
  const grid = fixture.elements.get('workspace-grid');
  const card = grid.querySelector('.window-rect');
  const destination = grid.querySelector('[data-slot="e"]');
  destination.layoutRect = rectangle(330, 120, 1000, 800);
  fixture.document.elementFromPoint = () => destination;
  const pointer = { target: card, button: 0, isPrimary: true, pointerId: 15, clientX: 38, clientY: 58, preventDefault() {} };
  const release = { ...pointer, clientX: 345, clientY: 257 };
  grid.listeners.pointerdown(pointer);
  grid.listeners.pointermove(release);
  assert.equal(destination.querySelector('.move-guide-x').style.left, '13%');
  assert.equal(destination.querySelector('.move-guide-y').style.top, '15.625%');
  fixture.document.elementFromPoint = () => null;
  grid.listeners.pointermove(release);
  assert.equal(grid.querySelector('.move-guide'), null);
  fixture.document.elementFromPoint = () => destination;
  grid.listeners.pointermove(release);
  assert.equal(grid.querySelectorAll('.move-guide').length, 2);
  grid.listeners.pointerup(release);
  assert.equal(grid.querySelector('.move-guide'), null);
  assert.deepEqual(fixture.commands.at(-1).payload.placement, { monitorKey: 'monitor-a', ...rectangle(10, 125) });
});

test('T76_AnAcknowledgementWithoutStateDoesNotReturnTheGhostToTheOldWorkspace', async () => {
  const fixture = journalDom({ animate: true });
  fixture.ready();
  const { card, destination, ghost, request } = moveCardToRight(fixture);
  fixture.respond(request, { ok: true, modelRevision: 2 });
  await Promise.resolve();
  fixture.flushFrames();
  assert.equal(fixture.document.body.querySelector('.drag-ghost'), ghost);
  assert.ok(card.matches('.is-drag-shadowed'));
  assert.equal(fixture.animations.length, 0);
  const accepted = state(2);
  const moved = accepted.workspaces[0].windows.shift();
  moved.geometry = request.payload.placement;
  accepted.workspaces.find(workspace => workspace.slot === 'e').windows.push(moved);
  fixture.window.WorkspaceOverview.receiveState(accepted);
  fixture.flushFrames();
  assert.equal(fixture.document.body.querySelector('.drag-ghost'), null);
  assert.ok(!destination.querySelector('.window-rect').matches('.is-drag-shadowed'));
});

async function copyChecks() {
  try {
    let copied = '';
    assert.equal(await copyJournalText('sample journal', { clipboard: { async writeText(value) { copied = value; } } }, {}), true);
    assert.equal(copied, 'sample journal');
    const fixture = journalDom();
    fixture.document.activeElement = fixture.elements.get('journal-copy');
    await fixture.elements.get('journal-copy').click();
    assert.match(fixture.copied(), /SENT/);
    assert.equal(fixture.elements.get('journal-status').textContent, 'Copied');
    passedChecks += 1;
    process.stdout.write('PASS: SyntheticWorkspacesOverviewUiTests.T53_CopyUsesOnlyTheFakeClipboard\n');
  } catch (error) {
    process.exitCode = 1;
    process.stdout.write('FAIL: SyntheticWorkspacesOverviewUiTests.T53_CopyUsesOnlyTheFakeClipboard\n' + error.stack + '\n');
  }
  try {
    let selected = false;
    let removed = false;
    let focusRestored = false;
    let copiedValue = '';
    const field = { value: '', style: {}, select() { selected = true; }, remove() { removed = true; } };
    const document = {
      activeElement: { focus() { focusRestored = true; } }, createElement: () => field, body: { append() {} },
      execCommand(command) { assert.equal(command, 'copy'); copiedValue = field.value; return true; }
    };
    assert.equal(await copyJournalText('fallback journal', { clipboard: { writeText() { throw new Error('Denied'); } } }, document), true);
    assert.equal(copiedValue, 'fallback journal');
    assert.equal(selected && removed && focusRestored, true);
    passedChecks += 1;
    process.stdout.write('PASS: SyntheticWorkspacesOverviewUiTests.T54_CopyFallbackRestoresFocusAndCleansItsField\n');
  } catch (error) {
    process.exitCode = 1;
    process.stdout.write('FAIL: SyntheticWorkspacesOverviewUiTests.T54_CopyFallbackRestoresFocusAndCleansItsField\n' + error.stack + '\n');
  }
}

Promise.all([...asyncChecks, copyChecks()]).then(() => process.stdout.write('Passed checks: ' + passedChecks + '\n'));
