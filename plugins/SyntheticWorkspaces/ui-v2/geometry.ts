export type Rect = { left: number; top: number; width: number; height: number };
export type Monitor = Rect & { key: string; workLeft: number; workTop: number; workWidth: number; workHeight: number };
export type Point = { x: number; y: number };
export type Snap = { enabled: boolean; distance: number; neighborEnabled: boolean; neighborDistance: number };
export type Gesture = 'right' | 'alt-right' | 'ctrl-right' | 'shift-right' | 'off';
export type Edges = { horizontal: 'left' | 'right' | null; vertical: 'top' | 'bottom' | null };
export type Candidate = { frame: Rect; visual: Rect; guideX: number | null; guideY: number | null };

export const rectFields = ['left', 'top', 'width', 'height'] as const;
export const equalRect = (first: Rect, second: Rect) => rectFields.every(field => first[field] === second[field]);
export const intersects = (first: Rect, second: Rect) => first.left < second.left + second.width && first.left + first.width > second.left && first.top < second.top + second.height && first.top + first.height > second.top;
const limit = (value: number, lower: number, upper: number) => Math.min(upper, Math.max(lower, value));

export function project(frame: Rect, bounds: Rect, cell: Rect): Rect {
  const scaleX = cell.width / bounds.width;
  const scaleY = cell.height / bounds.height;
  return { left: cell.left + (frame.left - bounds.left) * scaleX, top: cell.top + (frame.top - bounds.top) * scaleY, width: frame.width * scaleX, height: frame.height * scaleY };
}

function chooseGuide(first: number, last: number, areaFirst: number, areaLast: number, screenDistance: number, other: number[], neighborDistance: number) {
  let best: { offset: number; guide: number; distance: number; screen: boolean; trailing: boolean } | null = null;
  const inspect = (guide: number, moving: number, threshold: number, screen: boolean, trailing: boolean) => {
    const offset = guide - moving;
    const distance = Math.abs(offset);
    if (threshold <= 0 || distance > threshold || first + offset < areaFirst || last + offset > areaLast) return;
    const preferred = best && (screen !== best.screen ? screen : guide !== best.guide ? guide < best.guide : !trailing && best.trailing);
    if (!best || distance < best.distance || (distance === best.distance && preferred)) best = { offset, guide, distance, screen, trailing };
  };
  inspect(areaFirst, first, screenDistance, true, false);
  inspect(areaLast, last, screenDistance, true, true);
  for (const guide of other) {
    inspect(guide, first, neighborDistance, false, false);
    inspect(guide, last, neighborDistance, false, true);
  }
  return best as { offset: number; guide: number } | null;
}

export function moveCandidate(source: Rect, monitor: Monitor, cell: Rect, pointer: Point, grab: Point, neighbors: Rect[], snap: Snap): Candidate | null {
  if (source.width > monitor.workWidth || source.height > monitor.workHeight || cell.width <= 0 || cell.height <= 0) return null;
  const right = monitor.workLeft + monitor.workWidth;
  const bottom = monitor.workTop + monitor.workHeight;
  let left = limit(Math.round(monitor.left + (pointer.x - cell.left - grab.x) * monitor.width / cell.width), monitor.workLeft, right - source.width);
  let top = limit(Math.round(monitor.top + (pointer.y - cell.top - grab.y) * monitor.height / cell.height), monitor.workTop, bottom - source.height);
  const near = snap.neighborEnabled ? snap.neighborDistance : 0;
  const screen = snap.enabled ? snap.distance : 0;
  const horizontal = chooseGuide(left, left + source.width, monitor.workLeft, right, screen, near ? neighbors.flatMap(frame => [frame.left, frame.left + frame.width]) : [], near);
  const vertical = chooseGuide(top, top + source.height, monitor.workTop, bottom, screen, near ? neighbors.flatMap(frame => [frame.top, frame.top + frame.height]) : [], near);
  left += horizontal?.offset ?? 0;
  top += vertical?.offset ?? 0;
  const frame = { left, top, width: source.width, height: source.height };
  return { frame, visual: project(frame, monitor, cell), guideX: horizontal ? (horizontal.guide - monitor.left) / monitor.width * 100 : null, guideY: vertical ? (vertical.guide - monitor.top) / monitor.height * 100 : null };
}

export function matchesResizeGesture(gesture: Gesture, event: Pick<PointerEvent, 'button' | 'altKey' | 'ctrlKey' | 'shiftKey' | 'metaKey'>) {
  return gesture !== 'off' && event.button === 2 && !event.metaKey && event.altKey === (gesture === 'alt-right') && event.ctrlKey === (gesture === 'ctrl-right') && event.shiftKey === (gesture === 'shift-right');
}

export function nearestEdges(card: Rect, pointer: Point): Edges {
  const fractionX = limit((pointer.x - card.left) / card.width, 0, 1);
  const fractionY = limit((pointer.y - card.top) / card.height, 0, 1);
  const dx = Math.min(fractionX, 1 - fractionX);
  const dy = Math.min(fractionY, 1 - fractionY);
  const both = dx <= .24 && dy <= .24;
  return { horizontal: both || dx <= dy ? (fractionX < .5 ? 'left' : 'right') : null, vertical: both || dy < dx ? (fractionY < .5 ? 'top' : 'bottom') : null };
}

export function resizeCandidate(source: Rect, monitor: Monitor, cell: Rect, delta: Point, edges: Edges): Candidate | null {
  if (cell.width <= 0 || cell.height <= 0) return null;
  const right = source.left + source.width;
  const bottom = source.top + source.height;
  const areaRight = monitor.workLeft + monitor.workWidth;
  const areaBottom = monitor.workTop + monitor.workHeight;
  if (source.left < monitor.workLeft || source.top < monitor.workTop || right > areaRight || bottom > areaBottom) return null;
  const changeX = Math.round(delta.x * monitor.width / cell.width);
  const changeY = Math.round(delta.y * monitor.height / cell.height);
  const minWidth = Math.min(160, source.width);
  const minHeight = Math.min(64, source.height);
  const left = edges.horizontal === 'left' ? limit(source.left + changeX, monitor.workLeft, right - minWidth) : source.left;
  const top = edges.vertical === 'top' ? limit(source.top + changeY, monitor.workTop, bottom - minHeight) : source.top;
  const nextRight = edges.horizontal === 'right' ? limit(right + changeX, source.left + minWidth, areaRight) : right;
  const nextBottom = edges.vertical === 'bottom' ? limit(bottom + changeY, source.top + minHeight, areaBottom) : bottom;
  const frame = { left, top, width: nextRight - left, height: nextBottom - top };
  return { frame, visual: project(frame, monitor, cell), guideX: null, guideY: null };
}
