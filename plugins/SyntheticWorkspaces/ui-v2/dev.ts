import { fileURLToPath } from 'node:url';

const routes = new Map([
  ['/overview.js', ['overview.js', 'text/javascript']],
  ['/overview.css', ['overview.css', 'text/css']]
]);
const policy = "default-src 'none'; script-src 'self'; style-src 'self'; img-src data:; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

export function makeFixturePage(html: string, fixtureScript: string, asset: (filename: string) => BodyInit) {
  const nativeScript = '<script defer src="overview.js"></script>';
  if (!html.includes(nativeScript)) throw new Error('Production overview entry script is missing');
  const browserHtml = html.replace(nativeScript, '<script defer src="fixture.js"></script>\n  ' + nativeScript);
  return (request: Request) => {
    const url = new URL(request.url);
    if (url.hostname !== '127.0.0.1') return new Response('Local preview only', { status: 403 });
    if (request.method !== 'GET' && request.method !== 'HEAD') return new Response('Method not allowed', { status: 405 });
    let response: [BodyInit, string];
    if (url.pathname === '/' || url.pathname === '/overview.html') response = [browserHtml, 'text/html'];
    else if (url.pathname === '/fixture.js') response = [fixtureScript, 'text/javascript'];
    else {
      const route = routes.get(url.pathname);
      if (!route) return new Response('Not found', { status: 404 });
      response = [asset(route[0]), route[1]];
    }
    return new Response(request.method === 'HEAD' ? null : response[0], { headers: {
      'Content-Type': response[1] + '; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Security-Policy': policy, 'X-Content-Type-Options': 'nosniff'
    } });
  };
}

if (import.meta.main) {
  const source = (filename: string) => Bun.file(new URL(filename, import.meta.url));
  const buildModule = './build.mjs';
  const fromSource = process.argv.includes('--source');
  const assets: Map<string, string> | undefined = fromSource ? (await import(buildModule)).overviewAssets : undefined;
  const build = await Bun.build({ entrypoints: [fileURLToPath(new URL('dev-fixture.ts', import.meta.url))], target: 'browser', format: 'iife' });
  if (!build.success || !build.outputs[0]) throw new Error('Could not build the browser fixture');
  if (!assets && (!await source('overview.js').exists() || !await source('overview.css').exists())) throw new Error('Run bun run build or use --source');
  const handler = makeFixturePage(await source('overview.html').text(), await build.outputs[0].text(), filename => assets?.get(filename) ?? source(filename));
  const port = Number(process.env.HARIBOL_OVERVIEW_DEV_PORT || 3002);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid preview port');
  const server = Bun.serve({ hostname: '127.0.0.1', port, fetch: handler });
  console.log('Overview v2 fixture: ' + server.url.href);
  console.log('Two monitor examples: ?screen=right or ?focus=shell');
  if (fromSource) console.log('Tile preview: ?tiles=on');
  console.log('Stage and apply: ?snap=on&delay=800 or ?delay=800&result=reject. Busy: ?busy=1200');
  console.log('Only test windows in browser memory. No connection to Haribol.');
}
