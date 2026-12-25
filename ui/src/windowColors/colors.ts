// The Window colors page: one color for each program, kept by lib/WindowLook.ahk (WindowColors) in window-colors.ini.
// The dock of Workspaces and the handles of Window Stash use it. The rules of the colors stay in AHK; this file only has the shapes and words.

/** "auto": the main color of the program icon. "own": chosen in a color picker. "picked": taken from a picture of a window. */
export type WindowColorSource = "auto" | "own" | "picked";

export interface WindowColorRow {
  /** The process name in lower case, for example "code.exe". */
  program: string;
  /** The title of its front window, "" without a window. */
  title: string;
  hasWindow: boolean;
  /** A window that is not minimized, so its picture can be taken. */
  canPick: boolean;
  source: WindowColorSource;
  /** "#RRGGBB", or "" when it is not known (auto without an open window). */
  color: string;
  /** A PNG data address of the program icon, or "". */
  icon: string;
}

export interface WindowColorsReply { ok?: boolean | number; programs?: WindowColorRow[]; error?: string; [key: string]: unknown }

export const SOURCE_WORDS: Record<WindowColorSource, string> = { auto: "Auto", picked: "From window", own: "Custom" };

const SOURCES = new Set<WindowColorSource>(["auto", "own", "picked"]);

/** Clean rows from a host reply, sorted by program name. */
export function readRows(reply: WindowColorsReply | null | undefined): WindowColorRow[] {
  const rows = Array.isArray(reply?.programs) ? reply.programs : [];
  return rows
    .map(row => ({
      program: `${row?.program ?? ""}`.toLowerCase(),
      title: `${row?.title ?? ""}`,
      hasWindow: !!row?.hasWindow,
      canPick: !!row?.canPick,
      source: SOURCES.has(row?.source) ? row.source : "auto",
      color: /^#[0-9a-f]{6}$/i.test(`${row?.color ?? ""}`) ? `${row.color}`.toUpperCase() : "",
      icon: /^data:image\/png;base64,/.test(`${row?.icon ?? ""}`) ? row.icon : "",
    }))
    .filter(row => row.program)
    .sort((first, second) => first.program.localeCompare(second.program));
}

/** Why "From window" cannot be used for a row, or "" when it can. The browser preview says itself that it works only in the app. */
export function pickProblem(row: WindowColorRow): string {
  if (!row.hasWindow) return `No window of ${row.program} is open.`;
  if (!row.canPick) return `The windows of ${row.program} are minimized. Restore one to pick a color from it.`;
  return "";
}

/** A typed program name as WindowLook keeps it, or an error. The same rules as WindowColorSettings._program. */
export function programName(text: string): { program: string; error: string } {
  const program = text.trim().replace(/^exe:/i, "").toLowerCase();
  if (!program) return { program: "", error: "Type the name of the program file, for example code.exe." };
  if (program.length > 260 || /[\\/:*?"<>|=\u0000-\u001f]/.test(program)) return { program: "", error: `Cannot use "${text.trim()}". Use the name of the program file, for example code.exe.` };
  return { program, error: "" };
}

/** The words of a row for the search. */
export function rowWords(row: WindowColorRow): string {
  return [SOURCE_WORDS[row.source], row.color, row.title].filter(Boolean).join(", ");
}
