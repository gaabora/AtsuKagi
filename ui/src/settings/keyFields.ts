// Key settings that are not hotkeys: modifier keys only, one held key, or a list of single keys.
// A descriptor asks for them with keyKind (the old settings window keeps its control) or with control.

const KEY_KINDS = new Set(["modifiers", "key", "keys"]);

/** The control of a field, lower case. keyKind wins: "modifiers" holds AHK modifier symbols ("!+"), "key" one key ("LShift"), "keys" a list of single keys ("e, f"). */
export function fieldControl(field: { control?: string; keyKind?: string }): string {
  const keyKind = `${field.keyKind ?? ""}`.trim().toLowerCase();
  return KEY_KINDS.has(keyKind) ? keyKind : `${field.control || "text"}`.trim().toLowerCase();
}

/** The keys of a "keys" field: "e, f" gives ["e", "f"]. */
export function keyListOf(value: unknown): string[] {
  return `${value ?? ""}`.split(",").map(key => key.trim()).filter(Boolean);
}
