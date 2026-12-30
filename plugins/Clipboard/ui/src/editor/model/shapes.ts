// The shapes that the user draws on a screenshot, and the changes of one shape. All numbers are pixels of the picture, not of the view. No DOM and no Konva here.

export interface Point { x: number; y: number }
export interface Area { x: number; y: number; width: number; height: number }

export type ShapeKind = "arrow" | "rect" | "cover" | "marker" | "text" | "step";
export type Tool = "select" | ShapeKind | "crop";

/** The color, and the line width in pixels of the picture. */
export interface Style { color: string; size: number }

interface Base extends Style { id: string }
export interface ArrowShape extends Base { kind: "arrow"; x1: number; y1: number; x2: number; y2: number }
/** "rect" is a frame. "cover" is a solid block that hides what is under it. */
export interface BoxShape extends Base, Area { kind: "rect" | "cover" }
/** A line of the highlighter: x and y of each point, one after the other. */
export interface MarkerShape extends Base { kind: "marker"; points: number[] }
export interface TextShape extends Base, Point { kind: "text"; text: string; fontSize: number }
/** A step number in a circle. x and y are the center. */
export interface StepShape extends Base, Point { kind: "step"; number: number }
export type Shape = ArrowShape | BoxShape | MarkerShape | TextShape | StepShape;

export const sizes = [2, 4, 8] as const;
export const colors = ["#e5484d", "#f76b15", "#ffc53d", "#30a46c", "#3e63dd", "#ffffff", "#111111"] as const;
export const defaultStyle: Style = { color: colors[0], size: sizes[1] };
/** A drag shorter than this many pixels of the view makes no shape. */
export const MIN_DRAG = 4;
export const MARKER_OPACITY = 0.4;

export const fontSizeFor = (size: number) => 12 + size * 4;
export const stepRadius = (size: number) => 10 + size * 2;
export const markerWidth = (size: number) => size * 6;

/** Black for a light color and white for a dark one: the number in a step circle and the edge of a text. color is #rrggbb. */
export function contrastOf(color: string): string {
  const value = Number.parseInt(color.slice(1), 16);
  const light = (0.299 * (value >> 16 & 255) + 0.587 * (value >> 8 & 255) + 0.114 * (value & 255)) / 255;
  return light > 0.6 ? "#111111" : "#ffffff";
}

/** The rectangle between two points of a drag in any direction. */
export function areaBetween(first: Point, second: Point): Area {
  return { x: Math.min(first.x, second.x), y: Math.min(first.y, second.y), width: Math.abs(second.x - first.x), height: Math.abs(second.y - first.y) };
}

/** The shape of a drag from start to end with the arrow, frame or cover tool. */
export function shapeFromDrag(kind: "arrow" | "rect" | "cover", id: string, style: Style, start: Point, end: Point): ArrowShape | BoxShape {
  if (kind === "arrow") return { id, kind, ...style, x1: start.x, y1: start.y, x2: end.x, y2: end.y };
  return { id, kind, ...style, ...areaBetween(start, end) };
}

export function isLongDrag(start: Point, end: Point, zoom: number): boolean {
  return Math.hypot(end.x - start.x, end.y - start.y) * zoom >= MIN_DRAG;
}

/** The next free step number: one more than the largest. */
export function nextStep(shapes: readonly Shape[]): number {
  return shapes.reduce((largest, shape) => shape.kind === "step" ? Math.max(largest, shape.number) : largest, 0) + 1;
}

export function moved<Kind extends Shape>(shape: Kind, deltaX: number, deltaY: number): Kind {
  if (shape.kind === "arrow") return { ...shape, x1: shape.x1 + deltaX, y1: shape.y1 + deltaY, x2: shape.x2 + deltaX, y2: shape.y2 + deltaY };
  if (shape.kind === "marker") return { ...shape, points: shape.points.map((value, idx) => value + (idx % 2 ? deltaY : deltaX)) };
  return { ...shape, x: shape.x + deltaX, y: shape.y + deltaY };
}

/** A new color or line width. The text size follows the line width. */
export function restyled<Kind extends Shape>(shape: Kind, style: Partial<Style>): Kind {
  const next = { ...shape, ...style };
  if (next.kind === "text" && style.size !== undefined && style.size !== shape.size) next.fontSize = fontSizeFor(style.size);
  return next;
}

/** The rectangle around the shape, without the line width. A text has no known size here, so it gives its start point. */
export function boundsOf(shape: Shape): Area {
  if (shape.kind === "arrow") return areaBetween({ x: shape.x1, y: shape.y1 }, { x: shape.x2, y: shape.y2 });
  if (shape.kind === "marker") {
    let left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
    for (let idx = 0; idx + 1 < shape.points.length; idx += 2) {
      left = Math.min(left, shape.points[idx]); right = Math.max(right, shape.points[idx]);
      top = Math.min(top, shape.points[idx + 1]); bottom = Math.max(bottom, shape.points[idx + 1]);
    }
    return left === Infinity ? { x: 0, y: 0, width: 0, height: 0 } : { x: left, y: top, width: right - left, height: bottom - top };
  }
  if (shape.kind === "step") { const radius = stepRadius(shape.size); return { x: shape.x - radius, y: shape.y - radius, width: radius * 2, height: radius * 2 }; }
  if (shape.kind === "text") return { x: shape.x, y: shape.y, width: 0, height: 0 };
  return { x: shape.x, y: shape.y, width: shape.width, height: shape.height };
}
