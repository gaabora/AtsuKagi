import { project, type Monitor, type Point, type Rect } from './geometry';

export type TileNode = { windowId: string } | { axis: 'x' | 'y'; share: number; first: TileNode; second: TileNode };
export type TileRoot = TileNode | '';
export type TileEdge = 'left' | 'right' | 'top' | 'bottom' | 'center';
export type TileDivider = { path: string; axis: 'x' | 'y'; bounds: Rect; share: number };
export type TileHit = { targetId: string; edge: TileEdge };

export function tileArea(monitor: Monitor): Rect {
  return { left: monitor.workLeft, top: monitor.workTop, width: monitor.workWidth, height: monitor.workHeight };
}

function walk(node: TileNode, bounds: Rect, path: string, window: (id: string, frame: Rect) => void, divider?: (part: TileDivider) => void) {
  if ('windowId' in node) { window(node.windowId, bounds); return; }
  divider?.({ path, axis: node.axis, bounds, share: node.share });
  const horizontal = node.axis === 'x';
  const length = horizontal ? bounds.width : bounds.height;
  const firstLength = Math.floor(length * node.share / 1000);
  const first = horizontal ? { ...bounds, width: firstLength } : { ...bounds, height: firstLength };
  const second = horizontal ? { ...bounds, left: bounds.left + firstLength, width: length - firstLength }
    : { ...bounds, top: bounds.top + firstLength, height: length - firstLength };
  walk(node.first, first, path + '0', window, divider);
  walk(node.second, second, path + '1', window, divider);
}

export function tileFrames(root: TileRoot, area: Rect) {
  const frames = new Map<string, Rect>();
  if (root) walk(root, area, '', (id, frame) => { frames.set(id, frame); });
  return frames;
}

export function tileDividers(root: TileRoot, area: Rect) {
  const dividers: TileDivider[] = [];
  if (root) walk(root, area, '', () => {}, part => dividers.push(part));
  return dividers;
}

export function hasTile(root: TileRoot, windowId: string): boolean {
  return !!root && ('windowId' in root ? root.windowId === windowId : hasTile(root.first, windowId) || hasTile(root.second, windowId));
}

export function removeTile(root: TileRoot, windowId: string): TileRoot {
  if (!root || ('windowId' in root)) return root && root.windowId !== windowId ? root : '';
  const first = removeTile(root.first, windowId);
  const second = removeTile(root.second, windowId);
  return first && second ? (first === root.first && second === root.second ? root : { ...root, first, second }) : first || second;
}

function replaceLeaf(root: TileNode, replace: (leaf: { windowId: string }) => TileNode): TileNode {
  if ('windowId' in root) return replace(root);
  const first = replaceLeaf(root.first, replace);
  const second = replaceLeaf(root.second, replace);
  return first === root.first && second === root.second ? root : { ...root, first, second };
}

export function dockTile(root: TileRoot, windowId: string, targetId: string, edge: TileEdge): TileRoot | null {
  if (!windowId) return null;
  if (!root) return targetId ? null : { windowId };
  if (!hasTile(root, targetId)) return null;
  if (windowId === targetId) return root;
  if (edge === 'center') {
    if (!hasTile(root, windowId)) return null;
    return replaceLeaf(root, leaf => leaf.windowId === targetId ? { windowId } : leaf.windowId === windowId ? { windowId: targetId } : leaf);
  }
  const withoutMoving = removeTile(root, windowId);
  if (!withoutMoving) return null;
  const before = edge === 'left' || edge === 'top';
  const axis = edge === 'left' || edge === 'right' ? 'x' : 'y';
  const incoming = { windowId };
  return replaceLeaf(withoutMoving, leaf => leaf.windowId === targetId ? { axis, share: 500, first: before ? incoming : leaf, second: before ? leaf : incoming } : leaf);
}

// Arrange windows in halves: the first half on the left or top, the rest beside it, and so on. The order of ids is the order of the tiles.
export function autoTileRoot(ids: string[], axis: 'x' | 'y' = 'x'): TileRoot {
  if (!ids.length) return '';
  if (ids.length === 1) return { windowId: ids[0] };
  const half = Math.floor(ids.length / 2);
  const next = axis === 'x' ? 'y' : 'x';
  return { axis, share: 500, first: autoTileRoot(ids.slice(0, half), next) as TileNode, second: autoTileRoot(ids.slice(half), next) as TileNode };
}

export function changeTileShare(root: TileRoot, path: string, share: number): TileRoot | null {
  if (!root || 'windowId' in root || !Number.isInteger(share) || share < 1 || share > 999 || !/^[01]*$/.test(path)) return null;
  if (!path) return share === root.share ? root : { ...root, share };
  const key = path[0] === '0' ? 'first' : 'second';
  const child = changeTileShare(root[key], path.slice(1), share);
  return child ? { ...root, [key]: child } : null;
}

const contains = (frame: Rect, pointer: Point, margin = 0) => pointer.x >= frame.left - margin && pointer.x < frame.left + frame.width + margin &&
  pointer.y >= frame.top - margin && pointer.y < frame.top + frame.height + margin;

export function tileHit(root: TileRoot, monitor: Monitor, cell: Rect, pointer: Point, movingId: string, previous?: TileHit): TileHit | null {
  const work = tileArea(monitor);
  if (!contains(project(work, monitor, cell), pointer)) return null;
  if (!root) return { targetId: '', edge: 'center' };
  const frames = tileFrames(root, work);
  if (previous?.targetId) {
    const prior = frames.get(previous.targetId);
    if (prior) {
      const bounds = project(prior, monitor, cell);
      if (!contains(bounds, pointer) && contains(bounds, pointer, Math.min(5, bounds.width / 10, bounds.height / 10))) return previous;
    }
  }
  for (const [targetId, frame] of frames) {
    const bounds = project(frame, monitor, cell);
    if (!contains(bounds, pointer)) continue;
    if (movingId === targetId) return { targetId, edge: 'center' };
    const across = (pointer.x - bounds.left) / bounds.width;
    const down = (pointer.y - bounds.top) / bounds.height;
    const distances: [TileEdge, number][] = [['left', across], ['right', 1 - across], ['top', down], ['bottom', 1 - down]];
    distances.sort((first, second) => first[1] - second[1]);
    return { targetId, edge: distances[0][1] > .24 ? 'center' : distances[0][0] };
  }
  return null;
}

export function parseTileRoot(value: unknown, readId: (value: unknown) => string): TileRoot | null {
  if (value === '') return '';
  const ids = new Set<string>();
  function read(node: unknown, depth: number): TileNode | null {
    if (!node || typeof node !== 'object' || Array.isArray(node) || depth > 16 || ids.size >= 32) return null;
    const raw = node as Record<string, unknown>;
    if (Object.keys(raw).length === 1) {
      const windowId = readId(raw.windowId);
      if (!windowId || ids.has(windowId)) return null;
      ids.add(windowId);
      return { windowId };
    }
    if (Object.keys(raw).length !== 4 || (raw.axis !== 'x' && raw.axis !== 'y') || typeof raw.share !== 'number' || !Number.isInteger(raw.share) || raw.share < 1 || raw.share > 999) return null;
    const first = read(raw.first, depth + 1);
    const second = first && read(raw.second, depth + 1);
    return first && second ? { axis: raw.axis, share: raw.share, first, second } : null;
  }
  return read(value, 0);
}
