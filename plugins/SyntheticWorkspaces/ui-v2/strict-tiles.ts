// Strict tiles: every window of the workspace is in a tile. The drop rules, sizes and timings follow the documented behavior of the Trellis layout engine (DanFessler/trellis). No Trellis code is used.
import { project, type Monitor, type Point, type Rect } from './geometry';
import { hasTile, removeTile, tileArea, tileFrames, type TileEdge, type TileNode, type TileRoot } from './tile-layout';

// A tile is at least this large. The host uses the same minimum for a tile frame.
export const minTileWidth = 160;
export const minTileHeight = 64;
// The outer part of a tile that splits it on a drop, as a fraction of the tile size.
export const edgeBand = .28;
// A drop target must stay the same for this time before the preview changes, so a fast sweep does not flicker.
export const settleMs = 150;
// Distance in overview pixels from a divider or from the work area edge that selects a seam or the frame.
export const seamDistance = 6;
export const frameDistance = 8;

export type Size = { width: number; height: number };
// A docked window takes about its own size along the split axis, but at most this part of the space it splits, so the other side stays usable.
export const maxIncomingPart = 2 / 3;

export type StrictHit =
  | { kind: 'tile'; targetId: string; edge: TileEdge }
  | { kind: 'seam'; path: string }
  | { kind: 'frame'; edge: Exclude<TileEdge, 'center'> }
  | { kind: 'empty' };

type Axis = 'x' | 'y';
const start = (bounds: Rect, axis: Axis) => axis === 'x' ? bounds.left : bounds.top;
const length = (bounds: Rect, axis: Axis) => axis === 'x' ? bounds.width : bounds.height;
const clamp = (value: number, lower: number, upper: number) => Math.min(upper, Math.max(lower, value));

function split(bounds: Rect, axis: Axis, share: number): [Rect, Rect] {
  const extent = length(bounds, axis);
  const firstLength = Math.floor(extent * share / 1000);
  return axis === 'x'
    ? [{ ...bounds, width: firstLength }, { ...bounds, left: bounds.left + firstLength, width: extent - firstLength }]
    : [{ ...bounds, height: firstLength }, { ...bounds, top: bounds.top + firstLength, height: extent - firstLength }];
}

// The share that puts the divider at an absolute position. The tile walk rounds down, so round up here.
function shareFor(bounds: Rect, axis: Axis, position: number) {
  const extent = length(bounds, axis);
  return extent > 0 ? clamp(Math.ceil(1000 * (position - start(bounds, axis)) / extent), 1, 999) : 500;
}

// The smallest size of a subtree along an axis.
export function minExtent(node: TileNode, axis: Axis): number {
  if ('windowId' in node) return axis === 'x' ? minTileWidth : minTileHeight;
  const first = minExtent(node.first, axis);
  const second = minExtent(node.second, axis);
  return node.axis === axis ? first + second : Math.max(first, second);
}

// Give a subtree new bounds. Each divider keeps its absolute position when it can. A divider that would make a tile too small moves just enough: it is pushed.
export function relayout(node: TileNode, before: Rect, after: Rect): TileNode {
  if ('windowId' in node) return node;
  const axis = node.axis;
  const oldPosition = start(before, axis) + Math.floor(length(before, axis) * node.share / 1000);
  const lower = start(after, axis) + minExtent(node.first, axis);
  const upper = start(after, axis) + length(after, axis) - minExtent(node.second, axis);
  const sameSpan = start(before, axis) === start(after, axis) && length(before, axis) === length(after, axis);
  // Along the other axis the bounds do not move this divider, so keep its share.
  const keepsShare = sameSpan || (axis === 'x' ? before.left === after.left && before.width === after.width : before.top === after.top && before.height === after.height);
  const share = keepsShare ? node.share : lower <= upper ? shareFor(after, axis, clamp(oldPosition, lower, upper)) : node.share;
  const [oldFirst, oldSecond] = split(before, axis, node.share);
  const [newFirst, newSecond] = split(after, axis, share);
  const first = relayout(node.first, oldFirst, newFirst);
  const second = relayout(node.second, oldSecond, newSecond);
  return share === node.share && first === node.first && second === node.second ? node : { ...node, share, first, second };
}

function nodeAt(root: TileNode, area: Rect, path: string): { node: TileNode; bounds: Rect } | null {
  let node: TileNode = root;
  let bounds = area;
  for (const step of path) {
    if ('windowId' in node) return null;
    const parts = split(bounds, node.axis, node.share);
    bounds = step === '0' ? parts[0] : parts[1];
    node = step === '0' ? node.first : node.second;
  }
  return { node, bounds };
}

function replaceAt(root: TileNode, path: string, next: TileNode): TileNode {
  if (!path) return next;
  if ('windowId' in root) return root;
  return path[0] === '0' ? { ...root, first: replaceAt(root.first, path.slice(1), next) } : { ...root, second: replaceAt(root.second, path.slice(1), next) };
}

// Move the divider at a path to an absolute position. It stops where a tile on either side reaches its minimum size; the dividers beyond it are pushed.
export function moveSeam(root: TileRoot, area: Rect, path: string, position: number): TileRoot | null {
  if (!root || !/^[01]*$/.test(path)) return null;
  let found = nodeAt(root, area, path);
  if (!found || 'windowId' in found.node) return null;
  const axis = found.node.axis;
  // Past the edge of its own group, the divider pushes the nearest outer divider on the same axis, as far as that one can go.
  const lowerAt = (item: { node: TileNode; bounds: Rect }) => start(item.bounds, axis) + minExtent((item.node as Extract<TileNode, { axis: string }>).first, axis);
  const upperAt = (item: { node: TileNode; bounds: Rect }) => start(item.bounds, axis) + length(item.bounds, axis) - minExtent((item.node as Extract<TileNode, { axis: string }>).second, axis);
  const outward = position > upperAt(found) ? '0' : position < lowerAt(found) ? '1' : '';
  if (outward) {
    for (let depth = path.length - 1; depth >= 0; depth -= 1) {
      const outer = nodeAt(root, area, path.slice(0, depth));
      if (!outer || 'windowId' in outer.node || outer.node.axis !== axis || path[depth] !== outward) continue;
      const [outerFirst] = split(outer.bounds, axis, outer.node.share);
      const current = start(outerFirst, axis) + length(outerFirst, axis);
      const inner = found.node as Extract<TileNode, { axis: string }>;
      const target = outward === '0' ? Math.max(current, position + minExtent(inner.second, axis)) : Math.min(current, position - minExtent(inner.first, axis));
      const pushed = target === current ? root : moveSeam(root, area, path.slice(0, depth), target);
      if (pushed) root = pushed;
      break;
    }
    found = nodeAt(root, area, path);
    if (!found || 'windowId' in found.node) return null;
  }
  const { node, bounds } = found as { node: Extract<TileNode, { axis: string }>; bounds: Rect };
  const lower = start(bounds, axis) + minExtent(node.first, axis);
  const upper = start(bounds, axis) + length(bounds, axis) - minExtent(node.second, axis);
  if (lower > upper) return null;
  const share = shareFor(bounds, axis, clamp(Math.round(position), lower, upper));
  const [oldFirst, oldSecond] = split(bounds, axis, node.share);
  const [newFirst, newSecond] = split(bounds, axis, share);
  return replaceAt(root, path, { ...node, share, first: relayout(node.first, oldFirst, newFirst), second: relayout(node.second, oldSecond, newSecond) });
}

// Double-click on a divider gives both sides the same size.
export function evenSeam(root: TileRoot, area: Rect, path: string): TileRoot | null {
  if (!root) return null;
  const found = nodeAt(root, area, path);
  if (!found || 'windowId' in found.node) return null;
  return moveSeam(root, area, path, start(found.bounds, found.node.axis) + length(found.bounds, found.node.axis) / 2);
}

// A resize of a tiled window moves the dividers next to the edges that moved.
export function resizeTiled(root: TileRoot, area: Rect, windowId: string, frame: Rect): TileRoot | null {
  if (!root || !hasTile(root, windowId)) return null;
  let next: TileRoot = root;
  // `child` is the side of the divider that holds the window: its left or top edge is a divider where it is the second child.
  const edges: { axis: Axis; child: '0' | '1'; position: number }[] = [
    { axis: 'x', child: '1', position: frame.left }, { axis: 'x', child: '0', position: frame.left + frame.width },
    { axis: 'y', child: '1', position: frame.top }, { axis: 'y', child: '0', position: frame.top + frame.height }];
  for (const edge of edges) {
    if (!next) return null;
    // The divider for an edge is the nearest parent on that axis with the window on the matching side.
    let found: string | null = null;
    let node: TileNode = next;
    let path = '';
    while (!('windowId' in node)) {
      const child = hasTile(node.first, windowId) ? '0' : '1';
      if (node.axis === edge.axis && child === edge.child) found = path;
      path += child;
      node = child === '0' ? node.first : node.second;
    }
    if (found === null) continue;
    const current = nodeAt(next, area, found);
    if (!current || 'windowId' in current.node) continue;
    const [first] = split(current.bounds, edge.axis, current.node.share);
    if (Math.abs(start(first, edge.axis) + length(first, edge.axis) - edge.position) < 1) continue;
    next = moveSeam(next, area, found, edge.position);
  }
  return next;
}

const contains = (frame: Rect, pointer: Point) => pointer.x >= frame.left && pointer.x < frame.left + frame.width && pointer.y >= frame.top && pointer.y < frame.top + frame.height;

// Find the drop target under the pointer. The tree must not contain the moving window: the source tile closes as soon as the drag reaches a target.
// Precedence: the outer frame, then a seam between tiles, then the edge or middle of a tile.
export function strictHit(root: TileRoot, monitor: Monitor, cell: Rect, pointer: Point): StrictHit | null {
  const work = tileArea(monitor);
  const view = project(work, monitor, cell);
  if (!contains(view, pointer)) return null;
  if (!root) return { kind: 'empty' };
  const near: [Exclude<TileEdge, 'center'>, number][] = [['left', pointer.x - view.left], ['right', view.left + view.width - pointer.x],
    ['top', pointer.y - view.top], ['bottom', view.top + view.height - pointer.y]];
  near.sort((first, second) => first[1] - second[1]);
  if (near[0][1] <= frameDistance) return { kind: 'frame', edge: near[0][0] };
  let seam: { path: string; distance: number } | null = null;
  const tiles: { id: string; bounds: Rect }[] = [];
  const walk = (node: TileNode, bounds: Rect, path: string) => {
    if ('windowId' in node) { tiles.push({ id: node.windowId, bounds: project(bounds, monitor, cell) }); return; }
    const [first, second] = split(bounds, node.axis, node.share);
    const line = project(second, monitor, cell);
    const span = project(bounds, monitor, cell);
    const distance = node.axis === 'x' ? Math.abs(pointer.x - line.left) : Math.abs(pointer.y - line.top);
    const inside = node.axis === 'x' ? pointer.y >= span.top && pointer.y < span.top + span.height : pointer.x >= span.left && pointer.x < span.left + span.width;
    if (inside && distance <= seamDistance && (!seam || distance < seam.distance)) seam = { path, distance };
    walk(node.first, first, path + '0');
    walk(node.second, second, path + '1');
  };
  walk(root, work, '');
  if (seam) return { kind: 'seam', path: (seam as { path: string }).path };
  for (const tile of tiles) {
    if (!contains(tile.bounds, pointer)) continue;
    const across = (pointer.x - tile.bounds.left) / tile.bounds.width;
    const down = (pointer.y - tile.bounds.top) / tile.bounds.height;
    const distances: [TileEdge, number][] = [['left', across], ['right', 1 - across], ['top', down], ['bottom', 1 - down]];
    distances.sort((first, second) => first[1] - second[1]);
    return { kind: 'tile', targetId: tile.id, edge: distances[0][1] > edgeBand ? 'center' : distances[0][0] };
  }
  return null;
}

export const sameHit = (first: StrictHit | null | undefined, second: StrictHit | null | undefined) => JSON.stringify(first ?? null) === JSON.stringify(second ?? null);

function swap(root: TileNode, firstId: string, secondId: string): TileNode {
  if ('windowId' in root) return root.windowId === firstId ? { windowId: secondId } : root.windowId === secondId ? { windowId: firstId } : root;
  return { ...root, first: swap(root.first, firstId, secondId), second: swap(root.second, firstId, secondId) };
}

// The tree after a drop. `original` still contains the moving window when it was tiled here; `collapsed` is the same tree without it.
// With preferred, the new tile takes about the size of the window before the drag, so a narrow tall window stays narrow and tall.
export function strictDock(original: TileRoot, movingId: string, hit: StrictHit, area: Rect, preferred?: Size): TileRoot | null {
  const collapsed = removeTile(original, movingId);
  const incoming: TileNode = { windowId: movingId };
  if (hit.kind === 'empty') return collapsed ? null : incoming;
  if (!collapsed) return incoming;
  if (hit.kind === 'frame') {
    // The window goes beside the whole group and takes a third of it.
    const axis = hit.edge === 'left' || hit.edge === 'right' ? 'x' : 'y';
    const before = hit.edge === 'left' || hit.edge === 'top';
    const docked: TileNode = { axis, share: before ? 333 : 667, first: before ? incoming : collapsed, second: before ? collapsed : incoming };
    return preferred ? fitIncoming(docked, area, movingId, preferred) : docked;
  }
  if (hit.kind === 'seam') {
    const found = nodeAt(collapsed, area, hit.path);
    if (!found || 'windowId' in found.node) return null;
    const node = found.node;
    // The window goes between the two sides. Each side gives up a part in proportion to its size, so the new tile takes a third.
    const outer = Math.round(node.share * 2 / 3);
    const inner = clamp(Math.round((node.share / 3) * 1000 / (1000 - outer)), 1, 999);
    const inserted = replaceAt(collapsed, hit.path, { axis: node.axis, share: clamp(outer, 1, 999), first: node.first, second: { axis: node.axis, share: inner, first: incoming, second: node.second } });
    if (!preferred) return inserted;
    // Center the window on the seam at about its own size. Both sides give up space.
    const [, second] = split(found.bounds, node.axis, node.share);
    const seam = start(second, node.axis);
    const size = Math.min(node.axis === 'x' ? preferred.width : preferred.height, Math.floor(length(found.bounds, node.axis) / 2));
    const bounds = found.bounds;
    const axis = node.axis;
    const left = shareFor(bounds, axis, seam - size / 2);
    const [, rest] = split(bounds, axis, left);
    const opened = replaceAt(collapsed, hit.path, { axis, share: left, first: node.first, second: { axis, share: shareFor(rest, axis, seam + size / 2), first: incoming, second: node.second } });
    return fitsMinimum(opened, area) ? opened : (() => {
      const moved = moveSeam(inserted, area, hit.path, seam - size / 2);
      return (moved && moveSeam(moved, area, hit.path + '1', seam + size / 2)) ?? inserted;
    })();
  }
  if (!hasTile(collapsed, hit.targetId)) return null;
  if (hit.edge === 'center') {
    // A tiled window swaps with the target. A window from outside the tiles splits the target along its longer side.
    if (hasTile(original, movingId)) return swap(original as TileNode, movingId, hit.targetId);
    const target = tileBounds(collapsed, area, hit.targetId);
    const edge = target && sideBySide(target, preferred) ? 'right' : 'bottom';
    const docked = dockAt(collapsed, hit.targetId, incoming, edge);
    return preferred ? fitIncoming(docked, area, movingId, preferred) : docked;
  }
  const docked = dockAt(collapsed, hit.targetId, incoming, hit.edge);
  return preferred ? fitIncoming(docked, area, movingId, preferred) : docked;
}

// Split a tile side by side when the window is narrower than the tile in proportion, else one above the other. Without a window size, split the longer side.
function sideBySide(target: Rect, preferred?: Size) {
  if (!preferred || preferred.width <= 0 || preferred.height <= 0) return target.width >= target.height;
  return preferred.width / target.width <= preferred.height / target.height;
}

// Move the divider next to a window so that its tile is about the preferred size along that divider. The divider stops at the minimum tile sizes.
export function fitIncoming(root: TileRoot, area: Rect, windowId: string, preferred: Size): TileRoot {
  if (!root || 'windowId' in root || !hasTile(root, windowId)) return root;
  let node: TileNode = root;
  let path = '';
  let parent = '';
  let side = '0';
  while (!('windowId' in node)) {
    parent = path;
    side = hasTile(node.first, windowId) ? '0' : '1';
    path += side;
    node = side === '0' ? node.first : node.second;
  }
  const found = nodeAt(root, area, parent);
  if (!found || 'windowId' in found.node) return root;
  const axis = found.node.axis;
  const extent = length(found.bounds, axis);
  const size = Math.min(axis === 'x' ? preferred.width : preferred.height, Math.floor(extent * maxIncomingPart));
  const position = side === '0' ? start(found.bounds, axis) + size : start(found.bounds, axis) + extent - size;
  // The other side shrinks or grows as a whole, so its own tiles keep their proportions. If a tile there gets too small, move only the dividers that must move.
  const parentNode = found.node;
  const lower = start(found.bounds, axis) + minExtent(parentNode.first, axis);
  const upper = start(found.bounds, axis) + extent - minExtent(parentNode.second, axis);
  if (lower > upper) return root;
  const scaled = replaceAt(root, parent, { ...parentNode, share: shareFor(found.bounds, axis, clamp(position, lower, upper)) });
  return fitsMinimum(scaled, area) ? scaled : moveSeam(root, area, parent, position) ?? root;
}

function fitsMinimum(root: TileRoot, area: Rect) {
  for (const frame of tileFrames(root, area).values()) if (frame.width < minTileWidth || frame.height < minTileHeight) return false;
  return true;
}

function dockAt(root: TileNode, targetId: string, incoming: TileNode, edge: Exclude<TileEdge, 'center'>): TileNode {
  const before = edge === 'left' || edge === 'top';
  const axis = edge === 'left' || edge === 'right' ? 'x' : 'y';
  const replace = (node: TileNode): TileNode => 'windowId' in node
    ? node.windowId === targetId ? { axis, share: 500, first: before ? incoming : node, second: before ? node : incoming } : node
    : { ...node, first: replace(node.first), second: replace(node.second) };
  return replace(root);
}

function tileBounds(root: TileNode, area: Rect, windowId: string): Rect | null {
  if ('windowId' in root) return root.windowId === windowId ? area : null;
  const [first, second] = split(area, root.axis, root.share);
  return tileBounds(root.first, first, windowId) ?? tileBounds(root.second, second, windowId);
}

// Add windows that are not in the tree yet. Each one splits the largest tile along its longer side.
export function addToStrict(root: TileRoot, ids: string[], area: Rect, sizes?: Map<string, Size>): TileRoot {
  let next = root;
  for (const windowId of ids) {
    if (hasTile(next, windowId)) continue;
    if (!next) { next = { windowId }; continue; }
    let largest: { id: string; bounds: Rect } | null = null;
    const walk = (node: TileNode, bounds: Rect) => {
      if ('windowId' in node) { if (!largest || bounds.width * bounds.height > largest.bounds.width * largest.bounds.height) largest = { id: node.windowId, bounds }; return; }
      const [first, second] = split(bounds, node.axis, node.share);
      walk(node.first, first);
      walk(node.second, second);
    };
    walk(next, area);
    const target = largest as { id: string; bounds: Rect } | null;
    if (!target) continue;
    const preferred = sizes?.get(windowId);
    next = dockAt(next, target.id, { windowId }, sideBySide(target.bounds, preferred) ? 'right' : 'bottom');
    if (preferred) next = fitIncoming(next, area, windowId, preferred);
  }
  return next;
}
