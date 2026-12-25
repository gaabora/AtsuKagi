#Requires AutoHotkey v2.0

class WindowsSyntheticWorkspaceOverviewTransitionLayer {
  __New(rectangles) {
    this._windows := []
    this._refs := []
    this._modules := []
    this._device := 0
    this._shown := false
    this._blackAt := 0
    if (!(rectangles is Array) || !rectangles.Length)
      throw ValueError("The transition needs a monitor")
    try {
      for name in ["d3d11.dll", "dcomp.dll"] {
        moduleHandle := DllCall("LoadLibraryExW", "WStr", name, "Ptr", 0, "UInt", 0x800, "Ptr")
        if (!moduleHandle)
          throw OSError()
        this._modules.Push(moduleHandle)
      }
      this._createDevice()
      for bounds in rectangles
        this._addTarget(bounds)
      ComCall(3, this._device) ; Commit the transparent tree.
    } catch Any as failure {
      this.Close()
      throw failure
    }
  }

  GetHwnds() {
    handles := []
    for window in this._windows
      handles.Push(window.Gui.Hwnd)
    return handles
  }

  Show() {
    if (!this._device || this._shown)
      return false
    try {
      ; Insert bottom first. Keep the same top-to-bottom order as GetHwnds.
      loop this._windows.Length {
        window := this._windows[this._windows.Length + 1 - A_Index]
        area := window.Bounds
        if (!DllCall("SetWindowPos", "Ptr", window.Gui.Hwnd, "Ptr", -1, "Int", area["left"], "Int", area["top"], "Int", area["width"], "Int", area["height"], "UInt", 0x0050))
          throw OSError()
      }
      this._shown := true
      return true
    } catch Any {
      this.Close()
      return false
    }
  }

  Animate(fromAlpha, toAlpha, durationMs) {
    if (!this._device || !IsInteger(fromAlpha) || !IsInteger(toAlpha) || Min(fromAlpha, toAlpha) < 0 || Max(fromAlpha, toAlpha) > 255 || durationMs < 0)
      return false
    animation := 0
    this._blackAt := 0
    try {
      DllCall("QueryPerformanceCounter", "Int64*", &start := 0)
      DllCall("QueryPerformanceFrequency", "Int64*", &frequency := 0)
      seconds := durationMs / 1000
      if (seconds > 0) {
        ComCall(23, this._device, "Ptr*", &animation) ; CreateAnimation.
        change := (toAlpha - fromAlpha) / 255
        ComCall(4, animation, "Int64", start) ; SetAbsoluteBeginTime, same clock as DWM.
        ComCall(5, animation, "Double", 0, "Float", fromAlpha / 255, "Float", 0, "Float", 3 * change / seconds ** 2, "Float", -2 * change / seconds ** 3)
        ComCall(8, animation, "Double", seconds, "Float", toAlpha / 255) ; End holds this value until reveal or removal.
        ComCall(3, this._opacity, "Ptr", animation)
      } else
        ComCall(4, this._opacity, "Float", toAlpha / 255)
      ComCall(3, this._device)
      if (toAlpha = 255) {
        ComCall(4, this._device) ; Ack this specific commit, not another app's last frame.
        DllCall("QueryPerformanceCounter", "Int64*", &ack := 0)
        this._blackAt := Max(ack, start + Ceil(seconds * frequency))
      }
      return true
    } catch Any {
      return false
    } finally {
      if (animation)
        ObjRelease(animation)
    }
  }

  IsShown() => this._shown

  ; Hides the windows and keeps the device, the windows and the pictures, so Show can use them again.
  Hide() {
    if (!this._device)
      return false
    for window in this._windows
      DllCall("ShowWindow", "Ptr", window.Gui.Hwnd, "Int", 0)
    try {
      ComCall(4, this._opacity, "Float", 0)
      ComCall(3, this._device)
    }
    this._shown := false
    this._blackAt := 0
    return true
  }

  ; Copies each monitor into a picture of its own window, one screen pixel for one picture pixel. DXGI desktop duplication copies on the GPU, so this costs some milliseconds, not a read of the full screen into memory.
  ; Call it while the layer is hidden: the copy includes every visible window. Return false when a monitor cannot be copied (another adapter, a turned monitor, the secure desktop); the pictures then stay as they were.
  CaptureScreen(timeoutMs:=200) {
    if (!this._device || this._shown)
      return false
    outputs := []
    try {
      outputs := this._readOutputs()
      for window in this._windows {
        area := window.Bounds
        source := 0
        for output in outputs {
          if (output.Left = area["left"] && output.Top = area["top"] && output.Width = area["width"] && output.Height = area["height"]) {
            source := output
            break
          }
        }
        if (!IsObject(source))
          return false
        this._copyOutput(source.Output, this._screenSurface(window))
      }
      this._useScreens()
      return true
    } catch Any {
      return false
    } finally {
      for output in outputs
        ObjRelease(output.Output)
    }
  }

  ; The same as CaptureScreen, with pixels from memory. readPixels(bounds) returns the BGRA pixels of one monitor, top row first: a Buffer or an address that stays valid until the next call.
  LoadScreen(readPixels) {
    if (!this._device || this._shown)
      return false
    try {
      for window in this._windows
        this._fillSurface(this._screenSurface(window), readPixels(window.Bounds), window.Bounds["width"], window.Bounds["height"])
      this._useScreens()
      return true
    } catch Any
      return false
  }

  _screenSurface(window) {
    if (!window.HasOwnProp("Screen") || !window.Screen)
      window.Screen := this._createSurface(window.Bounds["width"], window.Bounds["height"])
    return window.Screen
  }

  _useScreens() {
    matrix := Buffer(24, 0)
    NumPut("Float", 1, matrix, 0), NumPut("Float", 1, matrix, 12)
    for window in this._windows {
      ComCall(8, window.Visual, "Ptr", matrix)
      ComCall(11, window.Visual, "UInt", 0)
      ComCall(15, window.Visual, "Ptr", window.Screen)
    }
    ComCall(3, this._device)
  }

  ; The outputs of the adapter of the device: {Output (IDXGIOutput1, the caller releases it), Left, Top, Width, Height}. Only outputs without rotation.
  _readOutputs() {
    outputs := []
    dxgiDevice := ComObjQuery(this._driver, "{54EC77FA-1377-44E6-8C32-88FD5F44C84C}")
    ComCall(7, dxgiDevice, "Ptr*", &adapter := 0)
    try {
      loop 16 {
        if (ComCall(7, adapter, "UInt", A_Index - 1, "Ptr*", &output := 0, "Int") < 0)
          break
        try {
          desc := Buffer(96, 0)
          ComCall(7, output, "Ptr", desc)
          rotation := NumGet(desc, 84, "UInt")
          if (NumGet(desc, 80, "Int") && rotation <= 1) {
            left := NumGet(desc, 64, "Int"), top := NumGet(desc, 68, "Int")
            outputOne := ComObjQuery(output, "{00CDDEA8-939B-4B83-A340-A685226666CC}")
            ObjAddRef(outputOne.Ptr)
            outputs.Push({Output: outputOne.Ptr, Left: left, Top: top, Width: NumGet(desc, 72, "Int") - left, Height: NumGet(desc, 76, "Int") - top})
          }
        } finally ObjRelease(output)
      }
    } catch Any as failure {
      for entry in outputs
        ObjRelease(entry.Output)
      throw failure
    } finally ObjRelease(adapter)
    return outputs
  }

  _copyOutput(output, surface) {
    ComCall(22, output, "Ptr", this._driver, "Ptr*", &duplication := 0) ; DuplicateOutput.
    try {
      info := Buffer(48, 0)
      ComCall(8, duplication, "UInt", 200, "Ptr", info, "Ptr*", &resource := 0) ; AcquireNextFrame: the first frame is the screen of now.
      try {
        texture := ComObjQuery(resource, "{6F15AAF2-D208-4E89-9AB4-489535D34F9C}")
        offset := Buffer(8)
        ComCall(3, surface, "Ptr", 0, "Ptr", this._guid("{6F15AAF2-D208-4E89-9AB4-489535D34F9C}"), "Ptr*", &target := 0, "Ptr", offset) ; BeginDraw.
        try ComCall(46, this._drawingContext, "Ptr", target, "UInt", 0, "UInt", NumGet(offset, 0, "Int"), "UInt", NumGet(offset, 4, "Int"), "UInt", 0, "Ptr", texture, "UInt", 0, "Ptr", 0, "Int") ; CopySubresourceRegion.
        finally {
          ObjRelease(target)
          ComCall(4, surface) ; EndDraw.
        }
      } finally {
        texture := 0
        ObjRelease(resource)
        ComCall(14, duplication) ; ReleaseFrame.
      }
    } finally ObjRelease(duplication)
  }

  GetCoverageReady() {
    return this._shown && this._blackAt && this._pastBlackFrame()
  }

  _pastBlackFrame() {
    ; Read DWM's vertical-blank clock without sleeping. Allow a full frame after the opaque endpoint.
    timing := Buffer(292, 0) ; DWM_TIMING_INFO has one-byte packing.
    NumPut("UInt", timing.Size, timing)
    result := DllCall("Dwmapi\DwmGetCompositionTimingInfo", "Ptr", 0, "Ptr", timing, "Int")
    if (result < 0)
      throw OSError(result)
    period := NumGet(timing, 12, "Int64")
    composeTime := NumGet(timing, 48, "Int64")
    return period > 0 && composeTime >= this._blackAt && NumGet(timing, 28, "Int64") >= this._blackAt + period
  }

  GetAnchor() {
    try return this._findAnchor(0)
    catch Any
      return 0
  }

  RepairAfterFocus(focusHwnd) {
    if (!this._shown || !this._windows.Length)
      return false
    windows := []
    for window in this._windows
      windows.Push({Hwnd: window.Gui.Hwnd, Bounds: window.Bounds})
    try return WindowsSyntheticWorkspaceOverviewTransitionLayer.RepairStack(windows, DllCall("GetCurrentProcessId", "UInt"), focusHwnd)
    catch Any
      return false
  }

  ; A focused window may cover the topmost cover. Raise only the cover windows of ownPid again, and only when the focused window is the one that covers them.
  static RepairStack(windows, ownPid, focusHwnd) {
    layer := WindowsSyntheticWorkspaceOverviewTransitionLayer
    if (layer.FindStackAnchor(windows, ownPid))
      return true
    if (!focusHwnd || DllCall("GetForegroundWindow", "Ptr") != focusHwnd || !layer.FindStackAnchor(windows, ownPid, focusHwnd))
      return false
    loop windows.Length {
      if (DllCall("GetForegroundWindow", "Ptr") != focusHwnd)
        return false
      windowHwnd := windows[windows.Length + 1 - A_Index].Hwnd
      DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &pid := 0)
      if (pid != ownPid)
        return false
      if (!DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013))
        return false
    }
    return !!layer.FindStackAnchor(windows, ownPid) && DllCall("GetForegroundWindow", "Ptr") = focusHwnd
  }

  _findAnchor(allowedFocusHwnd) {
    if (!this._shown || !this._windows.Length)
      return 0
    windows := []
    for window in this._windows
      windows.Push({Hwnd: window.Gui.Hwnd, Bounds: window.Bounds})
    return WindowsSyntheticWorkspaceOverviewTransitionLayer.FindStackAnchor(windows, DllCall("GetCurrentProcessId", "UInt"), allowedFocusHwnd)
  }

  ; The window that covered the cover in the last FindStackAnchor call, for the log: the program and the window class, never the title.
  static LastBlockerHwnd := 0
  static DescribeBlocker() {
    windowHwnd := WindowsSyntheticWorkspaceOverviewTransitionLayer.LastBlockerHwnd
    if (!windowHwnd)
      return "none"
    try return "app=" WinGetProcessName(windowHwnd) " windowClass=" WinGetClass(windowHwnd)
    catch Any
      return "closed-window"
  }

  ; Verify the visible group in desktop stack order: the cover windows (entries {Hwnd, Bounds}, top first) of ownerPid are on top and nothing else covers them. Return the lowest cover window, or 0.
  ; Haribol also calls this for the cover of the separate overview process.
  static FindStackAnchor(windows, ownPid, allowedFocusHwnd:=0) {
    WindowsSyntheticWorkspaceOverviewTransitionLayer.LastBlockerHwnd := 0
    if (!(windows is Array) || !windows.Length || !ownPid)
      return 0
    expected := 1
    rect := Buffer(16)
    windowHwnd := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
    loop 512 {
      if (!windowHwnd)
        return 0
      if (DllCall("IsWindowVisible", "Ptr", windowHwnd) && !DllCall("IsIconic", "Ptr", windowHwnd)) {
        window := windows[expected]
        ours := windowHwnd = window.Hwnd
        ; Not WindowInfo.IsCloaked: the check of the own window below also needs to know that the read failed.
        result := DllCall("Dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", 14, "UInt*", &cloaked := 0, "UInt", 4, "Int")
        if (result < 0 || !cloaked) {
          if (!DllCall("GetWindowRect", "Ptr", windowHwnd, "Ptr", rect))
            return 0
          left := NumGet(rect, 0, "Int"), top := NumGet(rect, 4, "Int"), right := NumGet(rect, 8, "Int"), bottom := NumGet(rect, 12, "Int")
          if (ours) {
            area := window.Bounds
            DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &pid := 0)
            if (result < 0 || pid != ownPid || !(DllCall("GetWindowLongW", "Ptr", windowHwnd, "Int", -20, "UInt") & 8))
              return 0
            if (left != area["left"] || top != area["top"] || right != left + area["width"] || bottom != top + area["height"])
              return 0
            if (++expected > windows.Length)
              return windowHwnd
          } else if (windowHwnd != allowedFocusHwnd || expected != 1 || !(DllCall("GetWindowLongW", "Ptr", windowHwnd, "Int", -20, "UInt") & 8)) {
            for entry in windows {
              area := entry.Bounds
              if (Max(left, area["left"]) < Min(right, area["left"] + area["width"]) && Max(top, area["top"]) < Min(bottom, area["top"] + area["height"])) {
                WindowsSyntheticWorkspaceOverviewTransitionLayer.LastBlockerHwnd := windowHwnd
                return 0
              }
            }
          }
        }
      }
      windowHwnd := DllCall("GetWindow", "Ptr", windowHwnd, "UInt", 2, "Ptr")
    }
    return 0
  }

  Close() {
    this._shown := false
    this._blackAt := 0
    this._device := 0
    for window in this._windows
      try window.Gui.Destroy()
    this._windows := []
    while this._refs.Length
      ObjRelease(this._refs.Pop())
    while this._modules.Length
      DllCall("FreeLibrary", "Ptr", this._modules.Pop())
  }

  __Delete() {
    this.Close()
  }

  _createDevice() {
    driver := 0
    context := 0
    result := -1
    for driverType in [1, 5] {
      result := DllCall("d3d11\D3D11CreateDevice", "Ptr", 0, "UInt", driverType, "Ptr", 0, "UInt", 0x20, "Ptr", 0, "UInt", 0, "UInt", 7, "Ptr*", &driver, "Ptr", 0, "Ptr*", &context, "Int")
      if (result >= 0)
        break
    }
    if (result < 0)
      throw OSError(result)
    this._refs.Push(driver, context)
    this._driver := driver
    this._drawingContext := context
    dxgi := ComObjQuery(driver, "{54EC77FA-1377-44E6-8C32-88FD5F44C84C}")
    deviceId := this._guid("{5F4633FE-1E08-4CB8-8C75-CE24333F5602}")
    result := DllCall("dcomp\DCompositionCreateDevice2", "Ptr", dxgi, "Ptr", deviceId, "Ptr*", &device := 0, "Int")
    if (result < 0)
      throw OSError(result)
    this._device := device
    this._refs.Push(device)
    ComCall(21, device, "Ptr*", &opacity := 0)
    this._refs.Push(opacity)
    this._opacity := opacity
    ComCall(4, opacity, "Float", 0)
    this._solidSurfaces := Map()
  }

  _createSurface(width, height) {
    ComCall(8, this._device, "UInt", width, "UInt", height, "UInt", 87, "UInt", 3, "Ptr*", &surface := 0) ; BGRA8, ignore alpha.
    this._refs.Push(surface)
    return surface
  }

  _uploadSurface(pixels, width, height) => this._fillSurface(this._createSurface(width, height), pixels, width, height)

  _fillSurface(surface, pixels, width, height) {
    offset := Buffer(8)
    surfaceId := this._guid("{CAFCB56C-6AC3-4889-BF47-9E23BBD260EC}")
    ComCall(3, surface, "Ptr", 0, "Ptr", surfaceId, "Ptr*", &drawSurface := 0, "Ptr", offset)
    try {
      texture := ComObjQuery(drawSurface, "{6F15AAF2-D208-4E89-9AB4-489535D34F9C}")
      left := NumGet(offset, 0, "Int"), top := NumGet(offset, 4, "Int")
      box := Buffer(24)
      NumPut("UInt", left, "UInt", top, "UInt", 0, "UInt", left + width, "UInt", top + height, "UInt", 1, box)
      ComCall(48, this._drawingContext, "Ptr", texture, "UInt", 0, "Ptr", box, "Ptr", pixels, "UInt", 4 * width, "UInt", 4 * width * height, "Int")
    } finally {
      texture := 0
      ObjRelease(drawSurface)
      ComCall(4, surface) ; EndDraw.
    }
    return surface
  }

  _mapSurface(bounds) {
    encoded := bounds.Get("zoomFrame", "")
    if (StrLen(encoded) <= 409616 && RegExMatch(encoded, "^([1-9][0-9]{0,2})x([1-9][0-9]{0,2}):([A-Za-z0-9+/]+={0,2})$", &frame)) {
      width := Integer(frame[1]), height := Integer(frame[2])
      count := 4 * width * height
      if (width <= 320 && height <= 240 && StrLen(frame[3]) = 4 * Ceil(count / 3)) {
        pixels := Buffer(count)
        if (DllCall("Crypt32\CryptStringToBinaryW", "WStr", frame[3], "UInt", StrLen(frame[3]), "UInt", 1, "Ptr", pixels, "UInt*", &count, "Ptr", 0, "Ptr", 0)
          && count = pixels.Size)
          return {Surface: this._uploadSurface(pixels, width, height), Width: width, Height: height}
      }
    }
    color := bounds.Get("transitionColor", "#000000")
    if (!RegExMatch(color, "^#[A-Fa-f0-9]{6}$"))
      color := "#10151B"
    if (!this._solidSurfaces.Has(color)) {
      pixels := Buffer(4)
      NumPut("UInt", 0xFF000000 | Integer("0x" SubStr(color, 2)), pixels)
      this._solidSurfaces[color] := this._uploadSurface(pixels, 1, 1)
    }
    return {Surface: this._solidSurfaces[color], Width: 1, Height: 1}
  }

  _addTarget(bounds) {
    if (bounds["width"] < 1 || bounds["height"] < 1)
      throw ValueError("The transition needs valid monitor bounds")
    layer := Gui("-Caption -DPIScale +ToolWindow +E0x08280020", "Haribol! - Workspace transition")
    region := bounds.Clone()
    if (region.Has("zoomFrame"))
      region.Delete("zoomFrame")
    this._windows.Push({Gui: layer, Bounds: region})
    ; Only the composition curve should animate. Older Windows versions have no corner preference.
    DllCall("Dwmapi\DwmSetWindowAttribute", "Ptr", layer.Hwnd, "UInt", 3, "UInt*", &disabled := 1, "UInt", 4, "Int")
    DllCall("Dwmapi\DwmSetWindowAttribute", "Ptr", layer.Hwnd, "UInt", 33, "UInt*", &square := 1, "UInt", 4, "Int")
    ; WS_EX_NOREDIRECTIONBITMAP leaves the backdrop clear. LAYERED + TRANSPARENT passes mouse input across processes.
    if (!DllCall("SetLayeredWindowAttributes", "Ptr", layer.Hwnd, "UInt", 0, "UChar", 255, "UInt", 2))
      throw OSError()
    ComCall(24, this._device, "Ptr", layer.Hwnd, "Int", true, "Ptr*", &target := 0)
    this._refs.Push(target)
    ComCall(6, this._device, "Ptr*", &visual := 0)
    this._refs.Push(visual)
    this._windows[this._windows.Length].Visual := visual
    image := this._mapSurface(bounds)
    matrix := Buffer(24, 0)
    NumPut("Float", bounds["width"] / image.Width, matrix, 0), NumPut("Float", bounds["height"] / image.Height, matrix, 12)
    ComCall(8, visual, "Ptr", matrix) ; SetTransform(matrix).
    ComCall(11, visual, "UInt", image.Width > 1 ? 1 : 0)
    ComCall(12, visual, "UInt", 1) ; Hard border.
    ComCall(15, visual, "Ptr", image.Surface)
    ComCall(10, visual, "Ptr", this._opacity)
    ComCall(3, target, "Ptr", visual)
  }

  _guid(text) {
    guid := Buffer(16)
    result := DllCall("ole32\CLSIDFromString", "WStr", text, "Ptr", guid, "Int")
    if (result < 0)
      throw OSError(result)
    return guid
  }
}
