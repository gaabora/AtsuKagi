<script lang="ts">
  import { onMount, tick, untrack } from "svelte";
  import { installHoverInput } from "@karatala/karatala-ts/dom-input/hover-input";
  import { provideKomandirUiHost } from "@karatala/ui/host.ts";
  import WindowTitleBar from "@karatala/ui/UiWindowTitleBar.svelte";
  import IconButton from "@karatala/ui/UiButton.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import GeneralPage from "./pages/GeneralPage.svelte";
  import PluginsPage from "./pages/PluginsPage.svelte";
  import PluginPage from "./pages/PluginPage.svelte";
  import HotkeysPage from "./pages/HotkeysPage.svelte";
  import LogsPage from "./logs/LogsPage.svelte";
  import SettingsSearch from "./search/SettingsSearch.svelte";
  import HotkeyRecorder from "./hotkeys/HotkeyRecorder.svelte";
  import ConfirmLayer from "./overlays/ConfirmLayer.svelte";
  import { HotkeyRecorderModel, type RecordedKey } from "./hotkeys/recorder.svelte";
  import { provideAppContext } from "./context";
  import { GENERAL_PAGE, HOTKEYS_PAGE, LOGS_PAGE, PLUGINS_PAGE, pluginPageKey, type SettingRef, type SettingsStore } from "./settings/store.svelte";
  import { applyTheme } from "./theme";

  let { store, onResetPreview }: { store: SettingsStore; onResetPreview?: () => void } = $props();

  provideKomandirUiHost({});
  // App is mounted once per store, so the first value is the only one.
  const appStore = untrack(() => store);
  const recorder = new HotkeyRecorderModel(appStore.host);
  provideAppContext({ store: appStore, recorder });

  let content = $state<HTMLElement>();

  onMount(() => {
    const removeHover = installHoverInput(window);
    // AHK reports keys from its keyboard hook while the recorder is recording.
    (window as Window & { _onAhkHotkeyRecorded?: (data: RecordedKey) => void })._onAhkHotkeyRecorded = data => recorder.onRecorded(data);
    return () => { removeHover?.(); recorder.close(); };
  });

  $effect(() => applyTheme(store.state?.theme === "dark" ? "dark" : "light"));
  $effect(() => { document.title = store.state?.title || "Haribol! Settings"; });

  // UI Scale on the General page scales the whole document, so popups and dialogs follow it.
  $effect(() => {
    const field = store.state?.generalPage?.sections?.flatMap(section => section.fields ?? []).find(entry => entry.key === "UIScalingPercent");
    const percent = Number(field?.value) || 100;
    document.documentElement.style.zoom = `${Math.min(200, Math.max(50, percent)) / 100}`;
  });

  // The host sends new log lines only while the Logs page is active.
  let logsActive = false;
  $effect(() => {
    const active = store.page === LOGS_PAGE;
    if (active === logsActive) return;
    logsActive = active;
    void store.host.setLogPageActive(active);
  });

  const navItems = $derived([
    { key: GENERAL_PAGE, label: "General" },
    { key: PLUGINS_PAGE, label: "Plugins" },
    ...store.visiblePluginPages.map(page => ({ key: pluginPageKey(page.id), label: `${page.title || page.id}` })),
    { key: HOTKEYS_PAGE, label: "Hotkeys" },
    { key: LOGS_PAGE, label: "Logs" },
  ]);
  const currentPluginPage = $derived(store.visiblePluginPages.find(page => pluginPageKey(page.id) === store.page));

  // Reveal a search or log target: open its section, focus its control, scroll to it and highlight it for 2 s.
  $effect(() => {
    const ref = store.reveal;
    if (!ref) return;
    void tick().then(() => reveal(ref));
  });

  function findTarget(ref: SettingRef): HTMLElement | null {
    const root = content;
    if (!root) return null;
    const hotkey = `${ref.hotkey ?? ref.hotKey ?? ""}`;
    if (ref.action) return root.querySelector(`[data-action-name="${CSS.escape(ref.action)}"]`);
    if (ref.page === HOTKEYS_PAGE && hotkey) return root.querySelector(`tr[data-hotkey="${CSS.escape(hotkey)}"]`);
    if (ref.page === HOTKEYS_PAGE && Number.isInteger(Number(ref.index))) return root.querySelectorAll<HTMLElement>("tbody tr")[Number(ref.index)] ?? null;
    if (ref.key) return root.querySelector(`[data-field-key="${CSS.escape(ref.key)}"]`);
    return null;
  }

  function reveal(ref: SettingRef): void {
    if (store.reveal !== ref) return;
    store.reveal = null;
    const target = findTarget(ref);
    if (!target) return;
    for (let parent = target.parentElement; parent; parent = parent.parentElement) {
      if (parent instanceof HTMLDetailsElement) parent.open = true;
    }
    const control = target.matches("button, input:not([type='hidden']), select") ? target : target.querySelector<HTMLElement>("button:not(:disabled), input:not([type='hidden']):not(:disabled), select, [role='switch']");
    if (control) control.focus({ preventScroll: true });
    else { target.tabIndex = -1; target.focus({ preventScroll: true }); }
    target.scrollIntoView({ behavior: "smooth", block: "center" });
    target.classList.add("setting-highlight");
    setTimeout(() => target.classList.remove("setting-highlight"), 2000);
  }
</script>

<div class="settings-window">
  <div class="title-bar">
    <WindowTitleBar>
      {#snippet heading()}<span class="window-title">{store.state?.title || "Haribol! Settings"}</span>{/snippet}
      {#snippet center()}<SettingsSearch {store} onNavigate={result => store.goTo(result)} />{/snippet}
      {#snippet actions()}
        {#if onResetPreview}<Button class="preview-reset" onclick={onResetPreview}>Reset examples</Button>{/if}
      {/snippet}
      <IconButton variant="icon" filled={false} label="Minimize" onclick={() => store.minimize()}>
        <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M3 8.5h10" stroke="currentColor" stroke-width="1.2" /></svg>
      </IconButton>
      <IconButton variant="icon" tone="close" label="Close settings" onclick={() => store.closeSettings()}><Icon name="sharedControls.remove" size={16} /></IconButton>
    </WindowTitleBar>
  </div>

  <nav class="settings-nav" aria-label="Settings pages">
    {#each navItems as item (item.key)}
      <button type="button" class="nav-item" aria-current={store.page === item.key ? "page" : undefined} onclick={() => store.openPage(item.key)}>{item.label}</button>
    {/each}
  </nav>

  <main class="settings-content" class:logs-layout={store.page === LOGS_PAGE} bind:this={content}>
    {#if !store.state}
      <p class="empty-page">Waiting for settings from the application.</p>
    {:else if store.page === GENERAL_PAGE}
      <GeneralPage {store} />
    {:else if store.page === PLUGINS_PAGE}
      <PluginsPage {store} />
    {:else if store.page === HOTKEYS_PAGE}
      <HotkeysPage {store} />
    {:else if store.page === LOGS_PAGE}
      <LogsPage {store} />
    {:else if currentPluginPage}
      {#key currentPluginPage.id}<PluginPage {store} page={currentPluginPage} />{/key}
    {/if}
  </main>
</div>

<HotkeyRecorder model={recorder} />
<ConfirmLayer />

<style>
  .settings-window { display: grid; grid-template-columns: 200px minmax(0, 1fr); grid-template-rows: auto minmax(0, 1fr); height: 100vh; background: var(--theme-workbench-background); color: var(--theme-workbench-foreground); }
  .title-bar { grid-column: 1 / -1; display: flex; flex-direction: column; }
  /* The AHK window has no native caption (-Caption), so the title bar is the drag area. */
  .title-bar :global(.window-heading) { -webkit-app-region: drag; }
  .title-bar :global(.window-heading button), .title-bar :global(.window-heading input) { -webkit-app-region: no-drag; }
  .window-title { flex: 1; min-width: 0; padding-left: 8px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: var(--ui-weight-strong); }
  .title-bar :global(.window-heading-actions) { display: flex; align-items: center; }
  .title-bar :global(.preview-reset) { white-space: nowrap; }
  .settings-nav { display: flex; flex-direction: column; gap: 2px; padding: 8px; overflow: auto; }
  .nav-item { padding: 7px 10px; border: 0; border-radius: var(--karatala-radius-control, 6px); color: var(--theme-workbench-foreground); background: transparent; text-align: left; cursor: pointer; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .nav-item:hover { background: var(--theme-workbench-hover); }
  .nav-item[aria-current="page"] { color: var(--theme-workbench-accent); background: color-mix(in srgb, var(--theme-workbench-accent) 16%, var(--theme-workbench-raised)); }
  .nav-item:focus-visible { outline: 2px solid var(--theme-workbench-accent); outline-offset: 1px; }
  .settings-content { min-width: 0; overflow: auto; padding: 8px 24px 24px; }
  .settings-content.logs-layout { display: flex; flex-direction: column; overflow: hidden; }
  @media (max-width: 620px) { .settings-window { grid-template-columns: 150px minmax(0, 1fr); } .settings-content { padding: 8px 12px 16px; } }
</style>
