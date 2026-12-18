// Hotkey recorder state. Port of includes/ui/classes/HotkeyRecorderController.js without DOM access.
// Auto Detect asks AHK to record through StartHotkeyRecording; AHK reports keys through window._onAhkHotkeyRecorded.
import type { HostBridge } from "../host/HostBridge";
import type { SaveResult } from "../settings/store.svelte";
import {
  actionChoiceFor, composeManualHotkey, handlerWithChoice, humanizeHotkey, humanizeKeyName, isRiskyHotkey, modifiersOf, parseHotkey, withHotkeyFlags,
  type ActionChoice, type ModifierName,
} from "../settings/hotkeys";

export interface RecorderRequest {
  title: string;
  hotkey: string;
  defaultHotkey: string;
  trigger: HTMLElement | null;
  /** Action hotkeys pass the action name, its saved handler and its firstArgChoices. */
  action?: { name: string; handler: string; choices: string[]; help: string };
  save(hotkey: string, allowRisky: boolean, handler: string): Promise<SaveResult>;
  /** Asks to remove the current assignment. Returns true when removal finished. */
  remove?(trigger: HTMLElement | null): void;
}

export interface RecordedKey { raw?: string; display?: string }

export const RECORD_SECONDS = 5;

export interface RecorderOptions {
  sideModifiers: boolean;
  customModifier: boolean;
  mouse: boolean;
  gamepad: boolean;
  passthrough: boolean;
  wildcard: boolean;
  modifiersOnly: boolean;
  allowRisky: boolean;
}

const defaultOptions = (hotkey: string): RecorderOptions => ({
  sideModifiers: false, customModifier: false, mouse: true, gamepad: true,
  passthrough: hotkey.includes("~"), wildcard: hotkey.includes("*"), modifiersOnly: false, allowRisky: false,
});

export class HotkeyRecorderModel {
  request = $state<RecorderRequest | null>(null);
  tab = $state<"auto" | "manual">("auto");
  options = $state<RecorderOptions>(defaultOptions(""));
  modifiers = $state<ModifierName[]>([]);
  key = $state("");
  prefixKey = $state("");
  keyFilter = $state("");
  prefixFilter = $state("");
  pendingRaw = $state("");
  /** Text shown in the readable display while a custom combination waits for its second key. */
  partialDisplay = $state("");
  status = $state("");
  error = $state("");
  recording = $state(false);
  secondsLeft = $state(0);
  choice = $state<ActionChoice | null>(null);
  choiceValue = $state("");
  saving = $state(false);

  readable = $derived(this.partialDisplay || (this.pendingRaw ? humanizeHotkey(this.pendingRaw) : "(none)"));

  private deadline = 0;
  private tickTimer: ReturnType<typeof setInterval> | null = null;
  private stopTimer: ReturnType<typeof setTimeout> | null = null;
  private captured = false;
  private customStep = 0;
  private pendingPrefix = "";

  constructor(private readonly bridge: Pick<HostBridge, "startHotkeyRecording" | "stopHotkeyRecording">) {}

  open(request: RecorderRequest): void {
    this.clearTimers();
    void this.stopHost();
    this.request = request;
    this.pendingRaw = `${request.hotkey ?? ""}`.trim();
    this.options = defaultOptions(this.pendingRaw);
    this.tab = "auto";
    this.keyFilter = "";
    this.prefixFilter = "";
    this.partialDisplay = "";
    this.captured = false;
    this.customStep = 0;
    this.pendingPrefix = "";
    this.saving = false;
    this.setManualFromRaw(this.pendingRaw, true);
    this.error = "";
    this.status = "Ready to record. Press Record to capture a hotkey.";
    this.choice = request.action ? actionChoiceFor(request.action.name, request.action.handler, request.action.choices) : null;
    this.choiceValue = this.choice?.selected ?? "";
  }

  close(): void {
    this.clearTimers();
    void this.stopHost();
    this.recording = false;
    this.request = null;
  }

  // --- Manual Setup ---

  setManualFromRaw(raw: string, syncCustomModifier = false): void {
    const parsed = parseHotkey(raw);
    if (syncCustomModifier) this.options.customModifier = Boolean(parsed.prefixKey);
    this.modifiers = [...modifiersOf(parsed, this.options.sideModifiers)];
    this.key = parsed.key;
    this.prefixKey = parsed.prefixKey;
  }

  private composeManual(): string {
    return composeManualHotkey({ modifiers: this.modifiers, sideSpecific: this.options.sideModifiers, key: this.key, prefixKey: this.prefixKey, useCustomModifier: this.options.customModifier, modifiersOnly: this.options.modifiersOnly });
  }

  /** Recomputes the pending hotkey from the Manual Setup controls. */
  updateManual(): void {
    this.partialDisplay = "";
    this.error = "";
    this.pendingRaw = this.composeManual();
  }

  toggleModifier(name: ModifierName): void {
    this.modifiers = this.modifiers.includes(name) ? this.modifiers.filter(entry => entry !== name) : [...this.modifiers, name];
    this.updateManual();
  }

  chooseKey(value: string): void { this.key = value; this.updateManual(); }
  choosePrefixKey(value: string): void { this.prefixKey = value; this.updateManual(); }

  /** Double click on a key in the list: take the composed hotkey as the captured value. */
  useManualHotkey(): void {
    const raw = this.composeManual();
    if (!raw) return;
    this.setCaptured(raw, humanizeHotkey(raw), "Composed manually. Press Save Hotkey to use it, or keep editing.");
  }

  setTab(tab: "auto" | "manual"): void {
    this.tab = tab;
    this.error = "";
    if (tab === "manual") this.setManualFromRaw(this.pendingRaw);
    this.stopRecording();
  }

  setOption(name: keyof RecorderOptions, value: boolean): void {
    this.options[name] = value;
    if (name === "sideModifiers") { this.setManualFromRaw(this.pendingRaw); this.updateManual(); }
    if (name === "modifiersOnly") {
      const modifiersOnly = parseHotkey(this.pendingRaw).modifiers.join("");
      if (value && modifiersOnly) {
        this.pendingRaw = modifiersOnly;
        this.setManualFromRaw(this.pendingRaw);
      } else this.updateManual();
    }
    if (name === "customModifier") this.updateManual();
    if (["mouse", "gamepad", "modifiersOnly", "sideModifiers", "customModifier"].includes(name) && this.recording) void this.startHost();
  }

  // --- Auto Detect ---

  async toggleRecording(): Promise<void> {
    if (this.recording) { this.stopRecording(); return; }
    this.clearTimers();
    await this.startHost();
    if (!this.recording) return;
    this.captured = false;
    this.customStep = 0;
    this.pendingPrefix = "";
    this.deadline = Date.now() + RECORD_SECONDS * 1000;
    this.secondsLeft = RECORD_SECONDS;
    this.status = "Recording started. Press your hotkey now.";
    this.tickTimer = setInterval(() => { this.secondsLeft = this.remainingSeconds(); }, 250);
    this.stopTimer = setTimeout(() => this.stopRecording(), RECORD_SECONDS * 1000);
  }

  private remainingSeconds(): number {
    return this.deadline ? Math.max(0, Math.ceil((this.deadline - Date.now()) / 1000)) : 0;
  }

  private async startHost(): Promise<void> {
    if (this.tab === "manual") { this.recording = false; return; }
    await this.stopHost();
    const options = { keyboard: true, mouse: this.options.mouse, joystick: this.options.gamepad, lrModifiers: this.options.sideModifiers, markOnly: this.options.modifiersOnly };
    try {
      const result = await this.bridge.startHotkeyRecording(options);
      this.recording = result?.success === true || result?.success === 1;
      this.error = this.recording ? "" : `${result?.error || "Could not start recording. Try Manual Setup."}`;
    } catch (error) {
      console.error("Failed to start AHK hotkey recording", error);
      this.recording = false;
      this.error = "Could not start recording. Try Manual Setup.";
    }
  }

  private async stopHost(): Promise<void> {
    try {
      await this.bridge.stopHotkeyRecording();
    } catch (error) {
      console.error("Failed to stop AHK hotkey recording", error);
    }
    this.recording = false;
  }

  stopRecording(): void {
    const wasRecording = this.recording;
    const captured = this.captured;
    void this.stopHost();
    this.customStep = 0;
    this.pendingPrefix = "";
    this.clearTimers();
    this.captured = false;
    if (!wasRecording && !captured) this.status = "Press Record to capture a hotkey.";
  }

  private clearTimers(): void {
    if (this.tickTimer) clearInterval(this.tickTimer);
    if (this.stopTimer) clearTimeout(this.stopTimer);
    this.tickTimer = null;
    this.stopTimer = null;
    this.deadline = 0;
    this.secondsLeft = 0;
  }

  /** Key reported by AHK while recording. A plain Escape closes the recorder unless risky hotkeys are allowed. */
  onRecorded(data: RecordedKey): void {
    if (!this.recording || !this.request) return;
    const raw = `${data?.raw ?? ""}`.trim();
    if (!raw) return;
    if (/^(Esc|Escape)$/i.test(raw) && !this.options.allowRisky) { this.close(); return; }
    if (this.options.customModifier) { this.captureCustom(raw); return; }
    this.captured = true;
    const seconds = this.remainingSeconds();
    this.setCaptured(raw, data.display || humanizeHotkey(raw), this.tab === "auto" && seconds > 0 ? `Captured. ${seconds} s left in the recording window.` : "Captured. Press Save Hotkey to use it or Record to try again.");
  }

  private captureCustom(raw: string): void {
    const key = parseHotkey(raw).key.trim();
    if (!key) return;
    if (this.customStep === 0) {
      this.pendingPrefix = key;
      this.customStep = 1;
      this.deadline = Date.now() + RECORD_SECONDS * 1000;
      this.status = `Custom modifier captured: ${humanizeKeyName(key)}. Now press another key.`;
      this.partialDisplay = `${humanizeKeyName(key)} & ...`;
      return;
    }
    if (key.toLowerCase() === this.pendingPrefix.toLowerCase()) {
      this.error = "The second key must differ from the modifier key. Press a different key.";
      return;
    }
    const composed = `${this.pendingPrefix} & ${key}`;
    this.customStep = 0;
    this.pendingPrefix = "";
    this.setCaptured(composed, humanizeHotkey(composed), "Custom combination captured. Press Save Hotkey to use it or Record to try again.");
    this.stopRecording();
  }

  private setCaptured(raw: string, display: string, status: string): void {
    this.pendingRaw = raw.trim();
    this.partialDisplay = display && display !== humanizeHotkey(this.pendingRaw) ? display : "";
    this.status = status;
    this.error = "";
    this.setManualFromRaw(this.pendingRaw, true);
  }

  reset(): void {
    void this.stopHost();
    this.clearTimers();
    this.pendingRaw = `${this.request?.defaultHotkey ?? ""}`.trim();
    this.partialDisplay = "";
    this.setManualFromRaw(this.pendingRaw, true);
    this.error = "";
    this.status = this.pendingRaw ? "Reset to the default hotkey. Press Save Hotkey to use it." : "This setting has no default hotkey.";
  }

  /** Validates and saves. Returns true when the recorder can close. */
  async apply(): Promise<boolean> {
    const request = this.request;
    if (!request || this.saving) return false;
    if (this.recording) {
      this.error = "Recording is active. Wait for the countdown to finish or press Stop.";
      return false;
    }
    const hotkey = withHotkeyFlags(this.pendingRaw, this.options.wildcard, this.options.passthrough);
    if (!hotkey) {
      this.error = "No hotkey selected. Record or compose one first.";
      return false;
    }
    if (!this.options.allowRisky && isRiskyHotkey(hotkey)) {
      this.error = "This hotkey is risky (Esc, Enter, Mouse Left or Mouse Right). Turn on Allow risky hotkeys to use it.";
      return false;
    }
    let handler = request.action ? request.action.handler || request.action.name : "";
    if (request.action && this.choice) {
      if (!this.choiceValue) {
        this.error = "Choose an action command before saving the hotkey.";
        return false;
      }
      handler = handlerWithChoice(request.action.name, this.choiceValue, this.choice.suffix);
    }
    this.error = "";
    this.saving = true;
    let result: SaveResult;
    try {
      result = await request.save(hotkey, this.options.allowRisky, handler);
    } catch (error) {
      result = { ok: false, error: (error as Error).message };
    }
    this.saving = false;
    if (this.request !== request) return false;
    if (!result.ok) {
      this.error = result.error || "Failed to save hotkey.";
      return false;
    }
    return true;
  }
}
