// Swap Buttons Handler rules on the settings page. The host checks rules with plugins/SwapButtonsHandler/SwapRules.ahk and saves only valid ones;
// this file has the same checks and texts, so the page marks problems while the user edits, and the browser preview behaves like the host.
import { isPickerKey } from "../hotkeys/keyboard";

export type SwapMode = "swap" | "remap";
export interface SwapRule { from: string; to: string; mode: SwapMode; apps: string[]; enabled: boolean }
export interface CheckedRule extends SwapRule { errors: string[]; warnings: string[] }
export interface SwapRulesReply { ok: boolean; error?: string; rules?: CheckedRule[]; paused?: boolean; suspendHotkey?: string }

export const MAX_RULES = 32;
const MOUSE_KEYS = ["LButton", "RButton", "MButton", "XButton1", "XButton2", "WheelUp", "WheelDown", "WheelLeft", "WheelRight"];
const MODIFIERS = new Set(["ctrl", "lctrl", "rctrl", "control", "lcontrol", "rcontrol", "shift", "lshift", "rshift", "alt", "lalt", "ralt", "lwin", "rwin"]);

/** A rule as the page and the host expect it: names trimmed, programs in lower case, mode and switch normalized. */
export function normalizeRule(rule: Partial<SwapRule> | null | undefined): SwapRule {
  const apps = Array.isArray(rule?.apps) ? rule.apps.map(app => `${app ?? ""}`.trim().toLowerCase()).filter(Boolean) : [];
  return { from: `${rule?.from ?? ""}`.trim(), to: `${rule?.to ?? ""}`.trim(), mode: rule?.mode === "remap" ? "remap" : "swap", apps, enabled: rule?.enabled === undefined ? true : !!rule.enabled };
}

/** A stable id for a key name, so "a", "A" and "vk41" are one key where the page can tell. "" for a name that is not a key. */
export function keyId(name: string): string {
  const text = `${name ?? ""}`.trim();
  if (!text) return "";
  const mouse = MOUSE_KEYS.find(key => key.toLowerCase() === text.toLowerCase());
  if (mouse) return mouse;
  // Letters and digits have the virtual key code of their upper-case character: "a" and "vk41" are one key.
  if (text.length === 1) return /[a-z0-9]/i.test(text) ? `vk${text.toUpperCase().charCodeAt(0).toString(16).toUpperCase()}` : text === " " ? "" : text;
  const code = /^vk([0-9a-f]{1,2})$/i.exec(text);
  if (code) return `vk${code[1]!.toUpperCase().padStart(2, "0")}`;
  if (/^(vk[0-9a-f]{1,2})?sc[0-9a-f]{1,3}$/i.test(text)) return text.toLowerCase();
  if (MODIFIERS.has(text.toLowerCase()) || isPickerKey(text)) return text.toLowerCase();
  return "";
}

const isModifier = (id: string) => MODIFIERS.has(id);
const label = (name: string) => name.length === 1 ? name.toUpperCase() : name;
const scopesOverlap = (first: string[], second: string[]) => !first.length || !second.length || first.some(app => second.includes(app));

interface Edge { idx: number; physical: string; logical: string; physicalName: string; logicalName: string }

/** The base key of a hotkey without modifiers and " up": "^#!Esc" gives "Esc". "" for "A & B". */
export function hotkeyKey(hotkey: string): string {
  const text = `${hotkey ?? ""}`.trim();
  if (/\S\s*&\s*\S/.test(text)) return "";
  const match = /^([~*$<>^!+#]*)(.+?)(\s+up)?$/i.exec(text);
  return match ? match[2]! : "";
}

/** Checks rules like SwapRules.ahk. hotkeys: the app hotkeys (key -> action) for warnings. suspendHotkey: "" when none is set. */
export function checkRules(input: Partial<SwapRule>[], hotkeys: { hotKey: string; action: string }[] = [], suspendHotkey = "^#!Esc"): CheckedRule[] {
  const rules: CheckedRule[] = input.map(rule => ({ ...normalizeRule(rule), errors: [], warnings: [] }));
  const protectedKeys = new Map<string, string>();
  for (const part of suspendHotkey.split("&")) {
    const key = keyId(hotkeyKey(part));
    if (key) protectedKeys.set(key, `${label(hotkeyKey(part))} is part of the Suspend App hotkey (${suspendHotkey}). Keep it unchanged, so you can always turn all rules off.`);
  }
  if (rules.length > MAX_RULES) rules[MAX_RULES]!.errors.push(`Keep at most ${MAX_RULES} rules.`);
  const ids = rules.map(rule => ({ from: keyId(rule.from), to: keyId(rule.to) }));
  rules.forEach((rule, idx) => {
    const { from, to } = ids[idx]!;
    if (!rule.from) rule.errors.push("Choose the key or button to change.");
    else if (!from) rule.errors.push(`"${rule.from}" is not a key name.`);
    if (!rule.to) rule.errors.push("Choose what the key sends.");
    else if (!to) rule.errors.push(`"${rule.to}" is not a key name.`);
    for (const app of rule.apps) if (!/^[^\\/:*?"<>|]+\.exe$/.test(app)) rule.errors.push(`Write a program file name such as chrome.exe, not "${app}".`);
    if (!from || !to) return;
    if (from === to) { rule.errors.push("A key cannot be changed to itself."); return; }
    if (isModifier(from) || isModifier(to)) rule.errors.push("Ctrl, Shift, Alt and Win cannot be changed here: every shortcut uses them.");
    const swapsRight = rule.mode === "swap" && (from === "RButton" || to === "RButton");
    if ((from === "LButton" || (rule.mode === "swap" && to === "LButton")) && !swapsRight) rule.errors.push("The left button can only be swapped with the right button, so a left click always stays.");
    if ((from === "LButton" || to === "LButton") && rule.mode === "swap" && !suspendHotkey) rule.errors.push("Set the Suspend App hotkey on the General page first. It turns all rules off if the swapped buttons get in the way.");
    for (const key of rule.mode === "swap" ? [from, to] : [from]) if (protectedKeys.has(key)) rule.errors.push(protectedKeys.get(key)!);
  });
  const clean = new Set(rules.map((rule, idx) => rule.errors.length ? -1 : idx));
  const edges: Edge[] = [];
  rules.forEach((rule, idx) => {
    const { from, to } = ids[idx]!;
    if (!rule.enabled || !clean.has(idx) || !from || !to) return;
    edges.push({ idx, physical: from, logical: to, physicalName: rule.from, logicalName: rule.to });
    if (rule.mode === "swap") edges.push({ idx, physical: to, logical: from, physicalName: rule.to, logicalName: rule.from });
  });
  for (const first of edges) {
    for (const second of edges) {
      if (second.idx <= first.idx || first.physical !== second.physical || !scopesOverlap(rules[first.idx]!.apps, rules[second.idx]!.apps)) continue;
      rules[second.idx]!.errors.push(`${label(first.physicalName)} is already changed by rule ${first.idx + 1}.`);
    }
  }
  const reported = new Set<number>();
  const walk = (start: Edge, path: Edge[]) => {
    const last = path.at(-1)!;
    for (const next of edges) {
      if (next.physical !== last.logical || next === start || !scopesOverlap(rules[next.idx]!.apps, rules[last.idx]!.apps)) continue;
      if (next.logical === start.physical) {
        const circle = [...path, next];
        if (circle.length === 2 && circle[0]!.idx === circle[1]!.idx) continue;
        const text = [label(circle[0]!.physicalName), ...circle.map(step => label(step.logicalName))].join(" -> ");
        for (const step of circle) {
          if (reported.has(step.idx)) continue;
          reported.add(step.idx);
          rules[step.idx]!.errors.push(`These rules make a loop: ${text}. Use one swap rule to trade two keys.`);
        }
        continue;
      }
      if (path.some(step => step.physical === next.physical) || path.length > MAX_RULES * 2) continue;
      walk(start, [...path, next]);
    }
  };
  for (const start of edges) walk(start, [start]);
  // Warnings about hotkeys on changed keys.
  rules.forEach((rule, idx) => {
    if (!rule.enabled || rule.errors.length) return;
    const { from, to } = ids[idx]!;
    for (const { hotKey, action } of hotkeys) {
      if (/\S\s*&\s*\S/.test(hotKey)) {
        if (hotKey.split("&").some(part => [from, to].includes(keyId(hotkeyKey(part))))) rule.warnings.push(`The hotkey ${hotKey} uses a changed key. Combinations with & stay on the physical keys.`);
        continue;
      }
      const key = keyId(hotkeyKey(hotKey));
      if (!key) continue;
      if (/^\s*RemapKeyTo\s*\(/i.test(action) && (key === from || key === to)) rule.warnings.push(`The hotkey ${hotKey} already changes this key with ${action.trim()}. It moves with the rule to the key that now sends ${label(hotkeyKey(hotKey))}.`);
      const produced = edges.some(edge => edge.logical === from && scopesOverlap(rules[edge.idx]!.apps, rule.apps));
      if (rule.mode === "remap" && key === from && !produced) rule.warnings.push(`The hotkey ${hotKey} (${action.trim()}) stops working${rule.apps.length ? " in these programs" : ""}: no key sends ${label(rule.from)} while this rule is on.`);
    }
    if (rule.mode === "swap" && (from === "LButton" || to === "LButton")) rule.warnings.push("Programs and Windows still see a physical button in some places, for example while you drag in Win Drag. Suspend App turns all rules off.");
  });
  return rules;
}

export const rulesValid = (rules: CheckedRule[]) => rules.every(rule => !rule.errors.length);

/** "chrome.exe, code.exe" -> ["chrome.exe", "code.exe"]. Spaces, commas and semicolons separate names. */
export const parseApps = (text: string) => [...new Set(`${text ?? ""}`.split(/[\s,;]+/).map(app => app.trim().toLowerCase()).filter(Boolean))];

export const PRESET_SIDE_BUTTONS: SwapRule = { from: "XButton1", to: "XButton2", mode: "swap", apps: [], enabled: true };
export const PRESET_LEFT_RIGHT: SwapRule = { from: "LButton", to: "RButton", mode: "swap", apps: [], enabled: true };
