<script>
  import Button from '@karatala/ui-komandir/Button.svelte';

  const slots = ['nw', 'n', 'ne', 'w', 'center', 'e', 'sw', 's', 'se'];
</script>

<main class="overview-shell">
  <div id="workspace-grid" class="workspace-grid" role="grid" aria-label="Eight workspaces and Control Center">
    {#each slots as slot (slot)}
      {#if slot === 'center'}
        <div class="workspace-cell control-center" data-slot="center" role="gridcell" tabindex="-1" aria-label="Control Center">
          <header class="control-heading">
            <h1>Control Center</h1>
            <Button id="close-button" aria-label="Close overview">Close</Button>
          </header>
          <p id="key-hints">W A S D: select · Enter: confirm · Escape: back</p>
          <div class="control-status">
            <span id="activity-status" role="status">Loading workspaces…</span>
            <span id="message" role="status"></span>
          </div>
          <details id="journal-panel" class="overview-journal">
            <summary>Journal <span id="journal-count">0 / 300</span></summary>
            <div class="journal-body">
              <div class="journal-toolbar">
                <Button id="journal-copy">Copy</Button>
                <Button id="journal-clear">Clear view</Button>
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
