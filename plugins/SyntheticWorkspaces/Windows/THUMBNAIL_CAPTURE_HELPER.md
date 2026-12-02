# Windows thumbnail helper prototype

`ThumbnailCaptureHelper.cpp` is a separate prototype. Haribol does not launch it yet. It uses [Windows Graphics Capture](https://learn.microsoft.com/en-us/windows/win32/api/windows.graphics.capture.interop/nf-windows-graphics-capture-interop-igraphicscaptureiteminterop-createforwindow) for one window. The cursor is off, and the normal Windows capture border stays on. It does not activate or move a window, ask Windows to draw a minimized window, or use a screen capture fallback.

## Build

Use the Visual Studio x64 developer prompt with MSVC, the Windows SDK 10.0.26100.0, and its C++/WinRT headers. Build from this directory. Set `/Fo:` and `/Fe:` to a test output folder outside the repo if needed.

```bat
cl /nologo /std:c++20 /EHsc /O2 /W4 /I"%WindowsSdkDir%Include\%WindowsSDKVersion%cppwinrt" ThumbnailCaptureHelper.cpp /link d3d11.lib dwmapi.lib user32.lib windowsapp.lib windowscodecs.lib ole32.lib
```

Run only on Windows 10 version 2004 or later. A system without window capture or the cursor control returns no image.

## Parent process contract

- Start the binary without a console, with one decimal HWND and its exact PID, and with an inherited anonymous stdout pipe. Do not copy the command arguments into logs. Do not redirect preview bytes to a file.
- Limit work to one helper at a time. Drain the pipe without waiting on the UI thread, cap the input at 12 + 262144 bytes, and stop only the owned child if it takes more than 1500 ms. The internal 600 ms limit is for the first frame; startup, GPU operations, encoding, and pipe I/O may take longer.
- On exit code 0, expect `THM1` (four ASCII bytes), width and height (two 16-bit integers), length (one 32-bit integer), then exactly that many JPEG bytes. The integers are little-endian. Reject other output or any nonzero exit. The output is at most 1280 by 720 pixels and at most one third of the original width and height, rounded down. Never put its bytes in diagnostics, saved state, or on disk.
- Check the runtime record ID and capture generation again before using the image. Keep the icon when no image is available. Drop images and queued results on window close, PID change, policy change, or shutdown. Only the local preview channel should receive the compressed image.

## Checks before integration

Use only a test-owned window with a known colored pattern. Check the content, dimensions, and size limit in memory. Change the size, cover it with another test window, and verify that the result contains only the intended test pattern. Test a wrong PID, a destroyed window, a minimized window, and a test window marked as protected. Check that the normal Windows capture border ends and focus stays where it was. Do not test by capturing windows from the working desktop.
