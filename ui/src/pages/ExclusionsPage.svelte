<script lang="ts">
  // The Exclusions page: the shared window lists. A hotkey uses a list in "Off in these windows"; a plugin can use one in its own way.
  import WindowListsPanel from "../windows/WindowListsPanel.svelte";
</script>

<div class="exclusions-page">
  <header class="page-header">
    <h1>Exclusions</h1>
    <p>Named lists of windows. A hotkey uses a list in "Off in these windows" of its values. A plugin can use a list in its own way, for example "only in these windows". A change of a list works for everything that uses it.</p>
  </header>
  <WindowListsPanel />
</div>
