# Haribol panel view

## Purpose

- The Svelte view of the panel (`HARIBOL_PANEL_PLAN.md`). The host is `Windows/PanelHost.ahk`.

## Ownership

- `panel-model.ts` checks host packets (`parseState`) and holds the pure layout rules. `Panel.svelte` draws the bar. `entry.ts` mounts it and registers `window.HaribolPanel.setState`.
- `panel.html`, `panel.js` and `panel.css` are the only shipped assets. `build.mjs` builds the last two with the Svelte and esbuild of `../ui-v2/node_modules`.

## Local Contracts

- No network, no remote code. Host commands: `ActivatePanelWindow`, `SwitchWorkspace`, `OpenPanelMenu`, `RunPanelCommand`, `ClickTrayIcon` (button left, right, double or middle, and a view point). The view gets toolbar labels and icons only; actions, programs and parameters stay in the host. A menu point is in view pixels (CSS pixels times `devicePixelRatio`); the host adds the window position.
- Menus are native host menus, so the panel window stays as thin as its size setting.
- Window buttons keep the order in which Haribol first saw the windows. They do not move when the focus changes.