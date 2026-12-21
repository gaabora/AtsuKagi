import { expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { categoryIcon, pageIcon } from "./icons";
import { pluginPageKey } from "./settings/store.svelte";

const pluginsFolder = join(import.meta.dir, "../../plugins");
const generic = pageIcon(pluginPageKey("NoSuchPlugin"));

test("each plugin in plugins/ has its own navigation icon", () => {
  const ids = readdirSync(pluginsFolder).filter(name => name.endsWith(".ahk")).map(name => name.slice(0, -".ahk".length));
  expect(ids.length).toBeGreaterThan(0);
  for (const id of ids) expect(pageIcon(pluginPageKey(id)), id).not.toBe(generic);
});

test("each action category of the plugins has an icon", () => {
  const files = readdirSync(pluginsFolder, { recursive: true, encoding: "utf8" }).filter(name => name.endsWith(".ahk"));
  const categories = new Set<string>();
  for (const file of files) {
    const text = readFileSync(join(pluginsFolder, file), "utf8");
    // Plugin descriptors also have a "category" (a plugin group, not an action category); only Map("action", ...) lines are actions.
    for (const line of text.split("\n").filter(entry => entry.includes('"action"'))) {
      for (const match of line.matchAll(/"category",\s*"([^"]+)"/g)) categories.add(match[1]!);
    }
  }
  expect(categories.size).toBeGreaterThan(0);
  for (const category of categories) expect(categoryIcon(category), category).toBeDefined();
});

test("icons are inline SVG data, so dist/ needs no icon file", () => {
  for (const key of ["general", "plugins", "hotkeys", "logs", pluginPageKey("WinDrag")]) expect(pageIcon(key).url.startsWith("data:image/svg+xml,%3Csvg")).toBe(true);
  expect(categoryIcon("Recovery")?.color).toBeDefined();
  expect(categoryIcon("Unknown category")).toBeUndefined();
});
