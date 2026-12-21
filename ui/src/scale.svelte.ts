// The zoom of the document (UI Scale on the General page) times the device pixel ratio (Windows display scale).
// Icons use it to keep whole device pixels: Papirus art is drawn on a 16 px grid, and 13.6 px (16 px at 85 %) blurs it.
class PixelScale {
  zoom = $state(1);
  ratio = $state(typeof window === "undefined" ? 1 : window.devicePixelRatio || 1);

  constructor() {
    if (typeof window === "undefined") return;
    // A change of the Windows display scale or of the browser zoom changes devicePixelRatio.
    const watch = () => {
      const query = window.matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`);
      query.addEventListener("change", () => { this.ratio = window.devicePixelRatio || 1; watch(); }, { once: true });
    };
    watch();
  }

  /** A CSS size near `size` that gives a whole number of device pixels. */
  snap(size: number): number {
    const factor = this.zoom * this.ratio;
    return Math.max(1, Math.round(size * factor)) / factor;
  }
}

export const pixelScale = new PixelScale();
