# Build the workspace overview

AutoHotkey serves the checked-in `overview.html`, `overview.js`, and `overview.css`. It does not need Node, Bun, a web server, or a network connection at runtime.

To rebuild the JS and CSS in this folder:

1. Use Node.js and Bun. Run `bun install --frozen-lockfile --ignore-scripts` to install the pinned build tools. Use `--offline` when Bun already has the packages in its cache.
2. Use a clean checkout of [karatala-ts](https://github.com/karatala/karatala-ts) at `da0fd4b9f8882d29e1feb078665dfaaf910d7407`. Set `HARIBOL_KARATALA_DIR` to the checkout path, or place the checkout in `vendor/shared` at the Haribol root.
3. Run `bun run build`. The script reads shared controls and styles from that checkout and builds the two local assets. It does not fetch files, change the checkout, or start Haribol.

For an offline build with tools already installed elsewhere, set `HARIBOL_OVERVIEW_TOOLCHAIN_DIR` to a folder with the same pinned `svelte` and `esbuild` versions in `node_modules`.

Keep the generated files in sync with the sources. The bundle contains Svelte (MIT) and the shared KoMandir controls and theme (GPL-3.0-only). The fixed WebView asset list and content security policy do not change.
