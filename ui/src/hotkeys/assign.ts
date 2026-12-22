// Opens the recorder or the remove confirmation for hotkey fields and plugin actions.
// Removal changes the host first; the field or assignment is cleared only after success.
import type { SettingsStore } from "../settings/store.svelte";
import type { PluginAction } from "../settings/types";
import { humanizeHotkey } from "../settings/hotkeys";
import { confirmation } from "../overlays/confirm.svelte";
import { findHotkeyOwner, type FieldTarget, type HotkeySelf } from "./conflicts";
import type { HotkeyConflict, HotkeyRecorderModel } from "./recorder.svelte";

export type { FieldTarget } from "./conflicts";

function saveField(store: SettingsStore, target: FieldTarget, value: string) {
  return target.scope === "general" ? store.saveGeneralFieldResult(target.field, value) : store.savePluginFieldResult(target.pluginId ?? "", target.field, value);
}

/** A field whose value is AHK modifier symbols only, such as "!+" for Alt + Shift. */
export function isModifiersField(field: { control?: string }): boolean {
  return `${field.control ?? ""}`.trim().toLowerCase() === "modifiers";
}

function fieldLabel(target: FieldTarget): string {
  return `${target.field.label || target.field.key}`;
}

/** Finds another assignment of a hotkey. Replace removes it there: a field gets an empty value, an action entry is removed through the host. An action entry can also be taken over in one step (takeFrom). */
function conflictFinder(store: SettingsStore, self: HotkeySelf): (hotkey: string) => HotkeyConflict | null {
  return hotkey => {
    const owner = findHotkeyOwner({ entries: store.hotkeyEntries, generalPage: store.state?.generalPage, pluginPages: store.visiblePluginPages }, hotkey, self);
    if (!owner) return null;
    const field = owner.field;
    return { owner: owner.label, replace: () => field ? saveField(store, field, "") : store.removeHotkey(owner.hotkey), takeFrom: field ? undefined : owner.hotkey };
  };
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
  // A field of modifier keys only ("!+") is not a hotkey: no conflicts, nothing to remove.
  if (isModifiersField(target.field)) {
    recorder.open({ title: `Choose ${fieldLabel(target)}`, hotkey: `${target.field.value ?? ""}`, defaultHotkey: `${target.field.default ?? ""}`, trigger, kind: "modifiers", save: value => saveField(store, target, value) });
    return;
  }
  recorder.open({
    title: `Assign ${fieldLabel(target)}`,
    hotkey: `${target.field.value ?? ""}`,
    defaultHotkey: `${target.field.default ?? ""}`,
    trigger,
    save: hotkey => saveField(store, target, hotkey),
    remove: removeTrigger => askRemoveFieldHotkey(store, target, removeTrigger, () => recorder.close()),
    findConflict: conflictFinder(store, { field: target.field }),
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

/** hotkey is the assignment to change, or "" for a new one. addNew keeps the other hotkeys of the action (the Hotkeys page adds one more). */
export function openActionRecorder(store: SettingsStore, recorder: HotkeyRecorderModel, action: PluginAction, hotkey: string, trigger: HTMLElement | null, addNew = false): void {
  const name = `${action.action ?? ""}`.trim();
  recorder.open({
    title: `Assign ${action.label || name}`,
    hotkey,
    defaultHotkey: store.defaultHotkeyForAction(name),
    trigger,
    action: { name, handler: (hotkey && store.handlerForHotkey(hotkey)) || name, choices: action.firstArgChoices ?? [], help: `${action.description ?? ""}` },
    save: (next, allowRisky, handler, takeFrom) => store.applyActionHotkey(name, next, hotkey, allowRisky, handler || name, takeFrom, addNew),
    canTake: true,
    remove: hotkey ? removeTrigger => askRemoveActionHotkey(store, action, hotkey, removeTrigger, () => recorder.close()) : undefined,
    findConflict: conflictFinder(store, { hotkey }),
  });
}
