<script lang="ts">
  // Rules of the Swap Buttons Handler: rows "from -> to" with the key chosen on the mini keyboard, swap or one-way change, the programs
  // where the rule works, and a switch per rule. Problems show under each row while editing; the host checks again and saves only valid rules.
  // Leaving the page or closing the window with unsaved rules asks first, as on the Automations page.
  import Button from "@karatala/ui/UiButton.svelte";
  import Keycap from "@karatala/ui/UiKeycap.svelte";
  import SegmentedControl from "@karatala/ui/UiSegmentedControl.svelte";
  import Switch from "@karatala/ui/UiSwitch.svelte";
  import { onMount, tick, untrack } from "svelte";
  import KeyPicker from "../hotkeys/KeyPicker.svelte";
  import { humanizeKeyName } from "../settings/hotkeys";
  import { confirmation } from "../overlays/confirm.svelte";
  import type { SettingsStore } from "../settings/store.svelte";
  import { MAX_RULES, PRESET_LEFT_RIGHT, PRESET_SIDE_BUTTONS, checkRules, normalizeRule, parseApps, rulesValid, type CheckedRule, type SwapMode, type SwapRule, type SwapRulesReply } from "./rules";

  let { store }: { store: SettingsStore } = $props();
  const ids = $props.id();
  const MODES = [{ value: "swap" as const, label: "Swap", text: "⇄ Swap" }, { value: "remap" as const, label: "Change", text: "→ Change" }];

  let saved = $state<SwapRule[]>([]);
  let draft = $state<SwapRule[]>([]);
  /** The text of each Programs field as typed; it becomes the apps list when it changes. */
  let appsText = $state<string[]>([]);
  let hostRules = $state<CheckedRule[] | null>(null);
  let paused = $state(false);
  let suspendHotkey = $state("");
  let loading = $state(true);
  let saving = $state(false);
  let message = $state<{ tone: "error" | "ok"; text: string } | null>(null);
  /** The key being chosen: rule index and side. */
  let picking = $state<{ idx: number; side: "from" | "to" } | null>(null);

  const hotkeys = $derived((store.state?.hotkeys ?? []).map(entry => ({ hotKey: entry.hotKey, action: entry.action })));
  const checked = $derived(checkRules(draft, hotkeys, suspendHotkey));
  const dirty = $derived(JSON.stringify(draft.map(normalizeRule)) !== JSON.stringify(saved.map(normalizeRule)));
  /** The draft the host answered last; its problems win over the page's own check until the draft changes. */
  let replyDraft = $state("");
  const shown = $derived(hostRules && JSON.stringify(draft) === replyDraft ? hostRules : checked);

  async function load(): Promise<void> {
    loading = true;
    const reply: SwapRulesReply = await store.host.getSwapRules().catch((error: Error) => ({ ok: false, error: error.message }));
    loading = false;
    if (!reply.ok) { message = { tone: "error", text: reply.error || "The rules could not be read." }; return; }
    paused = !!reply.paused;
    suspendHotkey = `${reply.suspendHotkey ?? ""}`;
    saved = (reply.rules ?? []).map(normalizeRule);
    reset();
  }

  function reset(): void {
    draft = saved.map(rule => ({ ...rule, apps: [...rule.apps] }));
    appsText = draft.map(rule => rule.apps.join(", "));
    hostRules = null;
    picking = null;
  }

  async function save(): Promise<boolean> {
    if (!rulesValid(checked)) {
      message = { tone: "error", text: "Nothing was saved. Fix the rules marked in red." };
      return false;
    }
    saving = true;
    const reply: SwapRulesReply = await store.host.saveSwapRules(draft.map(normalizeRule)).catch((error: Error) => ({ ok: false, error: error.message }));
    saving = false;
    if (!reply.ok) {
      message = { tone: "error", text: reply.error || "The rules were not saved." };
      hostRules = reply.rules ?? null;
      replyDraft = JSON.stringify(draft);
      return false;
    }
    saved = (reply.rules ?? draft).map(normalizeRule);
    hostRules = reply.rules ?? null;
    replyDraft = JSON.stringify(draft);
    message = { tone: "ok", text: draft.length ? "Rules saved. They work now; hotkeys follow the changed keys." : "Rules saved. No key is changed." };
    return true;
  }

  function addRule(rule: SwapRule = { from: "", to: "", mode: "swap", apps: [], enabled: true }): void {
    if (draft.length >= MAX_RULES) return;
    draft = [...draft, { ...rule, apps: [...rule.apps] }];
    appsText = [...appsText, rule.apps.join(", ")];
    message = null;
    if (!rule.from) picking = { idx: draft.length - 1, side: "from" };
  }

  async function addLeftRight(trigger: HTMLElement): Promise<void> {
    const yes = await confirmation.decide({
      label: "Swap the left and right buttons?",
      message: `After Save, the right button clicks and the left button opens menus. Suspend App${suspendHotkey ? ` (${suspendHotkey})` : ""} or the tray item Key rules on/off turns all rules off.`,
      confirmLabel: "Add the rule",
      trigger,
    });
    if (yes) addRule(PRESET_LEFT_RIGHT);
  }

  function update(idx: number, change: Partial<SwapRule>): void {
    draft = draft.map((rule, ruleIdx) => ruleIdx === idx ? { ...rule, ...change } : rule);
    message = null;
  }

  function remove(idx: number): void {
    draft = draft.filter((_, ruleIdx) => ruleIdx !== idx);
    appsText = appsText.filter((_, ruleIdx) => ruleIdx !== idx);
    picking = null;
    message = null;
  }

  async function chooseKey(value: string): Promise<void> {
    if (!picking) return;
    const { idx, side } = picking;
    update(idx, { [side]: value });
    // After "from" the picker moves on to "to", as in the recorder; after "to" it closes and focus returns to the key button.
    picking = side === "from" && !draft[idx]!.to ? { idx, side: "to" } : null;
    await tick();
    if (!picking) document.getElementById(`${ids}-${idx}-${side}`)?.focus();
  }

  const keyText = (name: string) => name ? humanizeKeyName(name) : "Choose";

  // Leaving the page or closing the window with unsaved rules asks first.
  async function askLeave(): Promise<boolean> {
    if (!dirty) return true;
    const choice = await confirmation.chooseLeave({ label: "Save the rules?", message: "The key rules have changes that are not saved.", trigger: document.activeElement instanceof HTMLElement ? document.activeElement : null, save });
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

<section class="swap-panel" aria-labelledby={`${ids}-heading`} aria-busy={loading || saving}>
  <div class="swap-head">
    <h2 id={`${ids}-heading`}>Key rules</h2>
    <p class="hint">A swap trades two keys; a change makes one key send another. Hotkeys follow the keys: a hotkey on XButton2 works on the button that now sends XButton2.</p>
  </div>
  {#if paused}<p class="swap-note" role="status">All rules are off now (tray item Key rules on/off). Saved rules start working when you turn them on again.</p>{/if}

  <div class="swap-tools">
    <Button onclick={() => addRule()} disabled={draft.length >= MAX_RULES}>+ Add rule</Button>
    <Button onclick={() => addRule(PRESET_SIDE_BUTTONS)} disabled={draft.length >= MAX_RULES}>Swap buttons 4 and 5</Button>
    <Button onclick={event => addLeftRight(event.currentTarget)} disabled={draft.length >= MAX_RULES}>Swap left and right buttons...</Button>
  </div>

  {#if !loading && !draft.length}<p class="empty">No rules: every key and button works as usual.</p>{/if}

  <ol class="swap-rules" aria-label="Key rules">
    {#each draft as rule, idx (idx)}
      {@const problems = shown[idx] ?? { errors: [], warnings: [] }}
      <li class="swap-rule" class:off={!rule.enabled} class:invalid={problems.errors.length > 0} data-rule={idx}>
        <div class="rule-row">
          <Switch compact checked={rule.enabled} label={`Rule ${idx + 1} on`} text="" onChange={value => update(idx, { enabled: value })} />
          <button type="button" class="key-button" id={`${ids}-${idx}-from`} aria-label={`Rule ${idx + 1}: key to change, ${rule.from || "not chosen"}`} aria-expanded={picking?.idx === idx && picking.side === "from"}
            onclick={() => picking = picking?.idx === idx && picking.side === "from" ? null : { idx, side: "from" }}><Keycap large tone={rule.from ? "light" : "gray"} text={keyText(rule.from)} /></button>
          <SegmentedControl label={`Rule ${idx + 1} kind`} value={rule.mode} options={MODES} onChange={(value: SwapMode) => update(idx, { mode: value })} />
          <button type="button" class="key-button" id={`${ids}-${idx}-to`} aria-label={`Rule ${idx + 1}: ${rule.mode === "swap" ? "key to swap with" : "key it sends"}, ${rule.to || "not chosen"}`} aria-expanded={picking?.idx === idx && picking.side === "to"}
            onclick={() => picking = picking?.idx === idx && picking.side === "to" ? null : { idx, side: "to" }}><Keycap large tone={rule.to ? "light" : "gray"} text={keyText(rule.to)} /></button>
          <input class="apps-field" type="text" spellcheck="false" placeholder="All programs" aria-label={`Rule ${idx + 1}: programs, empty for all`} title="Program file names, for example chrome.exe, code.exe. Empty: every program."
            value={appsText[idx] ?? ""} oninput={event => { appsText[idx] = event.currentTarget.value; update(idx, { apps: parseApps(event.currentTarget.value) }); }} />
          <Button variant="icon" filled={false} tone="danger" label={`Remove rule ${idx + 1}`} onclick={() => remove(idx)}>×</Button>
        </div>
        {#if picking?.idx === idx}
          <div class="rule-picker">
            <KeyPicker label={picking.side === "from" ? "Key to change" : rule.mode === "swap" ? "Key to swap with" : "Key it sends"} value={picking.side === "from" ? rule.from : rule.to} onKey={value => void chooseKey(value)} />
          </div>
        {/if}
        {#each problems.errors as text (text)}<p class="rule-error">{text}</p>{/each}
        {#each problems.warnings as text (text)}<p class="rule-warning">{text}</p>{/each}
      </li>
    {/each}
  </ol>

  <div class="swap-footer">
    {#if message}<p class={["swap-message", message.tone]} role={message.tone === "error" ? "alert" : "status"}>{message.text}</p>{/if}
    {#if dirty}<span class="hint">Unsaved changes</span>{/if}
    <Button onclick={reset} disabled={!dirty || saving}>Cancel</Button>
    <Button tone="primary" class="save-button" onclick={() => void save()} disabled={!dirty || saving}>Save</Button>
  </div>
</section>

<style>
  .swap-panel { display: grid; gap: 10px; min-width: 0; margin-top: 8px; }
  .swap-head h2 { margin: 0 0 2px; font-size: 14px; }
  .hint, .empty { margin: 0; color: var(--karatala-color-muted); font-size: var(--ui-font-small); }
  .swap-note { margin: 0; padding: 6px 10px; border-left: 3px solid var(--karatala-color-accent); background: color-mix(in srgb, var(--karatala-color-accent) 10%, transparent); }
  .swap-tools { display: flex; flex-wrap: wrap; gap: 6px; }
  .swap-rules { display: grid; gap: 0; margin: 0; padding: 0; list-style: none; }
  .swap-rule { display: grid; gap: 4px; padding: 6px 8px; border-radius: 4px; }
  .swap-rule:nth-child(odd) { background: color-mix(in srgb, var(--karatala-color-text) 5%, transparent); }
  .swap-rule.off .rule-row > :not(:first-child) { opacity: 0.6; }
  .swap-rule.invalid { box-shadow: inset 3px 0 0 var(--karatala-color-danger); }
  .rule-row { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 10px; min-width: 0; }
  .key-button { display: inline-flex; min-width: 70px; padding: 0; border: none; background: none; cursor: pointer; }
  .key-button:focus-visible { outline: 2px solid var(--karatala-color-accent); outline-offset: 2px; border-radius: 4px; }
  .key-button[aria-expanded="true"] :global(.ui-keycap) { outline: 2px solid var(--karatala-color-accent); }
  .apps-field { flex: 1 1 160px; min-width: 120px; max-width: 320px; height: 26px; }
  /* A narrow window scrolls the mini keyboard sideways instead of cutting its last keys. */
  .rule-picker { min-width: 0; padding: 6px 0 4px; overflow-x: auto; }
  .rule-error, .rule-warning { margin: 0; font-size: var(--ui-font-small); }
  .rule-error { color: var(--karatala-color-danger); }
  .rule-warning { color: var(--karatala-color-muted); }
  .rule-warning::before { content: "⚠ "; }
  .swap-footer { display: flex; flex-wrap: wrap; align-items: center; justify-content: flex-end; gap: 6px 10px; }
  .swap-message { flex: 1 1 200px; margin: 0; }
  .swap-message.error { color: var(--karatala-color-danger); }
  .swap-message.ok { color: var(--karatala-color-muted); }
</style>
