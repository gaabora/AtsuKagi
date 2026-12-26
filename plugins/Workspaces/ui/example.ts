// bun example.ts: builds the example page (src/example.ts) into node_modules/.example and serves it at http://127.0.0.1:8765. Ctrl+C stops it. The Haribol! build (dist) does not get the example.
import { join } from "node:path";

const root = import.meta.dir, folder = join(root, "node_modules", ".example");
const build = Bun.spawnSync(["bun", join(root, "build.ts"), "--example", folder], { stdout: "inherit", stderr: "inherit" });
if (!build.success) process.exit(1);
const server = Bun.serve({ hostname: "127.0.0.1", port: 8765, fetch: request => { const path = new URL(request.url).pathname; const name = join(folder, path === "/" ? "index.html" : path.slice(1)), file = Bun.file(name); return name.startsWith(folder) && file.size ? new Response(file) : new Response("Not found", { status: 404 }); } });
console.log(`Example overview: ${server.url}`);
