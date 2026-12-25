<script lang="ts">
  import Button from "@karatala/ui/UiButton.svelte";
  import TextInput from "@karatala/ui/UiTextInput.svelte";
  import { tick, untrack } from "svelte";

  // A small question above the panel: a text, some fields, and two buttons. Enter confirms, Escape cancels.
  // onConfirm gets the field values in order. It returns a text when it refuses them; the dialog shows that text and stays.
  type Field = { label: string; type?: "text" | "password"; value?: string };
  let { title, message = "", error = "", fields = [], confirmLabel = "OK", danger = false, onConfirm, onCancel }: { title: string; message?: string; error?: string; fields?: Field[]; confirmLabel?: string; danger?: boolean; onConfirm(values: string[]): string | void; onCancel(): void } = $props();
  // The fields do not change while the dialog is open.
  let values = $state<string[]>(untrack(() => fields.map(field => field.value ?? "")));
  let refused = $state("");
  let box = $state<HTMLFormElement>();

  $effect(() => { void tick().then(() => (box?.querySelector<HTMLElement>("input") ?? box?.querySelector<HTMLElement>("button.confirm"))?.focus()); });

  function confirm(event: Event): void {
    event.preventDefault();
    refused = onConfirm(values) ?? "";
  }

  function onKey(event: KeyboardEvent): void {
    // The keys of the panel do not work under the dialog.
    event.stopPropagation();
    if (event.key === "Escape") onCancel();
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="ask-shade" onkeydown={onKey} onpointerdown={event => { if (event.target === event.currentTarget) onCancel(); }}>
  <div class="ask-box" role="dialog" aria-label={title}>
  <form class="ask" bind:this={box} onsubmit={confirm}>
    <h3>{title}</h3>
    {#if message}<p>{message}</p>{/if}
    {#each fields as field, idx (field.label)}
      <label><span>{field.label}</span><TextInput type={field.type ?? "text"} bind:value={values[idx]} autocomplete="off" spellcheck={false} /></label>
    {/each}
    {#if refused || error}<p class="error" role="alert">{refused || error}</p>{/if}
    <div class="ask-buttons">
      <Button onclick={onCancel}>Cancel</Button>
      <Button type="submit" class="confirm" tone={danger ? "danger" : "primary"}>{confirmLabel}</Button>
    </div>
  </form>
  </div>
</div>

<style>
  .ask-shade { position: fixed; inset: 0; z-index: 50; display: grid; place-items: center; padding: 16px; background: rgb(0 0 0 / 45%); }
  .ask-box { width: min(320px, 100%); }
  .ask { display: flex; flex-direction: column; gap: 10px; padding: 16px; border-radius: var(--karatala-radius-popup, 8px); background: var(--karatala-color-surface); box-shadow: 0 10px 30px rgb(0 0 0 / 45%); }
  h3 { margin: 0; font-size: 15px; font-weight: var(--ui-weight-strong); }
  p { margin: 0; color: var(--karatala-color-muted); }
  label { display: flex; flex-direction: column; gap: 4px; }
  label span { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .error { color: var(--theme-status-error, #ef7272); }
  .ask-buttons { display: flex; justify-content: flex-end; gap: 8px; margin-top: 4px; }
</style>
