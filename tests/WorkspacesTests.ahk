#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\Workspaces\WorkspaceSwitcher.ahk
#Include ..\plugins\Workspaces\WorkspaceWindows.ahk
#Include ..\plugins\Workspaces\WorkspaceDock.ahk
#Include ..\plugins\Workspaces\WorkspaceTray.ahk
#Include ..\lib\WindowShape.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  ; An error in a timer of the dock shows a dialog that nobody closes, so the run stops with a FAIL line instead. The same for a run that does not end.
  OnError((err, *) => (FileAppend("FAIL: WorkspacesTests uncaught error: " err.Message " " err.Stack "`n", "*"), ExitApp(1)))
  SetTimer(() => (FileAppend("FAIL: WorkspacesTests did not end in 120 s`n", "*"), ExitApp(1)), -120000)
  Yunit.Use(YunitStdOut).Test(WorkspacesTests)
  ExitApp()
}
else
  Yunit.Use(YunitWindow).Test(WorkspacesTests)

; A desktop in memory with the methods of WorkspaceWindows.
class FakeWindows {
  __New(handles*) {
    this.All := []
    this.Focused := 0
    this.Screens := [{Name: "One", Bounds: "0,0,2000,1000", Left: 0, Top: 0, Width: 2000, Height: 1000, Primary: true}]
    for windowHwnd in handles
      this.Open(windowHwnd)
  }

  Open(windowHwnd, root:=0, app:="app", processId:=500) {
    this.All.InsertAt(1, {Hwnd: windowHwnd, Root: root ? root : windowHwnd, Left: windowHwnd * 10, Width: 100, Minimized: false, Maximized: false, Away: false, App: app, ProcessId: processId})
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
      copy.Frame := {Left: window.Left, Top: 0, Width: window.Width, Height: 100}
      list.Push(copy)
    }
    return list
  }

  Hide(window) => this.Find(window.Hwnd).Away := true

  Show(window, async:=true) {
    target := this.Find(window.Hwnd)
    target.Away := false
    target.Left := window.Frame.Left, target.Width := window.Frame.Width
  }

  Place(windowHwnd, frame) {
    target := this.Find(windowHwnd)
    target.Left := frame.Left, target.Width := frame.Width
  }

  Monitors() => this.Screens

  Raise(windowHwnd, async:=true) {
    for idx, window in this.All {
      if (window.Hwnd = windowHwnd)
        return this.All.InsertAt(1, this.All.RemoveAt(idx))
    }
  }

  ZOrder() {
    order := []
    for window in this.All
      order.Push(window.Hwnd)
    return order
  }

  PutBelow(windowHwnd, aboveHwnd) {
    moved := 0
    for idx, window in this.All {
      if (window.Hwnd = windowHwnd) {
        moved := this.All.RemoveAt(idx)
        break
      }
    }
    for idx, window in this.All {
      if (window.Hwnd = aboveHwnd)
        return this.All.InsertAt(idx + 1, moved)
    }
  }

  Focus(windowHwnd) => this.Focused := windowHwnd
  Foreground() => this.Focused
  RootOf(windowHwnd) => (window := this.Find(windowHwnd)) ? window.Root : windowHwnd
  IsShown(windowHwnd) => (window := this.Find(windowHwnd)) ? !window.Minimized : false
  ; 900 is the taskbar, 901 a hidden window of Haribol (its tray menu), 902 the switcher of Alt+Tab, 903 the empty ForegroundStaging window of Windows. None is in List().
  IsShell(windowHwnd) => windowHwnd = 900 || windowHwnd = 902 || windowHwnd = 903
  ; 950: the box of a launcher, which the program shows and hides itself.
  IsLauncher(root) => root = 950
  Exists(windowHwnd) => windowHwnd = 900 || !!this.Find(windowHwnd)
  ProcessOf(windowHwnd) => (window := this.Find(windowHwnd)) ? window.ProcessId : 0
  ; process -> the processes that started it, the nearest first, as WorkspaceWindows.ParentsOf gives them.
  Parents := Map()
  ParentsOf(processId) => this.Parents.Get(processId, [])
  AppOf(windowHwnd) => (window := this.Find(windowHwnd)) ? window.App : ""
  TitleOf(windowHwnd) => (window := this.Find(windowHwnd)) && window.HasOwnProp("Title") ? window.Title : ""
  ; For the dock and the requests.
  Hotkey := false
  RecentHotkey() => this.Hotkey
  OnTaskbar := false
  PointerOnTaskbar() => this.OnTaskbar
  IconOf(windowHwnd, large:=false) => 0
  IsFullScreen(windowHwnd) => false
  IsPinned(windowHwnd) => false
  Minimize(windowHwnd) => this.Find(windowHwnd).Minimized := true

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

  T21_MinimizingWithTheTaskbarStaysOnTheWorkspace() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    switcher.Switch(2)
    windows.Open(2)
    switcher.Read()
    switcher.OnForeground(2)
    windows.Focused := 900
    switcher.OnForeground(900)
    windows.Find(2).Minimized := true
    windows.Focused := 1
    switcher.OnForeground(1)
    Yunit.Assert(switcher.Active = 2, "Windows picked window 1 after the minimize")
    windows.Find(2).Minimized := false
    windows.Focused := 2
    switcher.OnForeground(2)
    windows.Focused := 900
    switcher.OnForeground(900)
    windows.Focused := 1
    switcher.OnForeground(1)
    Yunit.Assert(switcher.Active = 1, "a click on the button of window 1 still goes to its workspace")
  }

  T22_TheTrayMenuOfHaribolDoesNotSwitch() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    switcher.Switch(2)
    windows.Open(2)
    switcher.Read()
    switcher.OnForeground(2)
    switcher.OnForeground(900)  ; old events: the menu has the focus now
    switcher.OnForeground(901)
    windows.Focused := 1
    switcher.OnForeground(1)
    Yunit.Assert(switcher.Active = 2 && windows.Focused = 2, "after the menu Windows picked window 1; the focus goes back to the workspace")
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
    Yunit.Assert(windows.OnScreen() = "1 2", "an exit brings every window back, the active workspace in front")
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

  T11_ARestartKeepsNamesAndColors() {
    switcher := WorkspaceSwitcher(FakeWindows())
    switcher.SetLook(3, "Mail | chat", "49A84A")
    switcher.SetLook(4, "", "")
    next := WorkspaceSwitcher(FakeWindows())
    next.Restore(switcher.Serialize())
    Yunit.Assert(next.LookOf(3).Name = "Mail   chat" && next.LookOf(3).Color = "49A84A" && next.LookOf(4).Color = "" && next.LookOf(5).Name = "")
  }

  T19_TwoWorkspacesChangePlaces() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    switcher.MoveWindow(1, 3), switcher.SetLook(3, "Mail", "49A84A")
    switcher.Swap(1, 3)
    Yunit.Assert(switcher.Active = 3 && windows.OnScreen() = "2", "the user stays with the same windows")
    Yunit.Assert(switcher.LookOf(1).Name = "Mail" && switcher.LookOf(3).Name = "")
    switcher.Switch(1)
    Yunit.Assert(windows.OnScreen() = "1")
    switcher.Swap(3, 5)
    Yunit.Assert(switcher.Active = 1 && windows.OnScreen() = "1")
    switcher.Switch(5)
    Yunit.Assert(windows.OnScreen() = "2")
  }

  T20_AMaximizedWindowForgetsItsOldFrame() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    switcher.MoveWindow(1, 3)
    windows.Find(1).Away := false, windows.Find(1).Left := 0
    switcher.Refit(1)
    Yunit.Assert(windows.OnScreen() = "", "it goes away again")
    switcher.Switch(3)
    Yunit.Assert(windows.OnScreen() = "1" && windows.Find(1).Left = 0)
  }

  T23_AWindowOnAllWorkspacesStays() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    switcher.Read()
    switcher.SetEverywhere(1, true)
    switcher.Switch(4)
    Yunit.Assert(windows.OnScreen() = "1", "it stays when the workspace changes")
    windows.Focused := 1
    switcher.OnForeground(1)
    Yunit.Assert(switcher.Active = 4, "its focus does not switch")
    next := WorkspaceSwitcher(windows)
    next.Restore(switcher.Serialize())
    next.Switch(6)
    Yunit.Assert(windows.OnScreen() = "1", "a restart keeps it on all workspaces")
    next.SetEverywhere(1, false)
    next.Switch(2)
    Yunit.Assert(windows.OnScreen() = "", "then it belongs to workspace 6 only")
  }

  T25_AProgramThatStartsAgainGetsItsWorkspacesBack() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    windows.Open(2, 0, "claude.exe|Chrome", 600)
    windows.Open(3, 0, "claude.exe|Chrome", 600)
    switcher.Read()
    switcher.MoveWindow(2, 3)
    switcher.MoveWindow(3, 5)
    windows.Close(2), windows.Close(3)
    switcher.Read()
    saved := switcher.Serialize()
    switcher := WorkspaceSwitcher(windows)
    switcher.Restore(saved)
    windows.Open(4, 0, "claude.exe|Chrome", 700)
    switcher.Read()
    windows.Open(5, 0, "claude.exe|Chrome", 700)
    switcher.Read()
    windows.Open(6, 0, "claude.exe|Chrome", 700)
    switcher.Read()
    Yunit.Assert(switcher.Active = 1 && windows.OnScreen() = "6 5 4 1", "nothing moves before a switch")
    switcher.Switch(3)
    Yunit.Assert(windows.OnScreen() = "4", "the first new window gets the first old workspace, also after a restart of Haribol!")
    switcher.Switch(5)
    Yunit.Assert(windows.OnScreen() = "5", "the second one the second")
    switcher.Switch(1)
    Yunit.Assert(windows.OnScreen() = "6 1", "a third new window is new: it belongs to the active workspace")
    windows.Close(4)
    switcher.Read()
    windows.Open(7, 0, "claude.exe|Chrome", 700)
    windows.Focused := 7
    switcher.OnForeground(7)
    Yunit.Assert(switcher.Active = 1, "a new window of the same process is a new window, also when it gets the focus")
    windows.Close(5), windows.Close(6), windows.Close(7)
    switcher.Read()
    windows.Open(8, 0, "claude.exe|Chrome", 800)
    windows.Focused := 8
    switcher.OnForeground(8)
    Yunit.Assert(switcher.Active = 3 && windows.OnScreen() = "8", "an old window that gets the focus brings the user to its workspace")
  }

  T26_TheTaskbarNeverSwitches() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    ; An old Read gave the taskbar a home through one of its tooltips, on workspace 7.
    switcher.MoveWindow(900, 7)
    switcher.Switch(3)
    windows.Open(2)
    switcher.OnForeground(2)
    windows.Focused := 900
    switcher.OnForeground(900)
    Yunit.Assert(switcher.Active = 3 && windows.OnScreen() = "2", "a right click in the tray gives the focus to the taskbar first")
  }

  T27_AnExitKeepsTheActiveWorkspaceInFront() {
    windows := FakeWindows(1, 2, 3)
    switcher := WorkspaceSwitcher(windows)
    ; Window 3 of workspace 2 is the top one, also while it is hidden.
    switcher.MoveWindow(3, 2)
    windows.Focused := 1
    switcher.ShowAll()
    Yunit.Assert(windows.OnScreen() = "2 1 3", "the windows of the active workspace come above the others in their order")
    Yunit.Assert(windows.Focused = 1, "the last active window keeps the focus")
  }

  T28_AltTabGoesToTheWorkspaceOfTheChosenWindow() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    switcher.MoveWindow(2, 4)
    windows.Focused := 1
    switcher.OnForeground(1)
    ; The switcher of Alt+Tab has the focus while Alt is down, and it is hidden when the chosen window gets the focus. Windows 10 puts ForegroundStaging before and after it.
    for shellHwnd in [903, 902, 903] {
      windows.Focused := shellHwnd
      switcher.OnForeground(shellHwnd)
    }
    windows.Focused := 2
    switcher.OnForeground(2)
    Yunit.Assert(switcher.Active = 4 && windows.Focused = 2 && windows.OnScreen() = "2")
  }

  T29_AfterARebootWindowsGetTheirWorkspacesAndPlacesBack() {
    windows := FakeWindows()
    windows.Open(1, 0, "Code.exe|Chrome", 500), windows.Find(1).Title := "Alpha"
    windows.Open(2, 0, "Code.exe|Chrome", 500), windows.Find(2).Title := "Beta"
    switcher := WorkspaceSwitcher(windows)
    switcher.Read()
    switcher.MoveWindow(1, 3, {Left: 300, Top: 0, Width: 100, Height: 100})
    switcher.MoveWindow(2, 5)
    switcher.Snapshot()
    saved := switcher.Serialize()
    ; New handles and a new process. The windows open in another order.
    rebooted := FakeWindows()
    rebooted.Open(11, 0, "Code.exe|Chrome", 900), rebooted.Find(11).Title := "Beta"
    rebooted.Open(12, 0, "Code.exe|Chrome", 900), rebooted.Find(12).Title := "Alpha"
    next := WorkspaceSwitcher(rebooted)
    next.Restore(saved)
    next.Arrange()
    Yunit.Assert(rebooted.OnScreen() = "", "both belong to other workspaces")
    next.Switch(3)
    Yunit.Assert(rebooted.OnScreen() = "12" && rebooted.Find(12).Left = 300, "the same title wins, and the place comes back")
    next.Switch(5)
    Yunit.Assert(rebooted.OnScreen() = "11")
  }

  T32_NoKeyOfHaribolYetIsNoRecentKey() {
    ; Before the first key A_TimeSinceThisHotkey is empty, and a focus change must not throw.
    Yunit.Assert(WorkspaceWindows().RecentHotkey() = false, "no key yet")
  }

  T37_TheTrayIconDrawsEachWorkspace() {
    for size in [16, 32] {
      loop 8 {
        icon := WorkspaceTray.Draw(A_Index, A_Index = 3 ? "E05A5A" : "", size, A_Index = 5)
        Yunit.Assert(icon, "an icon for workspace " A_Index " at " size " px")
        DllCall("DestroyIcon", "Ptr", icon)
      }
    }
    ; An arrow to workspace 3, at the right: the right half has more of it than the left half.
    icon := WorkspaceTray.Draw(3, "2080DD", 32, false), bitmap := LayeredPaint.IconBitmap(icon), pixels := LayeredPaint.Pixels(bitmap), left := 0, right := 0
    loop 1024 {
      if (NumGet(pixels.Data, A_Index * 4 - 1, "UChar") <= 128)
        continue
      if (Mod(A_Index - 1, 32) < 16)
        left += 1
      else
        right += 1
    }
    DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap), DllCall("DestroyIcon", "Ptr", icon)
    Yunit.Assert(left > 20 && right > left + 20, "the arrow points to the right: " left " and " right " pixels")
    ; The icon is not started, so a refresh draws nothing and asks Explorer nothing.
    tray := WorkspaceTray(WorkspaceSwitcher(FakeWindows(1)))
    tray.Refresh()
    Yunit.Assert(!tray.IsShown, "no icon before Start")
  }

  T42_TheSvgIconsOfTheAssetsCanBeRead() {
    ; Asset() hides an error behind a simple picture, so the files are read here directly.
    tray := SvgPicture(FileRead(A_ScriptDir "\..\assets\workspace-tray-arrow.svg", "UTF-8")), button := SvgPicture(FileRead(A_ScriptDir "\..\assets\workspace-overview-button.svg", "UTF-8"))
    colorsOf := (look) => Format("{:08X} {:08X}", tray._colors(tray._shapes[1], look).Stroke, tray._colors(tray._shapes[2], look).Stroke)
    Yunit.Assert(tray._shapes.Length = 2 && colorsOf({Active: 1, Color: "2080DD", IsLight: true}) = "A1000000 FF2080DD", "the color of the workspace")
    Yunit.Assert(colorsOf({Active: 1, Color: "", IsLight: false}) = "A1000000 FFFFFFFF" && colorsOf({Active: 1, Color: "", IsLight: true}) = "8FFFFFFF FF202020", "without a color: for a dark and a light taskbar")
    ; The background, its rim, eight dots and eight tiles, also the ones that a browser hides.
    Yunit.Assert(button._shapes.Length = 18, "the button has " button._shapes.Length " shapes")
    for body, expected in Map("<text>a</text>", "the element text", '<path d="M0 0A1 1 0 0 0 1 1"/>', "path command A with 7 numbers", '<path fill="red" d="M0 0"/>', "the color red", '<path fill="var(--x)" d="M0 0"/>', "no variable --x") {
      message := ""
      try
        SvgPicture('<svg viewBox="0 0 10 10">' body "</svg>")
      catch as failure
        message := failure.Message
      Yunit.Assert(message = expected, "the error has the name of the problem: " message)
    }
  }

  T36_AProgramOfTheListAllWorkspacesComesBackAndNeverAsks() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    asked := []
    switcher.OnRequest := (windowHwnd, workspace) => asked.Push(windowHwnd)
    switcher.MoveWindow(2, 4)
    Yunit.Assert(windows.OnScreen() = "1", "window 2 is away on workspace 4")
    switcher.IsEverywhere := (windowHwnd) => windowHwnd = 2
    switcher.Arrange()
    Yunit.Assert(InStr(windows.OnScreen(), "2") && switcher.WorkspaceOf(2) = 0, "window 2 is back and on all workspaces")
    windows.Focused := 2
    switcher.OnForeground(2)
    switcher.Switch(6)
    Yunit.Assert(switcher.Active = 6 && asked.Length = 0 && InStr(windows.OnScreen(), "2"), "it never asks and stays on the screen")
    ; A launcher box with an old home from the state file: its focus switches nothing and the home goes.
    switcher.Restore("home|950|1|3|Launcher.exe|Box||||||Box")
    windows.Focused := 950
    switcher.OnForeground(950)
    Yunit.Assert(switcher.Active = 6 && asked.Length = 0 && switcher.WorkspaceOf(950) = -1, "a launcher box switches nothing")
  }

  T30_AWindowThatTakesTheFocusItselfAsksInsteadOfASwitch() {
    windows := FakeWindows(1, 2)
    switcher := WorkspaceSwitcher(windows)
    asked := []
    switcher.OnRequest := (windowHwnd, workspace) => asked.Push(windowHwnd "@" workspace)
    switcher.MoveWindow(2, 4)
    windows.Focused := 1
    switcher.OnForeground(1)
    windows.Focused := 2
    switcher.OnForeground(2)
    Yunit.Assert(switcher.Active = 1 && windows.Focused = 1 && windows.OnScreen() = "1" && asked.Length = 1 && asked[1] = "2@4", "the user stays, window 1 gets the focus back, and the dock asks")
    windows.Hotkey := true
    windows.Focused := 2
    switcher.OnForeground(2)
    Yunit.Assert(switcher.Active = 4 && asked.Length = 1, "a key of Haribol is a choice of the user")
    windows.Hotkey := false
    switcher.Switch(1)
    for shellHwnd in [900, 2] {
      windows.Focused := shellHwnd
      switcher.OnForeground(shellHwnd)
    }
    Yunit.Assert(switcher.Active = 4 && asked.Length = 1, "the taskbar still switches")
    ; Logged 2026-12-25: a click on a button of the taskbar gives the focus straight to the window, without an event of the taskbar.
    switcher.Switch(1)
    windows.Focused := 1
    switcher.OnForeground(1)
    windows.OnTaskbar := true
    windows.Focused := 2
    switcher.OnForeground(2)
    windows.OnTaskbar := false
    Yunit.Assert(switcher.Active = 4 && asked.Length = 1, "a click on the taskbar switches also when the taskbar got no focus")
    ; A program that started again: its new window goes back to workspace 4, but the user stays.
    switcher.Switch(1)
    windows.Open(3, 0, "reaper.exe|REAPER", 600), windows.Find(3).Title := "song.rpp - REAPER"
    switcher.Read()
    switcher.MoveWindow(3, 4)
    switcher.Serialize()
    windows.Close(3)
    switcher.Read()
    windows.Open(5, 0, "reaper.exe|REAPER", 700), windows.Find(5).Title := "song.rpp - REAPER"
    windows.Focused := 5
    switcher.OnForeground(5)
    Yunit.Assert(switcher.Active = 1 && windows.OnScreen() = "1" && asked[asked.Length] = "5@4", "the new window goes away to its old workspace and asks")
  }

  T31_TheDockShowsTheWindowsOfTheWorkspaceAndTheRequests() {
    windows := FakeWindows(1, 2, 3)
    ; Outside the monitors of the test computer.
    windows.Screens := [{Name: "Away", Bounds: "30000,0,32000,1000", Left: 30000, Top: 0, Width: 2000, Height: 1000, Primary: true}]
    switcher := WorkspaceSwitcher(windows)
    switcher.MoveWindow(3, 4)
    dock := WorkspaceDock(switcher, windows)
    opened := []
    dock.OnOpen := (windowHwnd, workspace) => opened.Push(windowHwnd)
    try {
      dock.Start()
      Yunit.Assert(!dock._isShown, "the dock waits at the edge")
      dock.Request(3, 4)
      Yunit.Assert(dock._isShown && dock._rect.Left = 30000 + WorkspaceDock.MARGIN && dock._entries.Length = 4 && dock._entries[1].Overview && dock._startsGroup(2) && !dock._startsGroup(3) && dock._startsGroup(4) && dock._entries[4].Request && dock._newestRequestEntry() = dock._entries[4], "the overview button, two windows and the request, which bounces and has a label, with lines between them: " dock._entries.Length)
      overviews := 0
      dock.OnOverview := () => overviews++
      dock._onClick(dock._entries[1])
      Yunit.Assert(overviews = 1 && !dock._isShown, "the overview button opens the overview")
      dock.Request(3, 4)
      for entry in dock._entries {
        if (entry.Request) {
          dock._onClick(entry)
          break
        }
      }
      Yunit.Assert(opened.Length = 1 && opened[1] = 3 && !dock._requests.Length && !dock._isShown, "a click on the request opens its window")
      switcher.MoveWindow(2, 4)
      dock.Request(3, 4)
      dock.Request(2, 4)
      switcher.Switch(4)
      dock.Refresh()
      Yunit.Assert(!dock._requests.Length, "two requests are done when the user is on their workspace")
    } finally dock.Stop()
  }

  T33_TheCardOfARequestOpensItsWindow() {
    windows := FakeWindows(1, 2)
    windows.Screens := [{Name: "Away", Bounds: "30000,0,32000,1000", Left: 30000, Top: 0, Width: 2000, Height: 1000, Primary: true}]
    switcher := WorkspaceSwitcher(windows)
    switcher.MoveWindow(2, 4)
    dock := WorkspaceDock(switcher, windows)
    opened := []
    dock.OnOpen := (windowHwnd, workspace) => opened.Push(windowHwnd "@" workspace)
    try {
      dock.Start()
      dock.Request(2, 4)
      entry := dock._newestRequestEntry()
      dock._showPreview(entry, true)
      Yunit.Assert(dock._preview.IsAuto && dock._previewEntry = entry, "the request has its card")
      dock._onMouse(0, 0, 0x202, dock._preview.Gui.Hwnd)
      ; Request made this thread critical, and a critical thread starts no timer.
      Critical("Off")
      Sleep(30)
      Yunit.Assert(opened.Length = 1 && opened[1] = "2@4" && !dock._preview, "a click on the card opens the window: " opened.Length)
      ; The dock slides away with its old entries, and the request in them is gone. A frame of the slide must still paint.
      dock._slideMs := 1000, dock._slideStart := Animation.Now(), dock._painted := ""
      dock._frame()
    } finally dock.Stop()
  }

  ; The case of 2026-12-26: a debug run from VS Code (Code.exe, then bun.exe) opened its window on workspace 7, where a window with the same title of an older run had been.
  T38_AWindowStartedByAProgramOfTheActiveWorkspaceStaysThere() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    windows.Open(2, 0, "Code.exe|Chrome_WidgetWin_1", 800), windows.Open(3, 0, "Code.exe|Chrome_WidgetWin_1", 800)
    windows.Open(4, 0, "bun.exe|Window Class", 900), windows.Find(4).Title := "Rachana"
    switcher.Read()
    switcher.MoveWindow(3, 5), switcher.MoveWindow(4, 7)
    windows.Close(4)
    switcher.Read()
    ; VS Code (800) has windows on workspaces 1 and 5. bun.exe 902 started bun.exe 901, which shows the window.
    windows.Parents[901] := [902, 800]
    windows.Open(5, 0, "bun.exe|Window Class", 901), windows.Find(5).Title := "Rachana"
    switcher.Read()
    Yunit.Assert(switcher.WorkspaceOf(5) = 1 && switcher.Active = 1, "the window of the debug run is on the active workspace, not on the workspace of the old run: " switcher.WorkspaceOf(5))
    ; On workspace 3 VS Code has no window: the window goes to a workspace of VS Code and the user stays.
    switcher.Switch(3)
    windows.Parents[903] := [800]
    windows.Open(6, 0, "node.exe|Window", 903)
    switcher.Read()
    Yunit.Assert(switcher.WorkspaceOf(6) = 1 || switcher.WorkspaceOf(6) = 5, "a workspace of VS Code: " switcher.WorkspaceOf(6))
    Yunit.Assert(switcher.Active = 3, "the user stays")
    ; The user moves it: it stays there.
    switcher.MoveWindow(6, 3)
    switcher.Read()
    Yunit.Assert(switcher.WorkspaceOf(6) = 3, "a window that the user moved stays")
  }

  ; A parent that ended, a start from Explorer (both give no parents) and a program with one window: the title decides, a guess without the title only for a restart.
  T39_WithoutAParentTheTitleDecides() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    windows.Open(2, 0, "tool.exe|Window", 800), windows.Find(2).Title := "Tool"
    windows.Open(3, 0, "one.exe|Window", 810), windows.Find(3).Title := "One - a.txt"
    switcher.Read()
    switcher.MoveWindow(2, 4), switcher.MoveWindow(3, 6)
    ; The state file keeps the titles.
    switcher.Serialize()
    windows.Close(2), windows.Close(3)
    switcher.Read()
    windows.Open(4, 0, "tool.exe|Window", 801), windows.Find(4).Title := "Tool"
    switcher.Read()
    Yunit.Assert(switcher.WorkspaceOf(4) = 4, "the same title: the old workspace")
    windows.Open(5, 0, "one.exe|Window", 811), windows.Find(5).Title := "One - b.txt"
    switcher.Read()
    Yunit.Assert(switcher.WorkspaceOf(5) = 1, "another title of a program with one window: the active workspace, not a guess")
    ; From the state file (a reboot) the guess is allowed.
    windows.Close(5)
    switcher.Read()
    saved := switcher.Serialize()
    switcher := WorkspaceSwitcher(windows)
    switcher.Restore(saved)
    windows.Open(6, 0, "one.exe|Window", 812), windows.Find(6).Title := "One"
    switcher.Read()
    Yunit.Assert(switcher.WorkspaceOf(6) = 6, "after a start of Haribol the guess is allowed: " switcher.WorkspaceOf(6))
  }

  ; "Always open on this workspace": a rule of the user wins over the parent and the closed windows. A title that comes later is checked once.
  T41_AWindowRuleDecidesFirst() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    switcher.RuleOf := (windowHwnd, fresh := false) => InStr(windows.TitleOf(windowHwnd), "Mixer") ? 6 : 0
    windows.Open(2, 0, "Code.exe|Chrome_WidgetWin_1", 800)
    switcher.Read()
    windows.Parents[900] := [800]
    windows.Open(3, 0, "bun.exe|Window Class", 900), windows.Find(3).Title := "Mixer"
    switcher.Read()
    Yunit.Assert(switcher.WorkspaceOf(3) = 6 && switcher.Active = 1, "the rule wins over the parent, and the user stays")
    windows.Open(4, 0, "bun.exe|Window Class", 901)
    switcher.Read()
    Yunit.Assert(switcher.WorkspaceOf(4) = 1, "no title yet: no rule")
    windows.Find(4).Title := "Mixer"
    switcher.OnTitleChanged(4)
    Yunit.Assert(switcher.WorkspaceOf(4) = 6, "the new title brings the rule")
    switcher.MoveWindow(4, 2)
    windows.Find(4).Title := "Mixer 2"
    switcher.OnTitleChanged(4)
    Yunit.Assert(switcher.WorkspaceOf(4) = 2, "only once: the user moved it")
  }

  T40_TheParentsOfARealProcess() {
    windows := WorkspaceWindows()
    Yunit.Assert(windows.ParentsOf(0).Length = 0 && windows.ParentsOf(4294967295).Length = 0, "a process that does not exist has no parents")
    for parent in windows.ParentsOf(ProcessExist())
      Yunit.Assert(WorkspaceWindows._processInfo(parent).Start <= WorkspaceWindows._processInfo(ProcessExist()).Start, "each parent started before its child")
  }

  ; The case of 2026-12-26: VS Code started again, its windows came first all with the title "Visual Studio Code", and got the workspaces and places of its old windows in the wrong order.
  T35_WindowsThatGetTheirTitlesLaterGetTheirOwnOldWorkspaces() {
    windows := FakeWindows(1)
    switcher := WorkspaceSwitcher(windows)
    lines := []
    switcher.OnLog := (text) => lines.Push(text)
    for idx, title in ["alpha - a.md", "beta - b.md", "gamma - c.md"] {
      windows.Open(10 + idx, 0, "Code.exe|Chrome_WidgetWin_1", 600)
      windows.Find(10 + idx).Title := title, windows.Find(10 + idx).Left := 100 * idx
    }
    switcher.Snapshot()
    switcher.MoveWindow(11, 2), switcher.MoveWindow(12, 3), switcher.MoveWindow(13, 4)
    ; The state file keeps the titles.
    switcher.Serialize()
    windows.Close(11), windows.Close(12), windows.Close(13)
    switcher.Read()
    for windowHwnd in [21, 22, 23] {
      windows.Open(windowHwnd, 0, "Code.exe|Chrome_WidgetWin_1", 700)
      windows.Find(windowHwnd).Title := "Visual Studio Code"
      switcher.Read()
    }
    Yunit.Assert(switcher.WorkspaceOf(21) = 2 && switcher.WorkspaceOf(23) = 4, "without titles the oldest closed window comes first")
    ; The file of a window can be another one now.
    for windowHwnd, title in Map(21, "gamma - c.md", 22, "alpha - other.md", 23, "beta - b.md") {
      windows.Find(windowHwnd).Title := title
      switcher.OnTitleChanged(windowHwnd)
    }
    Yunit.Assert(switcher.WorkspaceOf(21) = 4 && switcher.WorkspaceOf(22) = 2 && switcher.WorkspaceOf(23) = 3, "each window gets the workspace of its own old title: " switcher.WorkspaceOf(21) switcher.WorkspaceOf(22) switcher.WorkspaceOf(23))
    switcher.Switch(4)
    Yunit.Assert(windows.OnScreen() = "21" && windows.Find(21).Left = 300, "and its place: " windows.Find(21).Left)
    switcher.Switch(2)
    Yunit.Assert(windows.OnScreen() = "22" && windows.Find(22).Left = 100, "also after two changes: " windows.Find(22).Left)
    Yunit.Assert(lines.Length = 7, "one log line for each choice: " lines.Length)
    ; Later titles are files of the user: they move no window.
    windows.Find(22).Title := "beta - b.md"
    switcher.OnTitleChanged(22)
    Yunit.Assert(switcher.WorkspaceOf(22) = 2 && !switcher._guesses.Count, "one correction for each window")
  }

  T34_TheStageViewBringsAWindowForwardAndPutsItBackExactly() {
    windows := FakeWindows(1, 2, 3)
    windows.Screens := [{Name: "Away", Bounds: "30000,0,32000,1000", Left: 30000, Top: 0, Width: 2000, Height: 1000, Primary: true}]
    switcher := WorkspaceSwitcher(windows)
    dock := WorkspaceDock(switcher, windows)
    dock.Settings := {Edge: "left", Size: 40, AutoHide: false, Magnify: 150, Glass: false, OverviewButton: true, View: "Stage", StageSize: 160, StageDelay: 200, DeskColor: "Icon"}
    try {
      dock.Start()
      ; Without auto hide the poll timer shows it; the test does not wait for it.
      dock._show()
      entries := Map()
      for entry in dock._entries
        entries[entry.Hwnd] := entry
      Yunit.Assert(dock._isShown && dock._metrics.Grow = 1 && dock._metrics.PictureAlong = 80 && dock._metrics.PictureAcross = 160 && dock._lengthOf(entries[0]) = 40, "pictures with the shape of the monitor, no magnification: " dock._metrics.PictureAlong)
      Yunit.Assert(windows.OnScreen() = "3 2 1", "the order at the start")
      dock._hoveredSince := A_TickCount
      dock._updatePeek(entries[1])
      Yunit.Assert(windows.OnScreen() = "3 2 1", "nothing before the delay")
      dock._hoveredSince -= 300
      dock._updatePeek(entries[1])
      Yunit.Assert(windows.OnScreen() = "1 3 2", "the window comes forward")
      dock._updatePeek(entries[2])
      Yunit.Assert(windows.OnScreen() = "2 3 1", "the next one comes at once, the first one goes back")
      dock._updatePeek(0)
      Yunit.Assert(windows.OnScreen() = "3 2 1" && !dock._peekHwnd, "the old order when the pointer leaves: " windows.OnScreen())
      dock._updatePeek(entries[1])
      dock._onClick(entries[1])
      Yunit.Assert(windows.OnScreen() = "1 3 2" && windows.Focused = 1 && !dock._peekHwnd, "a click keeps the window in front and gives it the focus")
      dock._updatePeek(entries[2])
      dock._hide()
      Yunit.Assert(windows.OnScreen() = "1 3 2", "the old order when the dock goes: " windows.OnScreen())
      dock._show()
      dock._updatePeek(entries[3])
      windows.Close(3)
      dock._endPeek()
      Yunit.Assert(windows.OnScreen() = "1 2" && !dock._peekHwnd, "a closed window needs nothing")
    } finally dock.Stop()
  }

  T24_EachSetOfMonitorsHasItsLayout() {
    windows := FakeWindows(1, 2)
    windows.Find(1).Left := 1000, windows.Find(1).Width := 1000
    switcher := WorkspaceSwitcher(windows)
    switcher.Relayout()
    switcher.MoveWindow(2, 3)
    switcher.Snapshot()
    ; Windows moves the windows when the monitor gets smaller. The snapshot waits for Relayout.
    windows.Screens := [{Name: "One", Bounds: "0,0,1000,500", Left: 0, Top: 0, Width: 1000, Height: 500, Primary: true}]
    windows.Find(1).Left := 0
    switcher.Snapshot()
    switcher.Relayout()
    Yunit.Assert(windows.Find(1).Left = 500 && windows.Find(1).Width = 500, "the right half stays the right half: " windows.Find(1).Left " " windows.Find(1).Width)
    switcher.Switch(3)
    Yunit.Assert(windows.Find(2).Left = 10 && windows.Find(2).Width = 50, "a hidden window gets the same shares: " windows.Find(2).Left " " windows.Find(2).Width)
    switcher.Switch(1)
    ; On the small monitor the user moves the window. Back on the large one, the old layout returns exactly.
    windows.Find(1).Left := 100
    switcher.Snapshot()
    windows.Screens := [{Name: "One", Bounds: "0,0,2000,1000", Left: 0, Top: 0, Width: 2000, Height: 1000, Primary: true}]
    next := WorkspaceSwitcher(windows)
    next.Restore(switcher.Serialize())
    next.Relayout()
    Yunit.Assert(windows.Find(1).Left = 1000 && windows.Find(1).Width = 1000, "a restart on the large monitor: " windows.Find(1).Left " " windows.Find(1).Width)
    windows.Screens := [{Name: "One", Bounds: "0,0,1000,500", Left: 0, Top: 0, Width: 1000, Height: 500, Primary: true}]
    next.Relayout()
    Yunit.Assert(windows.Find(1).Left = 100, "and the small one keeps its own")
    ; A window from before the layouts, outside the monitor: it comes to the nearest edge.
    windows.Open(3), windows.Find(3).Left := 1300
    fresh := WorkspaceSwitcher(windows)
    fresh.Relayout()
    Yunit.Assert(windows.Find(3).Left = 908, "no window stays outside: " windows.Find(3).Left)
  }

  static AREA := {left: 0, top: 0, right: 1600, bottom: 800}
  static Text(rect) => Round(rect.left) " " Round(rect.top) " " Round(rect.right) " " Round(rect.bottom)

  ; magnet 10, resistance 50, and the minimum 200x100.
  static Resize(rect, frames, pointerX, pointerY, steps*) {
    area := WorkspacesTests.AREA, edges := WindowEdgeSnap.VisibleEdges(frames, area)
    grab := WindowShape.Grab(rect, pointerX, pointerY, area, edges)
    limits := {X: WindowShape.Limits(rect, grab.X, {width: 200, height: 100}, area, []), Y: WindowShape.Limits(rect, grab.Y, {width: 200, height: 100}, area, [])}
    for step in steps
      result := WindowShape.Resize(rect, grab, step[1], step[2], 50, area, edges, {screen: 10, windows: 10}, limits)
    return WorkspacesTests.Text(result.Rect)
  }

  T12_AResizeSnapsAndKeepsTheOtherDirectionUntilItIsMeant() {
    rect := {left: 300, top: 200, right: 700, bottom: 500}
    other := {left: 900, top: 0, right: 1200, bottom: 800}
    Yunit.Assert(WorkspacesTests.Resize(rect, [other], 690, 490, [100, 30]) = "300 200 800 500", "30 px down is not meant")
    Yunit.Assert(WorkspacesTests.Resize(rect, [other], 690, 490, [100, 60]) = "300 200 800 560")
    Yunit.Assert(WorkspacesTests.Resize(rect, [other], 690, 490, [60, 55], [20, 55]) = "300 200 720 555", "an open direction stays open")
    Yunit.Assert(WorkspacesTests.Resize(rect, [other], 690, 490, [194, 0]) = "300 200 900 500", "the window edge at 900 attracts")
    Yunit.Assert(WorkspacesTests.Resize(rect, [other], 310, 210, [-294, 0]) = "0 200 700 500", "the screen edge attracts")
    Yunit.Assert(WorkspacesTests.Resize(rect, [], 310, 210, [350, 0]) = "500 200 700 500", "the minimum size holds and the other edge stays")
    Yunit.Assert(WorkspacesTests.Resize(rect, [], 690, 490, [2000, 0]) = "300 200 1600 500", "the edge stops at the screen")
  }

  T13_TheWholeLineOfAGridMovesWithTheStickyKey() {
    source := {left: 0, top: 0, right: 800, bottom: 400}
    right := {Rect: {left: 800, top: 0, right: 1600, bottom: 400}}
    below := {Rect: {left: 0, top: 400, right: 800, bottom: 800}}
    diagonal := {Rect: {left: 800, top: 400, right: 1600, bottom: 800}}
    behind := {Rect: {left: 0, top: 0, right: 800, bottom: 400}}
    links := WindowShape.Links(source, "right", [behind, diagonal, right, below])
    found := ""
    for link in links {
      link.Minimum := {width: 300, height: 100}
      found .= link.Rect.left "," link.Rect.top ":" link.Edge " "
    }
    Yunit.Assert(links.Length = 3 && InStr(found, "800,400:left") && InStr(found, "800,0:left") && InStr(found, "0,400:right"), found)
    limit := WindowShape.Limits(source, "right", {width: 200, height: 100}, WorkspacesTests.AREA, links)
    Yunit.Assert(limit.from = 300 && limit.to = 1300, "every window of the line keeps its minimum: " limit.from "-" limit.to)
  }

  T14_QuickPositionAndMove() {
    area := WorkspacesTests.AREA
    quick(pointerX, pointerY) => WorkspacesTests.Text(WindowShape.QuickPosition(pointerX, pointerY, area))
    Yunit.Assert(quick(350, 750) = "0 600 800 800", quick(350, 750))
    Yunit.Assert(quick(1599, 399) = "1200 0 1600 800", quick(1599, 399))
    Yunit.Assert(quick(700, 1) = "0 0 1200 200" || quick(790, 1) = "0 0 1600 200", quick(700, 1))
    Yunit.Assert(quick(800, 400) = "528 264 1072 536", quick(800, 400))
    moved := WindowShape.Move({left: 494, top: 100, right: 894, bottom: 400}, area, WindowEdgeSnap.VisibleEdges([{left: 900, top: 0, right: 1200, bottom: 800}], area), {screen: 10, windows: 10})
    Yunit.Assert(WorkspacesTests.Text(moved.Rect) = "500 100 900 400" && moved.SnapX.guide = 900 && !moved.SnapY)
  }

  T15_WindowsMakeRoomForADraggedOne() {
    minimum := {width: 200, height: 100}
    full := {Rect: {left: 0, top: 0, right: 1600, bottom: 800}, Minimum: minimum}
    away := {Rect: {left: 1000, top: 0, right: 1600, bottom: 800}, Minimum: minimum}
    same := {Rect: {left: 0, top: 0, right: 800, bottom: 800}, Minimum: minimum}
    narrow := {Rect: {left: 600, top: 300, right: 900, bottom: 500}, Minimum: minimum}
    moved := WindowShape.MakeRoom({left: 0, top: 0, right: 800, bottom: 800}, [full, away, same, narrow], {left: 800, top: 0, right: 1600, bottom: 800})
    Yunit.Assert(WorkspacesTests.Text(moved[full]) = "800 0 1600 800", "it keeps the free half")
    Yunit.Assert(!moved.Has(away), "a window that is not in the way does not change")
    Yunit.Assert(WorkspacesTests.Text(moved[same]) = "800 0 1600 800", "a fully covered window takes the old place of the dragged one")
    Yunit.Assert(!moved.Has(narrow), "100 px are less than its minimum, and the old place is taken")
    moved := WindowShape.MakeRoom({left: 0, top: 0, right: 800, bottom: 400}, [same])
    Yunit.Assert(WorkspacesTests.Text(moved[same]) = "0 400 800 800")
  }

  T17_TilesFillTheScreen() {
    text(count) {
      line := ""
      for rect in WindowShape.Tile(count, WorkspacesTests.AREA)
        line .= WorkspacesTests.Text(rect) "|"
      return line
    }
    Yunit.Assert(text(1) = "0 0 1600 800|", text(1))
    Yunit.Assert(text(3) = "0 0 800 800|800 0 1600 400|800 400 1600 800|", text(3))
    Yunit.Assert(WindowShape.Tile(7, WorkspacesTests.AREA).Length = 7 && !WindowShape.Tile(0, WorkspacesTests.AREA).Length)
  }

  ; Real windows from here on, made outside the monitors and never active, so the desktop does not change.
  T18_ASmallWindowBehindALargeOneIsFound() {
    screen := {left: 0, top: 0, right: 1000, bottom: 600}
    large := {left: 0, top: 0, right: 1000, bottom: 560}
    Yunit.assert(WindowShape.IsBehind({left: 100, top: 100, right: 400, bottom: 300}, large, screen))
    Yunit.assert(WindowShape.IsBehind({left: -200, top: 100, right: 400, bottom: 300}, large, screen), "Only the part on the screen counts")
    Yunit.assert(!WindowShape.IsBehind({left: 100, top: 100, right: 400, bottom: 580}, large, screen), "A part is free")
    Yunit.assert(!WindowShape.IsBehind({left: 10, top: 0, right: 1000, bottom: 560}, large, screen), "Nearly the same size")
  }

  T16_ARealWindowGivesItsMinimumAndTakesANewSize() {
    windows := WorkspaceWindows()
    sample := Gui("+ToolWindow +Resize -DPIScale +MinSize240x160", "Haribol workspaces test")
    sample.Show("NA x-9000 y50 w300 h200")
    window := windows._read(sample.Hwnd, sample.Hwnd)
    window.Insets := windows.InsetsOf(window)
    minimum := windows.MinimumOf(window)
    windows.Resize(sample.Hwnd, 500, 400)
    Sleep(30)
    resized := windows.FrameOf(sample.Hwnd)
    icon := windows.IconOf(sample.Hwnd)
    sample.Destroy()
    Yunit.Assert(minimum.width >= 240 && minimum.width < 270 && minimum.height >= 160, minimum.width "x" minimum.height)
    Yunit.Assert(resized.Width = 500 && resized.Height = 400 && resized.Left = window.Frame.Left && icon)
  }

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
