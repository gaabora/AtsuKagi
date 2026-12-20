<script lang="ts">
  import UiButton from "@karatala/ui/UiButton.svelte";
  import { send } from "./host.ts";
  import type { Cell } from "./model.ts";

  // The name and the color of a workspace. Each change is saved at once.
  let { cell, onDone }: { cell: Cell; onDone(): void } = $props();
  const colors = ["", "E05A5A", "E0903A", "C9A92C", "49A84A", "2FA3A0", "4C8DFF", "8A6BE8", "D15FA8"];
  const look = (name: string, color: string) => send({ type: "command", name: "look", workspace: cell.workspace, value: name, color });
</script>

<div class="look">
  <input value={cell.name} maxlength="40" placeholder="Workspace name" aria-label="Workspace name" spellcheck="false"
    oninput={event => look(event.currentTarget.value, cell.color)} onkeydown={event => { if (event.key === "Enter") { event.currentTarget.blur(); onDone(); } }} />
  <div class="colors" role="group" aria-label="Workspace color">
    {#each colors as color (color)}
      <UiButton variant="unstyled" class={`swatch ${cell.color.toUpperCase() === color ? "chosen" : ""}`} label={color ? `Color ${color}` : "No color"} style={color ? `--swatch:#${color}` : ""} onclick={() => look(cell.name, color)}>{color ? "" : "×"}</UiButton>
    {/each}
  </div>
</div>

<style>
  .look { display: grid; gap: 8px; padding: 6px 8px; }
  input { width: 100%; height: 27px; padding: 0 8px; border: 0; border-radius: var(--karatala-radius-field, 6px); outline: none; background: var(--theme-workbench-input); color: inherit; }
  input:focus { box-shadow: inset 0 -2px 0 var(--theme-workbench-accent); }
  .colors { display: flex; gap: 4px; }
  .colors :global(button.swatch.swatch) { display: grid; place-items: center; width: 22px; height: 22px; padding: 0; border: 0; border-radius: 4px; background: var(--swatch, var(--theme-workbench-raised)); color: inherit; cursor: pointer; }
  .colors :global(button.swatch.chosen) { box-shadow: inset 0 0 0 2px var(--theme-workbench-foreground); }
</style>
