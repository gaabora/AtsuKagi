<script lang="ts">
  // The strip of the key history. The host sends all entries ({type:"history"}); the page draws them and answers {type:"size", width, height, picture} in CSS pixels, and the host shows the window at that size.
  // It keeps only the last state. Never save or log it: with the setting for letters it has typed text.
  import { tick, untrack } from "svelte";
  import UiKeycap from "@karatala/ui/UiKeycap.svelte";
  import { fitScale } from "../modes/menuModel";
  import { applyTheme, themeBySetting } from "../../theme";
  import MousePicture from "./MousePicture.svelte";
  import { entryWords, keyWord, mousePart, typedText, type HostHistoryState } from "./history";

  type WebView = { postMessage(message: unknown): void; addEventListener(name: "message", listener: (event: { data: unknown }) => void): void };
  let { example = null }: { example?: HostHistoryState | null } = $props();

  const webview = (window as unknown as { chrome?: { webview?: WebView } }).chrome?.webview;
  let shown = $state<HostHistoryState | null>(null);
  let scale = $state(1);
  let strip = $state<HTMLElement>();
  let theme = -1;

  async function show(next: HostHistoryState): Promise<void> {
    if (next.theme !== undefined && next.theme !== theme) {
      theme = next.theme;
      applyTheme(themeBySetting[theme] ?? "komandir");
    }
    shown = next.on ? next : null;
    scale = next.size / 100;
    await tick();
    if (!strip) return;
    const natural = strip.getBoundingClientRect();
    scale *= fitScale({ width: natural.width, height: natural.height }, next.room);
    await tick();
    const fitted = strip.getBoundingClientRect();
    webview?.postMessage({ type: "size", width: Math.ceil(fitted.width), height: Math.ceil(fitted.height), picture: next.picture });
  }

  webview?.addEventListener("message", ({ data }) => {
    if ((data as { type?: string })?.type === "history") void show(data as HostHistoryState);
  });
  const first = untrack(() => example);
  if (first) void show(first);
  webview?.postMessage({ type: "ready" });
</script>

{#if shown}
  <div class="history-strip" bind:this={strip} style={`zoom: ${scale}`}>
    <span class="sign" class:warns={shown.letters} title="Key history is on"><i></i>{shown.letters ? "keys and letters" : "keys"}</span>
    {#if shown.entries.length}
      <ul>
        {#each shown.entries as entry (entry.id)}
          {@const part = entry.keys.length === 1 ? mousePart(entry.keys[0]!) : null}
          <li aria-label={entryWords(entry)}>
            {#each entry.modifiers as modifier (modifier)}<UiKeycap text={modifier} tone="gray" large />{/each}
            {#if part}<MousePicture {part} />
            {:else if entry.keys.length > 1}<span class="typed">{typedText(entry.keys)}</span>
            {:else}<UiKeycap text={keyWord(entry.keys[0] ?? "")} large />{/if}
            {#if entry.count > 1}<b>×{entry.count}</b>{/if}
            {#if entry.label}<span class="action">{entry.label}</span>{/if}
          </li>
        {/each}
      </ul>
    {/if}
  </div>
{/if}

<style>
  :global(html), :global(body) { margin: 0; overflow: hidden; background: var(--karatala-color-background); }
  .history-strip { display: inline-flex; box-sizing: border-box; align-items: center; gap: 14px; padding: 9px 14px 11px; color: var(--karatala-color-text); background: var(--karatala-color-background); font-size: 13px; white-space: nowrap; }
  .sign { display: inline-flex; align-items: center; gap: 6px; color: var(--karatala-color-muted); font-size: 11px; }
  .sign i { width: 8px; height: 8px; border-radius: 50%; background: var(--karatala-color-accent); }
  .sign.warns { color: var(--karatala-color-text); }
  .sign.warns i { background: var(--karatala-color-danger); }
  ul { display: flex; align-items: center; gap: 18px; margin: 0; padding: 0; list-style: none; }
  li { display: inline-flex; align-items: center; gap: 4px; min-height: 26px; }
  .typed { font-weight: 600; letter-spacing: .06em; }
  b { margin-left: 3px; color: var(--karatala-color-muted); font-weight: 600; }
  .action { margin-left: 5px; color: var(--karatala-color-muted); }
</style>
