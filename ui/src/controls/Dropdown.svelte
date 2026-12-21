<script lang="ts" generics="Value extends string">
  // UiDropdown of karatala-ts with one fix. UiButton blurs itself one frame after a pointer up (releasePointerFocus),
  // and UiDropdown closes its list on blur, so a mouse click opened the list and closed it at once.
  // The pointer up of the trigger does not reach UiButton here. Keyboard use is unchanged. See ui/AGENTS.md, Candidates for karatala-ts.
  import UiDropdown from "@karatala/ui/UiDropdown.svelte";

  let props: {
    label: string;
    value: Value | "";
    options: readonly { value: Value; label: string; disabled?: boolean }[];
    disabled?: boolean;
    placeholder?: string;
    onChange(value: Value): void;
  } = $props();

  function keepFocus(event: PointerEvent): void {
    if (event.target instanceof Element && event.target.closest(".ui-dropdown")) event.stopPropagation();
  }
</script>

<span class="dropdown-host" onpointerupcapture={keepFocus}>
  <UiDropdown {...props} />
</span>

<style>
  .dropdown-host { display: contents; }
</style>
