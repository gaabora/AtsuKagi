#Include OverviewTransitionLayer.ahk

; A cross-fade for a workspace switch without the overview (a hotkey, the panel, a window of another workspace that comes to the front).
; Begin copies each monitor and shows the copy on top: nothing changes on the screen. The switch moves the windows below the copy.
; Reveal fades the copy out, so the old desktop fades into the new one.
; The cover keeps one layer (device, windows, GPU pictures) between switches, and Prepare makes it before the first switch. A switch then only copies the screen on the GPU (DXGI desktop duplication, about 10 to 50 ms).
; When the GPU copy is not possible, a switch reads the screen into memory (BitBlt) and makes a layer only for that switch.
; The copy is the screen of this moment only. Nothing is written to disk.
class WindowsSyntheticWorkspaceSwitchCover {
  __New(revealMs:=180) {
    this.RevealMs := revealMs
    ; True: no cover when Windows animations are off (setting OverviewMotion=system).
    this.FollowSystemMotion := true
    this.LastError := ""
    ; How the last Begin copied the screen: "gpu" or "memory".
    this.LastCopy := ""
    this._layer := 0
    this._layerKey := ""
    this._shownLayer := 0
    this._fading := []
    this._hwnds := Map()
  }

  ; Makes the layer before the first switch. monitors: maps with left, top, right and bottom (the monitor backend gives them).
  Prepare(monitors) {
    try {
      this._readyLayer(WindowsSyntheticWorkspaceSwitchCover._bounds(monitors))
      return true
    } catch Error as prepareError {
      this.LastError := prepareError.Message
      return false
    }
  }

  Begin(monitors) {
    this.Cancel()
    this.LastError := ""
    this.LastCopy := ""
    try {
      if (this.FollowSystemMotion && !(DllCall("SystemParametersInfoW", "UInt", 0x1042, "UInt", 0, "Int*", &animations := 0, "UInt", 0) && animations))
        throw Error("Windows animations are off")
      bounds := WindowsSyntheticWorkspaceSwitchCover._bounds(monitors)
      layer := 0
      try {
        layer := this._readyLayer(bounds)
        if (!layer.CaptureScreen())
          layer := 0
      }
      if (IsObject(layer))
        this.LastCopy := "gpu"
      else {
        for area in bounds
          area["screenPixels"] := WindowsSyntheticWorkspaceSwitchCover._copyScreen(area["left"], area["top"], area["width"], area["height"])
        layer := WindowsSyntheticWorkspaceOverviewTransitionLayer(bounds)
        for windowHwnd in layer.GetHwnds()
          this._hwnds[windowHwnd] := true
        this.LastCopy := "memory"
      }
      this._shownLayer := layer
      if (!layer.Show() || !layer.Animate(255, 255, 0))
        throw Error("Windows could not show the switch cover")
      ; The copy must be on the screen before a window moves. The copy looks the same as the screen, so two composed frames are enough; the exact check of the overview cover costs 3 to 4 frames.
      loop 2
        DllCall("Dwmapi\DwmFlush")
      return true
    } catch Error as coverError {
      this.LastError := coverError.Message
      this.Cancel()
      return false
    }
  }

  ; Fades the copy out. Call it when the new windows are in place. A second call does nothing.
  Reveal(*) {
    layer := this._shownLayer
    if (!IsObject(layer))
      return false
    this._shownLayer := 0
    if (this.RevealMs <= 0 || !layer.Animate(255, 0, this.RevealMs)) {
      this._finish(layer)
      return true
    }
    this._fading.Push(layer)
    SetTimer(this._finishFade.Bind(this, layer), -(this.RevealMs + 32))
    return true
  }

  ; Removes the cover at once, also a cover that still fades: the next copy of the screen must not contain it.
  Cancel() {
    layer := this._shownLayer
    this._shownLayer := 0
    if (IsObject(layer))
      this._finish(layer)
    while (this._fading.Length)
      this._finish(this._fading[1])
  }

  Close() {
    this.Cancel()
    if (IsObject(this._layer))
      this._closeLayer(this._layer)
    this._layer := 0
    this._layerKey := ""
  }

  IsInternalWindow(windowHwnd) => this._hwnds.Has(windowHwnd)

  _readyLayer(bounds) {
    key := ""
    for area in bounds
      key .= area["left"] "," area["top"] "," area["width"] "," area["height"] ";"
    if (IsObject(this._layer) && this._layerKey = key)
      return this._layer
    if (IsObject(this._layer))
      this._closeLayer(this._layer)
    this._layer := 0
    this._layerKey := ""
    plain := []
    for area in bounds
      plain.Push(Map("key", area["key"], "left", area["left"], "top", area["top"], "width", area["width"], "height", area["height"], "transitionColor", "#000000"))
    layer := WindowsSyntheticWorkspaceOverviewTransitionLayer(plain)
    for windowHwnd in layer.GetHwnds()
      this._hwnds[windowHwnd] := true
    this._layer := layer
    this._layerKey := key
    return layer
  }

  ; Only a fade that is still in the list ends here. Cancel and a new Begin end it earlier.
  _finishFade(layer) {
    for fading in this._fading {
      if (fading = layer)
        return this._finish(layer)
    }
  }

  _finish(layer) {
    for index, fading in this._fading {
      if (fading = layer) {
        this._fading.RemoveAt(index)
        break
      }
    }
    if (layer = this._layer)
      layer.Hide()
    else this._closeLayer(layer)
  }

  _closeLayer(layer) {
    try {
      for windowHwnd in layer.GetHwnds()
        this._hwnds.Delete(windowHwnd)
    }
    try layer.Close()
  }

  static _bounds(monitors) {
    if (!(monitors is Array) || !monitors.Length)
      throw Error("No monitor is available for the switch cover")
    bounds := []
    for monitor in monitors {
      left := monitor["left"], top := monitor["top"]
      width := monitor["right"] - left, height := monitor["bottom"] - top
      if (width < 1 || height < 1 || width > 16384 || height > 16384)
        throw Error("A monitor has a size the switch cover cannot copy")
      bounds.Push(Map("key", monitor.Get("key", ""), "left", left, "top", top, "width", width, "height", height))
    }
    return bounds
  }
  ; BGRA pixels of a screen rectangle, top row first. The alpha byte is not used.
  static _copyScreen(left, top, width, height) {
    screen := DllCall("GetDC", "Ptr", 0, "Ptr")
    memory := DllCall("CreateCompatibleDC", "Ptr", screen, "Ptr")
    info := Buffer(40, 0)
    NumPut("UInt", 40, "Int", width, "Int", -height, "UShort", 1, "UShort", 32, info)
    bitmap := DllCall("CreateDIBSection", "Ptr", memory, "Ptr", info, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    previous := bitmap ? DllCall("SelectObject", "Ptr", memory, "Ptr", bitmap, "Ptr") : 0
    try {
      if (!bitmap || !bits)
        throw Error("The screen copy has no memory")
      if (!DllCall("BitBlt", "Ptr", memory, "Int", 0, "Int", 0, "Int", width, "Int", height, "Ptr", screen, "Int", left, "Int", top, "UInt", 0x00CC0020))
        throw Error("The screen could not be copied")
      pixels := Buffer(4 * width * height)
      DllCall("RtlMoveMemory", "Ptr", pixels, "Ptr", bits, "UPtr", pixels.Size)
      return pixels
    } finally {
      if (previous)
        DllCall("SelectObject", "Ptr", memory, "Ptr", previous, "Ptr")
      if (bitmap)
        DllCall("DeleteObject", "Ptr", bitmap)
      DllCall("DeleteDC", "Ptr", memory)
      DllCall("ReleaseDC", "Ptr", 0, "Ptr", screen)
    }
  }
}
