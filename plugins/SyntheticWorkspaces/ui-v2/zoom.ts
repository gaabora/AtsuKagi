import { project } from './geometry';
import { id, natural, slots, type Snapshot, type Space } from './protocol';

const unit = { left: 0, top: 0, width: 100, height: 100 };
const normal = 'none';
let motion: Animation | undefined;

const grid = () => document.getElementById('workspace-grid');
const transform = (space: Space) => {
  const index = slots.indexOf(space.slot);
  return `translate(${-100 * (index % 3)}%, ${-100 * Math.floor(index / 3)}%) scale(3)`;
};
const duration = (value: unknown) => natural(value) && value <= 500 && !matchMedia('(prefers-reduced-motion: reduce)').matches ? value : 0;

export function resetZoom() {
  motion?.cancel();
  motion = undefined;
  grid()?.style.removeProperty('transform');
}

function animate(from: string, to: string, milliseconds: number) {
  const element = grid();
  if (!element) return;
  element.style.transform = to;
  if (milliseconds) {
    const running = element.animate([{ transform: from }, { transform: to }], { duration: milliseconds, easing: 'cubic-bezier(.4, 0, .2, 1)' });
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
  if (element && active && duration(milliseconds)) element.style.transform = transform(active);
}

export function playZoomIn(milliseconds: unknown) {
  const from = grid()?.style.transform;
  if (from && from !== normal) animate(from, normal, duration(milliseconds));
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
    const icon = document.querySelector<HTMLImageElement>(`[data-runtime-record-id="${CSS.escape(card.id)}"] .window-icon`);
    if (icon?.complete && icon.naturalWidth) {
      const size = Math.min(16, cardWidth * .4, cardHeight * .4);
      brush.drawImage(icon, left + (cardWidth - size) / 2, top + (cardHeight - size) / 2, size, size);
    }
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
