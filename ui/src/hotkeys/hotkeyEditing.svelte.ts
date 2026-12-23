// The open editor of one hotkey: its draft, Save, and the question before changed values are lost. The Hotkeys page and the plugin pages use it with HotkeyEditor.svelte.
import { tick } from "svelte";
import { canonicalAction, missingParameters } from "../actions/actionForm";
import { confirmation } from "../overlays/confirm.svelte";
import { actionNameOf } from "../settings/actionText";
import { humanizeHotkey } from "../settings/hotkeys";
import type { SaveResult, SettingsStore } from "../settings/store.svelte";
import type { ParameterProblem, WindowExclusions } from "../settings/types";
import { noExclusions, sameExclusions } from "../windows/exclusions";
import type { StagedHotkey } from "./assign";

/** staged: new keys whose action still needs values, so nothing is saved yet. Then hotkey is "". */
export interface HotkeyDraft { hotkey: string; original: string; text: string; originalExclusions?: WindowExclusions; exclusions: WindowExclusions; routed?: boolean; problems: ParameterProblem[]; staged?: StagedHotkey }

export interface HotkeyEditingOptions {
  /** The page shows one action, so an edit cannot give the hotkey another one. */
  fixed?: boolean;
  /** Gives the focus to the edit button of a hotkey after the editor closed. "" is new keys that were not saved. */
  focus(hotkey: string): void;
}

export class HotkeyEditing {
  draft = $state.raw<HotkeyDraft | null>(null);
  saving = $state(false);
  node = $state<HTMLElement | null>(null);
  dirty = $derived.by(() => {
    const open = this.draft;
    if (!open) return false;
    return !!open.staged || canonicalAction(open.text, this.store.actionLookup) !== canonicalAction(open.original, this.store.actionLookup) || !sameExclusions(open.exclusions, open.originalExclusions);
  });

  constructor(readonly store: SettingsStore, readonly options: HotkeyEditingOptions) {}

  /** The keys of the draft, also the ones that are not saved yet. */
  get hotkey(): string { return this.draft?.staged?.hotkey ?? this.draft?.hotkey ?? ""; }
  /** The action that the draft started with. */
  get actionName(): string { return actionNameOf(this.draft?.staged?.handler ?? this.draft?.original ?? ""); }
  /** The draft of a saved hotkey, or null when another one or none is open. */
  draftOf(hotkey: string): HotkeyDraft | null { return this.draft && !this.draft.staged && this.draft.hotkey === hotkey ? this.draft : null; }

  start(hotkey: string): void {
    const entry = this.store.hotkeyEntries.find(item => item.hotKey === hotkey);
    if (!entry) return;
    const text = entry.action.trim();
    this.draft = { hotkey, original: text, text, originalExclusions: entry.exclusions, exclusions: entry.exclusions ?? noExclusions(), routed: !!entry.routed, problems: [] };
    void this.show();
  }

  stage(staged: StagedHotkey): void {
    this.draft = { hotkey: "", original: "", text: staged.handler, exclusions: noExclusions(), problems: [], staged };
    void this.show();
  }

  change(part: Partial<HotkeyDraft>): void { if (this.draft) this.draft = { ...this.draft, ...part }; }

  /** Shows the editor and gives it the focus. The recorder first gives the focus back to its button when it closes, so this waits a moment. */
  private async show(): Promise<void> {
    await tick();
    setTimeout(() => {
      this.node?.scrollIntoView({ block: "nearest" });
      this.node?.querySelector<HTMLElement>("button, input, textarea")?.focus({ preventScroll: true });
    }, 60);
  }

  /** Closes the editor without saving. */
  async close(focus = true): Promise<void> {
    const hotkey = this.draft?.hotkey ?? "";
    this.draft = null;
    if (!focus) return;
    await tick();
    this.options.focus(hotkey);
  }

  /** Asks before changed values are lost: Save, Discard or Cancel. Returns true when the editor is closed. */
  async leave(focus = false): Promise<boolean> {
    if (this.saving) return false;
    if (this.draft && this.dirty) {
      const trigger = document.activeElement instanceof HTMLElement ? document.activeElement : null;
      const choice = await confirmation.chooseLeave({ label: "Save changes?", message: `The action of ${humanizeHotkey(this.hotkey)} has changes that are not saved.`, trigger, save: () => this.save() });
      if (choice === "cancel") return false;
    }
    await this.close(focus);
    return true;
  }

  async toggle(hotkey: string): Promise<void> {
    if (this.draftOf(hotkey)) await this.leave(true);
    else if (await this.leave()) this.start(hotkey);
  }

  /** New keys: a hotkey field that has them gives them up only after the host agreed with the action. */
  private async saveStaged(staged: StagedHotkey, text: string, exclusions: WindowExclusions): Promise<SaveResult> {
    if (staged.conflict) {
      const problems = await this.store.checkAction(text);
      if (problems.length) return { ok: false, problems };
      const removed = await staged.conflict.replace();
      if (!removed.ok) return { ok: false, error: `Could not remove ${humanizeHotkey(staged.hotkey)} from ${staged.conflict.owner}: ${removed.error || "the host did not accept the change"}.` };
      this.change({ staged: { ...staged, conflict: undefined } });
    }
    return this.store.applyActionHotkey(actionNameOf(text), staged.hotkey, "", staged.allowRisky, text, staged.takeFrom, true, $state.snapshot(exclusions));
  }

  /** Saves the values with one host call. Problems show at their fields, and the editor stays open. */
  async save(): Promise<boolean> {
    const open = this.draft;
    if (!open || this.saving) return false;
    const text = open.text.trim();
    let result: SaveResult = { ok: true };
    const missing = missingParameters(text, this.store.actionLookup);
    if (this.options.fixed && actionNameOf(text) !== this.actionName) result = { ok: false, error: `This page changes only the values of ${this.actionName}. To give the hotkey another action, use the Hotkeys page.` };
    else if (missing.length) result = { ok: false, problems: missing };
    else if (open.staged || text !== open.original || !sameExclusions(open.exclusions, open.originalExclusions)) {
      this.saving = true;
      result = open.staged ? await this.saveStaged(open.staged, text, open.exclusions) : await this.store.changeHotkeyAction(open.hotkey, text, open.routed ? undefined : $state.snapshot(open.exclusions));
      this.saving = false;
    }
    if (result.ok) return true;
    this.change({ problems: result.problems?.length ? result.problems : [{ parameter: "", path: "", message: result.error || "Could not change the action. Try again." }] });
    await tick();
    this.node?.querySelector<HTMLElement>("[aria-invalid='true']")?.focus();
    return false;
  }

  async saveAndClose(): Promise<void> {
    const hotkey = this.hotkey;
    if (!(await this.save())) return;
    this.draft = null;
    await tick();
    this.options.focus(hotkey);
  }
}
