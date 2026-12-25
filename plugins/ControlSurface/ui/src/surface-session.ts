// Makes the runtime of the control surface core from the Surface and Zone texts, and collects the problems of the texts for the person.
import { buildControlSurfaceScreen, ControlSurfaceRuntime, parseSurfaceDocument, parseZoneDocument, type ControlSurfaceDiagnostic, type ControlSurfaceScreen } from "@karatala/karatala-ts/control-surface";
import { createHaribolHost } from "./haribol-host.ts";
import type { ZoneFile } from "./host.ts";

export type SurfaceSession = { runtime: ControlSurfaceRuntime; screen: () => ControlSurfaceScreen | null; problems: string[] };

const described = (file: string, items: readonly ControlSurfaceDiagnostic[]) => items.map(item => `${file}, line ${item.line}: ${item.message}`);

/** The picture needs no MIDI port, so the bytes for the device go nowhere. */
export function createSurfaceSession(surfaceText: string, zones: readonly ZoneFile[], runAction: (text: string) => void): SurfaceSession {
  const surface = parseSurfaceDocument(surfaceText);
  const documents = zones.map(zone => parseZoneDocument(zone.text, zone.name));
  const runtime = new ControlSurfaceRuntime(surface, documents, createHaribolHost(runAction), () => {});
  const problems = [...described("Surface", surface.diagnostics), ...documents.flatMap(document => described(`Zone ${document.name}`, document.diagnostics)), ...described("Zones", runtime.diagnostics)];
  if (!surface.layout.length) problems.unshift("The Surface file has no OSKLayout block, so there is no picture. Add an OSKLayout block with Row lines, for example: OSKLayout { Row { Widget Play } }");
  return { runtime, screen: () => buildControlSurfaceScreen(surface, runtime.view()), problems: [...new Set(problems)] };
}
