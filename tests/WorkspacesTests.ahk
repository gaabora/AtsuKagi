#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\Workspaces\WorkspaceSwitcher.ahk
#Include ..\plugins\Workspaces\WorkspaceWindows.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(WorkspacesTests)
else
  Yunit.Use(YunitWindow).Test(WorkspacesTests)

; A desktop in memory with the methods of WorkspaceWindows.
class FakeWindows {
  __New(handles*) {
    this.All := []
    this.Focused := 0
    for windowHwnd in handles
      this.Open(windowHwnd)
  }

  Open(windowHwnd, root:=0) {
    this.All.InsertAt(1, {Hwnd: windowHwnd, Root: root ? root : windowHwnd, Left: windowHwnd * 10, Minimized: false, Maximized: false, Away: false})
    this.Focused := windowHwnd
  }

  Find(windowHwnd) {
    for window in this.All {
      if (window.Hwnd = windowHwnd)
        return window
    }
    return 0
  }

  Close(windowHwnd) {
    for idx, window in this.All {
      if (window.Hwnd = windowHwnd) {
        this.All.RemoveAt(idx)
        return
      }
    }
  }

  List() {
    list := []
    for window in this.All {
      copy := window.Clone()
      copy.Frame := {Left: window.Left, Top: 0, Width: 100, Height: 100}
      list.Push(copy)
    }
    return list
  }

  Hide(window) => this.Find(window.Hwnd).Away := true

  Show(window, async:=true) {
    target := this.Find(window.Hwnd)
    target.Away := false
    target.Left := window.Frame.Left
  }

  Focus(windowHwnd) => this.Focused := windowHwnd
  Foreground() => this.Focused
  RootOf(windowHwnd) => (window := this.Find(windowHwnd)) ? window.Root : windowHwnd
  IsShown(windowHwnd) => (window := this.Find(windowHwnd)) ? !window.Minimized : false
  Exists(windowHwnd) => !!this.Find(windowHwnd)
  ProcessOf(windowHwnd) => this.Find(windowHwnd) ? 500 : 0

  OnScreen() {
    text := ""
    for window in this.All
      text .= window.Away ? "" : window.Hwnd " "
    return Trim(text)
  }
}

class WorkspacesTests {
  T01_SwitchHidesTheOldWindowsAndBringsThemBack() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    switcher.Switch(3)
    Yunit.Assert(windows.OnScreen() = "" && windows.Focused = 0, "an empty workspace focuses the desktop")
    windows.Open(3)
    switcher.Switch(1)
    Yunit.Assert(windows.OnScreen() = "2 1" && windows.Focused = 2, "the last used window gets the focus")
    switcher.Switch(3)
    Yunit.Assert(windows.OnScreen() = "3", "a window that opened just before a switch belongs to the workspace the user left")
  }

  T02_ADialogFollowsItsOwner() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    windows.Open(2, 1)
    switcher.MoveWindow(1, 5)
    Yunit.Assert(windows.OnScreen() = "" && switcher.Active = 1)
  }

  T03_AMovedWindowKeepsTheNewFrame() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    switcher.MoveWindow(1, 4, {Left: 77, Top: 0, Width: 100, Height: 100})
    Yunit.Assert(windows.OnScreen() = "2")
    switcher.Switch(4)
    Yunit.Assert(windows.OnScreen() = "1" && windows.Find(1).Left = 77)
    switcher.MoveWindow(1, 4, {Left: 33, Top: 0, Width: 100, Height: 100})
    Yunit.Assert(windows.Find(1).Left = 33, "a drag inside the active workspace moves the window at once")
  }

  T04_ATaskbarClickGoesToTheWorkspaceOfTheWindow() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    switcher.Switch(2)
    windows.Open(2)
    switcher.OnForeground(2)
    windows.Focused := 1
    switcher.OnForeground(1)
    Yunit.Assert(switcher.Active = 1 && windows.OnScreen() = "1" && windows.Focused = 1)
  }

  T05_AnOldFocusEventDoesNotJumpBack() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    switcher.Switch(2)
    windows.Open(2)
    switcher.Switch(1)
    switcher.OnForeground(2)
    Yunit.Assert(switcher.Active = 1, "window 2 does not have the focus any more")
  }

  T06_ClosingOrMinimizingAWindowStaysOnTheWorkspace() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    switcher.Switch(2)
    windows.Open(2)
    windows.Open(3)
    switcher.Read()
    switcher.OnForeground(3)
    windows.Close(3)
    windows.Focused := 1
    switcher.OnForeground(1)
    Yunit.Assert(switcher.Active = 2 && windows.Focused = 2, "the next window of the same workspace gets the focus")
    windows.Find(2).Minimized := true
    windows.Focused := 1
    switcher.OnForeground(1)
    Yunit.Assert(switcher.Active = 2 && windows.Focused = 0)
  }

  T07_ARestartKeepsTheWorkspaces() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    switcher.MoveWindow(1, 6)
    next := WorkspaceSwitcher(windows)
    next.Restore(switcher.Serialize())
    next.Arrange()
    Yunit.Assert(windows.OnScreen() = "2")
    next.Switch(6)
    Yunit.Assert(windows.OnScreen() = "1" && windows.Find(1).Left = 10)
    next.ShowAll()
    Yunit.Assert(windows.OnScreen() = "2 1", "an exit brings every window back")
  }

  T08_AWindowWithoutASavedPlaceComesBack() {
    windows := FakeWindows(1)
    windows.Find(1).Away := true
    WorkspaceSwitcher(windows).Arrange()
    Yunit.Assert(windows.OnScreen() = "1", "after a crash nothing stays outside the screen")
  }

  T09_AMinimizedWindowIsChosenInTheOverview() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    switcher.MoveWindow(1, 4)
    windows.Find(1).Minimized := true
    switcher.Switch(4, 1)
    Yunit.Assert(windows.Focused = 1)
  }

  ; A real window, made outside the monitors and never active, so the desktop does not change.
  T10_RealWindowGoesAwayAndReturnsWithTheSameFrame() {
    windows := WorkspaceWindows()
    sample := Gui("+ToolWindow +Resize -DPIScale", "Haribol workspaces test")
    sample.Show("NA x-9000 y50 w300 h200")
    before := windows.FrameOf(sample.Hwnd)
    window := windows._read(sample.Hwnd, sample.Hwnd)
    windows.Hide(window)
    Sleep(30)
    away := windows._read(sample.Hwnd, sample.Hwnd)
    moved := windows.FrameOf(sample.Hwnd)
    windows.Show(window)
    Sleep(30)
    after := windows.FrameOf(sample.Hwnd)
    sample.Destroy()
    Yunit.Assert(moved.Left = before.Left + WorkspaceWindows.AWAY && away.Away && away.Frame.Left = before.Left, "the hidden place is the old place plus AWAY")
    Yunit.Assert(after.Left = before.Left && after.Top = before.Top && after.Width = before.Width && after.Height = before.Height)
  }
}
