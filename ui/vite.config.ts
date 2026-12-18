import { defineConfig, type Plugin } from "vite";
import { svelte } from "@sveltejs/vite-plugin-svelte";

/**
 * The built page loads one classic deferred script, as the overview pages do.
 * A compiled Haribol! serves files from its exe resources without a Content-Type,
 * and WebView2 refuses module scripts without a JavaScript type.
 */
function classicScript(): Plugin {
  return {
    name: "haribol-classic-script",
    apply: "build",
    enforce: "post",
    transformIndexHtml(html) {
      return html.replace(/<script type="module" crossorigin src="([^"]+)"><\/script>/, '<script defer src="$1"></script>').replace(/ crossorigin(?=[ >])/g, "");
    },
  };
}

// base "./" keeps asset paths relative, so the page works from https://ahk.localhost/ui/dist/ and from disk.
// File names have no hash: Haribol!.ahk lists them as compiled resources.
export default defineConfig({
  base: "./",
  plugins: [svelte(), classicScript()],
  resolve: { dedupe: ["svelte", "@karatala/ui", "@karatala/karatala-ts"] },
  build: {
    outDir: "dist",
    emptyOutDir: true,
    modulePreload: false,
    cssCodeSplit: false,
    assetsInlineLimit: 100_000_000,
    rollupOptions: {
      output: {
        format: "iife",
        entryFileNames: "assets/settings.js",
        assetFileNames: "assets/settings[extname]",
      },
    },
  },
  server: { host: "127.0.0.1", port: 3220, strictPort: true, open: false },
});
