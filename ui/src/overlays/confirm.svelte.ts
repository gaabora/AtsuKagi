// One confirmation at a time, shown by ConfirmLayer next to the control that asked for it.
// The action runs on confirm; a failed result keeps the confirmation open with its error.
import type { SaveResult } from "../settings/store.svelte";

export interface ConfirmRequest {
  label: string;
  message: string;
  confirmLabel: string;
  cancelLabel?: string;
  trigger: HTMLElement | null;
  run(): Promise<SaveResult> | SaveResult;
  /** Called after a successful action, when the confirmation has closed. */
  done?(): void;
  /** Called when the confirmation closes without the action. */
  cancelled?(): void;
}

interface OpenConfirm extends ConfirmRequest { left: number; top: number; pending: boolean; error: string }

/** The answer to an unsaved changes prompt. */
export type LeaveChoice = "save" | "discard" | "cancel";

/** An unsaved changes prompt with Save, Discard and Cancel, as in KoMandir. save returns true when the changes were saved. */
export interface LeaveRequest { label: string; message: string; trigger: HTMLElement | null; save(): Promise<boolean> }
interface OpenLeave extends LeaveRequest { id: number; pending: boolean; resolve(choice: LeaveChoice): void }

class ConfirmState {
  current = $state<OpenConfirm | null>(null);
  leave = $state<OpenLeave | null>(null);
  private leaveCount = 0;

  /** Asks what to do with unsaved changes. Resolves "save" only after save() succeeded; a failed save keeps the prompt closed and returns "cancel", so the user sees the errors. */
  chooseLeave(request: LeaveRequest): Promise<LeaveChoice> {
    this.leave?.resolve("cancel");
    return new Promise(resolve => {
      const id = ++this.leaveCount;
      this.leave = { ...request, id, pending: false, resolve: choice => { if (this.leave?.id === id) this.leave = null; resolve(choice); } };
    });
  }

  async answerLeave(choice: LeaveChoice): Promise<void> {
    const open = this.leave;
    if (!open || open.pending) return;
    if (choice !== "save") { open.resolve(choice); return; }
    open.pending = true;
    let saved = false;
    try { saved = await open.save(); } catch { saved = false; }
    open.pending = false;
    open.resolve(saved ? "save" : "cancel");
  }

  ask(request: ConfirmRequest): void {
    const replaced = this.current;
    if (replaced && !replaced.pending) { this.current = null; replaced.cancelled?.(); }
    const rect = request.trigger?.getBoundingClientRect();
    this.current = { ...request, left: rect ? Math.max(8, Math.min(rect.left, window.innerWidth - 328)) : 40, top: rect ? rect.bottom + 6 : 40, pending: false, error: "" };
  }

  /** A yes or no question with no host call. Resolves true on confirm and false on cancel. */
  decide(request: Omit<ConfirmRequest, "run" | "done" | "cancelled">): Promise<boolean> {
    return new Promise(resolve => this.ask({ ...request, run: () => ({ ok: true }), done: () => resolve(true), cancelled: () => resolve(false) }));
  }

  async confirm(): Promise<void> {
    const open = this.current;
    if (!open || open.pending) return;
    open.pending = true;
    open.error = "";
    let result: SaveResult;
    try {
      result = await open.run();
    } catch (error) {
      result = { ok: false, error: (error as Error).message };
    }
    if (this.current !== open) return;
    open.pending = false;
    if (!result?.ok) {
      open.error = result?.error || "The change was not saved. Try again.";
      return;
    }
    this.current = null;
    open.done?.();
  }

  close(): void {
    const open = this.current;
    if (!open || open.pending) return;
    this.current = null;
    open.cancelled?.();
  }
}

export const confirmation = new ConfirmState();
