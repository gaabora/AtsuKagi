<script lang="ts">
  // A plugin page built from its settings descriptor, with its actions and Reset All.
  // Pages without fields have no Reset All; pages without fields or actions show an empty-state message.
  import Button from "@karatala/ui/UiButton.svelte";
  import SettingsSections from "./SettingsSections.svelte";
  import PluginActions from "./PluginActions.svelte";
  import SyntheticWorkspacesPanel from "../workspaces/SyntheticWorkspacesPanel.svelte";
  import AutomationsPanel from "../automations/AutomationsPanel.svelte";
  import MetricsPanel from "../metrics/MetricsPanel.svelte";
  import SwapRulesPanel from "../swap/SwapRulesPanel.svelte";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { SettingsStore } from "../settings/store.svelte";
  import type { SettingsPageDescriptor } from "../settings/types";

  let { store, page }: { store: SettingsStore; page: SettingsPageDescriptor } = $props();
  const hasFields = $derived((page.sections ?? []).some(section => section.fields?.length));
  const actions = $derived(page.actions ?? []);
  const isAutomations = $derived(page.id === "Automations");

  function askResetAll(trigger: HTMLElement): void {
    confirmation.ask({
      label: "Reset all settings?",
      message: `Every ${page.title || page.id} setting returns to its default value. Hotkeys of actions stay assigned.`,
      confirmLabel: "Reset All",
      trigger,
      run: async () => {
        const failed = await store.resetPluginFields(page);
        return failed ? { ok: false, error: `${failed} setting${failed === 1 ? " was" : "s were"} not reset. The error is shown under each one.` } : { ok: true };
      },
    });
  }
</script>

<header class="page-header">
  <h1>{page.title || page.id}</h1>
  {#if page.description}<p>{page.description}</p>{/if}
</header>

{#if page.id === "SyntheticWorkspaces"}<SyntheticWorkspacesPanel {store} />{/if}

{#if isAutomations}
  <AutomationsPanel {store} {page} />
{:else}
  {#if hasFields}
    <SettingsSections sections={page.sections ?? []} scope="plugin" pluginId={page.id} errorFor={field => store.errors[`plugin:${page.id}:${field.key}`]} onSave={(field, value) => store.savePluginField(page.id, field, value)} />
  {/if}
  {#if page.id === "SwapButtonsHandler"}<SwapRulesPanel {store} />{/if}
  {#if actions.length}<PluginActions pluginId={page.id} {actions} />{/if}
  {#if !hasFields && !actions.length && page.id !== "MetricsLogger" && page.id !== "SwapButtonsHandler"}<p class="empty-page">This plugin has no configurable settings.</p>{/if}
  {#if page.id === "MetricsLogger"}<MetricsPanel {store} />{/if}
{/if}

{#if hasFields && !isAutomations}
  <footer class="page-footer">
    <Button tone="danger" onclick={event => askResetAll(event.currentTarget)}>Reset All</Button>
  </footer>
{/if}
