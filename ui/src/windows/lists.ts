// Shared window lists ([BLOCKLISTS]). The rules of includes/WindowLists.ahk that the page needs; the host has the final check.
import { readAction, valueOf, type ActionLookup } from "../actions/actionForm";
import type { HotkeyEntry, WindowExclusions, WindowList } from "../settings/types";

/** Whether an action text names the list, also in a nested action: SkipIfBlocklisted(name, ...). */
function actionUsesList(text: string, name: string, lookup: ActionLookup): boolean {
  const read = readAction(text, lookup);
  return !!read && read.params.some(param => param.key === "blocklistName" ? valueOf(read, param) === name : param.type === "action" && actionUsesList(valueOf(read, param), name, lookup));
}

/** The hotkeys that use a list: off lists the ones that are off in its windows, inAction the ones whose action names it. */
export function listUsers(name: string, entries: readonly HotkeyEntry[], lookup: ActionLookup): { off: string[]; inAction: string[] } {
  return {
    off: entries.filter(entry => entry.exclusions?.lists.includes(name)).map(entry => entry.hotKey),
    inAction: entries.filter(entry => actionUsesList(entry.action, name, lookup)).map(entry => entry.hotKey),
  };
}

/** Why a list cannot have this name, or "". */
export function listNameProblem(name: string, oldName: string, lists: readonly WindowList[]): string {
  const text = name.trim();
  if (!text) return "Type a name for the list.";
  if (text.length > 60 || !/^[\p{L}\p{N}_][\p{L}\p{N}_ .-]*$/u.test(text)) return "A list name can have letters, digits, spaces, dots, - and _, up to 60 characters.";
  const known = lists.find(list => list.name !== oldName && list.name.toLowerCase() === text.toLowerCase());
  if (known?.builtIn) return "A built-in list has this name. Choose another name.";
  return known ? `There is already a list with the name ${known.name}.` : "";
}

/** The exclusions with another name of the list; "" takes the list out. */
export function renameList(value: WindowExclusions, oldName: string, newName: string): WindowExclusions {
  return { ...value, lists: value.lists.flatMap(name => name !== oldName ? [name] : newName ? [newName] : []) };
}
