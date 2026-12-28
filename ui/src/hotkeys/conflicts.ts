// Finds another command that already uses a hotkey, so the recorder can warn before saving.
// The host still has the final check (AKApp compares virtual key codes); this one compares AHK text.
import { actionArgumentsOf, actionNameOf } from "../settings/actionText";
import { parseHotkey, physicalKeyName } from "../settings/hotkeys";
import { fieldControl } from "../settings/keyFields";
import type { FieldDescriptor, HotkeyEntry, SettingsPageDescriptor } from "../settings/types";

export interface FieldTarget { scope: "general" | "plugin"; pluginId?: string; field: FieldDescriptor }

/** Where a hotkey is assigned: an action entry (hotkey list) or a hotkey field of a settings page. */
export interface HotkeyOwner { label: string; hotkey: string; field?: FieldTarget }

/** The assignment that is edited now. It does not count as a conflict. */
export interface HotkeySelf { hotkey?: string; field?: FieldDescriptor }

export interface HotkeySources { entries: readonly HotkeyEntry[]; generalPage?: SettingsPageDescriptor; pluginPages: readonly SettingsPageDescriptor[] }

const KEY_ALIASES: Record<string, string> = { escape: "esc", del: "delete", ins: "insert", pageup: "pgup", pagedown: "pgdn", return: "enter" };

// The same key in every layout counts as one: "у", "e" and "vk45" are the E key.
const keyName = (key: string) => { const lower = physicalKeyName(key).toLowerCase(); return KEY_ALIASES[lower] ?? lower; };

/** Text that is the same for equal hotkeys: "~*!^w", "^!W" and "!^w" all give "!^|w". Flags *, ~ and $ do not count. */
export function hotkeyIdentity(hotkey: string): string {
  const parsed = parseHotkey(hotkey);
  if (!parsed.key && !parsed.modifiers.length) return "";
  const prefix = parsed.prefixKey ? `${keyName(parsed.prefixKey)} & ` : "";
  return `${[...parsed.modifiers].sort().join("")}|${prefix}${keyName(parsed.key)}`;
}

function actionLabel(handler: string, pages: readonly SettingsPageDescriptor[]): string {
  const name = actionNameOf(handler);
  const argument = actionArgumentsOf(handler);
  for (const page of pages) {
    const action = (page.actions ?? []).find(entry => entry.action === name);
    if (action) return `${page.title || page.id}: ${action.label || action.action}${argument ? ` (${argument})` : ""}`;
  }
  return handler;
}

function hotkeyFields(page: SettingsPageDescriptor | undefined): FieldDescriptor[] {
  return (page?.sections ?? []).flatMap(section => section.fields ?? []).filter(field => fieldControl(field) === "hotkey" && `${field.value ?? ""}`.trim());
}

/** The first other assignment of the same hotkey, or null. */
export function findHotkeyOwner(sources: HotkeySources, hotkey: string, self: HotkeySelf = {}): HotkeyOwner | null {
  const wanted = hotkeyIdentity(hotkey);
  if (!wanted) return null;
  const ownHotkey = `${self.hotkey ?? ""}`.trim();
  for (const entry of sources.entries) {
    const raw = `${entry.hotKey ?? ""}`.trim();
    if (raw && raw !== ownHotkey && hotkeyIdentity(raw) === wanted) return { label: actionLabel(`${entry.action ?? ""}`.trim(), [...(sources.generalPage ? [sources.generalPage] : []), ...sources.pluginPages]), hotkey: raw };
  }
  const pages: { scope: "general" | "plugin"; page?: SettingsPageDescriptor }[] = [{ scope: "general", page: sources.generalPage }, ...sources.pluginPages.map(page => ({ scope: "plugin" as const, page }))];
  for (const { scope, page } of pages) {
    for (const field of hotkeyFields(page)) {
      const raw = `${field.value ?? ""}`.trim();
      if (field === self.field || hotkeyIdentity(raw) !== wanted) continue;
      const pageTitle = scope === "general" ? page?.title || "General" : page?.title || page?.id;
      return { label: `${pageTitle}: ${field.label || field.key}`, hotkey: raw, field: { scope, pluginId: scope === "plugin" ? page?.id : undefined, field } };
    }
  }
  return null;
}
