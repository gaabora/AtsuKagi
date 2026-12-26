// For the example page only. It must load before host.ts: host.ts reads chrome.webview once, when it loads. The messages of the page wait here until example.ts gives the handler.
import type { ToHost } from "./host.ts";

let handler: ((message: ToHost) => void) | undefined;
const waiting: ToHost[] = [];
const browser = window as unknown as { chrome?: Record<string, unknown> };
browser.chrome ??= {};
browser.chrome.webview = {
  postMessage: (message: ToHost) => { console.log("to Haribol!", JSON.stringify(message)); if (handler) handler(message); else waiting.push(message); },
  addEventListener: (name: string, listener: EventListener) => window.addEventListener(name, listener),
};

export function handleMessages(receive: (message: ToHost) => void) {
  handler = receive;
  for (const message of waiting.splice(0)) receive(message);
}
