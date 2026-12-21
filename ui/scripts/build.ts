// Writes dist/index.html, dist/assets/settings.js and dist/assets/settings.css. Haribol!.ahk lists these names as exe resources.
import { mkdirSync, rmSync } from "node:fs";
import { join } from "node:path";
import { bundle, root } from "./bundle.ts";

const started = performance.now();
const { js, css } = await bundle(false);
const dist = join(root, "dist");
// The folder is cleared only after the bundle succeeded, so a failed build keeps the last good one.
rmSync(dist, { recursive: true, force: true });
mkdirSync(join(dist, "assets"), { recursive: true });
const files: [string, string][] = [["index.html", await Bun.file(join(root, "index.html")).text()], ["assets/settings.js", js], ["assets/settings.css", css]];
for (const [name, text] of files) {
  await Bun.write(join(dist, name), text);
  console.log(`dist/${name}  ${(Buffer.byteLength(text) / 1000).toFixed(1)} kB`);
}
console.log(`Built in ${Math.round(performance.now() - started)} ms.`);
