// Pure text helpers: time labels, masks, search and "Paste as" changes. No DOM, so a test can run them.
import type { Clip, ClipKind } from "./types.ts";

export function relativeTime(time: number, now: number): string {
  const seconds = Math.max(0, Math.round((now - time) / 1000));
  if (seconds < 45) return "now";
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return `${minutes} min ago`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return `${hours} h ago`;
  const days = Math.round(hours / 24);
  return days === 1 ? "yesterday" : `${days} days ago`;
}

export const kindLabels: Record<ClipKind, string> = { text: "Text", link: "Link", image: "Image", file: "File", color: "Color", code: "Code" };

export const secretLabels: Record<string, string> = { password: "Password", token: "Access key", key: "Private key", card: "Card number", manual: "Secret" };

export function maskedText(clip: Clip): string {
  return "•".repeat(Math.min(16, Math.max(6, clip.length)));
}

/** One line for compact rows: the first non-empty line, or the file names. */
export function firstLine(clip: Clip): string {
  if (clip.sensitive) return secretLabels[clip.secret] ?? "Secret";
  if (clip.kind === "file") return clip.text.split("\n").map(fileName).join(", ");
  return clip.text.split("\n").find(line => line.trim())?.trim() ?? "";
}

export function fileName(path: string): string {
  return path.split(/[\\/]/).pop() ?? path;
}

export function characterInfo(clip: Clip): string {
  if (clip.kind === "image") return `${clip.width} x ${clip.height}`;
  if (clip.kind === "file") { const count = clip.text.split("\n").length; return count === 1 ? "1 file" : `${count} files`; }
  if (clip.kind === "link" && !clip.sensitive) { try { return new URL(clip.text).hostname; } catch { return ""; } }
  return clip.length === 1 ? "1 character" : `${clip.length} characters`;
}

/** All words of the query must be in the text, the note or the source app name. Sensitive text is not searched. */
export function matchesQuery(clip: Clip, query: string): boolean {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  if (!words.length) return true;
  const haystack = `${clip.sensitive ? "" : clip.text} ${clip.note ?? ""} ${clip.source.name} ${clip.kind}`.toLowerCase();
  return words.every(word => haystack.includes(word));
}

export type TextChange = "plain" | "upper" | "lower" | "sentence" | "title" | "camel" | "snake" | "kebab" | "trim";

export const textChanges: { id: TextChange; label: string; example: string }[] = [
  { id: "plain", label: "Plain text", example: "no format" },
  { id: "trim", label: "Trim spaces", example: "a  b → a b" },
  { id: "upper", label: "UPPER CASE", example: "ABC" },
  { id: "lower", label: "lower case", example: "abc" },
  { id: "sentence", label: "Sentence case", example: "Abc def" },
  { id: "title", label: "Title Case", example: "Abc Def" },
  { id: "camel", label: "camelCase", example: "abcDef" },
  { id: "snake", label: "snake_case", example: "abc_def" },
  { id: "kebab", label: "kebab-case", example: "abc-def" },
];

function words(text: string): string[] {
  return text.replace(/([a-z0-9])([A-Z])/g, "$1 $2").split(/[^\p{L}\p{N}]+/u).filter(Boolean);
}

export function changeText(text: string, change: TextChange): string {
  switch (change) {
    case "plain": return text;
    case "trim": return text.split("\n").map(line => line.trim().replace(/\s+/g, " ")).join("\n").trim();
    case "upper": return text.toUpperCase();
    case "lower": return text.toLowerCase();
    case "sentence": { const lower = text.toLowerCase(); return lower.charAt(0).toUpperCase() + lower.slice(1); }
    case "title": return text.toLowerCase().replace(/(^|\s)(\p{L})/gu, (_match, space: string, letter: string) => space + letter.toUpperCase());
    case "camel": return words(text).map((word, idx) => idx ? word.charAt(0).toUpperCase() + word.slice(1).toLowerCase() : word.toLowerCase()).join("");
    case "snake": return words(text).map(word => word.toLowerCase()).join("_");
    case "kebab": return words(text).map(word => word.toLowerCase()).join("-");
  }
}
