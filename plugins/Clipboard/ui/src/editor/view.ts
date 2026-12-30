// The Konva part of the editor: draws the picture with its shapes, turns pointer moves into new or changed shapes, and makes the exported canvas.
// The shapes live in the model (model/*.ts). After each change the view builds its nodes again from the model, so a node keeps no state of its own.
import { Group } from "konva/lib/Group";
import { Layer } from "konva/lib/Layer";
import type { Node } from "konva/lib/Node";
import type { Shape as KonvaShape } from "konva/lib/Shape";
import { Arrow } from "konva/lib/shapes/Arrow";
import { Circle } from "konva/lib/shapes/Circle";
import { Image as ImageNode } from "konva/lib/shapes/Image";
import { Line } from "konva/lib/shapes/Line";
import { Rect } from "konva/lib/shapes/Rect";
import { Text } from "konva/lib/shapes/Text";
import { Transformer } from "konva/lib/shapes/Transformer";
import { Stage } from "konva/lib/Stage";
import { exportArea, withChanged, withCrop, withShape, type Picture } from "./model/picture.ts";
import { areaBetween, contrastOf, isLongDrag, markerWidth, moved, nextStep, shapeFromDrag, stepRadius, MARKER_OPACITY, type Point, type Shape, type Style, type TextShape, type Tool } from "./model/shapes.ts";

export const TEXT_FONT = '"Segoe UI", Tahoma, sans-serif';
export const TEXT_LINE_HEIGHT = 1.2;
const ACCENT = "#2aabee";
const HIT_WIDTH = 14;

export interface ViewState { picture: Picture; tool: Tool; style: Style; selectedId: string | null; zoom: number; /** The text that the user types now. Its node is hidden. */ hiddenId: string | null }
export interface ViewEvents {
  /** A new state of the picture. select is the shape to select, tool the tool to switch to. */
  change(picture: Picture, select?: string | null, tool?: Tool): void;
  select(id: string | null): void;
  /** The user wants to type a new text at this point, or to change this text. */
  editText(shape: TextShape | null, at: Point): void;
}

let counter = 0;
export const newId = () => `s${Date.now().toString(36)}${(counter += 1).toString(36)}`;

/** The Konva node of one shape, in pixels of the picture. The view and the export use the same node. */
export function nodeOf(shape: Shape): Group | KonvaShape {
  const common = { id: shape.id, name: "shape" };
  switch (shape.kind) {
    case "arrow": return new Arrow({ ...common, points: [shape.x1, shape.y1, shape.x2, shape.y2], stroke: shape.color, fill: shape.color, strokeWidth: shape.size, pointerLength: shape.size * 3 + 4, pointerWidth: shape.size * 3 + 4, lineCap: "round", hitStrokeWidth: Math.max(shape.size, HIT_WIDTH) });
    case "rect": return new Rect({ ...common, x: shape.x, y: shape.y, width: shape.width, height: shape.height, stroke: shape.color, strokeWidth: shape.size, cornerRadius: 2, hitStrokeWidth: Math.max(shape.size, HIT_WIDTH) });
    case "cover": return new Rect({ ...common, x: shape.x, y: shape.y, width: shape.width, height: shape.height, fill: shape.color });
    case "marker": return new Line({ ...common, points: shape.points, stroke: shape.color, strokeWidth: markerWidth(shape.size), opacity: MARKER_OPACITY, lineCap: "round", lineJoin: "round" });
    case "text": return new Text({ ...common, x: shape.x, y: shape.y, text: shape.text, fontSize: shape.fontSize, fontFamily: TEXT_FONT, fontStyle: "bold", lineHeight: TEXT_LINE_HEIGHT, fill: shape.color, stroke: contrastOf(shape.color), strokeWidth: Math.max(1, shape.fontSize / 12), fillAfterStrokeEnabled: true, lineJoin: "round" });
    case "step": {
      const radius = stepRadius(shape.size), contrast = contrastOf(shape.color);
      const group = new Group({ ...common, x: shape.x, y: shape.y });
      group.add(new Circle({ radius, fill: shape.color, stroke: contrast, strokeWidth: Math.max(1, radius / 10) }));
      group.add(new Text({ x: -radius, y: -radius, width: radius * 2, height: radius * 2, align: "center", verticalAlign: "middle", text: `${shape.number}`, fontSize: radius * 1.15, fontFamily: TEXT_FONT, fontStyle: "bold", fill: contrast }));
      return group;
    }
  }
}

/** The picture with its shapes at full size: one pixel of the canvas is one pixel of the picture, at any zoom of the view. */
export function renderPicture(picture: Picture, image: HTMLImageElement): HTMLCanvasElement {
  const area = exportArea(picture, { width: image.naturalWidth, height: image.naturalHeight });
  const stage = new Stage({ container: document.createElement("div"), width: area.width, height: area.height });
  const layer = new Layer(), root = new Group({ x: -area.x, y: -area.y });
  stage.add(layer);
  layer.add(root);
  root.add(new ImageNode({ image, width: image.naturalWidth, height: image.naturalHeight }));
  for (const shape of picture.shapes) root.add(nodeOf(shape));
  const canvas = stage.toCanvas({ pixelRatio: 1 });
  stage.destroy();
  return canvas;
}

type Draft = { kind: "arrow" | "rect" | "cover" | "crop"; start: Point; end: Point } | { kind: "marker"; start: Point; end: Point; points: number[] };

export class PictureView {
  private readonly stage: Stage;
  private readonly layer = new Layer();
  /** Scaled by the zoom: its children use pixels of the picture. */
  private readonly root = new Group();
  private readonly shapes = new Group();
  private readonly overlay = new Group();
  private readonly transformer = new Transformer({ rotateEnabled: false, flipEnabled: false, ignoreStroke: true, anchorSize: 9, anchorCornerRadius: 2, borderStroke: ACCENT, anchorStroke: ACCENT, padding: 3 });
  private imageNode: ImageNode | null = null;
  private image: HTMLImageElement | null = null;
  private state: ViewState | null = null;
  private draft: Draft | null = null;
  private readonly stopDraftEvents: () => void;

  constructor(private readonly container: HTMLDivElement, private readonly events: ViewEvents) {
    this.stage = new Stage({ container, width: 1, height: 1 });
    this.stage.add(this.layer);
    this.layer.add(this.root, this.transformer);
    this.root.add(this.shapes, this.overlay);
    this.stage.on("mousedown touchstart", event => this.onDown(event.target, event.evt));
    this.stage.on("dblclick dbltap", event => this.onDouble(event.target));
    const move = (event: PointerEvent) => this.onMove(event), up = (event: PointerEvent) => this.onUp(event);
    window.addEventListener("pointermove", move);
    window.addEventListener("pointerup", up);
    this.stopDraftEvents = () => { window.removeEventListener("pointermove", move); window.removeEventListener("pointerup", up); };
  }

  destroy(): void {
    this.stopDraftEvents();
    this.stage.destroy();
  }

  setImage(image: HTMLImageElement | null): void {
    this.image = image;
    this.imageNode?.destroy();
    this.imageNode = image ? new ImageNode({ image, width: image.naturalWidth, height: image.naturalHeight, listening: false }) : null;
    if (this.imageNode) { this.root.add(this.imageNode); this.imageNode.moveToBottom(); }
    this.state = null;
  }

  /** Shows the state. The nodes are built again only after a change of the picture or of the tool, so a change of the selection does not break a drag that has started. */
  update(next: ViewState): void {
    const previous = this.state;
    this.state = next;
    if (!this.image) return;
    const area = exportArea(next.picture, this.imageSize());
    this.stage.size({ width: Math.max(1, Math.round(area.width * next.zoom)), height: Math.max(1, Math.round(area.height * next.zoom)) });
    this.root.scale({ x: next.zoom, y: next.zoom });
    this.root.position({ x: -area.x * next.zoom, y: -area.y * next.zoom });
    this.container.style.cursor = next.tool === "select" ? "default" : next.tool === "text" ? "text" : "crosshair";
    if (!previous || previous.picture !== next.picture || previous.tool !== next.tool || previous.hiddenId !== next.hiddenId) this.buildShapes();
    this.buildSelection();
  }

  private imageSize() {
    return { width: this.image?.naturalWidth ?? 0, height: this.image?.naturalHeight ?? 0 };
  }

  private buildShapes(): void {
    const state = this.state!;
    this.shapes.destroyChildren();
    for (const shape of state.picture.shapes) {
      const node = nodeOf(shape);
      node.visible(shape.id !== state.hiddenId);
      node.draggable(state.tool === "select");
      const start = { ...node.position() };
      const listener: Node = node;
      listener.on("dragend", () => this.events.change(withChanged(this.state!.picture, moved(shape, node.x() - start.x, node.y() - start.y)), shape.id));
      listener.on("transformend", () => this.onTransformed(shape, node));
      this.shapes.add(node);
    }
  }

  private onTransformed(shape: Shape, node: Node): void {
    if (shape.kind === "rect" || shape.kind === "cover") this.events.change(withChanged(this.state!.picture, { ...shape, x: node.x(), y: node.y(), width: Math.max(1, node.width() * node.scaleX()), height: Math.max(1, node.height() * node.scaleY()) }), shape.id);
    else if (shape.kind === "text") this.events.change(withChanged(this.state!.picture, { ...shape, x: node.x(), y: node.y(), fontSize: Math.max(6, Math.round(shape.fontSize * node.scaleY())) }), shape.id);
  }

  /** A frame, a cover and a text get the resize handles. An arrow gets a handle at each end. A step and a marker line only move. */
  private buildSelection(): void {
    const state = this.state!;
    this.overlay.destroyChildren();
    const shape = state.picture.shapes.find(entry => entry.id === state.selectedId && entry.id !== state.hiddenId);
    const node = shape ? this.shapes.findOne(`#${shape.id}`) : undefined;
    if (!shape || !node || shape.kind === "arrow") this.transformer.nodes([]);
    else {
      const isBox = shape.kind === "rect" || shape.kind === "cover";
      this.transformer.setAttrs({ resizeEnabled: isBox || shape.kind === "text", keepRatio: !isBox, enabledAnchors: isBox ? ["top-left", "top-center", "top-right", "middle-right", "middle-left", "bottom-left", "bottom-center", "bottom-right"] : ["top-left", "top-right", "bottom-left", "bottom-right"] });
      this.transformer.nodes([node]);
    }
    if (shape?.kind === "arrow" && node instanceof Arrow) {
      for (const end of [0, 1]) {
        const handle = new Circle({ name: "handle", x: end ? shape.x2 : shape.x1, y: end ? shape.y2 : shape.y1, radius: 6 / state.zoom, fill: "#ffffff", stroke: ACCENT, strokeWidth: 1.5 / state.zoom, draggable: true });
        handle.on("dragmove", () => node.points(end ? [shape.x1, shape.y1, handle.x(), handle.y()] : [handle.x(), handle.y(), shape.x2, shape.y2]));
        handle.on("dragend", () => this.events.change(withChanged(this.state!.picture, end ? { ...shape, x2: handle.x(), y2: handle.y() } : { ...shape, x1: handle.x(), y1: handle.y() }), shape.id));
        this.overlay.add(handle);
      }
    }
    this.drawDraft();
  }

  private shapeAt(target: Node): Shape | undefined {
    const node = target === this.stage ? null : target.findAncestor(".shape", true);
    return node ? this.state?.picture.shapes.find(shape => shape.id === node.id()) : undefined;
  }

  private pointer(event?: Event): Point {
    if (event) this.stage.setPointersPositions(event);
    return this.root.getRelativePointerPosition() ?? { x: 0, y: 0 };
  }

  private onDown(target: Node, event: MouseEvent | TouchEvent): void {
    const state = this.state;
    if (!state || !this.image || ("button" in event && event.button !== 0)) return;
    // A handle of the selection does its own work.
    if (target.name() === "handle" || target.getParent() instanceof Transformer) return;
    const shape = this.shapeAt(target), point = this.pointer();
    switch (state.tool) {
      case "select": this.events.select(shape?.id ?? null); return;
      case "text": this.events.editText(shape?.kind === "text" ? shape : null, point); return;
      case "step": {
        const step: Shape = { id: newId(), kind: "step", ...state.style, x: point.x, y: point.y, number: nextStep(state.picture.shapes) };
        this.events.change(withShape(state.picture, step), step.id);
        return;
      }
      case "marker": this.draft = { kind: "marker", start: point, end: point, points: [point.x, point.y] }; return;
      default: this.draft = { kind: state.tool, start: point, end: point };
    }
  }

  private onDouble(target: Node): void {
    const shape = this.shapeAt(target);
    if (shape?.kind === "text") this.events.editText(shape, { x: shape.x, y: shape.y });
  }

  private onMove(event: PointerEvent): void {
    if (!this.draft) return;
    this.draft.end = this.pointer(event);
    // Shift makes a straight marker line.
    if (this.draft.kind === "marker") this.draft.points = event.shiftKey ? [this.draft.start.x, this.draft.start.y, this.draft.end.x, this.draft.end.y] : [...this.draft.points, this.draft.end.x, this.draft.end.y];
    this.drawDraft();
  }

  private onUp(event: PointerEvent): void {
    const draft = this.draft, state = this.state;
    if (!draft || !state) return;
    draft.end = this.pointer(event);
    this.draft = null;
    this.drawDraft();
    if (!isLongDrag(draft.start, draft.end, state.zoom) && (draft.kind !== "marker" || draft.points.length < 6)) return;
    if (draft.kind === "crop") { this.events.change(withCrop(state.picture, areaBetween(draft.start, draft.end), this.imageSize()), null, "select"); return; }
    const shape = this.draftShape(draft, newId());
    this.events.change(withShape(state.picture, shape), shape.id);
  }

  private draftShape(draft: Draft, id: string): Shape {
    const style = this.state!.style;
    return draft.kind === "marker" ? { id, kind: "marker", ...style, points: draft.points } : shapeFromDrag(draft.kind === "crop" ? "rect" : draft.kind, id, style, draft.start, draft.end);
  }

  /** The shape under the pointer while the button is down. The crop shows as a dashed frame. */
  private drawDraft(): void {
    this.overlay.findOne(".draft")?.destroy();
    const draft = this.draft, zoom = this.state?.zoom ?? 1;
    if (!draft) return;
    const node = draft.kind === "crop" ? new Rect({ ...areaBetween(draft.start, draft.end), stroke: "#ffffff", strokeWidth: 1.5 / zoom, dash: [6 / zoom, 4 / zoom], fill: "rgba(42, 171, 238, 0.18)", shadowColor: "#000000", shadowBlur: 2 / zoom }) : nodeOf(this.draftShape(draft, "draft"));
    node.name("draft");
    node.listening(false);
    this.overlay.add(node);
  }
}
