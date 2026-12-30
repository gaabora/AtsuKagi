<script lang="ts">
  // The folders with programs. Each change is saved at once. A new folder comes from the dialog of Windows.
  import Button from "@karatala/ui/UiButton.svelte";
  import NumberStepper from "@karatala/ui/UiNumberStepper.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import TextInput from "@karatala/ui/UiTextInput.svelte";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { ProgramFolder } from "./host";
  import type { ProgramsModel } from "./programs.svelte";
  import { typesOf } from "./table";

  let { model }: { model: ProgramsModel } = $props();
  const PLUS = "M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6z";
  const CROSS = "M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z";

  let busy = $state(false);
  const folders = $derived(model.state?.folders ?? []);
  const locked = $derived(busy || !model.state || !!model.state.problem);

  async function run(work: () => Promise<unknown>): Promise<void> {
    busy = true;
    await work();
    busy = false;
  }

  const change = (path: string, part: Partial<ProgramFolder>) => void run(() => model.saveFolders(folders.map(folder => folder.path === path ? { ...folder, ...part } : folder)));

  /** A refused text goes back to the saved one. */
  async function changeTypes(folder: ProgramFolder, input: HTMLInputElement): Promise<void> {
    const types = typesOf(input.value);
    if (types.join() !== folder.types.join()) await run(() => model.saveFolders(folders.map(entry => entry.path === folder.path ? { ...entry, types } : entry)));
    input.value = (folders.find(entry => entry.path === folder.path) ?? folder).types.join(", ");
  }

  function remove(folder: ProgramFolder, trigger: HTMLElement): void {
    confirmation.ask({ label: "Remove folder?", message: `The programs of ${folder.path} leave the list. No file is deleted.`, confirmLabel: "Remove folder", trigger, run: () => model.saveFolders(folders.filter(entry => entry.path !== folder.path)) });
  }

  function countText(folder: ProgramFolder): string {
    if (folder.programs === null) return model.state?.reading ? "reading" : "";
    const closed = folder.closed ? `, ${folder.closed} ${folder.closed === 1 ? "folder" : "folders"} did not open` : "";
    return `${folder.programs} ${folder.programs === 1 ? "program" : "programs"}${closed}`;
  }
</script>

<section class="settings-group program-folders">
  <h2>Folders</h2>
  <div class="folders-top">
    <span>The start menu is always in the list. Add folders with more programs.</span>
    <Button text="Add folder" path={PLUS} disabled={locked} onclick={() => void run(() => model.addFolder())} />
  </div>
  {#each folders as folder (folder.path)}
    <div class="setting-row folder-row" data-folder={folder.path}>
      <span class="folder-meta"><span title={folder.path}>{folder.path}</span><small>{countText(folder)}</small></span>
      <span class="folder-controls">
        <SegmentedControl label={`Programs of ${folder.path}`} value={folder.show ? "show" : "hide"} disabled={locked} options={[{ value: "show", label: "show all" }, { value: "hide", label: "hide all" }]} onChange={next => change(folder.path, { show: next === "show" })} />
        <span class="folder-depth" title="How many levels of subfolders are read. 0 reads only the folder itself."><NumberStepper label={`Levels of subfolders in ${folder.path}`} value={folder.depth} min={0} max={9} largeStep={1} suffix="levels" disabled={locked} onchange={depth => change(folder.path, { depth })} /></span>
        <span class="folder-types"><TextInput value={folder.types.join(", ")} disabled={locked} spellcheck="false" autocomplete="off" title="File types, for example exe, lnk" aria-label={`File types in ${folder.path}`} onchange={event => void changeTypes(folder, event.currentTarget)} onkeydown={event => { if (event.key === "Enter") event.currentTarget.blur(); }} /></span>
        <Button variant="icon" filled={false} tone="danger" path={CROSS} label={`Remove folder ${folder.path}`} disabled={locked} onclick={event => remove(folder, event.currentTarget)} />
      </span>
    </div>
  {/each}
</section>

<style>
  .folders-top { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px 16px; padding: 2px 0 8px; color: var(--karatala-color-muted); }
  .folder-row { display: grid; grid-template-columns: minmax(0, 1fr) auto; align-items: center; gap: 4px 12px; min-height: 36px; padding-block: 5px; }
  .folder-meta { display: grid; min-width: 0; }
  .folder-meta > * { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .folder-meta small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .folder-controls { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
  .folder-types { width: 96px; }
  @container (max-width: 640px) { .folder-row { grid-template-columns: minmax(0, 1fr); } }
</style>
