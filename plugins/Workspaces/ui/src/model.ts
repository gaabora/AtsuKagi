// The state from Haribol!, the places of the window labels and the hint line. No DOM here, so tests can run it.
import { choiceSegments, type ChoiceSegment } from "../../../../ui/src/fields/choices.ts";
export type Rect = { left: number; top: number; width: number; height: number };
export type Size = { width: number; height: number };
export type Cell = { workspace: number; rect: Rect; name: string; color: string; active: boolean };
/** Items come in stacking order, the top window first. An item without a label is a shadow or a tool part of another window. full: maximized or fullscreen. framed: it has a frame, so its picture is smaller by the frame. covered: on the desktop it is wholly behind a larger window, the map shows it above. everywhere: on all workspaces, the map shows it on the active one. app: the program file. */
export type Item = { id: number; workspace: number; rect: Rect; title: string; minimized: boolean; pinned: boolean; full: boolean; framed: boolean; focused: boolean; labelled: boolean; covered: boolean; maximized: boolean; everywhere: boolean; always?: boolean; ruled?: number; app: string };
export type MiddleAction = "none" | "close" | "minimize" | "pin";
/** A setting of a plugin, as its descriptor has it, with the value of now. */
export type Option = { plugin: string; key: string; label: string; description?: string; type: string; value: string | number; options?: { value: string; label: string; icon?: string; short?: string }[]; choice?: string; validation?: { min?: number; max?: number; step?: number } };
/** finds: the search also finds programs and actions (only the Rust version, see search.ts). */
export type Settings = { middle: MiddleAction; shiftMiddle: MiddleAction; quickKey: string; stickyKey: string; color: string; pinned: string; outline: boolean; buttons: string[]; options: Option[]; menuOpen: "Click" | "Hover"; finds?: boolean };
/** An item of the quick panel. The page sends only its number; Haribol! keeps what it runs. icon: a name for a switch (outline, dock, clipboard). on: a switch that is on. */
export type QuickItem = { kind: "app" | "folder" | "file" | "link" | "action" | "toggle" | "settings" | "clock" | "separator"; label: string; icon?: string; on?: boolean };
/** The quick panel and its strip at the free side of the map. Haribol! keeps room for the strip. */
export type Quick = { rect: Rect; items: QuickItem[] };
/** The icon of a quick item comes with the icon message, under a number below zero, so it is never a window handle. */
export const quickIconId = (idx: number) => -(idx + 1);
/** A window that appeared lately (WorkspaceRules.Recent), for a new window rule. time is "HH:mm:ss". */
export type RecentWindow = { id: number; time: string; program: string; className: string; title: string; open: boolean };
/** The card "Make a rule": the windows to start from, the one picked, and for the entry of the last preview the open windows that fit it, or why it cannot be saved. */
/** hasFocusRules: only the Rust version has rules for the focus. */
export type RuleState = { recent: RecentWindow[]; pick: number; matches: string[]; problem: string; hasFocusRules?: boolean };
export type RuleAction = "workspace" | "everywhere" | "ignore" | "close" | "noFocus" | "mayFocus";
/** The fields of the card as one entry of a window list (WindowPatterns): " +" joins the parts. */
export function ruleEntry(fields: { program: string; useProgram: boolean; className: string; useClass: boolean; title: string; useTitle: boolean; expression: boolean }): string {
  const parts = [fields.useProgram && fields.program && `exe:${fields.program}`, fields.useClass && fields.className && `class:${fields.className}`, fields.useTitle && fields.title.trim() && `${fields.expression ? "title~" : "title"}:${fields.title.trim().replaceAll(",", fields.expression ? "\\x2C" : " ")}`];
  return parts.filter(Boolean).join(" +");
}
export type MapState = { height: number; cells: Cell[]; center: Rect; items: Item[]; settings: Settings; quick?: Quick; rule?: RuleState };
export type Drag = { id: number; resize: boolean; left: number; top: number; size: string; guides: Rect[]; rects: Record<string, Rect> };
export type Modifiers = { ctrl: boolean; shift: boolean; alt: boolean; meta: boolean };
export type Target = { kind: "window" | "workspace" | "none"; workspace?: number; id?: number; minimized?: boolean };
/** inRow: the icon is in the row at the bottom of the workspace. */
export type Place = { left: number; top: number; iconOnly: boolean; inRow?: boolean };
/** Windows that overlap share one plate with their icons in the row, the top window first. icons has the windows whose label is at another place: the page draws these here a second time. */
export type Group = { workspace: number; rect: Rect; ids: number[]; icons: { id: number; left: number }[] };
export type Hint = { text: string; key?: string; mouse?: "left" | "middle" | "right"; drag?: boolean };

/** The strip at the bottom of a workspace for the icons of minimized and fully covered windows. */
export const rowHeight = 44;
/** The upright toolbar of a workspace, in the gap at its left. `GAP` in WorkspaceOverview.ahk keeps room for it. */
export const workspaceToolsWidth = 32;
export const iconSize = 32;
/** Frames of workspaces and windows. With this radius a frame covers the square corner of a live picture. */
export const frameWidth = 4;
export const frameRadius = 12;
/** The number and name of a workspace hang from the middle of its top edge. */
const nameSize: Size = { width: 160, height: 24 };

export const titleOf = ({ workspace, name }: Cell) => name ? `${workspace}  ${name}` : `Workspace ${workspace}`;

export const touches = (first: Rect, second: Rect) => first.left < second.left + second.width && second.left < first.left + first.width && first.top < second.top + second.height && second.top < first.top + first.height;

/** The sets of windows that overlap, directly or through others. Windows that only touch, as tiles do, are not a set. */
export function overlapsOf(items: Item[]): Item[][] {
  const edge = 4;
  let sets: Item[][] = [];
  for (const item of items.filter(entry => entry.labelled && !entry.minimized)) {
    const inner = { left: item.rect.left + edge, top: item.rect.top + edge, width: item.rect.width - 2 * edge, height: item.rect.height - 2 * edge };
    const joined = sets.filter(set => set.some(other => touches(inner, other.rect)));
    sets = [...sets.filter(set => !joined.includes(set)), [...joined.flat(), item]];
  }
  return sets.filter(set => set.length > 1).map(set => items.filter(item => set.includes(item)));
}

/** The free place in a window picture that is nearest to its middle. */
export function findPlace(rect: Rect, size: Size, blocked: Rect[]): Rect | undefined {
  let best: Rect | undefined;
  let bestDistance = Infinity;
  for (let row = 0; row < 5; row++) {
    for (let column = 0; column < 5; column++) {
      const distance = Math.abs(column - 2) + Math.abs(row - 2);
      const place = { left: Math.round(rect.left + (rect.width - size.width) * column / 4), top: Math.round(rect.top + (rect.height - size.height) * row / 4), width: size.width, height: size.height };
      if (distance < bestDistance && !blocked.some(other => touches(place, other))) [best, bestDistance] = [place, distance];
    }
  }
  return best;
}

/** A label never lies on a higher window. When the name does not fit, only the icon stays. A window without a free place, or a minimized one, has its icon in the row. After these come the groups, each as near to the middle of its windows as possible. */
export function placeLabels(cells: Cell[], items: Item[], sizeOf: (id: number) => Size): { places: Map<number, Place>; groups: Group[] } {
  const places = new Map<number, Place>();
  const groups: Group[] = [];
  for (const { workspace, rect: cell } of cells) {
    const rowTop = cell.top + cell.height - rowHeight;
    const blocked: Rect[] = [{ left: cell.left, top: rowTop, width: cell.width, height: rowHeight }, { left: cell.left + (cell.width - nameSize.width) / 2, top: cell.top, ...nameSize }];
   const own = items.filter(entry => entry.workspace === workspace);
    const middleOf = (set: Item[]) => (Math.min(...set.map(item => item.rect.left)) + Math.max(...set.map(item => item.rect.left + item.rect.width))) / 2;
    // Every window has its icon on a plate in the row: the windows that overlap share one, and all the others share one more.
    const sets = overlapsOf(own);
    const others = own.filter(item => item.labelled && !sets.some(set => set.includes(item)));
    if (others.length) sets.push(others);
    sets.sort((first, second) => middleOf(first) - middleOf(second));
    for (const item of own) {
      if (item.labelled) {
        const full = item.minimized ? undefined : findPlace(item.rect, sizeOf(item.id), blocked);
        const place = full ?? (item.minimized ? undefined : findPlace(item.rect, { width: iconSize, height: iconSize }, blocked));
        if (place) {
          blocked.push(place);
          places.set(item.id, { left: place.left, top: place.top, iconOnly: !full });
        }
      }
      if (!item.minimized) blocked.push(item.rect);
    }
    const gap = 8;
    const step = Math.min(iconSize + 6, (cell.width - 2 * gap - 2 * gap * sets.length) / sets.flat().length);
   let start = cell.left + gap;
    let rest = sets.reduce((sum, set) => sum + set.length * step + gap, 0);
    for (const set of sets) {
      const width = set.length * step + gap;
      const left = Math.round(Math.max(start, Math.min(middleOf(set) - width / 2, cell.left + cell.width - rest)));
      const group: Group = { workspace, rect: { left, top: rowTop - 4, width: width - 2, height: iconSize + 8 }, ids: set.map(item => item.id), icons: [] };
      group.ids.forEach((id, idx) => {
        const iconLeft = Math.round(left + gap / 2 + 2 + idx * step);
        if (places.has(id)) group.icons.push({ id, left: iconLeft });
        else places.set(id, { left: iconLeft, top: rowTop, iconOnly: true, inRow: true });
      });
      groups.push(group);
      start = left + width + gap;
      rest -= width;
    }
  }
  return { places, groups };
}

/** The buttons on a window, in their order. The pins are in the "more" menu; a pin that is on, or one that the settings ask for, also has its own button. */
export function windowButtons(item: Item, wanted: string[]): string[] {
  const isOn: Record<string, boolean> = { everywhere: item.everywhere, pin: item.pinned };
  return ["more", ...["move", "everywhere", "pin", "minimize", "maximize", "close"].filter(name => wanted.includes(name) || isOn[name])];
}

const buttonSize = 28;
const toolsInset = frameWidth + 2;

/** The part of the window picture that is inside its workspace. */
const visibleOf = (rect: Rect, cell: Rect): Rect => {
  const left = Math.max(rect.left, cell.left), top = Math.max(rect.top, cell.top);
  return { left, top, width: Math.min(rect.left + rect.width, cell.left + cell.width) - left, height: Math.min(rect.top + rect.height, cell.top + cell.height) - top };
};

/** The buttons that fit on the window, decided once from its size, so the toolbar never changes while the pointer is on it. The ones at the right end stay (Close first); the others go into the "more" menu, which is always there. The smallest window has only "more". */
export function fitButtons({ rect }: Item, cell: Rect, buttons: string[]): { shown: string[]; hidden: string[] } {
  const room = Math.max(1, Math.floor((visibleOf(rect, cell).width - 2 * toolsInset - 8) / buttonSize));
  const own = buttons.filter(name => name !== "more");
  const kept = Math.max(0, Math.min(own.length, room - 1));
  return { shown: ["more", ...own.slice(own.length - kept)], hidden: own.slice(0, own.length - kept) };
}

/** The buttons of a window are a row in the top right corner of its visible part. The row never leaves the window, except on a window that is smaller than one button. */
export function windowTools({ rect }: Item, cell: Rect, count: number): Rect {
  const visible = visibleOf(rect, cell);
  const width = count * buttonSize + 8, height = 34;
  const left = Math.max(visible.left + Math.min(toolsInset, Math.max(0, (visible.width - width) / 2)), visible.left + visible.width - width - toolsInset);
  const top = visible.top + Math.min(toolsInset, Math.max(0, (visible.height - height) / 2));
  return { left: Math.round(left), top: Math.round(Math.min(top, cell.top + cell.height - height)), width, height };
}

/** The toolbar of a workspace stands upright in the gap at its left, as high as the workspace. Haribol! keeps the gap. bridge: the strip to the workspace, so the pointer keeps the toolbar on its way. */
export function workspaceToolsRect({ rect }: Cell): Rect & { bridge: "right" } {
  return { left: rect.left - workspaceToolsWidth - 4, top: rect.top, width: workspaceToolsWidth, height: rect.height, bridge: "right" };
}

/** A workspace with its toolbar as one tile, out by `margin` beyond the outline of the workspace. The pointer on the workspace or its toolbar, or a drag to it, gives this tile an accent ring. */
export function tileRect({ rect }: Cell, margin = 2): Rect {
  const out = frameWidth + margin, left = rect.left - workspaceToolsWidth - 4 - margin;
  return { left, top: rect.top - out, width: rect.left + rect.width + out - left, height: rect.height + 2 * out };
}

export type Segment = ChoiceSegment;

/** The choices of a setting as segmented buttons, by the rule of the settings page (ui/src/fields/choices.ts: icons for edges and places, the icon and short of a descriptor, short words in lower case), when they fit in the narrow middle of the map. Else undefined, and the setting keeps its dropdown. */
export function segmentsOf(option: Option): Segment[] | undefined {
  const segments = option.options && choiceSegments(option.options, option);
  return segments && segments.reduce((sum, segment) => sum + (segment.text?.length ?? 2) + 2, 0) <= 30 ? segments : undefined;
}

/** While a drag changes a window, its label keeps its place in the picture. */
export function followDrag(item: Item, place: Place, drag?: Drag): Place {
  const rect = drag?.rects[item.id];
  return rect ? { ...place, left: place.left + rect.left - item.rect.left + (rect.width - item.rect.width) / 2, top: place.top + rect.top - item.rect.top + (rect.height - item.rect.height) / 2 } : place;
}

export type Frame = { id: number; workspace: number; rect: Rect; pinned: boolean; framed: boolean; above: Rect[] };

/** The page lies above all pictures, so a window frame must leave out the higher windows itself. A dragged window is above all others. */
export function framesOf(items: Item[], drag?: Drag): Frame[] {
  const windows = items.filter(item => !item.minimized && item.labelled).map(({ id, workspace, rect, pinned, framed }) => ({ id, workspace, pinned, framed, rect: drag?.rects[id] ?? rect }));
  return windows.map((frame, idx) => ({ ...frame, above: frame.id === drag?.id ? [] : windows.filter((other, otherIdx) => (other.id === drag?.id || otherIdx < idx && other.workspace === frame.workspace) && touches(other.rect, frame.rect)).map(other => other.rect) }));
}

/** The window that gets the focus when the user goes to a workspace: the last active one, else the top one. The same rule as WorkspaceSwitcher._focus. */
export function lastWindow(items: Item[], workspace?: number): Item | undefined {
  const own = items.filter(item => item.workspace === workspace && item.labelled);
  return own.find(item => item.focused) ?? own.find(item => !item.minimized && !item.covered);
}

/** The windows whose title, program or workspace name has all words of the query. */
export function findWindows(items: Item[], cells: Cell[], query: string): Item[] {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  const textOf = (item: Item) => `${item.title} ${item.app} ${cells.find(cell => cell.workspace === item.workspace)?.name}`.toLowerCase();
  return words.length ? items.filter(item => item.labelled && words.every(word => textOf(item).includes(word))) : [];
}

const middleTexts: Record<Exclude<MiddleAction, "none">, string> = { close: "Close", minimize: "Minimize", pin: "Keep on top" };
const modifierKeys: [RegExp, keyof Modifiers, string][] = [[/ctrl|control/i, "ctrl", "Ctrl"], [/shift/i, "shift", "Shift"], [/alt/i, "alt", "Alt"], [/win/i, "meta", "Win"]];

export const searchHints: Hint[] = [{ key: "↑↓", text: "Choose" }, { key: "Enter", text: "Open" }, { key: "Esc", text: "Leave the search" }];

/** What the mouse and the keys do right now. Held keys change the list, and the list names the keys that would change it. */
export function hintsFor(target: Target, held: Modifiers, settings: Settings, drag?: Drag): Hint[] {
  const named = (key: string) => {
    const [, modifier, name] = modifierKeys.find(([pattern]) => pattern.test(key)) ?? [];
    return { name: name ?? key, down: modifier ? held[modifier] : false };
  };
  const quick = named(settings.quickKey);
  const sticky = named(settings.stickyKey);
  if (drag) {
    const hints: Hint[] = [];
    if (quick.down) hints.push({ text: "The pointer sets place and size" }, sticky.down ? { text: "Others make room" } : { key: sticky.name, text: "Others make room" });
    else {
      hints.push({ key: quick.name, text: "Quick position" });
      if (drag.resize) hints.push(sticky.down ? { text: "Neighbors resize too" } : { key: sticky.name, text: "Resize neighbors too" });
    }
    return [...hints, { key: "Esc", text: "Cancel" }];
  }
  if (target.kind === "window") {
    const middle = held.shift ? settings.shiftMiddle : settings.middle;
    const hints: Hint[] = quick.down
      ? [{ mouse: "left", drag: true, text: sticky.down ? "Place, others make room" : "Quick position" }]
      : target.minimized ? [{ mouse: "left", text: "Restore" }, { mouse: "left", drag: true, text: "Move" }]
      : [{ mouse: "left", text: "Open" }, { mouse: "left", drag: true, text: "Move" }, { mouse: "right", drag: true, text: sticky.down ? "Resize with neighbors" : "Resize" }];
    if (middle !== "none") hints.push({ mouse: "middle", text: middleTexts[middle] });
    hints.push({ mouse: "right", text: "Menu" });
    if (!quick.down && !sticky.down) hints.push({ key: quick.name, text: "Quick position" }, { key: sticky.name, text: "More" });
    return hints;
  }
  const hints: Hint[] = target.kind === "workspace" ? [{ mouse: "left", text: "Go to the workspace" }, { mouse: "right", text: "Menu" }] : [];
  return [...hints, { key: "WASD", text: "Go" }, { key: "F", text: settings.finds ? "Search" : "Find a window" }, { key: "Esc", text: "Close" }];
}
