// Dark is the own KoMandir theme and Light is the shared Light theme. The main colors of both come from the shared module app-theme (theme-colors.json), the same for all applications.
// The json palettes (copied from KoMandir src/presets/) add the table, tab, editor and status colors. KoMandir src/appearance.ts has the same rules.
import { THEME_COLORS, applyThemePalette, completeThemeTokens, mixThemeColors, setThemeTokens, type AppThemePalette } from "@karatala/karatala-ts/app-theme";
import commanderColors from "./presets/palette-commander.json";
import lightColors from "./presets/palette-light.json";

export type ThemeMode = "dark" | "light";

/** "workbench.activeBackground" becomes "--theme-workbench-active-background", as appearanceVariable in KoMandir. */
export function themeVariable(key: string): string {
  return `--theme-${key.replace(/[A-Z]/g, character => `-${character.toLowerCase()}`).replaceAll(".", "-")}`;
}

/** The palette files also have these colors, but the styles read the shared tokens instead. */
const tokenOnlyKeys = new Set(["workbench.background", "workbench.surface", "workbench.foreground", "workbench.muted", "workbench.accent", "workbench.input"]);
function sharedPalette(mode: ThemeMode): AppThemePalette { return mode === "light" ? "light" : "komandir"; }

export function paletteFor(mode: ThemeMode): Record<string, string> {
  const tokens = completeThemeTokens(THEME_COLORS[sharedPalette(mode)]), popup = tokens.popup!, text = tokens.text!;
  // Raised and hover are the soft surfaces of rows and cards with normal text on them. Buttons use the neutral token.
  const workbench = { "workbench.raised": mixThemeColors(popup, text, 8), "workbench.hover": mixThemeColors(popup, text, 14) };
  const colors: Record<string, string> = { ...commanderColors, ...(mode === "light" ? lightColors : {}), ...workbench };
  colors["list.cursorForeground"] = colors["list.foreground"] ?? "";
  const variables = Object.fromEntries(Object.entries(colors).filter(([key]) => !tokenOnlyKeys.has(key)).map(([key, color]) => [themeVariable(key), color]));
  // Older Haribol styles read --delete for error text.
  return { ...variables, "--delete": colors["status.delete"] ?? "", "--ui-row-height": "26px" };
}

/**
 * The theme to show. The General setting DarkTheme is -1 (follow Windows), 0 (Light) or 1 (Dark), as in includes/AKGui.ahk.
 * For -1 the page follows prefers-color-scheme, which WebView2 takes from the Windows app mode, so a change in Windows applies at once.
 * Without the setting the page uses the theme that AHK sent.
 */
export function resolveThemeMode(setting: unknown, hostTheme: unknown, systemDark: boolean): ThemeMode {
  const known = setting !== undefined && setting !== null && `${setting}`.trim() !== "";
  const value = Number(setting);
  if (known && value === 1) return "dark";
  if (known && value === 0) return "light";
  if (known && value === -1) return systemDark ? "dark" : "light";
  return hostTheme === "dark" ? "dark" : "light";
}

export function applyTheme(mode: ThemeMode): void {
  const root = document.documentElement, palette = paletteFor(mode);
  root.dataset.karatalaTheme = "komandir";
  applyThemePalette(root, sharedPalette(mode));
  setThemeTokens(root, { selection: palette["--theme-list-selection-background"], "on-selection": palette["--theme-list-selection-foreground"] });
  for (const [name, value] of Object.entries(palette)) root.style.setProperty(name, value);
}
