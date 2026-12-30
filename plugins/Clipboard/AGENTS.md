# Clipboard

The clipboard history with a side panel, screenshots, a screenshot editor, and a small preview after a screenshot. `../Clipboard.ahk` has the settings, the three actions, the menu and the preview after a screenshot, the clipboard event, the saves and the messages of the three pages.

- `ClipboardStore.ahk`: the entries in memory, the limit, the cleanup, the deletes that the user can take back, and the content of the two files. No operating system call.
- `SensitiveText.ahk`: finds a text that is probably a secret (private key, access token, card number, password). No operating system call.
- `ClipboardFiles.ahk`: reads and writes one file, plain or encrypted, with `lib/AtomicFile.ahk`.
- `ClipboardImages.ahk`: the folder with the pictures of the history, plain or encrypted.
- `ImageExports.ahk`: the copies of pictures for other programs, and the list of programs in the setting `ImageEditors`. No operating system call except files.
- `ClipboardPanel.ahk`: the window of the panel. It makes the window with `lib/WebViewHost.ahk`; the page gets no host function and talks only through messages.
- `ClipboardPage.ahk`: one window with one page for the editor and the preview: no host function, messages only, early messages wait for `ready`, a page that is not ready loads once more.
- `ClipboardEditor.ahk`: the window of the screenshot editor. The first place (`PlaceFor`) and the reading of a result text (`Result`) have no operating system call.
- `ScreenshotThumb.ahk`: the window of the small preview. The command list (`Commands`), the place (`PlaceFor`) and the time (`Remaining`) have no operating system call.
- `RegionSelect.ahk`: the region selection without its window: the rectangle of a drag (`Between`), the window or the monitor under a point (`PartAt`), the part of a region inside the screens (`Inside`), the place of the text with its size (`LabelPlace`) and the `frame` text for the editor page (`FrameJson`). No operating system call.
- `Windows/ScreenFrame.ahk`: the picture of all monitors at one moment, in memory only, with the list of the windows (from the top one down) and the monitors on it. Each screenshot is a part of it (`Part`). `Free` gives the memory back.
- `Windows/RegionWindow.ahk`: the window of the region selection: a `ScreenFrame`, a little dark, in one window over all monitors. Its answer is a region of the screen, not a picture.
- `Windows/ClipboardSystem.ahk`: the Windows part of the clipboard: read, write, the program that copied, paste into a window.
- `Windows/ClipboardImage.ahk`: the Windows part of pictures: read and write the clipboard, take a part of the screen, make a preview (GDI+), make and read Base64.
- `Windows/DataProtection.ahk`: the Windows part of the encryption (DPAPI) and the password hash (PBKDF2).
- `ui/`: the three pages, made of `@karatala/ui` with the KoMandir theme. `build.ts` writes each page as its own script to `ui/dist`, which is in Git: run `bun run build` in `ui/` after a change.
  - The panel: `ui/index.html`, `ui/src/main.ts`, `ui/src/host.ts` (the list of messages), `ui/src/model/clipboard.svelte.ts` (the state), with the combo button of Rachana.
  - The editor: `ui/editor.html`, `ui/src/editor/`. `model/shapes.ts`, `model/picture.ts` and `model/history.ts` are the shapes, the crop, the zoom, the export size and the undo history in plain TypeScript with tests (`model/editor.test.ts`). `view.ts` is the only file that uses Konva. `host.ts` has the messages.
  - The preview: `ui/thumb.html`, `ui/src/thumb/`. Its sizes are the same numbers as in `ScreenshotThumb.ahk`.
- Konva (MIT, exact version in `ui/package.json`) is the only drawing library. It is listed in `LICENSES/THIRD-PARTY.md`.

## Files of the user

All are next to `config.ini` and are not in Git.

- `clipboard-history.json`: the normal entries and the groups. Plain JSON, or encrypted when the setting `EncryptHistory` is on.
- `clipboard-secrets.json`: the secret entries and the hash of the password. Always encrypted.
- `clipboard-images/`: one file for each picture. The name is the SHA-256 of the PNG: `<hash>.png`, or `<hash>.bin` when it is encrypted. A picture is encrypted when its entry is a secret or `EncryptHistory` is on.
- Encrypted means the data protection of Windows: only the same Windows user on the same computer can read the file. Haribol keeps no key.
- A file that cannot be read gets the name `<file>.unreadable-<time>` and a warning. A save never replaces a file that was not read.

## Rules

- An entry is a secret when `SensitiveText` finds one at the copy, or when the user marks it. The page never gets the text of a secret entry with the list. It asks for one text (`reveal`), and forgets all such texts when the panel hides.
- The password is optional. It is a lock of the panel, not the key of the file: with a password, `paste`, `copy`, `reveal`, `image`, `open`, `saveAs`, `edit` and a change of the text or of the secret mark need `unlock` first. Haribol sends such a message back in `locked`, and the page repeats it inside `unlock`. Each wrong password makes the wait longer, up to 30 seconds.
- Favorite and pinned entries are protected: the limit, the cleanup of old secrets and "Delete the history" never remove them.
- A copy that its program marks as private (`ExcludeClipboardContentFromMonitorProcessing`, or `CanIncludeInClipboardHistory` with 0) is never recorded. A copy from a program in `ExcludedPrograms` is not recorded.
- A write of Haribol itself (paste or copy from the panel, a result of the editor) is not a new entry (`_own`).
- A page window is made at the first use, not at the start, because a web view uses memory. Then it stays hidden for the rest of the run.
- The panel closes when another window gets the focus, unless the user keeps it open (Ctrl+P). That state is not saved.
- Paste: the entry goes on the clipboard, the window that was active before the panel gets the focus, then Ctrl+V. The entry stays on the clipboard.
- The page sends each change as a message and shows the state that comes back. It keeps no second copy of the truth.
- A parameter or variable with the name of a built-in function hides that function in its method. `onMessage` and `isSet` broke the first version.
- A picture gets the same hash each time, so a repeated copy moves the old entry to the top. The text of the entry is only a caption.
- `ClipboardImages.Sync` deletes only pictures that this run knows from an entry. The pictures of a history file that could not be read stay.
- The page gets no picture with the list. It asks for a preview (`image`) when the entry comes into view. A picture of a secret entry needs the password like its text, and the page forgets it when the panel hides.
- Pictures have their own limit (`ImageLimit`).
- Undo of a delete: a delete of the user (`remove` of the page, "Delete" of the menu at the pointer and of the preview, `clear` for "Delete the history") goes through `ClipboardStore.Delete` or `ClearUnprotected`. The store keeps the entries of each delete in `Removed` for 10 minutes (`UNDO_SECONDS`), not more than the last 20 deletes (`UNDO_DELETES`), in memory only: the two files never have them, and the end of Haribol forgets them. The message `undo` of the page brings the last delete back (`Undo`): each entry with its id and all its fields, at its place by its time. An entry of the same second as an entry that stayed goes after it. The host owns this list; the page only knows `undo` of `state` (`number` and `count` of the last delete, 0 when there is none), shows a bar with "Undo" for 8 seconds after a new delete, and sends `undo` for Ctrl+Z.
- The pictures of a delete that can come back stay in their files in the same form (`Images` has them too), so a secret picture stays encrypted and gets no plain copy. They go at the first save after the delete is too old (the cleanup runs each minute) and at the end of Haribol. After a crash such a picture file stays in the folder: no later run knows it.
- The undo is not checked in a running Haribol (2026-12-30): the tests cover the store, the picture files, the Rust host and the Ctrl+Z key; the bar was checked in a browser with made states. In the AutoHotkey version the plugin code (`_undo`, `_remove`, the state field) is only loaded.
- The limit (`Trim`) and the cleanup of old secrets (`Expire`) cannot be taken back. After an undo both run at once, so an undo brings back no secret that is too old, and the oldest entries over the limit go as with a new copy. A secret that comes back is a secret as before: the page gets it without its text, and the password rule is the same. The full screen of a screenshot (`_kept`) does not come back with its entry.
- The Rust core has the same plugin (`native/core/src/clipboard*.rs`, `native/windows/src/clipboard.rs`) and loads the same built pages. A change of the behavior, of a setting or of a page message goes into both versions in the same piece of work (see `native/AGENTS.md`).
- Screenshots: `region` opens the region selection of Haribol (`RegionWindow`), not `ms-screenclip:`: Windows 10 LTSC has no program for that address. While the pointer moves, the window or the monitor under it is bright and has a frame, and a click takes it. A drag takes a free rectangle and shows its size. Esc, the right button or a change to another window gives up. Only top-level windows and monitors are found, not the controls inside a window: there is no cheap and sure way to read them for each program. A window is found when it is visible, not minimized, not cloaked, lets the mouse in (no `WS_EX_TRANSPARENT`) and is not the desktop itself; its rectangle is the visible frame of DWM, without the invisible resize border. A second `TakeScreenshot` does nothing while the selection is open. `ScreenFrame` and the window set real pixels for their thread (`REAL_PIXELS`) for monitors of different scales; nobody has checked this with two scales. A screenshot is recorded also while recording is paused. The preview of the last screenshot hides before a new one.
- The moment of a screenshot: `TakeScreenshot` makes a `ScreenFrame` (the picture of all monitors, then the list of the windows) at once, before a selection starts, for all three areas. `region` cuts the answer of the selection from it, `window` the frame of the active window, `monitor` the monitor with the pointer. So the screen is as it was at the hotkey, and the selection window is never in the picture. The only wait before it is 60 ms when the preview of the last screenshot was on the screen.
- The full screen of the last screenshot: for `ScreenshotFrameMinutes` (default 10, 0 keeps none) Haribol keeps the `ScreenFrame` of the last screenshot with its region and its entry (`_kept`). The clipboard and the history entry always get the cut picture. The full picture is in memory only: it is never in a file, the history file does not know of it, and it needs no encryption. It goes away after the time, at the next screenshot, when its entry goes away, when the setting becomes 0 and when Haribol ends. While it is there, `_editPicture` sends the picture of all monitors with `frame`, and the page lets the user change the part (the screenshot, the window, the monitor, the whole screen, or a new crop). The page has its own copy then: a hidden editor gets `clear` when the frame goes away, and an open one gets it when its window hides. The small preview does not use the full picture.
- Another program gets a copy in `%TEMP%\Haribol\clipboard`, also of a secret picture, because the user asked to open it. For 4 hours Haribol looks each 2 s if a program saved a copy; the changed picture comes back as a new entry, and a changed copy of a secret stays a secret. Copies older than 2 days are deleted at the start.

### Screenshot editor

- "Edit" opens a picture entry in the editor: in the panel (entry menu, details pane, the pencil on a card, F4), in the menu at the pointer, in the preview, or at once with `ScreenshotAfter=edit`. The panel closes. A locked secret picture from outside the panel opens the panel, which asks for the password.
- The window is a normal window: a title bar, resize, maximize, not on top, and it stays open when another window gets the focus. Its close button and Esc (with nothing selected) only hide it.
- Haribol sends the whole PNG as a data address (`picture`, JSON written by hand, because `jsongo` is slow for a large text). The page sends the result as one text, not as JSON, for the same reason: `png|done|<Base64>`, `png|copy|<Base64>` or `png|saveAs|<Base64>`. `ClipboardPage` gives a text message to its own handler.
- `picture` can have `frame`: `{"chosen":{x,y,width,height},"areas":[{"kind":"window"|"monitor",x,y,width,height}]}` in the pixels of the picture. Then the picture is all monitors, the screenshot is its crop (`chosen`), and the page shows the buttons "Part of the screen": the screenshot, the window, the monitor, the whole screen (`ui/src/editor/model/frame.ts`; a button whose part is the same as another one is not shown). The crop tool takes a new free part. The shapes stay at their places on the screen, and the result has the new part in full size. Without `frame` the buttons are hidden and the page works as before.
- `done` and `copy` store the result as a new entry "Edited picture" and put it on the clipboard; `done` also hides the window. `saveAs` asks for a file name and makes no entry. The first entry always stays. The result of a secret picture is a secret.
- The export has the size of the picture, or of the crop, at any zoom and any scale of the screen: `renderPicture` draws on a new stage with one pixel for one pixel of the picture.
- The shapes are plain objects in pixels of the picture. Each change makes a new picture object and one step of the undo history; the view builds its Konva nodes again from the model. Do not keep state in a node.
- The cover block is a solid fill, not a blur: a blur of a password can sometimes be read back.
- A shortcut with a letter or a digit is found by the place of its key (`shortcutKey` in `ui/src/editor/model/keys.ts`, from `event.code`), not by the letter: with a Russian layout the key Z gives "я", and Ctrl+Z did nothing. Use it for each new key of the editor.
- The panel does the same with `commandKey` and `isCommand` of `ui/src/fields/commandKey.ts` (in `ui/src/parts/keys.ts` and `App.svelte`), which the settings page also uses. `isCommand` is Ctrl without Alt: AltGr comes as Ctrl+Alt and types a character. Text in the search box still comes from `event.key`.
- The page keeps its shapes when the same entry opens again. It forgets the picture after `done`, and Haribol sends `clear` when the window with a secret picture hides.

### Small preview

- `ScreenshotAfter=thumbnail` (the default) shows the preview in a corner of the work area of the monitor with the pointer (`ThumbnailCorner`). The window has `WS_EX_NOACTIVATE` and is shown with `NA`, as the menu of Hotkey Modes: it never takes the focus, so it has no keys.
- It hides after `ThumbnailSeconds`. A timer looks each 200 ms where the pointer is: the time does not run while the pointer is over the window, and at least 1.5 s are left after the pointer leaves. A new screenshot gives the open preview its picture and starts the time again.
- A click on the picture is the command `edit`. The buttons are the names of `ThumbnailCommands` in their order: `edit`, `copy`, `saveAs`, `editorN` (program N of `ImageEditors`), `panel`, `delete`, `close`. An unknown name, a second copy and an editor number without a program are left out. Each command hides the preview.

## Verification

- `tests/ClipboardTests.ahk --cli` (start it with `tests/Run-Suite.ps1`): the store, the secret finder, the files with a test protection, the place of the panel, of the editor and of the preview, the command list and the time of the preview, the result text of the editor, Base64, the pictures in the temp folder, and the real Windows encryption and hash. It reads no clipboard, shows no window and sends no input.
- `bun run check`, `bun test` and `bun run build` in `ui/`.
- Not covered by a test: the real web view windows, the focus change, the paste key, the look of the region selection and its real mouse and keys (the test gives a hidden `RegionWindow` its mouse messages by post: a drag, a click and the right button), the code of `Clipboard.ahk` that keeps and drops the full screen of a screenshot and sends it to the editor (only loaded, not run; the page part has tests in `ui/src/editor/model/frame.test.ts`), the menu after a screenshot, the other programs, the drawing in the editor and the look of the preview. Check them by hand after a change of `ClipboardPanel.ahk`, `ClipboardPage.ahk`, `ClipboardEditor.ahk`, `ScreenshotThumb.ahk`, `ClipboardSystem.ahk`, `RegionWindow.ahk` or `ui/src/editor/view.ts`.
