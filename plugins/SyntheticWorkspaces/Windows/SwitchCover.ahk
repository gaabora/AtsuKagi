#Include OverviewTransitionLayer.ahk

; A cross-fade for a workspace switch without the overview (a hotkey, the panel, a window of another workspace that comes to the front).
; Begin copies each monitor and shows the copy on top: nothing changes on the screen. The switch moves the windows below the copy.
; Reveal fades the copy out, so the old desktop fades into the new one. The copy is a screen image of this moment only. It stays in memory and goes away with the cover.
class WindowsSyntheticWorkspaceSwitchCover {
  __New(revealMs:=180) {
    this.RevealMs := revealMs
    ; True: no cover when Windows animations are off (setting OverviewMotion=system).
    this.FollowSystemMotion := true
    this.LastError := ""
    this._layer := 0
    this._hwnds := Map()
  }

  ; monitors: maps with left, top, right and bottom (the monitor backend gives them).
  Begin(monitors) {
    this.Cancel()
    this.LastError := ""
    try {
      if (this.FollowSystemMotion && !(DllCall("SystemParametersInfoW", "UInt", 0x1042, "UInt", 0, "Int*", &animations := 0, "UInt", 0) && animations))
        throw Error("Windows animations are off")
      if (!(monitors is Array) || !monitors.Length)
        throw Error("No monitor is available for the switch cover")
      bounds := []
      for monitor in monitors {
        left := monitor["left"], top := monitor["top"]
        width := monitor["right"] - left, height := monitor["bottom"] - top
        if (width < 1 || height < 1 || width > 16384 || height > 16384)
          throw Error("A monitor has a size the switch cover cannot copy")
        area := Map("key", monitor.Get("key", ""), "left", left, "top", top, "width", width, "height", height)
        area["screenPixels"] := WindowsSyntheticWorkspaceSwitchCover._copyScreen(left, top, width, height)
        bounds.Push(area)
      }
      layer := WindowsSyntheticWorkspaceOverviewTransitionLayer(bounds)
      this._layer := layer
      for windowHwnd in layer.GetHwnds()
        this._hwnds[windowHwnd] := true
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
    layer := this._layer
    if (!IsObject(layer))
      return false
    this._layer := 0
    if (this.RevealMs <= 0 || !layer.Animate(255, 0, this.RevealMs)) {
      this._closeLayer(layer)
      return true
    }
    SetTimer(this._closeLayer.Bind(this, layer), -(this.RevealMs + 32))
    return true
  }

  Cancel() {
    layer := this._layer
    this._layer := 0
    if (IsObject(layer))
      this._closeLayer(layer)
  }

  IsInternalWindow(windowHwnd) => this._hwnds.Has(windowHwnd)

  _closeLayer(layer) {
    try {
      for windowHwnd in layer.GetHwnds()
        this._hwnds.Delete(windowHwnd)
    }
    try layer.Close()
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
