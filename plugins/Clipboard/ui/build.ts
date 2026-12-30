// Writes the three pages to dist: the panel (index.html, clipboard.js, clipboard.css), the screenshot editor (editor.*) and the preview after a screenshot (thumb.*). These files are in Git, so Haribol! runs without a build.
// The script is one classic IIFE: an exe serves resources without a Content-Type, and WebView2 refuses module scripts without one.
import { readFileSync } from "node:fs";
import { join, relative } from "node:path";
import type { BunPlugin } from "bun";
import { compile, compileModule } from "svelte/compiler";

const root = import.meta.dir;
const target = join(root, "dist");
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

// Each page is its own script, so the panel and the preview do not load the drawing library of the editor.
const pages = [{ entry: "src/main.ts", name: "clipboard", html: "index.html" }, { entry: "src/editor/main.ts", name: "editor", html: "editor.html" }, { entry: "src/thumb/main.ts", name: "thumb", html: "thumb.html" }];
for (const page of pages) {
  const result = await Bun.build({ entrypoints: [join(root, page.entry)], target: "browser", format: "iife", minify: true, define: { "process.env.NODE_ENV": '"production"' }, conditions: ["production"], plugins: [svelte], throw: false });
  if (!result.success) throw new Error(result.logs.join("\n"));
  for (const output of result.outputs) {
    const name = `${page.name}${output.path.endsWith(".css") ? ".css" : ".js"}`;
    await Bun.write(join(target, name), await output.text());
    console.log(`${name} ${(output.size / 1000).toFixed(1)} kB`);
  }
  await Bun.write(join(target, page.html), await Bun.file(join(root, page.html)).text());
}