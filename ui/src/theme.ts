// KoMandir palettes for the settings window, applied the same way as KoMandir does it.
// Dark is the KoMandir default "commander" palette; light is "commander" with the KoMandir "light" palette over it.
// Sources (copied unchanged into src/presets/) and logic: KoMandir src/presets/palette-commander.json (72ce479), palette-light.json (41c3517),
// resolveAppearance and appearanceVariable in src/appearance.ts, and applyAppearance in src/web/appearance.ts (KoMandir 9624864).
// komandir.css maps these --theme-* colors to the --karatala-* roles that the shared components read.
import { APP_THEME_ROLES_ATTRIBUTE, SHARED_THEME_COLORS, appThemeRoles } from "@karatala/karatala-ts/app-theme";
import commanderColors from "./presets/palette-commander.json";
import lightColors from "./presets/palette-light.json";

export type ThemeMode = "dark" | "light";

/** "workbench.activeBackground" becomes "--theme-workbench-active-background", as appearanceVariable in KoMandir. */
export function themeVariable(key: string): string {
  return `--theme-${key.replace(/[A-Z]/g, character => `-${character.toLowerCase()}`).replaceAll(".", "-")}`;
}

export function paletteFor(mode: ThemeMode): Record<string, string> {
  // Light takes its main colors from the shared Light theme of all applications, as KoMandir resolveAppearance does.
  // The derived control, hover and muted colors come from the shared theme roles, as in KoMandir appearance.ts.
  const shared = SHARED_THEME_COLORS.light, roles = appThemeRoles(shared, "light");
  const sharedLight = { "workbench.background": shared.background, "workbench.surface": shared.popup, "workbench.raised": roles["--karatala-color-control"], "workbench.hover": roles["--karatala-color-control-hover"], "workbench.foreground": shared.text, "workbench.muted": roles["--karatala-color-muted"], "workbench.accent": shared.accent, "workbench.input": shared.field };
  const colors: Record<string, string> = { ...commanderColors, ...(mode === "light" ? { ...lightColors, ...sharedLight } : {}) };
  colors["list.cursorForeground"] = colors["list.foreground"] ?? "";
  const variables = Object.fromEntries(Object.entries(colors).map(([key, color]) => [themeVariable(key), color]));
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

const appliedProperties = new Set<string>();

export function applyTheme(mode: ThemeMode): void {
  const root = document.documentElement;
  for (const name of appliedProperties) root.style.removeProperty(name);
  appliedProperties.clear();
  // Light is the shared Light theme, so it also sets the shared roles directly, as KoMandir does. Dark stays the own KoMandir Commander palette.
  const roles = mode === "light" ? appThemeRoles(SHARED_THEME_COLORS.light, "light") : {};
  for (const [name, value] of Object.entries({ ...paletteFor(mode), ...roles })) { root.style.setProperty(name, value); appliedProperties.add(name); }
  root.toggleAttribute(APP_THEME_ROLES_ATTRIBUTE, mode === "light");
  root.dataset.karatalaTheme = "komandir";
  root.dataset.uiTheme = mode;
  root.style.colorScheme = mode;
}
