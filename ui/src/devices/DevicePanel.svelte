<script lang="ts">
  // The chosen device: start and stop, its buttons with their actions, and behind two more tabs its profile and the check of the main keyboard.
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import AssignmentList from "./AssignmentList.svelte";
  import { ICONS } from "./icons";
  import K20Raw from "./K20Raw.svelte";
  import K20Return from "./K20Return.svelte";
  import KeyboardCheckPanel from "./KeyboardCheckPanel.svelte";
  import OwnKeys from "./OwnKeys.svelte";
  import ProfilePanel from "./ProfilePanel.svelte";
  import type { DeviceStore } from "./store.svelte";

  let { store }: { store: DeviceStore } = $props();
  type Tab = "buttons" | "profile" | "keyboard";
  const TABS = [{ value: "buttons" as const, label: "Buttons and their actions", text: "buttons" }, { value: "profile" as const, label: "Profile: name the controls that the device does not describe", text: "profile" }, { value: "keyboard" as const, label: "Key protection: check the main keyboard", text: "key protection" }];
  let tab = $state<Tab>("buttons");
  const now = $derived(store.state!);
  const group = $derived(store.group);
  /** A K20 sends its buttons only in its raw mode. */
  const needsRaw = $derived(!!group?.isK20 && !now.k20.isPending);

  async function open(next: Tab): Promise<void> {
    if (next === tab || !await store.canLeave()) return;
    if (now.assignment || now.profile || now.protection) await store.call("StopEditing");
    tab = next;
  }
</script>

{#if now.k20.isPending || !now.k20.isReadable}<K20Return {store} />{/if}
<p class={["status", now.isProblem && "problem"]} role={now.isProblem ? "alert" : "status"}>{store.error || now.status}</p>

{#if group}
  <header class="device-head">
    <h1 title={group.inputs.map(input => `#${input.number} ${input.role}`).join("\n")}>{group.name}</h1>
    {#if now.isSuspended}<span class="chip">Haribol is off</span>{:else if store.isGroupRunning}<span class={["chip", now.isActive && "on"]} title={now.actions}>{now.isActive ? "actions on" : "actions off"}</span>{/if}
    <div class="head-buttons">
      <Button variant="icon" tone="primary" path={ICONS.start} label={store.isGroupRunning ? "Start again" : "Start"} disabled={now.isSuspended || needsRaw} data-start="" onclick={() => void store.call("Start")} />
      <Button variant="icon" filled path={ICONS.stop} label="Stop this device" disabled={!store.isGroupRunning} data-stop="" onclick={() => void store.call("StopDevice")} />
    </div>
  </header>
  {#if needsRaw && now.k20.isReadable}<K20Raw {store} />{/if}
  <div class="tabs"><SegmentedControl label="Part of the device" value={tab} options={TABS} onChange={next => void open(next)} /></div>
  {#key group.id}
    {#if tab === "buttons"}
      {#if group.canOwnKeys}<OwnKeys {store} {group} />{/if}
      <AssignmentList {store} />
    {:else if tab === "profile"}<ProfilePanel {store} {group} />
    {:else}<KeyboardCheckPanel {store} {group} />{/if}
  {/key}
{:else}
  <p class="hint">Choose a device on the left. Its normal keys and movements keep working.</p>
{/if}

<style>
  .status { min-height: 18px; margin: 4px 0 8px; color: var(--karatala-color-muted); }
  .status.problem { color: var(--delete); }
  .hint { color: var(--karatala-color-muted); }
  .device-head { display: flex; align-items: center; gap: 10px; }
  .device-head h1 { min-width: 0; margin: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 17px; font-weight: var(--ui-weight-strong); }
  .chip { flex: none; padding: 2px 8px; border-radius: var(--karatala-radius-control, 5px); font-size: var(--ui-font-small); background: color-mix(in srgb, var(--karatala-color-text) 9%, transparent); }
  .chip.on { background: color-mix(in srgb, var(--theme-status-newer) 28%, transparent); }
  .head-buttons { display: flex; gap: 6px; margin-left: auto; }
  .tabs { display: flex; margin: 12px 0; }
</style>
