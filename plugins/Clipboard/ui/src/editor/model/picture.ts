// The edited picture: its shapes in draw order and the crop. Each change gives a new object, so the undo history keeps the old ones. Also the crop, zoom and export numbers.
import type { Area, Shape } from "./shapes.ts";

export interface Picture { shapes: readonly Shape[]; /** The part of the picture that stays, or null for all of it. */ crop: Area | null }
export interface Size { width: number; height: number }

export const emptyPicture: Picture = { shapes: [], crop: null };
export const MIN_ZOOM = 0.1;
export const MAX_ZOOM = 8;

export function withShape(picture: Picture, shape: Shape): Picture {
  return { ...picture, shapes: [...picture.shapes, shape] };
}

/** Puts the changed shape in the place of the one with the same id. */
export function withChanged(picture: Picture, shape: Shape): Picture {
  return { ...picture, shapes: picture.shapes.map(entry => entry.id === shape.id ? shape : entry) };
}

export function withoutShape(picture: Picture, id: string): Picture {
  return { ...picture, shapes: picture.shapes.filter(entry => entry.id !== id) };
}

/** The area in whole pixels inside the picture, or null when nothing of it is inside. */
export function areaInside(area: Area, image: Size): Area | null {
  const left = Math.max(0, Math.round(area.x)), top = Math.max(0, Math.round(area.y));
  const right = Math.min(image.width, Math.round(area.x + area.width)), bottom = Math.min(image.height, Math.round(area.y + area.height));
  return right - left >= 1 && bottom - top >= 1 ? { x: left, y: top, width: right - left, height: bottom - top } : null;
}

/** A new crop inside the part that is visible now. A crop of the whole picture is no crop. */
export function withCrop(picture: Picture, area: Area, image: Size): Picture {
  const visible = exportArea(picture, image);
  const left = Math.max(area.x, visible.x), top = Math.max(area.y, visible.y);
  const crop = areaInside({ x: left, y: top, width: Math.min(area.x + area.width, visible.x + visible.width) - left, height: Math.min(area.y + area.height, visible.y + visible.height) - top }, image);
  if (!crop) return picture;
  return { ...picture, crop: crop.x === 0 && crop.y === 0 && crop.width === image.width && crop.height === image.height ? null : crop };
}

/** The part of the picture that the view shows and the export writes: the crop, or all of it. Its width and height are the size of the exported file, at any zoom. */
export function exportArea(picture: Picture, image: Size): Area {
  return (picture.crop && areaInside(picture.crop, image)) ?? { x: 0, y: 0, width: image.width, height: image.height };
}

export const clampZoom = (zoom: number) => Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, zoom));

/** The zoom at which the area fits the room. It never makes a small picture larger than 100 %. */
export function fitZoom(room: Size, area: Size): number {
  if (area.width < 1 || area.height < 1 || room.width < 1 || room.height < 1) return 1;
  return clampZoom(Math.min(1, room.width / area.width, room.height / area.height));
}

/** One step of the wheel: 10 % larger or smaller. */
export const zoomStep = (zoom: number, larger: boolean) => clampZoom(Math.round(zoom * (larger ? 1.1 : 1 / 1.1) * 1000) / 1000);
