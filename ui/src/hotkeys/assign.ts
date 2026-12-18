// Opens the recorder or the remove confirmation for hotkey fields and plugin actions.
// Removal changes the host first; the field or assignment is cleared only after success.
import type { SettingsStore } from "../settings/store.svelte";
import type { FieldDescriptor, PluginAction } from "../settings/types";
import { humanizeHotkey } from "../settings/hotkeys";
import { confirmation } from "../overlays/confirm.svelte";
import type { HotkeyRecorderModel } from "./recorder.svelte";

export interface FieldTarget { scope: "general" | "plugin"; pluginId?: string; field: FieldDescriptor }

function saveField(store: SettingsStore, target: FieldTarget, value: string) {
  return target.scope === "general" ? store.saveGeneralFieldResult(target.field, value) : store.savePluginFieldResult(target.pluginId ?? "", target.field, value);
}

function fieldLabel(target: FieldTarget): string {
  return `${target.field.label || target.field.key}`;
}

export function askRemoveFieldHotkey(store: SettingsStore, target: FieldTarget, trigger: HTMLElement | null, after?: () => void): void {
  const raw = `${target.field.value ?? ""}`.trim();
  if (!raw) return;
  confirmation.ask({
    label: "Remove hotkey?",
    message: `Remove ${humanizeHotkey(raw)} from ${fieldLabel(target)}?`,
    confirmLabel: "Remove hotkey",
    trigger,
    run: () => saveField(store, target, ""),
    done: after,
  });
}

export function openFieldRecorder(store: SettingsStore, recorder: HotkeyRecorderModel, target: FieldTarget, trigger: HTMLElement | null): void {
  recorder.open({
    title: `Assign ${fieldLabel(target)}`,
    hotkey: `${target.field.value ?? ""}`,
    defaultHotkey: `${target.field.default ?? ""}`,
    trigger,
    save: hotkey => saveField(store, target, hotkey),
    remove: removeTrigger => askRemoveFieldHotkey(store, target, removeTrigger, () => recorder.close()),
  });
}

export function askRemoveActionHotkey(store: SettingsStore, action: PluginAction, hotkey: string, trigger: HTMLElement | null, after?: () => void): void {
  if (!hotkey) return;
  confirmation.ask({
    label: "Remove hotkey?",
    message: `Remove ${humanizeHotkey(hotkey)} from ${action.label || action.action}?`,
    confirmLabel: "Remove hotkey",
    trigger,
    run: () => store.removeHotkey(hotkey),
    done: after,
  });
}

/** hotkey is the assignment to change, or "" for a new one. */
export function openActionRecorder(store: SettingsStore, recorder: HotkeyRecorderModel, action: PluginAction, hotkey: string, trigger: HTMLElement | null): void {
  const name = `${action.action ?? ""}`.trim();
  recorder.open({
    title: `Assign ${action.label || name}`,
    hotkey,
    defaultHotkey: store.defaultHotkeyForAction(name),
    trigger,
    action: { name, handler: (hotkey && store.handlerForHotkey(hotkey)) || name, choices: action.firstArgChoices ?? [], help: `${action.description ?? ""}` },
    save: (next, allowRisky, handler) => store.applyActionHotkey(name, next, hotkey, allowRisky, handler || name),
    remove: hotkey ? removeTrigger => askRemoveActionHotkey(store, action, hotkey, removeTrigger, () => recorder.close()) : undefined,
  });
}
