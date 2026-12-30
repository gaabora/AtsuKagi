// Messages between the editor page and ClipboardEditor.ahk. The page gets no host function.
// A result picture goes to Haribol! as one text, not as JSON, because a large picture in JSON is slow to read there: "png|<what>|<Base64 of the PNG file>".

import { frameOf, type Frame } from "./model/frame.ts";

/** done: store the result and close. copy: store the result, the window stays. saveAs: ask for a file name and write the file. */
export type ResultUse = "done" | "copy" | "saveAs";
export type ToHost = { type: "ready" } | { type: "close" };
/** With frame, url is the full picture of the screen, and frame says which part of it is the screenshot. */
export type FromHost = { type: "picture"; id: string; url: string; frame?: Frame } | { type: "clear" } | { type: "notice"; text: string };

type WebView = { postMessage(message: unknown): void; addEventListener(name: "message", listener: (event: { data: unknown }) => void): void };

// Without Haribol! the messages go to the console, and a test sends messages to the window.
const webview = (window as unknown as { chrome?: { webview?: WebView } }).chrome?.webview;
export const send = (message: ToHost) => { if (webview) webview.postMessage(message); else console.log("to Haribol!", JSON.stringify(message)); };

const PNG_START = "data:image/png;base64,";

/** The text of a result message, or "" when url is not a PNG data address. */
export function resultText(use: ResultUse, url: string): string {
  return url.startsWith(PNG_START) ? `png|${use}|${url.slice(PNG_START.length)}` : "";
}

export function sendResult(use: ResultUse, url: string): void {
  const text = resultText(use, url);
  if (!text) return;
  if (webview) webview.postMessage(text); else console.log("to Haribol!", `png|${use}|${text.length} characters`);
}

const text = (value: unknown) => value === undefined || value === null ? "" : String(value);

/** Makes a checked message from the data of Haribol!, or undefined for a message that the page does not know. */
export function converted(data: unknown): FromHost | undefined {
  const raw = data && typeof data === "object" ? data as Record<string, unknown> : {};
  switch (raw.type) {
    case "picture": return text(raw.url).startsWith(PNG_START) ? { type: "picture", id: text(raw.id), url: text(raw.url), frame: frameOf(raw.frame) } : undefined;
    case "clear": return { type: "clear" };
    case "notice": return { type: "notice", text: text(raw.text) };
  }
  return undefined;
}

export const listen = (receive: (message: FromHost) => void) => (webview ?? window as unknown as WebView).addEventListener("message", ({ data }) => { const message = converted(data); if (message) receive(message); });
