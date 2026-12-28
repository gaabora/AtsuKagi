// The setting LayoutRules of the Text Locale Manager: a JSON list such as [{"window":"exe:Telegram.exe","layout":"RUS"}].

export interface LayoutRule { window: string; layout: string }

/** The rules of the saved text. Text that is no list gives no rules, and an entry without a window or a layout is left out. */
export function readLayoutRules(value: unknown): LayoutRule[] {
  let parsed: unknown;
  try { parsed = JSON.parse(`${value ?? ""}` || "[]"); } catch { return []; }
  return (Array.isArray(parsed) ? parsed : [])
    .map(rule => ({ window: `${rule?.window ?? ""}`.trim(), layout: `${rule?.layout ?? ""}`.trim() }))
    .filter(rule => rule.window && rule.layout);
}

/** The text for the config file. The file cannot keep every letter, so letters outside ASCII become \uXXXX. */
export const writeLayoutRules = (rules: LayoutRule[]): string =>
  JSON.stringify(rules.map(({ window, layout }) => ({ window, layout }))).replace(/[\u007f-\uffff]/g, letter => `\\u${letter.charCodeAt(0).toString(16).padStart(4, "0")}`);

const isSame = (first: string, second: string) => first.toLowerCase() === second.toLowerCase();

/** Adds a window with the layout of the last rule, else with the last layout: the first one is mostly the default. A window that has a rule changes nothing. */
export function addLayoutRule(rules: LayoutRule[], window: string, layouts: string[]): LayoutRule[] {
  const layout = rules.at(-1)?.layout ?? layouts.at(-1);
  return !window || !layout || rules.some(rule => isSame(rule.window, window)) ? rules : [...rules, { window, layout }];
}
