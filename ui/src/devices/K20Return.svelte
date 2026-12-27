<script lang="ts">
  // The way back to the normal keys of the Huion K20 after Haribol used its raw mode.
  import Button from "@karatala/ui/UiButton.svelte";
  import type { DeviceStore } from "./store.svelte";

  let { store }: { store: DeviceStore } = $props();
  const k20 = $derived(store.state!.k20);
  const STEPS = ["Unplug the USB cable of the K20.", "Turn the K20 off.", "Connect it to the same USB port and turn it on.", "Check that its normal keys work."];
  let wantsBack = $state(false);
  const isOpen = $derived(wantsBack || k20.step === "connect" || k20.step === "check");
  /** The steps before this one are done. */
  const place = $derived(k20.step === "check" ? 3 : k20.step === "connect" ? 1 : 0);
</script>

<section class="k20-return" aria-label="Normal keys of the K20">
  <div class="line">
    <span>{k20.status}</span>
    {#if !isOpen && k20.isReadable}<Button data-k20-back="" onclick={() => { wantsBack = true; void store.call("ReleaseK20"); }}>Give its keys back</Button>{/if}
  </div>
  {#if isOpen}
    <ol>{#each STEPS as step, idx (step)}<li class:done={idx < place} aria-current={idx === place ? "step" : undefined}>{step}</li>{/each}</ol>
    <Button tone="primary" disabled={!k20.canConfirm} data-k20-confirm="" onclick={() => void store.call("ConfirmK20")}>The keys work</Button>
  {/if}
</section>

<style>
  .k20-return { margin: 4px 0 10px; padding: 8px 12px; border-left: 3px solid var(--karatala-color-accent); background: color-mix(in srgb, var(--karatala-color-accent) 10%, transparent); }
  .line { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 12px; }
  ol { margin: 8px 0; padding-left: 22px; }
  li { padding: 1px 0; }
  li.done { color: var(--karatala-color-muted); text-decoration: line-through; }
  li[aria-current="step"] { font-weight: var(--ui-weight-strong); }
</style>
