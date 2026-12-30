// The browser preview of the Device Input page: invented devices that press their buttons themselves. It follows the answers of native/core/src/device_host.rs and touches no real device.
import type { HostResult } from "../host/HostBridge";
import { exampleActionProblems } from "../host/actionCheck";
import type { CatalogAction } from "../actions/actionForm";
import type { DeviceHost } from "./host";
import { emptyProfile, gestureOf, type DeviceProfile } from "./profile";
import type { Assignment, DeviceGroup, DeviceState, DiagnosticsRow, Gesture } from "./types";

export const DEVICE_SCENARIOS = ["default", "k20", "empty"] as const;
export type DeviceScenario = (typeof DEVICE_SCENARIOS)[number];

const LEARN_MS = 700;

function group(id: string, name: string, number: number, roles: string[], more: Partial<DeviceGroup> = {}): DeviceGroup {
  return { id, name, number, isK20: false, isMouse: false, isKeyboard: false, isMainKeyboard: false, canOwnKeys: more.isKeyboard === true, hasOwnKeys: false, areKeysHeld: false, count: 0, inputs: roles.map((role, idx) => ({ path: `${id}.${idx}`, role, number: number + idx, isRunning: false, isReady: false })), ...more };
}

function exampleGroups(): DeviceGroup[] {
  return [
    group("k20", "Huion K20", 1, ["K20 buttons"], { isK20: true }),
    group("pad", "Example Macro Pad", 2, ["Keyboard", "Media buttons", "Custom HID"], { isKeyboard: true }),
    group("keyboard", "Example Keyboard", 5, ["Keyboard"], { isKeyboard: true, isMainKeyboard: true }),
    group("mouse", "Example Mouse", 6, ["Mouse"], { isMouse: true, canOwnKeys: true }),
  ];
}

export class ExampleDeviceHost implements DeviceHost {
  readonly isExample = true;
  /** Every call, for the tests. */
  readonly calls: [string, ...unknown[]][] = [];
  private state: DeviceState;
  private saved: Record<string, Assignment[]>;
  private profiles: Record<string, DeviceProfile> = {};
  private taken = [false, false, false, false];
  private version = 1;
  private learning: ReturnType<typeof setTimeout> | undefined;

  constructor(scenario: DeviceScenario = "default", private readonly catalog: () => readonly CatalogAction[] = () => []) {
    const groups = scenario === "empty" ? [] : exampleGroups();
    const isPending = scenario === "k20";
    this.saved = scenario === "empty" ? {} : { k20: [
      { path: "k20.0", key: "K20.Button13.press", label: "K20 button 13", action: "GoToPrevDesktop", problem: "Unknown action: GoToPrevDesktop", similar: "SwitchToPrevWorkspace" },
      { path: "k20.0", key: "K20.Dial.Positive.step", label: "K20 dial +", action: "ToggleApplicationMute", problem: "", similar: "" },
    ] };
    this.state = {
      status: isPending ? "K20 was used by Haribol. Click Start, or give its normal keys back." : "Choose a device, then click Start.",
      isProblem: isPending, isSuspended: false, isRunning: false, isActive: false, actions: "Actions are off.", groups, selected: groups[0]?.id ?? "", lastInput: "", assignments: [],
      k20: { isPending, isReadable: true, canConfirm: false, step: isPending ? "unplug" : "", status: isPending ? "K20 is in raw mode. Its normal keys are off." : "K20 uses its normal keys." },
    };
  }

  async call(name: string, ...args: unknown[]): Promise<HostResult> {
    if (name !== "GetState") this.calls.push([name, ...args]);
    if (name === "GetState") return this.answer(Number(args[0]), `${args[1] ?? ""}`);
    this.version += 1;
    const problem = this.run(name, args);
    if (typeof problem === "object") return problem;
    if (problem) Object.assign(this.state, { status: problem, isProblem: true });
    return problem ? { ok: false, error: problem } : { ok: true };
  }

  private answer(known: number, section: string): HostResult {
    const { state } = this;
    for (const entry of state.groups) Object.assign(entry, { count: this.saved[entry.id]?.length ?? 0, areKeysHeld: entry.hasOwnKeys && entry.inputs.some(input => input.isRunning) });
    state.assignments = this.saved[state.selected] ?? [];
    if (section === "diagnostics") state.diagnostics ??= { rows: this.rows(), events: [], isWatching: false, watched: "", find: "", isRemote: false };
    else if (state.diagnostics) { delete state.diagnostics; this.version += 1; }
    const version = section === "diagnostics" ? this.version + 0.5 : this.version;
    return known === version ? { ok: true, version } : { ok: true, version, state: structuredClone(state) };
  }

  private rows(): DiagnosticsRow[] {
    return this.state.groups.flatMap(entry => entry.inputs.map((input, idx) => ({ number: input.number, name: entry.name, role: input.role, isConnected: true, state: "connected", mark: "", hits: 0, isObserved: input.role !== "Custom HID", path: input.path, details: `Example ${idx + 1} | usage 0001:0006 | report 9 bytes` })));
  }

  private get chosen(): DeviceGroup | undefined { return this.state.groups.find(entry => entry.id === this.state.selected); }

  private say(status: string): string { Object.assign(this.state, { status, isProblem: false }); return ""; }

  private running(entry: DeviceGroup | undefined, isRunning: boolean): void {
    for (const input of entry?.inputs ?? []) input.isRunning = input.isReady = isRunning;
    this.state.isRunning = this.state.groups.some(other => other.inputs.some(input => input.isRunning));
    this.activate(this.state.isRunning && isRunning);
  }

  private activate(isActive: boolean): void { Object.assign(this.state, { isActive, actions: isActive ? "Actions are on." : "Actions are off." }); }

  private stopEditing(): void {
    clearTimeout(this.learning);
    delete this.state.assignment;
    delete this.state.profile;
    delete this.state.protection;
    this.activate(false);
  }

  /** "" or a problem, or a whole answer. */
  private run(name: string, args: unknown[]): string | HostResult {
    const { state } = this, text = (place: number) => `${args[place] ?? ""}`;
    switch (name) {
      case "Select": this.stopEditing(); state.selected = text(0); state.lastInput = ""; return "";
      case "Start": if (!this.chosen) return "Choose a connected device first."; if (this.chosen.isK20 && !state.k20.isPending) return "Switch the K20 to its raw mode first."; this.running(this.chosen, true); return this.say("Running. Add an assignment, or use the saved ones.");
      case "StopDevice": this.running(this.chosen, false); return this.say("Device stopped. Other devices go on.");
      case "StopAll": this.stopEditing(); state.groups.forEach(entry => this.running(entry, false)); return this.say("All devices stopped.");
      case "SetOwnKeys": if (!this.chosen?.inputs.some(input => input.isRunning)) return "Click Start first: this option belongs to a running device with keys."; this.chosen.hasOwnKeys = args[0] === true; return this.say(this.chosen.hasOwnKeys ? "The key combinations and media keys of this device are only for Haribol while it runs." : "All keys of this device reach all programs again.");
      case "EditAssignment": return this.edit(text(0), text(1));
      case "SetGesture": return this.setGesture(text(0) as Gesture);
      case "SaveAssignment": return this.saveAssignment(text(0));
      case "RemoveAssignment": this.saved[state.selected] = (this.saved[state.selected] ?? []).filter(entry => entry.path !== args[0] || entry.key !== args[1]); return this.say("Saved.");
      case "StopEditing": this.stopEditing(); return this.say("Editing ended. Click Start to use the actions.");
      case "OpenProfile": {
        this.stopEditing();
        this.taken = [false, false, false, false];
        state.profile = { path: text(0), isReading: false, isMismatch: false, canEditFields: false, preview: "", reportId: 0, axis: "", axisLabel: "" };
        return { ok: true, profile: structuredClone(this.profiles[text(0)] ?? emptyProfile()) };
      }
      case "ReadPreview": Object.assign(state.profile!, { isReading: true, canEditFields: true, preview: "03 00 04 7F 00 00 00 00 00", reportId: 3, axis: "HID.R03.P0001.L0000.U0037", axisLabel: "Dial" }); return "";
      case "TakeSample": {
        if (!state.profile?.isReading) return "Click Read, then press and release the button one time.";
        this.taken[Number(args[0])] = true;
        const isDone = this.taken.every(Boolean);
        return { ok: true, taken: [...this.taken], candidates: isDone ? [{ reportId: 3, offset: 18, pressed: 1 }] : [], canAdd: isDone };
      }
      case "CheckProfile": {
        const profile = args[0] as DeviceProfile;
        if ([...profile.fields, ...profile.axes].some(rule => !rule.label.trim())) return { ok: false, error: "Give the control a name" };
        return { ok: true, profile: structuredClone(profile) };
      }
      case "SaveProfile": if (!state.profile?.isReading) return "Click Read before you save: the profile belongs to the format of the connected device."; this.profiles[state.profile.path] = structuredClone(args[0] as DeviceProfile); this.stopEditing(); return this.say("Profile saved. Click Start to use it, then add assignments.");
      case "OpenProtection": this.stopEditing(); state.protection = { status: "Choose and check a separate main keyboard.", isStarted: false, isConfirmed: false }; return "";
      case "CheckKeyboard": state.protection = { status: "Press and release Ctrl on the main keyboard.", isStarted: true, isConfirmed: false }; return "";
      case "Find": if (state.diagnostics) state.diagnostics.find = text(0) as "" | "unplug" | "button"; return "";
      case "Watch": if (state.diagnostics) { Object.assign(state.diagnostics, { isWatching: true, watched: text(0) }); state.diagnostics.events.push({ tick: 120345, device: "#5 Example Keyboard", kind: "Keyboard", text: "down vk=41 scan=1E" }); } return this.say("Watching events. Device actions are off.");
      case "StopWatching": if (state.diagnostics) Object.assign(state.diagnostics, { isWatching: false, watched: "" }); return "";
      case "ClearEvents": if (state.diagnostics) state.diagnostics.events = []; return "";
      case "GetReport": return { ok: true, report: "Haribol device input (example)" };
      case "UseK20Raw": state.k20 = { isPending: true, isReadable: true, canConfirm: false, step: "unplug", status: "K20 is in raw mode. Its normal keys are off." }; return this.run("Start", []);
      case "ReleaseK20": this.running(state.groups.find(entry => entry.isK20), false); Object.assign(state.k20, { step: "check", canConfirm: true }); return "";
      case "ConfirmK20": state.k20 = { isPending: false, isReadable: true, canConfirm: false, step: "", status: "K20 uses its normal keys." }; return this.say(state.k20.status);
      case "CheckAction": { const parameterProblems = exampleActionProblems(text(0), this.catalog()); return { ok: !parameterProblems.length, parameterProblems }; }
      case "Refresh": case "Minimize": case "CloseWindow": case "SetCloseGuard": case "OpenDevTools": return "";
      default: return `${name} is not in this version yet`;
    }
  }

  private edit(path: string, key: string): string {
    if (!this.chosen?.inputs.some(input => input.isReady)) return "Click Start first: assignments belong to a running device.";
    this.stopEditing();
    this.state.assignment = { path, key, label: this.saved[this.state.selected]?.find(entry => entry.key === key)?.label ?? "", note: "" };
    if (!key) this.learning = setTimeout(() => {
      if (!this.state.assignment) return;
      this.version += 1;
      const learned = this.chosen!.hasOwnKeys ? { key: "Custom.Chord_Win_D.press", label: "Win+D" } : { key: "Button2.press", label: "Button 2" };
      this.state.lastInput = learned.label;
      Object.assign(this.state.assignment, { path: this.chosen!.inputs[0]!.path, ...learned });
    }, LEARN_MS);
    return "";
  }

  private setGesture(gesture: Gesture): string {
    const open = this.state.assignment, old = gestureOf(open?.key ?? "");
    if (!open || !old) return "Only a single button can be held or pressed twice.";
    const name = open.label.replace(/, (held|double press)$/, "");
    Object.assign(open, { key: open.key.replace(/\w+$/, gesture), label: name + { press: "", hold: ", held", double: ", double press" }[gesture] });
    return "";
  }

  private saveAssignment(action: string): string {
    const open = this.state.assignment;
    if (!open?.key) return "Press a device button or turn a wheel first.";
    const [problem] = exampleActionProblems(action, this.catalog());
    if (problem) return problem.message;
    const list = (this.saved[this.state.selected] ?? []).filter(entry => entry.key !== open.key);
    this.saved[this.state.selected] = [...list, { path: open.path, key: open.key, label: open.label, action, problem: "", similar: "" }];
    this.stopEditing();
    this.activate(true);
    return this.say("Saved.");
  }
}

export const isDeviceScenario = (value: string | null): value is DeviceScenario => (DEVICE_SCENARIOS as readonly (string | null)[]).includes(value);
