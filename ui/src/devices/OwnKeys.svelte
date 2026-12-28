<script lang="ts">
  // The option of a device: its key combinations and media keys go only to Haribol. The core and its keyboard hook do it (native/core/src/device_own_keys.rs).
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import { isOk } from "../host/HostBridge";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { DeviceStore } from "./store.svelte";
  import type { DeviceGroup } from "./types";

  let { store, group }: { store: DeviceStore; group: DeviceGroup } = $props();
  let place = $state<HTMLElement>();

  function change(isOn: boolean): void {
    if (!isOn) { void store.call("SetOwnKeys", false); return; }
    confirmation.ask({
      label: "Only for Haribol?",
      message: `Other programs will not get the media keys of ${group.name} and its key combinations with Ctrl, Alt or Win. On a normal keyboard these are also Ctrl+C and Alt+Tab. Stop ends it at once.`,
      confirmLabel: "Turn on",
      trigger: place ?? null,
      run: async () => { const reply = await store.call("SetOwnKeys", true); return { ok: isOk(reply), error: reply.error }; },
    });
  }
</script>

<div class="own-keys" data-own-keys="" bind:this={place}>
  <Switch compact checked={group.hasOwnKeys} label="Key combinations and media keys only for Haribol" disabled={!store.isGroupRunning} onChange={change} />
  <span class="words">
    <span>Key combinations and media keys only for Haribol (trial)</span>
    <small>
      {#if group.areKeysHeld}On: they do only what you assign below.
      {:else if group.hasOwnKeys}Works after Start.
      {:else if store.isGroupRunning}For example Win+D and Browser Home of a mouse.
      {:else}Click Start to change it.{/if}
      Single keys, such as A or F5 of a second keyboard, are not blocked by this.
    </small>
  </span>
</div>

<style>
  .own-keys { display: flex; align-items: flex-start; gap: 10px; margin: 0 0 12px; padding: 0 8px; }
  .words { display: grid; gap: 2px; min-width: 0; }
  .words small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
</style>
