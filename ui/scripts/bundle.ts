// Bundles the pages with Bun and the Svelte compiler. Used by build.ts and dev.ts.
import { readFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import type { BunPlugin } from "bun";
import { compile, compileModule } from "svelte/compiler";

export const root = dirname(import.meta.dir);
/** Each page is one HTML file with one script and one stylesheet of its own in assets/. The settings page and hotkey-mode (the menu of a hotkey mode) are pages of both versions of Haribol, device-input only of the Rust core. */
export const PAGES = [{ html: "index.html", entry: "src/main.ts", name: "settings" }, { html: "device-input.html", entry: "src/device.ts", name: "device-input" }, { html: "hotkey-mode.html", entry: "src/hotkeyMode.ts", name: "hotkey-mode" }] as const;
export type PageName = (typeof PAGES)[number]["name"];

function sveltePlugin(dev: boolean): BunPlugin {
  return {
    name: "svelte",
    setup(build) {
      const styles = new Map<string, string>();
      const transpiler = new Bun.Transpiler({ loader: "ts", target: "browser" });
      const named = (path: string) => relative(root, path).replaceAll("\\", "/");
      build.onLoad({ filter: /\.svelte$/ }, ({ path }) => {
        const { js, css } = compile(readFileSync(path, "utf8"), { filename: named(path), generate: "client", css: "external", dev });
        if (!css?.code) return { contents: js.code, loader: "js" };
        styles.set(path, css.code);
        return { contents: `import ${JSON.stringify(`svelte-style:${path}.css`)};\n${js.code}`, loader: "js" };
      });
      build.onLoad({ filter: /\.svelte\.(ts|js)$/ }, ({ path }) => {
        const source = readFileSync(path, "utf8");
        const code = path.endsWith(".ts") ? transpiler.transformSync(source) : source;
        return { contents: compileModule(code, { filename: named(path), generate: "client", dev }).js.code, loader: "js" };
      });
      build.onResolve({ filter: /^svelte-style:/ }, ({ path }) => ({ path: path.slice("svelte-style:".length), namespace: "svelte-style" }));
      build.onLoad({ filter: /./, namespace: "svelte-style" }, ({ path }) => ({ contents: styles.get(path.slice(0, -".css".length)) ?? "", loader: "css" }));
    },
  };
}

/** The script is one classic IIFE: an exe serves resources without a Content-Type, and WebView2 refuses module scripts without one. */
export async function bundle(dev: boolean, page: PageName = "settings"): Promise<{ js: string; css: string }> {
  const result = await Bun.build({
    entrypoints: [join(root, PAGES.find(entry => entry.name === page)!.entry)],
    target: "browser",
    format: "iife",
    minify: !dev,
    sourcemap: dev ? "inline" : "none",
    define: { "process.env.NODE_ENV": JSON.stringify(dev ? "development" : "production") },
    conditions: [dev ? "development" : "production"],
    plugins: [sveltePlugin(dev)],
    throw: false,
  });
  if (!result.success) throw new Error(result.logs.map(log => `${log}`).join("\n") || "The bundle failed.");
  const scripts = result.outputs.filter(output => output.path.endsWith(".js"));
  const styles = result.outputs.filter(output => output.path.endsWith(".css"));
  if (scripts.length !== 1 || styles.length !== 1 || result.outputs.length !== 2) {
    throw new Error(`Expected one script and one stylesheet, got: ${result.outputs.map(output => output.path).join(", ")}. Haribol!.ahk lists each output file.`);
  }
  return { js: await scripts[0]!.text(), css: await styles[0]!.text() };
}
