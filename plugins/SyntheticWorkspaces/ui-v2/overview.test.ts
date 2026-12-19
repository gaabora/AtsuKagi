import { expect, test } from 'bun:test';
import { busyShowMs, Controller } from './controller';
import { matchesResizeGesture, moveCandidate, nearestEdges, project, resizeCandidate, type Monitor, type Rect } from './geometry';
import { parseActivity, parseReply, parseSnapshot, type Command } from './protocol';
import { Thumbnails } from './thumbnails';

const rect = (left: number, top: number, width: number, height: number): Rect => ({ left, top, width, height });
const monitor: Monitor = { key: 'main', ...rect(-1200, 100, 1200, 900), workLeft: -1190, workTop: 130, workWidth: 1190, workHeight: 850 };
const cell = rect(300, 150, 400, 300);
const noSnap = { enabled: false, distance: 10, neighborEnabled: false, neighborDistance: 20 };
const uri = 'data:image/jpeg;base64,/9j/AAAA';
const image = (naturalWidth = 2, naturalHeight = 2) => ({ naturalWidth, naturalHeight } as HTMLImageElement);
const check = <Value,>(value: Value | null) => { expect(value).not.toBeNull(); return value!; };
const wait = () => Promise.resolve();

function state(session = 1, cards = ['window-one'], mode = 'resize') {
  return {
    modelRevision: session + 12, commandRevision: 4, overviewSessionId: session, isOpen: true, switchingEnabled: 1, activeWorkspaceId: 'space-a', resizeGesture: 'alt-right',
    previewMonitor: monitor, workspaces: [{ slot: 'n', id: 'space-a', label: 'Work', color: '#AABBCC', tiledMonitorKeys: ['other'], windows: cards.map(runtimeRecordId =>
      ({ runtimeRecordId, geometry: rect(-1050, 250, 300, 180), canPlace: 1, canResize: true, thumbnailMode: mode, title: '<title>', icon: 'https://unsafe.example/icon.png' })) }]
  };
}
const fresh = (session = 1, cards = ['window-one'], mode = 'resize') => check(parseSnapshot(state(session, cards, mode)));
const full = (sessionId: number, runtimeRecordId = 'window-one', generation = 1, dataUri = uri) => ({ sessionId, runtimeRecordId, generation, dataUri });
const reuse = (sessionId: number, runtimeRecordId = 'window-one', generation = 1) => ({ sessionId, runtimeRecordId, generation, reuse: true });

test('screen cells project physical frames at negative monitor origins', () => {
  expect(project(rect(-900, 400, 300, 150), monitor, cell)).toEqual(rect(400, 250, 100, 50));
  const moved = check(moveCandidate(rect(-1000, 150, 300, 120), monitor, cell, { x: 290, y: 460 }, { x: 15, y: 12 }, [], noSnap));
  // The window may hang outside the work area: 64 px stay inside on the left, 40 px above the bottom.
  expect(moved.frame).toEqual(rect(-1275, 940, 300, 120));
  expect(moveCandidate(rect(-1000, 150, 1200, 120), monitor, cell, { x: 305, y: 250 }, { x: 0, y: 0 }, [], noSnap)).toBeNull();
});

test('move guides pick independently and keep the original frame size', () => {
  const display = { key: 'screen', ...rect(0, 0, 1000, 800), workLeft: 0, workTop: 30, workWidth: 1000, workHeight: 740 };
  const start = rect(30, 50, 120, 80);
  const snap = { ...noSnap, enabled: true, neighborEnabled: true };
  const moved = check(moveCandidate(start, display, display, { x: 6, y: 36 }, { x: 0, y: 0 }, [rect(8, 42, 500, 300)], snap));
  expect(moved.frame).toEqual(rect(8, 30, 120, 80));
  expect([moved.guideX, moved.guideY]).toEqual([.8, 3.75]);
});

test('right resize matches the exact modifier', () => {
  const right = { button: 2, altKey: false, ctrlKey: false, shiftKey: false, metaKey: false };
  expect(matchesResizeGesture('right', right)).toBe(true);
  expect(matchesResizeGesture('alt-right', { ...right, altKey: true })).toBe(true);
  expect(matchesResizeGesture('ctrl-right', { ...right, ctrlKey: true, shiftKey: true })).toBe(false);
  expect(matchesResizeGesture('shift-right', { ...right, button: 0, shiftKey: true })).toBe(false);
  expect(matchesResizeGesture('off', right)).toBe(false);
  expect(matchesResizeGesture('right', { ...right, metaKey: true })).toBe(false);
});

test('corner resize anchors the opposite edges and clamps to the work area', () => {
  const source = rect(-1050, 250, 300, 180);
  expect(nearestEdges(rect(400, 250, 100, 60), { x: 402, y: 252 })).toEqual({ horizontal: 'left', vertical: 'top' });
  expect(nearestEdges(rect(400, 250, 100, 60), { x: 498, y: 280 })).toEqual({ horizontal: 'right', vertical: null });
  const stretched = check(resizeCandidate(source, monitor, cell, { x: -110, y: -110 }, { horizontal: 'left', vertical: 'top' }));
  expect(stretched.frame).toEqual(rect(-1190, 130, 440, 300));
  const narrowed = check(resizeCandidate(source, monitor, cell, { x: -110, y: -110 }, { horizontal: 'right', vertical: 'bottom' }));
  expect(narrowed.frame).toEqual(rect(-1050, 250, 160, 64));
  const outside = check(resizeCandidate({ ...source, left: -1200 }, monitor, cell, { x: 3, y: 3 }, { horizontal: 'right', vertical: 'bottom' }));
  expect(outside.frame).toEqual(rect(-1200, 250, 309, 189));
  expect(resizeCandidate({ ...source, left: -1450 }, monitor, cell, { x: 1, y: 1 }, { horizontal: 'right', vertical: 'bottom' })).toBeNull();
});

test('typed snapshots scope to the preview monitor and strip unsafe icon sources', () => {
  const raw = state();
  raw.workspaces[0].windows.push({ ...raw.workspaces[0].windows[0], runtimeRecordId: 'other', geometry: rect(1, 200, 300, 400) });
  const snapshot = check(parseSnapshot(raw));
  expect(snapshot.spaces[0].cards.map(item => item.id)).toEqual(['window-one']);
  expect(snapshot.spaces[0].cards[0].icon).toBe('');
  expect(snapshot.spaces[0].cards[0].title).toBe('<title>');
  expect(snapshot.spaces[0].tiledMonitorKeys).toEqual(['other']);
  expect(snapshot.resizeGesture).toBe('alt-right');
  expect(snapshot.monitor?.workTop).toBe(130);
});

test('focus priority uses only visible live and ranked cards, then legacy history', () => {
  const raw = state();
  const card = raw.workspaces[0].windows[0];
  raw.workspaces[0].windows = [
    { ...card, runtimeRecordId: 'legacy', isLastActive: true },
    { ...card, runtimeRecordId: 'old', focusRank: 4 },
    { ...card, runtimeRecordId: 'recent', focusRank: 2 },
    { ...card, runtimeRecordId: 'another-monitor', focusRank: 1, isActive: true, geometry: rect(10, 200, 300, 180) }
  ] as typeof raw.workspaces[0]['windows'];
  expect(check(parseSnapshot(raw)).spaces[0].focusedWindow).toBe('recent');
  Object.assign(raw.workspaces[0].windows[1], { isActive: true });
  expect(check(parseSnapshot(raw)).spaces[0].focusedWindow).toBe('old');
  raw.workspaces[0].windows.splice(1, 2);
  expect(check(parseSnapshot(raw)).spaces[0].focusedWindow).toBe('legacy');
  Object.assign(raw.workspaces[0].windows[0], { isLastActive: false, focusRank: -1 });
  expect(check(parseSnapshot(raw)).spaces[0].focusedWindow).toBe('');
});

test('a staged move keeps its mark, so it is drawn above the focused card', () => {
  const raw = state(1, ['moved', 'plain']);
  Object.assign(raw.workspaces[0].windows[0], { stagedMove: 1 });
  const cards = check(parseSnapshot(raw)).spaces[0].cards;
  expect(cards.map(card => !!card.stagedMove)).toEqual([true, false]);
});

test('snap is off without explicit independent host flags', () => {
  expect(check(parseSnapshot(state())).snap).toEqual({ enabled: false, neighborEnabled: false, distance: 10, neighborDistance: 20 });
  expect(check(parseSnapshot({ ...state(), moveSnap: { enabled: 1, distance: 25 } })).snap).toEqual({ enabled: true, neighborEnabled: false, distance: 25, neighborDistance: 20 });
  expect(check(parseSnapshot({ ...state(), moveSnap: { neighborEnabled: true, neighborDistance: 30 } })).snap.neighborEnabled).toBe(true);
});

test('missing capability is fail-closed and stale command identifiers are rejected', () => {
  const raw = state();
  expect(check(parseSnapshot({ ...raw, switchingEnabled: 'true', resizeGesture: 'anything' })).switching).toBe(false);
  expect(check(parseSnapshot({ ...raw, switchingEnabled: 'true', resizeGesture: 'anything' })).resizeGesture).toBe('off');
  expect(parseSnapshot({ ...raw, commandRevision: -1 })).toBeNull();
  expect(parseActivity({ sequence: 3, busy: 1, switchingEnabled: 1 })?.busy).toBe(true);
  expect(parseActivity({ sequence: 3, busy: '1', switchingEnabled: 1 })).toBeNull();
  const request: Command = { name: 'ResizeWorkspaceWindow', payload: { requestId: 'test-1', basedOnRevision: 4, overviewSessionId: 1, runtimeRecordId: 'window-one',
    workspaceId: 'space-a', resize: { monitorKey: 'main', ...rect(-1050, 250, 390, 180), expected: rect(-1050, 250, 300, 180) } } };
  expect(parseReply({ requestId: 'test-2', modelRevision: 2, ok: 1, state: raw }, request)).toBeNull();
  expect(parseReply({ requestId: 'test-1', modelRevision: 13, ok: true, state: raw }, request)?.state?.session).toBe(1);
});

test('a short action does not blink the wait text or the controls', async () => {
  const globals = { document: { activeElement: null }, HTMLButtonElement: class MockButton {}, requestAnimationFrame: () => 1 };
  const previous = Object.entries(globals).map(([field]) => [field, Object.getOwnPropertyDescriptor(globalThis, field)] as const);
  for (const [field, value] of Object.entries(globals)) Object.defineProperty(globalThis, field, { value, configurable: true, writable: true });
  try {
    const controller = new Controller(async command => ({ requestId: command.payload.requestId, modelRevision: 13, ok: true, state: state() }));
    controller.receiveState(state());
    controller.receiveActivity({ sequence: 1, busy: 0, switchingEnabled: 1 });
    controller.receiveActivity({ sequence: 2, busy: 1, switchingEnabled: 1 });
    let seen: { available: boolean, message: string } | null = null;
    const unsubscribe = controller.subscribe(view => { seen = { available: view.available, message: view.message }; });
    expect(seen!).toEqual({ available: true, message: '' });
    await new Promise(resolve => setTimeout(resolve, busyShowMs + 50));
    unsubscribe();
    const late = controller.subscribe(view => { seen = { available: view.available, message: view.message }; });
    expect(seen!).toEqual({ available: false, message: 'Wait for the current workspace action to finish.' });
    late();
    controller.receiveActivity({ sequence: 3, busy: 0, switchingEnabled: 1 });
    const done = controller.subscribe(view => { seen = { available: view.available, message: view.message }; });
    expect(seen!).toEqual({ available: true, message: '' });
    done();
  } finally {
    for (const [field, descriptor] of previous) {
      if (descriptor) Object.defineProperty(globalThis, field, descriptor);
      else Reflect.deleteProperty(globalThis, field);
    }
  }
});

test('a drag, a drop and a click during a short action wait for it instead of being lost', async () => {
  class MockElement {
    style = {};
    dataset = { cell: 'space-b' };
    closest() { return this; }
    getBoundingClientRect() { return cell; }
    setPointerCapture() {}
    releasePointerCapture() {}
  }
  const element = new MockElement();
  const globals = { document: { activeElement: null, elementFromPoint: () => element }, HTMLElement: MockElement, HTMLButtonElement: class MockButton {}, requestAnimationFrame: () => 1 };
  const previous = Object.entries(globals).map(([field]) => [field, Object.getOwnPropertyDescriptor(globalThis, field)] as const);
  for (const [field, value] of Object.entries(globals)) Object.defineProperty(globalThis, field, { value, configurable: true, writable: true });
  try {
    const raw = state(1, ['one', 'two']);
    raw.workspaces.push({ slot: 'ne', id: 'space-b', label: 'Next', color: '#112233', tiledMonitorKeys: [], windows: [] });
    const sent: Command[] = [];
    let busyReplies = 1;
    const controller = new Controller(async command => {
      sent.push(command);
      const busy = busyReplies-- > 0;
      return { requestId: command.payload.requestId, modelRevision: raw.modelRevision, ok: !busy, state: raw, ...(busy ? { error: { code: 'workspace-busy', message: 'Wait' } } : {}) };
    });
    const pointer = (clientX: number, clientY: number, buttons: number) =>
      ({ isPrimary: true, pointerId: 1, button: 0, buttons, clientX, clientY, currentTarget: element, altKey: false, type: 'pointer', preventDefault() {} }) as unknown as PointerEvent;
    const sleep = (ms: number) => new Promise(resolve => setTimeout(resolve, ms));
    controller.receiveState(raw);
    controller.receiveActivity({ sequence: 1, busy: 1, switchingEnabled: 1 });
    controller.pointerDown(pointer(350, 200, 1), 'one');
    controller.pointerMove(pointer(450, 260, 1));
    controller.pointerUp(pointer(450, 260, 0));
    controller.pointerCancel(pointer(450, 260, 0)); // The browser reports the lost capture after release.
    await sleep(60);
    expect(sent).toHaveLength(0);
    controller.receiveActivity({ sequence: 2, busy: 0, switchingEnabled: 1 });
    await sleep(250);
    expect(sent.map(command => command.name)).toEqual(['MoveWorkspaceWindow', 'MoveWorkspaceWindow']);
    expect(sent[0].payload.requestId).toBe(sent[1].payload.requestId);
    expect(sent[0].name === 'MoveWorkspaceWindow' && [sent[0].payload.workspaceId, sent[0].payload.runtimeRecordId]).toEqual(['space-b', 'one']);
    controller.cancel();
    const clicker = new Controller(async command => { sent.push(command); return { requestId: command.payload.requestId, modelRevision: raw.modelRevision, ok: true, state: raw }; });
    clicker.receiveState(raw);
    clicker.receiveActivity({ sequence: 1, busy: 1, switchingEnabled: 1 });
    clicker.pointerDown(pointer(350, 200, 1), 'two');
    clicker.pointerUp(pointer(350, 200, 0));
    expect(sent).toHaveLength(2);
    clicker.receiveActivity({ sequence: 2, busy: 0, switchingEnabled: 1 });
    await sleep(60);
    expect(sent.at(-1)!.name).toBe('FocusWorkspaceWindow');
  } finally {
    for (const [field, descriptor] of previous) {
      if (descriptor) Object.defineProperty(globalThis, field, descriptor);
      else Reflect.deleteProperty(globalThis, field);
    }
  }
});

test('A busy host is asked less often each time, and Escape takes the click back', async () => {
  const globals = { document: { activeElement: null }, HTMLButtonElement: class MockButton {}, requestAnimationFrame: () => 1 };
  const previous = Object.entries(globals).map(([field]) => [field, Object.getOwnPropertyDescriptor(globalThis, field)] as const);
  for (const [field, value] of Object.entries(globals)) Object.defineProperty(globalThis, field, { value, configurable: true, writable: true });
  try {
    const raw = state(1, ['one', 'two']);
    const sent: Command[] = [];
    const controller = new Controller(async command => {
      sent.push(command);
      return { requestId: command.payload.requestId, modelRevision: raw.modelRevision, ok: false, error: { code: 'workspace-busy', message: 'Wait' } };
    });
    controller.receiveState(raw);
    controller.receiveActivity({ sequence: 1, busy: 0, switchingEnabled: 1 });
    controller.focusWindow('one');
    await new Promise(resolve => setTimeout(resolve, 900));
    // Attempts at about 0, 100, 300 and 700 ms. The old fixed pause made 9.
    expect(sent.length).toBeGreaterThanOrEqual(3);
    expect(sent.length).toBeLessThanOrEqual(4);
    const before = sent.length;
    controller.close();
    expect(sent[before].name).toBe('CloseWorkspaceOverview');
    await new Promise(resolve => setTimeout(resolve, 900));
    expect(sent.slice(before).every(command => command.name === 'CloseWorkspaceOverview')).toBe(true);
  } finally {
    for (const [field, descriptor] of previous) {
      if (descriptor) Object.defineProperty(globalThis, field, descriptor);
      else Reflect.deleteProperty(globalThis, field);
    }
  }
});

test('WASD selects a window, Alt+WASD a workspace, Shift+WASD moves it, Shift+Alt+WASD sends it to the next workspace', async () => {
  const globals = { document: { activeElement: null }, HTMLButtonElement: class MockButton {}, requestAnimationFrame: () => 1 };
  const previous = Object.entries(globals).map(([field]) => [field, Object.getOwnPropertyDescriptor(globalThis, field)] as const);
  for (const [field, value] of Object.entries(globals)) Object.defineProperty(globalThis, field, { value, configurable: true, writable: true });
  try {
    const raw = state(1, ['one', 'two']);
    raw.workspaces[0].windows[1].geometry = rect(-700, 250, 300, 180);
    raw.workspaces.push({ slot: 'ne', id: 'space-b', label: 'Next', color: '#112233', tiledMonitorKeys: [], windows: [] });
    const sent: Command[] = [];
    const controller = new Controller(async command => {
      sent.push(command);
      return { requestId: command.payload.requestId, modelRevision: raw.modelRevision, ok: true, state: raw };
    });
    controller.receiveState(raw);
    controller.receiveActivity({ sequence: 1, busy: 0, switchingEnabled: 1 });
    let seen = { selected: '', selectedWindow: '' };
    const look = () => { const stop = controller.subscribe(view => { seen = { selected: view.selected, selectedWindow: view.selectedWindow }; }); stop(); return seen; };
    expect(controller.input('east', 'D')).toBe(true);
    expect(look()).toEqual({ selected: 'n', selectedWindow: 'one' });
    controller.input('east', 'D');
    expect(look().selectedWindow).toBe('two');
    controller.input('move-west', 'D');
    const move = sent.at(-1)!;
    expect(move.name).toBe('MoveWorkspaceWindow');
    expect(move.name === 'MoveWorkspaceWindow' && move.payload.placement).toEqual({ monitorKey: 'main', ...rect(-892, 250, 300, 180) });
    await wait();
    controller.input('send-east', 'D');
    const send = sent.at(-1)!;
    expect(send.name === 'MoveWorkspaceWindow' && [send.payload.workspaceId, send.payload.runtimeRecordId]).toEqual(['space-b', 'two']);
    expect(look().selected).toBe('ne');
    await wait();
    controller.input('space-west', 'A');
    expect(look()).toEqual({ selected: 'n', selectedWindow: '' });
    expect(controller.input('jump-west', 'A')).toBe(false);
  } finally {
    for (const [field, descriptor] of previous) {
      if (descriptor) Object.defineProperty(globalThis, field, descriptor);
      else Reflect.deleteProperty(globalThis, field);
    }
  }
});

test('overview input keeps the window-level Back local and applies only on exit or a chosen window', async () => {
  const globals = { document: { activeElement: null }, HTMLButtonElement: class MockButton {}, requestAnimationFrame: () => 1 };
  const previous = Object.entries(globals).map(([field]) => [field, Object.getOwnPropertyDescriptor(globalThis, field)] as const);
  for (const [field, value] of Object.entries(globals)) Object.defineProperty(globalThis, field, { value, configurable: true, writable: true });
  try {
    const raw = { ...state(), draftCount: 1 };
    const sent: Command[] = [];
    const controller = new Controller(async command => {
      sent.push(command);
      return { requestId: command.payload.requestId, modelRevision: raw.modelRevision, ok: false, state: raw, error: { message: 'Apply refused.' } };
    });
    controller.receiveState(raw);
    controller.receiveActivity({ sequence: 1, busy: 0, switchingEnabled: 1 });
    expect(controller.input('confirm', 'E')).toBe(true);
    expect(controller.input('back', 'Q')).toBe(true);
    expect(sent).toHaveLength(0);
    expect(controller.input('back', 'Q')).toBe(true);
    expect(sent.map(command => command.name)).toEqual(['CloseWorkspaceOverview']);
    await wait();
    const unsubscribe = controller.subscribe(view => {
      expect(view.state?.open).toBe(true);
      expect(view.state?.draftCount).toBe(1);
      expect(view.message).toBe('Apply refused.');
    });
    unsubscribe();
    expect(controller.input('confirm', 'Enter')).toBe(true);
    expect(controller.input('confirm', 'E')).toBe(true);
    expect(sent.map(command => command.name)).toEqual(['CloseWorkspaceOverview', 'FocusWorkspaceWindow']);
    await wait();
  } finally {
    for (const [field, descriptor] of previous) {
      if (descriptor) Object.defineProperty(globalThis, field, descriptor);
      else Reflect.deleteProperty(globalThis, field);
    }
  }
});

test('a warm exact-session reuse token attaches the same decoded image with no second decode', async () => {
  const sample = image();
  const cache = new Thumbnails(async () => sample, () => {});
  cache.update(fresh());
  expect(cache.receive(full(1))).toBe(true);
  await wait();
  expect(cache.displayed().get('window-one')).toBe(sample);
  cache.clear(1);
  expect(cache.displayed().size).toBe(0);
  cache.update(fresh(2));
  expect(cache.receive(reuse(1))).toBe(true);
  expect(cache.displayed().size).toBe(0);
  expect(cache.receive(reuse(2))).toBe(true);
  expect(cache.displayed().get('window-one')).toBe(sample);
  expect(cache.stats()).toEqual({ decoded: 1, reused: 1, cached: 1, visible: 1 });
});

test('opening state authorizes only exact warm frames before the first view render', async () => {
  const sample = image();
  const cache = new Thumbnails(async () => sample, () => {});
  const cards = ['window-one', 'window-other', 'window-revoked'];
  cache.update(fresh(1, cards));
  for (const runtimeId of cards) cache.receive(full(1, runtimeId));
  await wait();
  cache.clear(1);
  cache.forget({ runtimeRecordId: 'window-revoked', generation: 1 });
  cache.update(fresh(2, cards), [
    { runtimeRecordId: 'window-one', generation: 1 },
    { runtimeRecordId: 'window-other', generation: 2 },
    { runtimeRecordId: 'window-revoked', generation: 1 }
  ]);
  expect([...cache.displayed()]).toEqual([['window-one', sample]]);
  expect(cache.stats()).toEqual({ decoded: 3, reused: 1, cached: 2, visible: 1 });
  cache.update(fresh(3, cards, 'off'), [{ runtimeRecordId: 'window-one', generation: 1 }]);
  expect(cache.displayed().size).toBe(0);
});

test('full frames and reuse do not revive a revoked generation or cross an Off policy', async () => {
  const cache = new Thumbnails(async () => image(), () => {});
  cache.update(fresh());
  cache.receive(full(1));
  await wait();
  cache.receive(full(1, 'window-one', 1, ''));
  expect(cache.receive(reuse(1))).toBe(false);
  cache.receive(full(1));
  await wait();
  expect(cache.displayed().size).toBe(0);
  cache.receive(full(1, 'window-one', 2));
  await wait();
  expect(cache.displayed().size).toBe(1);
  cache.update(fresh(1, ['window-one'], 'off'));
  cache.update(fresh(2));
  expect(cache.receive(reuse(2, 'window-one', 2))).toBe(false);
});

test('record removal and independent forget clear the parked bytes', async () => {
  const cache = new Thumbnails(async () => image(), () => {});
  cache.update(fresh());
  cache.receive(full(1));
  await wait();
  cache.clear(1);
  expect(cache.forget({ runtimeRecordId: 'window-one', generation: 1 })).toBe(true);
  cache.update(fresh(2));
  expect(cache.receive(reuse(2))).toBe(false);
  cache.receive(full(2, 'window-one', 2));
  await wait();
  cache.update(fresh(2, ['replacement']));
  expect(cache.stats().cached).toBe(0);
  expect(cache.displayed().size).toBe(0);
});

test('late decode does not become a visible or warm frame after close', async () => {
  let finish: (value: HTMLImageElement) => void = () => {};
  const cache = new Thumbnails(() => new Promise(resolve => { finish = resolve; }), () => {});
  cache.update(fresh());
  cache.receive(full(1));
  cache.clear(1);
  cache.update(fresh(2));
  finish(image());
  await wait();
  expect(cache.receive(reuse(2))).toBe(false);
  expect(cache.stats().decoded).toBe(0);
});

test('the warm FIFO does not hide active previews or promote on reuse', async () => {
  const cards = ['window-one', 'window-two', 'window-three'];
  const cache = new Thumbnails(async () => image(), () => {}, 2);
  cache.update(fresh(1, cards));
  cache.receive(full(1, cards[0]));
  cache.receive(full(1, cards[1]));
  await wait();
  cache.receive(reuse(1, cards[0]));
  cache.receive(full(1, cards[2]));
  await wait();
  expect(cache.stats().cached).toBe(2);
  expect(cache.stats().visible).toBe(3);
  cache.clear(1);
  cache.update(fresh(2, cards));
  expect(cache.receive(reuse(2, cards[0]))).toBe(false);
  expect(cache.receive(reuse(2, cards[1]))).toBe(true);
  expect(cache.receive(reuse(2, cards[2]))).toBe(true);
});

test('the image channel rejects external URLs, unexpected fields and oversized decoded images', async () => {
  const cache = new Thumbnails(async () => image(1840, 740), () => {});
  cache.update(fresh());
  expect(cache.receive(full(1, 'window-one', 1, 'https://unsafe.example/image.jpg'))).toBe(false);
  expect(cache.receive({ ...full(1), reuse: true })).toBe(false);
  expect(cache.receive(full(1))).toBe(true);
  await wait();
  expect(cache.stats().cached).toBe(0);
  expect(cache.displayed().size).toBe(0);
});
