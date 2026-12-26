// The page in a normal browser with an example map, without Haribol!. bun build.ts --example <folder> builds it.
import "./main.ts";
import type { FromHost } from "./host.ts";
import type { Item, Rect } from "./model.ts";

const spots: [number, number][] = [[1, 0], [2, 0], [2, 1], [2, 2], [1, 2], [0, 2], [0, 1], [0, 0]];
const windows: [number, string, number, number, number, number, string?][] = [
  [1, "Haribol! - WorkspaceOverview.ahk", 0, 0, 0.5, 0.97, "focused"], [1, "Окно выбора звука: образцы", 0.5, 0, 0.5, 0.5, "pinned"], [1, "Почта - входящие", 0.5, 0.5, 0.5, 0.47], [1, "Notes", 0, 0, 0.3, 0.3, "minimized"],
  [2, "Telegram", 0.05, 0.05, 0.15, 0.8, "focused"], [2, "Music player", 0.3, 0.05, 0.4, 0.6], [3, "Browser - documentation of a library with a very long title", 0, 0, 1, 0.97, "focused"], [3, "Behind", 0.2, 0.2, 0.3, 0.4], [5, "Process Explorer", 0.25, 0.15, 0.5, 0.7],
];

function example(): FromHost[] {
  const gap = 10, width = (innerWidth - 4 * gap) / 3, height = (innerHeight - 4 * gap) / 3;
  const cell = (column: number, row: number): Rect => ({ left: column * (width + gap) + gap, top: row * (height + gap) + gap, width, height });
  const items = windows.map(([workspace, title, left, top, width, height, flag], idx): Item => {
    const origin = cell(...spots[workspace - 1]!);
    return { id: idx + 1, workspace, title, rect: { left: origin.left + left * origin.width, top: origin.top + top * origin.height, width: width * origin.width, height: height * origin.height }, minimized: flag === "minimized", pinned: flag === "pinned", full: width === 1, framed: width < 1, focused: flag === "focused", labelled: true, covered: false, maximized: false, everywhere: false, app: "" };
  });
  document.body.style.background = "linear-gradient(120deg, #46566e, #6b5a4a)";
  return [
    { type: "state", state: { height: innerHeight, center: cell(1, 1), items, cells: spots.map((spot, idx) => ({ workspace: idx + 1, rect: cell(...spot), name: { 1: "Почта и чаты", 4: "Код" }[idx] ?? "", color: { 1: "49A84A", 4: "E0903A" }[idx] ?? "", active: idx === 0 })), settings: { middle: "close", shiftMiddle: "pin", quickKey: "LControl", stickyKey: "LShift", color: "#2080dd", pinned: "#aaccff", outline: true, buttons: ["move", "pin", "minimize", "maximize", "close"], toolbar: "Auto", menuOpen: "Click", options: [
      { plugin: "Workspaces", key: "OverviewAnimationMs", label: "Overview zoom (ms)", type: "integer", value: 150, validation: { min: 0, max: 500, step: 10 } },
      { plugin: "Workspaces", key: "OutlineActiveWindow", label: "Outline the active window", type: "boolean", value: 1 },
      { plugin: "Workspaces", key: "MiddleClickAction", label: "Middle click on a window", type: "string", value: "close", options: [{ value: "none", label: "Nothing" }, { value: "close", label: "Close the window" }] },
    ] } } },
    ...items.map(({ id }): FromHost => ({ type: "icon", id, url: `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect x="2" y="2" width="28" height="28" rx="7" fill="hsl(${id * 40} 70% 50%)"/></svg>`)}` })),
    { type: "show" },
  ];
}

for (const message of example()) window.postMessage(message);
// A right click opens the menu, as Haribol! does it.
window.addEventListener("contextmenu", event => {
  const data = (event.target as Element).closest<HTMLElement>("[data-workspace]")?.dataset;
  if (data) window.postMessage({ type: "menu", left: event.clientX, top: event.clientY, id: Number(data.id ?? 0), workspace: Number(data.workspace) } satisfies FromHost);
});
