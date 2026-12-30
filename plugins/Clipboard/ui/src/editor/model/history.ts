// The undo history of any value that is never changed in place. Each function gives a new history.

export interface History<Value> { past: readonly Value[]; present: Value; future: readonly Value[] }

export const HISTORY_LIMIT = 200;

export const startHistory = <Value>(present: Value): History<Value> => ({ past: [], present, future: [] });

/** A new step. It removes the steps that an undo took back. The same value is no step. */
export function pushed<Value>(history: History<Value>, next: Value, limit = HISTORY_LIMIT): History<Value> {
  if (next === history.present) return history;
  return { past: [...history.past, history.present].slice(-limit), present: next, future: [] };
}

export function undone<Value>(history: History<Value>): History<Value> {
  if (!history.past.length) return history;
  return { past: history.past.slice(0, -1), present: history.past[history.past.length - 1], future: [history.present, ...history.future] };
}

export function redone<Value>(history: History<Value>): History<Value> {
  if (!history.future.length) return history;
  return { past: [...history.past, history.present], present: history.future[0], future: history.future.slice(1) };
}
