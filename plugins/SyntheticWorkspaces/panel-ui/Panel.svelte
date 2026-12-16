<script lang="ts">
  import { mapCells, menuPoint, panelLayout, type PanelState, type PanelWorkspace } from './panel-model';

  let { send }: { send: (name: string, payload: Record<string, unknown>) => void } = $props();
  let state = $state<PanelState | null>(null);
  export function setState(next: PanelState | null) { state = next; }

  const layout = $derived(state ? panelLayout(state) : null);
  const edge = $derived(state?.settings.edge ?? 'bottom');
  const buttonWidth = $derived(state?.settings.buttonWidth ?? 200);

  let now = $state(new Date());
  $effect(() => {
    const timer = setInterval(() => { now = new Date(); }, 10000);
    return () => clearInterval(timer);
  });
  const time = $derived(now.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }));
  const date = $derived(now.toLocaleDateString([], { day: '2-digit', month: '2-digit' }));
  const fullDate = $derived(now.toLocaleDateString([], { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' }));

  function openMenu(event: MouseEvent, kind: 'window' | 'group' | 'toolbar', id: string) {
    event.preventDefault();
    const target = event.currentTarget as HTMLElement;
    // A menu opens at the panel side of the button, so it never covers the panel. A window menu keeps the pointer position along the panel.
    const rect = target.getBoundingClientRect();
    const along = edge === 'left' || edge === 'right' ? { left: rect.left, right: rect.right, top: event.clientY, bottom: event.clientY } : { left: event.clientX, right: event.clientX, top: rect.top, bottom: rect.bottom };
    const point = menuPoint(edge, kind === 'window' ? along : rect, window.devicePixelRatio);
    send('OpenPanelMenu', { kind, id, x: point.x, y: point.y });
  }

  function trayClick(event: MouseEvent, id: string, button: 'left' | 'right' | 'double' | 'middle') {
    event.preventDefault();
    send('ClickTrayIcon', { id, button, x: Math.round(event.clientX * window.devicePixelRatio), y: Math.round(event.clientY * window.devicePixelRatio) });
  }

  function groupIcons(workspace: PanelWorkspace) {
    return workspace.windows.filter(window => window.icon).slice(0, 3);
  }
</script>

<svelte:window oncontextmenu={event => event.preventDefault()} />

{#if layout && state}
  <div class="panel" class:vertical={layout.vertical} data-edge={edge}>
    <div class="map" role="group" aria-label="Workspaces">
      {#each state.workspaces as workspace (workspace.id)}
        {@const cell = mapCells[workspace.slot]}
        {#if cell}
          <button class="cell" class:active={workspace.isActive} class:used={workspace.windows.length > 0}
            style:grid-column={cell[0] + 1} style:grid-row={cell[1] + 1} style:--color={workspace.color}
            title={workspace.badge + ' ' + workspace.label + ' (' + workspace.windows.length + ')'} aria-label={workspace.label}
            onclick={() => send('SwitchWorkspace', { workspaceId: workspace.id })}></button>
        {/if}
      {/each}
    </div>

    {#if layout.toolbarRows.length}
      <div class="toolbar" role="toolbar" aria-label="Commands">
        {#each layout.toolbarRows as row, rowIndex (rowIndex)}
          <div class="toolbar-row">
            {#each row as item (item.kind + ':' + item.id)}
              <button class="tool" class:group={item.kind === 'group'} title={item.tooltip} aria-label={item.label}
                onclick={event => item.kind === 'group' ? openMenu(event, 'toolbar', item.id) : send('RunPanelCommand', { id: item.id })}
                oncontextmenu={event => item.kind === 'group' ? openMenu(event, 'toolbar', item.id) : event.preventDefault()}>
                {#if item.display !== 'text'}
                  {#if item.icon && 'image' in item.icon}<img src={item.icon.image} alt="" />
                  {:else if item.icon && 'text' in item.icon}<span class="glyph">{item.icon.text}</span>
                  {:else}<span class="glyph">{item.label.slice(0, 1)}</span>{/if}
                {/if}
                {#if item.display !== 'icons'}<span class="tool-label">{item.label}</span>{/if}
                {#if item.kind === 'group'}<span class="chevron">▾</span>{/if}
              </button>
            {/each}
          </div>
        {/each}
      </div>
    {/if}

    <div class="windows" role="toolbar" aria-label="Windows">
      {#each layout.windows as window (window.runtimeRecordId)}
        <button class="window" class:active={window.isActive} class:minimized={window.minimized} class:hung={window.notResponding}
          style:--color={window.color} style:max-width={layout.showTitles ? buttonWidth + 'px' : null} title={window.title}
          onclick={() => send('ActivatePanelWindow', { runtimeRecordId: window.runtimeRecordId })}
          oncontextmenu={event => openMenu(event, 'window', window.runtimeRecordId)}>
          {#if window.icon}<img src={window.icon} alt="" />{:else}<span class="letter">{window.appName.slice(0, 1).toUpperCase()}</span>{/if}
          {#if layout.showTitles}<span class="title">{window.title || window.appName}</span>{/if}
        </button>
      {/each}

      {#each layout.otherWindows as item (item.window.runtimeRecordId)}
        <button class="window other" style:--color={item.workspace.color} title={item.workspace.label + ': ' + item.window.title}
          onclick={() => send('ActivatePanelWindow', { runtimeRecordId: item.window.runtimeRecordId })}
          oncontextmenu={event => openMenu(event, 'window', item.window.runtimeRecordId)}>
          {#if item.window.icon}<img src={item.window.icon} alt="" />{:else}<span class="letter">{item.window.appName.slice(0, 1).toUpperCase()}</span>{/if}
        </button>
      {/each}
    </div>

    {#if layout.groups.length}
      <div class="groups" role="toolbar" aria-label="Other workspaces">
        {#each layout.groups as workspace (workspace.id)}
          <button class="group" style:--color={workspace.color} title={workspace.badge + ' ' + workspace.label + ': ' + workspace.windows.map(window => window.title).join(', ')}
            onclick={event => openMenu(event, 'group', workspace.id)} oncontextmenu={event => openMenu(event, 'group', workspace.id)}>
            <span class="stack">
              {#each groupIcons(workspace) as window (window.runtimeRecordId)}<img src={window.icon} alt="" />{/each}
            </span>
            <span class="count">{workspace.windows.length}</span>
          </button>
        {/each}
      </div>
    {/if}

    <div class="spacer"></div>

    {#if state.tray.length}
      <div class="tray" role="toolbar" aria-label="Notification icons">
        {#each state.tray as item (item.id)}
          <button class="tray-icon" title={item.tip} aria-label={item.tip}
            onclick={event => trayClick(event, item.id, 'left')} ondblclick={event => trayClick(event, item.id, 'double')}
            oncontextmenu={event => trayClick(event, item.id, 'right')} onauxclick={event => event.button === 1 && trayClick(event, item.id, 'middle')}>
            {#if item.icon}<img src={item.icon} alt="" />{:else}<span class="glyph">•</span>{/if}
          </button>
        {/each}
      </div>
    {/if}

    <div class="clock" title={fullDate}>
      <span class="time">{time}</span>
      {#if state.settings.size >= 36 && !layout.vertical}<span class="date">{date}</span>{/if}
    </div>
  </div>
{/if}
