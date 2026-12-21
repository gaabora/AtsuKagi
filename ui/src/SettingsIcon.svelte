<script lang="ts">
  // One icon of icons.ts, drawn by the KoMandir UiIcon.
  // A colored icon goes through the icon service (themedIcon), as KoMandir draws theme icons: UiIcon shows it as an image, so it keeps its colors.
  // UiIcon src draws a one-color shape as a mask in the text color, so the wrapper sets that color.
  // The size is snapped to whole device pixels (pixelScale), so a 16 px Papirus icon stays sharp at UI Scale 85 % or a display scale of 125 %.
  import Icon from "@karatala/ui/UiIcon.svelte";
  import { provideKomandirUiHost } from "@karatala/ui/host.ts";
  import { iconByKey, type SettingsIcon } from "./icons";
  import { pixelScale } from "./scale.svelte";

  let { icon, size = 16 }: { icon: SettingsIcon; size?: number } = $props();

  provideKomandirUiHost({ themedIcon: (_name, _value, key) => { const entry = iconByKey(key); return entry ? { url: entry.url } : undefined; } });

  const shown = $derived(pixelScale.snap(size));
</script>

<span class="settings-icon" style:color={icon.color} style:width={`${shown}px`} style:height={`${shown}px`} aria-hidden="true">
  {#if icon.color}<Icon src={icon.url} size={shown} />{:else}<Icon themeKey={icon.key} size={shown} />{/if}
</span>

<style>
  .settings-icon { display: inline-flex; flex: 0 0 auto; align-items: center; justify-content: center; overflow: hidden; }
  .settings-icon :global(img), .settings-icon :global(.app-icon) { display: block; }
</style>
