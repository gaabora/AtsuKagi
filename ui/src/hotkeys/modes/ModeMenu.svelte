<script lang="ts">
  // The menu of a hotkey mode: the title of the level, a hint line, and the keys as a keyboard or as a list. The same component draws the
  // menu window of both hosts (ModeMenuPage.svelte), the browser sample, and the keyboard editor of the settings page.
  // Inside a key the action name is the main text, left aligned; the key letter is quiet at the top right, with the Russian letter of the
  // same key smaller beside it. The key hints (keyHints.ts) use it too, as a picture only: they have no Escape, but a row for the mouse.
  // A key that opens the next level has › at the bottom right. Keys with nothing to do are flat and quiet.
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import KeyboardBoard, { type BoardDrag, type BoardKeyState } from "../KeyboardBoard.svelte";
  import type { PickerKey } from "../keyboard";
  import { KEY_ROWS, modsWords, signOfModifier, type MenuKey, type MenuModel } from "./menuModel";
  import { moreWords } from "./keyHints";
  import { russianLegend } from "./sampleMode";

  let { model, onPress, chosen = "", flash = "", editing = false, drag }: {
    model: MenuModel;
    /** A click on a key. Without it the keys are only a picture. */
    onPress?(entry: PickerKey): void;
    /** The key that the editor has chosen. */
    chosen?: string;
    /** A key that just ran, lit for a moment. */
    flash?: string;
    /** The editor: free keys stay readable and every key can be clicked. */
    editing?: boolean;
    /** The editor: the user can pull a key to another key. */
    drag?: BoardDrag;
  } = $props();

  const trail = $derived(model.trail.join(" › "));
  const layerWords = $derived(modsWords(model.layer).join(" + "));
  const isHint = $derived(model.more !== undefined);
  const others = $derived(model.others ?? []);
  const entries = $derived([...Object.values(model.lit), ...others]);
  const listGroups = $derived(model.groups.map(group => ({ group, keys: entries.filter(key => key.group === group.id) })).filter(entry => entry.keys.length));
  const BACK_KEY = "Backspace";

  /** The number of keys of the layer of a modifier key, when the menu is not on that layer. */
  function layerCount(entry: PickerKey): number {
    if (model.more) return model.more[entry.value] ?? 0;
    const sign = signOfModifier(entry.value);
    return sign && !model.layer.includes(sign) ? model.layers[sign] ?? 0 : 0;
  }

  function stateOf(entry: PickerKey): BoardKeyState {
    if (flash === entry.value || (chosen && chosen === entry.value)) return "on";
    if (entry.modifier && model.layer.includes(signOfModifier(entry.value))) return "on";
    if (model.held.includes(entry.value)) return "held";
    if (model.lit[entry.value]) return "action";
    if (entry.modifier && layerCount(entry)) return "action";
    if (isHint) return "muted";
    if (entry.value === "Esc" || (entry.value === BACK_KEY && model.canGoBack)) return "idle";
    return editing ? "idle" : "muted";
  }

  const groupOf = (entry: PickerKey) => model.lit[entry.value]?.color ?? (entry.modifier ? "purple" : undefined);

  function labelOf(entry: PickerKey): string {
    const key = model.lit[entry.value];
    if (key) return key.label;
    if (entry.modifier && model.layer.includes(signOfModifier(entry.value))) return "Held";
    if (entry.modifier && layerCount(entry)) return `${layerCount(entry)} more`;
    if (entry.value === "Esc" && !isHint) return editing ? "" : "Leave";
    if (entry.value === BACK_KEY && model.canGoBack) return "Back";
    if (model.held.includes(entry.value)) return "Held";
    return "";
  }

  const ariaLabelOf = (entry: PickerKey) => { const label = labelOf(entry); return label ? `${entry.name}: ${label}` : `${entry.name}: nothing`; };
  const titleOf = (entry: PickerKey) => { const key = model.lit[entry.value]; return key ? (key.next ? `Opens ${key.next}` : key.action) : undefined; };
  const keyWords = (key: MenuKey) => [...modsWords(key.mods), key.cap ?? key.board];
</script>

<section class="mode-card" class:list={model.view === "list"} aria-label={`${isHint ? "Key hints" : "Hotkey mode"} ${trail}`}>
  <div class="mode-title">
    <span class="mode-trail">{trail}{#if layerWords}<span class="mode-layer">{` · ${layerWords}`}</span>{/if}</span>
    {#if !isHint}
      <span class="mode-hint"><Keycap text="Esc" tone="gray" /> leaves{#if model.canGoBack}<span>·</span><Keycap text="Bksp" tone="gray" /> back{/if}</span>
    {:else if model.view === "list"}
      <span class="mode-hint">{#each moreWords(model.more ?? {}) as { word, count } (word)}<Keycap text={word} tone="gray" /> {count} more{/each}</span>
    {/if}
  </div>

  {#if model.view === "list"}
    <div class="mode-list" role="group" aria-label="Keys of this mode">
      {#each listGroups as { group, keys } (group.id)}
        <div class="list-group" data-group={group.color}>
          <span class="list-heading">{group.label}</span>
          {#each keys as key (key.board)}
            {@const word = keyWords(key)}
            <svelte:element this={onPress ? "button" : "div"} role={onPress ? undefined : "listitem"} type={onPress ? "button" : undefined} class="list-item" class:flash={flash === key.board || chosen === key.board} title={key.next ? `Opens ${key.next}` : key.action}
              onclick={onPress ? () => onPress({ value: key.board, cap: key.board, name: key.board }) : undefined}>
              <span class="list-keys">{#each word as part (part)}<Keycap text={part} />{/each}</span>
              <span class="list-label">{key.label}</span>
              {#if key.next}<span class="next-mark" aria-label="opens the next level">›</span>{/if}
            </svelte:element>
          {/each}
        </div>
      {/each}
    </div>
  {:else}
    <KeyboardBoard rows={KEY_ROWS} label="Keys of this mode" size="large" {stateOf} {groupOf} {ariaLabelOf} {titleOf} {drag} onPress={entry => onPress?.(entry)}>
      {#snippet face(entry)}
        {@const label = labelOf(entry)}
        {@const legend = russianLegend(entry.value)}
        <span class="face" class:quiet={!label}>
          <span class="face-legend" aria-hidden="true"><span class="face-cap">{entry.cap}</span>{#if legend}<span class="face-second">{legend}</span>{/if}</span>
          {#if label}<span class="face-label">{label}</span>{/if}
          {#if model.lit[entry.value]?.next}<span class="next-mark" aria-hidden="true">›</span>{/if}
        </span>
      {/snippet}
    </KeyboardBoard>
    {#if others.length}
      <div class="mode-others" role="group" aria-label="Mouse and other keys">
        {#each others as key (key.board)}<span class="other-key" data-group={key.color}><Keycap text={key.cap ?? key.board} /><span>{key.label}</span></span>{/each}
      </div>
    {/if}
    {#if model.groups.length}
      <div class="mode-legend" aria-hidden="true">
        {#each model.groups as group (group.id)}<span class="legend-chip" data-group={group.color}>{group.label}</span>{/each}
      </div>
    {/if}
  {/if}
</section>

<style>
  .mode-card { display: grid; align-content: start; gap: 10px; box-sizing: border-box; width: 1000px; max-width: 100%; padding: 12px 12px 10px; border: 1px solid var(--karatala-color-border, var(--karatala-color-edge)); border-radius: 8px; color: var(--karatala-color-text); background: var(--karatala-color-surface); container-type: inline-size; }
  .mode-card.list { width: 480px; }
  .mode-title { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 12px; padding: 0 2px; }
  .mode-trail { font-weight: var(--ui-weight-strong); }
  .mode-layer { color: var(--theme-status-right, var(--karatala-color-accent)); }
  .mode-hint { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 4px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }

  /* Inside a key: the legend quiet at the top right, the action name as the main text at the left, the next-level mark at the bottom right. */
  .face { position: relative; display: grid; grid-template-rows: auto 1fr; width: 100%; height: 100%; min-width: 0; text-align: left; }
  .face-legend { display: flex; justify-content: flex-end; align-items: baseline; gap: 3px; min-width: 0; color: color-mix(in srgb, currentColor 58%, transparent); font-size: 10.5px; font-weight: var(--ui-weight-normal, 400); line-height: 1; white-space: nowrap; }
  .face-second { font-size: 8.5px; opacity: 0.85; }
  .face.quiet .face-legend { justify-content: center; align-self: center; grid-row: 1 / span 2; font-size: 11.5px; }
  .face-label { display: -webkit-box; overflow: hidden; align-self: center; padding-right: 2px; font-size: 10.5px; font-weight: 500; line-height: 1.08; letter-spacing: -0.02em; -webkit-box-orient: vertical; -webkit-line-clamp: 3; line-clamp: 3; }
  .next-mark { font-size: 14px; font-weight: var(--ui-weight-strong, 600); line-height: 1; color: var(--theme-status-right, var(--karatala-color-accent)); }
  .face .next-mark { position: absolute; right: 0; bottom: -2px; }
  /* A narrow card has no room for names inside the keys: the keys stay lit, and the list view shows the names. */
  @container (max-width: 640px) { .mode-card :global(.board.large) { --board-key-height: 38px; } .face-label { display: none; } .face .face-legend { justify-content: center; align-self: center; grid-row: 1 / span 2; } }
  .mode-others { display: flex; flex-wrap: wrap; gap: 6px; padding: 0 2px; font-size: var(--ui-font-small); }
  .other-key { display: inline-flex; align-items: center; gap: 6px; padding: 3px 8px 5px 5px; border-radius: 4px; background: color-mix(in srgb, var(--group) 24%, var(--karatala-color-surface)); }
  .mode-legend { display: flex; flex-wrap: wrap; gap: 6px 14px; padding: 0 2px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .legend-chip { display: inline-flex; align-items: center; gap: 6px; }
  .legend-chip::before { content: ""; width: 10px; height: 10px; border-radius: 3px; background: color-mix(in srgb, var(--group) 45%, var(--karatala-color-surface)); }

  .mode-list { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px 14px; }
  .list-group { display: grid; align-content: start; gap: 2px; }
  .list-heading { display: flex; align-items: center; gap: 6px; margin-bottom: 2px; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .list-heading::before { content: ""; width: 3px; height: 12px; border-radius: 2px; background: var(--group); }
  .list-item { display: flex; align-items: center; gap: 8px; min-width: 0; padding: 4px 6px 6px; border: 0; border-radius: 4px; color: inherit; background: transparent; font: inherit; text-align: left; }
  button.list-item { cursor: pointer; }
  button.list-item:hover:where(:global([data-ui-hover="true"] *)), .list-item:focus-visible, .list-item.flash { background: color-mix(in srgb, var(--group) 18%, transparent); }
  .list-item:focus-visible { outline: 2px solid var(--karatala-color-focus, var(--karatala-color-accent)); outline-offset: 0; }
  .list-keys { display: inline-flex; flex: 0 0 auto; gap: 3px; min-width: 22px; }
  .list-label { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
  .list-item .next-mark { margin-left: auto; }

  [data-group="blue"] { --group: var(--theme-status-left, var(--karatala-color-accent)); }
  [data-group="green"] { --group: var(--theme-status-newer, var(--karatala-color-accent)); }
  [data-group="orange"] { --group: var(--theme-status-changed, var(--karatala-color-accent)); }
  [data-group="purple"] { --group: var(--theme-status-right, var(--karatala-color-accent)); }
  [data-group="accent"] { --group: var(--karatala-color-accent); }
</style>
