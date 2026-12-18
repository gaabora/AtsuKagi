// AHK hotkey text: readable labels, parsing and manual composition.
// Port of includes/ui/classes/hotkeyUtils.js and the parse/compose parts of HotkeyRecorderController.js.

const MOUSE_KEYS: Record<string, string> = {
  LButton: "Mouse Left", RButton: "Mouse Right", MButton: "Mouse Middle",
  WheelUp: "Mouse Wheel Up", WheelDown: "Mouse Wheel Down", WheelLeft: "Mouse Wheel Left", WheelRight: "Mouse Wheel Right",
  XButton1: "Mouse Button 4", XButton2: "Mouse Button 5",
};

const SIDE_PREFIXES: Record<string, string> = { "<^": "LCtrl", ">^": "RCtrl", "<!": "LAlt", ">!": "RAlt", "<+": "LShift", ">+": "RShift", "<#": "LWin", ">#": "RWin" };
const SINGLE_PREFIXES: Record<string, string> = { "*": "Wildcard", "~": "Passthrough", "^": "Ctrl", "!": "Alt", "+": "Shift", "#": "Win" };

/** Readable name of one AHK key, for example "XButton1" gives "Mouse Button 4". */
export function humanizeKeyName(key: string): string {
  const text = `${key ?? ""}`.trim();
  if (!text) return "";
  if (Object.hasOwn(MOUSE_KEYS, text)) return MOUSE_KEYS[text];
  let match = /^(\d+)Joy(\d+)$/i.exec(text);
  if (match) return `Gamepad ${match[1]} Button ${match[2]}`;
  match = /^(\d+)JoyPOV$/i.exec(text);
  if (match) return `Gamepad ${match[1]} D-Pad`;
  match = /^(\d+)Joy([XYZRUV])$/i.exec(text);
  if (match) return `Gamepad ${match[1]} Axis ${match[2].toUpperCase()}`;
  match = /^Joy(\d+)$/i.exec(text);
  if (match) return `Gamepad Button ${match[1]}`;
  return text;
}

/** Readable AHK hotkey, for example "^#!Backspace" gives "Ctrl + Win + Alt + Backspace". */
export function humanizeHotkey(hotkey: string): string {
  if (!hotkey) return "";
  const input = `${hotkey}`.trim();
  const comboParts = input.split(/\s*&\s*/).map(part => part.trim()).filter(Boolean);
  if (comboParts.length >= 2) return comboParts.map(part => humanizeKeyName(part.replace(/^[*~$]+/, ""))).join(" & ");
  const labels: string[] = [];
  let i = 0;
  while (i < input.length) {
    const two = input.slice(i, i + 2);
    if (SIDE_PREFIXES[two]) { labels.push(SIDE_PREFIXES[two]); i += 2; continue; }
    const one = input[i];
    if (SINGLE_PREFIXES[one]) { labels.push(SINGLE_PREFIXES[one]); i += 1; continue; }
    break;
  }
  const key = input.slice(i).trim();
  if (key) labels.push(humanizeKeyName(key));
  return labels.join(" + ");
}

/** Single keys for Keycap display: "Ctrl + Alt + K" gives ["Ctrl", "Alt", "K"]. A custom combination keeps "&". */
export function hotkeyKeycaps(hotkey: string): string[] {
  const readable = humanizeHotkey(hotkey);
  if (!readable) return [];
  if (readable.includes(" & ")) return readable.split(" & ").flatMap((part, idx) => (idx ? ["&", part] : [part]));
  return readable.split(" + ");
}

export type ModifierName = "Ctrl" | "Alt" | "Shift" | "Win" | "LCtrl" | "RCtrl" | "LAlt" | "RAlt" | "LShift" | "RShift" | "LWin" | "RWin";

export const GENERIC_MODIFIERS: ModifierName[] = ["Shift", "Ctrl", "Win", "Alt"];
export const SIDE_MODIFIERS: ModifierName[] = ["LShift", "LCtrl", "LWin", "LAlt", "RShift", "RCtrl", "RWin", "RAlt"];

const TOKEN_TO_GENERIC: Record<string, ModifierName> = { "^": "Ctrl", "!": "Alt", "+": "Shift", "#": "Win", "<^": "Ctrl", ">^": "Ctrl", "<!": "Alt", ">!": "Alt", "<+": "Shift", ">+": "Shift", "<#": "Win", ">#": "Win" };
const TOKEN_TO_SIDE: Record<string, ModifierName> = { "^": "LCtrl", "!": "LAlt", "+": "LShift", "#": "LWin", "<^": "LCtrl", ">^": "RCtrl", "<!": "LAlt", ">!": "RAlt", "<+": "LShift", ">+": "RShift", "<#": "LWin", ">#": "RWin" };
const MODIFIER_TO_TOKEN: Record<ModifierName, string> = { Ctrl: "^", Alt: "!", Shift: "+", Win: "#", LCtrl: "<^", RCtrl: ">^", LAlt: "<!", RAlt: ">!", LShift: "<+", RShift: ">+", LWin: "<#", RWin: ">#" };

export interface ParsedHotkey { modifiers: string[]; key: string; prefixKey: string }

/** Splits an AHK hotkey into modifier tokens, the main key and the custom prefix key of "A & B". Flags *, ~ and $ are ignored. */
export function parseHotkey(hotkey: string): ParsedHotkey {
  const input = `${hotkey ?? ""}`.trim().replace(/[*~$]/g, "");
  const modifiers: string[] = [];
  let i = 0;
  while (i < input.length) {
    const two = input.slice(i, i + 2);
    if (SIDE_PREFIXES[two]) { modifiers.push(two); i += 2; continue; }
    if ("^!+#".includes(input[i])) { modifiers.push(input[i]); i += 1; continue; }
    break;
  }
  const remaining = input.slice(i).trim();
  const parts = remaining.split(/\s*&\s*/).filter(Boolean);
  return { modifiers, key: parts.length >= 2 ? parts.slice(1).join(" & ") : remaining, prefixKey: parts.length >= 2 ? parts[0] : "" };
}

/** Modifier buttons that a parsed hotkey turns on, in generic or left/right mode. */
export function modifiersOf(parsed: ParsedHotkey, sideSpecific: boolean): Set<ModifierName> {
  const map = sideSpecific ? TOKEN_TO_SIDE : TOKEN_TO_GENERIC;
  return new Set(parsed.prefixKey ? [] : parsed.modifiers.map(token => map[token]).filter(Boolean));
}

export interface ManualHotkey {
  modifiers: Iterable<ModifierName>;
  sideSpecific: boolean;
  key: string;
  prefixKey: string;
  useCustomModifier: boolean;
  modifiersOnly: boolean;
}

/** Builds the AHK hotkey text from the Manual Setup controls. Returns "" when the selection is not complete. */
export function composeManualHotkey(manual: ManualHotkey): string {
  const key = `${manual.key ?? ""}`.trim();
  if (manual.useCustomModifier) {
    const prefix = `${manual.prefixKey ?? ""}`.trim();
    if (!prefix || !key || prefix.toLowerCase() === key.toLowerCase()) return "";
    return `${prefix} & ${key}`;
  }
  const allowed = manual.sideSpecific ? SIDE_MODIFIERS : GENERIC_MODIFIERS;
  const selected = new Set(manual.modifiers);
  const tokens = allowed.filter(name => selected.has(name)).map(name => MODIFIER_TO_TOKEN[name]).join("");
  if (manual.modifiersOnly) return tokens;
  return key ? `${tokens}${key}` : "";
}

/** Adds the wildcard and passthrough flags in the same order as the current recorder: "~*key". */
export function withHotkeyFlags(hotkey: string, wildcard: boolean, passthrough: boolean): string {
  let result = `${hotkey ?? ""}`;
  if (wildcard && !result.startsWith("*")) result = `*${result}`;
  if (passthrough && !result.startsWith("~")) result = `~${result}`;
  return result.trim();
}

export const RISKY_HOTKEYS = new Set(["ESC", "ENTER", "LBUTTON", "RBUTTON"]);
export const isRiskyHotkey = (hotkey: string) => RISKY_HOTKEYS.has(`${hotkey ?? ""}`.trim().toUpperCase());

export interface KeyChoice { value: string; label: string; search: string }

const SPECIAL_KEYS: [string, string][] = [
  ["LShift", "Left Shift"], ["RShift", "Right Shift"], ["LCtrl", "Left Ctrl"], ["RCtrl", "Right Ctrl"],
  ["LAlt", "Left Alt"], ["RAlt", "Right Alt"], ["LWin", "Left Win"], ["RWin", "Right Win"],
  ["Esc", "Escape"], ["Tab", "Tab"], ["Enter", "Enter"], ["Space", "Space"],
  ["Backspace", "Backspace"], ["Delete", "Delete"], ["Insert", "Insert"],
  ["Home", "Home"], ["End", "End"], ["PgUp", "Page Up"], ["PgDn", "Page Down"],
  ["Up", "Arrow Up"], ["Down", "Arrow Down"], ["Left", "Arrow Left"], ["Right", "Arrow Right"],
  ["CapsLock", "Caps Lock"], ["NumLock", "Num Lock"], ["ScrollLock", "Scroll Lock"],
  ["PrintScreen", "Print Screen"], ["Pause", "Pause"], ["AppsKey", "Context Menu"],
  ...Array.from({ length: 10 }, (_, digit): [string, string] => [`Numpad${digit}`, `Numpad ${digit}`]),
  ["NumpadDot", "Numpad ."], ["NumpadAdd", "Numpad +"], ["NumpadSub", "Numpad -"], ["NumpadMult", "Numpad *"], ["NumpadDiv", "Numpad /"],
  ["NumpadEnter", "Numpad Enter"], ["Volume_Mute", "Volume Mute"], ["Volume_Down", "Volume Down"], ["Volume_Up", "Volume Up"],
  ["Media_Play_Pause", "Media Play/Pause"], ["Media_Next", "Media Next"], ["Media_Prev", "Media Previous"], ["Media_Stop", "Media Stop"],
  ["LButton", "Mouse Left"], ["RButton", "Mouse Right"], ["MButton", "Mouse Middle"], ["WheelUp", "Mouse Wheel Up"], ["WheelDown", "Mouse Wheel Down"],
];

/** Keys offered by Manual Setup: letters, digits, F1 to F24 and named keys. */
export const KEY_CATALOG: KeyChoice[] = [
  ...Array.from({ length: 26 }, (_, idx) => String.fromCharCode(65 + idx)).map(letter => [letter, letter] as [string, string]),
  ...Array.from({ length: 10 }, (_, digit) => [`${digit}`, `${digit}`] as [string, string]),
  ...Array.from({ length: 24 }, (_, idx) => [`F${idx + 1}`, `F${idx + 1}`] as [string, string]),
  ...SPECIAL_KEYS,
].map(([value, label]) => ({ value, label, search: `${value} ${label}`.toLowerCase() }));

/** Keys matching a filter. A current value outside the catalog stays available and is marked as custom. */
export function filterKeys(filter: string, current = ""): KeyChoice[] {
  const needle = `${filter ?? ""}`.trim().toLowerCase();
  const list = needle ? KEY_CATALOG.filter(item => item.search.includes(needle)) : [...KEY_CATALOG];
  const wanted = `${current ?? ""}`.trim();
  if (wanted && !KEY_CATALOG.some(item => item.value === wanted)) list.push({ value: wanted, label: `${humanizeKeyName(wanted)} [custom]`, search: wanted.toLowerCase() });
  return list;
}

/** Name of the action function in an action text: "Navigate(north, q)" gives "Navigate". */
export function actionNameOf(actionText: string): string {
  const text = `${actionText ?? ""}`.trim();
  const idx = text.indexOf("(");
  return (idx === -1 ? text : text.slice(0, idx)).trim();
}

/** Readable label from an identifier: "ReloadAppHotkey" gives "Reload App Hotkey". */
export function humanizeLabel(value: string): string {
  return `${value ?? ""}`.trim().replace(/[_-]+/g, " ").replace(/([a-z\d])([A-Z])/g, "$1 $2").replace(/\s+/g, " ").trim().replace(/\b\w/g, character => character.toUpperCase());
}

export interface ActionChoice { choices: string[]; selected: string; suffix: string }

/**
 * Command choice for an action with firstArgChoices. It is offered only when the saved handler calls the same action,
 * for example "Navigate" or "Navigate(back,q)". Later arguments (",q") are kept when the command changes.
 */
export function actionChoiceFor(actionName: string, fullHandler: string, choices: readonly string[]): ActionChoice | null {
  const list = choices.map(choice => `${choice}`.trim()).filter(Boolean);
  const match = /^(\w+)(?:\(([^,)]*)(,.*)?\))?$/.exec(`${fullHandler || actionName}`.trim());
  if (!list.length || !match || match[1] !== actionName) return null;
  const current = (match[2] ?? "").trim().toLowerCase();
  return { choices: list, selected: list.includes(current) ? current : "", suffix: match[3] ?? "" };
}

export const handlerWithChoice = (actionName: string, choice: string, suffix: string) => `${actionName}(${choice}${suffix})`;
