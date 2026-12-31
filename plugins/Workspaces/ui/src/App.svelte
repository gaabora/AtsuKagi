<script lang="ts">
  import { tick, untrack } from "svelte";
  import { fade } from "svelte/transition";
  import { provideKomandirUiHost } from "@karatala/ui/host.ts";
  import Center from "./Center.svelte";
  import QuickPanel from "./QuickPanel.svelte";
  import RuleCard from "./RuleCard.svelte";
  import MapMenu from "./MapMenu.svelte";
  import Tools from "./Tools.svelte";
  import { listen, rectToScreen, send, toScreen, type FromHost, type Menu } from "./host.ts";
  import { followDrag, frameRadius, framesOf, frameWidth, hintsFor, iconSize, lastWindow, placeLabels, titleOf, touches, fitButtons, windowButtons, windowTools, workspaceToolsRect, type Cell, type Drag, type Group, type Item, type MapState, type Modifiers, type Place, type Rect, type Size, type Target } from "./model.ts";
  import { resultsOf, type Found, type Result } from "./search.ts";

  provideKomandirUiHost({});
  const directions: Record<string, number> = { KeyW: 1, ArrowUp: 1, KeyD: 2, ArrowRight: 2, KeyS: 4, ArrowDown: 4, KeyA: 8, ArrowLeft: 8 };
  let map = $state.raw<MapState>();
  let shown = $state(false);
  let drag = $state.raw<Drag>();
  let menu = $state.raw<Menu>();
  /** The open choices of a toolbar button (its label). While they are open the toolbar stays: a click outside or Esc closes them. */
  let toolMenu = $state<string>();
  let target = $state.raw<Target>({ kind: "none" });
  /** The user drags the handle of a workspace to another one. */
  let swap = $state.raw<{ from: number; to?: number }>();
  let held = $state.raw<Modifiers>({ ctrl: false, shift: false, alt: false, meta: false });
  let places = $state.raw(new Map<number, Place>());
  let groups = $state.raw<Group[]>([]);
  let sizes = new Map<number, Size>();
  // The dragged window. Its name and frame are drawn in the strip below the screen, and Haribol! shows them above the picture. isLifted: they are there, so the page leaves them out at their own place.
  let lifted = $state.raw<Item>();
  let isLifted = $state(false);
  let isReporting = false;
  let query = $state("");
  let isSettings = $state(false);
  let center = $state<Center>();
  const labelRoom = 90;
  const icons = $state<Record<number, string>>({});
  const labels: Record<number, HTMLElement | null> = {};
  // A window that fills the screen needs no mark.
  const active = $derived(new Set(map?.settings.outline ? map.cells.map(cell => lastWindow(map!.items, cell.workspace)).filter(item => item && !item.full).map(item => item!.id) : []));
  /** Haribol! finds programs and actions too. findNumber is the number of the query that the page has now. */
  const finds = $derived(Boolean(map?.settings.finds));
  let found = $state.raw<Found>();
  let findNumber = $state(0);
  const isWaiting = $derived(finds && Boolean(query.trim()) && found?.number !== findNumber);
  const foundIcons = $state<Record<number, string>>({});
  /** The key of the result that the arrow keys or the pointer chose. */
  let picked = $state<string>();
  let pointed: string | undefined;
  /** Enter came before the answer to the query. It opens the picked result, or the first one, when the answer is here. */
  let early: { isNew: boolean; key?: string } | undefined;
  const results = $derived(resultsOf(map?.items ?? [], map?.cells ?? [], query, found, isWaiting));
  /** The search result that Enter opens. The pointer and the arrow keys change it. */
  const chosen = $derived(results.find(({ key }) => key === picked) ?? (found?.first && !isWaiting ? undefined : results.find(result => result.kind === "window" && result.item.id === target.id)) ?? results[0]);
  const isOut = (id: number) => Boolean(query.trim()) && !results.some(result => result.kind === "window" && result.item.id === id);
  /** A click or Enter opens this window: the one under the pointer, else the last active one of the workspace, else the search result. */
  const goal = $derived(drag?.id ?? (target.id || (target.workspace ? lastWindow(map?.items ?? [], target.workspace) : chosen?.kind === "window" ? chosen.item : undefined)?.id));
  const frames = $derived(framesOf(map?.items ?? [], drag).filter(({ id, framed }) => (framed || id === goal || query.trim()) && (!isLifted || id !== lifted?.id))
    // The whole frame of the goal is visible, also where higher windows cover it.
    .map(frame => frame.id === goal ? { ...frame, above: [] } : frame).sort((first, second) => Number(first.id === goal) - Number(second.id === goal)));
  const liftedRect = $derived(lifted && (drag?.rects[lifted.id] ?? lifted.rect));
  const isBare = $derived(lifted && (lifted.minimized || places.get(lifted.id)?.iconOnly));
  const hovered = $derived(map?.items.find(item => item.id === target.id));
  const hoveredCell = $derived(map?.cells.find(cell => cell.workspace === target.workspace));
  /** The pointer is on an icon in the row at the bottom of a workspace. Such a window gets no buttons there: they would lie on other icons. Its name is above the row, in the middle of its group, and the other icons of that workspace go away, so the name is free. */
  let isInRow = $state(false);
  /** The workspace whose row the pointer is on, also between its icons, so the icons on its windows do not blink. */
  let dock = $state(0);
  const rowTitle = $derived.by(() => {
    if (!isInRow || !hovered || !hoveredCell) return undefined;
    const group = groups.find(entry => entry.workspace === hovered.workspace && entry.ids.includes(hovered.id));
    const place = places.get(hovered.id);
    const middle = group ? group.rect.left + group.rect.width / 2 : (place?.left ?? 0) + iconSize / 2;
    const { left, width } = hoveredCell.rect;
    return { left: Math.min(Math.max(middle, left + 130), left + width - 130), top: group ? group.rect.top : place?.top ?? 0 };
  });
  const hints = $derived(swap ? [{ key: "Esc", text: "Cancel" }] : map ? hintsFor({ ...target, minimized: hovered?.minimized }, held, map.settings, drag) : []);
  const title = $derived(swap ? swap.to && swap.to !== swap.from ? `Swap ${swap.from} and ${swap.to}` : "Drag to another workspace" : drag ? drag.size : hovered?.title || (hoveredCell ? titleOf(hoveredCell) : "Workspaces"));
  const status = $derived(hovered && !drag ? [hovered.minimized && "Minimized", hovered.pinned && "Always on top"].filter(Boolean).join(", ") : "");
  const painted = () => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
  /** The dragged window is above the labels of the others. */
  const isUnder = (item: Item, place: Place) => {
    const rect = drag?.rects[drag.id];
    return Boolean(rect && item.id !== drag?.id && touches(rect, { ...place, ...(place.iconOnly ? { width: iconSize, height: iconSize } : sizes.get(item.id) ?? { width: 0, height: 0 }) }));
  };
  /** The buttons of a window go to the corner of its visible part where they cover neither its own icon and name nor the icons in the row: top right first, then top left, bottom right, bottom left. */
  function toolsOf(item: Item, cell: Rect, count: number): Rect {
    const first = windowTools(item, cell, count), inset = frameWidth + 2;
    const left = Math.max(item.rect.left, cell.left) + inset, bottom = Math.min(item.rect.top + item.rect.height, cell.top + cell.height) - inset - first.height;
    const place = places.get(item.id), size = sizes.get(item.id);
    const blocked: Rect[] = groups.filter(group => group.workspace === item.workspace).map(group => group.rect);
    if (place && !place.inRow) blocked.push({ left: place.left, top: place.top, ...(place.iconOnly || !size ? { width: iconSize, height: iconSize } : size) });
    // On a window without a free corner the row lies half above its top edge, when the workspace has room there. The place that covers least wins; the order decides between equal ones.
    const corners = [first, { ...first, left }, { ...first, top: bottom }, { ...first, left, top: bottom }].filter(rect => rect.left >= left && rect.top >= first.top);
    const above = { ...first, top: item.rect.top - Math.round(first.height / 2) };
    if (above.top >= cell.top) corners.push(above);
    const covered = (rect: Rect) => blocked.reduce((sum, other) => sum + Math.max(0, Math.min(rect.left + rect.width, other.left + other.width) - Math.max(rect.left, other.left)) * Math.max(0, Math.min(rect.top + rect.height, other.top + other.height) - Math.max(rect.top, other.top)), 0);
    return corners.reduce((best, rect) => covered(rect) < covered(best) ? rect : best, first);
  }
  /** The toolbar of a workspace as a part of its outline: as high as the outline, and up to the pictures, so it covers the round left corners of the outline. */
  const sideOf = (cell: Cell) => { const rect = workspaceToolsRect(cell); return { ...rect, top: rect.top - frameWidth, width: cell.rect.left - rect.left, height: rect.height + 2 * frameWidth }; };
  /** True when Windows asks for less motion. */
  let isCalm = $state(matchMedia("(prefers-reduced-motion: reduce)").matches);
  $effect(() => { const query = matchMedia("(prefers-reduced-motion: reduce)"), update = () => { isCalm = query.matches; }; query.addEventListener("change", update); return () => query.removeEventListener("change", update); });
  /** The look of the map from the settings of Haribol!. A version that does not send a setting gets its default. */
  const look = $derived.by(() => {
    const valueOf = (key: string) => map?.settings.options.find(option => option.key === key)?.value;
    const numberOf = (key: string, normal: number) => { const value = valueOf(key); return value === undefined || value === "" || Number.isNaN(Number(value)) ? normal : Number(value); };
    const frame = String(valueOf("OverviewHoverFrame") ?? "off"), motion = String(valueOf("Motion") ?? "auto");
    return { isStill: motion === "off" || motion !== "on" && isCalm, toolsDelay: numberOf("OverviewToolsDelay", 300), menuDelay: numberOf("OverviewMenuDelay", 400), shade: numberOf("OverviewShade", 25), dim: numberOf("OverviewDim", 38), hasFrames: Boolean(numberOf("OverviewWindowFrames", 0)), hasPins: Boolean(numberOf("OverviewPinnedOutline", 0)), isAccent: Boolean(numberOf("OverviewHoverAccent", 1)), goal: frame === "accent" ? "var(--karatala-color-accent)" : frame === "white" ? "#fff" : "transparent" };
  });
  // The general setting Motion. Without motion the fades and slides have no length; the delays stay, they are not motion.
  $effect(() => { document.documentElement.classList.toggle("still", look.isStill); });
  /** The color of the outline of a workspace: its own, else the accent for the current one, else the black of the map. */
  const colorOf = (cell: Cell) => cell.color ? `#${cell.color}` : cell.active ? "var(--karatala-color-accent)" : "#000";
  /** The window with an outline: the dragged one, the one under the pointer, or the search result that Enter opens. */
  const outlined = $derived(drag?.id ?? (target.id || (query.trim() ? goal : undefined)));
  /** The workspace of the goal, while the pointer is on a window or on an icon. */
  const goalWorkspace = $derived(target.id ? map?.items.find(item => item.id === goal)?.workspace : undefined);
  const box =(rect: Rect) => `left:${rect.left}px;top:${rect.top}px;width:${rect.width}px;height:${rect.height}px`;

  // Haribol! cuts the pictures out of the strip, so it may use a new size only after the page has drawn it.
  async function reportLifted(): Promise<void> {
    if (isReporting) return;
    isReporting = true;
    let reported = "";
    while (drag && lifted && map) {
      const { width, height } = drag.rects[lifted.id] ?? lifted.rect;
      if (reported === `${width} ${height}`) break;
      reported = `${width} ${height}`;
      await painted();
      if (!drag || !lifted) break;
      const place = places.get(lifted.id);
      const size = isBare ? { width: iconSize, height: iconSize } : sizes.get(lifted.id)!;
      const { rect } = lifted;
      send({ type: "sprites", id: lifted.id, frame: rectToScreen({ left: 0, top: map.height + labelRoom, width, height }), label: rectToScreen({ left: 0, top: map.height, ...size }), offsetX: isBare || !place ? 0 : toScreen(place.left + size.width / 2 - rect.left - rect.width / 2), offsetY: isBare || !place ? 0 : toScreen(place.top + size.height / 2 - rect.top - rect.height / 2) });
      isLifted = true;
    }
    isReporting = false;
  }

  async function receive(message: FromHost): Promise<void> {
    if (message.type === "state") {
      map = message.state;
      places = new Map();
      await tick();
      // The page measures the names, then each label goes to a free place.
      sizes = new Map(map.items.map(item => [item.id, { width: labels[item.id]?.offsetWidth ?? 0, height: labels[item.id]?.offsetHeight ?? 0 }]));
      ({ places, groups } = placeLabels(map.cells, map.items, id => sizes.get(id)!));
      if (!lifted || drag) return;
      isLifted = false;
      await painted();
      if (drag) return;
      lifted = undefined;
      send({ type: "settled" });
    } else if (message.type === "icon") icons[message.id] = message.url;
    else if (message.type === "foundIcon") foundIcons[message.id] = message.url;
    else if (message.type === "found") {
      if (message.number !== findNumber) return;
      found = message;
      const wanted = early;
      early = undefined;
      const result = wanted && (wanted.key ? results.find(({ key }) => key === wanted.key) : chosen);
      if (wanted && result) open(result, wanted.isNew);
    }
    else if (message.type === "drag") {
      drag = message.drag || undefined;
      if (drag && drag.id !== lifted?.id) [lifted, isLifted] = [map?.items.find(item => item.id === drag?.id), false];
      void reportLifted();
    }
    else if (message.type === "menu") menu = message;
    else {
      shown = message.type === "show";
      menu = drag = swap = toolMenu = undefined;
      lifted = undefined;
      isLifted = false;
      query = "";
      isSettings = false;
      (document.activeElement as HTMLElement | null)?.blur();
      if (!shown) target = { kind: "none" };
    }
  }

  // Each change of the query is a new question. The answer to an older one does not count.
  $effect(() => {
    const text = query;
    untrack(() => {
      picked = early = undefined;
      if (!finds) return;
      findNumber++;
      if (text.trim()) send({ type: "find", number: findNumber, query: text });
      else found = undefined;
    });
  });

  function choose(result?: Result): void {
    picked = result?.key;
    target = result?.kind === "window" ? { kind: "window", id: result.item.id, workspace: result.item.workspace } : { kind: "none" };
  }

  /** The page sends only the number of a program or an action. isNew: a new copy of the program, also when it has a window. */
  function open(result: Result | undefined, isNew: boolean): void {
    if (result?.kind === "window") send({ type: "command", name: "open", id: result.item.id, workspace: result.item.workspace });
    else if (isWaiting) early = { isNew, key: picked };
    else if (result) send({ type: "choose", id: result.kind === "program" ? result.program.id : result.action.id, isNew });
  }

  /** Enter waits for the answer, unless the user picked a result: the first result can be another one then. */
  function enter(isNew: boolean): void {
    if (isWaiting && !picked) early = { isNew };
    else open(chosen, isNew);
  }

  function modifiers(event: KeyboardEvent | PointerEvent): void {
    if (event.ctrlKey !== held.ctrl || event.shiftKey !== held.shift || event.altKey !== held.alt || event.metaKey !== held.meta) held = { ctrl: event.ctrlKey, shift: event.shiftKey, alt: event.altKey, meta: event.metaKey };
  }

  function move(event: PointerEvent): void {
    modifiers(event);
    if (swap) {
      const { clientX, clientY } = event;
      swap = { from: swap.from, to: map?.cells.find(({ rect }) => clientX >= rect.left && clientX < rect.left + rect.width && clientY >= rect.top && clientY < rect.top + rect.height)?.workspace };
      return;
    }
    if (menu || drag || toolMenu) return;
    const data = (event.target as Element).closest<HTMLElement>("[data-workspace]")?.dataset;
    const workspace = Number(data?.workspace ?? 0);
    const id = Number(data?.id ?? 0);
    const row = (event.target as Element).closest<HTMLElement>("[data-row]");
    isInRow = Boolean(row?.dataset.id);
    dock = row ? workspace : 0;
    if (id !== (target.id ?? 0) || workspace !== (target.workspace ?? 0)) {
      target = { kind: id ? "window" : workspace ? "workspace" : "none", id, workspace };
      if (id) picked = `window ${id}`;
    }
    const key = (event.target as Element).closest<HTMLElement>("[data-result]")?.dataset.result;
    if (key !== pointed) picked = pointed = key;
  }

  // Haribol! follows the pointer itself until the button is up, so a drag does not wait for messages. It answers a right click with "menu".
  function press(event: PointerEvent): void {
    if (toolMenu && !(event.target as Element).closest(".tools")) {
      event.preventDefault();
      toolMenu = undefined;
      return;
    }
    if ((event.target as Element).closest(".tools, .quick, .ui-context-surface, [data-ui-overlay]")) return;
    if (menu) {
      event.preventDefault();
      menu = undefined;
      return;
    }
    if ((event.target as Element).closest("aside")) return;
    event.preventDefault();
    move(event);
    if (target.workspace) send({ type: "press", button: event.button, id: target.id ?? 0, workspace: target.workspace, row: isInRow });
  }

  function release(): void {
    if (swap?.to && swap.to !== swap.from) send({ type: "command", name: "swap", workspace: swap.from, value: swap.to });
    swap = undefined;
  }

  function key(event: KeyboardEvent): void {
    modifiers(event);
    if (toolMenu && event.code === "Escape") {
      toolMenu = undefined;
      event.preventDefault();
      return;
    }
    if (menu || drag || event.repeat || event.defaultPrevented) return;
    if (swap) {
      if (event.code === "Escape") swap = undefined;
    } else if (event.code === "Escape" && isSettings) isSettings = false;
    else if ((event.target as Element).closest("input")) return;
    else if (event.code === "KeyF") center?.focusSearch();
    else if (event.code === "Escape" || event.code === "KeyQ") send({ type: "close" });
    else if (directions[event.code]) send({ type: "direction", bit: directions[event.code]! });
    else return;
    event.preventDefault();
  }

  // The menus must stay on the screen, not in the strip below it.
  if (window.visualViewport) Object.defineProperty(window.visualViewport, "height", { get: () => map?.height ?? innerHeight });
  listen(message => void receive(message));
  send({ type: "ready" });
</script>

{#snippet labelContent(item: Item)}
  <span class="icon">{#if icons[item.id]}<img src={icons[item.id]} alt="" draggable="false" />{/if}</span>
  {#if item.title}<span class="title">{item.title}</span>{/if}
{/snippet}

{#snippet ring(rect: Rect, width: number)}
  <rect stroke-width={width} x={rect.left + width / 2} y={rect.top + width / 2} width={Math.max(0, rect.width - width)} height={Math.max(0, rect.height - width)} rx={frameRadius - width / 2} />
{/snippet}

<svelte:window onpointermove={move} onpointerdown={press} onpointerup={release} onkeydown={key} onkeyup={modifiers} oncontextmenu={event => event.preventDefault()} />

{#if map}
  <main class:shown class:swaps={swap} class:accents={look.isAccent} style:--overview-tools-delay={`${look.toolsDelay}ms`} style:--overview-choices-delay={`${look.menuDelay}ms`} style:--overview-shade={`${look.shade}%`} style:--overview-dim={`${look.dim}%`} style:--overview-frame={look.hasFrames ? "#181818" : "transparent"} style:--overview-pin={look.hasPins ? 1 : 0} style:--overview-goal={look.goal} style:--overview-pointed={look.goal === "transparent" ? undefined : look.goal} style:--frame={`${frameWidth}px`} style:--radius={`${frameRadius}px`} style:--guide={map.settings.color} style:--pinned={map.settings.pinned}>
    {#each map.cells as cell (cell.workspace)}
      <section data-workspace={cell.workspace} class:active={cell.active} class:hovered={target.workspace === cell.workspace} class:tooled={hoveredCell === cell && !drag && !menu && !swap} class:swapped={swap && (swap.from === cell.workspace || swap.to === cell.workspace)} style={box(cell.rect)} style:--own={cell.color ? `#${cell.color}` : undefined}>
        <span class="name">{cell.workspace}{cell.name ? `  ${cell.name}` : ""}</span>
      </section>
    {/each}
    <svg class="frames" aria-hidden="true">
      <defs>
        {#each map.cells as { workspace, rect } (workspace)}
          <clipPath id={`cell-${workspace}`}><rect x={rect.left} y={rect.top} width={rect.width} height={rect.height} rx={frameRadius - frameWidth} /></clipPath>
        {/each}
        {#each frames as { id, rect, above } (id)}
          {#if above.length}
            <mask id={`window-${id}`} maskUnits="userSpaceOnUse" x={rect.left} y={rect.top} width={rect.width} height={rect.height}>
              <rect x={rect.left} y={rect.top} width={rect.width} height={rect.height} fill="#fff" />
              {#each above as other}<rect x={other.left} y={other.top} width={other.width} height={other.height} rx={frameRadius} fill="#000" />{/each}
            </mask>
          {/if}
        {/each}
      </defs>
      {#each frames as { id, workspace, rect, pinned, framed, above } (id)}
        <!-- Always as wide as the room that the picture leaves, so no gap shows between a frame and its picture and nothing changes its size under the pointer. -->
        {@const width = frameWidth}
        <g clip-path={id === drag?.id ? undefined : `url(#cell-${workspace})`}>
          <g class="frame" class:pinned class:last={active.has(id)} class:lit={target.workspace === workspace} class:goal={id === outlined} class:pointed={isInRow && !drag && id === outlined} class:shade={Boolean(outlined) && id !== outlined && workspace === goalWorkspace} class:bare={!framed} class:out={id !== goal && isOut(id)} mask={above.length ? `url(#window-${id})` : undefined}>
            <!-- The settings decide what a window has: an outline under the pointer, a dark frame (the base, which also shades the other windows of the workspace), thin lines for the last active window and the windows kept on top. -->
            <g class="base">{@render ring(rect, width)}</g>
            {#if id === outlined}{@render ring(rect, width)}{:else if framed}<g class="thin">{@render ring(rect, 2)}</g>{/if}
            <!-- A pinned window that is also the last active one shows both colors. -->
            {#if pinned && active.has(id) && id !== outlined}<g class="mark">{@render ring({ left: rect.left + 2, top: rect.top + 2, width: rect.width - 4, height: rect.height - 4 }, 2)}</g>{/if}
          </g>
        </g>
      {/each}
    </svg>
    <!-- The first item is the top window. -->
    {#each map.items as item, idx (item.id)}
      {#if !item.minimized}
        <div class="window" data-workspace={item.workspace} data-id={item.labelled ? item.id : undefined} style={box(drag?.rects[item.id] ?? item.rect)} style:z-index={item.id === drag?.id ? 999 : map.items.length - idx}></div>
      {/if}
    {/each}
    {#each drag ? [] : groups as { workspace, rect, ids, icons: copies } (ids[0])}
      <div class="group" data-workspace={workspace} data-row style={box(rect)}></div>
      {#each copies as { id, left } (id)}
        <div class="label icon-only" class:goal={id === goal} class:faint={workspace === goalWorkspace && id !== goal} class:out={isOut(id)} data-workspace={workspace} data-id={id} data-row style:left={`${left}px`} style:top={`${rect.top + 4}px`}><span class="icon"><img src={icons[id]} alt="" draggable="false" /></span></div>
      {/each}
    {/each}
    {#each map.items as item (item.id)}
      {#if item.labelled}
        {@const place = followDrag(item, places.get(item.id) ?? { left: 0, top: 0, iconOnly: false }, drag)}
        <div class="label" class:icon-only={place.iconOnly} class:minimized={item.minimized} class:dragged={item.id === drag?.id} class:goal={item.id === goal} class:faint={Boolean(place.inRow) && item.workspace === goalWorkspace && item.id !== goal} class:out={isOut(item.id)} class:away={isLifted && item.id === lifted?.id || isUnder(item, place)} class:hush={dock === item.workspace && !place.inRow && item.id !== hovered?.id} bind:this={labels[item.id]} data-workspace={item.workspace} data-id={item.id} data-row={place.inRow || undefined} style:left={`${place.left}px`} style:top={`${place.top}px`}>
          {@render labelContent(item)}
        </div>
      {/if}
    {/each}
    {#if map.quick}<QuickPanel quick={map.quick} {icons} />{/if}
    <aside style={box(map.center)}>
      {#if map.rule}<RuleCard rule={map.rule} workspace={map.cells.find(cell => cell.active)?.workspace ?? 1} />{:else}
      <Center bind:this={center} bind:query bind:isSettings {title} {status} {hints} options={map.settings.options} {icons} {foundIcons} {finds} {isWaiting} {results} {chosen}
        onChoose={choose} onOpen={(result, isNew) => { picked = result.key; open(result, isNew); }} onEnter={enter} />{/if}
    </aside>
    <!-- The toolbar of a workspace is there only while the pointer is on the workspace. It fades in and out with the accent color of the outline. -->
    {#each hoveredCell && !drag && !menu && !swap ? [hoveredCell] : [] as cell (cell.workspace)}
      {@const cellTools = sideOf(cell)}
      <div class="side" in:fade={{ duration: look.isStill ? 0 : 160 }} out:fade={{ duration: look.isStill ? 0 : 120 }}>
        <Tools {cell} cells={map.cells} rect={cellTools} color={look.isAccent ? undefined : colorOf(cell)} bridge={cellTools.bridge} isUp={cellTools.top + cellTools.height / 2 > map.height / 2} menuOpen={map.settings.menuOpen} open={toolMenu} onOpen={name => { toolMenu = name; }} onSwap={() => { swap = { from: cell.workspace }; }} />
      </div>
    {/each}
    {#if hoveredCell && !drag && !menu && !swap}
      {@const { rect } = hoveredCell}
      {#if rowTitle && hovered}
        <div class="row-title" style:left={`${rowTitle.left}px`} style:top={`${rowTitle.top}px`}><span class="title">{hovered.title}</span></div>
      {:else if hovered && !hovered.minimized}
        {@const fitted = fitButtons(hovered, rect, windowButtons(hovered, map.settings.buttons))}
        {@const tools = toolsOf(hovered, rect, fitted.shown.length)}
        <!-- The choices need about 240 px. Each window gets its buttons anew, so they wait a moment each time: a pointer that only passes does not see them. -->
        {#key hovered.id}
          <Tools item={hovered} cell={hoveredCell} cells={map.cells} buttons={fitted.shown} hidden={fitted.hidden} rect={tools} isLate isUp={tools.top + 240 > map.height} isLeft={tools.left + tools.width < 240} menuOpen={map.settings.menuOpen} open={toolMenu} onOpen={name => { toolMenu = name; }} />
        {/key}
      {/if}
    {/if}
    {#if lifted && liftedRect}
      <div class="label" class:icon-only={isBare} class:minimized={lifted.minimized} style:left="0" style:top={`${map.height}px`}>{@render labelContent(lifted)}</div>
      <div class="lifted-frame" style={box({ left: 0, top: map.height + labelRoom, width: liftedRect.width, height: liftedRect.height })}></div>
    {/if}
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
  /* The current workspace and one with a color have an outline in that color, the others in the black of the map. */
  /* --desk and --tab are registered colors (styles.css), so a change of them is a smooth change of the outline, the corners and the name together. */
  /* With its toolbar a workspace has square outer corners at the left: the toolbar goes on from the outline in one line, with no step where the round corner would start. The inner corners stay round. */
  section.tooled { border-top-left-radius: 0; border-bottom-left-radius: 0; }
  section { --desk: var(--own, #000); --tab: var(--own, var(--theme-workbench-border)); border-radius: calc(var(--radius) - var(--frame)); box-shadow: 0 0 0 var(--frame) var(--desk); background: rgb(0 0 0 / var(--overview-dim, 38%)); transition: background-color 180ms, --desk 180ms, --tab 180ms; }
  /* The square corners of the live pictures are covered in the color of the outline. */
  section::before { --size: calc(var(--radius) - var(--frame)); --corner: transparent calc(var(--size) - .5px), var(--desk) var(--size); position: absolute; inset: 0; content: ""; pointer-events: none;
    background: radial-gradient(circle at 100% 100%, var(--corner)) 0 0, radial-gradient(circle at 0 100%, var(--corner)) 100% 0, radial-gradient(circle at 100% 0, var(--corner)) 0 100%, radial-gradient(circle at 0 0, var(--corner)) 100% 100%; background-repeat: no-repeat; background-size: var(--size) var(--size); }
  section.active { --desk: var(--own, var(--karatala-color-accent)); --tab: var(--own, var(--karatala-color-accent)); }
  /* Under the pointer the outline, the name and the toolbar of a workspace have the accent color, whatever its own color is. A setting turns this off. */
  section.swapped, main.accents section.hovered { --desk: var(--karatala-color-accent); --tab: var(--karatala-color-accent); }
  .side { top: 0; left: 0; }
  .side :global(.tools) { animation: none; }
  .row-title { animation: title-in 100ms ease-out; }
  @keyframes title-in { from { opacity: 0; } }
  section:is(.active, .hovered) { background: transparent; }
  main.swaps { cursor: grabbing; }
  section.swapped { background: color-mix(in srgb, var(--karatala-color-accent) 25%, transparent); }
  .name { position: absolute; z-index: 1; top: 0; left: 50%; max-width: 80%; padding: 0 12px 4px; overflow: hidden; border-radius: 0 0 8px 8px; background: var(--tab); color: #fff; text-overflow: ellipsis; white-space: pre; transform: translateX(-50%); }
  .frames { inset: 0; width: 100%; height: 100%; pointer-events: none; }
  .frame { --mark: #aaa; fill: none; stroke: none; }
  .frame.lit { --mark: #fff; }
  .frame .base { fill: rgb(0 0 0 / 0%); stroke: var(--overview-frame, transparent); transition: fill 180ms; }
  .frame.bare .base { stroke: none; }
  /* Thin lines by the settings: the windows kept on top, and the last active window of a workspace. A window that is both has the second line inside the first. */
  .frame.pinned .thin, .frame .mark { stroke: var(--pinned); stroke-opacity: var(--overview-pin, 0); }
  .frame.last .thin { stroke: var(--mark); stroke-opacity: 1; }
  .frame.goal { stroke: var(--overview-goal, var(--karatala-color-accent)); }
  /* The pointer is on the icon in the row, away from the window, so the outline shows which window it is, also where the setting gives a window under the pointer none. */
  .frame.goal.pointed { stroke: var(--overview-pointed, var(--karatala-color-accent)); }
  /* A variant of the look: the other windows of the workspace are darker while the pointer is on a window. */
  .frame.shade .base { fill: rgb(0 0 0 / var(--overview-shade, 0%)); }
  /* The search leaves these out. */
  .frame.out .base { fill: rgb(0 0 0 / 70%); }
  .label.out { opacity: .2; }
  .label { z-index: 1000; display: grid; justify-items: center; gap: 3px; width: max-content; max-width: 150px; }
  .icon { width: 32px; height: 32px; }
  .icon img { width: 100%; height: 100%; object-fit: contain; filter: drop-shadow(0 1px 2px rgb(0 0 0 / 60%)); }
  .title { display: -webkit-box; max-width: 100%; overflow: hidden; border: solid transparent; border-width: 2px 8px 3px; border-radius: 8px; background: color-mix(in srgb, var(--karatala-color-background) 88%, transparent) border-box; font-size: var(--ui-font-small); line-height: 1.25; text-align: center; overflow-wrap: anywhere; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; }
  .icon-only .title { display: none; }
  /* In the row the icon of the window that a click opens is larger, and the other icons of its workspace are dimmed. */
  [data-row] .icon { transition: transform 120ms ease-out, opacity 120ms; }
  [data-row].goal .icon { transform: scale(1.22); }
  [data-row].faint .icon { opacity: .4; }
  .row-title { z-index: 1003; display: grid; justify-items: center; width: 260px; transform: translate(-50%, calc(-100% - 6px)); pointer-events: none; }
  .group { z-index: 1000; border-radius: 8px; background: color-mix(in srgb, var(--karatala-color-background) 88%, transparent); }
  .minimized { opacity: .65; }
  .dragged { z-index: 1001; }
  .away { visibility: hidden; }
  /* The pointer is on the row of the workspace. The icons fade out at once and come back a moment later, so a short way off the row does not blink. */
  .label > * { transition: opacity 120ms 150ms; }
  .label.hush { pointer-events: none; }
  .label.hush > * { opacity: 0; transition-delay: 0s; }
  .lifted-frame { border: var(--frame) solid var(--karatala-color-accent); border-radius: var(--radius); }
  .guide { z-index: 1000; min-width: 2px; min-height: 2px; background: var(--guide); pointer-events: none; }
  /* The column is as wide as the card, also where the search or the hints would need more. */
  aside { display: grid; grid-template-columns: minmax(0, 1fr); grid-template-rows: auto 1fr auto; gap: 10px; justify-items: center; padding: 14px 18px; border-radius: calc(var(--radius) - var(--frame)); background: var(--karatala-color-surface); text-align: center; }
</style>
