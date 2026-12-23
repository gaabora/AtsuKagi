// The own colors of the user and the theme files, on top of the shared theme editor.
import { THEME_TOKEN_GROUPS, formatThemeFile, parseThemeFile, themeNameProblem, type AppThemePalette, type AppThemeSelection, type ThemeColorGroup, type ThemeFolder } from "@karatala/karatala-ts/app-theme";
import { isOk, type HostBridge, type HostResult } from "../host/HostBridge";
import { themeBySetting } from "../theme";

/** mode is the value of the General setting DarkTheme as text, for example "-1" for Auto. */
export type ThemeSelection = AppThemeSelection<string>;

export function modeForPalette(palette: AppThemePalette): string {
  return Object.keys(themeBySetting).find(value => themeBySetting[Number(value)] === palette) ?? "-1";
}

/** theme.ini is a theme file with one more line, Name=, for the own theme that was chosen last. Empty text means no own colors and no own theme. */
export function formatOwnTheme(base: AppThemePalette, selection: Pick<ThemeSelection, "colors" | "name">): string {
  if (!selection.name && !Object.keys(selection.colors).length) return "";
  const text = formatThemeFile({ base, colors: selection.colors });
  return selection.name ? text.replace(/^Base=.*$/m, line => `${line}\nName=${selection.name}`) : text;
}

/** A damaged theme.ini never stops the page: the built-in theme shows, and the problem goes to the console. */
export function readOwnTheme(text: string | undefined): Pick<ThemeSelection, "colors" | "name"> {
  if (!text?.trim()) return { colors: {} };
  try {
    const { colors } = parseThemeFile("theme.ini", text), name = /^Name=(.*?)\r?$/m.exec(text)?.[1]?.trim();
    return name && !themeNameProblem(name) ? { colors, name } : { colors };
  } catch (error) {
    console.warn((error as Error).message);
    return { colors: {} };
  }
}

export function hostThemeFolder(host: HostBridge): ThemeFolder {
  const check = (result: HostResult) => { if (!isOk(result)) throw new Error(result.error || "The app did not change the theme files. Restart the app and try again."); };
  return {
    async list() {
      const reply = await host.getThemeFiles();
      check(reply);
      return reply.themes ?? [];
    },
    async write(name, text) { check(await host.saveThemeFile(name, text)); },
    async remove(name) { check(await host.deleteThemeFile(name)); },
  };
}

/** The shared colors, then the colors that only this application uses. The names are the same as in KoMandir, so a theme file works in both. */
const own = (name: string, text: string, note: string) => ({ name, text: [text, text] as const, note: [note, note] as const });
export const THEME_GROUPS: readonly ThemeColorGroup[] = [
  ...THEME_TOKEN_GROUPS,
  { title: ["Haribol!", "Haribol!"], colors: [
    own("workbench.border", "Lines", "Lines between rows and parts of a page"),
    own("status.delete", "Problems", "Errors and failed values"),
    own("status.changed", "Warnings", "Warnings in the log and in forms, orange icons"),
    own("status.left", "Blue icons", "Icons of pages and action groups"),
    own("status.right", "Purple icons", "Icons of pages and action groups"),
    own("status.newer", "Green icons", "Icons of pages and action groups"),
    own("syntax.type", "Teal icons", "Icons of pages and action groups"),
  ] },
];
