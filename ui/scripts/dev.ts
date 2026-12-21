// Local preview: builds in memory, rebuilds after a file change and reloads open pages. It waits for file events and does not poll.
import { watch } from "node:fs";
import { join } from "node:path";
import { bundle, root } from "./bundle.ts";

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

await rebuild();
const server = Bun.serve({
  hostname: "127.0.0.1",
  port,
  async fetch(request, current) {
    const { pathname } = new URL(request.url);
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
