// What the Rust core says about Device Input (native/core/src/device_host.rs, read_state). The page changes nothing itself: each click is a call, and the next state shows its result.

/** One input of a physical device: Windows lists the keys, the buttons and the wheel of one device separately. */
export interface DeviceInputPart { path: string; role: string; number: number; isRunning: boolean; isReady: boolean }

export interface DeviceGroup {
  id: string;
  name: string;
  number: number;
  isK20: boolean;
  isMouse: boolean;
  isKeyboard: boolean;
  /** A real keyboard of this computer, so it can be the main keyboard of the check. */
  isMainKeyboard: boolean;
  /** It has keys or media keys that can be only for Haribol. */
  canOwnKeys: boolean;
  /** The user turned this on. It works only while the device runs. */
  hasOwnKeys: boolean;
  /** The other programs do not get them now. */
  areKeysHeld: boolean;
  /** Saved assignments. */
  count: number;
  inputs: DeviceInputPart[];
}

export interface Assignment { path: string; key: string; label: string; action: string; problem: string; similar: string }

/** How the user presses the button of an assignment. */
export type Gesture = "press" | "hold" | "double";

/** key and label are empty while the page waits for a button of the device. */
export interface OpenAssignment { path: string; key: string; label: string; note: string }
export interface OpenProfile { path: string; isReading: boolean; isMismatch: boolean; canEditFields: boolean; preview: string; reportId: number; axis: string; axisLabel: string }
export interface KeyboardCheck { status: string; isStarted: boolean; isConfirmed: boolean }

export interface DiagnosticsRow { number: number; name: string; role: string; isConnected: boolean; state: string; mark: string; hits: number; isObserved: boolean; path: string; details: string }
export interface DiagnosticsEvent { tick: number; device: string; kind: string; text: string }
export interface Diagnostics { rows: DiagnosticsRow[]; events: DiagnosticsEvent[]; isWatching: boolean; watched: string; find: "" | "unplug" | "button"; isRemote: boolean }

export interface K20State { isPending: boolean; isReadable: boolean; canConfirm: boolean; step: "" | "unplug" | "connect" | "check"; status: string }

export interface DeviceState {
  status: string;
  isProblem: boolean;
  isSuspended: boolean;
  isRunning: boolean;
  /** The assignments run their actions now. */
  isActive: boolean;
  actions: string;
  groups: DeviceGroup[];
  selected: string;
  lastInput: string;
  assignments: Assignment[];
  k20: K20State;
  assignment?: OpenAssignment;
  profile?: OpenProfile;
  protection?: KeyboardCheck;
  diagnostics?: Diagnostics;
}
