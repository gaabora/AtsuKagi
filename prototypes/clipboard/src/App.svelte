<script lang="ts">
  import { onMount } from "svelte";
  import { installHoverInput } from "@karatala/karatala-ts/dom-input/hover-input";
  import { provideKomandirUiHost } from "@karatala/ui/host.ts";
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import { applyTheme } from "../../../ui/src/theme";
  import { ClipboardModel } from "./model/clipboard.svelte";
  import { variants, type VariantId } from "./variants/catalog";
  import CommanderVariant from "./variants/CommanderVariant.svelte";
  import PopupVariant from "./variants/PopupVariant.svelte";
  import SidebarVariant from "./variants/SidebarVariant.svelte";
  import StripVariant from "./variants/StripVariant.svelte";

  // The prototype page: a variant chooser above a mock desktop. The chosen variant shows in the place where it would open.
  provideKomandirUiHost({});
  const stored = new URLSearchParams(location.search).get("variant");
  let variant = $state<VariantId>(variants.some(entry => entry.id === stored) ? stored as VariantId : "popup");
  let dark = $state(localStorage.getItem("haribol.clipboard.prototype.theme") !== "light");
  let model = $state(new ClipboardModel());
  const info = $derived(variants.find(entry => entry.id === variant)!);

  onMount(() => {
    const removeHover = installHoverInput(window);
    const timer = setInterval(() => model.now = Date.now(), 30_000);
    return () => { removeHover?.(); clearInterval(timer); };
  });

  $effect(() => { applyTheme(dark ? "komandir" : "light"); localStorage.setItem("haribol.clipboard.prototype.theme", dark ? "dark" : "light"); });
  $effect(() => { history.replaceState(null, "", `?variant=${variant}`); });
</script>

<div class="page">
  <header class="chooser">
    <strong class="title">Clipboard prototype</strong>
    <SegmentedControl label="Variant" value={variant} options={variants.map(entry => ({ value: entry.id, label: entry.name }))} onChange={value => variant = value} />
    <span class="spacer"></span>
    <Button onclick={() => model.simulateCopy()}>Simulate copy</Button>
    <Button onclick={() => model = new ClipboardModel()}>Reset examples</Button>
    <span class="theme-switch"><Switch label="Dark theme" checked={dark} onChange={next => dark = next} /></span>
  </header>
  <p class="about"><strong>{info.place}</strong> {info.ideas}</p>

  <main class="desktop" data-variant={variant}>
    <div class="fake-window one"><span>Notepad - notes.txt</span></div>
    <div class="fake-window two"><span>Chrome</span></div>
    <div class="slot">
      {#key `${variant}`}
        {#if variant === "popup"}<PopupVariant {model} />
        {:else if variant === "sidebar"}<SidebarVariant {model} />
        {:else if variant === "commander"}<CommanderVariant {model} />
        {:else}<StripVariant {model} />{/if}
      {/key}
    </div>
    <div class="taskbar"><span class="taskbar-start"></span><span class="taskbar-item"></span><span class="taskbar-item"></span><span class="taskbar-item"></span></div>
  </main>

  <footer class="status" aria-live="polite">{model.status}</footer>
</div>

<style>
  .page { display: grid; grid-template-rows: auto auto minmax(0, 1fr) auto; height: 100vh; }
  .chooser { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; padding: 8px 12px; background: var(--theme-workbench-surface); }
  .title { margin-right: 6px; }
  .spacer { flex: 1; }
  .theme-switch { display: flex; flex: none; width: 150px; }
  .about { margin: 0; padding: 6px 12px; color: var(--theme-workbench-muted); }
  .about strong { color: var(--theme-workbench-foreground); font-weight: var(--ui-weight-strong); }
  .desktop { position: relative; overflow: hidden; background: radial-gradient(circle at 20% 20%, #3c5a8a, transparent 55%), radial-gradient(circle at 80% 70%, #7a3c5a, transparent 50%), #1d2333; }
  :global([data-ui-theme="light"]) .desktop { background: radial-gradient(circle at 20% 20%, #a9c6ee, transparent 55%), radial-gradient(circle at 80% 70%, #eab4cb, transparent 50%), #dfe6f2; }
  .fake-window { position: absolute; border-radius: 8px; background: color-mix(in srgb, var(--theme-workbench-background) 80%, transparent); box-shadow: 0 6px 24px rgb(0 0 0 / 30%); }
  .fake-window span { display: block; padding: 6px 10px; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .fake-window.one { left: 4%; top: 8%; width: 40%; height: 55%; }
  .fake-window.two { right: 6%; top: 14%; width: 38%; height: 50%; }
  .taskbar { position: absolute; left: 0; right: 0; bottom: 0; display: flex; align-items: center; gap: 8px; height: 40px; padding: 0 10px; background: color-mix(in srgb, var(--theme-workbench-background) 88%, transparent); }
  .taskbar-start { width: 24px; height: 24px; border-radius: 6px; background: var(--theme-workbench-accent); }
  .taskbar-item { width: 28px; height: 28px; border-radius: 6px; background: var(--theme-workbench-raised); }
  .slot { position: absolute; z-index: 1; display: flex; }
  [data-variant="popup"] .slot { left: 18%; top: 24px; bottom: 64px; }
  [data-variant="sidebar"] .slot { right: 0; top: 0; bottom: 40px; }
  [data-variant="commander"] .slot { inset: 24px 24px 64px; align-items: center; justify-content: center; }
  [data-variant="strip"] .slot { left: 0; right: 0; bottom: 40px; }
  .status { padding: 6px 12px; background: var(--theme-workbench-surface); color: var(--theme-workbench-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
</style>
