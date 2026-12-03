import type { Space, WindowCard } from './protocol';

export function outlineSpaces(spaces: Space[]) {
  return spaces.map(space => ({ ...space, cards: space.cards.filter(card => !card.unsupported) })).filter(space => space.cards.length);
}

export function windowOutline(card: Pick<WindowCard, 'outlineOverride' | 'borderColor'>, accent: string) {
  if (card.outlineOverride) return { color: card.outlineOverride, source: 'Custom color' };
  if (card.borderColor) return { color: card.borderColor, source: 'Window border' };
  if (accent) return { color: accent, source: 'App icon' };
  return { color: '#DDEBFF', source: 'Default color' };
}

// Pick a common visible color. Give colored pixels more weight than gray icon backgrounds.
export function iconAccent(pixels: Uint8ClampedArray): string {
  const bins = new Map<number, { red: number; green: number; blue: number; count: number; weight: number }>();
  for (let offset = 0; offset + 3 < pixels.length; offset += 4) {
    const [red, green, blue, alpha] = pixels.subarray(offset, offset + 4);
    if (alpha < 128) continue;
    const bucket = ((red >> 5) << 6) | ((green >> 5) << 3) | (blue >> 5);
    const bin = bins.get(bucket) ?? { red: 0, green: 0, blue: 0, count: 0, weight: 0 };
    bin.red += red; bin.green += green; bin.blue += blue; bin.count++;
    bin.weight += alpha * (16 + Math.max(red, green, blue) - Math.min(red, green, blue));
    bins.set(bucket, bin);
  }
  let best: ReturnType<typeof bins.get>;
  for (const bin of bins.values()) if (!best || bin.weight > best.weight) best = bin;
  if (!best) return '';
  const { red, green, blue, count } = best;
  return '#' + [red, green, blue].map(channel => Math.round(channel / count).toString(16).padStart(2, '0')).join('').toUpperCase();
}

// Use only the already loaded app icon, not the thumbnail. Keep failed samples in the same bounded cache.
const iconColors = new Map<string, string>();
let brush: CanvasRenderingContext2D | null = null;
export function loadedIconAccent(image: HTMLImageElement): string {
  const source = image.getAttribute('src');
  if (!source || !image.complete || !image.naturalWidth) return '';
  const cached = iconColors.get(source);
  if (cached !== undefined) return cached;
  let accent = '';
  try {
    if (!brush) {
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = 16;
      brush = canvas.getContext('2d', { willReadFrequently: true });
    }
    if (brush) {
      brush.clearRect(0, 0, 16, 16);
      brush.drawImage(image, 0, 0, 16, 16);
      accent = iconAccent(brush.getImageData(0, 0, 16, 16).data);
    }
  } catch { /* The neutral ring needs no icon. */ }
  if (iconColors.size >= 32) iconColors.delete(iconColors.keys().next().value!);
  iconColors.set(source, accent);
  return accent;
}
