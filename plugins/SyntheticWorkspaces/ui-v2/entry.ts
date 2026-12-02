import { flushSync, mount } from 'svelte';
import Overview from './Overview.svelte';
import { Controller } from './controller';
import type { Command } from './protocol';
import '@karatala/ui-theme/komandir.css';
import './overview-shell.css';

type Callback = (input: string) => unknown | Promise<unknown>;
type HostObjects = Partial<Record<Command['name'], Callback>> & { sync?: Partial<Record<Command['name'], Callback>> };

declare global {
  interface Window {
    chrome?: { webview?: { hostObjects?: HostObjects } };
  }
}

const controller = new Controller(async command => {
  const hostObjects = window.chrome?.webview?.hostObjects;
  if (!hostObjects) throw new Error('Overview host is not available');
  const host = hostObjects[command.name] ? hostObjects : hostObjects.sync;
  if (!host?.[command.name]) throw new Error('Overview command is not available');
  return host[command.name](JSON.stringify(command.payload));
});
Object.assign(window, { WorkspaceOverview: {
  receiveState: controller.receiveState, receiveActivity: controller.receiveActivity, receiveDiagnostics: controller.receiveDiagnostics,
  receiveThumbnail: controller.receiveThumbnail, clearThumbnails: controller.clearThumbnails, forgetThumbnail: controller.forgetThumbnail,
  getThumbnailStats: controller.getThumbnailStats, input: controller.input, handleInput: controller.input
} });
const target = document.getElementById('overview-app');
if (!target) throw new Error('Overview mount point is missing');
flushSync(() => mount(Overview, { target, props: { controller } }));
controller.start();
