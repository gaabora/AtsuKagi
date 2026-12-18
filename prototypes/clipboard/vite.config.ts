import { defineConfig, type Plugin } from "vite";
import { svelte } from "@sveltejs/vite-plugin-svelte";

// A classic deferred script lets dist/index.html open from disk (file://), where module scripts are refused.
function classicScript(): Plugin {
  return { name: "clipboard-classic-script", apply: "build", enforce: "post", transformIndexHtml: html => html.replace(/<script type="module" crossorigin src="([^"]+)"><\/script>/, '<script defer src="$1"></script>').replace(/ crossorigin(?=[ >])/g, "") };
}

// A browser-only prototype. base "./" lets dist/index.html open from disk or any static server.
export default defineConfig({
  base: "./",
  plugins: [svelte(), classicScript()],
  resolve: { dedupe: ["svelte", "@karatala/ui", "@karatala/karatala-ts"] },
  build: { outDir: "dist", emptyOutDir: true, modulePreload: false, cssCodeSplit: false, assetsInlineLimit: 100_000_000, rollupOptions: { output: { format: "iife", entryFileNames: "assets/clipboard.js", assetFileNames: "assets/clipboard[extname]" } } },
  // The prototype reads theme.ts from ../../ui/src.
  server: { host: "127.0.0.1", port: 3230, strictPort: true, open: false, fs: { allow: ["../.."] } },
});
