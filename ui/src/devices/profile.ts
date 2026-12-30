// The profile of one input as the page edits it: fields (which bits of a report are a button or a value) and axis rules (how a position becomes steps or presses).
import type { Gesture } from "./types";
// The core checks each change (CheckProfile, native/core/src/device_profile.rs). This file only makes new rules and words.

export type FieldKind = "button" | "relative" | "absolute";
export interface ProfileField { id: string; label: string; kind: FieldKind; reportId: number; offset: number; bits: number; signed: number; pressed: number; guardByte: number; guardValue: number; positiveCode: number | ""; negativeCode: number | "" }
export interface ProfileAxis { id: string; label: string; source: string; mode: "steps" | "threshold"; step: number; center: number; deadZone: number; hysteresis: number; wrap: number }
export interface DeviceProfile { fields: ProfileField[]; axes: ProfileAxis[]; match?: string }
/** One bit of the reports that changed with the button in all four samples. */
export interface ButtonCandidate { reportId: number; offset: number; pressed: number }

export const emptyProfile = (): DeviceProfile => ({ fields: [], axes: [] });

/** The first free ControlN. Fields and axis rules share their names. */
export function newRuleId(profile: DeviceProfile): string {
  const used = new Set([...profile.fields, ...profile.axes].map(rule => rule.id));
  let number = 1;
  while (used.has(`Control${number}`)) number += 1;
  return `Control${number}`;
}

export function newField(profile: DeviceProfile, reportId: number, candidate?: ButtonCandidate): ProfileField {
  const id = candidate ? `LearnedR${candidate.reportId}B${candidate.offset}` : newRuleId(profile);
  return { id, label: candidate ? `Button ${profile.fields.length + 1}` : "", kind: "button", reportId: candidate?.reportId ?? reportId, offset: candidate?.offset ?? 8, bits: 1, signed: 0, pressed: candidate?.pressed ?? 1, guardByte: -1, guardValue: 0, positiveCode: "", negativeCode: "" };
}

export function newAxis(profile: DeviceProfile, source: string): ProfileAxis {
  return { id: newRuleId(profile), label: "", source, mode: "steps", step: 1, center: 0, deadZone: 0, hysteresis: 0, wrap: 0 };
}

/** A field of the profile that already reads this bit. */
export function fieldAt(profile: DeviceProfile, candidate: ButtonCandidate): ProfileField | undefined {
  return profile.fields.find(field => field.reportId === candidate.reportId && candidate.offset >= field.offset && candidate.offset < field.offset + field.bits);
}

/** What an axis rule can read: the axis that moved last, the absolute fields of the profile, and the saved source. */
export function axisSources(profile: DeviceProfile, live: { axis: string; axisLabel: string } | undefined, saved = ""): { value: string; label: string }[] {
  const sources = new Map<string, string>();
  if (live?.axis) sources.set(live.axis, live.axisLabel || live.axis);
  for (const field of profile.fields) if (field.kind === "absolute") sources.set(`Custom.${field.id}`, field.label);
  if (saved && !sources.has(saved)) sources.set(saved, saved);
  return [...sources].map(([value, label]) => ({ value, label }));
}

/** The place of a bit in words. Byte 0 is the number of the report. */
/** A key combination or a media key: the controls that a device can keep for Haribol. */
/** press, hold or double of a single button. Undefined for a wheel and for a combination. */
export const gestureOf = (key: string): Gesture | undefined => /^[^+]+\.(press|hold|double)$/.exec(key)?.[1] as Gesture | undefined;

export const canBeOwn = (key: string): boolean => key.startsWith("Custom.Chord_") || /^HID\.R\w+\.P000C\./.test(key);

export const bitPlace = (offset: number) => `byte ${Math.floor(offset / 8)}, bit ${offset % 8}`;

export function ruleWords(rule: ProfileField | ProfileAxis): string {
  if ("mode" in rule) return rule.mode === "steps" ? `a step for each ${rule.step}` : `a press away from ${rule.center}`;
  return `${rule.kind === "absolute" ? "position" : rule.kind === "relative" ? "wheel" : "button"}, ${bitPlace(rule.offset)}${rule.bits > 1 ? `, ${rule.bits} bits` : ""}`;
}
