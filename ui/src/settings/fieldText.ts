// Units and default values of a field as text. SettingsField and the row text of hotkeys use the same words.
import type { FieldDescriptor } from "./types";

/** The label and the unit of a number. "Duration (ms)" gives "Duration" and "ms"; a description such as "In pixels, for..." also gives a unit. */
export function fieldUnit(field: Pick<FieldDescriptor, "key" | "label" | "description">): { label: string; unit?: string } {
  const full = `${field.label || field.key}`;
  // A unit at the end of a label, such as "Duration (ms)", moves into the number control after the number: "2500 ms".
  const inLabel = /^(.*\S)\s*\((ms|s|sec|min|px|%|percent|dB|Hz)\)$/i.exec(full);
  if (inLabel) return { label: inLabel[1]!, unit: inLabel[2]!.replace(/^percent$/i, "%") };
  // With no unit in the label, a description that starts with the unit ("Milliseconds to hold...", "In pixels, for...") gives it.
  const words = `${field.label ?? ""}\n${field.description ?? ""}`;
  const unit = /(^|\n)milliseconds\b|\bin milliseconds\b/i.test(words) ? "ms" : /(^|\n)pixels\b|\bin pixels\b/i.test(words) ? "px" : /\bin points\b/i.test(words) ? "pt" : undefined;
  return { label: unit ? full.replace(/\s+in (milliseconds|pixels)$/i, "") : full, unit };
}

/** The default value in words, for the reset button. */
export function defaultText(field: FieldDescriptor): string {
  const value = `${field.default ?? ""}`;
  const option = field.options?.find(entry => `${entry.value}` === value);
  const unit = ["number", "range"].includes(`${field.control}`) ? fieldUnit(field).unit : undefined;
  return field.defaultLabel || option?.label || (value ? `${value}${unit ? ` ${unit}` : ""}` : "empty");
}
