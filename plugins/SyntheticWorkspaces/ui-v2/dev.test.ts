import { expect, test } from 'bun:test';
import { makeFixturePage } from './dev';
import { fixtureOptions, makeFixture } from './dev-fixture';
import { parseSnapshot, type Command } from './protocol';

const local = 'http://127.0.0.1:3002';
const fixture = (query = '') => makeFixture(fixtureOptions(new URL('/' + query, local)));

test('fixture page keeps the native bundle and allows only the localhost assets', async () => {
  const html = '<head><script defer src="overview.js"></script></head>';
  const asset = (filename: string) => 'Native ' + filename;
  const handler = makeFixturePage(html, 'Fixture host', asset);
  const page = await handler(new Request(local + '/?screen=right')).text();
  expect(page).toBe('<head><script defer src="fixture.js"></script>\n  <script defer src="overview.js"></script></head>');
  const script = handler(new Request(local + '/overview.js'));
  expect(await script.text()).toBe('Native overview.js');
  expect(script.headers.get('Content-Security-Policy')).toContain("connect-src 'none'");
  expect(await handler(new Request(local + '/fixture.js')).text()).toBe('Fixture host');
  expect(await handler(new Request(local + '/overview.css', { method: 'HEAD' })).text()).toBe('');
  expect(handler(new Request(local + '/_debug.js')).status).toBe(404);
  expect(handler(new Request(local + '/foo/../Haribol!.ahk')).status).toBe(404);
  expect(handler(new Request(local + '/', { method: 'POST' })).status).toBe(405);
  expect(handler(new Request('http://other.example:3002/')).status).toBe(403);
});

test('fixture focuses a single visible card on both monitor examples', () => {
  const left = parseSnapshot(fixture('?focus=shell').state)!;
  expect(left.spaces.find(space => space.slot === 'n')?.focusedWindow).toBe('sample-editor');
  expect(left.spaces.find(space => space.slot === 'nw')?.focusedWindow).toBe('sample-notes');
  expect(left.spaces.find(space => space.slot === 's')?.focusedWindow).toBe('');
  const right = parseSnapshot(fixture('?screen=right').state)!;
  expect(right.spaces.find(space => space.slot === 'n')?.focusedWindow).toBe('sample-browser');
  expect(right.spaces.find(space => space.slot === 'nw')?.focusedWindow).toBe('sample-calendar');
  expect(right.spaces.find(space => space.slot === 'n')?.cards.map(card => card.id)).toEqual(['sample-browser']);
});

test('fixture coalesces a move and resize, then closes on the current desk without placing an inactive frame', () => {
  const sample = fixture();
  const from = sample.state.workspaces.find(space => space.slot === 'n')!;
  const to = sample.state.workspaces.find(space => space.slot === 'e')!;
  const editor = from.windows[0];
  const next = { ...editor.geometry, left: 250, top: 180 };
  const placement = { monitorKey: sample.state.previewMonitor.key, ...next };
  const move: Command = { name: 'MoveWorkspaceWindow', payload: { requestId: 'move', basedOnRevision: 1, overviewSessionId: 1, workspaceId: to.id, runtimeRecordId: editor.runtimeRecordId, placement } };
  const stagedMove = sample.model(move);
  expect(stagedMove.ok).toBe(true);
  expect(stagedMove.state.draftCount).toBe(1);
  expect(stagedMove.state.workspaces.find(space => space.id === from.id)?.windows.some(card => card.runtimeRecordId === editor.runtimeRecordId)).toBe(false);
  expect(stagedMove.state.workspaces.find(space => space.id === to.id)?.windows.find(card => card.runtimeRecordId === editor.runtimeRecordId)?.geometry).toEqual(next);
  expect(sample.confirmed().workspaces.find(space => space.id === from.id)?.windows[0].geometry).toEqual(editor.geometry);
  const resize: Command = { name: 'ResizeWorkspaceWindow', payload: { requestId: 'resize', basedOnRevision: 2, workspaceId: to.id, runtimeRecordId: editor.runtimeRecordId,
    overviewSessionId: 1, resize: { ...placement, width: 900, expected: next } } };
  const stagedResize = sample.model(resize);
  const resized = { ...next, width: 900 };
  expect(stagedResize.ok).toBe(true);
  expect(stagedResize.state.draftCount).toBe(1);
  expect(stagedResize.state.workspaces.find(space => space.id === to.id)?.windows.find(card => card.runtimeRecordId === editor.runtimeRecordId)?.geometry).toEqual(resized);
  expect(sample.applied().commits).toBe(0);
  expect(sample.applied().frames[editor.runtimeRecordId]).toEqual(editor.geometry);
  const close = sample.model({ name: 'CloseWorkspaceOverview', payload: { requestId: 'done', basedOnRevision: 3 } });
  expect(close.state.isOpen).toBe(false);
  expect(close.state.draftCount).toBe(0);
  expect(close.state.activeWorkspaceId).toBe(from.id);
  expect(sample.applied().commits).toBe(1);
  expect(sample.applied().frames[editor.runtimeRecordId]).toEqual(editor.geometry);
  expect(sample.confirmed().workspaces.find(space => space.id === to.id)?.windows.find(card => card.runtimeRecordId === editor.runtimeRecordId)?.geometry).toEqual(resized);
  const reopened = sample.reopen();
  expect(reopened.overviewSessionId).toBe(2);
  expect(sample.applied().frames[editor.runtimeRecordId]).toEqual(editor.geometry);
  const entered = sample.model({ name: 'SwitchWorkspace', payload: { requestId: 'enter', basedOnRevision: reopened.commandRevision, workspaceId: to.id } });
  expect(entered.state.activeWorkspaceId).toBe(to.id);
  expect(sample.applied().frames[editor.runtimeRecordId]).toEqual(resized);
  expect(sample.applied().commits).toBe(1);
});

test('fixture refusal occurs only at apply and keeps the open draft and confirmed frame', () => {
  const options = fixtureOptions(new URL('/?result=reject&snap=on&delay=800&busy=40000', local));
  expect(options).toEqual({ screen: 'left', shell: false, snap: true, delay: 800, reject: true, busy: 5000 });
  const sample = makeFixture(options);
  const workspace = sample.state.workspaces.find(space => space.slot === 'n')!;
  const editor = workspace.windows[0];
  const old = editor.geometry;
  const resize: Command = { name: 'ResizeWorkspaceWindow', payload: { requestId: 'resize', basedOnRevision: 1, workspaceId: workspace.id, runtimeRecordId: editor.runtimeRecordId,
    overviewSessionId: 1, resize: { monitorKey: sample.state.previewMonitor.key, ...old, width: 900, expected: old } } };
  expect(sample.model(resize).ok).toBe(true);
  const rejected = sample.model({ name: 'CloseWorkspaceOverview', payload: { requestId: 'close', basedOnRevision: 2 } });
  expect(rejected.ok).toBe(false);
  expect(rejected.error?.message).toContain('refused to apply');
  expect(rejected.state.isOpen).toBe(true);
  expect(rejected.state.draftCount).toBe(1);
  expect(rejected.state.workspaces.find(space => space.id === workspace.id)?.windows[0].geometry.width).toBe(900);
  expect(sample.confirmed().workspaces.find(space => space.id === workspace.id)?.windows[0].geometry).toEqual(old);
  expect(sample.applied().frames[editor.runtimeRecordId]).toEqual(old);
  expect(sample.applied().commits).toBe(0);
});

test('fixture rejects stale revision, session and resize geometry before apply-on-choice', () => {
  const sample = fixture();
  const origin = sample.state.workspaces.find(space => space.slot === 'n')!;
  const destination = sample.state.workspaces.find(space => space.slot === 'e')!;
  const editor = origin.windows[0];
  const placement = { monitorKey: sample.state.previewMonitor.key, ...editor.geometry, left: 300 };
  const move: Command = { name: 'MoveWorkspaceWindow', payload: { requestId: 'move', basedOnRevision: 1, overviewSessionId: 1,
    workspaceId: destination.id, runtimeRecordId: editor.runtimeRecordId, placement } };
  expect(sample.model({ ...move, payload: { ...move.payload, overviewSessionId: 2 } }).ok).toBe(false);
  expect(sample.model(move).ok).toBe(true);
  expect(sample.model({ ...move, payload: { ...move.payload, requestId: 'stale-move' } }).ok).toBe(false);
  const stale: Command = { name: 'ResizeWorkspaceWindow', payload: { requestId: 'resize', basedOnRevision: 2, workspaceId: destination.id, runtimeRecordId: editor.runtimeRecordId,
    overviewSessionId: 1, resize: { ...placement, width: 900, expected: editor.geometry } } };
  expect(sample.model(stale).ok).toBe(false);
  expect(sample.applied().commits).toBe(0);
  const focused = sample.model({ name: 'FocusWorkspaceWindow', payload: { requestId: 'focus', basedOnRevision: 2, runtimeRecordId: editor.runtimeRecordId } });
  expect(focused.ok).toBe(true);
  expect(focused.state.isOpen).toBe(false);
  expect(focused.state.activeWorkspaceId).toBe(destination.id);
  expect(focused.state.activeWindowRuntimeId).toBe(editor.runtimeRecordId);
  expect(sample.applied().commits).toBe(1);
  expect(sample.applied().frames[editor.runtimeRecordId].left).toBe(300);
});
