// Makes the runtime of the control surface core from the Surface and Zone texts, and collects the problems of the texts for the person.
import { buildControlSurfaceScreen, ControlSurfaceRuntime, parseSurfaceDocument, parseZoneDocument, type ControlSurfaceDiagnostic, type ControlSurfaceScreen } from "@karatala/karatala-ts/control-surface";
import { actionText, commandAction, createHaribolHost, type HaribolState } from "./haribol-host.ts";
import type { ToHost, ZoneFile } from "./host.ts";

/** actions has the Haribol actions of all Zones, for their lights. */
export type SurfaceSession = { runtime: ControlSurfaceRuntime; screen: () => ControlSurfaceScreen | null; problems: string[]; actions: string[] };

const described = (file: string, items: readonly ControlSurfaceDiagnostic[]) => items.map(item => `${file}, line ${item.line}: ${item.message}`);

/** The picture needs no MIDI port, so the bytes for the device go nowhere. */
export function createSurfaceSession(surfaceText: string, zones: readonly ZoneFile[], send: (message: ToHost) => void, state: HaribolState, hasSound: boolean): SurfaceSession {
  const surface = parseSurfaceDocument(surfaceText);
  const documents = zones.map(zone => parseZoneDocument(zone.text, zone.name));
  const runtime = new ControlSurfaceRuntime(surface, documents, createHaribolHost(send, state, hasSound), () => {});
  const actions = documents.flatMap(document => document.bindings.filter(binding => binding.action === commandAction && binding.params[0]).map(binding => actionText(binding.params[0])));
  const problems = [...described("Surface", surface.diagnostics), ...documents.flatMap(document => described(`Zone ${document.name}`, document.diagnostics)), ...described("Zones", runtime.diagnostics)];
  if (!surface.layout.length) problems.unshift("The Surface file has no OSKLayout block, so there is no picture. Add an OSKLayout block with Row lines, for example: OSKLayout { Row { Widget Play } }");
  return { runtime, screen: () => buildControlSurfaceScreen(surface, runtime.view()), problems: [...new Set(problems)], actions: [...new Set(actions)] };
}

/** The built-in Zone for a host without sound: the mute button and the wheel send the volume keys, and the fader does nothing. */
export function withoutSound(zoneText: string): string {
  return zoneText.replace(/^Master TrackMute/m, 'Master Haribol "RemapKeyTo({Volume_Mute})"').replace(/^\w+ TrackVolume.*(\r?\n|$)/gm, "");
}
