; Read the visible frame of a window (the frame without the invisible resize border).
; Windows reports no invisible border for a window outside every monitor: there the DWM frame is the same as the window rectangle.
; Haribol hides windows outside the monitors, so it must not read that larger frame as the place of the window. Else the window comes back 7 px off, the check after the move fails, and the saved place grows by the border.
; This reader remembers the border of each window while it is on a monitor. For a window outside every monitor it uses that border, or the standard border of a sizable window.
class WindowsSyntheticWorkspaceFrameReader {
  static DWMWA_EXTENDED_FRAME_BOUNDS := 9
  static WS_THICKFRAME := 0x40000
  static MAX_REMEMBERED := 4096
  static _borders := Map()

  static ReadVisibleFrame(windowHwnd) {
    windowBuffer := Buffer(16, 0)
    if (!DllCall("GetWindowRect", "Ptr", windowHwnd, "Ptr", windowBuffer))
      return Map()
    windowRect := this._toMap(windowBuffer)
    frameBuffer := Buffer(16, 0)
    frame := 0
    try {
      if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", this.DWMWA_EXTENDED_FRAME_BOUNDS, "Ptr", frameBuffer, "UInt", 16, "Int") = 0)
        frame := this._toMap(frameBuffer)
    }
    if (!IsObject(frame))
      return windowRect
    borders := Map("left", windowRect["left"] - frame["left"], "top", windowRect["top"] - frame["top"],
      "width", windowRect["width"] - frame["width"], "height", windowRect["height"] - frame["height"])
    if (DllCall("MonitorFromRect", "Ptr", windowBuffer, "UInt", 0, "Ptr")) {
      if (this._borders.Count >= this.MAX_REMEMBERED && !this._borders.Has(windowHwnd))
        this._borders.Clear()
      this._borders[windowHwnd] := borders
      return frame
    }
    if (borders["left"] || borders["top"] || borders["width"] || borders["height"])
      return frame
    known := this._borders.Has(windowHwnd) ? this._borders[windowHwnd] : this._isSizable(windowHwnd) ? this.StandardBorders(windowHwnd) : 0
    if (!IsObject(known))
      return frame
    return Map("left", windowRect["left"] - known["left"], "top", windowRect["top"] - known["top"],
      "width", windowRect["width"] - known["width"], "height", windowRect["height"] - known["height"])
  }

  static Forget(windowHwnd) {
    if (this._borders.Has(windowHwnd))
      this._borders.Delete(windowHwnd)
  }

  ; The invisible resize border of a normal sizable window, as window rectangle minus visible frame: size frame + padded border - the visible 1 px border, at the DPI of the window. It is on the left, right and bottom.
  static StandardBorders(windowHwnd) {
    dpi := 0
    try dpi := DllCall("GetDpiForWindow", "Ptr", windowHwnd, "UInt")
    if (!dpi)
      dpi := 96
    try side := DllCall("GetSystemMetricsForDpi", "Int", 32, "UInt", dpi, "Int") + DllCall("GetSystemMetricsForDpi", "Int", 92, "UInt", dpi, "Int") - DllCall("GetSystemMetricsForDpi", "Int", 5, "UInt", dpi, "Int")
    catch
      side := SysGet(32) + SysGet(92) - SysGet(5)
    side := Max(0, side)
    return Map("left", -side, "top", 0, "width", 2 * side, "height", side)
  }

  static _isSizable(windowHwnd) {
    styleCall := A_PtrSize = 8 ? "GetWindowLongPtrW" : "GetWindowLongW"
    return (DllCall(styleCall, "Ptr", windowHwnd, "Int", -16, "Ptr") & this.WS_THICKFRAME) != 0
  }

  static _toMap(rectBuffer) {
    left := NumGet(rectBuffer, 0, "Int"), top := NumGet(rectBuffer, 4, "Int")
    return Map("left", left, "top", top, "width", NumGet(rectBuffer, 8, "Int") - left, "height", NumGet(rectBuffer, 12, "Int") - top)
  }
}
