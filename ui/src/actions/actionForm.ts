// The form model of an action. The action text is the only state: each function reads it, changes one part and writes it back.
// Rules follow includes/ActionFormat.ahk (Bind, Write, Quote), which has the final check. This file knows no hotkeys.
import { actionArgumentsOf, quoteValue, readArgument, splitArguments } from "../settings/actionText";
import { fieldUnit } from "../settings/fieldText";
import { humanizeKeyName, humanizeLabel } from "../settings/hotkeys";
import type { FieldDescriptor, ParameterProblem, PluginAction, SettingsPageDescriptor } from "../settings/types";

export type WindowChoice = "active" | "cursor";
export type ActionLookup = (name: string) => PluginAction | undefined;

/** One action that the user can choose. group is the page it comes from. */
export interface CatalogAction { action: PluginAction; group: string; key: string; label: string }

/** Every action once: General first, then the plugins in the given order. */
export function actionCatalog(generalPage: SettingsPageDescriptor | undefined, pluginPages: readonly SettingsPageDescriptor[]): CatalogAction[] {
  const list = new Map<string, CatalogAction>();
  for (const page of [{ title: "General", actions: generalPage?.actions ?? [] }, ...pluginPages.map(entry => ({ title: entry.title || entry.id, actions: entry.actions ?? [] }))]) {
    for (const action of page.actions) {
      const key = `${action.action ?? ""}`.trim();
      if (key && !list.has(key)) list.set(key, { action, group: page.title, key, label: action.label || humanizeLabel(key) });
    }
  }
  return [...list.values()];
}

export function catalogLookup(catalog: readonly CatalogAction[]): ActionLookup {
  const byName = new Map(catalog.map(item => [item.key, item.action]));
  return name => byName.get(name);
}

/** The parameters of an action. An action that has only a command list gets one field for it. */
export function actionParams(action: PluginAction): FieldDescriptor[] {
  if (action.params?.length || !action.firstArgChoices?.length) return action.params ?? [];
  return [{ key: "", label: "Command", type: "string", control: "select", options: action.firstArgChoices.map(choice => ({ value: choice, label: choice })), validation: { required: true } }];
}

const isFreeText = (param: FieldDescriptor) => ["string", "key", "layout", "action"].includes(param.type ?? "string");
const isTrue = (value: unknown) => /^(true|1)$/i.test(`${value}`);
const hasDefault = (param: FieldDescriptor) => param.default !== undefined;
const isDefault = (param: FieldDescriptor, value: string) => hasDefault(param) && (param.type === "boolean" ? isTrue(value) === isTrue(param.default) : value === `${param.default}`);

/** values holds the written values by parameter. A parameter without one has its default. */
export interface ReadAction { action: PluginAction; params: FieldDescriptor[]; values: Map<string, string> }

/** Reads an action for the form. Returns null when the form cannot show all of the text: an unknown action, too many values, unknown or repeated names. */
export function readAction(text: string, lookup: ActionLookup): ReadAction | null {
  const name = /^\s*(\w+)\s*(?:\([\s\S]*\))?\s*$/.exec(text)?.[1];
  const action = name ? lookup(name) : undefined;
  if (!action) return null;
  const params = actionParams(action);
  const names = params.map(param => param.key).filter(Boolean);
  const values = new Map<string, string>();
  let hasNames = false;
  for (const [idx, argument] of splitArguments(actionArgumentsOf(text)).entries()) {
    const read = readArgument(argument, names);
    const raw = read.name ? argument.replace(/^\w+\s*=\s*/, "") : argument;
    hasNames ||= !!read.name;
    if (!raw) continue;
    const param = read.name ? params.find(entry => entry.key === read.name) : hasNames ? undefined : params[idx];
    if (!param || values.has(param.key) || !read.name && !isFreeText(param) && /^\w+\s*=/.test(argument)) return null;
    values.set(param.key, read.value);
  }
  return { action, params, values };
}

/** A nested action stays readable without quotes when its parentheses close correctly. */
const quoteAction = (value: string) => /^\w+(?:\([\s\S]*\))?$/.test(value) && splitArguments(`${value},x`).length === 2 ? value : quoteValue(value);

/** Writes an action with the names of its values. Default values are left out, and so is an empty value where empty means "no value". */
export function writeAction(action: PluginAction, values: ReadonlyMap<string, string>): string {
  const parts = actionParams(action).flatMap(param => {
    const value = values.get(param.key);
    if (value === undefined || isDefault(param, value) || value === "" && (!hasDefault(param) || !isFreeText(param))) return [];
    const written = param.type === "action" ? quoteAction(value) : quoteValue(value);
    return [param.key ? `${param.key}=${written}` : written];
  });
  return `${action.action}(${parts.join(", ")})`;
}

/** One spelling for texts that mean the same, to see whether an edit changed something. */
export function canonicalAction(text: string, lookup: ActionLookup): string {
  const read = readAction(text, lookup);
  return read ? writeAction(read.action, read.values) : text.trim();
}

/** The text with another value of one parameter.undefined is the default value. */
export function withValue(text: string, lookup: ActionLookup, key: string, value: string | undefined): string {
  const read = readAction(text, lookup);
  if (!read) return text;
  const values = new Map(read.values);
  if (value === undefined) values.delete(key);
  else values.set(key, value);
  return writeAction(read.action, values);
}

/** The value of a parameter: the written one, else the default. */
export const valueOf = (read: ReadAction, param: FieldDescriptor) => read.values.get(param.key) ?? `${param.default ?? ""}`;

/** A newly chosen action. It has its default values and the given window. */
export function newActionText(name: string, lookup: ActionLookup, window: WindowChoice): string {
  const action = lookup(name);
  if (!action) return `${name}()`;
  return writeAction(action, new Map(actionParams(action).filter(param => param.type === "window").map(param => [param.key, window])));
}

/** Changes the window from one choice to the other, also in nested actions. A window that is not "from" stays, and so does a text that the form cannot read. */
export function switchWindow(text: string, lookup: ActionLookup, from: WindowChoice, to: WindowChoice): string {
  const read = from === to ? null : readAction(text, lookup);
  if (!read) return text;
  const values = new Map(read.values);
  let changed = false;
  for (const param of read.params) {
    const value = valueOf(read, param);
    const next = param.type === "window" ? (value === from ? to : value) : param.type === "action" ? switchWindow(value, lookup, from, to) : value;
    if (next === value) continue;
    values.set(param.key, next);
    changed = true;
  }
  return changed ? writeAction(read.action, values) : text;
}

/** Required parameters without a value, also in nested actions. path is "outer.inner". */
export function missingParameters(text: string, lookup: ActionLookup): ParameterProblem[] {
  const read = readAction(text, lookup);
  if (!read) return [];
  return read.params.flatMap(param => {
    const value = valueOf(read, param);
    if (!value) return hasDefault(param) ? [] : [{ parameter: param.key, path: param.key, message: `${read.action.action}: ${param.key || "the command"} needs a value.` }];
    return param.type === "action" ? missingParameters(value, lookup).map(problem => ({ parameter: param.key, path: `${param.key}.${problem.path}`, message: problem.message })) : [];
  });
}

/** The problems of one nested action, with the paths of its own parameters. */
export function nestedProblems(problems: readonly ParameterProblem[], key: string): ParameterProblem[] {
  return problems.filter(problem => problem.path.startsWith(`${key}.`)).map(problem => ({ ...problem, path: problem.path.slice(key.length + 1) }));
}

const lowerFirst = (text: string) => /^[A-Z][a-z]/.test(text) ? text[0]!.toLowerCase() + text.slice(1) : text;

function valueWords(param: FieldDescriptor, value: string, lookup: ActionLookup): string {
  if (param.type === "action") {
    const read = readAction(value, lookup);
    if (!read) return value;
    const label = read.action.label || humanizeLabel(read.action.action);
    const details = actionWords(value, lookup);
    return details ? `${label} (${details})` : label;
  }
  if (param.type === "key") return humanizeKeyName(value);
  return param.options?.find(option => `${option.value}`.toLowerCase() === value.toLowerCase())?.label ?? value;
}

/** The values of an action in words: "3 fingers, starts after 4 px". Default values are not listed; showActive also names the active window. */
export function actionWords(text: string, lookup: ActionLookup, showActive = false): string {
  const read = readAction(text, lookup);
  if (!read) return actionArgumentsOf(text);
  return read.params.flatMap(param => {
    const value = valueOf(read, param);
    if (param.type === "window") return value === "cursor" ? ["under the cursor"] : value !== "active" ? [`window ${value}`] : showActive ? ["active window"] : [];
    if (!read.values.has(param.key) || isDefault(param, value)) return [];
    const words = valueWords(param, value, lookup);
    if (param.rowText) return [param.rowText.replace("{}", () => words)];
    const { label, unit } = fieldUnit(param);
    if (param.type === "boolean") return [isTrue(value) ? lowerFirst(label) : `no ${lowerFirst(label)}`];
    if (param.options?.length) return [lowerFirst(words)];
    if (param.type === "integer" || param.type === "number") return [`${lowerFirst(label)} ${words}${unit ? ` ${unit}` : ""}`];
    return [`${lowerFirst(label)}: ${words}`];
  }).join(", ");
}

/** The field that SettingsField shows for a parameter. A default with a name shows as this name, not as a value such as -1. */
export function formField(param: FieldDescriptor, value: string): FieldDescriptor {
  const control = param.type === "window" ? "segmented" : param.type === "key" ? "key" : param.type === "action" ? "text" : param.control;
  const field: FieldDescriptor = { ...param, control, value: param.type === "boolean" ? isTrue(value) : value };
  // The color text box needs a color as its default: it is the first color to choose, and it sets the format.
  if (control === "color" && param.defaultLabel) field.default = "0xAACCFF";
  if (!param.defaultLabel) return field;
  if (control === "select") field.options = [{ value: `${param.default ?? ""}`, label: param.defaultLabel }, ...(param.options ?? [])];
  else if (isDefault(param, value)) field.value = "";
  return field;
}

/** Whether the parameter has a value of its own that Reset can remove. */
export const isChanged = (read: ReadAction, param: FieldDescriptor) => hasDefault(param) && read.values.has(param.key) && !isDefault(param, valueOf(read, param));

/** Actions for the list of an action parameter. For a condition the Is... actions come first. */
export function nestedChoices(catalog: readonly CatalogAction[], param: FieldDescriptor): CatalogAction[] {
  const isCondition = (item: CatalogAction) => /^Is[A-Z]/.test(item.key);
  return param.condition ? [...catalog.filter(isCondition), ...catalog.filter(item => !isCondition(item))] : [...catalog];
}
