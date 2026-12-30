# Clipboard

The clipboard history with a side panel, screenshots, a screenshot editor, and a small preview after a screenshot. `../Clipboard.ahk` has the settings, the three actions, the menu and the preview after a screenshot, the clipboard event, the saves and the messages of the three pages.

- `ClipboardStore.ahk`: the entries in memory, the limit, the cleanup and the content of the two files. No operating system call.
- `SensitiveText.ahk`: finds a text that is probably a secret (private key, access token, card number, password). No operating system call.
- `ClipboardFiles.ahk`: reads and writes one file, plain or encrypted, with `lib/AtomicFile.ahk`.
- `ClipboardImages.ahk`: the folder with the pictures of the history, plain or encrypted.
- `ImageExports.ahk`: the copies of pictures for other programs, and the list of programs in the setting `ImageEditors`. No operating system call except files.
- `ClipboardPanel.ahk`: the window of the panel. It makes the window with `lib/WebViewHost.ahk`; the page gets no host function and talks only through messages.
- `ClipboardPage.ahk`: one window with one page for the editor and the preview: no host function, messages only, early messages wait for `ready`, a page that is not ready loads once more.
- `ClipboardEditor.ahk`: the window of the screenshot editor. The first place (`PlaceFor`) and the reading of a result text (`Result`) have no operating system call.
- `ScreenshotThumb.ahk`: the window of the small preview. The command list (`Commands`), the place (`PlaceFor`) and the time (`Remaining`) have no operating system call.
- `RegionSelect.ahk`: the region selection without its window: the rectangle of a drag (`Between`) and the place of the text with its size (`LabelPlace`). No operating system call.
- `Windows/RegionWindow.ahk`: the window of the region selection: a picture of all monitors, a little dark, in one window over all of them.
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
- The Rust core has the same plugin (`native/core/src/clipboard*.rs`, `native/windows/src/clipboard.rs`) and loads the same built pages. A change of the behavior, of a setting or of a page message goes into both versions in the same piece of work (see `native/AGENTS.md`).
- Screenshots: `region` opens the region selection of Haribol (`RegionWindow`), not `ms-screenclip:`: Windows 10 LTSC has no program for that address. The user drags a rectangle and sees its size; Esc, the right button or a change to another window gives up; a click without a drag takes no picture. The answer is cut from the picture of the screen that was made before the window, so the window is never in it. A second `TakeScreenshot` does nothing while the selection is open. The window sets real pixels for its thread (`REAL_PIXELS`) for monitors of different scales; nobody has checked this with two scales. `window` and `monitor` copy the screen. A screenshot is recorded also while recording is paused. The preview of the last screenshot hides before a new one.
- Another program gets a copy in `%TEMP%\Haribol\clipboard`, also of a secret picture, because the user asked to open it. For 4 hours Haribol looks each 2 s if a program saved a copy; the changed picture comes back as a new entry, and a changed copy of a secret stays a secret. Copies older than 2 days are deleted at the start.

### Screenshot editor

- "Edit" opens a picture entry in the editor: in the panel (entry menu, details pane, the pencil on a card, F4), in the menu at the pointer, in the preview, or at once with `ScreenshotAfter=edit`. The panel closes. A locked secret picture from outside the panel opens the panel, which asks for the password.
- The window is a normal window: a title bar, resize, maximize, not on top, and it stays open when another window gets the focus. Its close button and Esc (with nothing selected) only hide it.
- Haribol sends the whole PNG as a data address (`picture`, JSON written by hand, because `jsongo` is slow for a large text). The page sends the result as one text, not as JSON, for the same reason: `png|done|<Base64>`, `png|copy|<Base64>` or `png|saveAs|<Base64>`. `ClipboardPage` gives a text message to its own handler.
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
- Not covered by a test: the real web view windows, the focus change, the paste key, the look of the region selection and its real mouse and keys (the test gives a hidden `RegionWindow` its mouse messages by post), the menu after a screenshot, the other programs, the drawing in the editor and the look of the preview. Check them by hand after a change of `ClipboardPanel.ahk`, `ClipboardPage.ahk`, `ClipboardEditor.ahk`, `ScreenshotThumb.ahk`, `ClipboardSystem.ahk`, `RegionWindow.ahk` or `ui/src/editor/view.ts`.
