# Windows thumbnail helper

`ThumbnailCaptureHelper.cpp` uses [Windows Graphics Capture](https://learn.microsoft.com/en-us/windows/win32/api/windows.graphics.capture.interop/nf-windows-graphics-capture-interop-igraphicscaptureiteminterop-createforwindow) for one window. The cursor is off, and the normal Windows capture border stays on. It does not activate or move a window, ask Windows to draw a minimized window, or use a screen capture fallback.

Graphics Capture gives no picture of a window outside every monitor, where Haribol keeps the windows of other workspaces. For such a window the helper uses `PrintWindow` with `PW_RENDERFULLCONTENT`, after the same checks (PID, visible, not minimized, not hung, not protected). It cuts the black invisible border off and refuses a picture of one flat color.

## Build

Use the Visual Studio x64 developer prompt with MSVC, the Windows SDK 10.0.26100.0, and its C++/WinRT headers. Build from the repository root. Create a new temporary output folder first and set `THUMBNAIL_PROOF_DIR` to its absolute path. Keep the fixture test build separate from the runtime binary.

```bat
cl /nologo /std:c++20 /EHsc /O2 /W4 /WX /MT /I"%WindowsSdkDir%Include\%WindowsSDKVersion%cppwinrt" /Fo"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureHelper.obj" /Fe"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureHelper.exe" plugins\SyntheticWorkspaces\Windows\ThumbnailCaptureHelper.cpp /link d3d11.lib dwmapi.lib user32.lib gdi32.lib windowsapp.lib windowscodecs.lib ole32.lib
cl /nologo /std:c++20 /EHsc /O2 /W4 /WX /MT /Fo"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureSmoke.obj" /Fe"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureSmoke.exe" tests\SyntheticWorkspacesThumbnailCaptureSmoke.cpp /link user32.lib gdi32.lib dwmapi.lib windowscodecs.lib ole32.lib
```

Run only on Windows 10 version 2004 or later. A system without window capture or the cursor control returns no image.

## Runtime location

For script mode, place a trusted `ThumbnailCaptureHelper.exe` in `plugins\SyntheticWorkspaces\Windows` under the Haribol script directory. For compiled mode, place it next to the main Haribol executable; when it is not there, the worker uses the same `plugins\SyntheticWorkspaces\Windows` folder below the executable, so an exe built in the repository works without a copy. The worker does not search the current directory or `PATH`. If the file is absent when Haribol starts, thumbnails are unavailable and the overview keeps its usual cards. Keep test builds in their temporary folder.

## Parent process contract

- The worker starts the binary once, without a console, as `ThumbnailCaptureHelper.exe --serve`, and keeps it for later requests. Pass the read side of a private anonymous pipe as stdin, the write side of the private byte pipe as stdout, and `NUL` as stderr. The helper keeps one Direct3D device and drops it after a failed capture. It exits when stdin closes. The worker closes stdin after 10 seconds without a request, on a timeout or protocol error, and at exit. Do not copy request values into logs or redirect preview bytes to a file.
- A request is 16 bytes: `THQ1`, the PID (32-bit), then the HWND (64-bit). Send one request at a time. The worker reads a local overlapped pipe on a timer without waiting. Cap a reply at 12 + 262144 bytes and stop only the owned helper if a reply takes more than 1500 ms. The internal 600 ms limit is for the first frame.
- Each request gets one reply. `THM1` (four ASCII bytes), width and height (two 16-bit integers), length (one 32-bit integer), then exactly that many JPEG bytes. `THX1` with width and height 0 is a refusal; its length field is the failure code and no bytes follow. The integers are little-endian. Any other reply stops the helper. The output is at most 1280 by 720 pixels and at most one third of the captured content width and height, rounded down. Crop unused texture space to the frame's `ContentSize`; reject content that does not fit the texture. See the [Windows frame processing rules](https://learn.microsoft.com/en-us/windows/apps/develop/media-authoring-processing/screen-capture#process-capture-frames). Never put image bytes in diagnostics, saved state, or on disk.
- One-shot mode stays for older workers: one decimal HWND and the exact PID as arguments, one `THM1` reply on exit code 0, or a nonzero exit code.
- A worker result is a checked JPEG data URI, or an empty string on failure. The callback only queues the result. Cancel suppresses the result immediately, but `Busy()` stays true until the reply arrives or the timeout stops the helper. `Shutdown()` stops the helper at once. Keep the read buffers and handles until Windows finishes the pending read and the owned helper exits.
- A failure sends no image. A caught Windows error returns the capture stage in the high 16 bits and the Windows error code in the low 16 bits. Treat the full value as diagnostic only. Do not retry by weakening Windows capture rules.
- Check the runtime record ID and capture generation again before using the image. Keep the icon when no image is available. Drop images and queued results on window close, PID change, policy change, or shutdown. Only the local preview channel should receive the compressed image.

## Fixture check

Run only in an authorized interactive session. The smoke executable creates a small standard window and a cover owned by the test. They do not take focus. Use a parent timeout of 20 seconds. Never pass a user window to the helper for this check.

```bat
"%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureSmoke.exe" "%THUMBNAIL_PROOF_DIR%\ThumbnailCaptureHelper.exe"
```

Require eight `PASS` lines, `THUMBNAIL SMOKE PASSED`, and exit code 0. The test decodes and checks the JPEG in memory before and after resize and while the cover is above the target. It also checks rejection for a wrong PID, protected, minimized, and closed targets, and checks that foreground focus did not change. It does not record screen pixels or measure the capture border. Some tool windows can be rejected by Windows; keep the icon fallback in that case.

`tests/SyntheticWorkspacesThumbnailWorkerTests.ahk --cli` checks the real process and pipe transport, helper reuse, refusals, timeouts, and shutdown with a hidden synthetic serve-mode writer. It does not start the capture helper, create windows, or capture real pixels.
