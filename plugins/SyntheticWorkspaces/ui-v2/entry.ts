import { flushSync, mount } from 'svelte';
import Overview from './Overview.svelte';
import { Controller } from './controller';
import type { Command } from './protocol';
import { playZoomIn, resetZoom, setMotion } from './zoom';
import '@karatala/ui-theme/komandir.css';
import './overview-shell.css';

type Callback = (input: string) => unknown | Promise<unknown>;
type HostCallbacks = Partial<Record<Command['name'] | 'SetWorkspaceEditorFocus' | 'ReportOverviewRefusal' | 'ProvideExitMap' | 'ReportEntryMotion', Callback>>;
type HostObjects = HostCallbacks & { sync?: HostCallbacks };

declare global {
  interface Window {
    chrome?: { webview?: { hostObjects?: HostObjects } };
  }
}

let exitZoom = false;
const controller = new Controller(async command => {
  const hostObjects = window.chrome?.webview?.hostObjects;
  if (!hostObjects) throw new Error('Overview host is not available');
  const host = hostObjects[command.name] ? hostObjects : hostObjects.sync;
  if (!host?.[command.name]) throw new Error('Overview command is not available');
  if (exitZoom) {
    const sender = hostObjects.ProvideExitMap ? hostObjects : hostObjects.sync;
    let map: ReturnType<typeof controller.exitMapFor> = null;
    try { map = controller.exitMapFor(command); } catch { /* The cover then uses the workspace color. */ }
    if (map && sender?.ProvideExitMap) {
      try { await sender.ProvideExitMap(map.session + '|' + map.workspaceId + '|' + map.frame); }
      catch { /* The cover then uses the workspace color. */ }
    }
  }
  return host[command.name](JSON.stringify(command.payload));
}, (overviewSessionId, focused) => {
  const hostObjects = window.chrome?.webview?.hostObjects;
  const host = hostObjects?.SetWorkspaceEditorFocus ? hostObjects : hostObjects?.sync;
  try { void Promise.resolve(host?.SetWorkspaceEditorFocus?.(JSON.stringify({ overviewSessionId, focused: Number(focused) }))).catch(() => {}); }
  catch { /* The view may already be closing. */ }
}, (overviewSessionId, gesture, reason, runtimeRecordId) => {
  const hostObjects = window.chrome?.webview?.hostObjects;
  const host = hostObjects?.ReportOverviewRefusal ? hostObjects : hostObjects?.sync;
  try { void Promise.resolve(host?.ReportOverviewRefusal?.(JSON.stringify({ overviewSessionId, gesture, reason, runtimeRecordId }))).catch(() => {}); }
  catch { /* An older host has no refusal log. */ }
});
Object.assign(window, { WorkspaceOverview: {
  prepareOpen: (state: unknown, warm: unknown, milliseconds: unknown) => {
    if (!flushSync(() => controller.prepareOpen(state, warm))) return false;
    return controller.prepareOpenMotion(milliseconds);
  },
  playZoomIn: (milliseconds: unknown) => playZoomIn(milliseconds, started => {
    const hostObjects = window.chrome?.webview?.hostObjects;
    const host = hostObjects?.ReportEntryMotion ? hostObjects : hostObjects?.sync;
    try { void Promise.resolve(host?.ReportEntryMotion?.(String(started))).catch(() => {}); }
    catch { /* The host then fades the view in on its own timer. */ }
  }),
  resetZoom: () => { resetZoom(); return true; }, prepareExitMotion: controller.prepareExitMotion, playExitMotion: controller.playExitMotion,
  setExitZoom: (value: unknown) => { exitZoom = value === true; return true; }, setMotion,
  receiveState: controller.receiveState, receiveActivity: controller.receiveActivity, receiveDiagnostics: controller.receiveDiagnostics,
  receiveThumbnail: controller.receiveThumbnail, clearThumbnails: controller.clearThumbnails, forgetThumbnail: controller.forgetThumbnail,
  getThumbnailStats: controller.getThumbnailStats, input: controller.input, handleInput: controller.input
} });
const target = document.getElementById('overview-app');
if (!target) throw new Error('Overview mount point is missing');
flushSync(() => mount(Overview, { target, props: { controller } }));
controller.start();
