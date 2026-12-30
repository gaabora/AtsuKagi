// AHK hotkey text: readable labels, parsing and manual composition.
// Port of includes/ui/classes/hotkeyUtils.js and the parse/compose parts of HotkeyRecorderController.js.
import { actionArgumentsOf, actionNameOf, readArgument, splitArguments } from "./actionText";

const MOUSE_KEYS: Record<string, string> = {
  LButton: "Mouse Left", RButton: "Mouse Right", MButton: "Mouse Middle",
  WheelUp: "Mouse Wheel Up", WheelDown: "Mouse Wheel Down", WheelLeft: "Mouse Wheel Left", WheelRight: "Mouse Wheel Right",
  XButton1: "Mouse Button 4", XButton2: "Mouse Button 5",
};

const SIDE_PREFIXES: Record<string, string> = { "<^": "LCtrl", ">^": "RCtrl", "<!": "LAlt", ">!": "RAlt", "<+": "LShift", ">+": "RShift", "<#": "LWin", ">#": "RWin" };
const SINGLE_PREFIXES: Record<string, string> = { "*": "Wildcard", "~": "Passthrough", "^": "Ctrl", "!": "Alt", "+": "Shift", "#": "Win" };

// The keys of the Russian layout on the same place as the US keys. An old recording could save the letter of the layout ("у" for E).
const RUSSIAN_KEYS = "йq цw уe кr еt нy гu шi щo зp х[ ъ] фa ыs вd аf пg рh оj лk дl ж; э' яz чx сc мv иb тn ьm б, ю. ё`";
const LAYOUT_KEYS: Record<string, string> = Object.fromEntries(RUSSIAN_KEYS.split(" ").map(pair => [pair[0]!, pair[1]!.toUpperCase()]));
const SYMBOL_CODES: Record<string, string> = { BA: ";", BB: "=", BC: ",", BD: "-", BE: ".", BF: "/", C0: "`", DB: "[", DC: "\\", DD: "]", DE: "'" };

/**
 * The key by its place on the keyboard, the same in every layout: "у" and "vk45" give "E", "vkBA" gives ";". Other names stay as they are.
 * The hotkeys of the host work by the key too, so this is the name to show and to compare.
 */
export function physicalKeyName(key: string): string {
  const text = `${key ?? ""}`.trim();
  const layoutKey = LAYOUT_KEYS[text.toLowerCase()];
  if (layoutKey) return layoutKey;
  const match = /^vk([0-9a-f]{2})(?:sc[0-9a-f]{3})?$/i.exec(text);
  if (!match) return text;
  const code = match[1]!.toUpperCase();
  const number = parseInt(code, 16);
  if ((number >= 0x30 && number <= 0x39) || (number >= 0x41 && number <= 0x5a)) return String.fromCharCode(number);
  return SYMBOL_CODES[code] ?? text;
}

/** Readable name of one AHK key, for example "XButton1" gives "Mouse Button 4". A letter shows large, by its key: "e" and "у" give "E". */
export function humanizeKeyName(key: string): string {
  const text = physicalKeyName(key);
  if (!text) return "";
  if (/^[a-z]$/.test(text)) return text.toUpperCase();
  if (Object.hasOwn(MOUSE_KEYS, text)) return MOUSE_KEYS[text];
  // A key in Send format, such as {Escape}.
  let match = /^\{(\w+)\}$/.exec(text);
  if (match) return humanizeKeyName(match[1]);
  match = /^(\d+)Joy(\d+)$/i.exec(text);
  if (match) return `Gamepad ${match[1]} Button ${match[2]}`;
  match = /^(\d+)JoyPOV$/i.exec(text);
  if (match) return `Gamepad ${match[1]} D-Pad`;
  match = /^(\d+)Joy([XYZRUV])$/i.exec(text);
  if (match) return `Gamepad ${match[1]} Axis ${match[2].toUpperCase()}`;
  // Only the Rust version has hotkeys for one direction of the D-pad, a stick or another axis. `shown_name` in native/core/src/hotkey_record.rs says the same words.
  match = /^(\d+)Joy(Pad|Stick)(Up|Down|Left|Right)$/i.exec(text);
  if (match) return `Gamepad ${match[1]} ${match[2]!.toLowerCase() === "pad" ? "D-Pad" : "Stick"} ${match[3]![0]!.toUpperCase()}${match[3]!.slice(1).toLowerCase()}`;
  match = /^(\d+)Joy([ZRUV])(Min|Max)$/i.exec(text);
  if (match) return `Gamepad ${match[1]} Axis ${match[2]!.toUpperCase()} ${match[3]!.toLowerCase() === "min" ? "Low" : "High"}`;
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

/**
 * Keys that people need alone, with the reason. The host list is AKApp.RISKY_KEYS in includes/AKApp.ahk: the host blocks a risky hotkey on save,
 * and this copy only lets the page say so before the host call and lets the browser preview behave the same. A test keeps both lists equal.
 */
export const RISKY_KEYS: Record<string, string> = {
  lbutton: "the left mouse button clicks", rbutton: "the right mouse button opens menus", wheelup: "the mouse wheel scrolls", wheeldown: "the mouse wheel scrolls",
  space: "you type with it", enter: "it confirms and starts new lines", numpadenter: "it confirms and starts new lines", escape: "it closes and cancels", tab: "it moves between fields",
  backspace: "you delete text with it", delete: "you delete text with it", up: "you move with it", down: "you move with it", left: "you move with it", right: "you move with it",
  ctrl: "every shortcut uses it", lctrl: "every shortcut uses it", rctrl: "every shortcut uses it", control: "every shortcut uses it", lcontrol: "every shortcut uses it", rcontrol: "every shortcut uses it",
  shift: "every shortcut uses it", lshift: "every shortcut uses it", rshift: "every shortcut uses it", alt: "every shortcut uses it", lalt: "every shortcut uses it", ralt: "every shortcut uses it",
  lwin: "every shortcut uses it", rwin: "every shortcut uses it",
};
/** Shift with these keys is normal typing and text selection (AKApp.SHIFT_RISKY_KEYS). */
export const SHIFT_RISKY_KEYS = new Set(["space", "enter", "tab", "backspace", "delete", "up", "down", "left", "right", "home", "end"]);
const KEY_ALIASES: Record<string, string> = { esc: "escape", bs: "backspace", del: "delete", ins: "insert", return: "enter" };

/** Why a hotkey is risky, or "" (as AKApp.RiskyHotkeyReason). Only a key alone, or Shift with a typing key; "~" and "A & B" are never risky. */
export function riskyHotkeyReason(hotkey: string): string {
  const text = `${hotkey ?? ""}`.trim().replace(/\s+up$/i, "");
  if (!text || /\S\s*&\s*\S/.test(text)) return "";
  const match = /^([*~$<>^!+#]*)(.+)$/.exec(text);
  if (!match || match[1]!.includes("~")) return "";
  const modifiers = match[1]!.replace(/[*$<>]/g, "");
  if (modifiers.replace(/\+/g, "")) return "";
  let keyName = match[2]!;
  const code = /^vk([0-9a-f]{2})$/i.exec(keyName);
  if (code) {
    const value = parseInt(code[1]!, 16);
    if ((value >= 0x30 && value <= 0x39) || (value >= 0x41 && value <= 0x5a)) keyName = String.fromCharCode(value).toLowerCase();
  }
  const key = KEY_ALIASES[keyName.toLowerCase()] ?? keyName.toLowerCase();
  const typing = keyName.length === 1 || /^numpad[0-9]$/.test(key) || key === "numpaddot";
  const label = keyName.length === 1 ? keyName.toUpperCase() : keyName;
  if (modifiers) return typing || SHIFT_RISKY_KEYS.has(key) ? `Shift+${label} is normal typing or text selection` : "";
  if (typing) return `${label} alone is a key you type with`;
  return RISKY_KEYS[key] ? `${label} alone is needed in every program: ${RISKY_KEYS[key]}` : "";
}
export const isRiskyHotkey = (hotkey: string) => riskyHotkeyReason(hotkey) !== "";
/** The message of a blocked hotkey, the same as the host's. */
export const riskyHotkeyMessage = (reason: string) => `Risky hotkey blocked: ${reason}. Add a modifier such as Ctrl, turn on Passthrough (~) so programs still get the key, or turn on Allow risky keys in More options to save it anyway.`;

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

/** Readable label from an identifier: "ReloadAppHotkey" gives "Reload App Hotkey". */
export function humanizeLabel(value: string): string {
  return `${value ?? ""}`.trim().replace(/[_-]+/g, " ").replace(/([a-z\d])([A-Z])/g, "$1 $2").replace(/\s+/g, " ").trim().replace(/\b\w/g, character => character.toUpperCase());
}

export interface ActionChoice { choices: string[]; selected: string; suffix: string }

/**
 * Command choice for an action with firstArgChoices. It is offered only when the saved handler calls the same action,
 * for example "Navigate" or "Navigate(back,q)". Later arguments (",q") are kept when the command changes.
 * parameters are the parameter names of the action, for "Navigate(direction=back)". The command is the first one.
 */
export function actionChoiceFor(actionName: string, fullHandler: string, choices: readonly string[], parameters: readonly string[] = []): ActionChoice | null {
  const list = choices.map(choice => `${choice}`.trim()).filter(Boolean);
  const text = `${fullHandler || actionName}`.trim();
  if (!list.length || !/^\w+(?:\([\s\S]*\))?$/.test(text) || actionNameOf(text) !== actionName) return null;
  const parts = splitArguments(actionArgumentsOf(text));
  const values = parts.map(part => readArgument(part, parameters));
  const at = values.findIndex((value, idx) => value.name ? value.name === parameters[0] : idx === 0);
  const current = values[at]?.value.toLowerCase() ?? "";
  // The command is written first and without a name, so the others keep their order.
  const others = parts.filter((_, idx) => idx !== at);
  return { choices: list, selected: list.includes(current) ? current : "", suffix: others.map(part => `, ${part}`).join("") };
}

export const handlerWithChoice = (actionName: string, choice: string, suffix: string) => `${actionName}(${choice}${suffix})`;
