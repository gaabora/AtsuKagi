// Rules for a choice of a few values: segments when they fit, a dropdown otherwise (fields/ChoiceControl.svelte measures the fit).
// A segment shows an icon when the meaning of every value is clear from it (a place on the screen, an edge, a kind of message); otherwise text.
// Short words such as "auto" and "all" stay text, in lower case. Only the shown text changes: the value that is saved stays the same.
// The icons are simple shapes drawn for this file (24 x 24, filled, nonzero rule). Holes go in the other direction.

/** One choice as a page or a descriptor gives it. icon names an entry of CHOICE_ICONS; short is a shorter text for a segment. */
export interface ChoiceOption { value: string; label: string; icon?: string; short?: string }
/** One segment for UiSegmentedControl: path is the icon, text the shown words; label stays the tooltip and the accessible name. */
export interface ChoiceSegment { value: string; label: string; path?: string; text?: string }

/** More text segments than this do not read well in one line, so the list stays a dropdown. */
export const MAX_TEXT_SEGMENTS = 5;
/** Icon segments are narrow, so a few more can be segments. */
export const MAX_ICON_SEGMENTS = 8;
/** Field types whose list can grow on the computer of the user (installed layouts, themes, fonts, windows, plugins, actions, sounds). They stay dropdowns. */
export const OPEN_LIST_TYPES = new Set(["layout", "theme", "font", "window-list", "plugin", "action", "sound", "voice", "monitor", "file"]);

const FRAME = "M2 5H22V19H2ZM3.5 6.5V17.5H20.5V6.5Z";
const block = (left: number, top: number, width: number, height: number) => `M${left} ${top}H${left + width}V${top + height}H${left}Z`;
const RING = "M12 2.5a9.5 9.5 0 1 0 0 19a9.5 9.5 0 1 0 0-19ZM12 4.3a7.7 7.7 0 1 1 0 15.4a7.7 7.7 0 1 1 0-15.4Z";

/** A screen with a small block at the place (positions) or a bar along the side (edges), and the signs of message kinds. */
export const CHOICE_ICONS: Record<string, string> = {
  "place-top-left": FRAME + block(5, 8, 6, 3.5),
  "place-top-center": FRAME + block(9, 8, 6, 3.5),
  "place-top-right": FRAME + block(13, 8, 6, 3.5),
  "place-bottom-left": FRAME + block(5, 12.5, 6, 3.5),
  "place-bottom-center": FRAME + block(9, 12.5, 6, 3.5),
  "place-bottom-right": FRAME + block(13, 12.5, 6, 3.5),
  "place-center": FRAME + block(9, 10.25, 6, 3.5),
  "edge-left": FRAME + block(5, 8, 2.5, 8),
  "edge-top": FRAME + block(5, 8, 14, 2.5),
  "edge-right": FRAME + block(16.5, 8, 2.5, 8),
  "edge-bottom": FRAME + block(5, 13.5, 14, 2.5),
  "message-info": RING + "M11 10.5h2v6.5h-2ZM11 7h2v2h-2Z",
  "message-success": RING + "M7.3 12.3l1.4-1.4 2.3 2.3 4.6-4.6 1.4 1.4-6 6Z",
  "message-warning": "M12 2.5L1.5 20.5H22.5ZM12 6.4L19.3 18.6H4.7ZM11 10h2v5h-2ZM11 15.8h2v2h-2Z",
  "message-error": RING + "M8.5 9.9l1.4-1.4 2.1 2.1 2.1-2.1 1.4 1.4-2.1 2.1 2.1 2.1-1.4 1.4-2.1-2.1-2.1 2.1-1.4-1.4 2.1-2.1Z",
};

/** Sets of values whose meaning an icon shows without doubt. A set is used only when every value of the field is in it. */
const ICON_SETS: { icons: Record<string, string>; order: string[] }[] = [
  {
    icons: { tl: "place-top-left", topleft: "place-top-left", tc: "place-top-center", topcenter: "place-top-center", top: "place-top-center", tr: "place-top-right", topright: "place-top-right", bl: "place-bottom-left", bottomleft: "place-bottom-left", bc: "place-bottom-center", bottomcenter: "place-bottom-center", bottom: "place-bottom-center", br: "place-bottom-right", bottomright: "place-bottom-right", ct: "place-center", center: "place-center", cc: "place-center" },
    order: ["place-top-left", "place-top-center", "place-top-right", "place-bottom-left", "place-bottom-center", "place-bottom-right", "place-center"],
  },
  { icons: { left: "edge-left", top: "edge-top", right: "edge-right", bottom: "edge-bottom" }, order: ["edge-left", "edge-top", "edge-right", "edge-bottom"] },
  { icons: { info: "message-info", success: "message-success", warning: "message-warning", error: "message-error" }, order: ["message-info", "message-success", "message-warning", "message-error"] },
];

/** Labels that are short words. They stay text in a segment, in lower case. */
const SHORT_WORDS = new Set(["auto", "all", "any", "none", "off", "on", "both", "either"]);

const plain = (value: string) => value.trim().toLowerCase().replace(/[\s_-]+/g, "");

/** The icon set that covers every value, or undefined. Edges win over places for left/top/right/bottom, as a place set needs a corner or the center. */
function iconSetOf(options: readonly ChoiceOption[]): (typeof ICON_SETS)[number] | undefined {
  return ICON_SETS.find(set => options.every(option => set.icons[plain(option.value)]) && (set !== ICON_SETS[0] || !options.every(option => ICON_SETS[1]!.icons[plain(option.value)])));
}

/**
 * The segments for the options, or null when the list must stay a dropdown: one option, too many, or a list that can grow (choice "list" or an open type).
 * The result depends only on the options and the field, never on the value, so the control does not change when the user chooses.
 */
export function choiceSegments(options: readonly ChoiceOption[], field: { type?: string; choice?: string } = {}): ChoiceSegment[] | null {
  const choice = `${field.choice ?? ""}`.toLowerCase();
  if (options.length < 2 || choice === "list" || (choice !== "segments" && OPEN_LIST_TYPES.has(`${field.type ?? ""}`.toLowerCase()))) return null;
  if (new Set(options.map(option => option.value)).size !== options.length) return null;
  const set = options.every(option => option.icon && CHOICE_ICONS[option.icon]) ? undefined : iconSetOf(options);
  const iconOf = (option: ChoiceOption) => option.icon && CHOICE_ICONS[option.icon] ? option.icon : set?.icons[plain(option.value)];
  const withIcons = options.every(option => iconOf(option));
  if (options.length > (withIcons ? MAX_ICON_SEGMENTS : MAX_TEXT_SEGMENTS)) return null;
  const segments = options.map(option => {
    const label = option.label || option.value;
    if (withIcons) return { value: option.value, label, path: CHOICE_ICONS[iconOf(option)!] };
    const text = option.short || label;
    return { value: option.value, label, text: SHORT_WORDS.has(text.trim().toLowerCase()) ? text.trim().toLowerCase() : text };
  });
  if (withIcons && set) segments.sort((first, second) => set.order.indexOf(iconOf(options.find(option => option.value === first.value)!)!) - set.order.indexOf(iconOf(options.find(option => option.value === second.value)!)!));
  return segments;
}

/** The shown text of a short word, for controls that are segments already: "Auto" gives "auto". Other words stay as they are. */
export const segmentText = (text: string): string => SHORT_WORDS.has(text.trim().toLowerCase()) ? text.trim().toLowerCase() : text;
