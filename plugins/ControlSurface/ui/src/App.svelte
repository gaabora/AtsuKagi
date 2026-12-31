<script lang="ts">
  import { onDestroy } from "svelte";
  import type { ControlSurfaceScreen } from "@karatala/karatala-ts/control-surface";
  import UiControlSurface from "@karatala/ui/UiControlSurface.svelte";
  import defaultSurface from "./files/FaderPortV2.txt" with { type: "text" };
  import defaultZone from "./files/Home.zon" with { type: "text" };
  import { hasHost, listen, send, type ZoneFile } from "./host.ts";
  import { HaribolState } from "./haribol-host.ts";
  import { createSurfaceSession, withoutSound, type SurfaceSession } from "./surface-session.ts";

  /** A failed action stays on the screen for this time. */
  const actionErrorMs = 7000;
  const haribol = new HaribolState();

  let session: SurfaceSession | null = null;
  let screen = $state.raw<ControlSurfaceScreen | null>(null);
  let problems = $state.raw<string[]>([]);
  let actionError = $state("");
  let actionErrorTimer: ReturnType<typeof setTimeout> | undefined;

  function open(surfaceText: string, zones: readonly ZoneFile[], fileErrors: readonly string[], hasSound: boolean) {
    session?.runtime.dispose();
    const next = createSurfaceSession(surfaceText || defaultSurface, zones.length ? zones : [{ name: "Home", text: hasSound ? defaultZone : withoutSound(defaultZone) }], send, haribol, hasSound);
    session = next;
    next.runtime.onChange = () => { if (session === next) screen = next.screen(); };
    problems = [...fileErrors, ...next.problems];
    next.runtime.refresh();
    screen = next.screen();
    if (hasSound) send({ type: "watch", actions: next.actions });
  }
  /** Mouse input uses the same path as the device, so hold, double press, modifiers and Zones work the same. */
  function input(action: (target: SurfaceSession["runtime"]) => void) {
    if (!session) return;
    action(session.runtime);
    session.runtime.refresh();
    screen = session.screen();
  }

  listen(message => {
    if (message.type === "files") open(message.surface, message.zones, message.errors, message.hasSound ?? false);
    else if (message.type === "state") {
      haribol.receive(message);
      input(() => {});
    }
    else if (message.type === "actionError") {
      actionError = `${message.text}: ${message.error}`;
      clearTimeout(actionErrorTimer);
      actionErrorTimer = setTimeout(() => { actionError = ""; }, actionErrorMs);
    }
  });
  // Haribol! sends the files after "ready". A browser without Haribol! shows the built-in files and an invented volume.
  if (hasHost) send({ type: "ready" });
  else {
    haribol.receive({ type: "state", soundId: 0, sound: { level: 0.6, isMuted: false }, active: ["RachanaCommand(toggle-loop)"] });
    open("", [], [], true);
  }
  onDestroy(() => { clearTimeout(actionErrorTimer); session?.runtime.dispose(); });
</script>

<main class="surface-window">
  {#if screen}
    <header class="surface-status">
      <span class="surface-zone">{screen.zones.join(" > ")}</span>
      {#each screen.modifiers as modifier (modifier)}
        <span class="surface-modifier">{modifier}</span>
      {/each}
    </header>
    <div class="surface-picture">
      <UiControlSurface
        {screen}
        onpress={(widget, isDown) => input(runtime => runtime.pressWidget(widget, isDown))}
        onturn={(widget, steps) => input(runtime => runtime.turnWidget(widget, steps))}
        onvalue={(widget, value) => input(runtime => runtime.setWidgetValue(widget, value))}
        ontouch={(widget, isTouched) => input(runtime => runtime.touchWidget(widget, isTouched))} />
    </div>
  {/if}
  {#if actionError}
    <p class="surface-message is-error" role="alert">{actionError}</p>
  {/if}
  {#if problems.length}
    <details class="surface-message" open={!screen}>
      <summary>{problems.length === 1 ? "1 problem in the Surface and Zone files" : `${problems.length} problems in the Surface and Zone files`}</summary>
      <ul>
        {#each problems as problem (problem)}
          <li>{problem}</li>
        {/each}
      </ul>
    </details>
  {/if}
</main>

<style>
  .surface-window { display: grid; grid-template-rows: auto minmax(0, 1fr) auto auto; gap: 6px; box-sizing: border-box; height: 100vh; padding: 8px; color: var(--karatala-color-text); background: var(--karatala-color-background); }
  .surface-status { display: flex; align-items: center; gap: 8px; min-height: 20px; font-size: var(--ui-font-small); }
  .surface-zone { font-weight: var(--ui-weight-strong); }
  .surface-modifier { padding: 1px 6px; border-radius: 4px; color: var(--karatala-color-background); background: var(--karatala-color-accent); }
  .surface-picture { grid-row: 2; min-height: 0; }
  .surface-message { margin: 0; padding: 6px 8px; border-radius: 4px; font-size: var(--ui-font-small); background: var(--karatala-color-neutral); overflow: auto; max-height: 40vh; user-select: text; }
  .surface-message.is-error { color: var(--karatala-color-danger, #ff6b6b); }
  .surface-message ul { margin: 4px 0 0; padding-left: 18px; }
  .surface-message summary { cursor: pointer; }
</style>
