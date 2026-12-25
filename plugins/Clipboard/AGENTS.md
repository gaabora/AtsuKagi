# Clipboard

The clipboard history with a side panel, and screenshots. `../Clipboard.ahk` has the settings, the three actions, the menu after a screenshot, the clipboard event, the saves and the messages of the page.

- `ClipboardStore.ahk`: the entries in memory, the limit, the cleanup and the content of the two files. No operating system call.
- `SensitiveText.ahk`: finds a text that is probably a secret (private key, access token, card number, password). No operating system call.
- `ClipboardFiles.ahk`: reads and writes one file, plain or encrypted, with `lib/AtomicFile.ahk`.
- `ClipboardImages.ahk`: the folder with the pictures of the history, plain or encrypted.
- `ImageExports.ahk`: the copies of pictures for editors, and the list of editors in the setting `ImageEditors`. No operating system call except files.
- `ClipboardPanel.ahk`: the window of the panel. It makes the window with `lib/WebViewHost.ahk`; the page gets no host function and talks only through messages.
- `Windows/ClipboardSystem.ahk`: the Windows part of the clipboard: read, write, the program that copied, paste into a window.
- `Windows/ClipboardImage.ahk`: the Windows part of pictures: read and write the clipboard, take a part of the screen, make a preview (GDI+).
- `Windows/DataProtection.ahk`: the Windows part of the encryption (DPAPI) and the password hash (PBKDF2).
- `ui/`: the page of the panel, made of `@karatala/ui` with the KoMandir theme and the combo button of Rachana. `ui/src/host.ts` has the list of messages, `ui/src/model/clipboard.svelte.ts` the state of the page. `ui/dist` is in Git: run `bun run build` in `ui/` after a change.

## Files of the user

All are next to `config.ini` and are not in Git.

- `clipboard-history.json`: the normal entries and the groups. Plain JSON, or encrypted when the setting `EncryptHistory` is on.
- `clipboard-secrets.json`: the secret entries and the hash of the password. Always encrypted.
- `clipboard-images/`: one file for each picture. The name is the SHA-256 of the PNG: `<hash>.png`, or `<hash>.bin` when it is encrypted. A picture is encrypted when its entry is a secret or `EncryptHistory` is on.
- Encrypted means the data protection of Windows: only the same Windows user on the same computer can read the file. Haribol keeps no key.
- A file that cannot be read gets the name `<file>.unreadable-<time>` and a warning. A save never replaces a file that was not read.

## Rules

- An entry is a secret when `SensitiveText` finds one at the copy, or when the user marks it. The page never gets the text of a secret entry with the list. It asks for one text (`reveal`), and forgets all such texts when the panel hides.
- The password is optional. It is a lock of the panel, not the key of the file: with a password, `paste`, `copy`, `reveal` and a change of the text or of the secret mark need `unlock` first. Haribol sends such a message back in `locked`, and the page repeats it inside `unlock`. Each wrong password makes the wait longer, up to 30 seconds.
- Favorite and pinned entries are protected: the limit, the cleanup of old secrets and "Delete the history" never remove them.
- A copy that its program marks as private (`ExcludeClipboardContentFromMonitorProcessing`, or `CanIncludeInClipboardHistory` with 0) is never recorded. A copy from a program in `ExcludedPrograms` is not recorded.
- A write of Haribol itself (paste or copy from the panel) is not a new entry (`_ownText`).
- The page window is made at the first open, not at the start, because a web view uses memory. Then it stays hidden for the rest of the run.
- The panel closes when another window gets the focus, unless the user keeps it open (Ctrl+P). That state is not saved.
- Paste: the entry goes on the clipboard, the window that was active before the panel gets the focus, then Ctrl+V. The entry stays on the clipboard.
- The page sends each change as a message and shows the state that comes back. It keeps no second copy of the truth.
- A parameter or variable with the name of a built-in function hides that function in its method. `onMessage` and `isSet` broke the first version.
- A picture gets the same hash each time, so a repeated copy moves the old entry to the top. The text of the entry is only a caption.
- `ClipboardImages.Sync` deletes only pictures that this run knows from an entry. The pictures of a history file that could not be read stay.
- The page gets no picture with the list. It asks for a preview (`image`) when the entry comes into view. A picture of a secret entry needs the password like its text, and the page forgets it when the panel hides.
- Pictures have their own limit (`ImageLimit`).
- Screenshots: `region` starts the region selection of Windows (`ms-screenclip:`), and the next picture on the clipboard within one minute is the screenshot. `window` and `monitor` copy the screen. A screenshot is recorded also while recording is paused.
- An editor gets a copy in `%TEMP%\Haribol\clipboard`, also of a secret picture, because the user asked to open it. For 4 hours Haribol looks each 2 s if an editor saved a copy; the changed picture comes back as a new entry, and a changed copy of a secret stays a secret. Copies older than 2 days are deleted at the start.

## Verification

- `tests/ClipboardTests.ahk --cli`: the store, the secret finder, the files with a test protection, the place of the panel, the pictures in the temp folder, and the real Windows encryption and hash. It reads no clipboard, shows no window and sends no input.
- `bun run check` and `bun run build` in `ui/`.
- Not covered by a test: the real web view window, the focus change, the paste key, the region selection, the menu after a screenshot and the editors. Check them by hand after a change of `ClipboardPanel.ahk` or `ClipboardSystem.ahk`.
