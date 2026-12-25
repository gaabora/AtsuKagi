// Invented window colors for the preview with ?scenario= and for the tests. Icons are left out: the page then shows the first letter.
import type { WindowColorRow } from "./colors";

/** The color that auto gives for each example program with a window. */
export const EXAMPLE_AUTO_COLORS: Record<string, string> = { "code.exe": "#3A96DD", "explorer.exe": "#E8B84A", "firefox.exe": "#E66000", "windowsterminal.exe": "#8A8A8A" };

export function exampleWindowColors(): WindowColorRow[] {
  return [
    { program: "code.exe", title: "settings.ts - Haribol - Visual Studio Code", hasWindow: true, canPick: true, source: "auto", color: EXAMPLE_AUTO_COLORS["code.exe"]!, icon: "" },
    { program: "explorer.exe", title: "Downloads", hasWindow: true, canPick: false, source: "auto", color: EXAMPLE_AUTO_COLORS["explorer.exe"]!, icon: "" },
    { program: "firefox.exe", title: "Mozilla Firefox", hasWindow: true, canPick: true, source: "picked", color: "#C13584", icon: "" },
    { program: "slack.exe", title: "", hasWindow: false, canPick: false, source: "own", color: "#4A9C6D", icon: "" },
    { program: "windowsterminal.exe", title: "PowerShell", hasWindow: true, canPick: true, source: "own", color: "#2F80ED", icon: "" },
  ];
}
