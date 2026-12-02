import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const uiDir = fileURLToPath(new URL('.', import.meta.url));
const toolchainDir = path.resolve(process.env.HARIBOL_OVERVIEW_TOOLCHAIN_DIR || uiDir);
const sharedDir = path.resolve(process.env.HARIBOL_KARATALA_DIR || path.join(uiDir, '../../../vendor/shared'));
const sharedRevision = 'da0fd4b9f8882d29e1feb078665dfaaf910d7407';
const useTool = createRequire(path.join(toolchainDir, 'package.json'));
const { devDependencies } = readJson(path.join(uiDir, 'package.json'));

for (const [name, version] of Object.entries(devDependencies)) {
  if (useTool(`${name}/package.json`).version !== version) throw new Error(`Use ${name} ${version} to build the overview`);
}
const esbuild = useTool('esbuild');
const { compile } = useTool('svelte/compiler');

function readJson(filename) {
  return JSON.parse(readFileSync(filename, 'utf8'));
}

function sharedGit(...args) {
  return execFileSync('git', ['-c', `safe.directory=${sharedDir.replaceAll('\\', '/')}`, '-C', sharedDir, ...args], {
    encoding: 'utf8', env: { ...process.env, GIT_OPTIONAL_LOCKS: '0' }
  }).trim();
}

if (sharedGit('rev-parse', 'HEAD') !== sharedRevision || sharedGit('status', '--porcelain')) {
  throw new Error(`Use a clean karatala-ts checkout at ${sharedRevision}`);
}

const componentCss = new Map();
const result = await esbuild.build({
  absWorkingDir: uiDir,
  entryPoints: ['overview-entry.js'],
  outfile: 'overview.js',
  bundle: true,
  format: 'iife',
  platform: 'browser',
  target: 'chrome121',
  supported: { 'template-literal': false },
  minify: true,
  write: false,
  define: { 'process.env.NODE_ENV': '"production"' },
  banner: { js: `/* Shared controls and theme: karatala-ts ${sharedRevision}, GPL-3.0-only. See OVERVIEW_BUILD.md. */` },
  plugins: [{
    name: 'svelte-overview',
    setup(build) {
      build.onResolve({ filter: /^@karatala\/(ui-komandir|ui-theme)\// }, args => {
        const [, name, ...subpath] = args.path.split('/');
        const packageDir = path.join(sharedDir, 'packages', name);
        const filename = readJson(path.join(packageDir, 'package.json')).exports[`./${subpath.join('/')}`];
        if (typeof filename !== 'string') throw new Error(`No shared export for ${args.path}`);
        return { path: path.resolve(packageDir, filename) };
      });
      build.onResolve({ filter: /^svelte(\/|$)/ }, args => {
        if (args.pluginData?.canonicalSvelte) return;
        return build.resolve(args.path, { kind: args.kind, resolveDir: toolchainDir, pluginData: { canonicalSvelte: true } });
      });
      build.onLoad({ filter: /\.svelte$/ }, args => {
        const output = compile(readFileSync(args.path, 'utf8'), { filename: args.path, generate: 'client', css: 'external' });
        for (const warning of output.warnings) console.warn(`${path.basename(args.path)}: ${warning.message}`);
        let contents = output.js.code;
        if (output.css) {
          componentCss.set(args.path, output.css.code);
          contents += `\nimport ${JSON.stringify(`svelte-css:${args.path}`)};`;
        }
        return { contents, loader: 'js', resolveDir: path.dirname(args.path) };
      });
      build.onResolve({ filter: /^svelte-css:/ }, args => ({ path: args.path.slice('svelte-css:'.length), namespace: 'svelte-css' }));
      build.onLoad({ filter: /.*/, namespace: 'svelte-css' }, args => ({ contents: componentCss.get(args.path), loader: 'css', resolveDir: path.dirname(args.path) }));
    }
  }]
});

const names = result.outputFiles.map(file => path.basename(file.path)).sort().join(',');
if (names !== 'overview.css,overview.js') throw new Error(`Unexpected overview assets: ${names}`);
const notices = ['svelte/LICENSE.md', 'clsx/license', 'esm-env/LICENSE'].map(filename => readFileSync(path.join(toolchainDir, 'node_modules', filename), 'utf8').trim());
for (const file of result.outputFiles) {
  const contents = file.path.endsWith('.js') ? `/*!\n${notices.join('\n\n')}\n*/\n${file.text}` : file.text;
  writeFileSync(file.path, contents);
}
