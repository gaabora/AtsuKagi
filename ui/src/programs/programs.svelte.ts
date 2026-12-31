// The state of the Programs page. The host has the rules and the file; each change is one call, and its answer is the new state.
import { isOk } from "../host/HostBridge";
import type { SaveResult } from "../settings/store.svelte";
import type { ProgramRow, ProgramsHost, ProgramsReply } from "./host";

/** While the host reads, the page asks again after this time. */
const ASK_AGAIN_MS = 300;

export class ProgramsModel {
  state = $state.raw<ProgramsReply | null>(null);
  rows = $state.raw<ProgramRow[]>([]);
  /** Path to picture address, "" for a program without an icon. */
  icons = $state.raw<Record<string, string>>({});
  error = $state("");
  private list = -1;
  private last: Promise<unknown> = Promise.resolve();
  private timer: ReturnType<typeof setTimeout> | undefined;
  private isClosed = false;
  private isReadingIcons = false;
  private wantedIcons: string[] = [];

  constructor(readonly host: ProgramsHost) {}

  /** The calls go one after another, so an old answer never replaces a new one. */
  private run(call: () => Promise<ProgramsReply>): Promise<SaveResult> {
    const next = this.last.then(async (): Promise<SaveResult> => {
      try {
        const reply = await call();
        if (this.isClosed) return { ok: true };
        if (!isOk(reply)) return { ok: false, error: reply?.error || "The change was not saved." };
        this.apply(reply);
        return { ok: true };
      } catch (error) {
        return { ok: false, error: (error as Error).message };
      }
    });
    this.last = next;
    return next;
  }

  private apply(reply: ProgramsReply): void {
    if (reply.rows) { this.rows = reply.rows; this.list = reply.list; }
    this.state = reply;
    clearTimeout(this.timer);
    if (reply.reading) this.timer = setTimeout(() => void this.load(), ASK_AGAIN_MS);
  }

  /** For a call without a place of its own for the problem. */
  private async show(result: Promise<SaveResult>): Promise<SaveResult> {
    const { ok, error = "" } = await result;
    this.error = error;
    return { ok, error };
  }

  load() { return this.show(this.run(() => this.host.get(this.list))); }
  readAgain() { this.icons = {}; return this.show(this.run(() => this.host.readAgain(this.list))); }
  mark(paths: string[], shows: boolean | null) { return this.show(this.run(() => this.host.mark(this.list, paths, shows))); }
  undo() { return this.show(this.run(() => this.host.undoMarks(this.list))); }
  addFolder() { return this.show(this.run(() => this.host.addFolder(this.list))); }
  saveFolders(folders: ProgramsReply["folders"]) { return this.show(this.run(() => this.host.saveFolders(this.list, folders))); }
  /** The table shows a problem beside the names. */
  saveShortNames(path: string, names: string) { return this.run(() => this.host.saveShortNames(this.list, path, names)); }
  forgetUse(path: string) { return this.show(this.run(() => this.host.forgetUse(this.list, path))); }
  /** The question that asks first shows a problem. */
  forgetAllUse() { return this.run(() => this.host.forgetUse(this.list, null)); }
  saveRules(rules: string[]) { return this.run(() => this.host.saveRules(this.list, rules)); }

  /** Reads the icons of the rows on the screen. Rows that left the screen before their turn are not read. */
  async wantIcons(paths: string[]): Promise<void> {
    this.wantedIcons = paths.filter(path => !(path in this.icons));
    if (this.isReadingIcons) return;
    this.isReadingIcons = true;
    while (this.wantedIcons.length && !this.isClosed) {
      const batch = this.wantedIcons;
      this.wantedIcons = [];
      // A path without an answer gets "", so nobody asks for it again.
      const none = Object.fromEntries(batch.map(path => [path, ""]));
      const reply = await this.host.icons(batch).catch(() => null);
      this.icons = { ...this.icons, ...none, ...reply?.icons };
      this.wantedIcons = this.wantedIcons.filter(path => !(path in this.icons));
    }
    this.isReadingIcons = false;
  }

  close(): void {
    this.isClosed = true;
    clearTimeout(this.timer);
  }
}
