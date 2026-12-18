// bun test preload: compiles *.svelte.ts modules with the Svelte compiler, so tests can use the stores with runes.
import { plugin } from "bun";
import { compileModule } from "svelte/compiler";

plugin({
  name: "svelte-runes-modules",
  setup(build) {
    const transpiler = new Bun.Transpiler({ loader: "ts", target: "browser" });
    build.onLoad({ filter: /\.svelte\.(ts|js)$/ }, async ({ path }) => {
      const source = await Bun.file(path).text();
      const javascript = path.endsWith(".ts") ? transpiler.transformSync(source) : source;
      const compiled = compileModule(javascript, { filename: path, generate: "client", dev: false });
      return { contents: compiled.js.code, loader: "js" };
    });
  },
});
