// Messages between the page and Haribol!: native/windows/src/surface_page.rs, or ControlSurfaceView.ahk of the AutoHotkey version, which has no sound and no state.
export type ZoneFile = { name: string; text: string };
/** The volume of Windows. level is from 0 to 1. */
export type Sound = { level: number; isMuted: boolean };
/** soundId is the last "sound" message that Haribol! did. active has the actions whose thing is on now. */
export type HostState = { type: "state"; soundId: number; sound: Sound | null; active: string[] };
export type FromHost = { type: "files"; hasSound?: boolean; surface: string; zones: ZoneFile[]; errors: string[] } | { type: "actionError"; text: string; error: string } | HostState;
export type ToHost = { type: "ready" } | { type: "action"; text: string } | { type: "watch"; actions: string[] } | { type: "sound"; id: number } & Partial<Sound>;
type WebView = { postMessage(message: unknown): void; addEventListener(name: "message", listener: (event: { data: FromHost }) => void): void };

// In a browser without Haribol! the page works with its built-in files and writes the actions to the console.
const webview = (window as unknown as { chrome?: { webview?: WebView } }).chrome?.webview;
export const hasHost = webview !== undefined;
export const send = (message: ToHost) => { if (webview) webview.postMessage(message); else console.log("to Haribol!", JSON.stringify(message)); };
export const listen = (receive: (message: FromHost) => void) => webview?.addEventListener("message", ({ data }) => receive(data));
