// Small DOM helpers shared by the variants.

/** Keeps the selected entry visible after a keyboard move. */
export function scrollToClip(root: HTMLElement | undefined, id: string | undefined): void {
  if (!root || !id) return;
  root.querySelector<HTMLElement>(`[data-clip-id="${CSS.escape(id)}"]`)?.scrollIntoView({ block: "nearest", inline: "nearest" });
}

export interface MenuState { clipId: string; left: number; top: number; anchor?: HTMLElement | null }

export function menuAtPointer(clipId: string, event: MouseEvent): MenuState {
  return { clipId, left: event.clientX, top: event.clientY };
}

/** The menu key opens the menu under the selected entry. */
export function menuAtClip(root: HTMLElement | undefined, clipId: string | undefined): MenuState | null {
  const element = clipId ? root?.querySelector<HTMLElement>(`[data-clip-id="${CSS.escape(clipId)}"]`) : null;
  if (!element || !clipId) return null;
  const box = element.getBoundingClientRect();
  return { clipId, left: box.left + 24, top: box.top + Math.min(box.height, 40), anchor: null };
}
