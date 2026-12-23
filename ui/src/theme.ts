// All five shared themes. The main colors come from the shared module app-theme (theme-colors.json), the same for all applications.
// The json palettes (copied from KoMandir src/presets/) add the table, tab, editor and status colors. KoMandir src/appearance.ts has the same rules.
import { THEME_COLORS, applyThemePalette, completeThemeTokens, mixThemeColors, setThemeTokens, type AppThemePalette } from "@karatala/karatala-ts/app-theme";
import commanderColors from "./presets/palette-commander.json";
import darkColors from "./presets/palette-dark.json";
import lightColors from "./presets/palette-light.json";
import rachanaColors from "./presets/palette-rachana.json";
import shravanamColors from "./presets/palette-shravanam.json";

/** The values of the General setting DarkTheme, the same as the options in includes/AKApp.ahk. AHK reads 0 as light and any other number as dark. */
const themeBySetting: Readonly<Record<number, AppThemePalette>> = { 0: "light", 1: "komandir", 2: "rachana", 3: "shravanam", 4: "dark" };
/** The table, tab, editor and status colors of each theme over the KoMandir colors. */
const ownColors: Readonly<Record<AppThemePalette, Record<string, string>>> = { komandir: {}, rachana: rachanaColors, shravanam: shravanamColors, dark: darkColors, light: lightColors };

/** "workbench.activeBackground" becomes "--theme-workbench-active-background", as appearanceVariable in KoMandir. */
export function themeVariable(key: string): string {
  return `--theme-${key.replace(/[A-Z]/g, character => `-${character.toLowerCase()}`).replaceAll(".", "-")}`;
}

/** The palette files also have these colors, but the styles read the shared tokens instead. */
const tokenOnlyKeys = new Set(["workbench.background", "workbench.surface", "workbench.foreground", "workbench.muted", "workbench.accent", "workbench.input"]);

export function paletteFor(theme: AppThemePalette): Record<string, string> {
  const tokens = completeThemeTokens(THEME_COLORS[theme]), popup = tokens.popup!, text = tokens.text!;
  // Raised and hover are the soft surfaces of rows and cards with normal text on them. Buttons use the neutral token.
  const workbench = { "workbench.raised": mixThemeColors(popup, text, 8), "workbench.hover": mixThemeColors(popup, text, 14) };
  const colors: Record<string, string> = { ...commanderColors, ...ownColors[theme], ...workbench };
  colors["list.cursorForeground"] = colors["list.foreground"] ?? "";
  const variables = Object.fromEntries(Object.entries(colors).filter(([key]) => !tokenOnlyKeys.has(key)).map(([key, color]) => [themeVariable(key), color]));
  // Older Haribol styles read --delete for error text.
  return { ...variables, "--delete": colors["status.delete"] ?? "", "--ui-row-height": "26px" };
}

/**
 * The theme to show. The General setting DarkTheme is -1 (follow Windows: Light or KoMandir) or a number of themeBySetting.
 * For -1 the page follows prefers-color-scheme, which WebView2 takes from the Windows app mode, so a change in Windows applies at once.
 * Without the setting the page uses the theme that AHK sent.
 */
export function resolveTheme(setting: unknown, hostTheme: unknown, systemDark: boolean): AppThemePalette {
  const known = setting !== undefined && setting !== null && `${setting}`.trim() !== "";
  const value = Number(setting);
  if (known && value === -1) return systemDark ? "komandir" : "light";
  return (known ? themeBySetting[value] : undefined) ?? (hostTheme === "dark" ? "komandir" : "light");
}

export function applyTheme(theme: AppThemePalette): void {
  const root = document.documentElement, palette = paletteFor(theme);
  root.dataset.karatalaTheme = "komandir";
  applyThemePalette(root, theme);
  setThemeTokens(root, { selection: palette["--theme-list-selection-background"], "on-selection": palette["--theme-list-selection-foreground"] });
  for (const [name, value] of Object.entries(palette)) root.style.setProperty(name, value);
}
