// Shared objects for components below App: the settings store and the hotkey recorder.
import { getContext, setContext } from "svelte";
import type { SettingsStore } from "./settings/store.svelte";
import type { HotkeyRecorderModel } from "./hotkeys/recorder.svelte";

export interface AppContext { store: SettingsStore; recorder: HotkeyRecorderModel }

const key = Symbol("haribol-settings");

export function provideAppContext(context: AppContext): void { setContext(key, context); }

export function useAppContext(): AppContext {
  const context = getContext<AppContext | undefined>(key);
  if (!context) throw new Error("The settings context is missing. Mount components inside App.");
  return context;
}
