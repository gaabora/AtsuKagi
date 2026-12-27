#Include ..\..\includes\WindowLists.ahk
#Include ..\..\lib\WindowLook.ahk
; The Windows part: lists, hides, shows and focuses windows. Another operating system needs its own class with the same methods.
class WorkspaceWindows {
  ; A hidden window keeps its size and height and goes this far to the right, outside every monitor. The place is known from the number alone, so a window is never lost, also after a crash.
  static AWAY := 20000
  ; Ghost: the copy of a hung window that Windows shows.
  static SKIPPED_CLASSES := Map("Button", 1, "Ghost", 1)
  ; NOZORDER | NOACTIVATE | NOOWNERZORDER | NOSENDCHANGING | ASYNCWINDOWPOS: the call never waits for a slow program.
  static MOVE_FLAGS := 0x4614
  static FRAME_CHANGED := 0x20

  ; Outside the monitors Windows does not tell the size of the invisible resize border. Remember it from before.
  _insets := Map()
  ; (rootHwnd) => true for a window that no workspace manages (the window list NotManaged), or 0.
  IsIgnored := 0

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
      if (this.IsLauncher(root) || this.IsIgnored && this.IsIgnored.Call(root))
        continue
      try windowClass := WinGetClass(windowHwnd)
      catch
        continue
      if (WorkspaceWindows.SKIPPED_CLASSES.Has(windowClass) || WindowLists.FitsBuiltIn(windowHwnd))
        continue
      ; The taskbar, Alt+Tab, and a tooltip or thumbnail that the taskbar owns belong to no workspace.
      if (this.IsShell(root))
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

  ; Only the size, while the user drags an edge in the overview. The place follows at the end of the drag.
  Resize(windowHwnd, width, height) => this._move(windowHwnd, {Left: 0, Top: 0, Width: width, Height: height}, 0, 2)

  ; A maximized window must become a normal one before it can get another size. It does not become active.
  Unmaximize(window) {
    DllCall("ShowWindow", "Ptr", window.Hwnd, "Int", 4)
    window.Maximized := false, window.Away := false
    window.Insets := this.InsetsOf(window)
  }

  ; The call waits, because the frame must be right after it. A hidden window comes to the screen.
  SetMaximized(windowHwnd, isMaximized) => DllCall("ShowWindow", "Ptr", windowHwnd, "Int", isMaximized ? 3 : 4)

  ; The smallest frame that the program allows, without the invisible border. A program that does not answer gets the default of Windows.
  MinimumOf(window) {
    ; The default values, because some programs change only the fields that they need.
    info := Buffer(40, 0)
    NumPut("Int", SysGet(34), "Int", SysGet(35), info, 24)
    ; WM_GETMINMAXINFO, SMTO_ABORTIFHUNG.
    DllCall("SendMessageTimeoutW", "Ptr", window.Hwnd, "UInt", 0x24, "Ptr", 0, "Ptr", info, "UInt", 2, "UInt", 50, "Ptr*", 0)
    return {width: Max(80, NumGet(info, 24, "Int") + window.Insets.Width), height: Max(30, NumGet(info, 28, "Int") + window.Insets.Height)}
  }

  ; The part of the monitor without the taskbar.
  WorkAreaAt(pointerX, pointerY) => this._monitorRect(pointerX, pointerY, 20)

  ; Each monitor: its name, its whole rectangle as text (Bounds) and its work area.
  ; Not WindowInfo.Monitors: the workspace state needs the name, the primary mark and the work area as width and height.
  Monitors() {
    monitors := []
    loop MonitorGetCount() {
      MonitorGet(A_Index, &left, &top, &right, &bottom)
      bounds := left "," top "," right "," bottom
      MonitorGetWorkArea(A_Index, &left, &top, &right, &bottom)
      monitors.Push({Name: MonitorGetName(A_Index), Bounds: bounds, Left: left, Top: top, Width: right - left, Height: bottom - top, Primary: A_Index = MonitorGetPrimary()})
    }
    return monitors
  }

  ; A new place and size for a window on the screen.
  Place(windowHwnd, frame) => this._move(windowHwnd, frame, 0)

  ; Maximized or fullscreen: the window fills its monitor.
  IsFull(window) {
    frame := window.Frame, right := frame.Left + frame.Width, bottom := frame.Top + frame.Height
    monitor := this._monitorRect(frame.Left + frame.Width // 2, frame.Top + frame.Height // 2, 4)
    return window.Maximized || (frame.Left <= monitor.left && frame.Top <= monitor.top && right >= monitor.right && bottom >= monitor.bottom)
  }

  ; MONITORINFO has the whole monitor at 4 and the work area at 20.
  _monitorRect(pointerX, pointerY, offset) {
    info := Buffer(40, 0)
    NumPut("UInt", 40, info)
    monitor := DllCall("MonitorFromPoint", "Int64", pointerX & 0xFFFFFFFF | pointerY << 32, "UInt", 2, "Ptr")
    DllCall("GetMonitorInfoW", "Ptr", monitor, "Ptr", info)
    return {left: NumGet(info, offset, "Int"), top: NumGet(info, offset + 4, "Int"), right: NumGet(info, offset + 8, "Int"), bottom: NumGet(info, offset + 12, "Int")}
  }

  ; The icon of the window, else the icon of its class; large: the 48 pixel icon of its program when it has one. 0 when it has none.
  IconOf(windowHwnd, large:=false) => WindowIcons.Of(windowHwnd, large)

  IsPinned(windowHwnd) => !!(DllCall("GetWindowLongW", "Ptr", windowHwnd, "Int", -20) & 8)

  ; Always on top, or not any more. NOSIZE | NOMOVE | NOACTIVATE.
  SetPinned(windowHwnd, isPinned) => DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", isPinned ? -1 : -2, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)

  ; Above the other windows, without a focus change. NOSIZE | NOMOVE | NOACTIVATE, and ASYNCWINDOWPOS unless the order of many calls counts. A program that does not answer is never waited for.
  Raise(windowHwnd, async:=true) => DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", async || DllCall("IsHungAppWindow", "Ptr", windowHwnd) ? 0x4013 : 0x13)

  ; The windows under the windows on top of all, the top one first. Hidden windows too, so a window can go back exactly under the window that was above it.
  ZOrder() {
    order := [], windowHwnd := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
    while (windowHwnd) {
      if (!this.IsPinned(windowHwnd))
        order.Push(windowHwnd)
      ; GW_HWNDNEXT.
      windowHwnd := DllCall("GetWindow", "Ptr", windowHwnd, "UInt", 2, "Ptr")
    }
    return order
  }

  ; Directly under the other window, without a focus change. A program that does not answer is never waited for.
  PutBelow(windowHwnd, aboveHwnd) => DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", aboveHwnd, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", DllCall("IsHungAppWindow", "Ptr", windowHwnd) ? 0x4013 : 0x13)

  ; Without a focus change, so the overview stays active.
  Minimize(windowHwnd) => DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", 7)
  Restore(windowHwnd) => DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", 4)

  ; WM_SYSCOMMAND, SC_CLOSE: as a click on the close button, so the program can ask about unsaved work.
  Close(windowHwnd) => DllCall("PostMessageW", "Ptr", windowHwnd, "UInt", 0x112, "Ptr", 0xF060, "Ptr", 0)

  Foreground() => DllCall("GetForegroundWindow", "Ptr")

  ; A window that covers its whole monitor and is not maximized: a game, a video, a slide show. Not the desktop.
  IsFullScreen(windowHwnd) {
    if (!windowHwnd || DllCall("IsZoomed", "Ptr", windowHwnd))
      return false
    frame := this.FrameOf(windowHwnd)
    monitor := this._monitorRect(frame.Left + frame.Width // 2, frame.Top + frame.Height // 2, 4)
    return frame.Left <= monitor.left && frame.Top <= monitor.top && frame.Left + frame.Width >= monitor.right && frame.Top + frame.Height >= monitor.bottom && !WindowLists.FitsBuiltIn(windowHwnd)
  }

  ; A key of Haribol ran less than a second ago: a window that gets the focus now is a choice of the user. Before the first key the value is empty.
  RecentHotkey() => IsNumber(A_TimeSinceThisHotkey) && A_TimeSinceThisHotkey >= 0 && A_TimeSinceThisHotkey < 1000

  ; The pointer is on a taskbar (also of another monitor) or on the pictures of a group of its buttons: a window that gets the focus now was clicked there.
  PointerOnTaskbar() {
    DllCall("GetCursorPos", "Int64*", &point := 0)
    windowHwnd := DllCall("WindowFromPoint", "Int64", point, "Ptr")
    ; GA_ROOT.
    return !!windowHwnd && WindowLists.FitsBuiltIn(DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", 2, "Ptr"), ["Taskbar"])
  }

  ; The difference between the frame and the part that the user sees (without the invisible resize border).
  InsetsOf(window) {
    if (window.Minimized || window.Away)
      return this._insets.Get(window.Hwnd, {Left: 0, Top: 0, Width: 0, Height: 0})
    outer := this.FrameOf(window.Hwnd)
    visible := WindowInfo.ReadDwmFrame(window.Hwnd)
    inner := IsObject(visible) ? {Left: visible.left, Top: visible.top, Width: visible.right - visible.left, Height: visible.bottom - visible.top} : outer
    return this._insets[window.Hwnd] := {Left: inner.Left - outer.Left, Top: inner.Top - outer.Top, Width: inner.Width - outer.Width, Height: inner.Height - outer.Height}
  }

  ; The owner question is cheap. Most windows have no owner and are their own root.
  RootOf(windowHwnd) => DllCall("GetWindow", "Ptr", windowHwnd, "UInt", 4, "Ptr") ? DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", 3, "Ptr") : windowHwnd

  Exists(windowHwnd) => DllCall("IsWindow", "Ptr", windowHwnd)

  ; The taskbar, the tray, the start menu and Alt+Tab (built-in window lists), with their parts: the Win key gives the focus to the Start button of the taskbar first. They are on all workspaces.
  IsShell(windowHwnd) {
    shellLists := ["Taskbar", "Tray", "StartMenu", "AltTab"]
    return windowHwnd && (WindowLists.FitsBuiltIn(windowHwnd, shellLists) || WindowLists.FitsBuiltIn(this.RootOf(windowHwnd), shellLists))
  }

  ; A window that the program shows and hides itself, such as the box of a launcher (Flow Launcher, 2026-12-26): its owner is a hidden window, so it has no button on the taskbar and follows no window of the user. WS_EX_APPWINDOW would give it a button.
  IsLauncher(root) {
    owner := DllCall("GetWindow", "Ptr", root, "UInt", 4, "Ptr")
    return owner && !DllCall("IsWindowVisible", "Ptr", owner) && !(DllCall("GetWindowLongW", "Ptr", root, "Int", -20) & 0x40000)
  }

  ; A closed tray flyout of Windows is often only cloaked (DWMWA_CLOAKED 14): it still counts as visible, but the user cannot see it.
  IsShown(windowHwnd) {
    return DllCall("IsWindowVisible", "Ptr", windowHwnd) && !DllCall("IsIconic", "Ptr", windowHwnd) && !WindowInfo.IsCloaked(windowHwnd)
  }

  IsMinimized(windowHwnd) => !!DllCall("IsIconic", "Ptr", windowHwnd)

  ; The name of the program file and the window class: they stay the same when the program starts again. Not the path: an update can put the program into a new folder, for example Claude into app-1.2.3. Empty for a closed window.
  AppOf(windowHwnd) {
    try return WinGetProcessName(windowHwnd) "|" WinGetClass(windowHwnd)
    return ""
  }

  ; One line, "" for a closed window.
  TitleOf(windowHwnd) {
    try return RegExReplace(WinGetTitle(windowHwnd), "[\r\n]", " ")
    return ""
  }

  ; 0 for a closed window.
  ProcessOf(windowHwnd) {
    processId := 0
    DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &processId)
    return processId
  }

  ; The processes that started this one, the nearest first. The chain ends at the shell (the explorer.exe of the taskbar) and at Haribol itself, without them: a program from the start menu, the taskbar or the dock was started by no workspace.
  ; It ends also at a parent that ended: Windows can give its number to a newer process, which then started after the child.
  ParentsOf(processId) {
    parents := [], stops := [this.ProcessOf(DllCall("GetShellWindow", "Ptr")), ProcessExist()]
    child := WorkspaceWindows._processInfo(processId)
    while (parents.Length < 10 && child.Parent && child.Parent != stops[1] && child.Parent != stops[2]) {
      parent := WorkspaceWindows._processInfo(child.Parent)
      if (!parent.Start || !child.Start || parent.Start > child.Start)
        break
      parents.Push(child.Parent)
      child := parent
    }
    return parents
  }

  ; The parent number and the creation time (FILETIME) of a process, zeros when it is not readable. One handle, no list of all processes: about 0.1 ms.
  static _processInfo(processId) {
    info := {Parent: 0, Start: 0}
    handle := DllCall("OpenProcess", "UInt", 0x1000, "Int", false, "UInt", processId, "Ptr")
    if (!handle)
      return info
    basic := Buffer(6 * A_PtrSize, 0), times := Buffer(32, 0)
    if (DllCall("ntdll\NtQueryInformationProcess", "Ptr", handle, "Int", 0, "Ptr", basic, "UInt", basic.Size, "Ptr", 0) = 0)
      info.Parent := NumGet(basic, 5 * A_PtrSize, "UPtr")
    if (DllCall("GetProcessTimes", "Ptr", handle, "Ptr", times, "Ptr", times.Ptr + 8, "Ptr", times.Ptr + 16, "Ptr", times.Ptr + 24))
      info.Start := NumGet(times, 0, "Int64")
    DllCall("CloseHandle", "Ptr", handle)
    return info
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
    if (!DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", frame.Left + shift, "Int", frame.Top, "Int", frame.Width, "Int", frame.Height, "UInt", flags) && A_LastError = 5)
      WorkspaceWindows.MoveAsAdmin(windowHwnd, frame.Left + shift "|" frame.Top "|" frame.Width "|" frame.Height "|" flags)
  }

  ; A window of a program that runs as administrator: Windows denies the move (error 5), so AdminMover.ahk moves it. It runs through the scheduled task ADMIN_TASK, which the user makes once with admin rights.
  static ADMIN_TASK := "Haribol admin mover"
  static _adminStartedAt := 0

  static MoveAsAdmin(windowHwnd, placeText) {
    if (!(mover := WorkspaceWindows.StartAdminMover()))
      return
    text := windowHwnd "|" placeText
    data := Buffer(3 * A_PtrSize, 0)
    NumPut("UInt", StrLen(text) * 2, data, A_PtrSize)
    NumPut("Ptr", StrPtr(text), data, 2 * A_PtrSize)
    ; SMTO_ABORTIFHUNG, 500 ms: a hung helper never stops Haribol.
    DllCall("SendMessageTimeoutW", "Ptr", mover, "UInt", 0x4A, "Ptr", 0, "Ptr", data, "UInt", 2, "UInt", 500, "Ptr*", 0)
  }

  ; The window of the running helper, else 0. Then it runs the task, at most every 30 s: the task needs a moment to start, and it can be missing.
  static StartAdminMover() {
    hiddenSetting := A_DetectHiddenWindows
    DetectHiddenWindows(true)
    mover := WinExist("Haribol admin mover ahk_class AutoHotkeyGUI")
    DetectHiddenWindows(hiddenSetting)
    if (!mover && (!WorkspaceWindows._adminStartedAt || A_TickCount - WorkspaceWindows._adminStartedAt > 30000)) {
      WorkspaceWindows._adminStartedAt := A_TickCount
      try Run('schtasks.exe /run /tn "' WorkspaceWindows.ADMIN_TASK '"', , "Hide")
    }
    return mover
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
