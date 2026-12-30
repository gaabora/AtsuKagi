// Messages between the page and WorkspaceView.ahk. Haribol! counts in screen pixels, the page in its own pixels.
import type { Drag, MapState, Rect } from "./model.ts";
import type { Found } from "./search.ts";

export type Menu = { left: number; top: number; id: number; workspace: number };
export type FromHost = { type: "state"; state: MapState } | { type: "show" } | { type: "hide" } | { type: "icon"; id: number; url: string } | { type: "drag"; drag: Drag | 0 } | ({ type: "found" } & Found) | { type: "foundIcon"; id: number; url: string } | ({ type: "menu" } & Menu);
export type ToHost = { type: "ready" } | { type: "close" } | { type: "direction"; bit: number } | { type: "sprites"; id: number; frame: Rect; label: Rect; offsetX: number; offsetY: number } | { type: "settled" } | { type: "press"; button: number; id: number; workspace: number; row?: boolean } | { type: "command"; name: string; id?: number; workspace?: number; value?: string | number | number[]; color?: string } | { type: "setting"; plugin: string; key: string; value: string | number } | { type: "settings" } | { type: "find"; number: number; query: string } | { type: "choose"; id: number; isNew: boolean };
type WebView = { postMessage(message: unknown): void; addEventListener(name: "message", listener: (event: { data: FromHost }) => void): void };

// Without Haribol! the messages come from example.ts.
const webview = (window as unknown as { chrome?: { webview?: WebView } }).chrome?.webview;
export const send = (message: ToHost) => { if (webview) webview.postMessage(message); else console.log("to Haribol!", JSON.stringify(message)); };

/** From the page to screen pixels. */
export const toScreen = (value: number) => Math.round(value * (window.devicePixelRatio || 1));
export const rectToScreen = (rect: Rect): Rect => ({ left: toScreen(rect.left), top: toScreen(rect.top), width: toScreen(rect.width), height: toScreen(rect.height) });
const scaled = (value: number) => value / (window.devicePixelRatio || 1);
const toPage = (rect: Rect): Rect => ({ left: scaled(rect.left), top: scaled(rect.top), width: scaled(rect.width), height: scaled(rect.height) });

function converted(message: FromHost): FromHost {
  if (message.type === "state") {
    const { height, cells, center, items, settings, quick, rule } = message.state;
    return { type: "state", state: { settings, height: scaled(height), center: toPage(center), cells: cells.map(cell => ({ ...cell, rect: toPage(cell.rect) })), items: items.map(item => ({ ...item, rect: toPage(item.rect) })), quick: quick && { ...quick, rect: toPage(quick.rect) }, rule } };
  }
  if (message.type === "drag" && message.drag) return { type: "drag", drag: { ...message.drag, left: scaled(message.drag.left), top: scaled(message.drag.top), guides: message.drag.guides.map(toPage), rects: Object.fromEntries(Object.entries(message.drag.rects).map(([id, rect]) => [id, toPage(rect)])) } };
  if (message.type === "menu") return { ...message, left: scaled(message.left), top: scaled(message.top) };
  return message;
}

export const listen = (receive: (message: FromHost) => void) => (webview ?? window as unknown as WebView).addEventListener("message", ({ data }) => receive(converted(data)));
