<script lang="ts">
  // The Programs page: which programs the program search will know. Only the Rust version has it (native/core/src/programs_page.rs); the choice is kept in programs.json.
  import { onMount } from "svelte";
  import Button from "@karatala/ui/UiButton.svelte";
  import FolderList from "../programs/FolderList.svelte";
  import ProgramsTable from "../programs/ProgramsTable.svelte";
  import RuleList from "../programs/RuleList.svelte";
  import { createProgramsHost } from "../programs/host";
  import { ProgramsModel } from "../programs/programs.svelte";

  const model = new ProgramsModel(createProgramsHost());
  onMount(() => { void model.load(); return () => model.close(); });
</script>

<div class="programs-page">
  <header class="page-header">
    <h1>Programs</h1>
    <p>The programs that the search of the workspace overview finds. New programs show at once, unless a rule or a folder hides them. A short name, for example ps, puts its program first.</p>
  </header>
  {#if model.state?.problem}
    <div class="programs-problem" role="alert"><p class="programs-error">{model.state.problem}</p><Button text="Try again" onclick={() => void model.load()} /></div>
  {/if}
  {#if model.error}<p class="programs-error" role="alert">{model.error}</p>{/if}
  <FolderList {model} />
  <RuleList {model} />
  <ProgramsTable {model} />
</div>

<style>
  .programs-page :global(.programs-error) { margin: 0 0 8px; color: var(--delete); }
  .programs-problem { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
</style>
