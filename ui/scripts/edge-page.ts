// Microsoft Edge, the engine of WebView2, for the end-to-end checks: the preview server, a headless Edge with an empty temporary profile, and real mouse and key events through the DevTools protocol.
import { spawn, type Subprocess } from "bun";
import { mkdtempSync, rmSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { root } from "./bundle.ts";

const EDGE = [process.env.HARIBOL_UI_E2E_EDGE, "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe", "C:/Program Files/Microsoft/Edge/Application/msedge.exe"].find(path => path && existsSync(path));

export const failures: string[] = [];
export const consoleErrors: string[] = [];
export let passed = 0;

export function check(ok: unknown, what: string): void {
  if (ok) { passed += 1; return; }
  failures.push(what);
  console.log(`FAIL: ${what}`);
}

export const sleep = (ms: number) => new Promise(resolve => setTimeout(resolve, ms));

export async function waitFor<T>(read: () => Promise<T>, what: string, timeoutMs = 5000): Promise<T> {
  const until = Date.now() + timeoutMs;
  let last: T;
  do {
    last = await read();
    if (last) return last;
    await sleep(50);
  } while (Date.now() < until);
  throw new Error(`Timed out: ${what}`);
}

export class Page {
  private socket!: WebSocket;
  private nextId = 1;
  private pending = new Map<number, { resolve(value: any): void; reject(error: Error): void }>();

  async connect(url: string): Promise<void> {
    this.socket = new WebSocket(url);
    await new Promise((resolve, reject) => { this.socket.onopen = resolve; this.socket.onerror = reject; });
    this.socket.onmessage = event => {
      const message = JSON.parse(`${event.data}`);
      if (message.id && this.pending.has(message.id)) {
        const waiter = this.pending.get(message.id)!;
        this.pending.delete(message.id);
        if (message.error) waiter.reject(new Error(message.error.message));
        else waiter.resolve(message.result);
      } else if (message.method === "Runtime.consoleAPICalled" && (message.params.type === "error" || message.params.type === "assert")) {
        consoleErrors.push(message.params.args.map((arg: any) => arg.value ?? arg.description ?? "").join(" "));
      } else if (message.method === "Runtime.exceptionThrown") {
        consoleErrors.push(message.params.exceptionDetails.exception?.description ?? message.params.exceptionDetails.text);
      } else if (message.method === "Log.entryAdded" && message.params.entry.level === "error" && !/\/favicon\.ico$/.test(message.params.entry.url ?? "")) {
        // The browser asks for /favicon.ico by itself; WebView2 in Haribol does not, so that 404 does not count.
        consoleErrors.push(`${message.params.entry.text} ${message.params.entry.url ?? ""}`);
      }
    };
  }

  send(method: string, params: Record<string, unknown> = {}): Promise<any> {
    const id = this.nextId++;
    this.socket.send(JSON.stringify({ id, method, params }));
    return new Promise((resolve, reject) => this.pending.set(id, { resolve, reject }));
  }

  async eval<T = any>(expression: string): Promise<T> {
    const result = await this.send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
    if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description ?? result.exceptionDetails.text);
    return result.result.value as T;
  }

  /** The center of an element in viewport pixels, after it is scrolled into view. Edge returns boxes with the CSS zoom of the root already applied. */
  async center(selector: string): Promise<{ x: number; y: number } | null> {
    return this.eval(`(() => { const node = ${selector}; if (!node) return null; node.scrollIntoView({ block: "center", inline: "nearest" }); const box = node.getBoundingClientRect(); return box.width && box.height ? { x: box.left + box.width / 2, y: box.top + box.height / 2 } : null; })()`);
  }

  async click(selector: string, what: string): Promise<boolean> {
    const point = await this.center(selector);
    if (!point) { check(false, `${what}: not found or not visible`); return false; }
    await this.send("Input.dispatchMouseEvent", { type: "mouseMoved", x: point.x, y: point.y });
    await this.send("Input.dispatchMouseEvent", { type: "mousePressed", x: point.x, y: point.y, button: "left", clickCount: 1 });
    await this.send("Input.dispatchMouseEvent", { type: "mouseReleased", x: point.x, y: point.y, button: "left", clickCount: 1 });
    await sleep(120);
    return true;
  }

  async key(key: string, code = key, keyCode = 0): Promise<void> {
    await this.send("Input.dispatchKeyEvent", { type: "rawKeyDown", key, code, windowsVirtualKeyCode: keyCode });
    await this.send("Input.dispatchKeyEvent", { type: "keyUp", key, code, windowsVirtualKeyCode: keyCode });
    await sleep(60);
  }
}

export const KEYS = { ArrowUp: ["ArrowUp", 38], ArrowDown: ["ArrowDown", 40], Tab: ["Tab", 9], Escape: ["Escape", 27], Enter: ["Enter", 13] } as const;
export const press = (page: Page, name: keyof typeof KEYS) => page.key(name, name, KEYS[name][1]);

/** Starts the preview server and Edge, runs the checks on an empty page, and ends the process with 1 when a check failed. */
export async function inEdge(port: number, debugPort: number, run: (page: Page) => Promise<void>): Promise<void> {
  if (!EDGE) throw new Error("Microsoft Edge was not found. Set HARIBOL_UI_E2E_EDGE to msedge.exe.");
  const processes: Subprocess[] = [];
  const profile = mkdtempSync(join(tmpdir(), "haribol-ui-e2e-"));
  try {
    processes.push(spawn(["bun", "scripts/dev.ts"], { cwd: root, env: { ...process.env, HARIBOL_UI_DEV_PORT: `${port}` }, stdout: "ignore", stderr: "inherit" }));
    await waitFor(async () => (await fetch(`http://127.0.0.1:${port}/`).catch(() => null))?.ok, "preview server", 20000);
    processes.push(spawn([EDGE, "--headless=new", `--remote-debugging-port=${debugPort}`, `--user-data-dir=${profile}`, "--no-first-run", "--no-default-browser-check", "--disable-extensions", "--window-size=1100,800", "about:blank"], { stdout: "ignore", stderr: "ignore" }));
    const targets = await waitFor(async () => (await fetch(`http://127.0.0.1:${debugPort}/json/list`).catch(() => null))?.json(), "Edge DevTools", 20000) as { type: string; webSocketDebuggerUrl: string }[];
    const pageTarget = targets.find(target => target.type === "page")!;
    const page = new Page();
    await page.connect(pageTarget.webSocketDebuggerUrl);
    await page.send("Runtime.enable");
    await page.send("Log.enable");
    await page.send("Emulation.setDeviceMetricsOverride", { width: 1100, height: 800, deviceScaleFactor: 1, mobile: false });
    await page.send("Page.enable");
    await run(page).catch(error => { console.log(`Console errors: ${consoleErrors.join(" | ") || "none"}`); throw error; });
  } finally {
    for (const child of processes.reverse()) child.kill();
    await sleep(300);
    try { rmSync(profile, { recursive: true, force: true }); } catch { /* Edge may still hold a file for a moment. */ }
  }
  console.log(`${passed} passed, ${failures.length} failed`);
  if (failures.length) process.exit(1);
}
