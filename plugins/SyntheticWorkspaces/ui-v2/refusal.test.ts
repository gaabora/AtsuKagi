import { expect, test } from 'bun:test';
import { isUnavailableCard, moveBlock, paintOrder, refusalCode, resizeBlock, resizeCursor } from './controller';
import type { WindowCard } from './protocol';

test('a UI refusal leaves only a fixed code, never the message text', () => {
  expect(refusalCode('A window does not fit in the tile.')).toBe('tile-too-small');
  expect(refusalCode('This tile cannot be split again.')).toBe('tile-split-limit');
  expect(refusalCode('Drop the window in a tile or a reachable freeform position.')).toBe('no-drop-target');
  expect(refusalCode('The window action is unavailable.')).toBe('action-unavailable');
  expect(refusalCode('C:\\Private\\file.txt')).toBe('other');
});

const card = (fields: Partial<WindowCard>) => ({ canPlace: true, canResize: true, ...fields }) as WindowCard;

test('a card that cannot be resized gets a short reason with a fixed code', () => {
  expect(resizeBlock(card({}), true)).toBe('');
  const hung = resizeBlock(card({ notResponding: true, canPlace: false, canResize: false }), true);
  expect(hung).toContain('does not allow');
  expect(resizeBlock(card({ notResponding: true }), true)).toBe('');
  const tiled = resizeBlock(card({}), false);
  expect(tiled).toContain('divider');
  expect(resizeBlock(card({ canResize: false }), true)).toContain('does not allow');
  for (const reason of [hung, tiled]) expect(refusalCode(reason)).toBe('resize-blocked');
});

test('the resize cursor shows the edge or the corner that moves', () => {
  expect(resizeCursor({ horizontal: 'left', vertical: 'top' })).toBe('nwse-resize');
  expect(resizeCursor({ horizontal: 'right', vertical: 'bottom' })).toBe('nwse-resize');
  expect(resizeCursor({ horizontal: 'right', vertical: 'top' })).toBe('nesw-resize');
  expect(resizeCursor({ horizontal: 'left', vertical: null })).toBe('ew-resize');
  expect(resizeCursor({ horizontal: null, vertical: 'bottom' })).toBe('ns-resize');
});
test('a card that cannot move says why, and each reason has its own code', () => {
  expect(moveBlock(card({}))).toBe('');
  expect(moveBlock(card({ notResponding: true }))).toBe('');
  expect(refusalCode(moveBlock(card({ canPlace: false })))).toBe('move-blocked');
  expect(refusalCode('This workspace uses a fixed layout. Drop the window on another workspace.')).toBe('fixed-layout');
  expect(refusalCode('A maximized window stays maximized. Drop it on a tile or on another workspace.')).toBe('maximized-same-workspace');
});
test('a window that Haribol cannot move shows only its outline on the map', () => {
  expect(isUnavailableCard(card({ unsupported: true }))).toBe(true);
  expect(isUnavailableCard(card({ notResponding: true, canPlace: false }))).toBe(true);
  expect(isUnavailableCard(card({ notResponding: true }))).toBe(false);
  expect(isUnavailableCard(card({ canPlace: false }))).toBe(true);
  expect(isUnavailableCard(card({}))).toBe(false);
});
test('an outline-only card is drawn below all other cards', () => {
  const cards = [card({ id: 'top' }), card({ id: 'hung', canPlace: false }), card({ id: 'next' })];
  expect(paintOrder(cards).map(item => item.id)).toEqual(['hung', 'top', 'next']);
});
