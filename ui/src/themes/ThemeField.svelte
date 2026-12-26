<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import UiThemeSelect from "@karatala/ui/UiThemeSelect.svelte";
  import type { SettingsStore } from "../settings/store.svelte";
  import { modeForPalette } from "./ownThemes";

  // The Theme row of General: the built-in themes, the own themes and the button of the theme editor.
  let { store }: { store: SettingsStore } = $props();
  const field = $derived(store.themeField);
  const error = $derived(store.errors["general:DarkTheme"]);
</script>

{#if field}
  <div class="setting-row" data-field-key={field.key}>
    <div class="setting-meta"><span class="setting-label">{field.label || field.key}</span>{#if field.description}<small class="setting-description">{field.description}</small>{/if}</div>
    <div class="setting-control">
      <UiThemeSelect label={`${field.label || field.key}`} selection={store.theme} modes={store.themeModes} modeFor={modeForPalette} list={store.themeList} onChange={selection => store.saveTheme(selection)} />
      <Button onclick={() => { store.themeEditorOpen = true; }}>Theme editor…</Button>
    </div>
    {#if error}<p class="setting-error" role="alert">{error}</p>{/if}
  </div>
{/if}

<style>
  .setting-row { display: grid; grid-template-columns: minmax(0, 1fr) minmax(220px, 440px); align-items: center; gap: 4px 24px; min-height: 36px; padding: 5px var(--card-pad, 8px); }
  .setting-meta { display: grid; gap: 3px; min-width: 0; }
  .setting-label { color: var(--karatala-color-text); }
  .setting-description { color: var(--karatala-color-muted); font-size: var(--ui-font-small); line-height: 1.4; }
  .setting-control { display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: center; gap: 6px; min-width: 0; }
  .setting-error { grid-column: 1 / -1; margin: 0; color: var(--delete); font-size: var(--ui-font-small); }
  @media (max-width: 560px) { .setting-row { grid-template-columns: minmax(0, 1fr); } }
  /* In a narrow card too, as the path rows of SettingsField: the theme list and its button need the room. */
  @container (max-width: 620px) { .setting-row { grid-template-columns: minmax(0, 1fr); } }
</style>
