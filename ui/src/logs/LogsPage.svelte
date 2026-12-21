<script lang="ts">
  // Application log. AHK adds lines through SettingsPageBridge.appendLogs while this page is active.
  // The store keeps the last LOG_BUFFER_SIZE lines, so the table never has more rows than that.
  import Button from "@karatala/ui/UiButton.svelte";
  import IconButton from "@karatala/ui/UiButton.svelte";
  import ContextMenu from "@karatala/ui/UiContextMenu.svelte";
  import DataTable from "@karatala/ui/UiDataTable.svelte";
  import Dropdown from "@karatala/ui/UiDropdown.svelte";
  import HelpButton from "@karatala/ui/UiHelpButton.svelte";
  import Icon from "@karatala/ui/UiIcon.svelte";
  import Notification from "@karatala/ui/UiNotification.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import TableRow from "@karatala/ui/UiTableRow.svelte";
  import { ALL_SOURCES, LEVEL_FILTERS, countNewer, filterLogs, formatLogLine, formatLogLines, isAtEnd, lastId, levelFilterFor, levelName, levelsUpTo, logSources, normalizeLogs, settingTarget, shortTime, type LevelFilterValue, type LogLine } from "./logs";
  import { LOG_BUFFER_SIZE, type SettingsStore } from "../settings/store.svelte";

  let { store }: { store: SettingsStore } = $props();

  const COPY_ICON = "M16 1H4a2 2 0 0 0-2 2v14h2V3h12V1zm3 4H8a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2zm0 16H8V7h11v14z";
  const DOWN_ICON = "M11 4h2v12l5.5-5.5 1.42 1.42L12 19.84l-7.92-7.92L5.5 10.5 11 16V4z";
  const HELP = "Each level also shows the more important levels. New lines scroll into view; scroll up to pause, and use Newest to continue. Click a line to show its full text. Right-click a line or press Ctrl+C on it to copy it. Up and Down move between lines.";

  let levelFilter = $state<LevelFilterValue>("4");
  let source = $state(ALL_SOURCES);
  let searchText = $state("");
  let query = $state("");
  let debounce: ReturnType<typeof setTimeout> | undefined;
  let scroller = $state<HTMLDivElement>();
  let follow = $state(true);
  let pausedAfterId = $state(-1);
  let expanded = $state<Record<string, boolean>>({});
  let focusKey = $state("");
  let menu = $state<{ line: LogLine; left: number; top: number; anchor: HTMLElement | null } | null>(null);
  let menuOrigin: HTMLElement | null = null;
  let notice = $state<{ id: number; text: string; tone: "success" | "danger" } | null>(null);
  let noticeId = 0;

  // AHK can send a level filter with the state, for example [0, 1] after hotkey problems.
  $effect(() => {
    const filter = store.state?.logLevelFilter;
    if (Array.isArray(filter) && filter.length) levelFilter = levelFilterFor(filter);
  });

  const lines = $derived(normalizeLogs(store.state?.logs ?? []));
  const sources = $derived(logSources(lines));
  const activeSource = $derived(sources.includes(source) ? source : ALL_SOURCES);
  const sourceOptions = $derived([{ value: ALL_SOURCES, label: "All sources" }, ...sources.map(name => ({ value: name, label: name }))]);
  const shown = $derived(filterLogs(lines, levelsUpTo(Number(levelFilter)), query, activeSource).slice(-LOG_BUFFER_SIZE));
  const newCount = $derived(follow ? 0 : countNewer(shown, pausedAfterId));
  const tabKey = $derived(shown.some(line => line.key === focusKey) ? focusKey : shown.at(-1)?.key ?? "");

  // Follow new lines while the view is at the end. The effect runs after the rows are in the DOM.
  $effect(() => {
    void shown;
    if (follow && scroller) scroller.scrollTop = scroller.scrollHeight;
  });

  $effect(() => () => clearTimeout(debounce));

  function onScroll(): void {
    if (!scroller) return;
    const atEnd = isAtEnd(scroller.scrollTop, scroller.clientHeight, scroller.scrollHeight);
    if (atEnd === follow) return;
    if (!atEnd) pausedAfterId = lastId(shown);
    follow = atEnd;
  }

  function jumpToNewest(): void {
    follow = true;
    if (scroller) scroller.scrollTop = scroller.scrollHeight;
  }

  function search(value: string): void {
    searchText = value;
    clearTimeout(debounce);
    debounce = setTimeout(() => query = value, 200);
  }

  function goTo(line: LogLine): void {
    const target = settingTarget(line.settingRef);
    if (target) void store.goTo(target);
  }

  function toggle(line: LogLine): void {
    focusKey = line.key;
    expanded[line.key] = !expanded[line.key];
  }

  async function copy(text: string, count: number): Promise<void> {
    try {
      await navigator.clipboard.writeText(text);
      notice = { id: ++noticeId, text: count === 1 ? "Line copied." : `${count} lines copied.`, tone: "success" };
    } catch (error) {
      console.error("Failed to copy log lines", error);
      notice = { id: ++noticeId, text: "Could not copy to the clipboard. Try again.", tone: "danger" };
    }
  }

  function onRowKey(event: KeyboardEvent & { currentTarget: HTMLButtonElement }, line: LogLine): void {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "c") {
      event.preventDefault();
      void copy(formatLogLine(line), 1);
      return;
    }
    if (!["ArrowUp", "ArrowDown", "Home", "End"].includes(event.key) || !scroller) return;
    event.preventDefault();
    const buttons = [...scroller.querySelectorAll<HTMLButtonElement>(".log-message")];
    const idx = buttons.indexOf(event.currentTarget);
    const next = event.key === "Home" ? 0 : event.key === "End" ? buttons.length - 1 : idx + (event.key === "ArrowUp" ? -1 : 1);
    const button = buttons[Math.max(0, Math.min(buttons.length - 1, next))];
    if (!button) return;
    focusKey = button.dataset.key ?? "";
    button.focus({ preventScroll: true });
    button.scrollIntoView({ block: "nearest" });
  }

  function openMenu(event: MouseEvent & { currentTarget: HTMLElement }, line: LogLine): void {
    event.preventDefault();
    const origin = event.currentTarget.querySelector<HTMLElement>(".log-message") ?? event.currentTarget;
    // A menu key press has no pointer position, so the menu opens below the row.
    const fromKeyboard = event.clientX === 0 && event.clientY === 0;
    focusKey = line.key;
    menuOrigin = origin;
    menu = { line, left: event.clientX, top: event.clientY, anchor: fromKeyboard ? event.currentTarget : null };
  }

  function runFromMenu(action: (line: LogLine) => void): void {
    const line = menu?.line;
    menu = null;
    if (line) action(line);
  }
</script>

<section class="logs-page">
  <header class="page-header logs-header">
    <h1>Logs</h1>
    <HelpButton message={HELP} />
  </header>
  <div class="logs-toolbar">
    <input type="search" aria-label="Search logs" placeholder="Search" value={searchText} oninput={event => search(event.currentTarget.value)} />
    <SegmentedControl label="Level" value={levelFilter} options={LEVEL_FILTERS.map(choice => ({ ...choice }))} onChange={value => levelFilter = value} />
    <div class="logs-source"><Dropdown label="Source" value={activeSource} options={sourceOptions} onChange={value => source = value} /></div>
  </div>

  <div class="logs-frame">
    <div class="logs-scroller" bind:this={scroller} onscroll={onScroll}>
      {#if shown.length}
        <DataTable role="table" aria-label="Log lines" class="logs-table">
          <div class="ui-table-header" role="row">
            <span role="columnheader">Time</span>
            <span role="columnheader">Level</span>
            <span role="columnheader">Source</span>
            <span role="columnheader">Message</span>
            <span role="columnheader"><span class="hidden-label">Actions</span></span>
          </div>
          {#each shown as line (line.key)}
            <TableRow class={`log-row${expanded[line.key] ? " expanded" : ""}`} oncontextmenu={event => openMenu(event, line)}>
              <span role="cell" class="log-time" title={line.time}>{shortTime(line.time)}</span>
              <span role="cell" class={`log-level level-${line.level}`}>{levelName(line.level)}</span>
              <span role="cell" class="log-source" title={line.source}>{line.source ?? ""}</span>
              <span role="cell" class={`log-text level-${line.level}`}>
                <Button variant="row" class="log-message" title={expanded[line.key] ? undefined : line.text} aria-expanded={Boolean(expanded[line.key])} data-key={line.key} tabindex={line.key === tabKey ? 0 : -1} onclick={() => toggle(line)} onkeydown={event => onRowKey(event, line)}><span class="log-message-text">{line.text}</span></Button>
              </span>
              <span role="cell" class="log-actions">
                {#if line.settingRef}
                  <IconButton variant="icon" filled={false} label="Go to setting" tabindex={-1} onclick={() => goTo(line)}><Icon name="toolbar.properties" size={14} /></IconButton>
                {/if}
                <IconButton variant="icon" filled={false} class="log-copy" label="Copy line" tabindex={-1} onclick={() => copy(formatLogLine(line), 1)}><Icon path={COPY_ICON} size={14} /></IconButton>
              </span>
            </TableRow>
          {/each}
        </DataTable>
      {:else}
        <p class="logs-empty">{lines.length ? "No lines match the filters." : "No logs yet."}</p>
      {/if}
    </div>
    {#if !follow}
      <div class="logs-jump">
        <Button tone="primary" path={DOWN_ICON} iconSize={14} onclick={jumpToNewest}>{newCount ? `${newCount} new` : "Newest"}</Button>
      </div>
    {/if}
  </div>

  <footer class="page-footer">
    <span class="logs-count">{shown.length === lines.length ? `${lines.length} lines` : `${shown.length} of ${lines.length} lines`}</span>
    <Button disabled={!shown.length} onclick={() => copy(formatLogLines(shown), shown.length)}>Copy all</Button>
    <Button onclick={() => store.host.openDevTools()}>Open DevTools</Button>
    <Button tone="danger" onclick={() => store.clearLogs()}>Clear</Button>
  </footer>
</section>

{#if menu}
  <ContextMenu label="Log line" left={menu.left} top={menu.top} anchor={menu.anchor} onClose={() => menu = null} onFocusReturn={() => menuOrigin?.focus({ preventScroll: true })}>
    <Button role="menuitem" onclick={() => runFromMenu(line => copy(formatLogLine(line), 1))}><Icon path={COPY_ICON} size={16} /><span class="ui-menu-caption">Copy line</span></Button>
    <Button role="menuitem" disabled={!shown.length} onclick={() => runFromMenu(() => copy(formatLogLines(shown), shown.length))}><span class="ui-menu-caption">Copy all shown</span></Button>
    {#if menu.line.settingRef}
      <Button role="menuitem" onclick={() => runFromMenu(goTo)}><Icon name="toolbar.properties" size={16} /><span class="ui-menu-caption">Go to setting</span></Button>
    {/if}
  </ContextMenu>
{/if}

{#if notice}
  {#key notice.id}
    <Notification role="status" tone={notice.tone} group="logs-copy" text={notice.text} timeout={notice.tone === "success" ? 2000 : 6000} onClose={() => notice = null} />
  {/key}
{/if}

<style>
  .logs-page { display: flex; flex-direction: column; height: 100%; min-height: 0; }
  .logs-header { display: flex; align-items: center; gap: 4px; }
  .logs-toolbar { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; margin-bottom: 8px; }
  .logs-toolbar input { flex: 1 1 180px; min-width: 140px; }
  .logs-source { width: 170px; }
  .logs-frame { position: relative; flex: 1; min-height: 160px; }
  /* Table colors and the row height come from the list roles in theme.ts. */
  .logs-scroller { position: absolute; inset: 0; overflow: auto; border-radius: var(--karatala-radius-field); background: var(--karatala-color-table); }
  .logs-scroller :global(.logs-table) { --table-columns: auto auto fit-content(160px) minmax(0, 1fr) auto; --table-min-width: 0; font-size: var(--ui-font-small); }
  .ui-table-header > span { padding: 0 6px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: var(--ui-font-small); }
  .hidden-label { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); }
  .log-time { color: var(--karatala-color-muted); }
  .log-level { font-weight: var(--ui-weight-strong); }
  .log-source { color: var(--karatala-color-muted); }
  .log-text { padding-right: 0; }
  .logs-scroller :global(.log-message) { display: block; width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; cursor: default; }
  .log-actions { justify-content: flex-end; gap: 0; padding: 0 2px; }
  .logs-scroller :global(.log-copy) { opacity: 0; }
  .logs-scroller :global(.log-row:is(:hover, :focus-within) .log-copy) { opacity: 1; }
  .logs-scroller :global(.log-row.expanded) { height: auto; align-items: start; }
  .logs-scroller :global(.log-row.expanded > span) { height: auto; min-height: var(--ui-row-height); }
  /* The first line keeps the place it has in a closed row. Only the message text keeps its own spaces and line breaks; the spaces between the button parts stay collapsed, so the text does not move to the right. */
  .logs-scroller :global(.log-row.expanded .log-message) { padding-block: calc((var(--ui-row-height) - 1lh) / 2); white-space: normal; overflow-wrap: anywhere; user-select: text; }
  .logs-scroller :global(.log-row.expanded .log-message-text) { white-space: pre-wrap; }
  .level-0 { color: var(--theme-status-delete); }
  .level-1 { color: var(--theme-status-changed); }
  .log-level.level-2 { color: var(--karatala-color-accent); }
  .level-4, .level-5 { color: var(--karatala-color-muted); }
  .logs-empty { margin: 8px 10px; color: var(--karatala-color-muted); }
  .logs-jump { position: absolute; right: 16px; bottom: 10px; z-index: 3; }
  .logs-count { margin-right: auto; align-self: center; color: var(--karatala-color-muted); font-variant-numeric: tabular-nums; }
</style>
