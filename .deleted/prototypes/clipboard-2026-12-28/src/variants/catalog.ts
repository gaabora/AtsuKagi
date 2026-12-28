// Short texts about each variant for the chooser of the prototype page.

/** Where the side panel opens: at the right screen edge, or next to the mouse pointer. */
export type SidebarPlacement = "edge" | "mouse";

export type VariantId = "popup" | "sidebar" | "commander" | "strip";

export const variants: { id: VariantId; name: string; place: string; ideas: string }[] = [
  { id: "popup", name: "A. Popup", place: "Opens at the mouse or the text caret, 380 px wide.", ideas: "EcoPaste: group chips on top, search always has focus, cards with program icon, type and time, Space preview, Ctrl+1..9, item count and key list in the footer." },
  { id: "sidebar", name: "B. Side panel", place: "At the right screen edge or next to the mouse (setting).", ideas: "Rememory: tab rail (Home, Favorites, Images, Links, Files, tags), tag chips on cards, big image previews, hover actions, selection mode for many entries. Two icon buttons with a list in the title row: open at the edge or next to the mouse; one or two panes (also Ctrl+E)." },
  { id: "commander", name: "C. Two panes", place: "A normal window in the center, like KoMandir.", ideas: "KoMandir layout with the Rememory editor: collections with counts, compact rows, full entry on the right, edit text (F4), note, groups, Paste as (case changes)." },
  { id: "strip", name: "D. Bottom strip", place: "A wide strip above the taskbar, next to the Haribol panel.", ideas: "Dock layout: big cards in one row with a color line by type, Left and Right keys, mouse wheel scrolls sideways, filters by collection and type in one bar." },
];
