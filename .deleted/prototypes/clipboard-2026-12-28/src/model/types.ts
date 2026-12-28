// Data of one clipboard entry. The host (AHK now, a native app later) owns capture and storage; the view gets plain objects.

export type ClipKind = "text" | "link" | "image" | "file" | "color" | "code";

export interface SourceApp { name: string; color: string }

export interface Clip {
  id: string;
  kind: ClipKind;
  /** Text for text, link, code and color entries. File paths for file entries, one per line. */
  text: string;
  /** Image entries: a data URL of the preview, and the size in pixels. */
  image?: string;
  width?: number;
  height?: number;
  source: SourceApp;
  /** Time of the last copy, in ms. A repeated copy moves the entry to the top and updates this time. */
  copiedAt: number;
  copyCount: number;
  favorite: boolean;
  pinned: boolean;
  /** Ids of groups (EcoPaste) or tags (Rememory). One entry can be in more than one group. */
  groups: string[];
  note?: string;
  /** A password or token: the view masks it until the user asks to show it. */
  sensitive?: boolean;
}

export interface ClipGroup { id: string; name: string; color: string }

export type KindFilter = "all" | ClipKind;
