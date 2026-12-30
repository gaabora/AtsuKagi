// Shortcuts such as Ctrl+C on the pages of Haribol (the settings page, the clipboard panel). They must work in every keyboard layout: with a Russian layout event.key is "с" for the key C.

/** Ctrl (or Cmd) without Alt. AltGr of a layout comes as Ctrl+Alt and types a character, so it is no shortcut. */
export const isCommand = (event: Pick<KeyboardEvent, "ctrlKey" | "metaKey" | "altKey">): boolean => (event.ctrlKey || event.metaKey) && !event.altKey;

/** The key of a shortcut in lower case. A letter or a digit comes from the place of the key (event.code), other keys from event.key. */
export function commandKey(event: Pick<KeyboardEvent, "key" | "code">): string {
  const place = /^(?:Key([A-Z])|Digit([0-9]))$/.exec(event.code ?? "");
  return (place ? (place[1] ?? place[2]) : event.key).toLowerCase();
}
