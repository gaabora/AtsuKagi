// Range field values, as SettingsPage.js keeps the slider and its number box in step.

/** Decimal places of a step: 0.05 has 2, 1 has 0. */
export function stepDecimals(step: number): number {
  const text = `${step}`;
  if (text.includes("e-")) return Number(text.split("e-")[1]) || 0;
  return text.includes(".") ? text.split(".")[1].length : 0;
}

/** Clamps to min and max and snaps to the nearest step from min. Returns null for text that is not a number. */
export function snapRangeValue(value: unknown, min: number, max: number | undefined, step: number): number | null {
  const text = `${value ?? ""}`.trim();
  const number = Number(text);
  if (!text || !Number.isFinite(number)) return null;
  const size = step > 0 ? step : 1;
  let snapped = min + Math.round((number - min) / size) * size;
  if (snapped < min) snapped = min;
  if (max !== undefined && snapped > max) snapped = max;
  return Number(snapped.toFixed(stepDecimals(size)));
}

/** The value as the number box shows it, with the decimals of the step. */
export function formatRangeValue(value: number, step: number): string {
  return value.toFixed(stepDecimals(step > 0 ? step : 1));
}
