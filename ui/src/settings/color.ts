// AHK color values can be "0xRRGGBB", "#RRGGBB" or "RRGGBB". ColorPicker uses "#rrggbb".
// A saved value keeps the prefix style of the current value, so the host reads the same format.

const HEX_DIGITS = /^[0-9a-f]{6}$/i;

function digits(value: string): string | null {
  const text = value.trim().replace(/^(0x|#)/i, "");
  return HEX_DIGITS.test(text) ? text.toUpperCase() : null;
}

/** Returns "#RRGGBB" for the picker, or null when the value is empty or not a color. */
export function toCssColor(value: unknown): string | null {
  const hex = digits(`${value ?? ""}`);
  return hex ? `#${hex}` : null;
}

/** Converts a picker color back to the format of the stored value or, when it is empty, of the default value. */
export function toStoredColor(cssColor: string, currentValue: unknown, defaultValue: unknown): string {
  const hex = digits(cssColor) ?? "000000";
  const sample = `${currentValue ?? ""}`.trim() || `${defaultValue ?? ""}`.trim();
  if (/^0x/i.test(sample)) return `0x${hex}`;
  if (sample.startsWith("#")) return `#${hex}`;
  return hex;
}
