// Hotkey recorder state. Port of includes/ui/classes/HotkeyRecorderController.js without DOM access.
// Auto Detect asks AHK to record through StartHotkeyRecording; AHK reports keys through window._onAhkHotkeyRecorded.
// Escape order: the first Escape cancels recording, the next one closes the window.
import type { HostBridge } from "../host/HostBridge";
import type { SaveResult } from "../settings/store.svelte";
import {
  actionChoiceFor, composeManualHotkey, handlerWithChoice, humanizeHotkey, humanizeKeyName, riskyHotkeyMessage, riskyHotkeyReason, modifiersOf, parseHotkey, withHotkeyFlags,
  type ActionChoice, type ModifierName,
} from "../settings/hotkeys";

/** Another command that uses the hotkey. replace removes the hotkey there. takeFrom is set when the owner is a hotkey entry that save can take over in one step. */
export interface HotkeyConflict { owner: string; replace(): Promise<SaveResult>; takeFrom?: string }

export interface RecorderRequest {
  title: string;
  hotkey: string;
  defaultHotkey: string;
  trigger: HTMLElement | null;
  /** Action hotkeys pass the action name, its saved handler, its firstArgChoices and its parameter names. */
  action?: { name: string; handler: string; choices: string[]; parameters?: string[]; help: string };
  /** conflict is set only when "defers" is true: its owner still has the hotkey, and the caller must free it before it saves. */
  save(hotkey: string, allowRisky: boolean, handler: string, takeFrom?: string, conflict?: HotkeyConflict): Promise<SaveResult>;
  /** The chosen keys are not saved yet, for example because the action needs values first. */
  defers?(hotkey: string, handler: string): boolean;
  /** save can take a hotkey from another entry in one host call (ReplaceHotkey). */
  canTake?: boolean;
  /** Asks to remove the current assignment. */
  remove?(trigger: HTMLElement | null): void;
  /** Finds another command that uses the hotkey. */
  findConflict?(hotkey: string): HotkeyConflict | null;
  /**
   * "modifiers": a setting that holds only modifier keys, such as "!+" for Alt + Shift.
   * "key": a setting that holds one key that is held or pressed alone, such as "LShift" or "e"; a modifier is one of its keys, with its side.
   * Neither is a hotkey, so they have no conflicts and no risky check.
   */
  kind?: "hotkey" | "modifiers" | "key";
}

const SIDE_TOKEN_NAMES: Record<string, ModifierName> = { "<^": "LCtrl", ">^": "RCtrl", "<!": "LAlt", ">!": "RAlt", "<+": "LShift", ">+": "RShift", "<#": "LWin", ">#": "RWin", "^": "Ctrl", "!": "Alt", "+": "Shift", "#": "Win" };
const MODIFIER_KEY_NAMES = new Set<string>(Object.values(SIDE_TOKEN_NAMES));

/** One key from recorded or stored text: "<+" (a modifier alone) gives "LShift", "e" gives "e". Two keys or a key with modifiers give "". */
export function singleKeyOf(raw: string): string {
  const parsed = parseHotkey(raw);
  if (parsed.prefixKey) return "";
  if (!parsed.key) return parsed.modifiers.length === 1 ? SIDE_TOKEN_NAMES[parsed.modifiers[0]!] ?? "" : "";
  return parsed.modifiers.length ? "" : parsed.key;
}

/**
 * A report of the host while recording. final: the combination is complete (a key that is not a modifier, or for modifiers alone the release of the last one).
 * Other reports only show the modifiers that are held now; raw can be empty. A host without final makes a report with a key final.
 */
export interface RecordedKey { raw?: string; display?: string; final?: boolean | number }

/** Mouse buttons that the recording area takes, by MouseEvent.button. The left and right buttons count only with a modifier, so a plain click still clicks. */
const AREA_MOUSE_BUTTONS: Record<number, string> = { 0: "LButton", 1: "MButton", 2: "RButton", 3: "XButton1", 4: "XButton2" };
const CLICK_BUTTONS = new Set([0, 2]);

export interface MouseModifiers { ctrlKey: boolean; altKey: boolean; shiftKey: boolean; metaKey: boolean }

/** One key press can reach the page and AHK. An Escape in the page this soon after a cancel belongs to the same press. */
export const ESCAPE_GRACE_MS = 500;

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

const EXAMPLE = "for example Ctrl + Alt + K";

export class HotkeyRecorderModel {
  request = $state<RecorderRequest | null>(null);
  tab = $state<"auto" | "manual">("auto");
  options = $state<RecorderOptions>(defaultOptions(""));
  modifiers = $state<ModifierName[]>([]);
  key = $state("");
  prefixKey = $state("");
  pendingRaw = $state("");
  /** Text shown in the readable display while a custom combination waits for its second key. */
  partialDisplay = $state("");
  status = $state("");
  error = $state("");
  recording = $state(false);
  /** The modifiers that are held now while recording, for example "^+". */
  liveRaw = $state("");
  choice = $state<ActionChoice | null>(null);
  choiceValue = $state("");
  saving = $state(false);

  readable = $derived(this.partialDisplay || (this.pendingRaw ? humanizeHotkey(this.pendingRaw) : "(none)"));
  /** Another command that uses the pending hotkey. */
  conflict = $derived(this.pendingRaw && !this.partialDisplay ? this.request?.findConflict?.(this.pendingRaw) ?? null : null);

  private captured = false;
  private customStep = 0;
  private pendingPrefix = "";
  private beforeRecording = "";
  private cancelledAt = 0;

  constructor(private readonly bridge: Pick<HostBridge, "kind" | "startHotkeyRecording" | "stopHotkeyRecording">) {}

  get modifiersKind(): boolean { return this.request?.kind === "modifiers"; }
  get keyKind(): boolean { return this.request?.kind === "key"; }

  /** The browser preview cannot record keys, so it opens on Manual Setup. */
  get canRecord(): boolean { return this.bridge.kind !== "browser"; }

  open(request: RecorderRequest): void {
    void this.stopHost();
    this.liveRaw = "";
    this.request = request;
    this.pendingRaw = `${request.hotkey ?? ""}`.trim();
    this.options = defaultOptions(this.pendingRaw);
    if (this.modifiersKind) this.options = { ...this.options, modifiersOnly: true, sideModifiers: /[<>]/.test(this.pendingRaw) };
    if (this.keyKind) this.options = { ...this.options, sideModifiers: true };
    this.tab = this.canRecord ? "auto" : "manual";
    this.partialDisplay = "";
    this.captured = false;
    this.customStep = 0;
    this.pendingPrefix = "";
    this.cancelledAt = 0;
    this.saving = false;
    this.setManualFromRaw(this.pendingRaw, true);
    this.error = "";
    this.status = this.keyKind ? (this.canRecord ? "Press one key. A modifier alone counts, with its side." : "Choose one key: a modifier or another key.") : this.modifiersKind ? (this.canRecord ? "Hold the modifier keys, then let them go." : "Choose the modifier keys.") : this.canRecord ? "Press the keys." : "Choose modifiers and a key.";
    this.choice = request.action ? actionChoiceFor(request.action.name, request.action.handler, request.action.choices, request.action.parameters) : null;
    this.choiceValue = this.choice?.selected ?? "";
  }

  close(): void {
    void this.stopHost();
    this.recording = false;
    this.liveRaw = "";
    this.request = null;
  }

  // --- Manual Setup ---

  setManualFromRaw(raw: string, syncCustomModifier = false): void {
    if (this.keyKind) {
      const name = MODIFIER_KEY_NAMES.has(raw.trim()) ? raw.trim() : singleKeyOf(raw);
      this.modifiers = MODIFIER_KEY_NAMES.has(name) ? [name as ModifierName] : [];
      this.key = MODIFIER_KEY_NAMES.has(name) ? "" : name;
      this.prefixKey = "";
      return;
    }
    const parsed = parseHotkey(raw);
    if (syncCustomModifier) this.options.customModifier = Boolean(parsed.prefixKey);
    this.modifiers = [...modifiersOf(parsed, this.options.sideModifiers)];
    this.key = parsed.key;
    this.prefixKey = parsed.prefixKey;
  }

  private composeManual(): string {
    if (this.keyKind) return this.modifiers[0] ?? this.key;
    return composeManualHotkey({ modifiers: this.modifiers, sideSpecific: this.options.sideModifiers, key: this.key, prefixKey: this.prefixKey, useCustomModifier: this.options.customModifier, modifiersOnly: this.options.modifiersOnly });
  }

  /** Recomputes the pending hotkey from the Manual Setup controls. */
  updateManual(): void {
    this.partialDisplay = "";
    this.error = "";
    this.pendingRaw = this.composeManual();
  }

  toggleModifier(name: ModifierName): void {
    // One key only: a modifier replaces the key, and the key a modifier.
    if (this.keyKind) { this.modifiers = this.modifiers.includes(name) ? [] : [name]; this.key = ""; this.updateManual(); return; }
    this.modifiers = this.modifiers.includes(name) ? this.modifiers.filter(entry => entry !== name) : [...this.modifiers, name];
    this.updateManual();
  }

  chooseKey(value: string): void { if (this.keyKind) this.modifiers = []; this.key = value; this.updateManual(); }
  choosePrefixKey(value: string): void { this.prefixKey = value; this.updateManual(); }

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
  // The window starts recording when it opens. The first complete combination ends it at once: no timer.
  // Keys come from the host. Mouse buttons come from the page, and only over the recording area, so a click on Cancel or Save is never a hotkey.

  /** Starts recording when the window opens on Auto Detect and the host can record. */
  async startOnOpen(): Promise<void> {
    if (this.canRecord && this.tab === "auto" && !this.recording && this.request) await this.toggleRecording();
  }

  async toggleRecording(): Promise<void> {
    if (this.recording) { this.stopRecording(); return; }
    this.beforeRecording = this.pendingRaw;
    await this.startHost();
    if (!this.recording) return;
    this.captured = false;
    this.customStep = 0;
    this.pendingPrefix = "";
    this.cancelledAt = 0;
    this.liveRaw = "";
    this.partialDisplay = "";
    this.status = this.keyKind ? "Recording. Press one key." : this.modifiersKind ? "Recording. Hold the modifier keys, then let them go." : "Recording. Press the keys now.";
  }

  private async startHost(): Promise<void> {
    if (this.tab === "manual") { this.recording = false; return; }
    await this.stopHost();
    // A held key may be a modifier alone, so the host also reports a modifier that is released without another key.
    // The host records no mouse buttons: the page takes them over the recording area (recordMouse).
    const options = { keyboard: true, mouse: false, joystick: this.options.gamepad, lrModifiers: this.options.sideModifiers, markOnly: this.options.modifiersOnly || this.keyKind };
    const fallback = `Could not start key recording. Use Manual Setup instead: choose modifiers and a key, ${EXAMPLE}.`;
    try {
      const result = await this.bridge.startHotkeyRecording(options);
      this.recording = result?.success === true || result?.success === 1;
      this.error = this.recording ? "" : `${result?.error || fallback}`;
    } catch (error) {
      console.error("Failed to start AHK hotkey recording", error);
      this.recording = false;
      this.error = fallback;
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
    this.recording = false;
    this.liveRaw = "";
    this.customStep = 0;
    this.pendingPrefix = "";
    this.captured = false;
    if (wasRecording && !captured) this.partialDisplay = "";
    if (captured) this.status = "Captured. Press Save, or Record to try again.";
    else if (wasRecording) this.status = "No key captured. Press Record to try again.";
  }

  /** Stops recording and keeps the hotkey from before the recording. */
  cancelRecording(): void {
    if (!this.recording) return;
    this.captured = false;
    this.stopRecording();
    this.pendingRaw = this.beforeRecording;
    this.partialDisplay = "";
    this.setManualFromRaw(this.pendingRaw, true);
    this.error = "";
    this.status = "Recording cancelled. Press Escape again to close the window.";
    this.cancelledAt = Date.now();
  }

  /** The window lost the focus: the recording ends, and nothing stays hooked. A key captured before stays. */
  onBlur(): void {
    if (!this.recording) return;
    if (this.captured) this.stopRecording();
    else this.cancelRecording();
  }

  /**
   * Escape pressed in the page. Returns true when the recorder used it, so the window stays open:
   * while recording it cancels the recording, and an Escape right after a cancel is the same key press.
   * With risky keys allowed, Escape while recording is a key to capture, so AHK records it.
   */
  takeEscape(now = Date.now()): boolean {
    if (this.recording) {
      if (!this.options.allowRisky) this.cancelRecording();
      return true;
    }
    const sameKeyPress = this.cancelledAt > 0 && now - this.cancelledAt < ESCAPE_GRACE_MS;
    this.cancelledAt = 0;
    return sameKeyPress;
  }

  /**
   * A mouse button or a wheel step over the recording area while recording. button is MouseEvent.button, or a wheel name such as "WheelUp".
   * Returns true when it was recorded, so the page stops the default action (for example back navigation of button 4).
   */
  recordMouse(button: number | string, held: MouseModifiers): boolean {
    if (!this.recording || !this.options.mouse || this.options.modifiersOnly || this.keyKind) return false;
    const name = typeof button === "string" ? button : AREA_MOUSE_BUTTONS[button];
    if (!name) return false;
    const modifiers = this.mouseModifiers(held);
    if (typeof button === "number" && CLICK_BUTTONS.has(button) && !modifiers) return false;
    this.onRecorded({ raw: `${modifiers}${name}`, final: true });
    return true;
  }

  /** The modifiers of a mouse press: the ones that the host reported (with their sides when it gives them), else the flags of the mouse event. */
  private mouseModifiers(held: MouseModifiers): string {
    const reported = parseHotkey(this.liveRaw);
    if (this.liveRaw && !reported.key && reported.modifiers.length) return reported.modifiers.join("");
    return `${held.ctrlKey ? "^" : ""}${held.altKey ? "!" : ""}${held.shiftKey ? "+" : ""}${held.metaKey ? "#" : ""}`;
  }

  /** Key reported by the host while recording. A plain Escape cancels the recording unless risky hotkeys are allowed. */
  onRecorded(data: RecordedKey): void {
    if (!this.recording || !this.request) return;
    const raw = `${data?.raw ?? ""}`.trim();
    const parsed = parseHotkey(raw);
    const isFinal = data?.final === undefined ? Boolean(parsed.key) : Boolean(data.final);
    if (!isFinal) {
      // Only modifiers are held: show them live. The custom modifier mode shows its first key instead.
      if (!this.customStep) this.liveRaw = raw;
      return;
    }
    if (!raw) return;
    if (/^(Esc|Escape)$/i.test(raw) && !this.options.allowRisky) { this.cancelRecording(); return; }
    if (this.options.customModifier) { this.captureCustom(raw); return; }
    if (this.keyKind) {
      const key = singleKeyOf(raw);
      // A wrong combination keeps the recording on, so the next try needs no click.
      if (!key) { this.error = `Press one key only, not ${humanizeHotkey(raw)}. A modifier alone counts, for example Left Shift.`; return; }
      this.captured = true;
      this.setCaptured(key, humanizeHotkey(key), "Captured. Press Save, or Record to try again.");
      this.stopRecording();
      return;
    }
    this.captured = true;
    this.setCaptured(raw, data.display || humanizeHotkey(raw), "Captured. Press Save, or Record to try again.");
    this.stopRecording();
  }

  private captureCustom(raw: string): void {
    const key = parseHotkey(raw).key.trim();
    if (!key) return;
    if (this.customStep === 0) {
      this.pendingPrefix = key;
      this.customStep = 1;
      this.liveRaw = "";
      this.status = `Custom modifier: ${humanizeKeyName(key)}. Now press the second key.`;
      this.partialDisplay = `${humanizeKeyName(key)} & ...`;
      return;
    }
    if (key.toLowerCase() === this.pendingPrefix.toLowerCase()) {
      this.error = `The second key cannot be the custom modifier "${humanizeKeyName(key)}". Press a different key, for example ${humanizeKeyName(this.pendingPrefix)} & W.`;
      return;
    }
    const composed = `${this.pendingPrefix} & ${key}`;
    this.customStep = 0;
    this.pendingPrefix = "";
    this.captured = true;
    this.setCaptured(composed, humanizeHotkey(composed), "");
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
    this.liveRaw = "";
    this.pendingRaw = `${this.request?.defaultHotkey ?? ""}`.trim();
    this.partialDisplay = "";
    this.setManualFromRaw(this.pendingRaw, true);
    this.error = "";
    this.status = this.pendingRaw ? "Default hotkey restored. Press Save to use it." : "This setting has no default hotkey.";
  }

  /** Validates and saves. A conflicting entry is taken over in one host call when the request can; otherwise it is removed first. Returns true when the recorder can close. */
  async apply(): Promise<boolean> {
    const request = this.request;
    if (!request || this.saving) return false;
    // Save while recording stops it. A key that was not complete yet does not count, so the hotkey from before is saved.
    if (this.recording) { this.cancelRecording(); this.cancelledAt = 0; }
    if (request.kind === "modifiers") return this.applySetting(request, parseHotkey(this.pendingRaw).modifiers.join(""), "No modifier keys chosen. Choose one or more, for example Alt + Shift.");
    // A letter is stored small, as the plugins write them ("e"); the mini keyboard shows it large.
    if (request.kind === "key") return this.applySetting(request, this.pendingRaw.trim().replace(/^[A-Z]$/, letter => letter.toLowerCase()), "No key chosen. Choose one, for example Left Shift.");
    const hotkey = withHotkeyFlags(this.pendingRaw, this.options.wildcard, this.options.passthrough);
    if (!hotkey) {
      this.error = `No hotkey to save. Record one, or choose modifiers and a key in Manual Setup, ${EXAMPLE}.`;
      return false;
    }
    const readable = humanizeHotkey(hotkey);
    // A hotkey that was already saved stays allowed, so an old risky hotkey can get a new action. The host checks the same way.
    const reason = this.options.allowRisky || `${request.hotkey ?? ""}`.trim().toLowerCase() === hotkey.toLowerCase() ? "" : riskyHotkeyReason(hotkey);
    if (reason) {
      this.error = riskyHotkeyMessage(reason);
      return false;
    }
    let handler = request.action ? request.action.handler || request.action.name : "";
    if (request.action && this.choice) {
      if (!this.choiceValue) {
        this.error = `No command chosen. Choose one in Command, for example "${this.choice.choices[0]}", then save.`;
        return false;
      }
      handler = handlerWithChoice(request.action.name, this.choiceValue, this.choice.suffix);
    }
    this.error = "";
    this.saving = true;
    const conflict = request.findConflict?.(hotkey) ?? null;
    const takeFrom = conflict?.takeFrom && request.canTake ? conflict.takeFrom : "";
    const deferred = Boolean(request.defers?.(hotkey, handler));
    if (conflict && !takeFrom && !deferred) {
      const removed = await this.run(() => conflict.replace());
      if (this.request !== request) return false;
      if (!removed.ok) {
        this.saving = false;
        this.error = `Could not remove ${readable} from ${conflict.owner}: ${removed.error || "the host did not accept the change"}. Try again, or record a different key.`;
        return false;
      }
    }
    const result = await this.run(() => request.save(hotkey, this.options.allowRisky, handler, takeFrom || undefined, deferred && conflict && !takeFrom ? conflict : undefined));
    this.saving = false;
    if (this.request !== request) return false;
    if (!result.ok) {
      const error = result.error || "Failed to save hotkey.";
      this.error = conflict && !takeFrom ? `${error} ${readable} was already removed from ${conflict.owner}. Assign it there again if you need it.` : error;
      return false;
    }
    return true;
  }

  /** Saves a key setting that is not a hotkey: modifier tokens ("!+") or one key ("LShift"). It cannot be empty. */
  private async applySetting(request: RecorderRequest, value: string, emptyError: string): Promise<boolean> {
    if (!value) {
      this.error = emptyError;
      return false;
    }
    this.error = "";
    this.saving = true;
    const result = await this.run(() => request.save(value, false, ""));
    this.saving = false;
    if (this.request !== request) return false;
    if (!result.ok) {
      this.error = result.error || "Failed to save the keys.";
      return false;
    }
    return true;
  }

  private async run(call: () => Promise<SaveResult>): Promise<SaveResult> {
    try {
      return await call();
    } catch (error) {
      return { ok: false, error: (error as Error).message };
    }
  }
}
