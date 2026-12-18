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

class ConfirmState {
  current = $state<OpenConfirm | null>(null);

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
