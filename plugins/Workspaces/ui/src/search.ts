// The results of the search in three groups: open windows, programs, actions of Haribol!. The page finds the windows itself. Only the Rust version finds programs and actions (`settings.finds`); it answers "find" with "found". No DOM here, so tests can run it.
import { findWindows, searchHints, type Cell, type Hint, type Item } from "./model.ts";

/** window: the open window that Enter goes to, or 0. file: empty for an app without a known file. short: its short names. */
export type FoundProgram = { id: number; name: string; file: string; window: number; short: string };
export type FoundAction = { id: number; name: string; keys: string[] };
/** The answer to the query with this number. other: the query in the other keyboard layout, when the query itself finds no program and no action. The page sends only the id of a result back. first: the id of a result whose group comes before the windows, or 0: its short name is the query, or the user chose it often for this query. */
export type Found = { number: number; other: string; first: number; programs: FoundProgram[]; actions: FoundAction[] };
/** key names a result in all lists, so the choice stays when a new list comes. */
export type Result = { key: string } & ({ kind: "window"; item: Item } | { kind: "program"; program: FoundProgram; workspace?: number; folder?: string } | { kind: "action"; action: FoundAction });

/** isWaiting: `found` is still the answer to an older query. Its programs stay until the new answer, so the list does not blink. */
export function resultsOf(items: Item[], cells: Cell[], query: string, found: Found | undefined, isWaiting: boolean): Result[] {
  if (!query.trim()) return [];
  const own = findWindows(items, cells, query);
  const windows = own.length || isWaiting || !found?.other ? own : findWindows(items, cells, found.other);
  const programs = found?.programs ?? [];
  const list = [
    ...windows.map((item): Result => ({ kind: "window", key: `window ${item.id}`, item })),
    ...programs.map((program): Result => ({
      kind: "program", key: `found ${program.id}`, program,
      workspace: items.find(item => item.id === program.window)?.workspace,
      // Only two programs with one name need their folder.
      folder: programs.some(other => other !== program && other.name === program.name) ? program.file.replace(/\\[^\\]*$/, "") : undefined,
    })),
    ...(found?.actions ?? []).map((action): Result => ({ kind: "action", key: `found ${action.id}`, action })),
  ];
  const first = !isWaiting && found?.first ? list.find(result => result.key === `found ${found.first}`)?.kind : undefined;
  return first ? [...list.filter(result => result.kind === first), ...list.filter(result => result.kind !== first)] : list;
}

/** The result above (-1) or below (1) in all groups. After the last one comes the first one. */
export const nextResult = (results: Result[], chosen: Result | undefined, step: number): Result | undefined => results[(results.findIndex(result => result.key === chosen?.key) + step + results.length) % results.length];

/** What the keys do with the chosen result. */
export function hintsOf(chosen: Result | undefined): Hint[] {
  const [choose, open, leave] = searchHints as [Hint, Hint, Hint];
  if (chosen?.kind === "action") return [choose, { key: "Enter", text: "Run" }, leave];
  if (chosen?.kind !== "program") return [choose, open, leave];
  return chosen.workspace ? [choose, { key: "Enter", text: "Go to its window" }, { key: "Shift+Enter", text: "Start a new one" }, leave] : [choose, { key: "Enter", text: "Start" }, leave];
}
