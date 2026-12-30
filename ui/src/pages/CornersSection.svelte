<script lang="ts">
  // The "Corners" part of the page Hot Corners: a picture of a screen with its four corners, and the action of each one below.
  // A corner with an action is colored. A click on a corner goes to its row.
  import ActionChoices from "../actions/ActionChoices.svelte";
  import { actionWords } from "../actions/actionForm";
  import { trayActionOptions, trayChoice, trayValue } from "../settings/trayActions";
  import type { SettingsStore } from "../settings/store.svelte";
  import type { FieldDescriptor } from "../settings/types";

  let { store, pluginId, fields }: { store: SettingsStore; pluginId: string; fields: FieldDescriptor[] } = $props();
  let node = $state<HTMLElement | null>(null);

  const corners = $derived(fields.map(field => {
    const text = trayValue(field);
    const choice = trayChoice(text, store.actionLookup);
    const name = trayActionOptions(store.actionCatalog, choice).find(option => option.value === choice)?.label ?? text;
    const words = store.actionLookup(choice) ? actionWords(text, store.actionLookup) : "";
    // The group in front of the name ("Windows: Close window") has no room in the picture.
    return { key: field.key, label: field.label || field.key, on: text !== "none", name: name.replace(/^[^:]*: /, ""), title: words ? `${name}, ${words}` : name };
  }));

  function goTo(key: string): void {
    const row = node?.querySelector<HTMLElement>(`.tray-row[data-tray-key="${key}"]`);
    row?.scrollIntoView({ block: "nearest" });
    row?.querySelector<HTMLElement>("button")?.focus({ preventScroll: true });
  }
</script>

<section bind:this={node} class="settings-group" data-section-id="Corners">
  <h2>Corners</h2>
  <div class="corner-screen" role="group" aria-label="The corners of the screen">
    {#each corners as corner (corner.key)}
      <button type="button" class="corner" class:on={corner.on} data-corner={corner.key} title={corner.title} aria-label={`${corner.label}: ${corner.title}`} onclick={() => goTo(corner.key)}>
        <span class="corner-name">{corner.on ? corner.name : "–"}</span>
      </button>
    {/each}
  </div>
  <ActionChoices {store} {fields} what="corner" errorKey={field => `plugin:${pluginId}:${field.key}`} onSave={(field, value) => store.savePluginFieldResult(pluginId, field, value)} />
</section>

<style>
  .corner-screen { position: relative; box-sizing: border-box; width: min(100%, 320px); aspect-ratio: 16 / 9; margin: 10px auto 14px; border: 2px solid color-mix(in srgb, var(--karatala-color-text) 35%, transparent); border-radius: 6px; background: color-mix(in srgb, var(--karatala-color-text) 5%, transparent); }
  .corner { position: absolute; display: flex; width: 48%; height: 46%; padding: 6px 8px; border: 0; background: transparent; color: var(--karatala-color-muted); font: inherit; font-size: var(--ui-font-small); cursor: pointer; }
  .corner::before { position: absolute; width: 14px; height: 14px; background: color-mix(in srgb, var(--karatala-color-text) 22%, transparent); content: ""; }
  .corner.on { color: var(--karatala-color-text); }
  .corner.on::before { background: var(--theme-status-left); }
  .corner:hover::before, .corner:focus-visible::before { width: 20px; height: 20px; }
  .corner:focus-visible { outline: 2px solid var(--theme-status-left); outline-offset: -4px; }
  .corner-name { display: -webkit-box; overflow: hidden; max-width: 100%; padding: 12px 6px; line-clamp: 2; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow-wrap: anywhere; }
  .corner[data-corner="TopLeft"] { top: 0; left: 0; text-align: left; }
  .corner[data-corner="TopLeft"]::before { top: 0; left: 0; border-radius: 3px 0 100%; }
  .corner[data-corner="TopRight"] { top: 0; right: 0; justify-content: flex-end; text-align: right; }
  .corner[data-corner="TopRight"]::before { top: 0; right: 0; border-radius: 0 3px 0 100%; }
  .corner[data-corner="BottomLeft"] { bottom: 0; left: 0; align-items: flex-end; text-align: left; }
  .corner[data-corner="BottomLeft"]::before { bottom: 0; left: 0; border-radius: 0 100% 0 3px; }
  .corner[data-corner="BottomRight"] { right: 0; bottom: 0; align-items: flex-end; justify-content: flex-end; text-align: right; }
  .corner[data-corner="BottomRight"]::before { right: 0; bottom: 0; border-radius: 100% 0 3px; }
</style>
