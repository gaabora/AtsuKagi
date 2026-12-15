import { expect, test } from 'bun:test';
import { autoTileRoot, tileArea, tileFrames } from './tile-layout';

const monitor = { key: 'm', left: 0, top: 0, width: 1000, height: 800, workLeft: 0, workTop: 0, workWidth: 1000, workHeight: 800 };

test('quick tiling arranges windows in halves without overlap', () => {
  expect(autoTileRoot([])).toBe('');
  expect(autoTileRoot(['a'])).toEqual({ windowId: 'a' });
  for (const count of [2, 3, 4]) {
    const ids = ['a', 'b', 'c', 'd'].slice(0, count);
    const frames = tileFrames(autoTileRoot(ids), tileArea(monitor));
    expect([...frames.keys()].sort()).toEqual(ids);
    const area = [...frames.values()].reduce((sum, frame) => sum + frame.width * frame.height, 0);
    expect(area).toBe(1000 * 800);
  }
  const three = tileFrames(autoTileRoot(['a', 'b', 'c']), tileArea(monitor));
  expect(three.get('a')).toEqual({ left: 0, top: 0, width: 500, height: 800 });
});