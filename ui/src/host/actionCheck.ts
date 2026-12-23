// The action check of the browser preview. The app uses includes/ActionFormat.ahk; this copy only lets the examples answer in the same shape.
import { catalogLookup, missingParameters, readAction, valueOf, type ActionLookup, type CatalogAction } from "../actions/actionForm";
import type { ParameterProblem } from "../settings/types";

export function exampleActionProblems(text: string, catalog: readonly CatalogAction[]): ParameterProblem[] {
  return check(text.trim(), catalogLookup(catalog));
}

function check(text: string, lookup: ActionLookup): ParameterProblem[] {
  const whole = (message: string) => [{ parameter: "", path: "", message }];
  if (!text) return whole("Action cannot be empty");
  const name = /^\w+/.exec(text)?.[0] ?? "";
  if (!lookup(name)) return whole(`Unknown action: ${name || text}`);
  const read = readAction(text, lookup);
  if (!read) return whole(`${name}: the values cannot be read. Check the names, the commas and the quotes.`);
  const problems = missingParameters(text, lookup).filter(problem => !problem.path.includes("."));
  for (const param of read.params) {
    const value = valueOf(read, param);
    const add = (message: string) => problems.push({ parameter: param.key, path: param.key, message: `${name}: ${param.key} ${message}, not "${value}".` });
    if (!value || value === `${param.default}`) continue;
    if (param.type === "action") problems.push(...check(value, lookup).map(problem => ({ parameter: param.key, path: problem.path ? `${param.key}.${problem.path}` : param.key, message: `${name}: ${param.key}: ${problem.message}` })));
    else if (param.type === "integer" && !/^[+-]?\d+$/.test(value)) add("must be a whole number");
    else if (param.validation?.min !== undefined && Number(value) < param.validation.min) add(`must be at least ${param.validation.min}`);
    else if (param.validation?.max !== undefined && Number(value) > param.validation.max) add(`must be at most ${param.validation.max}`);
    else if (param.type !== "layout" && param.type !== "boolean" && param.options?.length && !param.options.some(option => `${option.value}`.toLowerCase() === value.toLowerCase())) add(`must be one of: ${param.options.map(option => option.value).join(", ")}`);
  }
  return problems;
}
