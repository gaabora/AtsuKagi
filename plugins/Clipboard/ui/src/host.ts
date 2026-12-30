// Messages between the page and ClipboardPanel.ahk. Haribol! sends numbers for true and false, and seconds for times.
import type { Clip, ClipGroup, ClipKind, PanelSettings } from "./model/types.ts";

/** A message that needs the password first. Haribol! sends it back in "locked", and the page repeats it inside "unlock". */
export type SecretRequest = { type: "paste"; id: string; text?: string } | { type: "copy"; id: string } | { type: "reveal"; id: string } | { type: "image"; id: string } | { type: "open"; id: string; /** Number of the editor from 1, or 0 for the default program. */ editor: number } | { type: "saveAs"; id: string } | { type: "edit"; id: string } | { type: "update"; id: string; fields: ClipFields };
export type ClipFields = { favorite?: boolean; pinned?: boolean; note?: string; text?: string; groups?: string[]; secret?: boolean };
export type ToHost = { type: "ready" } | { type: "close" } | SecretRequest | { type: "remove"; ids: string[] } | { type: "clear" } | { type: "undo" } | { type: "groups"; groups: ClipGroup[] } | { type: "setting"; key: "OpenAt" | "TwoPanes" | "Paused"; value: string | boolean } | { type: "settings" } | { type: "keepOpen"; value: boolean } | { type: "unlock"; password: string; then?: SecretRequest } | { type: "lock" } | { type: "password"; current: string; next: string };
/** The last delete that the user can take back: its number in this run of Haribol! and how many entries. The number 0: there is none. */
export type LastDelete = { number: number; count: number };
export type FromHost = { type: "state"; clips: Clip[]; groups: ClipGroup[]; settings: PanelSettings; undo: LastDelete } | { type: "show"; id: string } | { type: "image"; id: string; url: string } | { type: "hide" } | { type: "secret"; id: string; text: string } | { type: "locked"; then?: SecretRequest; wrong: boolean; waitMs: number } | { type: "passwordResult"; ok: boolean } | { type: "icon"; program: string; url: string } | { type: "copied"; id: string } | { type: "copyFailed"; id: string; problem: string };

type Raw = Record<string, unknown>;
type WebView = { postMessage(message: unknown): void; addEventListener(name: "message", listener: (event: { data: unknown }) => void): void };

// Without Haribol! the messages go to the console, and a test sends messages to the window. A unit test has no window.
const webview = typeof window === "undefined" ? undefined : (window as unknown as { chrome?: { webview?: WebView } }).chrome?.webview;
export const send = (message: ToHost) => { if (webview) webview.postMessage(message); else console.log("to Haribol!", JSON.stringify(message)); };

const kinds: ClipKind[] = ["text", "link", "image", "file", "color", "code"];
const text = (value: unknown) => value === undefined || value === null ? "" : String(value);
const list = (value: unknown): unknown[] => Array.isArray(value) ? value : [];
const record = (value: unknown): Raw => value && typeof value === "object" ? value as Raw : {};

function clipOf(raw: Raw): Clip {
  const content = text(raw.text);
  const secret = text(raw.secret);
  return { id: text(raw.id), kind: kinds.includes(raw.kind as ClipKind) ? raw.kind as ClipKind : "text", text: content, width: Number(raw.width) || undefined, height: Number(raw.height) || undefined, length: secret ? Number(raw.length) || 0 : content.length, source: { name: text(raw.source), program: text(raw.program) }, copiedAt: (Number(raw.copiedAt) || 0) * 1000, copyCount: Number(raw.copyCount) || 1, favorite: !!raw.favorite, pinned: !!raw.pinned, groups: list(raw.groups).map(text), note: text(raw.note) || undefined, sensitive: !!secret, secret };
}

/** Makes a checked message from the data of Haribol!, or undefined for a message that the page does not know. */
export function converted(data: unknown): FromHost | undefined {
  const raw = record(data);
  switch (raw.type) {
    case "state": {
      const settings = record(raw.settings);
      return { type: "state", clips: list(raw.clips).map(entry => clipOf(record(entry))), groups: list(raw.groups).map(entry => ({ id: text(record(entry).id), name: text(record(entry).name), color: text(record(entry).color) })), settings: { openAt: settings.openAt === "mouse" ? "mouse" : "edge", twoPanes: !!settings.twoPanes, paused: !!settings.paused, keepOpen: !!settings.keepOpen, hasPassword: !!settings.hasPassword, unlocked: !!settings.unlocked, editors: list(settings.editors).map(text) }, undo: { number: Number(record(raw.undo).number) || 0, count: Number(record(raw.undo).count) || 0 } };
    }
    case "show": return { type: "show", id: text(raw.id) };
    case "hide": return { type: "hide" };
    case "image": return { type: "image", id: text(raw.id), url: text(raw.url) };
    case "secret": return { type: "secret", id: text(raw.id), text: text(raw.text) };
    case "locked": return { type: "locked", then: raw.then && typeof raw.then === "object" ? raw.then as SecretRequest : undefined, wrong: !!raw.wrong, waitMs: Number(raw.waitMs) || 0 };
    case "passwordResult": return { type: "passwordResult", ok: !!raw.ok };
    case "icon": return { type: "icon", program: text(raw.program), url: text(raw.url) };
    case "copied": return { type: "copied", id: text(raw.id) };
    case "copyFailed": return { type: "copyFailed", id: text(raw.id), problem: text(raw.problem) };
  }
  return undefined;
}

export const listen = (receive: (message: FromHost) => void) => (webview ?? window as unknown as WebView).addEventListener("message", ({ data }) => { const message = converted(data); if (message) receive(message); });
