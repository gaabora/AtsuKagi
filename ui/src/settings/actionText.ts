// Text of a saved action, such as "EnterGestureMode(fingers=1)" or "IfThenElse(IsMouseOverWindowTitlebar, MinimizeWindow(window=cursor), GoToPrevDesktop)".
// It follows includes/ActionFormat.ahk, which owns the format and has the final check.

const QUOTED = /\s*(?:\w+\s*=\s*)?"(?:[^"]|"")*"(?=\s*(?:[,)]|$))/y;

/** Name of the action function in an action text: "Navigate(north, q)" gives "Navigate". */
export function actionNameOf(actionText: string): string {
  const text = `${actionText ?? ""}`.trim();
  const idx = text.indexOf("(");
  return (idx === -1 ? text : text.slice(0, idx)).trim();
}

/** The text between the outer parentheses: "Navigate(north, q)" gives "north, q". */
export function actionArgumentsOf(actionText: string): string {
  return /^\w+\s*\(([\s\S]*)\)$/.exec(`${actionText ?? ""}`.trim())?.[1]?.trim() ?? "";
}

/** Splits values by commas outside parentheses and quoted values. Skipped values stay as "". */
export function splitArguments(argumentsText: string): string[] {
  const parts: string[] = [];
  let depth = 0;
  let start = 0;
  let position = 0;
  let atValueStart = true;
  while (position < argumentsText.length) {
    QUOTED.lastIndex = position;
    const quoted = atValueStart ? QUOTED.exec(argumentsText) : null;
    if (quoted) { position += quoted[0].length; atValueStart = false; continue; }
    const character = argumentsText[position]!;
    if (character === "(") depth += 1;
    else if (character === ")") depth -= 1;
    else if (character === "," && depth === 0) { parts.push(argumentsText.slice(start, position).trim()); start = position + 1; }
    atValueStart = character === "(" || character === ",";
    position += 1;
  }
  if (parts.length || argumentsText.trim()) parts.push(argumentsText.slice(start).trim());
  return parts;
}

/** The parameter name and the value of one argument. "name=" counts only for the known names; a value in quotes loses them. */
export function readArgument(argument: string, parameterNames: readonly string[]): { name: string; value: string } {
  const named = /^(\w+)\s*=\s*([\s\S]*)$/.exec(argument);
  const name = named ? parameterNames.find(entry => entry.toLowerCase() === named[1]!.toLowerCase()) ?? "" : "";
  const value = name ? named![2]! : argument;
  return { name, value: /^"(?:[^"]|"")*"$/.test(value) ? value.slice(1, -1).replaceAll('""', '"') : value };
}

/** A text value as it is written in an action: quoted when it has a comma, parenthesis, quote, equals sign or outer spaces. */
export const quoteValue = (value: string) => value === "" || /[,()"=]|^\s|\s$/.test(value) ? `"${value.replaceAll('"', '""')}"` : value;
