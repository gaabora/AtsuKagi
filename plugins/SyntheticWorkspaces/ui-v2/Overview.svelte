<script lang="ts">
  import IconButton from '@karatala/ui-komandir/IconButton.svelte';
  import { SvelteMap } from 'svelte/reactivity';
  import type { Controller } from './controller';
  import { slots, type WindowCard } from './protocol';
  import { loadedIconAccent, outlineSpaces, windowOutline } from './outline';
  import { project, type Rect } from './geometry';
  import { hasTile, tileArea, tileDividers, type TileDivider } from './tile-layout';

  const { controller }: { controller: Controller } = $props();
  let choice = $state('');
  let layoutChoice = $state('');
  let outlineChoice = $state('');
  const iconSwatches = new SvelteMap<string, string>();
  let copyStatus = $state('');
  const view = { subscribe: (listener: Parameters<Controller['subscribe']>[0]) => controller.subscribe(listener) };
  const unitRect = { left: 0, top: 0, width: 100, height: 100 };
  const state = $derived($view.state);
  const outlineGroups = $derived(outlineSpaces(state?.spaces ?? []));
  const preferredWindow = $derived(outlineChoice || $view.selectedWindow || outlineGroups.find(space => space.active)?.focusedWindow || '');
  const outlineCard = $derived(outlineGroups.flatMap(space => space.cards).find(card => card.id === preferredWindow));
  const selectedOutline = $derived(outlineCard ? windowOutline(outlineCard, iconSwatches.get(outlineCard.id) ?? '') : null);
  const layoutSpaces = $derived(state?.spaces.filter(space => space.tilePreview || !space.tiledMonitorKeys.includes(state?.monitor?.key ?? '')) ?? []);
  const layoutSpace = $derived(layoutSpaces.find(space => space.id === layoutChoice) || layoutSpaces.find(space => space.slot === $view.selected) || layoutSpaces[0]);
  const draftCount = $derived(state?.draftCount ?? 0);
  const closeLabel = $derived(draftCount ? 'Apply changes and close' : 'Close overview');
  const thumbnails = $derived($view.thumbnails);
  const apps = $derived([...new Map(state?.spaces.flatMap(space => space.cards.filter(card => card.thumbnailAppId).map(card => [card.thumbnailAppId, card] as const))).values()]);
  const app = $derived(apps.find(card => card.thumbnailAppId === choice) || apps[0]);
  const hints = (values: string[] | undefined, fallback: string) => values?.length ? values.map(value => value.length === 1 ? value.toUpperCase() : value).join(' / ') : fallback;
  const label = (name: string) => name ? name.slice(0, 1).toUpperCase() : '?';

  function frameTransform(from: Rect, to: Rect) {
    return `translate(${100 * (to.left - from.left) / from.width}%, ${100 * (to.top - from.top) / from.height}%) scale(${to.width / from.width}, ${to.height / from.height})`;
  }

  function offsetFromLanding(visual: Rect, landing: Rect) {
    return Math.abs(visual.left - landing.left) > .75 || Math.abs(visual.top - landing.top) > .75 ||
      Math.abs(visual.width - landing.width) > .75 || Math.abs(visual.height - landing.height) > .75;
  }

  function dividerFrame(divider: TileDivider): Rect {
    const { bounds, axis, share } = divider;
    return axis === 'x' ? { ...bounds, left: bounds.left + Math.floor(bounds.width * share / 1000), width: 0 }
      : { ...bounds, top: bounds.top + Math.floor(bounds.height * share / 1000), height: 0 };
  }

  function showImage(node: HTMLElement, image?: HTMLImageElement) {
    function update(next?: HTMLImageElement) {
      if (!next) { node.replaceChildren(); return; }
      if (node.firstChild === next) return;
      next.alt = '';
      next.className = 'window-thumbnail';
      next.draggable = false;
      node.replaceChildren(next);
    }
    update(image);
    return { update };
  }

  function readSwatch(node: HTMLImageElement, initial: { card: WindowCard; needed: boolean }) {
    let target = initial;
    function sample() {
      if (target.needed && node.getAttribute('src') === target.card.icon && node.complete && node.naturalWidth) {
        iconSwatches.set(target.card.id, loadedIconAccent(node));
      }
    }
    node.addEventListener('load', sample);
    sample();
    return {
      update(next: typeof initial) {
        if (next.card.id === target.card.id && next.card.icon === target.card.icon && next.needed === target.needed) return;
        iconSwatches.delete(target.card.id);
        target = next;
        sample();
      },
      destroy() { node.removeEventListener('load', sample); iconSwatches.delete(target.card.id); }
    };
  }

  async function copyJournal() {
    try { await navigator.clipboard.writeText(controller.journalText()); copyStatus = 'Copied'; }
    catch {
      const active = document.activeElement;
      const field = document.createElement('textarea');
      field.value = controller.journalText();
      field.className = 'clipboard-field';
      document.body.append(field);
      field.select();
      try { copyStatus = document.execCommand('copy') ? 'Copied' : 'Copy failed. Select the text to copy.'; }
      catch { copyStatus = 'Copy failed. Select the text to copy.'; }
      finally { field.remove(); if (active instanceof HTMLElement) active.focus({ preventScroll: true }); }
    }
  }
</script>

<svelte:window onblur={() => controller.cancel()} onkeydown={controller.keyDown} />

<div id="workspace-grid" class="workspace-grid" data-session={state?.session} data-draft-count={draftCount} role="grid" tabindex="0" aria-label="Eight workspaces and Control Center"
  onpointermove={controller.pointerMove} onpointerup={controller.pointerUp}
  onpointercancel={controller.pointerCancel} onlostpointercapture={controller.pointerCancel} oncontextmenu={event => event.preventDefault()} ondragstart={event => event.preventDefault()}>
  {#each slots as slot (slot)}
    {#if slot === 'center'}
      <div class="workspace-cell controls" data-slot={slot} role="gridcell" tabindex="-1" aria-selected={$view.selected === slot}>
        <header class="control-header">
          <h1>Control Center</h1>
          <IconButton id="close-button" label={closeLabel} title={closeLabel} ghost onclick={controller.close}>
            <svg class="control-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m18 6-12 12M6 6l12 12"/></svg>
          </IconButton>
        </header>
        {#if draftCount}<p id="draft-status" class="status" role="status">{draftCount} {draftCount === 1 ? 'change' : 'changes'} pending. Choose a workspace or window, or close to apply.</p>{/if}
        <p id="key-hints" class="hints">Click to open · Drag to move · WASD: select · {hints($view.state?.confirmKeys, 'Enter')}: confirm · {hints($view.state?.backKeys, 'Escape')}: back</p>
        {#if $view.state?.resizeGesture && $view.state.resizeGesture !== 'off'}
          <p class="hints">{ $view.state.resizeGesture === 'right' ? 'Right drag' : $view.state.resizeGesture === 'alt-right' ? 'Alt + right drag' : $view.state.resizeGesture === 'ctrl-right' ? 'Ctrl + right drag' : 'Shift + right drag' }: resize</p>
        {/if}
        {#if state?.tileEditingEnabled && layoutSpace}
          <div class="layout-controls">
            <label for="layout-space">Workspace <select id="layout-space" value={layoutSpace.id} onchange={event => { layoutChoice = event.currentTarget.value; }}>
              {#each layoutSpaces as item (item.id)}<option value={item.id}>{item.name || item.direction}</option>{/each}
            </select></label>
            <button type="button" class="layout-toggle" disabled={!$view.available} aria-pressed={!!layoutSpace.tilePreview}
              onclick={() => controller.setTiling(layoutSpace.id, !layoutSpace.tilePreview)}>Tiling {layoutSpace.tilePreview ? 'on' : 'off'}</button>
          </div>
          <p class="hints">Drop on a tile edge to split · Alt + drag to float · Drag a divider to resize</p>
        {/if}
        <p id="activity-status" class="status" role="status">{$view.ghost?.tile?.problem || $view.message}</p>
        {#if outlineGroups.length}
          <details id="outline-panel">
            <summary>Window outline</summary>
            <label>Window <select id="outline-window" value={outlineCard?.id || ''} onchange={event => { outlineChoice = event.currentTarget.value; }}>
              <option value="" disabled>Choose a window</option>
              {#each outlineGroups as space (space.id)}
                <optgroup label={space.name || space.direction}>
                  {#each space.cards as card (card.id)}<option value={card.id}>{card.title}</option>{/each}
                </optgroup>
              {/each}
            </select></label>
            {#if outlineCard && selectedOutline}
              {#key state?.session + ':' + outlineCard.id}
                <div class="outline-tools">
                  <label>Color <input type="color" id="outline-color" value={selectedOutline.color} disabled={!$view.available} onchange={event => {
                    if (!outlineCard || !selectedOutline || !event.currentTarget.isConnected) return;
                    const input = event.currentTarget;
                    const color = input.value;
                    input.value = selectedOutline.color;
                    controller.setOutlineColor(outlineCard.id, color);
                  }} /></label>
                  <span>{selectedOutline.source}</span>
                  <IconButton id="outline-reset" label="Reset to automatic color" title="Reset to automatic color" ghost disabled={!$view.available || !outlineCard.outlineOverride}
                    onclick={() => { if (outlineCard) controller.setOutlineColor(outlineCard.id, ''); }}>
                    <svg class="control-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="M3 12a9 9 0 1 0 2.6-6.4L3 8m0-5v5h5"/></svg>
                  </IconButton>
                  {#if outlineCard.outlineSessionOnly && outlineCard.outlineSaveEligible}
                    <button id="outline-save-profile" class="layout-toggle" type="button" disabled={!$view.available}
                      onclick={() => { if (outlineCard) controller.setOutlineColor(outlineCard.id, outlineCard.outlineOverride, true); }}>Save to profile</button>
                  {/if}
                </div>
                <p class="outline-help hints">Marks this window when it was last active.
                  {outlineCard.outlineSaveEligible ? (outlineCard.outlineSessionOnly ? 'This choice is temporary. You can now save it.' : 'Custom colors stay with its window profile.') : 'For this session only.'}</p>
              {/key}
            {/if}
          </details>
        {/if}
        {#if app}
          <details id="thumbnail-panel">
            <summary>App thumbnails</summary>
            <label>App <select id="thumbnail-app" bind:value={choice}>
              {#each apps as item (item.thumbnailAppId)}<option value={item.thumbnailAppId}>{item.appName || item.title}</option>{/each}
            </select></label>
            <label>Refresh <select id="thumbnail-mode" value={app.thumbnailMode} disabled={!$view.available} onchange={event => controller.setThumbnailMode(app.id, event.currentTarget.value)}>
              <option value="resize">On resize (default)</option><option value="off">Off</option><option value="slow">Every 30 s when visible</option>
            </select></label>
            {#if !$view.state?.thumbnailAvailable}<p class="hints">Capture is not installed. These settings apply when it is available.</p>{/if}
          </details>
        {/if}
        <details id="journal-panel">
          <summary>Journal <span id="journal-count">{$view.journal.length} / 300</span></summary>
          <div class="journal-actions">
            <IconButton id="journal-copy" label="Copy journal" title="Copy journal" ghost onclick={copyJournal}>
              <svg class="control-icon" viewBox="0 0 24 24" aria-hidden="true"><rect x="8" y="8" width="13" height="13" rx="2"/><path d="M16 5V4a1 1 0 0 0-1-1H4a1 1 0 0 0-1 1v11a1 1 0 0 0 1 1h1"/></svg>
            </IconButton>
            <IconButton id="journal-clear" label="Clear journal view" title="Clear journal view" ghost onclick={() => { controller.clearJournal(); copyStatus = 'View cleared'; }}>
              <svg class="control-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m7 21-4-4a2 2 0 0 1 0-3L14 3a2 2 0 0 1 3 0l4 4a2 2 0 0 1 0 3L10 21zM6 11l8 8m-7 2h14"/></svg>
            </IconButton>
            <span id="journal-status" class="hints" role="status">{copyStatus}</span>
          </div>
          <!-- svelte-ignore a11y_no_noninteractive_tabindex (Allow keyboard users to scroll the journal.) -->
          <pre id="journal-lines" tabindex="0" aria-label="Action journal">{$view.journal.map(row => new Date(row.at).toLocaleTimeString() + ' ' + row.line).join('\n')}</pre>
        </details>
      </div>
    {:else}
      {@const space = state?.spaces.find(item => item.slot === slot)}
      <div class="workspace-cell" class:selected={$view.selected === slot} data-slot={slot} data-cell={space?.id} data-workspace-id={space?.id}
        style:--space-color={space?.color} role="gridcell" aria-label={space?.name || space?.direction || slot} aria-selected={$view.selected === slot} tabindex="-1">
        {#if space && state?.monitor}
          {@const overCell = $view.ghost?.workspaceId === space.id ? $view.ghost : undefined}
          {@const tile = overCell?.tile}
          {@const splitter = $view.divider?.workspaceId === space.id ? $view.divider : undefined}
          {@const tileRoot = space.tilePreview?.root ?? ''}
          {@const workArea = tileArea(state.monitor)}
          {@const tileMotion = !!space.tilePreview && $view.ghost?.kind === 'move'}
          <button type="button" class="workspace-target" tabindex="-1" aria-label={'Open ' + (space.name || space.direction)} aria-disabled={!$view.available} onclick={() => controller.openSpace(space.id)}></button>
          {#each space.cards as card (card.id)}
            {@const shifted = splitter?.shifts.get(card.id) ?? $view.ghost?.shifts?.get(card.id)}
            {@const at = project(shifted?.from ?? card.frame, state.monitor, unitRect)}
            {@const to = shifted ? project(shifted.to, state.monitor, unitRect) : null}
            {@const ghosted = $view.ghost?.card.id === card.id}
            <button type="button" class="window-rect" class:active-window={space.focusedWindow === card.id} class:selected-window={$view.selectedWindow === card.id} class:drag-shadow={ghosted}
              class:tile-motion={tileMotion} class:divider-motion={!!splitter} class:floating-window={!!space.tilePreview && !hasTile(tileRoot, card.id)}
              style:--tile-shift={to ? frameTransform(at, to) : undefined}
              data-runtime-record-id={card.id} tabindex="-1" aria-label={card.title} aria-disabled={!$view.available} title={card.title}
              style:left={at.left + '%'} style:top={at.top + '%'} style:width={at.width + '%'} style:height={at.height + '%'}
              style:--window-color={card.color} style:--window-outline={space.focusedWindow === card.id ? windowOutline(card, iconSwatches.get(card.id) ?? '').color : undefined}
              onpointerdown={event => controller.pointerDown(event, card.id)}
              onclick={event => { if (!event.detail) controller.focusWindow(card.id); }}>
              <span class="image-anchor" use:showImage={ghosted ? undefined : thumbnails.get(card.id)}></span>
              <span class="window-title">{card.title}</span>
              {#if card.icon}<img class="window-icon" src={card.icon} alt="" draggable="false"
                use:readSwatch={{ card, needed: !card.outlineOverride && !card.borderColor && (space.focusedWindow === card.id || outlineCard?.id === card.id) }} />{:else}<span class="window-fallback">{label(card.appName)}</span>{/if}
            </button>
          {/each}
          {#each tileDividers(splitter?.root ?? tileRoot, workArea) as divider (divider.path)}
            {@const at = project(dividerFrame(divider), state.monitor, unitRect)}
            <button type="button" class="tile-divider" class:columns={divider.axis === 'x'} class:rows={divider.axis === 'y'} class:is-adjusting={!!splitter}
              data-divider-path={divider.path} tabindex="-1" aria-label={divider.axis === 'x' ? 'Resize tile columns' : 'Resize tile rows'}
              aria-disabled={!$view.available || !!$view.ghost} style:left={at.left + '%'} style:top={at.top + '%'}
              style:--rail-size={(divider.axis === 'x' ? at.height : at.width) + '%'} onpointerdown={event => controller.dividerDown(event, space.id, divider)}></button>
          {/each}
          {#if overCell && !overCell.pending}
            {#if tile}
              {@const area = project(workArea, state.monitor, unitRect)}
              {@const target = project(overCell.candidate.frame, state.monitor, unitRect)}
              <span class="drop-cue tile-target" class:tile-blocked={!!tile.problem} data-tile-edge={tile.hit.edge}
                style:left={area.left + '%'} style:top={area.top + '%'} style:width={area.width + '%'} style:height={area.height + '%'}
                style:--drop-color={overCell.card.color} style:--tile-shift={frameTransform(area, target)} aria-hidden="true">
                {#if tile.problem}<svg viewBox="0 0 24 24" fill="none"><circle cx="12" cy="12" r="9"/><path d="m6 18 12-12"/></svg>{/if}
              </span>
            {:else if overCell.landing && offsetFromLanding(overCell.candidate.visual, overCell.landing)}
              {@const at = project(overCell.candidate.frame, state.monitor, unitRect)}
              <span class="drop-cue freeform-target" style:left={at.left + '%'} style:top={at.top + '%'} style:width={at.width + '%'} style:height={at.height + '%'}
                style:--drop-color={overCell.card.color} aria-hidden="true"></span>
            {/if}
            {#if overCell.candidate.guideX !== null}<span class="snap-guide vertical" style:left={overCell.candidate.guideX + '%'}></span>{/if}
            {#if overCell.candidate.guideY !== null}<span class="snap-guide horizontal" style:top={overCell.candidate.guideY + '%'}></span>{/if}
          {/if}
          {#if space.name || space.active}<span class="workspace-title">{space.name}{space.active ? (space.name ? ' · Active' : 'Active') : ''}</span>{/if}
        {/if}
      </div>
    {/if}
  {/each}
</div>

{#if $view.ghost}
  {@const ghost = $view.ghost}
  {@const at = ghost.candidate.visual}
  <div class="window-rect drag-ghost" class:is-pending-drop={ghost.pending} data-ghost="" style:--window-color={ghost.card.color}
    style:left={at.left + 'px'} style:top={at.top + 'px'} style:width={at.width + 'px'} style:height={at.height + 'px'} aria-hidden="true">
    <span class="image-anchor" use:showImage={thumbnails.get(ghost.card.id)}></span>
    <span class="window-title">{ghost.card.title}</span>
    {#if ghost.card.icon}<img class="window-icon" src={ghost.card.icon} alt="" draggable="false" />{:else}<span class="window-fallback">{label(ghost.card.appName)}</span>{/if}
  </div>
{/if}
