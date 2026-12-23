// Updates src/host/plugin-examples.json from the snapshot of the running app (_debug.js): the plugin list and the plugin pages of the browser
// examples stay the same as the real plugins. Run it after a plugin is added, renamed or gets new settings: bun scripts/update-examples.ts
// Only descriptors are copied. Every value becomes the default of its field, so no setting of this computer goes into the examples.
import { join } from "node:path";
import { root } from "./bundle.ts";

interface Field { key: string; value?: unknown; default?: unknown; [name: string]: unknown }
interface Page { id: string; sections?: { fields?: Field[] }[]; actions?: Record<string, unknown>[]; [name: string]: unknown }

const text = await Bun.file(join(root, "..", "_debug.js")).text();
const match = /const state = ([\s\S]*?);\s*\r?\n/.exec(text);
if (!match) throw new Error("No settings snapshot was found in _debug.js. Open the settings window of Haribol once, then run this again.");
const state = JSON.parse(match[1]!) as { generalPage?: Page; plugins: { available: string[]; disabled: string[]; pages: Page[] } };

// The hotkeys of this computer stay out: the examples have their own list in fixtures.ts.
const withoutHotkeys = (page?: Page) => (page?.actions ?? []).map(action => ({ ...action, hotkeys: [] }));
const pages = state.plugins.pages.map(page => ({
  ...page,
  actions: withoutHotkeys(page),
  sections: (page.sections ?? []).map(section => ({ ...section, fields: (section.fields ?? []).map(field => ({ ...field, value: field.default ?? "" })) })),
}));
const examples = { available: state.plugins.available, disabled: state.plugins.disabled, generalActions: withoutHotkeys(state.generalPage), pages };
await Bun.write(join(root, "src", "host", "plugin-examples.json"), `${JSON.stringify(examples, null, 1)}\n`);
console.log(`Wrote ${pages.length} plugin pages and ${examples.available.length} plugins.`);
