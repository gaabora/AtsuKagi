// The key of a shortcut in lower case. A letter or a digit comes from the place of the key on the keyboard (`code`), so Ctrl+Z and the tool keys work in every keyboard layout: with a Russian layout the key Z gives the letter "я". Other keys, such as Enter and Delete, come from `key`.
export function shortcutKey(key: string, code: string): string {
  const place = /^(?:Key([A-Z])|Digit([0-9]))$/.exec(code);
  return (place ? (place[1] ?? place[2] ?? key) : key).toLowerCase();
}
