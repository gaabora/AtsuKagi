<script lang="ts">
  import SettingsSections from "./SettingsSections.svelte";
  import TrayIconSection from "./TrayIconSection.svelte";
  import { TRAY_SECTION } from "../settings/trayActions";
  import type { SettingsStore } from "../settings/store.svelte";

  let { store }: { store: SettingsStore } = $props();
  const page = $derived(store.state?.generalPage);
  const trayFields = $derived(page?.sections?.find(section => section.id === TRAY_SECTION)?.fields ?? []);
</script>

<header class="page-header">
  <h1>{page?.title || "General"}</h1>
  {#if page?.description}<p>{page.description}</p>{/if}
</header>
<SettingsSections sections={page?.sections?.filter(section => section.id !== TRAY_SECTION) ?? []} scope="general" errorFor={field => store.errors[`general:${field.key}`]} onSave={(field, value) => store.saveGeneralField(field, value)} />
{#if trayFields.length}<TrayIconSection {store} fields={trayFields} />{/if}
