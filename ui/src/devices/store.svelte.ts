// The state of the Device Input page. The core has the state: the page asks for it four times a second and gets it only when it is new.
import { isOk, type HostResult } from "../host/HostBridge";
import { actionCatalog, catalogLookup, type CatalogAction } from "../actions/actionForm";
import { parameterProblems } from "../settings/store.svelte";
import type { ParameterProblem, SettingsState } from "../settings/types";
import type { DeviceHost } from "./host";
import type { DeviceState } from "./types";

export type Section = "devices" | "diagnostics";
/** The part of the settings state that this page gets: the theme and the list of the actions. */
export type PageLook = Pick<SettingsState, "generalPage" | "plugins" | "theme" | "ownTheme">;
const POLL_MS = 250;
/** Nobody sees a minimized window. */
const HIDDEN_POLL_MS = 2000;

/** RemapKeyTo changes a key only as a hotkey. For a device it sends the key. */
const forDevices = (item: CatalogAction): CatalogAction => item.key === "RemapKeyTo" ? { ...item, label: "Send a key", action: { ...item.action, label: "Send a key", description: "Sends one key press to the active app. Windows still gets the own input of the device, except the keys that are only for Haribol." } } : item;

export class DeviceStore {
  look = $state.raw<PageLook | null>(null);
  state = $state.raw<DeviceState | null>(null);
  section = $state<Section>("devices");
  /** The last problem of a call that has no place of its own. */
  error = $state("");
  catalog = $derived(actionCatalog(this.look?.generalPage, this.look?.plugins?.pages ?? []).map(forDevices));
  lookup = $derived(catalogLookup(this.catalog));
  group = $derived(this.state?.groups.find(group => group.id === this.state?.selected));
  isGroupRunning = $derived(!!this.group?.inputs.some(input => input.isRunning));
  /** Asks about unsaved changes. True: go on. */
  private leaveGuard: (() => Promise<boolean>) | null = null;
  private version = 0;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private isStopped = true;

  constructor(readonly host: DeviceHost) {}

  start(): () => void {
    this.isStopped = false;
    void this.poll();
    return () => { this.isStopped = true; clearTimeout(this.timer); };
  }

  private async poll(): Promise<void> {
    await this.read();
    if (!this.isStopped) this.timer = setTimeout(() => void this.poll(), document.hidden ? HIDDEN_POLL_MS : POLL_MS);
  }

  async read(): Promise<void> {
    const reply = await this.ask("GetState", this.version, this.section);
    if (!isOk(reply)) { this.error = reply.error || "The devices could not be read."; return; }
    // Two reads can end in another order than they began.
    if (reply.state && Number(reply.version) >= this.version) {
      this.version = Number(reply.version);
      this.state = reply.state as DeviceState;
    }
  }

  private async ask(name: string, ...args: unknown[]): Promise<HostResult> {
    try {
      return await this.host.call(name, ...args);
    } catch (error) {
      return { ok: false, error: (error as Error).message };
    }
  }

  /** Runs a call and shows its result at once. The answer has the problem, which the status line of the core has too. */
  async call(name: string, ...args: unknown[]): Promise<HostResult> {
    this.error = "";
    const reply = await this.ask(name, ...args);
    await this.read();
    return reply;
  }

  async checkAction(text: string): Promise<ParameterProblem[]> {
    return parameterProblems(await this.ask("CheckAction", text));
  }

  async canLeave(): Promise<boolean> { return this.leaveGuard ? this.leaveGuard() : true; }

  async show(section: Section): Promise<void> {
    if (section === this.section || !await this.canLeave()) return;
    this.section = section;
    // Finding and watching stop the devices, so nothing of them goes on unseen.
    if (section === "devices") { await this.ask("Find", ""); await this.ask("StopWatching"); }
    await this.read();
  }

  async select(id: string): Promise<void> {
    if (id !== this.state?.selected && await this.canLeave()) await this.call("Select", id);
  }

  async close(): Promise<void> {
    if (await this.canLeave()) await this.ask("CloseWindow");
  }

  /** A guard asks before unsaved changes are lost, also when the user closes the window with Alt+F4. */
  setLeaveGuard(guard: (() => Promise<boolean>) | null): void {
    if (!guard === !this.leaveGuard) return;
    this.leaveGuard = guard;
    void this.ask("SetCloseGuard", !!guard);
  }
}
