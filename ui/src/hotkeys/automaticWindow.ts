// The window that an action gets for a hotkey when the user chooses the action or changes the keys. A saved hotkey keeps its window.
import { switchWindow, type ActionLookup, type WindowChoice } from "../actions/actionForm";

// VK codes 1, 2, 4, 5 and 6 are mouse buttons, 9C to 9F the wheel.
const MOUSE_KEY = /^(?:[LRM]Button|XButton[12]|Wheel(?:Up|Down|Left|Right)|vk(?:0?[12456]|9[C-F])(?:sc[0-9a-f]+)?)$/i;

/** Under the cursor for a hotkey with a mouse button or the wheel, also with modifiers or in "A & B". Else the active window. */
export function automaticWindow(hotkey: string): WindowChoice {
  const parts = `${hotkey ?? ""}`.split(/\s*&\s*/).map(part => part.trim().replace(/^[*~$<>^!+#]+/, "").replace(/\s+up$/i, ""));
  return parts.some(part => MOUSE_KEY.test(part)) ? "cursor" : "active";
}

/** The action text after the keys changed. The window follows the keys only when it was the automatic choice for the old keys. "" means no keys yet. */
export function actionForKeys(text: string, lookup: ActionLookup, oldHotkey: string, newHotkey: string): string {
  return switchWindow(text, lookup, automaticWindow(oldHotkey), automaticWindow(newHotkey));
}
