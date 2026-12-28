// Opens the recorder or the remove confirmation for hotkey fields and plugin actions.
// Removal changes the host first; the field or assignment is cleared only after success.
import type { SettingsStore } from "../settings/store.svelte";
import type { PluginAction } from "../settings/types";
import { humanizeHotkey } from "../settings/hotkeys";
import { fieldControl, keyListOf } from "../settings/keyFields";
import { confirmation } from "../overlays/confirm.svelte";
import { missingParameters } from "../actions/actionForm";
import { actionForKeys } from "./automaticWindow";
import { findHotkeyOwner, type FieldTarget, type HotkeySelf } from "./conflicts";
import type { HotkeyConflict, HotkeyRecorderModel } from "./recorder.svelte";

export type { FieldTarget } from "./conflicts";

function saveField(store: SettingsStore, target: FieldTarget, value: string) {
  return target.scope === "general" ? store.saveGeneralFieldResult(target.field, value) : store.savePluginFieldResult(target.pluginId ?? "", target.field, value);
}

/** Removes one key of a "keys" field. An empty list is allowed: the plugin then has only its fixed keys. */
export function removeListKey(store: SettingsStore, target: FieldTarget, index: number) {
  return saveField(store, target, keyListOf(target.field.value).filter((_, idx) => idx !== index).join(", "));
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

/** index: for a list of keys, the key to change, or the list length to add one. */
export function openFieldRecorder(store: SettingsStore, recorder: HotkeyRecorderModel, target: FieldTarget, trigger: HTMLElement | null, index = 0): void {
  const control = fieldControl(target.field);
  // Modifier keys only ("!+") and held keys ("LShift") are not hotkeys: no conflicts, and they cannot be empty.
  if (control === "modifiers" || control === "key") {
    recorder.open({ title: `Choose ${fieldLabel(target)}`, hotkey: `${target.field.value ?? ""}`, defaultHotkey: `${target.field.default ?? ""}`, trigger, kind: control, save: value => saveField(store, target, value) });
    return;
  }
  // A list of single keys ("e, f"): the recorder chooses one of them.
  if (control === "keys") {
    const keys = keyListOf(target.field.value);
    const defaults = keyListOf(target.field.default);
    recorder.open({
      title: `${index < keys.length ? "Change" : "Add"} a key of ${fieldLabel(target)}`, hotkey: keys[index] ?? "", defaultHotkey: defaults[index] ?? "", trigger, kind: "key",
      save: async value => {
        if (keys.some((key, idx) => idx !== index && key.toLowerCase() === value.toLowerCase())) return { ok: false, error: `${value} is already in the list. Choose another key.` };
        const next = [...keys];
        next[index] = value;
        return saveField(store, target, next.join(", "));
      },
    });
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

/** Keys for an action that still needs values, so nothing is saved yet. */
export interface StagedHotkey { hotkey: string; handler: string; allowRisky: boolean; takeFrom: string; conflict?: HotkeyConflict }

export interface ActionRecorderOptions {
  /** Keeps the other hotkeys of the action (the Hotkeys page adds one more). */
  addNew?: boolean;
  /** Takes the keys of an action whose required values are empty. Without it the host refuses such an action. */
  stage?(staged: StagedHotkey): void;
  /** Called after the host saved the hotkey. */
  saved?(hotkey: string, handler: string): void;
}

/**
 * The hotkey that enters a hotkey mode: a line of [HOTKEYS] with the action EnterHotkeyMode(mode). hotkey is the line to change, or "" for one more.
 * The action text is fixed, so the recorder asks only for the keys.
 */
export function openModeRecorder(store: SettingsStore, recorder: HotkeyRecorderModel, mode: string, title: string, hotkey: string, trigger: HTMLElement | null): void {
  const action = `EnterHotkeyMode(${mode})`;
  recorder.open({
    title: `Hotkey of the mode ${title}`,
    hotkey,
    defaultHotkey: "",
    trigger,
    canTake: true,
    save: (next, allowRisky, _handler, takeFrom) => store.applyActionHotkey("EnterHotkeyMode", next, hotkey, allowRisky, action, takeFrom, !hotkey),
    remove: hotkey ? removeTrigger => confirmation.ask({ label: "Remove hotkey?", message: `Remove ${humanizeHotkey(hotkey)} from the mode ${title}?`, confirmLabel: "Remove hotkey", trigger: removeTrigger, run: () => store.removeHotkey(hotkey), done: () => recorder.close() }) : undefined,
    findConflict: conflictFinder(store, { hotkey }),
  });
}

/** hotkey is the assignment to change, or "" for a new one. The window of the action follows the keys (automaticWindow.ts). */
export function openActionRecorder(store: SettingsStore, recorder: HotkeyRecorderModel, action: PluginAction, hotkey: string, trigger: HTMLElement | null, options: ActionRecorderOptions = {}): void {
  const name = `${action.action ?? ""}`.trim();
  const handlerFor = (next: string, handler: string) => actionForKeys(handler || name, store.actionLookup, hotkey, next);
  const needsValues = (_: string, handler: string) => !!options.stage && missingParameters(handler || name, store.actionLookup).length > 0;
  recorder.open({
    title: `Assign ${action.label || name}`,
    hotkey,
    defaultHotkey: store.defaultHotkeyForAction(name),
    trigger,
    action: { name, handler: (hotkey && store.handlerForHotkey(hotkey)) || name, choices: action.firstArgChoices ?? [], parameters: (action.params ?? []).map(param => param.key), help: `${action.description ?? ""}` },
    defers: needsValues,
    save: async (next, allowRisky, handler, takeFrom, conflict) => {
      const text = handlerFor(next, handler);
      if (needsValues(next, handler)) {
        options.stage!({ hotkey: next, handler: text, allowRisky, takeFrom: takeFrom ?? "", conflict });
        return { ok: true };
      }
      const result = await store.applyActionHotkey(name, next, hotkey, allowRisky, text, takeFrom, options.addNew);
      if (result.ok) options.saved?.(next, text);
      return result;
    },
    canTake: true,
    remove: hotkey ? removeTrigger => askRemoveActionHotkey(store, action, hotkey, removeTrigger, () => recorder.close()) : undefined,
    findConflict: conflictFinder(store, { hotkey }),
  });
}
