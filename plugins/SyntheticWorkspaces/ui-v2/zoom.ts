import { project } from './geometry';
import { id, natural, slots, type Snapshot, type Space } from './protocol';

const unit = { left: 0, top: 0, width: 100, height: 100 };
const normal = 'none';
const zoomScale = 3;
// The map blurs while it grows, so the large soft pixels of the zoomed map and of the cover do not show. The cover map has the same blur (see paintMap).
export const exitBlurPx = 12;
const iconCenter = 'translate(-50%, -50%)';
// The map scale goes from 1 to zoomScale in a straight line, so the icon scale is 1 / (1 + (zoomScale - 1) * progress). Nine steps keep the icon size almost constant.
const iconSteps = Array.from({ length: 9 }, (_, step) => {
  const offset = step / 8;
  return { offset, transform: iconCenter + ' scale(' + (1 / (1 + (zoomScale - 1) * offset)).toFixed(4) + ')' };
});
let motion: Animation | undefined;
let iconMotions: Animation[] = [];

const grid = () => document.getElementById('workspace-grid');
const transform = (space: Space) => {
  const index = slots.indexOf(space.slot);
  return `translate(${-100 * (index % 3)}%, ${-100 * Math.floor(index / 3)}%) scale(${zoomScale})`;
};
// The host sets the motion mode (setting OverviewMotion). true: animate also when Windows animations are off. 'off': no animation at all. Else follow prefers-reduced-motion.
let motionMode: 'system' | 'on' | 'off' = 'system';
export function setMotion(value: unknown) {
  motionMode = value === true ? 'on' : value === 'off' ? 'off' : 'system';
  if (typeof document !== 'undefined') document.documentElement.classList.toggle('no-motion', motionMode === 'off');
  return true;
}
export const reducedMotion = () => motionMode === 'off' || (motionMode !== 'on' && matchMedia('(prefers-reduced-motion: reduce)').matches);
const duration = (value: unknown) => natural(value) && value <= 500 && !reducedMotion() ? value : 0;

export function resetZoom() {
  motion?.cancel();
  motion = undefined;
  for (const running of iconMotions) running.cancel();
  iconMotions = [];
  grid()?.style.removeProperty('transform');
  grid()?.style.removeProperty('filter');
}

const easing = 'cubic-bezier(.4, 0, .2, 1)';

// Icons keep their size on the screen while the map zooms: they get the opposite scale.
function counterScaleIcons(element: HTMLElement, zoomingIn: boolean, milliseconds: number) {
  const keyframes = zoomingIn ? iconSteps.map(step => ({ offset: 1 - step.offset, transform: step.transform })).reverse() : iconSteps;
  for (const icon of element.querySelectorAll<HTMLElement>('.window-icon, .window-fallback'))
    iconMotions.push(icon.animate(keyframes, { duration: Math.max(1, milliseconds), easing, fill: zoomingIn ? 'none' : 'forwards' }));
}

// The zoomed end of a motion is blurred: the exit grows into a blur, and the entry starts from one (the host fades the view in over the desktop at the same time).
function animate(from: string, to: string, milliseconds: number) {
  const element = grid();
  if (!element) return;
  const zoomingIn = to === normal;
  const blurred = `blur(${exitBlurPx}px)`;
  element.style.transform = to;
  if (zoomingIn) element.style.removeProperty('filter');
  else element.style.filter = blurred;
  counterScaleIcons(element, zoomingIn, milliseconds);
  if (milliseconds) {
    const keyframes: Keyframe[] = [{ transform: from, filter: zoomingIn ? blurred : 'blur(0px)' }, { transform: to, filter: zoomingIn ? 'blur(0px)' : blurred }];
    const running = element.animate(keyframes, { duration: milliseconds, easing });
    motion = running;
    running.finished.then(() => {
      if (motion === running) motion = undefined;
    }, () => {});
  }
}

export function prepareZoomIn(state: Snapshot | null, milliseconds: unknown) {
  resetZoom();
  const active = state?.spaces.find(space => space.id === state.activeSpace);
  const element = grid();
  if (element && active && duration(milliseconds)) {
    element.style.transform = transform(active);
    element.style.filter = `blur(${exitBlurPx}px)`;
  }
}

// The zoom starts after two frames, so the zoomed and blurred map is on the screen first (the window is still transparent then).
// onStart tells the host the time of the motion: the host fades the window in at the same moment, so the fade, the zoom and the blur are one motion.
export function playZoomIn(milliseconds: unknown, onStart?: (milliseconds: number) => void) {
  const from = grid()?.style.transform;
  const time = duration(milliseconds);
  if (!from || from === normal || !time) { onStart?.(0); return true; }
  requestAnimationFrame(() => requestAnimationFrame(() => {
    // A close or a new open in the meantime changed the map: no motion.
    if (grid()?.style.transform !== from) { onStart?.(0); return; }
    animate(from, normal, time);
    onStart?.(time);
  }));
  return true;
}

export function zoomOut(state: Snapshot | null, thumbnails: Map<string, HTMLImageElement>, workspaceId: unknown, milliseconds: unknown) {
  const map = exitMap(state, thumbnails, workspaceId);
  if (map) playZoomOut(state, workspaceId, milliseconds);
  return map;
}

// Zoom the map into one workspace. The host starts it when the cover is ready to follow.
export function playZoomOut(state: Snapshot | null, workspaceId: unknown, milliseconds: unknown) {
  const target = state?.open ? state.spaces.find(space => space.id === id(workspaceId)) : undefined;
  if (!target) return false;
  resetZoom();
  animate(normal, transform(target), duration(milliseconds));
  return true;
}

// The picture of one workspace for the cover. The host logs a text that is not a map, so a failure here is visible in the log. The cover then uses the workspace color.
export function exitMap(state: Snapshot | null, thumbnails: Map<string, HTMLImageElement>, workspaceId: unknown) {
  if (!id(workspaceId) || !state?.open || !state.monitor) return '';
  const target = state.spaces.find(space => space.id === workspaceId);
  if (!target) return '';
  try { return paintMap(target, state, thumbnails) || 'error: no 2d canvas'; } catch (error) { return 'error: ' + (error instanceof Error ? error.name + ' ' + error.message : String(error)).slice(0, 160); }
}

// Draw a small copy of our own map. Never read the screen or decode more thumbnails for a transition.
function paintMap(space: Space, state: Snapshot, thumbnails: Map<string, HTMLImageElement>) {
  const monitor = state.monitor!;
  const ratio = Math.min(320 / monitor.width, 240 / monitor.height);
  const canvas = document.createElement('canvas');
  const width = canvas.width = Math.max(1, Math.round(monitor.width * ratio));
  const height = canvas.height = Math.max(1, Math.round(monitor.height * ratio));
  const brush = canvas.getContext('2d', { alpha: false });
  if (!brush) return '';
  brush.fillStyle = space.color;
  brush.fillRect(0, 0, width, height);
  const cards = space.cards.filter(card => card.id !== space.focusedWindow).concat(space.cards.filter(card => card.id === space.focusedWindow));
  for (const card of cards) {
    const frame = project(card.frame, monitor, unit);
    const left = frame.left * width / 100, top = frame.top * height / 100;
    const cardWidth = frame.width * width / 100, cardHeight = frame.height * height / 100;
    const image = thumbnails.get(card.id);
    brush.fillStyle = card.color;
    brush.fillRect(left, top, cardWidth, cardHeight);
    if (image?.complete && image.naturalWidth) {
      const scale = Math.max(cardWidth / image.naturalWidth, cardHeight / image.naturalHeight);
      brush.save();
      brush.beginPath();
      brush.rect(left, top, cardWidth, cardHeight);
      brush.clip();
      brush.drawImage(image, left + (cardWidth - image.naturalWidth * scale) / 2, top + (cardHeight - image.naturalHeight * scale) / 2, image.naturalWidth * scale, image.naturalHeight * scale);
      brush.restore();
    }
    // No icon: on the full-screen cover it would be a large soft blot.
  }
  // The same blur as the zoomed view at the end of its motion, scaled to the map.
  const blurPx = Math.max(0.5, exitBlurPx * zoomScale * ratio);
  const sharp = document.createElement('canvas');
  sharp.width = width;
  sharp.height = height;
  const copy = sharp.getContext('2d');
  if (copy) {
    copy.drawImage(canvas, 0, 0);
    brush.filter = `blur(${blurPx.toFixed(2)}px)`;
    brush.drawImage(sharp, 0, 0);
    brush.filter = 'none';
  }
  const pixels = brush.getImageData(0, 0, width, height).data;
  for (let idx = 0; idx < pixels.length; idx += 4) {
    const red = pixels[idx];
    pixels[idx] = pixels[idx + 2];
    pixels[idx + 2] = red;
  }
  let bytes = '';
  for (let idx = 0; idx < pixels.length; idx += 8192) bytes += String.fromCharCode(...pixels.subarray(idx, idx + 8192));
  return `${width}x${height}:${btoa(bytes)}`;
}
