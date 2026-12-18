<script lang="ts">
  import SettingsSections from "./SettingsSections.svelte";
  import type { SettingsStore } from "../settings/store.svelte";

  let { store }: { store: SettingsStore } = $props();
  const page = $derived(store.state?.generalPage);
</script>

<header class="page-header">
  <h1>{page?.title || "General"}</h1>
  {#if page?.description}<p>{page.description}</p>{/if}
</header>
<SettingsSections sections={page?.sections ?? []} scope="general" errorFor={field => store.errors[`general:${field.key}`]} onSave={(field, value) => store.saveGeneralField(field, value)} />
