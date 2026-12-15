import { expect, test } from 'bun:test';
import { refusalCode } from './controller';

test('a UI refusal leaves only a fixed code, never the message text', () => {
  expect(refusalCode('A window does not fit in the tile.')).toBe('tile-too-small');
  expect(refusalCode('This tile cannot be split again.')).toBe('tile-split-limit');
  expect(refusalCode('Drop the window in a tile or a reachable freeform position.')).toBe('no-drop-target');
  expect(refusalCode('The window action is unavailable.')).toBe('action-unavailable');
  expect(refusalCode('C:\\Private\\file.txt')).toBe('other');
});
