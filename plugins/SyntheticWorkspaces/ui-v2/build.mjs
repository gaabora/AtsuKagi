import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const uiDir = fileURLToPath(new URL('.', import.meta.url));
const sharedDir = path.resolve(process.env.HARIBOL_KARATALA_DIR || path.join(uiDir, '../../../vendor/shared'));
const toolDir = path.resolve(process.env.HARIBOL_OVERVIEW_TOOLCHAIN_DIR || uiDir);
const sharedRevision = 'da0fd4b9f8882d29e1feb078665dfaaf910d7407';
const useTool = createRequire(path.join(toolDir, 'package.json'));
const readJson = file => JSON.parse(readFileSync(file, 'utf8'));
for (const [name, version] of Object.entries(readJson(path.join(uiDir, 'package.json')).devDependencies)) {
  if (useTool(name + '/package.json').version !== version) throw new Error('Use ' + name + ' ' + version + ' to build the overview');
}
const sharedGit = (...args) => execFileSync('git', ['-c', 'safe.directory=' + sharedDir.replaceAll('\\', '/'), '-C', sharedDir, ...args], { encoding: 'utf8', env: { ...process.env, GIT_OPTIONAL_LOCKS: '0' } }).trim();
if (sharedGit('rev-parse', 'HEAD') !== sharedRevision || sharedGit('status', '--porcelain')) throw new Error('Use a clean karatala-ts checkout at ' + sharedRevision);
const { build } = useTool('esbuild');
const { compile } = useTool('svelte/compiler');
const componentCss = new Map();
const output = await build({
  absWorkingDir: uiDir, entryPoints: ['entry.ts'], outfile: 'overview.js', bundle: true, format: 'iife', platform: 'browser', target: 'chrome121',
  supported: { 'template-literal': false }, minify: true, write: false, define: { 'process.env.NODE_ENV': '"production"' },
  banner: { js: '/* karatala-ts ' + sharedRevision + ', GPL-3.0-only. See AGENTS.md. */' },
  plugins: [{
    name: 'svelte-overview-v2',
    setup(plugin) {
      plugin.onResolve({ filter: /^@karatala\/(ui-komandir|ui-theme)\// }, args => {
        const [, name, ...subpath] = args.path.split('/');
        const packageDir = path.join(sharedDir, 'packages', name);
        const target = readJson(path.join(packageDir, 'package.json')).exports['./' + subpath.join('/')];
        if (typeof target !== 'string') throw new Error('No shared export for ' + args.path);
        return { path: path.resolve(packageDir, target) };
      });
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
if (output.outputFiles.map(file => path.basename(file.path)).sort().join(',') !== 'overview.css,overview.js') throw new Error('Unexpected overview assets');
const licenses = ['svelte/LICENSE.md', 'clsx/license', 'esm-env/LICENSE'].map(file => readFileSync(path.join(toolDir, 'node_modules', file), 'utf8').trim());
export const overviewAssets = new Map(output.outputFiles.map(file => [path.basename(file.path), file.path.endsWith('.js') ? '/*!\n' + licenses.join('\n\n') + '\n*/\n' + file.text : file.text]));
if (import.meta.main) {
  for (const [filename, contents] of overviewAssets) writeFileSync(path.join(uiDir, filename), contents);
}
