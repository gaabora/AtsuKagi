// The link between the control surface core and Haribol!. A Zone line "Play Haribol RachanaCommand(play)" runs the Haribol action after the word Haribol.
import type { ControlSurfaceHost, HostTrackParameter, HostTrackRef } from "@karatala/karatala-ts/control-surface";
import type { HostState, Sound, ToHost } from "./host.ts";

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

/** The state that Haribol! sends. A wish of the page counts at once, so a fader under the mouse does not jump back to an older answer. */
export class HaribolState {
  private active: ReadonlySet<string> = new Set();
  private lastId = 0;
  sound: Sound | null = null;

  receive(state: HostState): void {
    this.active = new Set(state.active);
    if (state.soundId >= this.lastId) this.sound = state.sound;
  }
  isActive(action: string): boolean {
    return this.active.has(action);
  }
  /** The message for a new level or a new mute. null when the computer has no device that plays sound. */
  wish(change: Partial<Sound>): ToHost | null {
    if (!this.sound) return null;
    this.sound = { ...this.sound, ...change };
    return { type: "sound", id: ++this.lastId, ...change };
  }
}

const isSound = (track: HostTrackRef, parameter: HostTrackParameter) => track.kind === "master" && (parameter === "TrackVolume" || parameter === "TrackMute");

/** Haribol has no tracks and no transport. The master track is the sound of Windows, so a Zone with Target=MasterTrack can use TrackVolume and TrackMute. hasSound is false in the AutoHotkey version. */
export function createHaribolHost(send: (message: ToHost) => void, state: HaribolState, hasSound: boolean): ControlSurfaceHost {
  return {
    commandAction,
    hasTrackParameter: (parameter, track) => hasSound && isSound(track, parameter),
    getTrackParameter(track, parameter) {
      if (!state.sound || !isSound(track, parameter)) return undefined;
      return parameter === "TrackVolume" ? state.sound.level : Number(state.sound.isMuted);
    },
    setTrackParameter(track, parameter, value) {
      if (!isSound(track, parameter)) return;
      const message = state.wish(parameter === "TrackVolume" ? { level: value } : { isMuted: value >= 0.5 });
      if (message) send(message);
    },
    hasAction: () => false,
    isActionActive: () => false,
    runAction: () => {},
    describeCommand: actionLabel,
    runCommand(commandId) {
      send({ type: "action", text: actionText(commandId) });
      return true;
    },
    isCommandActive: commandId => state.isActive(actionText(commandId)),
  };
}
