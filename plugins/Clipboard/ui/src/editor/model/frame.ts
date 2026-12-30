// The full picture of the screen behind a screenshot. Haribol! keeps it in memory for some minutes after the screenshot. With it the editor shows the whole screen with a crop, and the user can change the crop to the window, the monitor, the whole screen or a new region.
import { areaInside, type Size } from "./picture.ts";
import type { Area } from "./shapes.ts";

/** A window or a monitor on the full picture, in its pixels. The windows are in order from the top one down. */
export interface FrameArea { kind: "window" | "monitor"; area: Area }
/** chosen is the part that the screenshot took. */
export interface Frame { chosen: Area; areas: readonly FrameArea[] }
/** chosen: the part of the screenshot. window and monitor: the one around the middle of that part. screen: all of it. */
export type AreaMode = "chosen" | "window" | "monitor" | "screen";
export const areaModes: readonly AreaMode[] = ["chosen", "window", "monitor", "screen"];

const isWhole = (area: Area, image: Size) => area.x === 0 && area.y === 0 && area.width === image.width && area.height === image.height;
const isSame = (first: Area | null, second: Area | null) => first === second || (!!first && !!second && first.x === second.x && first.y === second.y && first.width === second.width && first.height === second.height);

/** The crop of a mode: an area, null for the whole picture, or undefined when the picture has no such window or monitor. */
export function cropFor(mode: AreaMode, frame: Frame, image: Size): Area | null | undefined {
  if (mode === "screen") return null;
  let area: Area | undefined = frame.chosen;
  if (mode !== "chosen") {
    const middle = { x: frame.chosen.x + frame.chosen.width / 2, y: frame.chosen.y + frame.chosen.height / 2 };
    area = frame.areas.find(entry => entry.kind === mode && middle.x >= entry.area.x && middle.x < entry.area.x + entry.area.width && middle.y >= entry.area.y && middle.y < entry.area.y + entry.area.height)?.area;
  }
  const inside = area && areaInside(area, image);
  if (!inside) return undefined;
  return isWhole(inside, image) ? null : inside;
}

/** The modes that the picture has. Two modes with the same crop stay only one time, the first one. */
export function modesOf(frame: Frame, image: Size): AreaMode[] {
  const seen: (Area | null)[] = [];
  return areaModes.filter(mode => {
    const crop = cropFor(mode, frame, image);
    if (crop === undefined || seen.some(entry => isSame(entry, crop))) return false;
    seen.push(crop);
    return true;
  });
}

/** The mode whose crop the picture has now, or null for a crop of the user. */
export function modeOf(crop: Area | null, frame: Frame, image: Size): AreaMode | null {
  return modesOf(frame, image).find(mode => isSame(cropFor(mode, frame, image) ?? null, crop)) ?? null;
}

const whole = (value: unknown) => typeof value === "number" && Number.isFinite(value) ? Math.round(value) : NaN;

function areaOf(data: unknown): Area | undefined {
  const raw = data && typeof data === "object" ? data as Record<string, unknown> : {};
  const area = { x: whole(raw.x), y: whole(raw.y), width: whole(raw.width), height: whole(raw.height) };
  return Number.isNaN(area.x + area.y + area.width + area.height) || area.width < 1 || area.height < 1 ? undefined : area;
}

/** Makes a checked frame from the data of Haribol!, or undefined when the data has no good chosen part. A bad window or monitor is left out. */
export function frameOf(data: unknown): Frame | undefined {
  const raw = data && typeof data === "object" ? data as Record<string, unknown> : {};
  const chosen = areaOf(raw.chosen);
  if (!chosen) return undefined;
  const areas: FrameArea[] = [];
  for (const entry of Array.isArray(raw.areas) ? raw.areas : []) {
    const area = areaOf(entry), kind = (entry as Record<string, unknown> | null)?.kind;
    if (area && (kind === "window" || kind === "monitor")) areas.push({ kind, area });
  }
  return { chosen, areas };
}
