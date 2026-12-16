import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// The panel uses the tools of the overview (ui-v2/node_modules), so both views use one Svelte version.
const uiDir = fileURLToPath(new URL('.', import.meta.url));
const toolDir = path.resolve(process.env.HARIBOL_OVERVIEW_TOOLCHAIN_DIR || path.join(uiDir, '../ui-v2'));
const useTool = createRequire(path.join(toolDir, 'package.json'));
const readJson = file => JSON.parse(readFileSync(file, 'utf8'));
for (const [name, version] of Object.entries(readJson(path.join(uiDir, 'package.json')).devDependencies)) {
  if (useTool(name + '/package.json').version !== version) throw new Error('Use ' + name + ' ' + version + ' to build the panel');
}
const { build } = useTool('esbuild');
const { compile } = useTool('svelte/compiler');
const componentCss = new Map();
const output = await build({
  absWorkingDir: uiDir, entryPoints: ['entry.ts'], outfile: 'panel.js', bundle: true, format: 'iife', platform: 'browser', target: 'chrome121',
  supported: { 'template-literal': false }, minify: true, write: false, define: { 'process.env.NODE_ENV': '"production"' },
  plugins: [{
    name: 'svelte-panel',
    setup(plugin) {
      plugin.onResolve({ filter: /^svelte(\/|$)/ }, args => {
        if (args.pluginData?.canonicalSvelte) return;
        return plugin.resolve(args.path, { kind: args.kind, resolveDir: toolDir, pluginData: { canonicalSvelte: true } });
      });
      plugin.onLoad({ filter: /\.svelte$/ }, args => {
        const result = compile(readFileSync(args.path, 'utf8'), { filename: args.path, generate: 'client', css: 'external' });
        for (const warning of result.warnings) console.warn(path.basename(args.path) + ': ' + warning.message);
        let contents = result.js.code;
        if (result.css) {
          componentCss.set(args.path, result.css.code);
          contents += '\nimport ' + JSON.stringify('svelte-css:' + args.path) + ';';
        }
        return { contents, loader: 'js', resolveDir: path.dirname(args.path) };
      });
      plugin.onResolve({ filter: /^svelte-css:/ }, args => ({ path: args.path.slice('svelte-css:'.length), namespace: 'svelte-css' }));
      plugin.onLoad({ filter: /.*/, namespace: 'svelte-css' }, args => ({ contents: componentCss.get(args.path), loader: 'css', resolveDir: path.dirname(args.path) }));
    }
  }]
});
if (output.outputFiles.map(file => path.basename(file.path)).sort().join(',') !== 'panel.css,panel.js') throw new Error('Unexpected panel assets');
const licenses = ['svelte/LICENSE.md', 'clsx/license', 'esm-env/LICENSE'].map(file => readFileSync(path.join(toolDir, 'node_modules', file), 'utf8').trim());
for (const file of output.outputFiles) writeFileSync(path.join(uiDir, path.basename(file.path)), file.path.endsWith('.js') ? '/*!\n' + licenses.join('\n\n') + '\n*/\n' + file.text : file.text);