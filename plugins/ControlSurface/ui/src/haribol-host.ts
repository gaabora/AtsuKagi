// The link between the control surface core and Haribol!. A Zone line "Play Haribol RachanaCommand(play)" runs the Haribol action after the word Haribol.
import type { ControlSurfaceHost } from "@karatala/karatala-ts/control-surface";

/** The Zone action name of a Haribol action. */
export const commandAction = "Haribol";

/** The action text of a Zone word. A word in quotes loses them, and \" inside it is one quote. */
export function actionText(word: string): string {
  return word.length >= 2 && word.startsWith('"') && word.endsWith('"') ? word.slice(1, -1).replaceAll('\\"', '"') : word;
}

/** A short name for a button without KeyLabel: the first value of the action, or the action name. "RachanaCommand(play)" gives "play". */
export function actionLabel(word: string): string {
  const text = actionText(word);
  const found = text.match(/^([^(]+)\(\s*"?([^",)]*)/);
  return found ? found[2].replace(/^\{|\}$/g, "") || found[1] : text;
}

/** Haribol has no tracks and no transport, so a Zone can use only Haribol actions, Modifier and the Zone moves. runAction sends the action text to Haribol!. */
export function createHaribolHost(runAction: (text: string) => void): ControlSurfaceHost {
  return {
    commandAction,
    hasTrackParameter: () => false,
    getTrackParameter: () => undefined,
    setTrackParameter: () => {},
    hasAction: () => false,
    isActionActive: () => false,
    runAction: () => {},
    describeCommand: actionLabel,
    runCommand(commandId) {
      runAction(actionText(commandId));
      return true;
    },
    // Haribol! does not report the state of an action, so no button is lit by a command.
    isCommandActive: () => false,
  };
}
