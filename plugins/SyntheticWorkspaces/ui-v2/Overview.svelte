<script lang="ts">
  import IconButton from '@karatala/ui-komandir/IconButton.svelte';
  import type { Controller } from './controller';
  import { slots } from './protocol';
  import { project } from './geometry';

  const { controller }: { controller: Controller } = $props();
  let choice = $state('');
  let copyStatus = $state('');
  const view = { subscribe: (listener: Parameters<Controller['subscribe']>[0]) => controller.subscribe(listener) };
  const unitRect = { left: 0, top: 0, width: 100, height: 100 };
  const state = $derived($view.state);
  const draftCount = $derived(state?.draftCount ?? 0);
  const closeLabel = $derived(draftCount ? 'Apply changes and close' : 'Close overview');
  const thumbnails = $derived($view.thumbnails);
  const apps = $derived([...new Map(state?.spaces.flatMap(space => space.cards.filter(card => card.thumbnailAppId).map(card => [card.thumbnailAppId, card] as const))).values()]);
  const app = $derived(apps.find(card => card.thumbnailAppId === choice) || apps[0]);
  const hints = (values: string[] | undefined, fallback: string) => values?.length ? values.map(value => value.length === 1 ? value.toUpperCase() : value).join(' / ') : fallback;
  const label = (name: string) => name ? name.slice(0, 1).toUpperCase() : '?';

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
        <p id="activity-status" class="status" role="status">{$view.message}</p>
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
      <div class="workspace-cell" class:selected={$view.selected === slot} class:drop-target={$view.ghost?.workspaceId === space?.id && !!space && !$view.ghost?.pending} data-slot={slot} data-cell={space?.id} data-workspace-id={space?.id}
        style:--space-color={space?.color} role="gridcell" aria-label={space?.name || space?.direction || slot} aria-selected={$view.selected === slot} tabindex="-1">
        {#if space && state?.monitor}
          <button type="button" class="workspace-target" tabindex="-1" aria-label={'Open ' + (space.name || space.direction)} aria-disabled={!$view.available} onclick={() => controller.openSpace(space.id)}></button>
          {#each space.cards as card (card.id)}
            {@const at = project(card.frame, state.monitor, unitRect)}
            {@const ghosted = $view.ghost?.card.id === card.id}
            <button type="button" class="window-rect" class:active-window={space.focusedWindow === card.id} class:selected-window={$view.selectedWindow === card.id} class:drag-shadow={ghosted}
              data-runtime-record-id={card.id} tabindex="-1" aria-label={card.title} aria-disabled={!$view.available} title={card.title}
              style:left={at.left + '%'} style:top={at.top + '%'} style:width={at.width + '%'} style:height={at.height + '%'}
              style:--window-color={card.color} onpointerdown={event => controller.pointerDown(event, card.id)}
              onclick={event => { if (!event.detail) controller.focusWindow(card.id); }}>
              <span class="image-anchor" use:showImage={ghosted ? undefined : thumbnails.get(card.id)}></span>
              <span class="window-title">{card.title}</span>
              {#if card.icon}<img class="window-icon" src={card.icon} alt="" draggable="false" />{:else}<span class="window-fallback">{label(card.appName)}</span>{/if}
            </button>
          {/each}
          {#if space.name || space.active}<span class="workspace-title">{space.name}{space.active ? (space.name ? ' · Active' : 'Active') : ''}</span>{/if}
          {#if $view.ghost?.workspaceId === space.id && !$view.ghost.pending}
            {#if $view.ghost.candidate.guideX !== null}<span class="snap-guide vertical" style:left={$view.ghost.candidate.guideX + '%'}></span>{/if}
            {#if $view.ghost.candidate.guideY !== null}<span class="snap-guide horizontal" style:top={$view.ghost.candidate.guideY + '%'}></span>{/if}
          {/if}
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
