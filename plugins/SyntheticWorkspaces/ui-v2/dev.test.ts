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

test('fixture replays a move and a resize without a native command', () => {
  const sample = fixture();
  const from = sample.state.workspaces.find(space => space.slot === 'n')!;
  const to = sample.state.workspaces.find(space => space.slot === 'e')!;
  const editor = from.windows[0];
  const next = { ...editor.geometry, left: 250, top: 180 };
  const placement = { monitorKey: sample.state.previewMonitor.key, ...next };
  const move: Command = { name: 'MoveWorkspaceWindow', payload: { requestId: 'move', basedOnRevision: 1, workspaceId: to.id, runtimeRecordId: editor.runtimeRecordId, placement } };
  expect(sample.model(move).ok).toBe(true);
  expect(from.windows.some(card => card === editor)).toBe(false);
  expect(to.windows.find(card => card === editor)?.geometry).toEqual(next);
  const resize: Command = { name: 'ResizeWorkspaceWindow', payload: { requestId: 'resize', basedOnRevision: 2, workspaceId: to.id, runtimeRecordId: editor.runtimeRecordId,
    overviewSessionId: 1, resize: { ...placement, width: 900, expected: next } } };
  expect(sample.model(resize).ok).toBe(true);
  expect(to.windows.find(card => card === editor)?.geometry).toEqual({ ...next, width: 900 });
  expect(sample.history.map(request => request.name)).toEqual(['MoveWorkspaceWindow', 'ResizeWorkspaceWindow']);
});

test('fixture rejection keeps the confirmed frame and caps delay settings', () => {
  const options = fixtureOptions(new URL('/?result=reject&snap=on&delay=800&busy=40000', local));
  expect(options).toEqual({ screen: 'left', shell: false, snap: true, delay: 800, reject: true, busy: 5000 });
  const sample = makeFixture(options);
  const workspace = sample.state.workspaces.find(space => space.slot === 'n')!;
  const editor = workspace.windows[0];
  const old = editor.geometry;
  const resize: Command = { name: 'ResizeWorkspaceWindow', payload: { requestId: 'resize', basedOnRevision: 1, workspaceId: workspace.id, runtimeRecordId: editor.runtimeRecordId,
    overviewSessionId: 1, resize: { monitorKey: sample.state.previewMonitor.key, ...old, width: 900, expected: old } } };
  expect(sample.model(resize).ok).toBe(false);
  expect(editor.geometry).toEqual(old);
  expect(sample.state.modelRevision).toBe(1);
});
