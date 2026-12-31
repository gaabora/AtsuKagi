// Invented programs for the browser preview, kept in memory. The rules are a short copy of native/core/src/programs.rs, enough to try the page; the Rust core has the real ones.
import type { Decision, IconsReply, PreviewReply, ProgramFolder, ProgramRow, ProgramsHost, ProgramsReply } from "./host";

const START_MENU = "shell:AppsFolder\\";
const READING_MS = 600;

interface ExampleRule { shows: boolean; fits(row: ProgramRow): boolean }

const normal = (text: string) => text.replaceAll("/", "\\").toLowerCase();
const fileName = (path: string) => path.split("\\").at(-1) ?? path;
const hasIcon = (row: ProgramRow) => !/^tool\d*[05]$/i.test(row.name);

/** The rule, or the text of its problem. */
function parseRule(text: string): ExampleRule | string {
  const [, verb = "", rest = ""] = /^\s*(\S*)\s*(.*?)\s*$/.exec(text) ?? [];
  if (!/^(hide|show)$/i.test(verb)) return `a rule starts with hide or show, not with ${verb}`;
  const tests: ((row: ProgramRow) => boolean)[] = [];
  for (const part of rest.split(/ \+(?=(?:name|exe|path|description)~?:|icon:)/i)) {
    const colon = part.indexOf(":");
    if (colon < 0) return `"${part}" needs a kind, for example name:${part}`;
    const kind = part.slice(0, colon).trim().toLowerCase(), value = part.slice(colon + 1).trim(), base = kind.replace(/~$/, "");
    if (!value) return `${kind}: has no text`;
    if (kind === "icon") {
      if (value.toLowerCase() !== "none") return "icon: knows only none";
      tests.push(row => !hasIcon(row));
      continue;
    }
    if (!["name", "exe", "path", "description"].includes(base)) return `${base}: is not known`;
    const read = (row: ProgramRow) => base === "name" ? row.name : base === "description" ? row.description : base === "exe" ? fileName(row.file) : row.file;
    if (kind.endsWith("~")) {
      try {
        const expression = new RegExp(value, "i");
        tests.push(row => expression.test(read(row)));
      } catch { return "the expression has an error"; }
    } else if (base === "exe" || /[*?]/.test(value)) {
      const expression = new RegExp(`^${normal(value).replace(/[.+^${}()|[\]\\]/g, "\\$&").replaceAll("*", ".*").replaceAll("?", ".")}$`);
      tests.push(row => expression.test(normal(read(row))));
    } else tests.push(row => normal(read(row)).includes(normal(value)));
  }
  return { shows: verb.toLowerCase() === "show", fits: row => tests.every(test => test(row)) };
}

const NAMES = ["Paint", "Notes", "Music Player", "Photo Viewer", "Terminal", "Calculator", "Archive Tool", "Code Editor", "Mail", "Calendar"];

function startMenu(): ProgramRow[] {
  return [...NAMES, "Uninstall Music Player", "Photo Viewer Help", "Readme"].map((name, idx) => ({ path: `${START_MENU}Example.${idx}`, name, description: `${name} for the examples`, file: `C:\\Program Files\\${name}\\${normal(name).replaceAll(" ", "")}.exe` }));
}

function folderPrograms(path: string, count: number): ProgramRow[] {
  return Array.from({ length: count }, (_, idx) => {
    const name = idx % 40 === 7 ? `unins${`${idx}`.padStart(3, "0")}` : idx % 50 === 9 ? `help${idx}` : `tool${idx}`;
    const file = `${path}\\${idx % 3 ? `Pack ${idx % 12}\\` : ""}${name}.exe`;
    return { path: file, name, description: idx % 4 ? `Example tool number ${idx}` : "", file };
  });
}

export class ExampleProgramsHost implements ProgramsHost {
  private folders: ProgramFolder[] = [{ path: "C:\\Tools", depth: 2, types: ["exe", "lnk"], show: true, programs: 1200, closed: 2 }];
  private rules = ["hide name:unins"];
  private marks = new Map<string, boolean>();
  private shortNames: Record<string, string> = { [`${START_MENU}Example.0`]: "pt", [`${START_MENU}Example.7`]: "code, ed" };
  private uses: Record<string, number> = { [`${START_MENU}Example.0`]: 3, [`${START_MENU}Example.4`]: 128 };
  private history: [string, boolean | undefined][][] = [];
  private rows: ProgramRow[] = [];
  private list = 0;
  private readyAt = 0;
  private started = false;

  private read(): void {
    this.started = true;
    this.readyAt = Date.now() + READING_MS;
    this.rows = [...startMenu(), ...this.folders.flatMap(folder => folderPrograms(folder.path, folder.programs ?? 0))];
    this.list += 1;
  }

  private decide(rules: ExampleRule[], row: ProgramRow): Decision {
    const mark = this.marks.get(row.path);
    if (mark !== undefined) return [mark, "mark", 0];
    const rule = rules.findLastIndex(entry => entry.fits(row));
    if (rule >= 0) return [rules[rule]!.shows, "rule", rule];
    const folder = this.folders.findIndex(entry => row.path.startsWith(`${entry.path}\\`));
    return folder >= 0 ? [this.folders[folder]!.show, "folder", folder] : [true, "system", 0];
  }

  private parsed(texts: string[]): ExampleRule[] { return texts.map(parseRule).filter(rule => typeof rule !== "string"); }

  private reply(list: number): ProgramsReply {
    const rules = this.parsed(this.rules);
    return structuredClone({ ok: true, list: this.list, reading: Date.now() < this.readyAt, problem: "", undo: this.history.length, folders: this.folders, rules: this.rules, shortNames: this.shortNames, uses: this.uses, hasUse: Object.keys(this.uses).length > 0, decisions: this.rows.map(row => this.decide(rules, row)), ...(list === this.list ? {} : { rows: this.rows }) });
  }

  private failure(list: number, error: string): ProgramsReply { return { ...this.reply(list), ok: false, error }; }

  async get(list: number) {
    if (!this.started) this.read();
    return this.reply(list);
  }

  async readAgain(list: number) { this.read(); return this.reply(list); }

  async mark(list: number, paths: string[], shows: boolean | null) {
    this.history.push(paths.map(path => [path, this.marks.get(path)]));
    for (const path of paths) if (shows === null) this.marks.delete(path); else this.marks.set(path, shows);
    return this.reply(list);
  }

  async undoMarks(list: number) {
    for (const [path, shows] of this.history.pop()?.reverse() ?? []) if (shows === undefined) this.marks.delete(path); else this.marks.set(path, shows);
    return this.reply(list);
  }

  async saveRules(list: number, rules: string[]) {
    const problem = rules.map(parseRule).find(rule => typeof rule === "string");
    if (typeof problem === "string") return this.failure(list, problem);
    this.rules = [...rules];
    return this.reply(list);
  }

  async preview(text: string, replaces: number | null): Promise<PreviewReply> {
    const rule = parseRule(text);
    if (typeof rule === "string") return { ok: false, error: rule };
    const before = this.parsed(this.rules), after = [...before];
    if (replaces === null) after.push(rule); else after[replaces] = rule;
    return { ok: true, places: this.rows.flatMap((row, idx) => this.decide(before, row)[0] === this.decide(after, row)[0] ? [] : [idx]) };
  }

  async saveFolders(list: number, folders: ProgramFolder[]) {
    if (folders.some(folder => !folder.types.length)) return this.failure(list, "A folder needs a file type, for example exe.");
    const places = (entries: ProgramFolder[]) => JSON.stringify(entries.map(({ path, depth, types }) => [path, depth, types]));
    const isNew = places(folders) !== places(this.folders);
    this.folders = structuredClone(folders);
    if (isNew) this.read();
    return this.reply(list);
  }

  async addFolder(list: number) {
    this.folders.push({ path: `D:\\Example ${this.folders.length}`, depth: 2, types: ["exe", "lnk"], show: true, programs: 25, closed: 0 });
    this.read();
    return this.reply(list);
  }

  async saveShortNames(list: number, path: string, text: string) {
    const names = [...new Set(text.split(/[\s,;]+/).filter(Boolean))];
    for (const [other, taken] of Object.entries(this.shortNames)) {
      const name = other === path ? undefined : taken.split(", ").find(known => names.some(entry => entry.toLowerCase() === known.toLowerCase()));
      if (name) return this.failure(list, `${name} is a short name of ${this.rows.find(row => row.path === other)?.name} already (${other}).`);
    }
    if (names.length) this.shortNames[path] = names.join(", "); else delete this.shortNames[path];
    return this.reply(list);
  }

  async forgetUse(list: number, path: string | null) {
    if (path === null) this.uses = {}; else delete this.uses[path];
    return this.reply(list);
  }

  async icons(paths: string[]): Promise<IconsReply> {
    const known = new Map(this.rows.map(row => [row.path, row]));
    const picture = (row: ProgramRow) => `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect x="3" y="3" width="26" height="26" rx="6" fill="hsl(${row.name.length * 47 % 360} 55% 50%)"/></svg>`)}`;
    return { ok: true, icons: Object.fromEntries(paths.map(path => { const row = known.get(path); return [path, row && hasIcon(row) ? picture(row) : ""]; })) };
  }
}
