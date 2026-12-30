<script lang="ts">
  // The page of the menu window of a hotkey mode, for both hosts (plugins/HotkeyModes/HotkeyModeMenu.ahk and the Rust core).
  // The host sends the state of the mode ({type:"mode"}) or {type:"hide"}. The page draws the menu, makes it smaller when it does not fit
  // the room on the monitor, and answers {type:"size", width, height} in CSS pixels; the host shows the window only then, at that size.
  // The Rust core also uses it for the key hints ({type:"hints"}, keyHints.ts), in a second window: the answer has the number of the picture too.
  // The page takes no input: the keys go to the mode in the host, and a click ends the mode there.
  import { tick, untrack } from "svelte";
  import ModeMenu from "./ModeMenu.svelte";
  import { fitScale, menuModel, type HostMenuState } from "./menuModel";
  import { hintModel, type HostHintState } from "./keyHints";
  import { applyTheme, themeBySetting } from "../../theme";

  type WebView = { postMessage(message: unknown): void; addEventListener(name: "message", listener: (event: { data: unknown }) => void): void };
  type HostState = HostMenuState | HostHintState;
  let { example = null }: { example?: HostState | null } = $props();

  const webview = (window as unknown as { chrome?: { webview?: WebView } }).chrome?.webview;
  let shown = $state<HostState | null>(null);
  let scale = $state(1);
  let card = $state<HTMLElement>();
  const model = $derived(!shown ? null : shown.type === "hints" ? hintModel(shown) : menuModel(shown));
  let theme = -1;

  function send(message: unknown): void {
    if (webview) webview.postMessage(message);
  }

  async function show(next: HostState): Promise<void> {
    if (next.theme !== undefined && next.theme !== theme) {
      theme = next.theme;
      applyTheme(themeBySetting[theme] ?? "komandir");
    }
    shown = next;
    scale = 1;
    await tick();
    if (!card) return;
    const natural = card.getBoundingClientRect();
    scale = fitScale({ width: natural.width, height: natural.height }, next.room);
    await tick();
    const fitted = card.getBoundingClientRect();
    send({ type: "size", width: Math.ceil(fitted.width), height: Math.ceil(fitted.height), ...(next.type === "hints" ? { picture: next.picture } : {}) });
  }

  webview?.addEventListener("message", ({ data }) => {
    const message = data as { type?: string };
    if (message?.type === "mode" || message?.type === "hints") void show(message as HostState);
    else if (message?.type === "hide") shown = null;
  });
  const first = untrack(() => example);
  if (first) void show(first);
  send({ type: "ready" });
</script>

{#if model}
  <div class="menu-place" bind:this={card} style={`zoom: ${scale}`}>
    <ModeMenu {model} />
  </div>
{/if}

<style>
  :global(html), :global(body) { margin: 0; overflow: hidden; background: transparent; }
  .menu-place { display: inline-block; }
  .menu-place :global(.mode-card) { border-radius: 0; }
</style>
