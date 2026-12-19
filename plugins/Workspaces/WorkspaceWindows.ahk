; The Windows part: lists, hides, shows and focuses windows. Another operating system needs its own class with the same methods.
class WorkspaceWindows {
  ; A hidden window keeps its size and height and goes this far to the right, outside every monitor. The place is known from the number alone, so a window is never lost, also after a crash.
  static AWAY := 20000
  static SKIPPED_CLASSES := Map("Progman", 1, "WorkerW", 1, "Shell_TrayWnd", 1, "Shell_SecondaryTrayWnd", 1, "Button", 1, "Ghost", 1)
  ; NOZORDER | NOACTIVATE | NOOWNERZORDER | NOSENDCHANGING | ASYNCWINDOWPOS: the call never waits for a slow program.
  static MOVE_FLAGS := 0x4614
  static FRAME_CHANGED := 0x20

  ; Outside the monitors Windows does not tell the size of the invisible resize border. Remember it from before.
  _insets := Map()

  ; The windows of programs, the top one first. Frame is the window rectangle.
  List() {
    list := []
    ownProcess := ProcessExist()
    hiddenSetting := A_DetectHiddenWindows
    DetectHiddenWindows(false)
    handles := WinGetList()
    DetectHiddenWindows(hiddenSetting)
    for windowHwnd in handles {
      processId := this.ProcessOf(windowHwnd)
      if (!processId || processId = ownProcess)
        continue
      root := this.RootOf(windowHwnd)
      ; A window without an owner needs a title and no tool style. A dialog always follows its owner.
      if (root = windowHwnd && (DllCall("GetWindowLongW", "Ptr", windowHwnd, "Int", -20) & 0x80 || !DllCall("GetWindowTextLengthW", "Ptr", windowHwnd)))
        continue
      try windowClass := WinGetClass(windowHwnd)
      catch
        continue
      if (WorkspaceWindows.SKIPPED_CLASSES.Has(windowClass))
        continue
      window := this._read(windowHwnd, root)
      if (window.Frame.Width > 0 && window.Frame.Height > 0)
        list.Push(window)
    }
    return list
  }

  Hide(window) {
    this.InsetsOf(window)
    this._move(window.Hwnd, window.Frame, WorkspaceWindows.AWAY)
  }

  ; With async the call returns at once. FRAME_CHANGED: a Chromium window loses its resize border outside the monitors.
  Show(window, async:=true) {
    if (window.Minimized) {
      this._setMinimizedPlace(window)
      return
    }
    this._move(window.Hwnd, window.Frame, 0, WorkspaceWindows.FRAME_CHANGED, async || DllCall("IsHungAppWindow", "Ptr", window.Hwnd))
  }

  Focus(windowHwnd) {
    target := windowHwnd ? windowHwnd : DllCall("FindWindow", "Str", "Progman", "Ptr", 0, "Ptr")
    if (DllCall("IsIconic", "Ptr", target))
      DllCall("ShowWindowAsync", "Ptr", target, "Int", 9)
    DllCall("SetForegroundWindow", "Ptr", target)
    if (this.Foreground() != target && !DllCall("IsHungAppWindow", "Ptr", target))
      try WinActivate(target)
  }

  Foreground() => DllCall("GetForegroundWindow", "Ptr")

  ; The difference between the frame and the part that the user sees (without the invisible resize border).
  InsetsOf(window) {
    if (window.Minimized || window.Away)
      return this._insets.Get(window.Hwnd, {Left: 0, Top: 0, Width: 0, Height: 0})
    rect := Buffer(16, 0)
    outer := this.FrameOf(window.Hwnd)
    inner := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", window.Hwnd, "UInt", 9, "Ptr", rect, "UInt", 16) ? outer : this._frame(rect)
    return this._insets[window.Hwnd] := {Left: inner.Left - outer.Left, Top: inner.Top - outer.Top, Width: inner.Width - outer.Width, Height: inner.Height - outer.Height}
  }

  ; The owner question is cheap. Most windows have no owner and are their own root.
  RootOf(windowHwnd) => DllCall("GetWindow", "Ptr", windowHwnd, "UInt", 4, "Ptr") ? DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", 3, "Ptr") : windowHwnd

  Exists(windowHwnd) => DllCall("IsWindow", "Ptr", windowHwnd)

  IsShown(windowHwnd) => DllCall("IsWindowVisible", "Ptr", windowHwnd) && !DllCall("IsIconic", "Ptr", windowHwnd)

  ; 0 for a closed window.
  ProcessOf(windowHwnd) {
    processId := 0
    DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &processId)
    return processId
  }

  FrameOf(windowHwnd) {
    rect := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", windowHwnd, "Ptr", rect)
    return this._frame(rect)
  }

  ; The rectangle around all monitors.
  Screen() => {Left: SysGet(76), Top: SysGet(77), Width: SysGet(78), Height: SysGet(79)}

  _read(windowHwnd, root) {
    window := {Hwnd: windowHwnd, Root: root, Minimized: !!DllCall("IsIconic", "Ptr", windowHwnd), Maximized: !!DllCall("IsZoomed", "Ptr", windowHwnd), Away: false}
    window.Frame := window.Minimized ? this._frame(this._readPlacement(windowHwnd), 28) : this.FrameOf(windowHwnd)
    if (window.Frame.Left > WorkspaceWindows.AWAY // 2) {
      window.Away := true
      window.Frame.Left -= WorkspaceWindows.AWAY
    }
    return window
  }

  _frame(rect, offset:=0) {
    left := NumGet(rect, offset, "Int"), top := NumGet(rect, offset + 4, "Int")
    return {Left: left, Top: top, Width: NumGet(rect, offset + 8, "Int") - left, Height: NumGet(rect, offset + 12, "Int") - top}
  }

  _move(windowHwnd, frame, shift, moreFlags:=0, async:=true) {
    flags := (WorkspaceWindows.MOVE_FLAGS | moreFlags) & (async ? 0xFFFF : 0xBFFF)
    DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", frame.Left + shift, "Int", frame.Top, "Int", frame.Width, "Int", frame.Height, "UInt", flags)
  }

  _readPlacement(windowHwnd) {
    placement := Buffer(44, 0)
    NumPut("UInt", 44, placement)
    DllCall("GetWindowPlacement", "Ptr", windowHwnd, "Ptr", placement)
    return placement
  }

  ; A window that was minimized while it was away must come back on the screen. It stays minimized.
  _setMinimizedPlace(window) {
    placement := this._readPlacement(window.Hwnd)
    ; Keep "restore to maximized" (2), add "do not wait" (4). Show command 7: minimized, not active.
    NumPut("UInt", NumGet(placement, 4, "UInt") & 2 | 4, "UInt", 7, placement, 4)
    frame := window.Frame
    NumPut("Int", frame.Left, "Int", frame.Top, "Int", frame.Left + frame.Width, "Int", frame.Top + frame.Height, placement, 28)
    DllCall("SetWindowPlacement", "Ptr", window.Hwnd, "Ptr", placement)
  }
}
