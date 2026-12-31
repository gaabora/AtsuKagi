// The host calls of the Programs page. Only the Rust version has them (native/windows/src/programs_host.rs), so they are not in HostBridge.ts,
// whose calls must exist in the AutoHotkey version too. The page shows only when the state of the settings has hasPrograms.
import { hasWebViewHost, parseHostResult, type HostResult } from "../host/HostBridge";
import { ExampleProgramsHost } from "./ExampleProgramsHost";

export interface ProgramRow {
  path: string;
  name: string;
  description: string;
  /** The file that starts: path itself, or the target of an app of the start menu. */
  file: string;
}

/** Why a program shows or not. place is the number of the rule or of the folder. */
export type WhyKind = "mark" | "rule" | "folder" | "system";
export type Decision = [shows: boolean, kind: WhyKind, place: number];

export interface ProgramFolder { path: string; depth: number; types: string[]; show: boolean; programs: number | null; closed: number }

export interface ProgramsReply extends HostResult {
  /** The number of the rows. The host sends rows only when the page has another number. */
  list: number;
  reading: boolean;
  /** The file programs.json cannot be used. Nothing can change then. */
  problem: string;
  /** How many moves of marks can go back. */
  undo: number;
  folders: ProgramFolder[];
  rules: string[];
  /** Path to the short names of the program, for example "ps, photo". Only programs that have some. */
  shortNames: Record<string, string>;
  /** Path to the number of times that the user chose the program in the search. */
  uses: Record<string, number>;
  /** The search remembers the use of some program or action. */
  hasUse: boolean;
  /** One for each row, in the order of the rows. */
  decisions: Decision[];
  rows?: ProgramRow[];
}

export interface PreviewReply extends HostResult { places?: number[] }
export interface IconsReply extends HostResult { icons?: Record<string, string> }

export interface ProgramsHost {
  get(list: number): Promise<ProgramsReply>;
  /** Reads all programs and their files again. */
  readAgain(list: number): Promise<ProgramsReply>;
  /** null takes the marks away, so the rules decide again. */
  mark(list: number, paths: string[], shows: boolean | null): Promise<ProgramsReply>;
  undoMarks(list: number): Promise<ProgramsReply>;
  saveRules(list: number, rules: string[]): Promise<ProgramsReply>;
  /** The rows that change with this rule, at the end of the list or in the place of another rule. An error for a wrong rule. */
  preview(rule: string, replaces: number | null): Promise<PreviewReply>;
  /** Only folders that are in the list already. */
  saveFolders(list: number, folders: ProgramFolder[]): Promise<ProgramsReply>;
  /** Opens the folder dialog of Windows. */
  addFolder(list: number): Promise<ProgramsReply>;
  /** A space or a comma is between the names. A name that another program has is an error. */
  saveShortNames(list: number, path: string, names: string): Promise<ProgramsReply>;
  /** null forgets the use of all programs and actions. */
  forgetUse(list: number, path: string | null): Promise<ProgramsReply>;
  /** "" for a program without an icon. */
  icons(paths: string[]): Promise<IconsReply>;
}

/** The start script of the Rust version gives every call as a message (PAGE_SCRIPT in native/core/src/settings_window.rs), so lists go as they are. */
class RustProgramsHost implements ProgramsHost {
  private async call(name: string, ...args: unknown[]): Promise<HostResult> {
    const host = window.chrome?.webview?.hostObjects?.sync;
    const run = host?.[name];
    if (typeof run !== "function") throw new Error(`${name} is not available in this version`);
    return parseHostResult(await run.apply(host, args));
  }

  get(list: number) { return this.call("GetPrograms", list) as Promise<ProgramsReply>; }
  readAgain(list: number) { return this.call("ReadPrograms", list) as Promise<ProgramsReply>; }
  mark(list: number, paths: string[], shows: boolean | null) { return this.call("MarkPrograms", list, paths, shows) as Promise<ProgramsReply>; }
  undoMarks(list: number) { return this.call("UndoProgramMarks", list) as Promise<ProgramsReply>; }
  saveRules(list: number, rules: string[]) { return this.call("SaveProgramRules", list, rules) as Promise<ProgramsReply>; }
  preview(rule: string, replaces: number | null) { return this.call("PreviewProgramRule", rule, replaces) as Promise<PreviewReply>; }
  saveFolders(list: number, folders: ProgramFolder[]) { return this.call("SaveProgramFolders", list, folders.map(({ path, depth, types, show }) => ({ path, depth, types: [...types], show }))) as Promise<ProgramsReply>; }
  addFolder(list: number) { return this.call("AddProgramFolder", list) as Promise<ProgramsReply>; }
  saveShortNames(list: number, path: string, names: string) { return this.call("SaveProgramShortNames", list, path, names) as Promise<ProgramsReply>; }
  forgetUse(list: number, path: string | null) { return this.call("ForgetProgramUse", list, path) as Promise<ProgramsReply>; }
  icons(paths: string[]) { return this.call("GetProgramIcons", paths) as Promise<IconsReply>; }
}

export const createProgramsHost = (): ProgramsHost => hasWebViewHost() ? new RustProgramsHost() : new ExampleProgramsHost();
