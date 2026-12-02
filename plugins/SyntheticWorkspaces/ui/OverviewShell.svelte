<script>
  import IconButton from '@karatala/ui-komandir/IconButton.svelte';

  const slots = ['nw', 'n', 'ne', 'w', 'center', 'e', 'sw', 's', 'se'];
</script>

<main class="overview-shell">
  <div id="workspace-grid" class="workspace-grid" role="grid" aria-label="Eight workspaces and Control Center">
    {#each slots as slot (slot)}
      {#if slot === 'center'}
        <div class="workspace-cell control-center" data-slot="center" role="gridcell" tabindex="-1" aria-label="Control Center">
          <header class="control-heading">
            <h1>Control Center</h1>
            <IconButton id="close-button" label="Close overview" title="Close overview" ghost>
              <svg class="control-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m18 6-12 12M6 6l12 12" /></svg>
            </IconButton>
          </header>
          <p id="key-hints">W A S D: select · Enter: confirm · Escape: back</p>
          <div class="control-status">
            <span id="activity-status" role="status">Loading workspaces…</span>
            <span id="message" role="status"></span>
          </div>
          <details id="thumbnail-panel" class="overview-options" hidden>
            <summary>App thumbnails</summary>
            <div class="thumbnail-options">
              <label>App <select id="thumbnail-app"></select></label>
              <label>Refresh <select id="thumbnail-mode">
                <option value="resize">On resize (default)</option>
                <option value="off">Off</option>
                <option value="slow">Every 30 s when visible</option>
              </select></label>
              <p id="thumbnail-helper-status" hidden>Capture is not installed. These settings apply when it is available.</p>
            </div>
          </details>
          <details id="journal-panel" class="overview-journal">
            <summary>Journal <span id="journal-count">0 / 300</span></summary>
            <div class="journal-body">
              <div class="journal-toolbar">
                <IconButton id="journal-copy" label="Copy journal" title="Copy journal" ghost>
                  <svg class="control-icon" viewBox="0 0 24 24" aria-hidden="true"><rect x="8" y="8" width="13" height="13" rx="2" /><path d="M16 5V4a1 1 0 0 0-1-1H4a1 1 0 0 0-1 1v11a1 1 0 0 0 1 1h1" /></svg>
                </IconButton>
                <IconButton id="journal-clear" label="Clear journal view" title="Clear journal view" ghost>
                  <svg class="control-icon" viewBox="0 0 24 24" aria-hidden="true"><path d="m7 21-4-4a2 2 0 0 1 0-3L14 3a2 2 0 0 1 3 0l4 4a2 2 0 0 1 0 3L10 21zM6 11l8 8m-7 2h14" /></svg>
                </IconButton>
                <span id="journal-status" role="status"></span>
              </div>
              <!-- svelte-ignore a11y_no_noninteractive_tabindex (Keyboard users can scroll the journal.) -->
              <pre id="journal-lines" tabindex="0" aria-label="Action journal"></pre>
            </div>
          </details>
        </div>
      {:else}
        <div class="workspace-cell" data-slot={slot} role="gridcell" tabindex="-1"></div>
      {/if}
    {/each}
  </div>
</main>
