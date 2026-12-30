<script lang="ts">
  // The page of the plugin Hotkey Modes: the list of modes and their next levels, and an editor for the level chosen there.
  // The keyboard is the editor: a click on a key chooses it, and the form below gives it an action or makes it open a next level.
  // A modifier key on the board (or the Layer control) shows the keys of that layer, such as Shift + M. The entry hotkey of a top mode is a
  // line of [HOTKEYS] with EnterHotkeyMode(mode), recorded with the hotkey recorder and saved at once. Everything else is saved with Save:
  // the host checks every line and writes the whole section, or nothing. Leaving the page with changes asks first, as on Key rules.
  import Button from "@karatala/ui/UiButton.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import { onMount, untrack } from "svelte";
  import { useAppContext } from "../../context";
  import HotkeyControl from "../HotkeyControl.svelte";
  import { openModeRecorder } from "../assign";
  import type { PickerKey } from "../keyboard";
  import { confirmation } from "../../overlays/confirm.svelte";
  import type { BoardDrag } from "../KeyboardBoard.svelte";
  import ModeMenu from "./ModeMenu.svelte";
  import { menuModel, signOfModifier } from "./menuModel";
  import { ENTER_ACTION, editorState, isModeName, isTopMode, keyText, keyWords, moveKey, nextOf, normalKey, sampleModes, titleOf, topOf, withoutLevel, type HotkeyModeEntry, type HotkeyModesReply, type ModeKeyEntry } from "./modes";

  const { store, recorder } = useAppContext();
  const ids = $props.id();
  const LAYERS = [{ value: "", label: "No modifier" }, { value: "+", label: "Shift" }, { value: "^", label: "Ctrl" }, { value: "!", label: "Alt" }, { value: "#", label: "Win" }];
  const REFUSED = new Set(["Esc", "Backspace"]);

  let saved = $state<HotkeyModeEntry[]>([]);
  let draft = $state<HotkeyModeEntry[]>([]);
  let problems = $state<string[]>([]);
  let loading = $state(true);
  let saving = $state(false);
  let message = $state<{ tone: "error" | "ok"; text: string } | null>(null);
  let chosenName = $state("");
  let layer = $state("");
  let chosenKey = $state("");
  let newName = $state("");
  let actionProblem = $state("");
  /** The key whose action waits for its new key, chosen with a click or Enter on the board. */
  let moving = $state("");
  /** The keys of a level from before the last move, for Undo. */
  let beforeMove = $state<{ level: string; keys: ModeKeyEntry[] } | null>(null);

  const dirty = $derived(JSON.stringify(draft) !== JSON.stringify(saved));
  const level = $derived(draft.find(mode => mode.name === chosenName) ?? draft[0]);
  const model = $derived(level ? menuModel(editorState(level, draft, layer, store.actionCatalog)) : null);
  const chosenText = $derived(chosenKey ? keyText(layer, chosenKey) : "");
  const chosenEntry = $derived(level?.keys.find(entry => normalKey(entry.key) === normalKey(chosenText)));
  const entryHotkeys = $derived(level && isTopMode(level.name) ? store.hotkeyEntries.filter(entry => entry.action.replace(/\s/g, "").toLowerCase() === `${ENTER_ACTION}(${level.name})`.replace(/\s/g, "").toLowerCase()).map(entry => entry.hotKey) : []);
  const actionNames = $derived(store.actionCatalog.filter(item => item.key !== ENTER_ACTION));

  async function load(): Promise<void> {
    loading = true;
    const reply: HotkeyModesReply = await store.host.getHotkeyModes().catch((error: Error) => ({ ok: false, error: error.message }));
    loading = false;
    if (!reply.ok) { message = { tone: "error", text: reply.error || "The modes could not be read." }; return; }
    saved = reply.modes ?? [];
    problems = reply.problems ?? [];
    reset();
  }

  function reset(): void {
    draft = structuredClone($state.snapshot(saved));
    if (!draft.some(mode => mode.name === chosenName)) chosenName = draft[0]?.name ?? "";
    chosenKey = "";
    actionProblem = "";
    moving = "";
    beforeMove = null;
  }

  async function save(): Promise<boolean> {
    saving = true;
    const reply: HotkeyModesReply = await store.host.saveHotkeyModes($state.snapshot(draft)).catch((error: Error) => ({ ok: false, error: error.message }));
    saving = false;
    if (!reply.ok) {
      message = { tone: "error", text: reply.error || "The modes were not saved." };
      problems = reply.problems ?? problems;
      return false;
    }
    saved = reply.modes ?? $state.snapshot(draft);
    draft = structuredClone($state.snapshot(saved));
    problems = reply.problems ?? [];
    beforeMove = null;
    message = { tone: "ok", text: "Modes saved. They work now." };
    return true;
  }

  function changeLevel(change: Partial<HotkeyModeEntry>): void {
    if (!level) return;
    draft = draft.map(mode => mode.name === level.name ? { ...mode, ...change } : mode);
    message = null;
    beforeMove = null;
  }

  /** Gives the action of one key to another key of the level. Two keys with actions change places. */
  function move(from: string, to: string): void {
    if (!level) return;
    const keys = moveKey(level.keys, from, to);
    if (keys === level.keys) return;
    const isSwap = level.keys.some(entry => normalKey(entry.key) === normalKey(to));
    const before = { level: level.name, keys: $state.snapshot(level.keys) };
    changeLevel({ keys });
    beforeMove = before;
    actionProblem = "";
    message = { tone: "ok", text: isSwap ? `${keyWords(from)} and ${keyWords(to)} changed places.` : `Moved from ${keyWords(from)} to ${keyWords(to)}.` };
  }

  function undoMove(): void {
    const before = beforeMove;
    if (!before) return;
    draft = draft.map(mode => mode.name === before.level ? { ...mode, keys: before.keys } : mode);
    beforeMove = null;
    chosenKey = "";
    message = { tone: "ok", text: "The keys are back." };
  }

  const canTake = (entry: PickerKey) => !entry.modifier && !REFUSED.has(entry.value);
  const drag: BoardDrag = {
    canStart: entry => canTake(entry) && !!level?.keys.some(key => normalKey(key.key) === normalKey(keyText(layer, entry.value))),
    canDrop: canTake,
    onDrop: (from, to) => { moving = ""; move(keyText(layer, from.value), keyText(layer, to.value)); chosenKey = to.value; },
  };

  function cancelMove(event: KeyboardEvent): void {
    if (!moving || event.key !== "Escape") return;
    event.preventDefault();
    event.stopImmediatePropagation();
    moving = "";
  }

  function addMode(name: string, title = name): void {
    const clean = name.trim();
    if (!isModeName(clean) || clean.includes(".")) { message = { tone: "error", text: "A name has letters, digits, spaces, _ and -." }; return; }
    if (draft.some(mode => mode.name.toLowerCase() === clean.toLowerCase())) { message = { tone: "error", text: `There is already a mode ${clean}.` }; return; }
    draft = [...draft, { name: clean, title, view: "keyboard", timeout: null, other: "leave", show: "always", keys: [] }];
    chosenName = clean;
    chosenKey = "";
    newName = "";
    message = { tone: "ok", text: "Click a key on the keyboard to give it an action." };
  }

  function createSample(): void {
    const has = (name: string) => store.actionCatalog.some(item => item.key === name);
    draft = sampleModes(has, store.actionCatalog[0]?.key ?? "");
    chosenName = draft[0]!.name;
    message = { tone: "ok", text: "A sample mode is ready. Change it as you like, then Save. Give it a hotkey after the save." };
  }

  async function removeLevel(trigger: HTMLElement): Promise<void> {
    if (!level) return;
    const name = level.name;
    const yes = await confirmation.decide({ label: `Remove ${titleOf(level)}?`, message: isTopMode(name) ? "The mode, its next levels and their keys go away after Save. Its hotkeys stay; remove them here first if you do not need them." : "The level, its keys and the key that opens it go away after Save.", confirmLabel: "Remove", trigger });
    if (!yes) return;
    draft = withoutLevel(draft, name);
    chosenName = isTopMode(name) ? draft.find(isTop)?.name ?? "" : name.split(".").slice(0, -1).join(".");
    chosenKey = "";
  }
  const isTop = (mode: HotkeyModeEntry) => isTopMode(mode.name);

  function press(entry: PickerKey): void {
    if (entry.modifier) { const sign = signOfModifier(entry.value); layer = layer === sign ? "" : sign; chosenKey = ""; return; }
    if (REFUSED.has(entry.value)) { message = { tone: "error", text: `${entry.name} closes the mode or goes back, so it cannot have an action.` }; return; }
    if (moving) { const from = moving; moving = ""; move(from, keyText(layer, entry.value)); chosenKey = entry.value; return; }
    chosenKey = chosenKey === entry.value ? "" : entry.value;
    actionProblem = "";
    message = null;
  }

  function setAction(action: string): void {
    if (!level || !chosenText) return;
    const others = level.keys.filter(entry => normalKey(entry.key) !== normalKey(chosenText));
    changeLevel({ keys: action.trim() || chosenEntry ? [...others, { key: chosenText, action }] : others });
  }

  async function checkAction(action: string): Promise<void> {
    if (!action.trim() || nextOf(action)) { actionProblem = ""; return; }
    const found = await store.checkAction(action);
    actionProblem = found[0]?.message ?? "";
  }

  function removeKey(): void {
    if (!level) return;
    changeLevel({ keys: level.keys.filter(entry => normalKey(entry.key) !== normalKey(chosenText)) });
    chosenKey = "";
  }

  /** The key opens a new next level, named after the key, with the title of the key. */
  function makeNextLevel(): void {
    if (!level || !chosenKey) return;
    const base = `${level.name}.${chosenKey.replace(/[^\p{L}\p{N}_\- ]/gu, "") || "Next"}`;
    let name = base;
    for (let count = 2; draft.some(mode => mode.name.toLowerCase() === name.toLowerCase()); count++) name = `${base}${count}`;
    setAction(`${ENTER_ACTION}(${name})`);
    draft = [...draft, { name, title: `${chosenKey} keys`, view: "", timeout: null, other: "", show: "", keys: [] }];
    message = { tone: "ok", text: `The key opens ${name}. Choose it in the list to give it keys.` };
  }

  const depthOf = (name: string) => name.split(".").length - 1;
  const ordered = $derived([...draft].sort((first, second) => first.name.localeCompare(second.name)));
  const problemsOf = (name: string) => problems.filter(text => text.toLowerCase().includes(`${name.toLowerCase()}.`));
  const showKind = (show: string) => show === "never" ? "never" : /^\d+$/.test(show) ? "wait" : show === "always" ? "always" : "";

  async function askLeave(): Promise<boolean> {
    if (!dirty) return true;
    const choice = await confirmation.chooseLeave({ label: "Save the modes?", message: "The hotkey modes have changes that are not saved.", trigger: document.activeElement instanceof HTMLElement ? document.activeElement : null, save });
    return choice !== "cancel";
  }
  const guard = () => askLeave();
  onMount(() => {
    void load();
    return () => { if (store.leaveGuard === guard) store.leaveGuard = null; };
  });
  $effect(() => { store.leaveGuard = dirty ? guard : (store.leaveGuard === guard ? null : store.leaveGuard); });
  $effect(() => { const active = dirty; untrack(() => void store.host.setCloseGuard(active)); return () => { void store.host.setCloseGuard(false); }; });
</script>

<svelte:window onkeydowncapture={cancelMove} />

<section class="modes-panel" aria-labelledby={`${ids}-heading`} aria-busy={loading || saving}>
  <div class="modes-head">
    <h2 id={`${ids}-heading`}>Modes</h2>
    <p class="hint">A hotkey opens the menu of a mode; then one key runs an action. Escape or any other key closes the menu, and that key does not reach the program.</p>
  </div>

  {#if !loading && !draft.length}
    <div class="modes-empty">
      <p>No hotkey modes yet. A mode puts many actions behind one hotkey, for example Alt + F1 and then E to maximize a window.</p>
      <div class="modes-tools">
        <Button tone="primary" onclick={createSample}>Create from sample</Button>
        <form class="new-mode" onsubmit={event => { event.preventDefault(); addMode(newName); }}>
          <input type="text" bind:value={newName} placeholder="Name of a new mode" aria-label="Name of a new mode" spellcheck="false" />
          <Button type="submit" disabled={!newName.trim()}>New mode</Button>
        </form>
      </div>
    </div>
  {:else if level && model}
    <div class="modes-body">
      <nav class="mode-list" aria-label="Modes and their levels">
        <ul>
          {#each ordered as mode (mode.name)}
            {@const count = problemsOf(mode.name).length}
            <li style={`--depth: ${depthOf(mode.name)}`}>
              <button type="button" class="mode-item" class:chosen={mode.name === level.name} aria-current={mode.name === level.name ? "true" : undefined} onclick={() => { chosenName = mode.name; chosenKey = ""; layer = ""; moving = ""; }}>
                <span class="mode-name">{titleOf(mode)}</span>
                <small>{mode.keys.length} key{mode.keys.length === 1 ? "" : "s"}{#if count} · {count} problem{count === 1 ? "" : "s"}{/if}</small>
              </button>
            </li>
          {/each}
        </ul>
        <form class="new-mode" onsubmit={event => { event.preventDefault(); addMode(newName); }}>
          <input type="text" bind:value={newName} placeholder="New mode" aria-label="Name of a new mode" spellcheck="false" />
          <Button type="submit" disabled={!newName.trim()}>Add</Button>
        </form>
      </nav>

      <div class="mode-editor">
        <div class="editor-row">
          <label class="field"><span>Title</span><input type="text" value={level.title} placeholder={titleOf(level)} oninput={event => changeLevel({ title: event.currentTarget.value })} /></label>
          <span class="mode-id" title="The name in the config file and in EnterHotkeyMode">{level.name}</span>
          <Button variant="icon" filled={false} tone="danger" label={`Remove ${titleOf(level)}`} onclick={event => void removeLevel(event.currentTarget)}>×</Button>
        </div>

        {#if isTopMode(level.name)}
          <div class="editor-row">
            <span class="field-label">Hotkey</span>
            {#each entryHotkeys as hotkey (hotkey)}
              <HotkeyControl {hotkey} label={`Hotkey of ${titleOf(level)}`} onAssign={trigger => openModeRecorder(store, recorder, level.name, titleOf(level), hotkey, trigger)} onRemove={trigger => openModeRecorder(store, recorder, level.name, titleOf(level), hotkey, trigger)} />
            {/each}
            {#if saved.some(mode => mode.name === level.name)}
              <HotkeyControl hotkey="" label={`Hotkey of ${titleOf(level)}`} short={entryHotkeys.length > 0} onAssign={trigger => openModeRecorder(store, recorder, level.name, titleOf(level), "", trigger)} onRemove={() => {}} />
            {:else}
              <span class="hint">Save the mode first, then give it a hotkey.</span>
            {/if}
          </div>
          <div class="options">
            <span class="field-label">View</span>
            <SegmentedControl label="View" value={level.view || "keyboard"} options={[{ value: "keyboard", label: "Keyboard" }, { value: "list", label: "List" }]} onChange={(value: "keyboard" | "list") => changeLevel({ view: value })} />
            <span class="field-label">Another key</span>
            <SegmentedControl label="Another key" value={level.other || "leave"} options={[{ value: "leave", label: "Only closes" }, { value: "pass", label: "Goes to the program" }]} onChange={(value: "leave" | "pass") => changeLevel({ other: value })} />
            <span class="field-label">Menu</span>
            <span class="option-line">
              <SegmentedControl label="Menu" value={showKind(level.show) || "always"} options={[{ value: "always", label: "At once" }, { value: "wait", label: "After a wait" }, { value: "never", label: "Never" }]} onChange={(value: string) => changeLevel({ show: value === "wait" ? "400" : value })} />
              {#if showKind(level.show) === "wait"}<input class="number" type="number" min="0" max="5000" step="100" value={level.show} aria-label="Wait before the menu, ms" oninput={event => changeLevel({ show: `${Math.max(0, Math.min(5000, Number(event.currentTarget.value) || 0))}` })} /> ms{/if}
            </span>
            <span class="field-label">Close after</span>
            <span class="option-line">
              <input class="number" type="number" min="0" max="600" step="1" value={level.timeout ? level.timeout / 1000 : 0} aria-label="Close after this many seconds without a key, 0 for never" oninput={event => { const seconds = Math.max(0, Math.min(600, Number(event.currentTarget.value) || 0)); changeLevel({ timeout: seconds ? seconds * 1000 : null }); }} />
              s without a key (0: never)
            </span>
          </div>
        {:else}
          <p class="hint">A next level uses the options of {titleOf(draft.find(mode => mode.name === topOf(level.name)) ?? level)}. Backspace goes back to the level before.</p>
        {/if}

        <div class="editor-row">
          <span class="field-label">Layer</span>
          <SegmentedControl label="Layer" value={layer} options={LAYERS} onChange={(value: string) => { layer = value; chosenKey = ""; }} />
        </div>

        <div class="board-place">
          <ModeMenu {model} chosen={chosenKey} editing {drag} onPress={press} />
        </div>

        {#if moving}
          <div class="key-form" role="status">
            <span>Choose the new key for <strong>{keyWords(moving)}</strong>. A modifier key shows its layer. A key with an action changes places with it.</span>
            <Button onclick={() => { moving = ""; }}>Cancel the move</Button>
          </div>
        {:else if chosenKey}
          {@const next = nextOf(chosenEntry?.action ?? "")}
          <div class="key-form" aria-label={`Key ${chosenText}`}>
            <strong>{keyWords(chosenText)}</strong>
            {#if next}
              <span>opens <button type="button" class="link" onclick={() => { chosenName = next; chosenKey = ""; layer = ""; }}>{next}</button></span>
            {:else}
              <input type="text" list={`${ids}-actions`} value={chosenEntry?.action ?? ""} placeholder="Action, for example MinimizeWindow" aria-label="Action of the key" spellcheck="false"
                oninput={event => setAction(event.currentTarget.value)} onchange={event => void checkAction(event.currentTarget.value)} />
              <Button onclick={makeNextLevel}>Next level</Button>
            {/if}
            {#if chosenEntry}<Button onclick={() => { moving = chosenText; }}>Move to another key</Button>{/if}
            {#if chosenEntry}<Button tone="danger" onclick={removeKey}>Remove key</Button>{/if}
            {#if actionProblem}<p class="key-error" role="alert">{actionProblem}</p>{/if}
          </div>
          <datalist id={`${ids}-actions`}>
            {#each actionNames as item (item.key)}<option value={item.key}>{item.label} ({item.group})</option>{/each}
          </datalist>
        {:else}
          <p class="hint">Click a key to give it an action. Pull a key to another key to move its action. A modifier key shows its layer.</p>
        {/if}

        {#each problemsOf(level.name) as text (text)}<p class="key-error">{text}</p>{/each}
      </div>
    </div>
  {/if}

  <div class="modes-footer">
    {#if message}<p class={["modes-message", message.tone]} role={message.tone === "error" ? "alert" : "status"}>{message.text}{#if beforeMove}{" "}<button type="button" class="link" onclick={undoMove}>Undo</button>{/if}</p>{/if}
    {#if dirty}<span class="hint">Unsaved changes</span>{/if}
    <Button onclick={reset} disabled={!dirty || saving}>Cancel</Button>
    <Button tone="primary" onclick={() => void save()} disabled={!dirty || saving}>Save</Button>
  </div>
</section>

<style>
  .modes-panel { display: grid; gap: 10px; min-width: 0; margin-top: 8px; }
  .modes-head h2 { margin: 0 0 2px; font-size: 14px; }
  .hint { margin: 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .modes-empty { display: grid; gap: 10px; padding: 14px; border: 1px dashed var(--karatala-color-border, var(--karatala-color-edge)); border-radius: 6px; }
  .modes-empty p { margin: 0; }
  .modes-tools { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 14px; }
  .new-mode { display: flex; gap: 6px; min-width: 0; }
  .new-mode input { flex: 1 1 120px; min-width: 0; height: 26px; }
  .modes-body { display: grid; grid-template-columns: minmax(150px, 200px) minmax(0, 1fr); gap: 14px; align-items: start; }
  @container (max-width: 760px) { .modes-body { grid-template-columns: minmax(0, 1fr); } }
  .mode-list { display: grid; gap: 8px; }
  .mode-list ul { display: grid; gap: 2px; margin: 0; padding: 0; list-style: none; }
  .mode-list li { padding-left: calc(var(--depth) * 14px); }
  .mode-item { display: grid; width: 100%; padding: 5px 8px; border: 0; border-radius: 4px; color: inherit; background: transparent; font: inherit; text-align: left; cursor: pointer; }
  .mode-item small { color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .mode-item:hover:where(:global([data-ui-hover="true"] *)) { background: color-mix(in srgb, var(--karatala-color-text) 7%, transparent); }
  .mode-item.chosen { background: color-mix(in srgb, var(--karatala-color-accent) 18%, transparent); }
  .mode-item:focus-visible { outline: 2px solid var(--karatala-color-accent); outline-offset: -2px; }
  .mode-name { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
  .mode-editor { display: grid; gap: 10px; min-width: 0; }
  .editor-row { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 10px; min-width: 0; }
  .field { display: inline-flex; align-items: center; gap: 8px; }
  .field input { width: 220px; height: 26px; }
  .field-label, .field > span { color: var(--karatala-color-muted); }
  .mode-id { color: var(--karatala-color-muted); font-family: var(--karatala-font-mono, monospace); font-size: var(--ui-font-small); }
  .options { display: grid; grid-template-columns: max-content minmax(0, 1fr); align-items: center; justify-items: start; gap: 6px 12px; }
  .option-line { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 6px; color: var(--karatala-color-muted); }
  .number { width: 72px; height: 26px; }
  /* The keyboard keeps its size and scrolls sideways in a narrow window. */
  .board-place { min-width: 0; overflow-x: auto; }
  .board-place :global(.mode-card) { width: 1000px; max-width: none; }
  .key-form { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 10px; }
  .key-form input { flex: 1 1 260px; min-width: 160px; max-width: 460px; height: 26px; }
  .key-error { margin: 0; color: var(--theme-status-delete); font-size: var(--ui-font-small); }
  .link { padding: 0; border: 0; color: var(--karatala-color-accent); background: none; font: inherit; text-decoration: underline; cursor: pointer; }
  .modes-footer { display: flex; flex-wrap: wrap; align-items: center; justify-content: flex-end; gap: 6px 10px; }
  .modes-message { flex: 1 1 200px; margin: 0; }
  .modes-message.error { color: var(--theme-status-delete); }
  .modes-message.ok { color: var(--karatala-color-muted); }
</style>
