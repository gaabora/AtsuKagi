# Windows thumbnail helper

`ThumbnailCaptureHelper.cpp` uses [Windows Graphics Capture](https://learn.microsoft.com/en-us/windows/win32/api/windows.graphics.capture.interop/nf-windows-graphics-capture-interop-igraphicscaptureiteminterop-createforwindow) for one window. The cursor is off, and the normal Windows capture border stays on. It does not activate or move a window, ask Windows to draw a minimized window, or use a screen capture fallback.

## Build

Use the Visual Studio x64 developer prompt with MSVC, the Windows SDK 10.0.26100.0, and its C++/WinRT headers. Build from the repository root. Create a new temporary output folder first and set `THUMBNAIL_PROOF_DIR` to its absolute path. Keep the fixture test build separate from the runtime binary.

```bat
cl /nologo /std:c++20 /EHsc /O2 /W4 /WX /MT /I"%WindowsSdkDir%Include\%WindowsSDKVersion%cppwinrt" /Fo"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureHelper.obj" /Fe"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureHelper.exe" plugins\SyntheticWorkspaces\Windows\ThumbnailCaptureHelper.cpp /link d3d11.lib dwmapi.lib user32.lib windowsapp.lib windowscodecs.lib ole32.lib
cl /nologo /std:c++20 /EHsc /O2 /W4 /WX /MT /Fo"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureSmoke.obj" /Fe"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureSmoke.exe" tests\SyntheticWorkspacesThumbnailCaptureSmoke.cpp /link user32.lib gdi32.lib dwmapi.lib windowscodecs.lib ole32.lib
```

Run only on Windows 10 version 2004 or later. A system without window capture or the cursor control returns no image.

## Runtime location

For script mode, place a trusted `ThumbnailCaptureHelper.exe` in `plugins\SyntheticWorkspaces\Windows` under the Haribol script directory. For compiled mode, place it next to the main Haribol executable. The worker does not search the current directory or `PATH`. If the file is absent when Haribol starts, thumbnails are unavailable and the overview keeps its usual cards. Keep test builds in their temporary folder.

## Parent process contract

- Start the binary without a console with one decimal HWND and its exact PID. Pass only the write side of the private byte pipe as stdout and `NUL` as stdin and stderr. The standalone fixture may use an anonymous pipe. Do not copy the command arguments into logs or redirect preview bytes to a file.
- Limit work to one helper at a time. The Windows worker reads a local overlapped pipe on a timer without waiting for data or process exit. Cap input at 12 + 262144 bytes and stop only the owned child if it takes more than 1500 ms. The internal 600 ms limit is for the first frame; startup, GPU operations, encoding, and pipe I/O may take longer.
- On exit code 0, expect `THM1` (four ASCII bytes), width and height (two 16-bit integers), length (one 32-bit integer), then exactly that many JPEG bytes. The integers are little-endian. Reject other output or any nonzero exit. The output is at most 1280 by 720 pixels and at most one third of the captured content width and height, rounded down. Crop unused texture space to the frame's `ContentSize`; reject content that does not fit the texture. See the [Windows frame processing rules](https://learn.microsoft.com/en-us/windows/apps/develop/media-authoring-processing/screen-capture#process-capture-frames). Never put image bytes in diagnostics, saved state, or on disk.
- A worker result is a checked JPEG data URI, or an empty string on failure. The callback only queues the result. Cancel suppresses results immediately. `Busy()` stays true until Windows finishes the canceled read and the owned child exits. Keep the read buffers and handles until cleanup finishes.
- A failure sends no image. A caught Windows error returns the capture stage in the high 16 bits and the Windows error code in the low 16 bits. Treat the full value as diagnostic only. Do not retry by weakening Windows capture rules.
- Check the runtime record ID and capture generation again before using the image. Keep the icon when no image is available. Drop images and queued results on window close, PID change, policy change, or shutdown. Only the local preview channel should receive the compressed image.

## Fixture check

Run only in an authorized interactive session. The smoke executable creates a small standard window and a cover owned by the test. They do not take focus. Use a parent timeout of 20 seconds. Never pass a user window to the helper for this check.

```bat
"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureSmoke.exe" "%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureHelper.exe"
```

Require eight `PASS` lines, `THUMBNAIL SMOKE PASSED`, and exit code 0. The test decodes and checks the JPEG in memory before and after resize and while the cover is above the target. It also checks rejection for a wrong PID, protected, minimized, and closed targets, and checks that foreground focus did not change. It does not record screen pixels or measure the capture border. Some tool windows can be rejected by Windows; keep the icon fallback in that case.

`tests/SyntheticWorkspacesThumbnailWorkerTests.ahk --cli` checks the real process and pipe transport with hidden synthetic writers. It does not start the capture helper, create windows, or capture real pixels.
