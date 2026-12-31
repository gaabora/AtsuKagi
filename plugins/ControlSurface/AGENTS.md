# Control Surface

## Purpose

- Shows an on-screen picture of a hardware control surface, for example PreSonus FaderPort. A press, a turn or a fader move on the picture runs Haribol actions from a Zone file. The device is not necessary.

## Ownership

- `../ControlSurface.ahk` owns the plugin descriptor, the `ToggleControlSurface` action, the tray item and the action dispatch for the page.
- `ControlSurfaceView.ahk` owns the window: always on top, resizable, and with WS_EX_NOACTIVATE, so a click does not take the focus from the window the user works in and sent keys reach that window.
- `ControlSurfaceFiles.ahk` reads the user Surface file and the user Zone file or folder (all `.zon` files, also in subfolders; the Zone name is the file name without extension). It returns texts and error texts for the person; it does not parse the format.
- In the Rust version `native/core/src/control_surface.rs` has the files, the messages and which actions are on, `native/windows/src/surface_page.rs` the window, and `native/windows/src/sound.rs` the volume of Windows.
- `ui/` owns the page. `ui/src/files/FaderPortV2.txt` and `ui/src/files/Home.zon` are the built-in texts, compiled into the page script. `FaderPortV2.txt` is a copy of the Surface text of Rachana (`src/app/control-surface-presets.ts`).
- The Surface and Zone format, Zones, modifiers and gestures (hold 1 s, long hold 2 s, double press) belong to the shared module `@karatala/karatala-ts/control-surface`, and the picture to `UiControlSurface.svelte` of `@karatala/ui`. Change them in the shared repository.

## Local Contracts

- The page and the window talk through JSON messages only: page to host `{type: "ready"}` and `{type: "action", text}`; host to page `{type: "files", surface, zones: [{name, text}], errors}` and `{type: "actionError", text, error}`. The page gets no host function. With `hasSound: true` in `files` (only the Rust version) there are more: page to host `{type: "watch", actions}` with the action texts of the Zones and `{type: "sound", id, level}` or `{type: "sound", id, isMuted}`; host to page `{type: "state", soundId, sound: {level, isMuted} or null, active}`, sent only after a change. The page shows its own wish at once and ignores a sound with a `soundId` before its last wish, so a fader under the mouse does not jump back.
- An empty `surface` or an empty `zones` list means the built-in text.
- A Zone line for an action is: widget, the word `Haribol`, then the action text as in a hotkey, for example `Play Haribol RachanaCommand(play)`. The action text is one word of the format: put it in quotes when it has a space or a brace, with `\"` for a quote inside, for example `Master Haribol "RemapKeyTo({Volume_Mute})"`. `KeyLabel="..."` sets the button text.
- `ui/src/haribol-host.ts` is the host of the core. Haribol has no tracks and no transport. In the Rust version the master track is the sound of Windows: `TrackVolume` and `TrackMute` work in a Zone with `Target=MasterTrack`. All other track actions are reported as not available. In the AutoHotkey version there is no sound, so `withoutSound` gives the built-in Zone its volume keys back.
- A button is lit while the thing of its action is on: `SwitchWorkspace(n)`, `ToggleSwapRules`, `ToggleWorkspaceOverview`, `ToggleClipboardRecording`, `ToggleWindowOnTop`, `ToggleWindowMaximized` and `ToggleAutomation(id)`. A new action with a state needs a line in `is_lit` and a field in `Facts`. Rachana does not tell its state, so Play and Loop have no light.
- `RotaryBig` sends the volume keys: a turn of one mouse step over `TrackVolume` would change the level only by 0.5 %. Its line `TrackVolume` shows the level.
- The plugin runs each action text through `App.RunActionWithResult(text, false)` and sends a failure back to the page, which shows it for 7 seconds.
- The window is created at the first `ToggleControlSurface` and destroyed at close and at app suspend, so a closed window uses no WebView2 process. A changed file setting goes to the open page at once.
- `ui/dist` is in Git. After a change in `ui/src` or in the shared packages, run `bun install` and `bun run build` in `ui/`. The three dist files are resources of the compiled program (`Haribol!.ahk`).

## Open Work

- [ ] MIDI input and output of the device. The page now works with the mouse only.
- [ ] Lights for the buttons of Rachana (Play, Record, Loop, Metronome). Rachana must first tell its state.
- [ ] Look at the fader, the mute light and the workspace lights in the running Haribol with a real mouse.
- [ ] Check with a real mouse that each wheel step over an encoder reaches the page. In a check with synthetic wheel input (2026-12-25) only the first step after a click on a button reached the page of this window; the same page in a browser took every step. If the real wheel fails too, let the plugin take the wheel over its window and send the steps to the page as a message.
- [ ] Open the window from the running Haribol (tray item or a hotkey for `ToggleControlSurface`) and check a real action. The window, the picture, clicks, the kept focus and the error line were checked on 2026-12-25 with a probe script that logs the actions and does not run them.

## Verification

- `bun test` and `bun run check` in `ui/` check the host, the built-in files and the problems list.
- `tests/ControlSurfaceTests.ahk` checks `ControlSurfaceFiles` in a temp folder.
