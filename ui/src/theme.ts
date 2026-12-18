// KoMandir palette roles for the settings window: Commander for dark mode and KoMandir Light for light mode.
// Sources: vendor/shared/demo/src/palettes.json and the raised/hover derivation in KomandirTheme.svelte.
// The host decides light or dark through state.theme; this file only maps that choice to CSS roles.

export type ThemeMode = "dark" | "light";

type Source = { background: string; surface: string; foreground: string; muted: string; border: string; accent: string; input: string; selection: string; onSelection: string; danger: string; warning: string; success: string };

const sources: Record<ThemeMode, Source> = {
  // KoMandir Commander.
  dark: { background: "#181818", surface: "#222222", foreground: "#ffffff", muted: "#aaaaaa", border: "#555555", accent: "#f74a2b", input: "#080808", selection: "#ffb22e", onSelection: "#000000", danger: "#ef7272", warning: "#ff8a2b", success: "#62dc91" },
  // KoMandir Light.
  light: { background: "#e8e8e8", surface: "#f4f4f4", foreground: "#202020", muted: "#656565", border: "#b6b6b6", accent: "#006e87", input: "#ffffff", selection: "#c9dfff", onSelection: "#102b50", danger: "#b62020", warning: "#a74a00", success: "#23793f" },
};

const mix = (base: string, other: string, percent: number) => `color-mix(in srgb, ${base}, ${other} ${percent}%)`;

export function paletteFor(mode: ThemeMode): Record<string, string> {
  const s = sources[mode];
  const light = mode === "light";
  return {
    "--theme-workbench-background": s.background, "--theme-workbench-surface": s.surface,
    "--theme-workbench-raised": mix(s.surface, s.foreground, light ? 16 : 12),
    "--theme-workbench-hover": mix(s.surface, s.foreground, light ? 24 : 18),
    "--theme-workbench-foreground": s.foreground, "--theme-workbench-muted": s.muted,
    "--theme-workbench-input": s.input, "--theme-workbench-border": s.border, "--theme-workbench-accent": s.accent,
    "--theme-list-selectionBackground": s.selection, "--theme-list-selectionForeground": s.onSelection,
    "--theme-status-delete": s.danger, "--delete": s.danger, "--theme-status-changed": s.warning, "--theme-status-newer": s.success,
    // Dark KoMandir keeps white text on the accent and the input color for fields in popups, as in the shared demo.
    ...(light ? {} : { "--karatala-color-popup-field": s.input, "--karatala-color-on-accent": "#ffffff" }),
  };
}

const appliedProperties = new Set<string>();

export function applyTheme(mode: ThemeMode): void {
  const root = document.documentElement;
  for (const name of appliedProperties) root.style.removeProperty(name);
  appliedProperties.clear();
  for (const [name, value] of Object.entries(paletteFor(mode))) { root.style.setProperty(name, value); appliedProperties.add(name); }
  root.dataset.uiTheme = mode;
  root.style.colorScheme = mode;
}
