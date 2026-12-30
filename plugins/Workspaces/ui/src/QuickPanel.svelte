<script lang="ts">
  import { mdiApplicationOutline, mdiBorderOutside, mdiClipboardOutline, mdiCogOutline, mdiDockLeft, mdiFileOutline, mdiFolderOutline, mdiLightningBolt, mdiLink, mdiPlus, mdiToggleSwitchOutline } from "@mdi/js";
  import UiIcon from "@karatala/ui/UiIcon.svelte";
  import { send } from "./host.ts";
  import { quickIconId, type Quick, type QuickItem } from "./model.ts";

  // The quick panel: a column like the dock at the free side of the map. The page sends only the number of an item; Haribol! runs what it keeps for that number.
  let { quick, icons }: { quick: Quick; icons: Record<number, string> } = $props();
  const kindIcons: Record<string, string> = { app: mdiApplicationOutline, folder: mdiFolderOutline, file: mdiFileOutline, link: mdiLink, action: mdiLightningBolt, settings: mdiCogOutline, toggle: mdiToggleSwitchOutline };
  /** Icons for switches, by the name that Haribol! sends. */
  const namedIcons: Record<string, string> = { outline: mdiBorderOutside, dock: mdiDockLeft, clipboard: mdiClipboardOutline };
  let now = $state(new Date());
  let hovered = $state(-1);
  let menu = $state<{ idx: number; top: number } | "add" | undefined>();
  const isLeft = $derived(quick.rect.left < innerWidth / 2);
  const run = (name: string, value: string | number) => { menu = undefined; send({ type: "command", name, value }); };
  const iconOf = (item: QuickItem) => (item.icon ? namedIcons[item.icon] : undefined) ?? kindIcons[item.kind] ?? mdiLightningBolt;

  $effect(() => { const timer = setInterval(() => { now = new Date(); }, 15000); return () => clearInterval(timer); });
</script>

<div class="quick" class:left={isLeft} role="toolbar" aria-label="Quick panel" style:left={`${quick.rect.left}px`} style:width={`${quick.rect.width}px`} style:top={`${quick.rect.top}px`} style:height={`${quick.rect.height}px`}>
  <div class="panel">
    {#each quick.items as item, idx (idx)}
      {#if item.kind === "separator"}<span class="separator"></span>
      {:else if item.kind === "clock"}
        <div class="clock" title={now.toLocaleDateString(undefined, { weekday: "long", day: "numeric", month: "long" })}>
          <strong>{now.toLocaleTimeString(undefined, { hour: "2-digit", minute: "2-digit", hour12: false })}</strong>
          <span>{now.toLocaleDateString(undefined, { day: "numeric", month: "short" })}</span>
        </div>
      {:else}
        <button type="button" class="item" class:on={item.on} aria-label={item.label} aria-pressed={item.kind === "toggle" ? Boolean(item.on) : undefined}
          onpointerenter={() => { hovered = idx; }} onpointerleave={() => { if (hovered === idx) hovered = -1; }}
          onclick={() => run("quick", idx)} oncontextmenu={event => { event.preventDefault(); menu = { idx, top: (event.currentTarget as HTMLElement).offsetTop }; }}>
          {#if icons[quickIconId(idx)]}<img src={icons[quickIconId(idx)]} alt="" draggable="false" />{:else}<UiIcon path={iconOf(item)} size={22} />{/if}
          {#if hovered === idx && !menu}<span class="label">{item.label}</span>{/if}
        </button>
      {/if}
    {/each}
    <span class="separator"></span>
    <button type="button" class="item add" aria-label="Add to the quick panel" onclick={() => { menu = menu === "add" ? undefined : "add"; }}><UiIcon path={mdiPlus} size={20} /></button>
    {#if menu === "add"}
      <div class="choices ui-context-surface" role="menu" style:bottom="0">
        <button type="button" role="menuitem" onclick={() => run("quick-add", "app")}>Program...</button>
        <button type="button" role="menuitem" onclick={() => run("quick-add", "folder")}>Folder...</button>
        <button type="button" role="menuitem" onclick={() => run("quick-add", "file")}>File or script...</button>
      </div>
    {:else if menu}
      {@const idx = menu.idx}
      <div class="choices ui-context-surface" role="menu" style:top={`${menu.top}px`}>
        {#if idx > 0}<button type="button" role="menuitem" onclick={() => run("quick-move", `${idx},-1`)}>Move up</button>{/if}
        {#if idx < quick.items.length - 1}<button type="button" role="menuitem" onclick={() => run("quick-move", `${idx},1`)}>Move down</button>{/if}
        <button type="button" role="menuitem" onclick={() => run("quick-remove", idx)}>Remove</button>
      </div>
    {/if}
  </div>
</div>
<svelte:window onpointerdown={event => { if (menu && !(event.target as Element).closest(".quick")) menu = undefined; }} />

<style>
  .quick { position: absolute; z-index: 1004; display: flex; align-items: center; justify-content: center; pointer-events: none; }
  .panel { position: relative; display: flex; flex-direction: column; align-items: center; gap: 7px; width: 56px; padding: 8px; border-radius: 17px; background: rgb(40 40 40 / 85%); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 18%); pointer-events: auto; }
  .item { position: relative; display: grid; place-items: center; width: 40px; height: 40px; padding: 0; border: 0; border-radius: 9px; background: transparent; color: var(--karatala-color-text); cursor: pointer; transition: transform 120ms ease-out; }
  .item:hover { transform: scale(1.25); background: rgb(255 255 255 / 8%); }
  .item.on { background: color-mix(in srgb, var(--karatala-color-accent) 35%, transparent); color: #fff; }
  .item img { width: 32px; height: 32px; object-fit: contain; }
  .add { color: var(--karatala-color-muted); }
  .separator { width: 28px; height: 1px; background: rgb(255 255 255 / 18%); }
  .clock { display: grid; justify-items: center; line-height: 1.15; }
  .clock strong { font-size: 14px; }
  .clock span { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  /* The label is at the side away from the edge. */
  .label { position: absolute; top: 50%; right: calc(100% + 10px); padding: 3px 9px; border-radius: 8px; background: color-mix(in srgb, var(--karatala-color-background) 92%, transparent); white-space: nowrap; transform: translateY(-50%) scale(.8); pointer-events: none; }
  .left .label { right: auto; left: calc(100% + 10px); }
  .label, .choices { animation: quick-in 100ms ease-out; }
  @keyframes quick-in { from { opacity: 0; } }
  .choices { position: absolute; right: calc(100% + 6px); display: grid; min-width: 150px; padding: 4px; }
  .left .choices { right: auto; left: calc(100% + 6px); }
  .choices button { padding: 6px 10px; border: 0; border-radius: 6px; background: transparent; color: inherit; text-align: left; cursor: pointer; }
  .choices button:hover { background: var(--karatala-color-accent); color: #fff; }
</style>
