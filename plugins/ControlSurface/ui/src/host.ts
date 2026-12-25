// Messages between the page and ControlSurfaceView.ahk.
export type ZoneFile = { name: string; text: string };
export type FromHost = { type: "files"; surface: string; zones: ZoneFile[]; errors: string[] } | { type: "actionError"; text: string; error: string };
export type ToHost = { type: "ready" } | { type: "action"; text: string };
type WebView = { postMessage(message: unknown): void; addEventListener(name: "message", listener: (event: { data: FromHost }) => void): void };

// In a browser without Haribol! the page works with its built-in files and writes the actions to the console.
const webview = (window as unknown as { chrome?: { webview?: WebView } }).chrome?.webview;
export const hasHost = webview !== undefined;
export const send = (message: ToHost) => { if (webview) webview.postMessage(message); else console.log("to Haribol!", JSON.stringify(message)); };
export const listen = (receive: (message: FromHost) => void) => webview?.addEventListener("message", ({ data }) => receive(data));
