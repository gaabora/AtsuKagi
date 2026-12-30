<script lang="ts">
  import { pixelScale } from "./scale.svelte";
  import { onMount, tick, untrack } from "svelte";
  import { installHoverInput } from "@karatala/karatala-ts/dom-input/hover-input";
  import { provideKomandirUiHost } from "@karatala/ui/host.ts";
  import WindowTitleBar from "@karatala/ui/UiWindowTitleBar.svelte";
  import WindowIcon from "@karatala/ui/UiWindowIcon.svelte";
  import KeySearch from "./search/KeySearch.svelte";
  import IconButton from "@karatala/ui/UiButton.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import Tooltip from "@karatala/ui/UiTooltip.svelte";
  import GeneralPage from "./pages/GeneralPage.svelte";
  import PluginsPage from "./pages/PluginsPage.svelte";
  import PluginPage from "./pages/PluginPage.svelte";
  import HotkeysPage from "./pages/HotkeysPage.svelte";
  import ExclusionsPage from "./pages/ExclusionsPage.svelte";
  import WindowColorsPage from "./pages/WindowColorsPage.svelte";
  import ProgramsPage from "./pages/ProgramsPage.svelte";
  import LogsPage from "./logs/LogsPage.svelte";
  import SettingsSearch from "./search/SettingsSearch.svelte";
  import SettingsIcon from "./SettingsIcon.svelte";
  import { pageIcon } from "./icons";
  import HotkeyRecorder from "./hotkeys/HotkeyRecorder.svelte";
  import ConfirmLayer from "./overlays/ConfirmLayer.svelte";
  import { HotkeyRecorderModel, type RecordedKey } from "./hotkeys/recorder.svelte";
  import { provideAppContext } from "./context";
  import { EXCLUSIONS_PAGE, GENERAL_PAGE, HOTKEYS_PAGE, LOGS_PAGE, PLUGINS_PAGE, PROGRAMS_PAGE, WINDOW_COLORS_PAGE, pluginPageKey, type SettingRef, type SettingsStore } from "./settings/store.svelte";
  import { applyTheme, themeColors } from "./theme";
  import { applyMotion, watchSystemMotion } from "./motion";
  import { THEME_GROUPS, modeForPalette } from "./themes/ownThemes";

  let { store, onResetPreview, resetLabel = "Reset examples", previewNote }: { store: SettingsStore; onResetPreview?: () => void; resetLabel?: string; previewNote?: string } = $props();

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

  // The theme follows the General Theme setting at once, and with "Auto" also a change of the Windows app mode.
  const systemDarkQuery = window.matchMedia("(prefers-color-scheme: dark)");
  appStore.systemDark = systemDarkQuery.matches;
  onMount(() => {
    const update = (event: MediaQueryListEvent) => { appStore.systemDark = event.matches; };
    systemDarkQuery.addEventListener("change", update);
    return () => systemDarkQuery.removeEventListener("change", update);
  });
  $effect(() => { const shown = store.themePreview ?? store.theme; applyTheme(store.themePalette(shown.mode), shown.colors); });
  $effect(() => { document.title = store.state?.title || "Haribol! Settings"; });
  // Motion on the General page: without it every fade and slide of the page has no length.
  let systemMotion = $state(0);
  onMount(() => watchSystemMotion(() => { systemMotion += 1; }));
  $effect(() => { void systemMotion; applyMotion(store.state?.generalPage?.sections?.flatMap(section => section.fields ?? []).find(entry => entry.key === "Motion")?.value); });

  // UI Scale on the General page scales the whole document, so popups and dialogs follow it.
  $effect(() => {
    const field = store.state?.generalPage?.sections?.flatMap(section => section.fields ?? []).find(entry => entry.key === "UIScalingPercent");
    const percent = Number(field?.value) || 100;
    const zoom = Math.min(200, Math.max(50, percent)) / 100;
    document.documentElement.style.zoom = `${zoom}`;
    // The zoom also shrinks 100vh, so the window height divides by it (--settings-zoom), and the window fills the WebView.
    document.documentElement.style.setProperty("--settings-zoom", `${zoom}`);
    pixelScale.zoom = zoom;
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
    { key: EXCLUSIONS_PAGE, label: "Exclusions" },
    { key: WINDOW_COLORS_PAGE, label: "Window colors" },
    ...(store.state?.hasPrograms ? [{ key: PROGRAMS_PAGE, label: "Programs" }] : []),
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
    if (ref.page === HOTKEYS_PAGE && hotkey) return root.querySelector(`[data-hotkey="${CSS.escape(hotkey)}"]`);
    if (ref.page === HOTKEYS_PAGE && Number.isInteger(Number(ref.index))) return root.querySelectorAll<HTMLElement>(".ui-table-row[data-hotkey]")[Number(ref.index)] ?? null;
    if (ref.page === WINDOW_COLORS_PAGE) return ref.key ? root.querySelector(`[data-window-color="${CSS.escape(ref.key)}"]`) : null;
    if (ref.page === EXCLUSIONS_PAGE) return ref.key ? root.querySelector(`[data-window-list="${CSS.escape(ref.key)}"]`) : null;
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
    <!-- The window buttons are the shared ones: the icons of UiWindowIcon, and the red close cross of the title bar itself. -->
    <WindowTitleBar onclose={() => store.closeSettings()} closeLabel="Close settings">
      {#snippet heading()}<span class="window-title">{store.state?.title || "Haribol! Settings"}</span>{/snippet}
      {#snippet center()}<div class="title-search"><SettingsSearch {store} onNavigate={result => store.goTo(result)} /><KeySearch {store} onNavigate={result => store.goTo(result)} /></div>{/snippet}
      {#snippet actions()}
        {#if previewNote}<span class="preview-note" role="note" title={previewNote}>{previewNote}</span>{/if}
        {#if onResetPreview}<Button class="preview-reset" onclick={onResetPreview}>{resetLabel}</Button>{/if}
      {/snippet}
      <IconButton variant="icon" filled={false} label="Minimize" onclick={() => store.minimize()}>
        <WindowIcon name="minimize" />
      </IconButton>
    </WindowTitleBar>
  </div>

  <nav class="settings-nav" aria-label="Settings pages">
    {#each navItems as item (item.key)}
      <Button variant="row" class="nav-item" aria-current={store.page === item.key ? "page" : undefined} onclick={() => store.openPage(item.key)}><SettingsIcon icon={pageIcon(item.key)} /><span class="nav-label">{item.label}</span></Button>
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
      <HotkeysPage />
    {:else if store.page === EXCLUSIONS_PAGE}
      <ExclusionsPage />
    {:else if store.page === WINDOW_COLORS_PAGE}
      <WindowColorsPage />
    {:else if store.page === PROGRAMS_PAGE}
      <ProgramsPage />
    {:else if store.page === LOGS_PAGE}
      <LogsPage {store} />
    {:else if currentPluginPage}
      {#key currentPluginPage.id}<PluginPage {store} page={currentPluginPage} />{/key}
    {/if}
  </main>
</div>

{#if store.themeEditorOpen}
  {#await import("@karatala/ui/UiThemeEditor.svelte") then { default: UiThemeEditor }}
    <UiThemeEditor selection={store.theme} modes={store.themeModes} paletteOf={mode => store.themePalette(mode)} modeFor={modeForPalette} list={store.themeList} groups={THEME_GROUPS} colorsOf={themeColors} onPreview={selection => { store.themePreview = selection; }} onChange={selection => { void store.saveTheme(selection); }} onClose={() => { store.themeEditorOpen = false; }} />
  {/await}
{/if}
<HotkeyRecorder model={recorder} />
<ConfirmLayer />
<!-- One tooltip host for the document: button captions and UiHelpButton texts on every page. -->
<Tooltip />

<style>
  .settings-window { display: grid; grid-template-columns: 200px minmax(0, 1fr); grid-template-rows: auto minmax(0, 1fr); height: calc(100vh / var(--settings-zoom, 1)); background: var(--karatala-color-background); color: var(--karatala-color-text); }
  .title-bar { grid-column: 1 / -1; display: flex; flex-direction: column; }
  /* The AHK window has no native caption (-Caption), so the title bar is the drag area. */
  .title-bar :global(.window-heading) { -webkit-app-region: drag; }
  .title-bar :global(.window-heading button), .title-bar :global(.window-heading input) { -webkit-app-region: no-drag; }
  /* The key search button sits right after the search box, as one group. */
  .title-search { display: flex; align-items: center; gap: 4px; width: 100%; }
  .preview-note { padding: 2px 8px; border-radius: var(--karatala-radius-control, 5px); color: var(--karatala-color-muted); font-size: var(--ui-font-small); white-space: nowrap; min-width: 0; overflow: hidden; text-overflow: ellipsis; background: color-mix(in srgb, var(--karatala-color-text) 7%, transparent); }
  .window-title { flex: 1; min-width: 0; padding-left: 8px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: var(--ui-weight-strong); }
  .title-bar :global(.window-heading-actions) { display: flex; align-items: center; gap: 4px; min-width: 0; }
  .title-bar :global(.preview-reset) { flex-shrink: 0; white-space: nowrap; }
  .settings-nav { display: flex; flex-direction: column; gap: 2px; padding: 8px; overflow: auto; }
  /* Navigation rows: UiButton variant="row" has no button look, so the row draws its own surface. Keyboard focus is a bottom line in the edge color, as for other flat buttons. */
  /* Each row has a 16 px icon and a label; a long label is cut with an ellipsis, the icon stays. */
  .settings-nav :global(.nav-item) { display: flex; align-items: center; gap: 8px; width: 100%; padding: 7px 10px; border-radius: var(--karatala-radius-control, 5px); color: var(--karatala-color-text); background: transparent; text-align: left; overflow: hidden; white-space: nowrap; }
  .nav-label { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
  .settings-nav :global(.nav-item:hover:where([data-ui-hover="true"] *)) { background: var(--theme-workbench-hover); }
  .settings-nav :global(.nav-item[aria-current="page"]) { color: var(--karatala-color-on-accent); background: var(--karatala-color-accent); }
  .settings-nav :global(.nav-item:focus-visible) { outline: none; box-shadow: inset 0 -2px 0 var(--karatala-color-edge); }
  .settings-content { min-width: 0; overflow: auto; padding: 8px 24px 24px; }
  .settings-content.logs-layout { display: flex; flex-direction: column; overflow: hidden; }
  @media (max-width: 620px) { .settings-window { grid-template-columns: 150px minmax(0, 1fr); } .settings-content { padding: 8px 12px 16px; } }
  /* A narrow window shows the pages as one scrolling row above the content. */
  @media (max-width: 480px) {
    .settings-window { grid-template-columns: minmax(0, 1fr); grid-template-rows: auto auto minmax(0, 1fr); }
    .settings-nav { flex-direction: row; overflow-x: auto; padding: 4px 8px; }
    .settings-nav :global(.nav-item) { width: auto; flex: 0 0 auto; }
  }
</style>
