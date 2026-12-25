; Read-only window and monitor questions that several plugins ask in the same way.
class WindowInfo {
  static DWMWA_EXTENDED_FRAME_BOUNDS := 9
  static DWMWA_CLOAKED := 14

  ; True when Windows hides the window without the hidden style. A failed read gives false.
  static IsCloaked(windowHwnd) {
    return DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", this.DWMWA_CLOAKED, "UInt*", &cloaked := 0, "UInt", 4, "Int") = 0 && cloaked != 0
  }

  ; The window frame without the invisible resize border, as {left, top, right, bottom}. A failed read gives 0.
  ; For a window outside every monitor Windows gives the larger outer rectangle. Synthetic Workspaces corrects that in WindowFrameReader.ahk.
  static ReadDwmFrame(windowHwnd) {
    rect := Buffer(16, 0)
    if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", this.DWMWA_EXTENDED_FRAME_BOUNDS, "Ptr", rect, "UInt", rect.Size, "Int") != 0)
      return 0
    return {left: NumGet(rect, 0, "Int"), top: NumGet(rect, 4, "Int"), right: NumGet(rect, 8, "Int"), bottom: NumGet(rect, 12, "Int")}
  }

  ; The number of the monitor that has this screen point, also below the taskbar. A point outside every monitor gives 0.
  static MonitorAt(pointX, pointY) {
    Loop MonitorGetCount() {
      MonitorGet(A_Index, &left, &top, &right, &bottom)
      if (pointX >= left && pointX < right && pointY >= top && pointY < bottom)
        return A_Index
    }
    return 0
  }

  ; Each monitor as {index, left, top, right, bottom, workArea}. workArea is {left, top, right, bottom} of the part without the taskbar.
  static Monitors() {
    monitors := []
    Loop MonitorGetCount() {
      MonitorGet(A_Index, &left, &top, &right, &bottom)
      MonitorGetWorkArea(A_Index, &workLeft, &workTop, &workRight, &workBottom)
      monitors.Push({index: A_Index, left: left, top: top, right: right, bottom: bottom, workArea: {left: workLeft, top: workTop, right: workRight, bottom: workBottom}})
    }
    return monitors
  }
}
