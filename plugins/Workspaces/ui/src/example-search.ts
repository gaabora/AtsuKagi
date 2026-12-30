// For the example page only: invented programs and actions, and a small search in them. The real search with its order is in native/core/src/program_search.rs.
import type { Found } from "./search.ts";

const programs = ["Editor", "Editor", "Mail", "Music player", "Browser", "Terminal", "Calculator", "Picture viewer", "Video cutter", "Блокнот"];
const files = programs.map((name, idx) => `C:\\${idx === 1 ? "Old programs" : "Programs"}\\${name}\\${name.split(" ")[0]}.exe`);
const actions: [string, string[]][] = [["Tile the windows of this workspace", ["Win", "T"]], ["Edit the clipboard", ["Ctrl", "Shift", "V"]], ["Mute the sound", []], ["Minimize all windows", ["Win", "RAlt", "M"]], ["Reload Haribol!", []]];
const english = "qwertyuiop[]asdfghjkl;'zxcvbnm,.", russian = "йцукенгшщзхъфывапролджэячсмитьбю";
const swapped = (text: string) => [...text.toLowerCase()].map(sign => russian[english.indexOf(sign)] ?? english[russian.indexOf(sign)] ?? sign).join("");

export function searchExample(query: string, number: number, windows: { id: number; app: string }[]): Found {
  const search = (text: string) => {
    const words = text.toLowerCase().split(/\s+/).filter(Boolean), fits = (name: string) => words.every(word => name.toLowerCase().includes(word));
    return {
      programs: programs.flatMap((name, idx) => fits(name) ? [{ id: idx + 1, name, file: files[idx]!, window: idx === 1 ? 0 : windows.find(({ app }) => files[idx]!.endsWith(`\\${app}`))?.id ?? 0 }] : []),
      actions: actions.flatMap(([name, keys], idx) => fits(name) ? [{ id: idx + 101, name, keys }] : []),
    };
  };
  const own = search(query), isEmpty = !own.programs.length && !own.actions.length, other = isEmpty ? swapped(query) : "";
  return { number, other, ...(isEmpty ? search(other) : own) };
}
