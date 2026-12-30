// The General setting Motion: "auto" (the default) follows the animation setting of Windows, "on" and "off" do not.
// Without motion the page has the class "still" on <html>, and styles.css gives every fade and slide no length. A delay is not motion and stays.

const systemQuery = "(prefers-reduced-motion: reduce)";

/** True when the page shows a change at once. `isSystemCalm`: Windows asks for less motion. */
export function isStill(setting: unknown, isSystemCalm: boolean): boolean {
  const mode = String(setting ?? "auto").trim().toLowerCase();
  return mode === "off" || mode !== "on" && isSystemCalm;
}

/** Puts the setting on the page. */
export function applyMotion(setting: unknown): void {
  document.documentElement.classList.toggle("still", isStill(setting, matchMedia(systemQuery).matches));
}

/** Calls `update` when the animation setting of Windows changes. Returns the function that ends it. */
export function watchSystemMotion(update: () => void): () => void {
  const query = matchMedia(systemQuery);
  query.addEventListener("change", update);
  return () => query.removeEventListener("change", update);
}
