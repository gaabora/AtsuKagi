// Messages between the preview page and ScreenshotThumb.ahk. The page gets no host function.

/** id is a name of the setting ThumbnailCommands: edit, copy, saveAs, panel, delete, close, or editor1, editor2 for a program of the setting ImageEditors. */
export interface ThumbCommand { id: string; label: string }
export type ToHost = { type: "ready" } | { type: "command"; id: string };
export type FromHost = { type: "show"; url: string; commands: ThumbCommand[] } | { type: "hide" };

type WebView = { postMessage(message: unknown): void; addEventListener(name: "message", listener: (event: { data: unknown }) => void): void };

// Without Haribol! the messages go to the console, and a test sends messages to the window.
const webview = (window as unknown as { chrome?: { webview?: WebView } }).chrome?.webview;
export const send = (message: ToHost) => { if (webview) webview.postMessage(message); else console.log("to Haribol!", JSON.stringify(message)); };

const text = (value: unknown) => value === undefined || value === null ? "" : String(value);

/** Makes a checked message from the data of Haribol!, or undefined for a message that the page does not know. */
export function converted(data: unknown): FromHost | undefined {
  const raw = data && typeof data === "object" ? data as Record<string, unknown> : {};
  if (raw.type === "hide") return { type: "hide" };
  if (raw.type !== "show") return undefined;
  const commands = (Array.isArray(raw.commands) ? raw.commands : []).map(entry => ({ id: text((entry as Record<string, unknown> | null)?.id), label: text((entry as Record<string, unknown> | null)?.label) })).filter(command => command.id);
  return { type: "show", url: text(raw.url), commands };
}

export const listen = (receive: (message: FromHost) => void) => (webview ?? window as unknown as WebView).addEventListener("message", ({ data }) => { const message = converted(data); if (message) receive(message); });
