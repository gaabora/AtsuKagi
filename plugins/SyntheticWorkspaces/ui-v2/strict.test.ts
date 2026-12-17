import { expect, test } from 'bun:test';
import { Controller, neighborSlot, snapStep } from './controller';
import { fixtureOptions, makeFixture } from './dev-fixture';
import type { Monitor, Rect } from './geometry';
import { parseSnapshot } from './protocol';
import { addToStrict, evenSeam, moveSeam, resizeTiled, strictDock, strictHit } from './strict-tiles';
import { hasTile, tileArea, tileFrames, type TileNode } from './tile-layout';

const rect = (left: number, top: number, width: number, height: number): Rect => ({ left, top, width, height });
const monitor: Monitor = { key: 'main', ...rect(0, 0, 1000, 600), workLeft: 0, workTop: 0, workWidth: 1000, workHeight: 600 };
const area = rect(0, 0, 1000, 600);
const cell = rect(0, 0, 500, 300);
const leaf = (windowId: string): TileNode => ({ windowId });
// Three columns: a | b | c at 300, 600.
const columns: TileNode = { axis: 'x', share: 300, first: leaf('a'), second: { axis: 'x', share: 429, first: leaf('b'), second: leaf('c') } };
const left = (root: TileNode | '', id: string) => tileFrames(root, area).get(id)!.left;

test('a divider keeps the other dividers in place and pushes them only at the minimum size', () => {
  const moved = moveSeam(columns, area, '', 200)!;
  expect(left(moved, 'b')).toBe(200);
  expect(left(moved, 'c')).toBe(600);
  const pushed = moveSeam(columns, area, '', 700)!;
  expect(left(pushed, 'b')).toBe(680);
  expect(left(pushed, 'c')).toBe(840);
  // A pushed divider stays pushed when the first one moves back.
  expect(left(moveSeam(pushed, area, '', 300)!, 'c')).toBe(840);
});

test('a double-click on a divider gives both sides the same size', () => {
  const even = evenSeam({ axis: 'x', share: 200, first: leaf('a'), second: leaf('b') }, area, '')!;
  expect(tileFrames(even, area).get('a')!.width).toBe(500);
});

test('resizing a tiled window moves the divider next to the edge that moved', () => {
  const resized = resizeTiled(columns, area, 'b', rect(300, 0, 400, 600))!;
  expect(left(resized, 'b')).toBe(300);
  expect(left(resized, 'c')).toBe(700);
  const wider = resizeTiled(columns, area, 'b', rect(250, 0, 350, 600))!;
  expect(left(wider, 'b')).toBe(250);
  expect(left(wider, 'a')).toBe(0);
});

test('the frame wins over a seam, and a seam wins over a tile edge', () => {
  expect(strictHit(columns, monitor, cell, { x: 3, y: 150 })).toEqual({ kind: 'frame', edge: 'left' });
  expect(strictHit(columns, monitor, cell, { x: 152, y: 150 })).toEqual({ kind: 'seam', path: '' });
  expect(strictHit(columns, monitor, cell, { x: 165, y: 150 })).toEqual({ kind: 'tile', targetId: 'b', edge: 'left' });
  expect(strictHit(columns, monitor, cell, { x: 225, y: 150 })).toEqual({ kind: 'tile', targetId: 'b', edge: 'center' });
  expect(strictHit('', monitor, cell, { x: 225, y: 150 })).toEqual({ kind: 'empty' });
});

test('a drop on the frame, a seam, a tile edge or a tile middle builds the expected tree', () => {
  const framed = strictDock(columns, 'd', { kind: 'frame', edge: 'top' }, area) as TileNode;
  expect(tileFrames(framed, area).get('d')).toEqual(rect(0, 0, 1000, 199));
  const seamed = strictDock(columns, 'd', { kind: 'seam', path: '' }, area)!;
  expect(tileFrames(seamed, area).get('d')!.left).toBe(200);
  const edged = strictDock(columns, 'd', { kind: 'tile', targetId: 'c', edge: 'bottom' }, area)!;
  expect(tileFrames(edged, area).get('d')).toEqual(rect(600, 300, 400, 300));
  // A tiled window swaps with the target. Its old tile does not close.
  const swapped = strictDock(columns, 'a', { kind: 'tile', targetId: 'c', edge: 'center' }, area)!;
  expect(left(swapped, 'a')).toBe(600);
  expect(left(swapped, 'c')).toBe(0);
  // A tiled window that docks on an edge leaves its old tile, and the others take its place.
  const docked = strictDock(columns, 'a', { kind: 'tile', targetId: 'c', edge: 'right' }, area)!;
  expect(tileFrames(docked, area).has('a') && left(docked, 'b')).toBe(0);
});

test('new windows split the largest tile along its longer side', () => {
  const root = addToStrict('', ['a', 'b', 'c'], area);
  const frames = tileFrames(root, area);
  // Two tiles of the same size: the first one splits.
  expect(frames.get('a')).toEqual(rect(0, 0, 500, 300));
  expect(frames.get('b')).toEqual(rect(500, 0, 500, 600));
  expect(frames.get('c')).toEqual(rect(0, 300, 500, 300));
});

test('the tile badge goes from tiles to strict tiles, and strict tiles refuse a floating window', async () => {
  const sample = makeFixture(fixtureOptions(new URL('http://127.0.0.1/?tiles=on')));
  const previous = Object.getOwnPropertyDescriptor(globalThis, 'requestAnimationFrame');
  Object.defineProperty(globalThis, 'requestAnimationFrame', { configurable: true, value: () => 1 });
  try {
    const controller = new Controller(async command => sample.model(command));
    const space = () => parseSnapshot(sample.state)!.spaces.find(item => item.id === 'preview-e')!;
    controller.receiveState(sample.state);
    controller.receiveActivity({ sequence: 1, busy: 0, switchingEnabled: 1 });
    expect(controller.tilingMode(space())).toBe('tiles');
    const before = tileFrames(space().tilePreview!.root, tileArea(sample.state.previewMonitor)).size;
    controller.quickTiling('preview-e');
    await Promise.resolve();
    controller.receiveState(sample.state);
    expect(controller.tilingMode(space())).toBe('strict');
    // Every card of the workspace that can take a tile is in a tile now.
    const placeable = space().cards.filter(card => card.canPlace && card.canResize).map(card => card.id);
    expect(placeable.every(id => hasTile(space().tilePreview!.root, id))).toBe(true);
    expect(tileFrames(space().tilePreview!.root, tileArea(sample.state.previewMonitor)).size).toBeGreaterThanOrEqual(before);
    const monitor = sample.state.previewMonitor;
    const outsider = sample.state.workspaces.find(item => item.id !== 'preview-e' && item.windows.some(card => card.canPlace && card.canResize))!;
    const moving = outsider.windows.find(card => card.canPlace && card.canResize)!;
    const reply = sample.model({ name: 'StageWorkspaceLayout', payload: { requestId: 'float', overviewSessionId: sample.state.overviewSessionId, basedOnRevision: sample.state.commandRevision,
      monitorKey: monitor.key, updates: [{ workspaceId: 'preview-e', enabled: true, root: space().tilePreview!.root }],
      move: { runtimeRecordId: moving.runtimeRecordId, workspaceId: 'preview-e', placement: { monitorKey: monitor.key, left: 100, top: 100, width: 400, height: 300 } } } });
    expect(reply.ok).toBe(false);
    controller.receiveState(sample.state);
    controller.quickTiling('preview-e');
    await Promise.resolve();
    controller.receiveState(sample.state);
    expect(controller.tilingMode(space())).toBe('freeform');
  } finally {
    if (previous) Object.defineProperty(globalThis, 'requestAnimationFrame', previous);
    else Reflect.deleteProperty(globalThis, 'requestAnimationFrame');
  }
});
test('a docked window keeps about its own size, so a narrow tall window stays narrow', () => {
  const tall = { width: 220, height: 560 };
  const framed = strictDock(columns, 'd', { kind: 'frame', edge: 'left' }, area, tall)!;
  expect(tileFrames(framed, area).get('d')).toEqual(rect(0, 0, 220, 600));
  // The middle of a wide tile splits side by side for a narrow window, one above the other for a wide low window.
  const wide: TileNode = { axis: 'y', share: 500, first: leaf('a'), second: leaf('b') };
  expect(tileFrames(strictDock(wide, 'd', { kind: 'tile', targetId: 'a', edge: 'center' }, area, tall)!, area).get('d')).toEqual(rect(780, 0, 220, 300));
  const low = strictDock({ windowId: 'a' }, 'd', { kind: 'tile', targetId: 'a', edge: 'center' }, area, { width: 900, height: 150 })!;
  expect(tileFrames(low, area).get('d')).toEqual(rect(0, 450, 1000, 150));
  // A seam opens around the window: both sides give up space.
  const seamed = tileFrames(strictDock(columns, 'd', { kind: 'seam', path: '' }, area, tall)!, area);
  expect(seamed.get('d')).toEqual(rect(190, 0, 220, 600));
  expect(seamed.get('b')!.left).toBe(410);
  // A window larger than the space keeps the other side usable.
  expect(tileFrames(strictDock({ windowId: 'a' }, 'd', { kind: 'tile', targetId: 'a', edge: 'right' }, area, { width: 990, height: 600 })!, area).get('a')!.width).toBe(334);
});

test('strict tiles for all windows use the size of each window', () => {
  const sizes = new Map([['a', { width: 1000, height: 600 }], ['b', { width: 250, height: 600 }]]);
  const frames = tileFrames(addToStrict('', ['a', 'b'], area, sizes), area);
  expect(frames.get('b')).toEqual(rect(750, 0, 250, 600));
});
test('a divider pushes an outer divider on the same axis when its own group is full', () => {
  // [a | b] | c with dividers at 400 and 600. Moving the a|b divider to 700 pushes the outer one until c has its minimum: 840.
  const nested: TileNode = { axis: 'x', share: 600, first: { axis: 'x', share: 667, first: leaf('a'), second: leaf('b') }, second: leaf('c') };
  const pushed = moveSeam(nested, area, '0', 700)!;
  const frames = tileFrames(pushed, area);
  expect(frames.get('b')).toEqual(rect(680, 0, 160, 600));
  expect(frames.get('c')!.left).toBe(840);
  // The other way the inner divider pushes nothing it does not touch.
  expect(left(moveSeam(nested, area, '0', 200)!, 'c')).toBe(600);
});

test('a group that makes room for a docked window keeps its proportions', () => {
  const pair: TileNode = { axis: 'x', share: 500, first: leaf('a'), second: leaf('b') };
  const docked = tileFrames(strictDock(pair, 'd', { kind: 'frame', edge: 'right' }, area, { width: 400, height: 600 })!, area);
  expect(docked.get('d')).toEqual(rect(600, 0, 400, 600));
  expect(docked.get('a')!.width).toBe(300);
  expect(docked.get('b')).toEqual(rect(300, 0, 300, 600));
});

test('Shift+WASD stops at halves, quarters and eighths of the work area, at the window edges on them and in the middle', () => {
  // Work area 0..1000, window 300 wide at 40: the stops east are 75 (right edge on 3/8), 125 (left edge on 1/8) and 200 (right edge on the half).
  // A stop closer than 1/24 of the work area (about 42) is skipped.
  expect(snapStep(40, 300, 0, 1000, 1)).toBe(125);
  expect(snapStep(75, 300, 0, 1000, 1)).toBe(125);
  expect(snapStep(125, 300, 0, 1000, 1)).toBe(200);
  expect(snapStep(325, 300, 0, 1000, 1)).toBe(375);
  expect(snapStep(375, 300, 0, 1000, 1)).toBe(450);
  // The last stop puts the window on the edge, and a window on the edge stays.
  expect(snapStep(600, 300, 0, 1000, 1)).toBe(700);
  expect(snapStep(700, 300, 0, 1000, 1)).toBe(700);
  expect(snapStep(130, 300, 0, 1000, -1)).toBe(75);
  expect(snapStep(75, 300, 0, 1000, -1)).toBe(0);
});

test('Shift+Alt+WASD gives the window a new tile in a workspace with strict tiles', async () => {
  const sample = makeFixture(fixtureOptions(new URL('http://127.0.0.1/?tiles=on')));
  const globals = { document: { activeElement: null }, HTMLButtonElement: class MockButton {}, requestAnimationFrame: () => 1 };
  const saved = Object.entries(globals).map(([field]) => [field, Object.getOwnPropertyDescriptor(globalThis, field)] as const);
  for (const [field, value] of Object.entries(globals)) Object.defineProperty(globalThis, field, { value, configurable: true, writable: true });
  try {
    const sent: string[] = [];
    const controller = new Controller(async command => { sent.push(command.name); return sample.model(command); });
    const space = () => parseSnapshot(sample.state)!.spaces.find(item => item.id === 'preview-e')!;
    controller.receiveState(sample.state);
    controller.receiveActivity({ sequence: 1, busy: 0, switchingEnabled: 1 });
    controller.quickTiling('preview-e');
    await Promise.resolve();
    controller.receiveState(sample.state);
    expect(controller.tilingMode(space())).toBe('strict');
    const target = space();
    const directions = ['north', 'south', 'west', 'east'] as const;
    let found: { slot: string; card: string; direction: typeof directions[number] } | undefined;
    for (const from of parseSnapshot(sample.state)!.spaces) {
      if (from.id === target.id || from.tilePreview) continue;
      const card = from.cards.find(item => item.canPlace && item.canResize && !item.maximized);
      if (!card) continue;
      for (const direction of directions) {
        const once = neighborSlot(from.slot, direction);
        const twice = neighborSlot(once, direction);
        if (once === target.slot || (once === 'cc' && twice === target.slot)) found ??= { slot: from.slot, card: card.id, direction };
      }
    }
    expect(found).toBeDefined();
    const internal = controller as unknown as { selected: string; selectedWindow: string };
    internal.selected = found!.slot;
    internal.selectedWindow = found!.card;
    controller.input(('send-' + found!.direction) as never, 'D');
    await Promise.resolve();
    expect(sent.at(-1)).toBe('StageWorkspaceLayout');
    controller.receiveState(sample.state);
    expect(hasTile(space().tilePreview!.root, found!.card)).toBe(true);
  } finally {
    for (const [field, descriptor] of saved) {
      if (descriptor) Object.defineProperty(globalThis, field, descriptor);
      else Reflect.deleteProperty(globalThis, field);
    }
  }
});