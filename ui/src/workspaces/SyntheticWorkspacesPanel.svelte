<script lang="ts">
  // Workspace status, the two window actions, the 3 x 3 map of the eight workspaces (name and color), and automatic window exclusions.
  import { untrack } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import ColorPicker from "@karatala/ui/UiColorPicker.svelte";
  import { browserColorSampler } from "@karatala/ui/color-sampler.ts";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import { WorkspacesModel, gridCells, neighborCell } from "./workspaces.svelte";
  import type { SettingsStore } from "../settings/store.svelte";

  let { store }: { store: SettingsStore } = $props();
  const ids = $props.id();
  const colorSampler = browserColorSampler();
  const model = new WorkspacesModel(untrack(() => store.host));

  $effect(() => {
    const state = store.state;
    const page = state?.plugins?.pages?.find(entry => entry.id === "SyntheticWorkspaces");
    const enabled = !(page?.enabled === false || page?.enabled === 0 || (state?.plugins?.disabled ?? []).some(pluginId => `${pluginId}`.toLowerCase() === "syntheticworkspaces"));
    const settings = state?.syntheticWorkspaces;
    untrack(() => model.applyState(settings, enabled));
  });

  const messages = $derived(model.messages);
  const cells = $derived(gridCells(model.rows));

  function gridKey(event: KeyboardEvent) {
    const input = event.target;
    if (!(input instanceof HTMLInputElement) || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    const key = event.key;
    if (key !== "ArrowUp" && key !== "ArrowDown" && key !== "ArrowLeft" && key !== "ArrowRight") return;
    const collapsed = input.selectionStart === input.selectionEnd;
    if (key === "ArrowLeft" && !(collapsed && input.selectionStart === 0)) return;
    if (key === "ArrowRight" && !(collapsed && input.selectionEnd === input.value.length)) return;
    const cell = input.closest<HTMLElement>("[data-cell]");
    const next = cell ? neighborCell(Number(cell.dataset.cell), key) : null;
    const target = next === null ? null : cell!.parentElement?.querySelector<HTMLInputElement>(`[data-cell="${next}"] input[data-field="${input.dataset.field}"]`);
    if (!target) return;
    event.preventDefault();
    target.focus();
    target.select();
  }
</script>

{#if model.visible}
    <section class="settings-group workspaces-panel" aria-labelledby={`${ids}-title`}>
      <h2 id={`${ids}-title`}>Workspaces</h2>
      <p class="sw-status" role="status">{model.status}</p>
      {#if messages.message}<p class="sw-note">{messages.message}</p>{/if}
      {#if messages.errors.length}<p class="sw-error" role="alert">{messages.errors.join("\n")}</p>{/if}
      <div class="sw-toolbar">
        <Button tone="primary" disabled={!model.canRun("overview")} onclick={() => model.runAction("overview")}>Open overview</Button>
        <Button disabled={!model.canRun("restore")} onclick={() => model.runAction("restore")}>Restore all windows</Button>
      </div>
      {#if messages.reason}<p class="sw-note">{messages.reason}</p>{/if}

      <!-- The 3 x 3 map of the overview: rows nw n ne / w (Control Center) e / sw s se.
           Up and Down move to the same field of the next cell; Left and Right do too at the edge of the text. -->
      <div class="sw-grid" role="group" aria-label="Workspace names and colors">
        {#each cells as row, index (row?.id ?? `center-${index}`)}
          {#if row}
            <div class="sw-cell" data-workspace-id={row.id} data-cell={index} role="group" aria-label={row.label} style:--sw-color={model.swatch(row)}>
              <!-- Color band: room for a wallpaper preview later. -->
              <div class="sw-preview" aria-hidden="true"><span class="sw-badge">{row.badge}</span></div>
              <div class="sw-head">
                <span class="sw-label">{row.label}</span>
                <Button variant="icon" filled={false} size={24} label={`Reset ${row.label} name and color`} title="Reset name and color" disabled={!model.editable} onclick={() => model.save(row.id, true)}>
                  <Icon name="navigation.reload" size={14} />
                </Button>
              </div>
              <input type="text" data-field="customName" onkeydown={gridKey} value={row.name} placeholder={row.namePlaceholder || "Name"} disabled={!model.editable} aria-label={`${row.label} name`} aria-describedby={`${ids}-${row.id}-error`}
                onfocus={() => row.focused = "customName"} onblur={() => row.focused = null}
                oninput={event => model.input(row.id, "customName", event.currentTarget.value)}
                onchange={event => model.commit(row.id, "customName", event.currentTarget.value)} />
              <span class="sw-color">
                <input type="text" data-field="customColor" onkeydown={gridKey} value={row.color} placeholder={row.defaultColor} disabled={!model.editable} spellcheck="false" aria-label={`${row.label} color`} aria-invalid={row.error ? "true" : undefined} aria-describedby={`${ids}-${row.id}-error`}
                  onfocus={() => row.focused = "customColor"} onblur={() => row.focused = null}
                  oninput={event => model.input(row.id, "customColor", event.currentTarget.value)}
                  onchange={event => model.commit(row.id, "customColor", event.currentTarget.value)} />
                {#if model.editable}<ColorPicker label={`Choose ${row.label} color`} value={model.swatch(row) === "transparent" ? "#000000" : model.swatch(row)} {colorSampler} onChange={next => model.commit(row.id, "customColor", next)} />{/if}
              </span>
              <p class="sw-error" id={`${ids}-${row.id}-error`} role="alert">{row.error}</p>
            </div>
          {:else}
            <div class="sw-cell sw-center" aria-hidden="true"><span>Control Center</span></div>
          {/if}
        {/each}
      </div>

      <details class="sw-exclusions">
        <summary>Automatic window exclusions</summary>
        <p class="sw-note">Child controls, internal windows, hidden and tool windows, windows without a usable frame, and windows that cannot be read or do not respond are not placed. Edit your own rules under Window exclusions below.</p>
        <p>{model.exclusionsText}</p>
      </details>
    </section>
{/if}

<style>
  .sw-status { margin: 4px 0; font-weight: var(--ui-weight-strong); }
  .sw-note { margin: 4px 0; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); }
  .sw-error { margin: 4px 0; color: var(--delete); white-space: pre-line; font-size: var(--ui-font-small); }
  .sw-error:empty { display: none; }
  .sw-toolbar { display: flex; flex-wrap: wrap; gap: 8px; margin: 10px 0 4px; }
  .workspaces-panel { container-type: inline-size; }
  .sw-grid { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 8px; max-width: 720px; margin: 12px 0; }
  .sw-cell { display: grid; align-content: start; gap: 5px; min-width: 0; padding: 6px; border-radius: var(--karatala-radius-control, 5px); background: var(--theme-workbench-raised); }
  .sw-cell input { width: 100%; min-width: 0; box-sizing: border-box; }
  .sw-preview { position: relative; height: 22px; border-radius: var(--karatala-radius-mark, 4px); background: var(--sw-color); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--theme-workbench-border) 60%, transparent); }
  .sw-badge { position: absolute; left: 4px; top: 50%; translate: 0 -50%; font-size: 13px; line-height: 1; }
  .sw-head { display: flex; align-items: center; justify-content: space-between; gap: 4px; min-height: 24px; }
  .sw-label { overflow: hidden; font-size: var(--ui-font-small); font-weight: var(--ui-weight-strong); text-overflow: ellipsis; white-space: nowrap; }
  .sw-color { display: flex; align-items: center; gap: 4px; min-width: 0; }
  .sw-center { display: grid; place-items: center; min-height: 64px; background: transparent; color: var(--theme-workbench-muted); font-size: var(--ui-font-small); text-align: center; }
  /* A narrow window: one column in the order of the map, without the middle cell. */
  @container (max-width: 460px) {
    .sw-grid { grid-template-columns: minmax(0, 1fr); }
    .sw-center { display: none; }
  }
  .sw-exclusions summary { cursor: pointer; color: var(--theme-workbench-muted); }
  .sw-exclusions p:last-child { margin: 4px 0 8px; }
</style>
