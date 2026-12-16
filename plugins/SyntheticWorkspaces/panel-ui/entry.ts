import { mount } from 'svelte';
import Panel from './Panel.svelte';
import { parseState } from './panel-model';
import './panel-shell.css';

type HostObjects = Record<string, ((input: string) => unknown) | undefined>;
declare global {
  interface Window {
    chrome?: { webview?: { hostObjects?: HostObjects } };
    HaribolPanel?: { setState: (raw: unknown) => boolean };
  }
}

function send(name: string, payload: Record<string, unknown>) {
  const call = window.chrome?.webview?.hostObjects?.[name];
  if (!call) return;
  try { void Promise.resolve(call(JSON.stringify(payload))).catch(() => {}); }
  catch { /* The host may be closing. */ }
}

const app = mount(Panel, { target: document.getElementById('panel-app')!, props: { send } }) as { setState: (state: ReturnType<typeof parseState>) => void };

window.HaribolPanel = {
  setState(raw: unknown) {
    const parsed = parseState(raw);
    if (!parsed) return false;
    app.setState(parsed);
    return true;
  }
};