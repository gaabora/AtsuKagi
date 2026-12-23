<script lang="ts">
  // For an editor with its own Save, while it is open: Escape inside it, another page and closing the window ask before changed values are lost.
  import { onMount, untrack } from "svelte";
  import { useAppContext } from "../context";
  import { confirmation } from "./confirm.svelte";

  let { dirty, busy = false, leave, inside }: {
    dirty: boolean;
    /** A save is running. */
    busy?: boolean;
    /** Asks when values changed, and closes the editor. true gives the focus back to its button. */
    leave(focus?: boolean): Promise<boolean>;
    /** Whether an element belongs to the editor or its row. */
    inside(target: Element): boolean;
  } = $props();
  const { store } = useAppContext();

  /** A button gives up the focus after a mouse click (releasePointerFocus), so Escape without a focused element counts too. */
  function onKey(event: KeyboardEvent): void {
    if (event.key !== "Escape" || event.defaultPrevented || busy || confirmation.leave || confirmation.current) return;
    if (!(event.target instanceof Element) || event.target !== document.body && !inside(event.target)) return;
    event.preventDefault();
    void leave(true);
  }

  const guard = () => leave();
  onMount(() => () => { if (store.leaveGuard === guard) store.leaveGuard = null; });
  $effect(() => { store.leaveGuard = dirty ? guard : (store.leaveGuard === guard ? null : store.leaveGuard); });
  $effect(() => { const active = dirty; untrack(() => void store.host.setCloseGuard(active)); return () => { void store.host.setCloseGuard(false); }; });
</script>

<svelte:window onkeydown={onKey} />
