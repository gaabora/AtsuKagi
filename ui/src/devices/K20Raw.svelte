<script lang="ts">
  // The one place that asks the Huion K20 for its raw mode. The change stays in the device until its cable is out and its power is off, so the user confirms it.
  import Button from "@karatala/ui/UiButton.svelte";
  import { isOk } from "../host/HostBridge";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { DeviceStore } from "./store.svelte";

  let { store }: { store: DeviceStore } = $props();

  function ask(trigger: HTMLElement): void {
    confirmation.ask({ label: "Switch the K20 to raw mode?", message: "Its normal keys stop, and Haribol gets its buttons and dial. To get the keys back, unplug the USB cable and turn the K20 off.", confirmLabel: "Switch", trigger, run: async () => { const reply = await store.call("UseK20Raw"); return { ok: isOk(reply), error: reply.error }; } });
  }
</script>

<section class="k20-raw" aria-label="Raw mode of the K20">
  <span>Haribol can read the K20 only in its raw mode.</span>
  <Button disabled={store.state!.isSuspended} data-k20-raw="" onclick={(event: MouseEvent) => ask(event.currentTarget as HTMLElement)}>Raw mode</Button>
</section>

<style>
  .k20-raw { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 12px; margin-top: 10px; padding: 8px 12px; border-radius: var(--karatala-radius-control, 5px); background: color-mix(in srgb, var(--karatala-color-text) 6%, transparent); }
</style>
