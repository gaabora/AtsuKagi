// Local preview: builds in memory, rebuilds after a file change and reloads open pages. It waits for file events and does not poll.
import { existsSync, watch } from "node:fs";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { bundle, root } from "./bundle.ts";
import { MAX_ROWS, METRICS_SQL, requestError, type MetricsRequest } from "../src/metrics/history.ts";

const port = Number(process.env.HARIBOL_UI_DEV_PORT || 3220);
const RELOAD = '<script>new EventSource("/reload").onmessage = () => location.reload();</script>';
const encoder = new TextEncoder();
const clients = new Set<ReadableStreamDefaultController<Uint8Array>>();
let assets = { js: "", css: "" };
let failure = "";
let building = false;
let queued = false;

async function rebuild(): Promise<void> {
  if (building) { queued = true; return; }
  building = true;
  do {
    queued = false;
    const started = performance.now();
    try {
      assets = await bundle(true);
      failure = "";
      console.log(`Built in ${Math.round(performance.now() - started)} ms.`);
    } catch (error) {
      failure = error instanceof Error ? error.message : `${error}`;
      console.error(failure);
    }
  } while (queued);
  building = false;
  for (const client of clients) {
    try { client.enqueue(encoder.encode("data: reload\n\n")); } catch { clients.delete(client); }
  }
}

function reply(text: string, type: string): Response {
  return new Response(text, { headers: { "Content-Type": `${type}; charset=utf-8`, "Cache-Control": "no-store" } });
}

/**
 * The settings the running app last sent to its page, for ?source=debug. AKGui writes them to _debug.js at the repository root (debug builds).
 * The file is read as text and only the JSON after "const state =" is parsed; it is never run. The page shows it read only.
 */
async function readSnapshot(): Promise<Response> {
  const path = join(root, "..", "_debug.js");
  try {
    const file = Bun.file(path);
    const match = /const state = ([\s\S]*?);\s*\r?\n/.exec(await file.text());
    if (!match) throw new Error("No settings snapshot was found in _debug.js.");
    return Response.json({ ok: true, state: JSON.parse(match[1]!), snapshotModifiedAt: new Date(file.lastModified).toISOString() }, { headers: { "Cache-Control": "no-store" } });
  } catch (error) {
    return Response.json({ ok: false, error: error instanceof Error ? error.message : "Could not read _debug.js." }, { status: 400, headers: { "Cache-Control": "no-store" } });
  }
}

/**
 * Metrics history for ?source=debug: the same read-only queries as the Metrics Logger plugin (src/metrics/history.ts), on metrics-history.sqlite3
 * at the repository root. The database is opened read only, values are bound, and the server listens on 127.0.0.1 only.
 */
function readMetrics(text: string): Response {
  const headers = { "Cache-Control": "no-store" };
  try {
    const request = JSON.parse(text) as MetricsRequest;
    const error = requestError(request);
    if (error) return Response.json({ ok: false, error }, { status: 400, headers });
    const path = join(root, "..", "metrics-history.sqlite3");
    if (!existsSync(path)) return Response.json({ ok: true, rows: [] }, { headers });
    const database = new Database(path, { readonly: true });
    try {
      const values = request.kind === "app" ? [request.startHour, request.endHour, `${request.name}`] : [request.startHour, request.endHour];
      const rows = database.query(METRICS_SQL[request.kind]).values(...values).slice(0, MAX_ROWS);
      return Response.json({ ok: true, rows }, { headers });
    } finally {
      database.close();
    }
  } catch (error) {
    return Response.json({ ok: false, error: error instanceof Error ? error.message : "Could not read the metrics history." }, { status: 400, headers });
  }
}

await rebuild();
const server = Bun.serve({
  hostname: "127.0.0.1",
  port,
  async fetch(request, current) {
    const url = new URL(request.url);
    const { pathname } = url;
    if (pathname === "/reload") {
      current.timeout(request, 0);
      let client: ReadableStreamDefaultController<Uint8Array>;
      const events = new ReadableStream<Uint8Array>({
        start(controller) { client = controller; clients.add(client); client.enqueue(encoder.encode(": open\n\n")); },
        cancel() { clients.delete(client); },
      });
      return new Response(events, { headers: { "Content-Type": "text/event-stream", "Cache-Control": "no-store" } });
    }
    if (pathname === "/" || pathname === "/index.html") {
      if (failure) return reply(`<!doctype html><title>Build failed</title><pre>${Bun.escapeHTML(failure)}</pre>${RELOAD}`, "text/html");
      return reply((await Bun.file(join(root, "index.html")).text()).replace("</head>", `${RELOAD}</head>`), "text/html");
    }
    if (pathname === "/__dev/state") return readSnapshot();
    if (pathname === "/__dev/metrics") return readMetrics(url.searchParams.get("request") ?? "");
    if (pathname === "/assets/settings.js") return reply(assets.js, "text/javascript");
    if (pathname === "/assets/settings.css") return reply(assets.css, "text/css");
    return new Response("Not found", { status: 404 });
  },
});

let timer: ReturnType<typeof setTimeout> | undefined;
function changed(): void {
  clearTimeout(timer);
  timer = setTimeout(rebuild, 150);
}
watch(join(root, "src"), { recursive: true }, changed);
watch(root, (_event, name) => { if (name === "index.html") changed(); });
console.log(`Settings preview: ${server.url.href}`);
console.log(`Real settings, read only (from _debug.js): ${server.url.href}?source=debug`);
