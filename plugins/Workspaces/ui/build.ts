// Writes dist/index.html, dist/overview.js and dist/overview.css. These files are in Git, so Haribol! runs without a build.
// The script is one classic IIFE: an exe serves resources without a Content-Type, and WebView2 refuses module scripts without one.
import { readFileSync } from "node:fs";
import { join, relative } from "node:path";
import type { BunPlugin } from "bun";
import { compile, compileModule } from "svelte/compiler";

const root = import.meta.dir;
const exampleFolder = process.argv[2] === "--example" ? process.argv[3] : undefined;
const target = exampleFolder ?? join(root, "dist");
const named = (path: string) => relative(root, path).replaceAll("\\", "/");
const svelte: BunPlugin = {
  name: "svelte",
  setup(build) {
    const styles = new Map<string, string>();
    const transpiler = new Bun.Transpiler({ loader: "ts", target: "browser" });
    build.onLoad({ filter: /\.svelte$/ }, ({ path }) => {
      const { js, css } = compile(readFileSync(path, "utf8"), { filename: named(path), generate: "client", css: "external" });
      if (!css?.code) return { contents: js.code, loader: "js" };
      styles.set(path, css.code);
      return { contents: `import ${JSON.stringify(`svelte-style:${path}.css`)};\n${js.code}`, loader: "js" };
    });
    build.onLoad({ filter: /\.svelte\.ts$/ }, ({ path }) => ({ contents: compileModule(transpiler.transformSync(readFileSync(path, "utf8")), { filename: named(path), generate: "client" }).js.code, loader: "js" }));
    build.onResolve({ filter: /^svelte-style:/ }, ({ path }) => ({ path: path.slice("svelte-style:".length), namespace: "svelte-style" }));
    build.onLoad({ filter: /./, namespace: "svelte-style" }, ({ path }) => ({ contents: styles.get(path.slice(0, -".css".length)) ?? "", loader: "css" }));
  },
};

const result = await Bun.build({ entrypoints: [join(root, exampleFolder ? "src/example.ts" : "src/main.ts")], target: "browser", format: "iife", minify: true, define: { "process.env.NODE_ENV": '"production"' }, conditions: ["production"], plugins: [svelte], throw: false });
if (!result.success) throw new Error(result.logs.join("\n"));
for (const output of result.outputs) {
  const name = output.path.endsWith(".css") ? "overview.css" : "overview.js";
  await Bun.write(join(target, name), await output.text());
  console.log(`${name} ${(output.size / 1000).toFixed(1)} kB`);
}
await Bun.write(join(target, "index.html"), await Bun.file(join(root, "index.html")).text());
