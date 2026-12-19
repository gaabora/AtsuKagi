; Colors the desktop with the color of the active workspace.
; One translucent window for each monitor lies below all program windows and above the desktop, so the Windows wallpaper stays as it is. Mouse input goes through it to the desktop icons.
; A wallpaper change needs 0.7 to 2 seconds in Windows; this color changes at once.
class WindowsSyntheticWorkspaceDesktopTint {
  static HWND_BOTTOM := 1
  ; WS_EX_NOACTIVATE, WS_EX_LAYERED and WS_EX_TRANSPARENT.
  static EXTENDED_STYLE := "0x08080020"
  ; SWP_NOSIZE, SWP_NOMOVE and SWP_NOACTIVATE.
  static KEEP_FRAME_FLAGS := 0x0013

  ; opacityPercent: 1 to 100. At 100 the wallpaper and the desktop icons are not visible.
  __New(opacityPercent, readMonitorAreas:=0) {
    this._alpha := Round(Min(100, Max(1, opacityPercent)) * 255 / 100)
    this._readMonitorAreas := readMonitorAreas ? readMonitorAreas : ObjBindMethod(WindowsSyntheticWorkspaceDesktopTint, "ReadMonitorAreas")
    this._layers := []
    this._areas := ""
    this._color := ""
  }

  static ParseOpacity(value) => IsNumber(value) ? Min(100, Max(0, Round(Number(value)))) : 0

  ; color is RRGGBB. An empty color removes the tint.
  Show(color) {
    if (color = "") {
      this.Close()
      return
    }
    areas := this._readMonitorAreas.Call()
    if (this._areaText(areas) != this._areas) {
      this.Close()
      for area in areas
        this._layers.Push(this._createLayer(area, color))
      this._areas := this._areaText(areas)
    } else if (color != this._color) {
      for layer in this._layers
        layer.BackColor := color
    }
    this._color := color
  }

  IsInternalWindow(windowHwnd) {
    for layer in this._layers {
      if (layer.Hwnd = windowHwnd)
        return true
    }
    return false
  }

  Close() {
    for layer in this._layers
      try layer.Destroy()
    this._layers := []
    this._areas := ""
    this._color := ""
  }

  _createLayer(area, color) {
    layer := Gui("+ToolWindow -Caption -DPIScale +E" WindowsSyntheticWorkspaceDesktopTint.EXTENDED_STYLE, "Haribol desktop color")
    layer.BackColor := color
    DllCall("SetLayeredWindowAttributes", "Ptr", layer.Hwnd, "UInt", 0, "UChar", this._alpha, "UInt", 2)
    ; Go to the bottom before the window is visible, so it does not flash above the program windows.
    layer.Show("Hide x" area.left " y" area.top " w" (area.right - area.left) " h" (area.bottom - area.top))
    this._lower(layer.Hwnd)
    DllCall("ShowWindow", "Ptr", layer.Hwnd, "Int", 8) ; SW_SHOWNA
    this._lower(layer.Hwnd)
    return layer
  }

  _lower(windowHwnd) => DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", WindowsSyntheticWorkspaceDesktopTint.HWND_BOTTOM, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", WindowsSyntheticWorkspaceDesktopTint.KEEP_FRAME_FLAGS)

  _areaText(areas) {
    text := ""
    for area in areas
      text .= area.left "," area.top "," area.right "," area.bottom ";"
    return text
  }

  static ReadMonitorAreas() {
    areas := []
    loop MonitorGetCount() {
      MonitorGet(A_Index, &left, &top, &right, &bottom)
      areas.Push({left: left, top: top, right: right, bottom: bottom})
    }
    return areas
  }
}
