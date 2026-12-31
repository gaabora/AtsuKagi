// The setting Rules of the page Action Feedback: a JSON list that native/core/src/feedback.rs reads. Which rule wins is decided there.

export type FeedbackResult = "done" | "failed" | "on" | "off";
export type FeedbackPlace = "none" | "tip" | "card";
/** name is an action or a keyboard layout. "" means any of them. A layout has no result. */
export interface FeedbackRule { when: "action" | "layout"; name: string; result: FeedbackResult; sound: string; show: FeedbackPlace; text: string; speak: string }

const RESULTS: readonly string[] = ["done", "failed", "on", "off"];
const PLACES: readonly string[] = ["none", "tip", "card"];
/** The own sounds of sounds.rs, in the same order. */
export const OWN_SOUNDS = ["click", "done", "failed", "on", "off", "low", "high"];

/** A new rule changes nothing until it gets a sound, a text or a phrase. */
export const NEW_RULE: FeedbackRule = { when: "action", name: "", result: "done", sound: "", show: "none", text: "", speak: "" };

function readRule(entry: unknown): FeedbackRule | null {
  if (!entry || typeof entry !== "object" || Array.isArray(entry)) return null;
  const text = (key: keyof FeedbackRule) => `${(entry as Record<string, unknown>)[key] ?? ""}`.trim();
  const when = text("when") || "action", result = text("result") || "done", show = text("show") || "none";
  if (when !== "action" && when !== "layout" || !RESULTS.includes(result) || !PLACES.includes(show)) return null;
  return { when, name: text("name"), result: result as FeedbackResult, sound: text("sound"), show: show as FeedbackPlace, text: text("text"), speak: text("speak") };
}

/** The rules of the saved text. An empty text means the default. An entry that is no rule is left out, as the core does. */
export function readRules(value: unknown, fallback: unknown = "[]"): FeedbackRule[] {
  let parsed: unknown;
  try { parsed = JSON.parse(`${value ?? ""}`.trim() || `${fallback}`); } catch { return []; }
  return (Array.isArray(parsed) ? parsed : []).map(readRule).filter(rule => rule !== null);
}

/** Only the values that say something. */
function plainRule(rule: FeedbackRule): Record<string, string> {
  const plain: Record<string, string> = { when: rule.when, name: rule.name };
  if (rule.when === "action") plain.result = rule.result;
  if (rule.sound) plain.sound = rule.sound;
  if (rule.show !== "none") plain.show = rule.show;
  if (rule.text) plain.text = rule.text;
  if (rule.speak) plain.speak = rule.speak;
  return plain;
}

/** JSON with only ASCII letters: the config file cannot keep every letter, so the others become \uXXXX. */
const asciiJson = (value: unknown): string => JSON.stringify(value).replace(/[\u007f-\uffff]/g, letter => `\\u${letter.charCodeAt(0).toString(16).padStart(4, "0")}`);

export const writeRules = (rules: readonly FeedbackRule[]): string => asciiJson(rules.map(plainRule));
export const writeRule = (rule: FeedbackRule): string => asciiJson(plainRule(rule));

/** The name of a sound for the user: an own sound, or the file name of a path. */
export const soundLabel = (sound: string): string => sound.split(/[\\/]/).at(-1) || sound;

/** When the rule works, for example "Any action, failed". */
export function whenWords(rule: FeedbackRule, labelOf: (name: string) => string): string {
  if (rule.when === "layout") return rule.name ? `Layout ${rule.name}` : "Any layout";
  return `${rule.name ? labelOf(rule.name) : "Any action"}, ${rule.result}`;
}

/** What the rule gives, for example "sound failed, tip". */
export function givesWords(rule: FeedbackRule): string {
  const words = [rule.sound && `sound ${soundLabel(rule.sound)}`, rule.show !== "none" && rule.show, rule.speak && "voice"].filter(Boolean);
  return words.join(", ") || "nothing";
}

const eventOf = (rule: FeedbackRule) => [rule.when, rule.name.toLowerCase(), rule.when === "action" ? rule.result : ""].join("|");
/** True when an earlier rule is for the same event, so this one never works. */
export const isCovered = (rules: readonly FeedbackRule[], idx: number): boolean => rules.slice(0, idx).some(rule => eventOf(rule) === eventOf(rules[idx]!));
