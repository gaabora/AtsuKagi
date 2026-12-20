<script lang="ts">
  import { tick } from "svelte";
  import { provideKomandirUiHost } from "@karatala/ui/host.ts";
  import Hints from "./Hints.svelte";
  import MapMenu from "./MapMenu.svelte";
  import { listen, send, type FromHost, type Menu } from "./host.ts";
  import { activeWindows, followDrag, hintsFor, placeLabels, type Drag, type MapState, type Modifiers, type Place, type Rect, type Target } from "./model.ts";

  provideKomandirUiHost({});
  const directions: Record<string, number> = { KeyW: 1, ArrowUp: 1, KeyD: 2, ArrowRight: 2, KeyS: 4, ArrowDown: 4, KeyA: 8, ArrowLeft: 8 };
  let map = $state.raw<MapState>();
  let shown = $state(false);
  let drag = $state.raw<Drag>();
  let menu = $state.raw<Menu>();
  let target = $state.raw<Target>({ kind: "none" });
  let held = $state.raw<Modifiers>({ ctrl: false, shift: false, alt: false, meta: false });
  let places = $state.raw(new Map<number, Place>());
  const icons = $state<Record<number, string>>({});
  const labels: Record<number, HTMLElement | null> = {};
  const active = $derived(activeWindows(map?.items ?? []));
  const hovered = $derived(map?.items.find(item => item.id === target.id));
  const hoveredCell = $derived(map?.cells.find(cell => cell.workspace === target.workspace));
  const hints = $derived(map ? hintsFor(target, held, map.settings, drag) : []);
  const status = $derived(hovered && !drag ? [hovered.minimized && "Minimized", hovered.pinned && "Always on top"].filter(Boolean).join(", ") : "");
  const box = (rect: Rect) => `left:${rect.left}px;top:${rect.top}px;width:${rect.width}px;height:${rect.height}px`;

  async function receive(message: FromHost): Promise<void> {
    if (message.type === "state") {
      map = message.state;
      places = new Map();
      await tick();
      // The page measures the names, then each label goes to a free place.
      const sizes = new Map(map.items.map(item => [item.id, { width: labels[item.id]?.offsetWidth ?? 0, height: labels[item.id]?.offsetHeight ?? 0 }]));
      places = placeLabels(map.cells, map.items, id => sizes.get(id)!);
    } else if (message.type === "icon") icons[message.id] = message.url;
    else if (message.type === "drag") drag = message.drag || undefined;
    else if (message.type === "menu") menu = message;
    else {
      shown = message.type === "show";
      menu = drag = undefined;
      if (!shown) target = { kind: "none" };
    }
  }

  function modifiers(event: KeyboardEvent | PointerEvent): void {
    if (event.ctrlKey !== held.ctrl || event.shiftKey !== held.shift || event.altKey !== held.alt || event.metaKey !== held.meta) held = { ctrl: event.ctrlKey, shift: event.shiftKey, alt: event.altKey, meta: event.metaKey };
  }

  function move(event: PointerEvent): void {
    modifiers(event);
    if (menu || drag) return;
    const data = (event.target as Element).closest<HTMLElement>("[data-workspace]")?.dataset;
    const workspace = Number(data?.workspace ?? 0);
    const id = Number(data?.id ?? 0);
    if (id !== (target.id ?? 0) || workspace !== (target.workspace ?? 0)) target = { kind: id ? "window" : workspace ? "workspace" : "none", id, workspace };
  }

  // Haribol! follows the pointer itself until the button is up, so a drag does not wait for messages. It answers a right click with "menu".
  function press(event: PointerEvent): void {
    if ((event.target as Element).closest(".ui-context-surface")) return;
    event.preventDefault();
    if (menu) {
      menu = undefined;
      return;
    }
    move(event);
    if (target.workspace) send({ type: "press", button: event.button, id: target.id ?? 0, workspace: target.workspace });
  }

  function key(event: KeyboardEvent): void {
    modifiers(event);
    if (menu || drag || event.repeat || event.defaultPrevented) return;
    if (event.code === "Escape" || event.code === "KeyQ") send({ type: "close" });
    else if (directions[event.code]) send({ type: "direction", bit: directions[event.code]! });
    else return;
    event.preventDefault();
  }

  listen(message => void receive(message));
  send({ type: "ready" });
</script>

<svelte:window onpointermove={move} onpointerdown={press} onkeydown={key} onkeyup={modifiers} oncontextmenu={event => event.preventDefault()} />

{#if map}
  <main class:shown style:--guide={map.settings.color}>
    {#each map.cells as cell (cell.workspace)}
      <section data-workspace={cell.workspace} class:active={cell.active} class:hovered={target.workspace === cell.workspace} style={box(cell.rect)} style:--color={cell.color ? `#${cell.color}` : undefined}>
        <span class="name">{cell.workspace}{cell.name ? `  ${cell.name}` : ""}</span>
      </section>
    {/each}
    <!-- The first item is the top window. -->
    {#each map.items as item, idx (item.id)}
      {#if !item.minimized}
        <div class="window" class:last={active.has(item.id)} class:lit={target.workspace === item.workspace} data-workspace={item.workspace} data-id={item.labelled ? item.id : undefined} style={box(drag?.rects[item.id] ?? item.rect)} style:z-index={item.id === drag?.id ? 999 : map.items.length - idx}></div>
      {/if}
    {/each}
    {#each map.items as item (item.id)}
      {#if item.labelled}
        {@const place = followDrag(item, places.get(item.id) ?? { left: 0, top: 0, iconOnly: false }, drag)}
        <div class="label" class:icon-only={place.iconOnly} class:minimized={item.minimized} class:dragged={item.id === drag?.id} bind:this={labels[item.id]} data-workspace={item.workspace} data-id={item.id} style:left={`${place.left}px`} style:top={`${place.top}px`}>
          <span class="icon">{#if icons[item.id]}<img src={icons[item.id]} alt="" draggable="false" />{/if}</span>
          {#if item.title}<span class="title">{item.title}</span>{/if}
        </div>
      {/if}
    {/each}
    <aside style={box(map.center)}>
      <h1>{drag ? drag.size : hovered?.title || (hoveredCell ? hoveredCell.name || `Workspace ${hoveredCell.workspace}` : "Workspaces")}</h1>
      <p>{status}</p>
      <footer><Hints {hints} /></footer>
    </aside>
    {#if drag}
      {#each drag.guides as guide}<div class="guide" style={box(guide)}></div>{/each}
    {/if}
  </main>
  {#if menu}
    {@const cell = map.cells.find(entry => entry.workspace === menu?.workspace)}
    {#if cell}
      <MapMenu {cell} cells={map.cells} item={map.items.find(item => item.id === menu?.id)} left={menu.left} top={menu.top} onClose={() => { menu = undefined; }} />
    {/if}
  {/if}
{/if}

<style>
  main { position: fixed; inset: 0; opacity: 0; }
  main.shown { opacity: 1; transition: opacity 90ms ease-out; }
  main > * { position: absolute; }
  section { --color: var(--theme-workbench-border); box-shadow: 0 0 0 1px var(--color); background: rgb(0 0 0 / 38%); transition: background-color 80ms; }
  section.active { --color: var(--theme-workbench-accent); box-shadow: 0 0 0 3px var(--color); }
  section:is(.active, .hovered) { background: transparent; }
  .name { position: absolute; bottom: calc(100% + 5px); left: 50%; max-width: 80%; padding: 1px 10px; overflow: hidden; border-radius: 6px; background: color-mix(in srgb, var(--color), #000 25%); color: #fff; text-overflow: ellipsis; white-space: pre; transform: translateX(-50%); }
  .window.last { outline: 2px solid rgb(170 170 170 / 75%); outline-offset: -1px; }
  .window.last.lit { outline-color: #fff; }
  .label { z-index: 1000; display: grid; justify-items: center; gap: 3px; width: max-content; max-width: 150px; }
  .icon { width: 32px; height: 32px; }
  .icon img { width: 100%; height: 100%; object-fit: contain; filter: drop-shadow(0 1px 2px rgb(0 0 0 / 60%)); }
  .title { display: -webkit-box; max-width: 100%; overflow: hidden; border: solid transparent; border-width: 2px 8px 3px; border-radius: 8px; background: color-mix(in srgb, var(--theme-workbench-background) 88%, transparent) border-box; font-size: var(--ui-font-small); line-height: 1.25; text-align: center; overflow-wrap: anywhere; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; }
  .icon-only .title { display: none; }
  .minimized { opacity: .65; }
  .dragged { z-index: 1001; }
  .guide { z-index: 1000; min-width: 2px; min-height: 2px; background: var(--guide); pointer-events: none; }
  aside { display: grid; grid-template-rows: 1fr auto 20px 1fr; justify-items: center; padding: 14px 18px; border-radius: 10px; background: var(--theme-workbench-surface); text-align: center; }
  h1 { grid-row: 2; max-height: 2.6em; margin: 0; overflow: hidden; font-size: 20px; font-weight: var(--ui-weight-strong); line-height: 1.3; overflow-wrap: anywhere; }
  p { grid-row: 3; margin: 4px 0 0; color: var(--theme-workbench-muted); }
  footer { grid-row: 4; align-self: end; }
</style>
