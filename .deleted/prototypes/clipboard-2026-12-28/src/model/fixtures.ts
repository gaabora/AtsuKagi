import type { Clip, ClipGroup, SourceApp } from "./types";

// Example data for the browser prototype. No real clipboard is read.

const apps: Record<string, SourceApp> = {
  code: { name: "VS Code", color: "#3b8eea" },
  chrome: { name: "Chrome", color: "#e8a33d" },
  term: { name: "Windows Terminal", color: "#6b6b6b" },
  explorer: { name: "Explorer", color: "#f2c94c" },
  komandir: { name: "KoMandir", color: "#f74a2b" },
  telegram: { name: "Telegram", color: "#2aabee" },
  keepass: { name: "KeePassXC", color: "#62dc91" },
  paint: { name: "Paint", color: "#c86dd7" },
  word: { name: "Word", color: "#2b579a" },
};

export const exampleGroups: ClipGroup[] = [
  { id: "work", name: "Work", color: "#3b8eea" },
  { id: "snippets", name: "Snippets", color: "#62dc91" },
  { id: "haribol", name: "Haribol", color: "#f74a2b" },
];

function picture(from: string, to: string, hill: string): string {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="320" height="180" viewBox="0 0 320 180"><defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${from}"/><stop offset="1" stop-color="${to}"/></linearGradient></defs><rect width="320" height="180" fill="url(#sky)"/><circle cx="250" cy="48" r="22" fill="#fff" opacity="0.75"/><path d="M0 130 Q80 80 160 120 T320 105 V180 H0Z" fill="${hill}"/><path d="M0 150 Q100 120 200 150 T320 140 V180 H0Z" fill="${hill}" opacity="0.6"/></svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}

function screenshot(): string {
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="320" height="200" viewBox="0 0 320 200"><rect width="320" height="200" fill="#181818"/><rect width="320" height="22" fill="#222"/><circle cx="300" cy="11" r="5" fill="#ef7272"/><rect x="10" y="34" width="70" height="156" rx="4" fill="#2a2a2a"/><rect x="92" y="34" width="218" height="40" rx="4" fill="#f74a2b" opacity="0.8"/><rect x="92" y="82" width="218" height="24" rx="4" fill="#2a2a2a"/><rect x="92" y="112" width="218" height="24" rx="4" fill="#2a2a2a"/><rect x="92" y="142" width="150" height="24" rx="4" fill="#2a2a2a"/></svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}

const minute = 60_000;

/** Returns new example entries, newest first. `now` is the time of the first entry. */
export function exampleClips(now = Date.now()): Clip[] {
  let counter = 0;
  const clip = (ago: number, data: Partial<Clip> & Pick<Clip, "kind" | "text" | "source">): Clip => ({ id: `clip-${++counter}`, copiedAt: now - ago * minute, copyCount: 1, favorite: false, pinned: false, groups: [], ...data });
  return [
    clip(0.2, { kind: "text", text: "Meeting moved to Thursday 15:00. Agenda: workspace panel, tray icons, clipboard history.", source: apps.telegram }),
    clip(1, { kind: "code", text: "bun run build && bunx vite preview --port 3230", source: apps.term, groups: ["snippets"] }),
    clip(3, { kind: "link", text: "https://github.com/karatala/karatala-ts/tree/dev/packages/ui", source: apps.chrome, groups: ["haribol"] }),
    clip(6, { kind: "image", text: "Screenshot 1280 x 800", image: screenshot(), width: 1280, height: 800, source: apps.paint, groups: ["haribol"] }),
    clip(9, { kind: "color", text: "#F74A2B", source: apps.code, groups: ["haribol"] }),
    clip(12, { kind: "text", text: "kP9#v2!qTz8&Lm", source: apps.keepass, sensitive: true }),
    clip(15, { kind: "file", text: "C:\\apps\\DesktopEnv\\Haribol!\\HARIBOL_PANEL_PLAN.md\nC:\\apps\\DesktopEnv\\Haribol!\\ROADMAP.md", source: apps.explorer }),
    clip(21, { kind: "code", text: "export function paletteFor(mode: ThemeMode): Record<string, string> {\n  const source = sources[mode];\n  return { \"--theme-workbench-background\": source.background };\n}", source: apps.code, favorite: true, groups: ["snippets", "haribol"] }),
    clip(34, { kind: "text", text: "Dear team,\n\nPlease find the updated plan attached. The panel core is done; the tray host is next.\n\nRegards", source: apps.word, groups: ["work"], note: "Template for weekly mail" }),
    clip(48, { kind: "image", text: "Photo 1920 x 1080", image: picture("#7fb2e5", "#f2d8a7", "#4a7a3a"), width: 1920, height: 1080, source: apps.chrome }),
    clip(60, { kind: "link", text: "https://learn.microsoft.com/windows/win32/api/shellapi/nf-shellapi-shell_notifyiconw", source: apps.chrome, favorite: true, groups: ["work", "haribol"] }),
    clip(75, { kind: "text", text: "Haribol!", source: apps.komandir, pinned: true, copyCount: 14 }),
    clip(90, { kind: "color", text: "rgb(98, 220, 145)", source: apps.code }),
    clip(130, { kind: "code", text: "SELECT name, slot, color FROM workspaces ORDER BY slot;", source: apps.code, groups: ["snippets"] }),
    clip(180, { kind: "text", text: "info@example.com", source: apps.telegram, pinned: true }),
    clip(240, { kind: "image", text: "Photo 800 x 600", image: picture("#2b2d5e", "#d46a6a", "#2d2238"), width: 800, height: 600, source: apps.telegram, favorite: true }),
    clip(320, { kind: "file", text: "D:\\Music\\Kirtan\\Hare Krishna - live.flac", source: apps.komandir }),
    clip(600, { kind: "text", text: "Synthetic workspaces keep windows of eight tasks apart. Win+Arrow switches the workspace.", source: apps.code, groups: ["haribol"] }),
    clip(1500, { kind: "link", text: "https://github.com/hpavlo/Rememory", source: apps.chrome, groups: ["work"] }),
    clip(1600, { kind: "link", text: "https://github.com/ayangweb/EcoPaste", source: apps.chrome, groups: ["work"] }),
    clip(2900, { kind: "text", text: "token: ghp_8f2Kx0Qa71ZmQe9Lwv3", source: apps.term, sensitive: true }),
    clip(4400, { kind: "code", text: "git submodule update --remote vendor/shared", source: apps.term, copyCount: 6, groups: ["snippets"] }),
  ];
}

/** Text of a new entry for the "Simulate copy" button. */
export const simulatedCopies: { kind: Clip["kind"]; text: string; source: SourceApp }[] = [
  { kind: "text", text: "A new copied line from Notepad.", source: { name: "Notepad", color: "#9aa0a6" } },
  { kind: "link", text: "https://bun.sh/docs", source: apps.chrome },
  { kind: "color", text: "#FFB22E", source: apps.code },
  { kind: "code", text: "const idx = list.findIndex(entry => entry.id === id);", source: apps.code },
];
