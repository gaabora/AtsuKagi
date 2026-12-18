<script lang="ts">
  // Shows the open confirmation with KoMandir ConfirmPopover. Escape, Cancel and an outside click leave the setting unchanged.
  import ConfirmPopover from "@karatala/ui/UiConfirmPopover.svelte";
  import { confirmation } from "./confirm.svelte";

  const open = $derived(confirmation.current);
</script>

{#if open}
  {#key open}
    <ConfirmPopover
      label={open.label}
      message={open.message}
      confirmLabel={open.confirmLabel}
      cancelLabel={open.cancelLabel ?? "Cancel"}
      left={open.left}
      top={open.top}
      trigger={open.trigger}
      pending={open.pending}
      error={open.error}
      onConfirm={() => confirmation.confirm()}
      onClose={() => confirmation.close()}
      onFocusReturn={() => { if (open.trigger?.isConnected) open.trigger.focus(); }} />
  {/key}
{/if}
