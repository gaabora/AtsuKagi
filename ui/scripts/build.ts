// Writes dist/<page>.html, dist/assets/<name>.js and dist/assets/<name>.css for each page of PAGES. Haribol!.ahk lists the files of the settings page as exe resources.
import { mkdirSync, rmSync } from "node:fs";
import { join } from "node:path";
import { bundle, PAGES, root } from "./bundle.ts";

const started = performance.now();
const bundles = await Promise.all(PAGES.map(page => bundle(false, page.name)));
const dist = join(root, "dist");
// The folder is cleared only after the bundle succeeded, so a failed build keeps the last good one.
rmSync(dist, { recursive: true, force: true });
mkdirSync(join(dist, "assets"), { recursive: true });
const files = (await Promise.all(PAGES.map(async ({ html, name }, idx): Promise<[string, string][]> => [[html, await Bun.file(join(root, html)).text()], [`assets/${name}.js`, bundles[idx]!.js], [`assets/${name}.css`, bundles[idx]!.css]]))).flat();
for (const [name, text] of files) {
  await Bun.write(join(dist, name), text);
  console.log(`dist/${name}  ${(Buffer.byteLength(text) / 1000).toFixed(1)} kB`);
}
console.log(`Built in ${Math.round(performance.now() - started)} ms.`);
