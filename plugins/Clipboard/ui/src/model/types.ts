// Data of one clipboard entry as the page uses it. Haribol! owns capture and storage (ClipboardStore.ahk); host.ts makes these objects from its messages.

export type ClipKind = "text" | "link" | "image" | "file" | "color" | "code";

export interface SourceApp { name: string; /** Path of the program file. The key of its icon. */ program: string }

export interface Clip {
  id: string;
  kind: ClipKind;
  /** Text for text, link, code and color entries. File paths for file entries, one per line. Empty for a secret entry: its text comes only on request. */
  text: string;
  /** Number of characters. For a secret entry the page knows only this. */
  length: number;
  width?: number;
  height?: number;
  source: SourceApp;
  /** Time of the last copy, in ms. A repeated copy moves the entry to the top and updates this time. */
  copiedAt: number;
  copyCount: number;
  favorite: boolean;
  pinned: boolean;
  groups: string[];
  note?: string;
  /** A password, key or card number, or an entry that the user marked. It is in the encrypted file and the page masks it. */
  sensitive: boolean;
  /** Why it is a secret: "password", "token", "key", "card" or "manual". */
  secret: string;
}

export interface ClipGroup { id: string; name: string; color: string }

export type KindFilter = "all" | ClipKind;

export interface PanelSettings { openAt: "edge" | "mouse"; twoPanes: boolean; paused: boolean; keepOpen: boolean; hasPassword: boolean; unlocked: boolean; /** Names of the picture editors in the settings. */ editors: string[] }
