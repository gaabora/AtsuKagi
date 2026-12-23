; Read-only window and monitor questions that several plugins ask in the same way.
class WindowInfo {
  static DWMWA_EXTENDED_FRAME_BOUNDS := 9
  static DWMWA_CLOAKED := 14
  ; Named lists of the window classes of Windows itself. A program cannot move or resize these windows well, and they are on all workspaces. Plugins use these lists and keep no own copies.
  static SHELL_CLASSES := Map(
    "Desktop", ["Progman", "WorkerW"],
    "Taskbar", ["Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland", "TaskListThumbnailWnd"],
    ; The classic start menu (DV2ControlHost), and the new start menu and search.
    "StartMenu", ["DV2ControlHost", "Windows.UI.Core.CoreWindow"],
    ; Alt+Tab of Windows 10, Windows 11 and the old one. Before and after it, an empty ForegroundStaging window has the focus for a moment.
    "Switcher", ["MultitaskingViewFrame", "XamlExplorerHostIslandWindow", "TaskSwitcherWnd", "ForegroundStaging"])

  ; True when the class is in one of the named lists. Without names, all lists count.
  static IsShellClass(windowClass, listNames*) {
    if (!listNames.Length)
      listNames := ["Desktop", "Taskbar", "StartMenu", "Switcher"]
    for listName in listNames {
      for shellClass in this.SHELL_CLASSES[listName] {
        if (windowClass = shellClass)
          return true
      }
    }
    return false
  }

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
}
