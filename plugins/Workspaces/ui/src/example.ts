// The page in a normal browser with an example map, without Haribol!. bun build.ts --example <folder> builds it, bun example.ts builds and serves it.
// The screen is the browser viewport. Window places are parts of a workspace, so a new viewport size gives a new layout. Commands change the example data only. Drawn rectangles stand in for the live window pictures. Haribol! sends drag messages, so drag does not work here.
import { handleMessages } from "./example-bridge.ts";
import { searchExample } from "./example-search.ts";
import "./main.ts";
import type { FromHost, ToHost } from "./host.ts";
import { frameWidth, quickIconId, type Item, type Option, type QuickItem, type Rect, type RuleState, type Settings } from "./model.ts";
// The card "Make a rule" while it is open.
let rule: RuleState | undefined;

const spots: [number, number][] = [[1, 0], [2, 0], [2, 1], [2, 2], [1, 2], [0, 2], [0, 1], [0, 0]];
type Example = { id: number; workspace: number; title: string; app: string; place: Rect; minimized?: boolean; pinned?: boolean; maximized?: boolean; everywhere?: boolean; always?: boolean; ruled?: number };
const place = (left: number, top: number, width: number, height: number): Rect => ({ left, top, width, height });
let windows: Example[] = [
  { workspace: 1, title: "Editor - overview.ts", app: "Editor.exe", place: place(0, 0, 0.5, 0.97) },
  { workspace: 1, title: "Sound picker", app: "Sounds.exe", place: place(0.5, 0, 0.5, 0.5), pinned: true },
  { workspace: 1, title: "Mail - inbox", app: "Mail.exe", place: place(0.5, 0.5, 0.5, 0.47) },
  { workspace: 1, title: "Notes", app: "Notes.exe", place: place(0, 0, 0.3, 0.3), minimized: true },
  { workspace: 1, title: "Calculator", app: "Calc.exe", place: place(0.42, 0.4, 0.06, 0.08) },
  { workspace: 2, title: "Chat", app: "Chat.exe", place: place(0.05, 0.05, 0.15, 0.8) },
  { workspace: 2, title: "Music player", app: "Music.exe", place: place(0.3, 0.05, 0.4, 0.6) },
  { workspace: 2, title: "Music player - mini", app: "Music.exe", place: place(0.45, 0.4, 0.4, 0.5) },
  { workspace: 3, title: "Browser - documentation of a library with a very long title", app: "Browser.exe", place: place(0, 0, 1, 1), maximized: true },
  { workspace: 3, title: "Behind", app: "Files.exe", place: place(0.2, 0.2, 0.3, 0.4) },
  { workspace: 5, title: "Process monitor", app: "Monitor.exe", place: place(0.25, 0.15, 0.5, 0.7) },
  { workspace: 6, title: "Terminal", app: "Terminal.exe", place: place(0.1, 0.1, 0.35, 0.4), minimized: true },
  { workspace: 7, title: "Launcher", app: "Launcher.exe", place: place(0.35, 0.3, 0.3, 0.08), everywhere: true, always: true },
].map((example, idx) => ({ ...example, id: idx + 1 }));
let focused = 1;
let active = 1;
const looks = new Map<number, { name: string; color: string }>([[1, { name: "Mail and chats", color: "49A84A" }], [4, { name: "Code", color: "E0903A" }], [6, { name: "Long workspace name for a small cell", color: "8E6BD8" }]]);
const options: Option[] = [
  { plugin: "Workspaces", key: "OverviewGap", label: "Gap between workspaces (px)", type: "integer", value: 40, validation: { min: 4, max: 80, step: 2 } },
  { plugin: "Workspaces", key: "OverviewMenuOpen", label: "Open the window menu", type: "string", value: "Click", options: ["Click", "Hover"].map(value => ({ value, label: value })) },
  { plugin: "Workspaces", key: "MiddleClickAction", label: "Middle click on a window", type: "string", value: "close", options: ["none", "close", "minimize", "pin"].map(value => ({ value, label: value })) },
  { plugin: "Workspaces", key: "OutlineActiveWindow", label: "Outline the active window", type: "boolean", value: 1 },
  { plugin: "Workspaces", key: "QuickPanel", label: "Quick panel", type: "string", value: "auto", options: ["auto", "on", "off"].map(value => ({ value, label: value })) },
];
const option = (key: string) => options.find(entry => entry.key === key)!.value;

// As WorkspaceOverview.ahk: cells keep the shape of the screen, with one gap between them and at the screen edges.
// The dock stays above the overview at the left edge (DockInOverview), and the map makes room for it: the margin of the dock (4) and its panel (icons of 40 and 8 on each side).
const dockRoom = 60;
const dock = document.createElement("div");
dock.style.cssText = "position:fixed;z-index:5000;left:4px;top:50%;width:56px;padding:8px;display:grid;gap:7px;border-radius:17px;background:rgb(40 40 40 / 85%);box-shadow:inset 0 0 0 1px rgb(255 255 255 / 18%);transform:translateY(-50%);pointer-events:none";
dock.innerHTML = [0, 1, 2, 3, 4, 5].map(idx => `<div style="width:40px;height:40px;border-radius:9px;background:${idx ? `hsl(${idx * 61} 60% 50%)` : "#3d7eff"}"></div>`).join("");
document.documentElement.append(dock);

// The quick panel takes a strip of the same size at the other side: always (on), never (off), or only when the map leaves that much room there (auto).
const quickRoom = 60;
let quickItems: QuickItem[] = [
  { kind: "app", label: "Explorer" }, { kind: "app", label: "Terminal" }, { kind: "folder", label: "Downloads" },
  { kind: "separator", label: "" }, { kind: "action", label: "Tile the windows of this workspace" }, { kind: "settings", label: "Haribol! settings" },
  { kind: "separator", label: "" }, { kind: "toggle", label: "Outline the active window", icon: "outline", on: true }, { kind: "toggle", label: "Hide the dock", icon: "dock", on: true },
  { kind: "separator", label: "" }, { kind: "clock", label: "Clock" },
];

function layout() {
  const screen = { width: innerWidth, height: innerHeight };
  const gapX = Number(option("OverviewGap")), gapY = gapX;
  const zoomFor = (room: number) => Math.min((screen.width - room - 4 * gapX) / (3 * screen.width), (screen.height - 4 * gapY) / (3 * screen.height));
  const mode = option("QuickPanel"), isFree = screen.width - dockRoom - 3 * screen.width * zoomFor(dockRoom) - 4 * gapX >= quickRoom;
  const right = mode === "on" || mode === "auto" && isFree ? quickRoom : 0, zoom = zoomFor(dockRoom + right);
  const width = screen.width * zoom, height = screen.height * zoom;
  const left = dockRoom + (screen.width - dockRoom - right - 3 * width - 2 * gapX) / 2, top = (screen.height - 3 * height - 2 * gapY) / 2;
  const cell = (column: number, row: number): Rect => ({ left: left + column * (width + gapX), top: top + row * (height + gapY), width, height });
  return { cell, quick: right ? { left: screen.width - right, top: 0, width: right, height: screen.height } : undefined };
}

function state(): FromHost {
  const { cell, quick } = layout();
  const items = windows.map((example): Item => {
    const workspace = example.everywhere ? active : example.workspace;
    const origin = cell(...spots[workspace - 1]!), part = example.maximized ? place(0, 0, 1, 1) : example.place;
    const rect = { left: origin.left + part.left * origin.width, top: origin.top + part.top * origin.height, width: part.width * origin.width, height: part.height * origin.height };
    return { id: example.id, workspace, title: example.title, rect, minimized: Boolean(example.minimized), pinned: Boolean(example.pinned), full: Boolean(example.maximized), framed: !example.maximized, focused: example.id === focused, labelled: true, covered: false, maximized: Boolean(example.maximized), everywhere: Boolean(example.everywhere), always: Boolean(example.always), ruled: example.ruled ?? 0, app: example.app };
  });
  const settings: Settings = { middle: option("MiddleClickAction") as Settings["middle"], shiftMiddle: "pin", quickKey: "LControl", stickyKey: "LShift", color: "#2080dd", pinned: "#aaccff", outline: Boolean(option("OutlineActiveWindow")), buttons: ["minimize", "maximize", "close"], menuOpen: option("OverviewMenuOpen") as Settings["menuOpen"], options, finds: true };
  drawPictures(spots.map(spot => cell(...spot)), items);
  const scale = devicePixelRatio || 1, scaled = (rect: Rect): Rect => ({ left: rect.left * scale, top: rect.top * scale, width: rect.width * scale, height: rect.height * scale });
  return { type: "state", state: { height: innerHeight * scale, center: scaled(cell(1, 1)), items: items.map(item => ({ ...item, rect: scaled(item.rect) })), settings, cells: spots.map((spot, idx) => ({ workspace: idx + 1, rect: scaled(cell(...spot)), name: looks.get(idx + 1)?.name ?? "", color: looks.get(idx + 1)?.color ?? "", active: idx + 1 === active })), quick: quick && { rect: scaled(quick), items: quickItems }, rule } };
}

// The live pictures lie below the page. Here plain square rectangles with a title bar take their place, smaller by the frame as the live ones.
const pictures = document.createElement("div");
pictures.style.cssText = "position:fixed;inset:0;z-index:-1;pointer-events:none";
document.documentElement.style.background = "#000";
// As the live map, each workspace first gets a square picture of the desktop.
function drawPictures(desktops: Rect[], items: Item[]) {
  if (!pictures.isConnected) document.body.prepend(pictures);
  const desktop = ({ left, top, width, height }: Rect) => { const picture = document.createElement("div"); picture.style.cssText = `position:absolute;left:${left}px;top:${top}px;width:${width}px;height:${height}px;background:linear-gradient(160deg, #2d3c52, #4a3f35)`; return picture; };
  pictures.replaceChildren(...desktops.map(desktop), ...items.filter(item => !item.minimized).reverse().map(item => {
    const frame = item.framed ? frameWidth : 0, { left, top, width, height } = item.rect, picture = document.createElement("div"), hue = item.id * 47 % 360;
    picture.style.cssText = `position:absolute;left:${left + frame}px;top:${top + frame}px;width:${width - 2 * frame}px;height:${height - 2 * frame}px;background:linear-gradient(hsl(${hue} 25% 22%) 0 10px, hsl(${hue} 18% 88%) 10px);background-clip:content-box`;
    return picture;
  }));
}

// Temporary: switches at the top right to compare variants of the look. Each one sets a CSS variable that the page reads; the first value is the look of the page without the switch.
const variants: [string, string, [string, string][]][] = [
  ["Window buttons after", "--overview-tools-delay", [["300 ms", "300ms"], ["0", "0ms"], ["150", "150ms"], ["600", "600ms"]]],
  ["Hover menus after", "--overview-choices-delay", [["400 ms", "400ms"], ["0", "0ms"], ["200", "200ms"], ["800", "800ms"]]],
  ["Frame of every window", "--overview-frame", [["none", ""], ["dark", "#181818"], ["gray", "#555"], ["glass", "rgb(255 255 255 / 22%)"]]],
  ["Marks: last active, pinned", "--overview-marks", [["off", ""], ["on", "1"]]],
  ["Frame under the pointer", "--overview-goal", [["accent", ""], ["white", "#fff"], ["guide", "#2080dd"], ["none", "transparent"]]],
  ["Other windows darker", "--overview-shade", [["off", ""], ["25%", "25%"], ["40%", "40%"], ["55%", "55%"]]],
  ["Other workspaces dimmed", "--overview-dim", [["38%", "38%"], ["0", "0%"], ["20%", "20%"], ["55%", "55%"]]],
];
const looksPanel = document.createElement("div");
looksPanel.dataset.uiOverlay = "";
looksPanel.style.cssText = "position:fixed;z-index:6000;top:6px;right:70px;display:grid;gap:5px;padding:8px 10px;border-radius:10px;background:rgb(30 30 30 / 94%);box-shadow:inset 0 0 0 1px rgb(255 255 255 / 18%);color:#ddd;font:12px 'Segoe UI',sans-serif";
function drawLooks(isOpen: boolean) {
  const style = document.documentElement.style, button = "padding:2px 7px;border:0;border-radius:5px;color:inherit;font:inherit;cursor:pointer";
  looksPanel.replaceChildren();
  const head = document.createElement("button");
  head.textContent = isOpen ? "Look variants  ×" : "Look variants";
  head.style.cssText = `${button};background:transparent;font-weight:600;text-align:left`;
  head.onclick = () => drawLooks(!isOpen);
  looksPanel.append(head);
  if (!isOpen) return;
  for (const [label, name, values] of variants) {
    const row = document.createElement("div"), text = document.createElement("span");
    row.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:12px";
    text.textContent = label;
    const set = document.createElement("span");
    set.style.cssText = "display:flex;gap:2px";
    values.forEach(([caption, value], idx) => {
      const choice = document.createElement("button"), isOn = style.getPropertyValue(name) === value || !style.getPropertyValue(name) && !idx;
      choice.textContent = caption;
      choice.style.cssText = `${button};background:${isOn ? "#3d7eff" : "rgb(255 255 255 / 10%)"}`;
      choice.onclick = () => { if (idx && value) style.setProperty(name, value); else style.removeProperty(name); drawLooks(true); };
      set.append(choice);
    });
    row.append(text, set);
    looksPanel.append(row);
  }
}
drawLooks(false);
document.documentElement.append(looksPanel);

const post = (message: FromHost) => window.postMessage(message);
const icon = (id: number) => `data:image/svg+xml,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><rect x="2" y="2" width="28" height="28" rx="7" fill="hsl(${id * 47 % 360} 70% 50%)"/></svg>`)}`;
const find = (id?: number) => windows.find(example => example.id === id);
const inWorkspace = (workspace?: number) => windows.filter(example => example.workspace === workspace && !example.everywhere);

function run({ name, id, workspace, value, color }: Extract<ToHost, { type: "command" }>) {
  const target = find(id);
  if (name === "close" && target) windows = windows.filter(example => example !== target);
  else if ((name === "minimize" || name === "restore") && target) target.minimized = name === "minimize";
  else if (name === "minimize-all" || name === "restore-all") for (const example of inWorkspace(workspace)) example.minimized = name === "minimize-all";
  else if (name === "pin" && target) target.pinned = !target.pinned;
  else if (name === "everywhere" && target) { target.everywhere = !target.everywhere; target.workspace = active; }
  else if (name === "everywhereProgram" && target) { const always = !target.always; for (const example of windows.filter(entry => entry.app === target.app)) { example.always = always; example.everywhere = always; example.workspace = active; } }
  else if (name === "workspaceProgram" && target) { const ruled = target.ruled ? 0 : target.workspace; for (const example of windows.filter(entry => entry.app === target.app)) example.ruled = ruled; }
  else if (name === "maximize" && target) target.maximized = !target.maximized;
  else if (name === "move" && target) { target.workspace = Number(value); target.everywhere = false; }
  else if (name === "move-all") for (const example of inWorkspace(workspace)) example.workspace = Number(value);
  else if (name === "swap") { const to = Number(value), from = workspace!; for (const example of windows) example.workspace = example.workspace === from ? to : example.workspace === to ? from : example.workspace; const look = looks.get(from); looks.get(to) ? looks.set(from, looks.get(to)!) : looks.delete(from); look ? looks.set(to, look) : looks.delete(to); }
  else if (name === "look") looks.set(workspace!, { name: String(value ?? ""), color: (color ?? "").replace("#", "") });
  else if (name === "open" && target) { focused = target.id; active = target.workspace; target.minimized = false; }
  else if (name === "tile") { const list = inWorkspace(workspace).filter(example => !example.minimized), columns = Math.ceil(Math.sqrt(list.length)), rows = Math.ceil(list.length / columns); list.forEach((example, idx) => { example.maximized = false; example.place = place(idx % columns / columns, Math.floor(idx / columns) / rows, 1 / columns, 1 / rows); }); }
  else if (name === "place" && target) { const [left, top, right, bottom] = value as number[]; target.maximized = false; target.place = place(left!, top!, right! - left!, bottom! - top!); }
  else if (name === "rule" && target) rule = { recent: [target, ...windows.filter(example => example !== target)].map((example, idx) => ({ id: example.id, time: `20:${String(59 - idx).padStart(2, "0")}:00`, program: example.app, className: "Window", title: example.title, open: true })).concat({ id: 999, time: "19:58:12", program: "Updater.exe", className: "#32770", title: "An update is ready", open: false }), pick: target.id, matches: [], problem: "" };
  else if (name === "rule-preview" && rule) { const parts = String(value).split(" +").map(part => part.split(/:(.*)/s) as [string, string]); let problem = ""; const fits = (example: Example) => parts.every(([kind, text]) => { if (kind === "exe") return example.app.toLowerCase() === text.toLowerCase(); if (kind === "title") return example.title.toLowerCase().includes(text.toLowerCase()); if (kind === "title~") { try { return new RegExp(text, "i").test(example.title); } catch (error) { problem = `The expression ${text} has an error: ${(error as Error).message}`; return false; } } return kind === "class" && text === "Window"; }); const matches = value ? windows.filter(fits).map(example => example.title) : []; rule = { ...rule, matches, problem }; }
  else if (name === "rule-save" && rule) { console.log("Haribol! saves the rule", value); rule = undefined; }
  else if (name === "rule-close") rule = undefined;
  else if (name === "quick") { const item = quickItems[Number(value)]; if (item?.kind === "toggle") item.on = !item.on; else console.log("Haribol! runs", item?.label, "and closes the overview"); }
  else if (name === "quick-add") quickItems.splice(quickItems.length - 2, 0, { kind: value === "folder" ? "folder" : value === "file" ? "file" : "app", label: `New ${value}` });
  else if (name === "quick-remove") quickItems = quickItems.filter((_, idx) => idx !== Number(value));
  else if (name === "quick-move") { const [from, step] = String(value).split(",").map(Number) as [number, number]; const [moved] = quickItems.splice(from, 1); quickItems.splice(from + step, 0, moved!); }
  else return;
  post(state());
}

handleMessages(message => {
  if (message.type === "ready") { post(state()); for (const { id } of windows) post({ type: "icon", id, url: icon(id) }); quickItems.forEach((item, idx) => { if (item.kind === "app") post({ type: "icon", id: quickIconId(idx), url: icon(idx + 20) }); }); post({ type: "show" }); }
  else if (message.type === "command") run(message);
  else if (message.type === "find") {
    // As Haribol!, the answer and the icons come a moment later.
    setTimeout(() => { const found = searchExample(message.query, message.number, windows); post({ type: "found", ...found }); for (const { id } of found.programs) if (id !== 7) post({ type: "foundIcon", id, url: icon(id + 40) }); }, 40);
  }
  else if (message.type === "setting") { const entry = options.find(candidate => candidate.key === message.key); if (entry) { entry.value = message.value; post(state()); } }
  else if (message.type === "press" && message.button === 0) { const target = find(message.id); active = target?.workspace ?? message.workspace; if (target) { focused = target.id; target.minimized = false; } post(state()); }
  else if (message.type === "press" && message.button === 1 && message.id) run({ type: "command", name: option("MiddleClickAction") as string, id: message.id, workspace: message.workspace });
});
addEventListener("resize", () => post(state()));
// A right click opens the menu, as Haribol! does it.
window.addEventListener("contextmenu", event => {
  const data = (event.target as Element).closest<HTMLElement>("[data-workspace]")?.dataset;
  if (data) post({ type: "menu", left: event.clientX * devicePixelRatio, top: event.clientY * devicePixelRatio, id: Number(data.id ?? 0), workspace: Number(data.workspace) });
});
