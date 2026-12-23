<script lang="ts">
  // Shows the open confirmation with KoMandir ConfirmPopover. Escape, Cancel and an outside click leave the setting unchanged.
  // The unsaved changes prompt has three answers (Save, Discard, Cancel), so it uses UiMiniPopup with three buttons. See ui/AGENTS.md, Candidates for karatala-ts.
  import ConfirmPopover from "@karatala/ui/UiConfirmPopover.svelte";
  import MiniPopup from "@karatala/ui/UiMiniPopup.svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import { confirmation } from "./confirm.svelte";

  const open = $derived(confirmation.current);
  const leave = $derived(confirmation.leave);
</script>

{#if open}
  {#key open}
    <!-- The trigger is kept here: after close, open is null when the focus comes back. -->
    {@const trigger = open.trigger}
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
      onFocusReturn={() => { if (trigger?.isConnected) trigger.focus(); }} />
  {/key}
{/if}

{#if leave}
  {#key leave.id}
    {@const trigger = leave.trigger}
    <MiniPopup title={leave.label} trigger={leave.trigger?.isConnected ? leave.trigger : null} anchorPoint={leave.trigger?.isConnected ? undefined : { x: window.innerWidth / 2 - 160, y: 80 }} pending={leave.pending} initialFocus="[data-leave-save]" class="leave-prompt" onClose={() => { void confirmation.answerLeave("cancel"); }} onFocusReturn={() => { if (trigger?.isConnected) trigger.focus(); }}>
      <p class="leave-message">{leave.message}</p>
      <div class="leave-buttons">
        <Button disabled={leave.pending} onclick={() => confirmation.answerLeave("cancel")}>Cancel</Button>
        <Button tone="danger" disabled={leave.pending} onclick={() => confirmation.answerLeave("discard")}>Discard</Button>
        <Button tone="primary" data-leave-save="" disabled={leave.pending} onclick={() => confirmation.answerLeave("save")}>{leave.pending ? "Saving..." : "Save"}</Button>
      </div>
    </MiniPopup>
  {/key}
{/if}

<style>
  .leave-message { margin: 0 0 12px; }
  .leave-buttons { display: flex; justify-content: flex-end; gap: 8px; }
</style>
