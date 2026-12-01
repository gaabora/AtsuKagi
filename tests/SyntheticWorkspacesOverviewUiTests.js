'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const uiPath = path.join(__dirname, '..', 'plugins', 'SyntheticWorkspaces', 'ui');
const { SLOT_GRID, SLOT_DETAILS, OverviewModel, nextSlot, nearestWindow, previewBounds, rectPercent, fitPreview, safeColor, textColor, safeIcon, workspaceHeading } = require(path.join(uiPath, 'overview.js'));
let passedChecks = 0;

function test(name, callback) {
  try {
    callback();
    passedChecks += 1;
    process.stdout.write('PASS: SyntheticWorkspacesOverviewUiTests.' + name + '\n');
  } catch (error) {
    process.exitCode = 1;
    process.stdout.write('FAIL: SyntheticWorkspacesOverviewUiTests.' + name + '\n' + error.stack + '\n');
  }
}

function rectangle(left, top, width = 120, height = 80) { return { left, top, width, height }; }
function clone(value) { return JSON.parse(JSON.stringify(value)); }
function windowRecord(runtimeRecordId, left, top, fields = {}) { return { runtimeRecordId, title: runtimeRecordId, appName: 'Editor', geometry: rectangle(left, top), ...fields }; }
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
function readyModel() { const model = new OverviewModel('test'); model.receiveState(state()); return model; }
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

test('T03_DefaultLabelShowsTheArrowOnlyOnce', () => {
  assert.deepEqual(workspaceHeading({ slot: 'n', badge: '⬆️', label: '⬆️' }), { badge: '⬆️', name: '', directionLabel: 'Top' });
  assert.deepEqual(workspaceHeading({ slot: 'n', label: 'Work' }), { badge: '⬆️', name: 'Work', directionLabel: 'Top' });
});

test('T04_GridNavigationIncludesCenterAndDoesNotWrap', () => {
  assert.equal(nextSlot('n', 'south'), 'center');
  assert.equal(nextSlot('center', 'west'), 'w');
  assert.equal(nextSlot('w', 'west'), 'w');
  assert.equal(nextSlot('nw', 'north'), 'nw');
  assert.equal(nextSlot('se', 'east'), 'se');
  assert.equal(nextSlot('n', 'invalid'), 'n');
});

test('T05_PreviewContainsEveryMonitorAndWindow', () => {
  const bounds = previewBounds([rectangle(-800, 50, 800, 600), rectangle(0, 0, 1000, 800)], [windowRecord('outside', 1100, -100, { geometry: rectangle(1100, -100, 300, 200) })]);
  assert.deepEqual(bounds, { left: -800, top: -100, width: 2200, height: 900 });
  assert.deepEqual(previewBounds([], []), { left: 0, top: 0, width: 1, height: 1 });
});

test('T06_RectangleProjectionUsesOneSharedCoordinateSpace', () => {
  assert.deepEqual(rectPercent(rectangle(-400, 100, 400, 200), rectangle(-800, 0, 2000, 1000)), { left: 20, top: 10, width: 20, height: 20 });
  assert.equal(rectPercent(rectangle(0, 0, 0, 1), rectangle(0, 0)), null);
});

test('T07_PreviewFitKeepsMonitorAspectRatio', () => {
  assert.deepEqual(fitPreview(rectangle(0, 0, 2000, 1000), 500, 200), { width: 400, height: 200, scale: 0.2 });
  assert.deepEqual(fitPreview(rectangle(0, 0, 2000, 1000), 0, 200), { width: 0, height: 0, scale: 0 });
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
  const second = model.createRequest('MoveWorkspaceWindow', { workspaceId: 'workspace-w', runtimeRecordId: 'window-two' });
  assert.notEqual(first.payload.requestId, second.payload.requestId);
  assert.deepEqual(Object.keys(first.payload), ['requestId', 'basedOnRevision', 'workspaceId', 'runtimeRecordId']);
  assert.throws(() => model.createRequest('RunAction'));
});

test('T18_OptimisticMoveDoesNotChangeAuthoritativeState', () => {
  const model = readyModel();
  const original = clone(model.state);
  model.moveWindow('window-one', 'workspace-e');
  assert.equal(model.displayWorkspaces().find(workspace => workspace.slot === 'e').windows[0].runtimeRecordId, 'window-one');
  assert.deepEqual(model.state, original);
});

test('T19_RejectionRollsBackOnlyItsOwnMove', () => {
  const model = readyModel();
  const first = model.moveWindow('window-one', 'workspace-e');
  const second = model.moveWindow('window-two', 'workspace-w');
  model.applyReply({ ok: false, requestId: first.payload.requestId, modelRevision: 1, error: { message: 'Window changed' }, state: state() });
  const visible = model.displayWorkspaces();
  assert.equal(visible.find(workspace => workspace.slot === 'n').windows[0].runtimeRecordId, 'window-one');
  assert.equal(visible.find(workspace => workspace.slot === 'w').windows[0].runtimeRecordId, 'window-two');
  assert.equal(model.pending.has(second.payload.requestId), true);
  assert.equal(model.lastError, 'Window changed');
});

test('T20_OldReplyCannotUndoANewerAcceptedMove', () => {
  const model = readyModel();
  const first = model.moveWindow('window-one', 'workspace-e');
  const second = model.moveWindow('window-one', 'workspace-w');
  const newest = state(3);
  newest.workspaces.find(workspace => workspace.slot === 'w').windows.push(newest.workspaces[0].windows.shift());
  model.applyReply({ ok: true, requestId: second.payload.requestId, modelRevision: 3, state: newest });
  assert.equal(model.displayWorkspaces().find(workspace => workspace.slot === 'w').windows[0].runtimeRecordId, 'window-one');
  assert.equal(model.pending.has(first.payload.requestId), false);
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
  const source = fs.readFileSync(path.join(uiPath, 'overview.js'), 'utf8');
  const listener = source.slice(source.indexOf("document.addEventListener('keydown'"), source.indexOf("document.getElementById('back-button').addEventListener"));
  assert.match(listener, /ownedCodes/);
  assert.match(listener, /preventDefault/);
  assert.doesNotMatch(listener, /model\.input|send\(|\.click\(/);
  assert.match(source, /input\(action\)/);
});

test('T26_FrontendUsesSafeTextAndFixedAssets', () => {
  const source = fs.readFileSync(path.join(uiPath, 'overview.js'), 'utf8');
  const html = fs.readFileSync(path.join(uiPath, 'overview.html'), 'utf8');
  const css = fs.readFileSync(path.join(uiPath, 'overview.css'), 'utf8');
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
    assert.equal(model.displayWorkspaces().find(workspace => workspace.slot === 'n').windows.length, 2);
    assert.equal(model.displayWorkspaces().find(workspace => workspace.slot === 'e').windows.length, 0);
  }
});

test('T33_BlockedOverviewStillAllowsBrowsingBackAndClose', () => {
  const model = readyModel();
  model.receiveState({ ...state(2), switchingEnabled: 0, lastError: 'Window actions are stopped.' });
  assert.equal(model.canConfirm(), true);
  assert.equal(model.input('confirm'), null);
  assert.equal(model.level, 'window');
  assert.equal(model.canConfirm(), false);
  model.input('east');
  assert.equal(model.selectedWindowId, 'window-two');
  assert.equal(model.input('confirm'), null);
  assert.equal(model.pending.size, 0);
  assert.equal(model.input('back'), null);
  model.selectSlot('e');
  assert.equal(model.canConfirm(), false);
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
  assert.equal(model.displayWorkspaces().find(workspace => workspace.slot === 'e').windows[0].runtimeRecordId, 'window-one');
});

test('T35_DOMDragAndMutationButtonsUseTheAvailabilityGuard', () => {
  const source = fs.readFileSync(path.join(uiPath, 'overview.js'), 'utf8');
  const pointerDown = source.slice(source.indexOf("grid.addEventListener('pointerdown'"), source.indexOf("grid.addEventListener('pointermove'"));
  assert.ok(pointerDown.indexOf('if (!model.canChangeWindows())') < pointerDown.indexOf('drag = {'));
  assert.match(pointerDown, /if \(!model\.canChangeWindows\(\)\)[\s\S]*return;/);
  assert.match(source, /getElementById\('confirm-button'\)\.disabled = !model\.canConfirm\(\)/);
  assert.match(source, /getElementById\('switch-button'\)\.disabled = !workspace \|\| !model\.canChangeWindows\(\)/);
  assert.match(source, /aria-disabled.*!model\.canChangeWindows\(\)/);
  assert.match(source, /drag && model\.canChangeWindows\(\) && model\.workspaceForWindow/);
});

test('T36_DragKeepsItsOriginalCommandRevisionInsteadOfSilentlyRebasing', () => {
  const source = fs.readFileSync(path.join(uiPath, 'overview.js'), 'utf8');
  assert.match(source, /basedOnRevision: model\.commandRevision/);
  assert.match(source, /request\.payload\.basedOnRevision = completed\.basedOnRevision/);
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
  model.receiveState({ ...state(10), commandRevision: 4 });
  const dragRevision = model.commandRevision;
  const newer = { ...state(11), commandRevision: 4, lastError: 'Changes are not saved.' };
  newer.workspaces[0].windows[0].title = 'A new tab';
  newer.workspaces[0].windows[0].geometry.left = 300;
  model.receiveState(newer);
  assert.equal(model.revision, 11);
  assert.equal(model.commandRevision, dragRevision);
  assert.equal(model.activateSlot('e').payload.basedOnRevision, 4);
  assert.equal(model.activateWindow('window-one').payload.basedOnRevision, 4);
  assert.equal(model.moveWindow('window-two', 'workspace-e').payload.basedOnRevision, dragRevision);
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
  assert.equal(model.activateSlot('n'), null);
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

process.stdout.write('Passed checks: ' + passedChecks + '\n');
