import { expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

// The page gets its colors from applyTheme of the settings page (ui/src/theme.ts). When that changes its variables, the page loses its colors without an error (2026-12-26: no outline of the active workspace, dark titles). So every theme variable that the page reads without a fallback must be set.
test("every theme variable of the page is set by applyTheme", async () => {
  const set = new Map<string, string>();
  const root = { dataset: {} as Record<string, string>, setAttribute: () => {}, removeAttribute: () => {}, toggleAttribute: () => {}, style: { setProperty: (name: string, value: string) => set.set(name, value), removeProperty: (name: string) => set.delete(name) } };
  (globalThis as unknown as { document: unknown }).document = { documentElement: root };
  const { applyTheme } = await import("../../../../ui/src/theme.ts");
  for (const theme of ["komandir", "light"] as const) {
    set.clear();
    applyTheme(theme);
    const folder = import.meta.dir;
    const used = new Set(readdirSync(folder).filter(name => /\.(svelte|css)$/.test(name)).flatMap(name => [...readFileSync(join(folder, name), "utf8").matchAll(/var\((--(?:karatala-color|theme)-[\w-]+)\)/g)].map(match => match[1]!)));
    expect(used.size).toBeGreaterThan(5);
    expect([...used].filter(name => !set.get(name))).toEqual([]);
  }
});
