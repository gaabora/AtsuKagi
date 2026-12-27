; Which window belongs to which workspace, and the switch itself. No operating system call belongs here: `windows` does that work (WorkspaceWindows.ahk).
class WorkspaceSwitcher {
  ; Directions are bits: up 1, right 2, down 4, left 8. Two of them name a corner.
  static BY_DIRECTION := Map(1, 1, 3, 2, 2, 3, 6, 4, 4, 5, 12, 6, 8, 7, 9, 8)
  ; How many closed windows keep their workspace for a new start of their program. After a reboot all windows are closed ones.
  static GONE_COUNT := 100
  ; A title that is the same as the old one. Any shared words count less.
  static SAME_TITLE := 1000
  ; How long a guessed old window can still change by a new title of its window.
  static GUESS_MS := 30000

  __New(windows) {
    this._windows := windows
    this.Active := 1
    this._homes := Map()       ; root window -> workspace, 0 for all workspaces
    this._apps := Map()        ; root window -> {App, ProcessId}
    this._restarted := Map()   ; processes that got an old window back: their other windows may get old ones too
    this._gone := []           ; {App, ProcessId, Workspace, Share, Title} of closed windows, the oldest first. Share is the place in the layout of the monitors, or "".
    this._guesses := Map()     ; new root window -> {Gone, At}: the closed window it got without the same title
    this._hidden := Map()      ; window that this class moved away -> the frame to return to
    this._lastFocus := Map()   ; workspace -> window
    this._looks := Map()       ; workspace -> {Name, Color}
    this._layouts := Map()     ; set of monitors -> Map(window -> "monitor|left|top|width|height" in shares of the work area)
    this._monitorsKey := ""    ; the set of monitors of the last snapshot
    this._foreground := 0
    this._beforeShell := 0  ; the window that had the focus before the taskbar or Alt+Tab got it
    this.OnChanged := 0
    ; Called with a window and its workspace when that window took the focus by itself. Without it the user goes to that workspace.
    this.OnRequest := 0
    ; Called with one line of text about a window that got the workspace of a closed window.
    this.OnLog := 0
    ; (windowHwnd) => true for a program that the user wants on all workspaces (the window list AllWorkspaces).
    this.IsEverywhere := 0
    ; (windowHwnd, fresh) => the workspace of a window rule of the user (the lists OnWorkspace1 to 8), or 0. fresh reads the window again after its title changed.
    this.RuleOf := 0
    this._ruleWait := Map()    ; new root window without a rule -> when it came: its title can bring a rule, once
  }

  ; All windows, the top one first, each with its workspace and the frame the user knows. A new window belongs to the active workspace. A window on all workspaces has the active one and Everywhere.
  Read() {
    this._forgetClosedHomes()
    this._forgetClosed(this._hidden)
    this._releaseIgnored()
    list := this._windows.List()
    for window in list {
      if (this.IsEverywhere && this._homes.Get(window.Root, -1) != 0 && this.IsEverywhere.Call(window.Root))
        this._homes[window.Root] := 0
      window.Everywhere := !this._homeOf(window.Root)
      window.Workspace := window.Everywhere ? this.Active : this._homes[window.Root]
      if (this._hidden.Has(window.Hwnd))
        window.Frame := this._hidden[window.Hwnd]
    }
    return list
  }

  ; A window that a new rule of the list NotManaged takes out of the workspaces comes back to the screen when it is away. Without this it stays beyond the screen, because List() no longer gives it.
  _releaseIgnored() {
    if (!this._windows.IsIgnored)
      return
    for windowHwnd, frame in this._hidden.Clone() {
      if (this._windows.IsIgnored.Call(this._windows.RootOf(windowHwnd))) {
        this._hidden.Delete(windowHwnd)
        this._windows.Show({Hwnd: windowHwnd, Frame: frame, Minimized: this._windows.IsMinimized(windowHwnd)})
      }
    }
  }

  Switch(workspace, focusHwnd:=0) {
    this.RememberFocus()
    ; Read before the change: a window that just opened belongs to the workspace that the user leaves.
    list := this.Read()
    this.Active := workspace
    this._arrange(list)
    this._focus(list, focusHwnd ? focusHwnd : this._lastFocus.Get(workspace, 0))
    this._changed()
  }

  ; Give a window (and its dialogs) to a workspace. With a frame, also move it there.
  MoveWindow(windowHwnd, workspace, frame:=0) {
    this._homes[this._windows.RootOf(windowHwnd)] := workspace
    if (this._guesses.Has(root := this._windows.RootOf(windowHwnd)))
      this._guesses.Delete(root)
    if (this._ruleWait.Has(root))
      this._ruleWait.Delete(root)
    if (IsObject(frame))
      this._hidden[windowHwnd] := frame
    this._arrange(this.Read())
    this._changed()
  }

  ; On all workspaces, or only on the active one again.
  SetEverywhere(windowHwnd, isEverywhere) {
    this._homes[this._windows.RootOf(windowHwnd)] := isEverywhere ? 0 : this.Active
    if (this._guesses.Has(root := this._windows.RootOf(windowHwnd)))
      this._guesses.Delete(root)
    this._changed()
  }

  ; A window got another frame from Windows, for example when it was maximized. Forget the old one.
  Refit(windowHwnd) {
    if (this._hidden.Has(windowHwnd))
      this._hidden.Delete(windowHwnd)
    this.Arrange()
  }

  ; Two workspaces change places, with their windows, names and colors. The user stays with the windows of the active one, so no window moves.
  Swap(first, second) {
    this.Read()
    other := Map(first, second, second, first)
    for root, workspace in this._homes.Clone()
      this._homes[root] := other.Get(workspace, workspace)
    look := this.LookOf(first), focus := this.LastFocusOf(first)
    this._looks[first] := this.LookOf(second), this._lastFocus[first] := this.LastFocusOf(second)
    this._looks[second] := look, this._lastFocus[second] := focus
    this.Active := other.Get(this.Active, this.Active)
    this._changed()
  }

  ; The user chose a window with the taskbar or Alt+Tab: go to its workspace.
  OnForeground(windowHwnd) {
    ; Keep the order of the events, also of old ones: the next event must know which window had the focus before it.
    ; Example: after a click in the tray, the hidden window of a tray menu has the focus. When the menu closes, Windows picks the next window itself.
    previousHwnd := this._foreground
    if (this._windows.IsShell(windowHwnd) && !this._windows.IsShell(previousHwnd))
      this._beforeShell := previousHwnd
    this._foreground := windowHwnd
    ; The taskbar and Alt+Tab are on all workspaces, also when an older Read gave the taskbar a home through one of its tooltips.
    if (this._windows.IsShell(windowHwnd))
      return
    ; An old event: something else has the focus now. To follow it would jump back to the old workspace.
    if (this._windows.Foreground() != windowHwnd)
      return
    ; A click on the taskbar, or Alt+Tab, gives it the focus first. What counts is the window before it. After Alt+Tab that window is still shown, so the chosen window switches to its workspace. On the taskbar a click on the button of the active window minimizes it, and Windows then picks the next window itself.
    ; The taskbar, the tray, the start menu, Alt+Tab and a key of Haribol are a choice of the user. A click on a button of the taskbar or on a
    ; picture of its group often gives the taskbar no focus at all (logs, 2026-12-25): then the pointer on the taskbar tells it.
    isChosen := this._windows.IsShell(previousHwnd) || this._windows.RecentHotkey() || this._windows.PointerOnTaskbar()
    if (this._windows.IsShell(previousHwnd))
      previousHwnd := this._beforeShell
    root := this._windows.RootOf(windowHwnd)
    ; A launcher box belongs to no workspace, also when an older version gave it one (Flow Launcher, 2026-12-26).
    if (this._windows.IsLauncher(root)) {
      if (this._homes.Has(root))
        this._homes.Delete(root)
      return
    }
    ; The user chose it: its workspace is no guess any more.
    if (isChosen && this._guesses.Has(root))
      this._guesses.Delete(root)
    if (isChosen && this._ruleWait.Has(root))
      this._ruleWait.Delete(root)
    ; A new window: it can be an old one of a program that started again. Read gives a home only to windows of programs, not to the taskbar.
    isNew := !this._homes.Has(root)
    if (isNew)
      this.Read()
    workspace := this._homes.Get(root, this.Active)
    if (workspace = this.Active || !workspace)
      return
    ; When a window closes or minimizes, Windows itself picks the next one, also from another workspace. That is not a choice of the user.
    if (!isNew && previousHwnd && !this._windows.IsShown(previousHwnd)) {
      this._focus(this.Read())
      return
    }
    ; A window took the focus by itself: a program that started again goes back to its old workspace, or a program wants the user. With OnRequest the user stays, the window goes away, and the dock asks.
    if (this.OnRequest && (isNew || !isChosen)) {
      list := this.Read()
      this._arrange(list)
      this._focus(list, previousHwnd)
      this.OnRequest.Call(windowHwnd, workspace)
      return
    }
    ; Without OnRequest a program that started again, for example from the start menu, brings the user to its old workspace.
    this.Switch(workspace, windowHwnd)
  }

  ; The workspace of a window, 0 for all workspaces, -1 when it is not known.
  WorkspaceOf(windowHwnd) => this._homes.Get(this._windows.RootOf(windowHwnd), -1)

  ; Bring every window back to the screen, for an exit. The workspaces stay known for the next start.
  ; The windows of the active workspace stay above the others in their order, but not always on top, and its last active window keeps the focus.
  ShowAll() {
    this.RememberFocus()
    list := this.Read()
    for window in list {
      if (this._hidden.Has(window.Hwnd) || window.Away)
        this._windows.Show(window, false)
    }
    this._hidden := Map()
    loop list.Length {
      window := list[list.Length - A_Index + 1]
      if (window.Workspace = this.Active || window.Everywhere)
        this._windows.Raise(window.Hwnd, false)
    }
    this._focus(list, this.LastFocusOf(this.Active))
  }

  ; Put every window where its workspace needs it. Also corrects windows that Windows moved, for example after a display change.
  Arrange() => this._arrange(this.Read())

  ; The name and the color (RRGGBB) that the user gave. Both can be empty.
  LookOf(workspace) => this._looks.Get(workspace, {Name: "", Color: ""})

  SetLook(workspace, name, color) {
    this._looks[workspace] := {Name: Trim(RegExReplace(name, "[|\r\n]", " ")), Color: color}
    this._changed()
  }

  Serialize() {
    text := "active|" this.Active "`n"
    for workspace, look in this._looks
      text .= "look|" workspace "|" look.Color "|" look.Name "`n"
    ; A home has the program, the place and the title too: after a reboot every handle is new, and the window gets its workspace and place back through them.
    layout := this._layouts.Get(this._monitorsKey, Map())
    for windowHwnd, workspace in this._homes {
      if (processId := this._windows.ProcessOf(windowHwnd)) {
        app := this._windows.AppOf(windowHwnd), title := this._windows.TitleOf(windowHwnd)
        if (this._apps.Has(windowHwnd))
          this._apps[windowHwnd].Title := title
        text .= "home|" windowHwnd "|" processId "|" workspace "|" (InStr(app, "|") ? app : "|") "|" layout.Get(windowHwnd, "||||") "|" title "`n"
      }
    }
    for windowHwnd, frame in this._hidden {
      if (processId := this._windows.ProcessOf(windowHwnd))
        text .= "hidden|" windowHwnd "|" processId "|" frame.Left "|" frame.Top "|" frame.Width "|" frame.Height "`n"
    }
    for gone in this._gone
      text .= "gone|" gone.Workspace "|" gone.ProcessId "|" gone.App "|" (gone.Share != "" ? gone.Share : "||||") "|" gone.Title "`n"
    text .= "monitors|" this._monitorsKey "`n"
    for key, layout in this._layouts {
      for windowHwnd, share in layout {
        if (processId := this._windows.ProcessOf(windowHwnd))
          text .= "layout|" key "|" windowHwnd "|" processId "|" share "`n"
      }
    }
    return text
  }

  ; Remember where each window is, in shares of the work area of its monitor, for this set of monitors. A minimized or maximized window keeps its last entry.
  ; Not after a change of the monitors: Windows has moved the windows then, and Relayout must first put them back.
  Snapshot() {
    monitors := this._windows.Monitors()
    key := WorkspaceSwitcher.KeyOf(monitors)
    if (this._monitorsKey = "")
      this._monitorsKey := key
    if (key != this._monitorsKey)
      return
    ; Read first: a window that closed takes its place into the list of closed windows.
    list := this.Read()
    for , layout in this._layouts
      this._forgetClosed(layout)
    layout := this._layouts.Has(key) ? this._layouts[key] : this._layouts[key] := Map()
    isChanged := false
    for window in list {
      if (window.Minimized || window.Maximized)
        continue
      share := WorkspaceSwitcher.ShareOf(window.Frame, monitors)
      if (layout.Get(window.Hwnd, "") != share)
        layout[window.Hwnd] := share, isChanged := true
    }
    if (isChanged)
      this._changed()
  }

  ; The monitors changed. A set of monitors that was seen before gets its own layout back. A new set gets the layout of the old one, in the same shares of each monitor.
  ; A window without a layout that is outside every monitor comes back to the nearest edge of one.
  Relayout() {
    monitors := this._windows.Monitors()
    key := WorkspaceSwitcher.KeyOf(monitors)
    isNew := this._monitorsKey != "" && key != this._monitorsKey
    saved := isNew ? this._layouts.Get(key, Map()) : Map(), previous := isNew ? this._layouts.Get(this._monitorsKey, Map()) : Map()
    for window in this.Read() {
      share := saved.Get(window.Hwnd, previous.Get(window.Hwnd, ""))
      if (share = "" && !WorkspaceSwitcher.IsOnMonitor(window.Frame, monitors))
        share := WorkspaceSwitcher.ShareOf(window.Frame, monitors)
      if (share = "" || window.Minimized || window.Maximized)
        continue
      frame := WorkspaceSwitcher.FrameOf(share, monitors)
      if (window.Away || window.Workspace != this.Active)
        this._hidden[window.Hwnd] := frame
      else
        this._windows.Place(window.Hwnd, frame)
      this._changed()
    }
    this._monitorsKey := key
    this.Arrange()
    this.Snapshot()
  }

  static KeyOf(monitors) {
    text := ""
    for monitor in monitors
      text .= monitor.Name "=" monitor.Bounds ";"
    return Sort(RTrim(text, ";"), "D;")
  }

  static IsOnMonitor(frame, monitors) {
    centerX := frame.Left + frame.Width // 2, centerY := frame.Top + frame.Height // 2
    for monitor in monitors {
      if (centerX >= monitor.Left && centerX < monitor.Left + monitor.Width && centerY >= monitor.Top && centerY < monitor.Top + monitor.Height)
        return true
    }
    return false
  }

  ; The monitor with the middle of the frame, else the primary one.
  static MonitorOf(frame, monitors, name:="") {
    found := monitors[1]
    for monitor in monitors {
      if (monitor.Primary)
        found := monitor
    }
    for monitor in monitors {
      if (name != "" ? monitor.Name = name : WorkspaceSwitcher.IsOnMonitor(frame, [monitor]))
        return monitor
    }
    return found
  }

  static ShareOf(frame, monitors) {
    monitor := WorkspaceSwitcher.MonitorOf(frame, monitors)
    return monitor.Name "|" Round((frame.Left - monitor.Left) / monitor.Width, 5) "|" Round((frame.Top - monitor.Top) / monitor.Height, 5) "|" Round(frame.Width / monitor.Width, 5) "|" Round(frame.Height / monitor.Height, 5)
  }

  ; The frame stays inside the work area, except the invisible resize border of Windows (up to 8 px on each side).
  static FrameOf(share, monitors) {
    part := StrSplit(share, "|"), monitor := WorkspaceSwitcher.MonitorOf({Left: 0, Top: 0, Width: 0, Height: 0}, monitors, part[1])
    width := Min(Round(part[4] * monitor.Width), monitor.Width + 16), height := Min(Round(part[5] * monitor.Height), monitor.Height + 16)
    left := Max(monitor.Left - 8, Min(monitor.Left + Round(part[2] * monitor.Width), monitor.Left + monitor.Width - width + 8))
    top := Max(monitor.Top - 8, Min(monitor.Top + Round(part[3] * monitor.Height), monitor.Top + monitor.Height - height + 8))
    return {Left: left, Top: top, Width: width, Height: height}
  }

  ; A window handle is valid only while the same process owns it.
  ; A home of a window that is closed now, for example after a reboot, goes to the list of closed windows, after the older ones there.
  Restore(text) {
    closedHomes := []
    loop parse text, "`n", "`r" {
      part := StrSplit(A_LoopField, "|")
      if (part.Length = 2 && part[1] = "active")
        this.Active := Min(8, Max(1, Integer(part[2])))
      else if (part.Length = 4 && part[1] = "look")
        this._looks[Integer(part[2])] := {Name: part[4], Color: part[3]}
      else if (part.Length >= 5 && part[1] = "gone")
        this._gone.Push(WorkspaceSwitcher._closedWindow(part[2], part[3], part, 4, true))
      else if (part.Length >= 11 && part[1] = "home" && this._windows.ProcessOf(Integer(part[2])) != Integer(part[3]))
        closedHomes.Push(WorkspaceSwitcher._closedWindow(part[4], part[3], part, 5, true))
      else if (part.Length = 2 && part[1] = "monitors")
        this._monitorsKey := part[2]
      else if (part.Length = 9 && part[1] = "layout") {
        if (this._windows.ProcessOf(Integer(part[3])) = Integer(part[4]))
          (this._layouts.Has(part[2]) ? this._layouts[part[2]] : this._layouts[part[2]] := Map())[Integer(part[3])] := part[5] "|" part[6] "|" part[7] "|" part[8] "|" part[9]
      }
      else if (part.Length >= 4 && this._windows.ProcessOf(Integer(part[2])) = Integer(part[3])) {
        if (part[1] = "home")
          this._homes[Integer(part[2])] := Min(8, Max(0, Integer(part[4])))
        else if (part.Length = 7)
          this._hidden[Integer(part[2])] := {Left: Integer(part[4]), Top: Integer(part[5]), Width: Integer(part[6]), Height: Integer(part[7])}
      }
    }
    this._gone.Push(closedHomes*)
    while (this._gone.Length > WorkspaceSwitcher.GONE_COUNT)
      this._gone.RemoveAt(1)
  }

  ; A closed window from a line of the state file: part[first] and part[first + 1] are the program and the class, then five parts of the place, then the title, which can have "|".
  static _closedWindow(workspace, processId, part, first, restored:=false) {
    share := part.Length >= first + 6 && part[first + 2] != "" ? part[first + 2] "|" part[first + 3] "|" part[first + 4] "|" part[first + 5] "|" part[first + 6] : ""
    title := ""
    loop part.Length - first - 6
      title .= (A_Index > 1 ? "|" : "") part[first + 6 + A_Index]
    closed := {Workspace: Min(8, Max(0, Integer(workspace))), ProcessId: Integer(processId), App: part[first] "|" part[first + 1], Share: share, Title: title}
    if (restored)
      closed.Restored := true
    return closed
  }

  _arrange(list) {
    ; First show, then hide: the user never sees an empty desktop between them. The order of the windows does not change, so nothing has to restack them.
    for window in list {
      ; The list can be from before the switch.
      if (window.Everywhere)
        window.Workspace := this.Active
      if (window.Workspace = this.Active && (window.Away || this._hidden.Has(window.Hwnd))) {
        this._windows.Show(window)
        if (this._hidden.Has(window.Hwnd))
          this._hidden.Delete(window.Hwnd)
      }
    }
    for window in list {
      if (window.Workspace != this.Active && !window.Minimized && !(window.Away && this._hidden.Has(window.Hwnd))) {
        this._hidden[window.Hwnd] := window.Frame
        this._windows.Hide(window)
      }
    }
  }

  ; The workspace of a new window, in this order (2026-12-26):
  ; 0. A window rule of the user (RuleOf): the lists OnWorkspace1 to 8. A title that comes later is checked once (OnTitleChanged).
  ; 1. A program started it whose windows are on workspaces (a debug run from VS Code, a script from a terminal): the workspace of that program, see _parentHome.
  ; 2. A closed window of the same program with the same title: its workspace and place. Windows gives the windows of a program that started again new handles.
  ; 3. A closed window of the same program with another title (VS Code first shows "Visual Studio Code"): only when a program with several windows starts again or after a start of Haribol (a reboot). OnTitleChanged can correct the guess.
  ; 4. Else the active workspace.
  _homeOf(root) {
    if (!this._apps.Has(root))
      this._apps[root] := {App: this._windows.AppOf(root), ProcessId: this._windows.ProcessOf(root)}
    if (this._homes.Has(root))
      return this._homes[root]
    app := this._apps[root], title := this._windows.TitleOf(root)
    if (this.RuleOf && (ruled := this.RuleOf.Call(root))) {
      this._log("Window " root " (" app.App ", '" title "') is on workspace " ruled ": a window rule of the user")
      return this._homes[root] := ruled
    }
    if (this.RuleOf) {
      ; Most windows never change their title in time: forget them in bulk.
      if (this._ruleWait.Count > 200)
        this._ruleWait := Map()
      this._ruleWait[root] := A_TickCount
    }
    if (parent := this._parentHome(app.ProcessId)) {
      this._log("Window " root " (" app.App ", '" title "') is on workspace " parent ": the program that started it is there")
      return this._homes[root] := parent
    }
    ; A new window of the same process is a new window of the user, not an old one again. The most similar title wins, else the oldest: a program such as VS Code has many windows of one class.
    found := 0, best := -1
    for idx, gone in this._gone {
      if (gone.App != "" && gone.App = app.App && gone.ProcessId != app.ProcessId && (score := WorkspaceSwitcher.TitleScore(title, gone.Title)) > best)
        found := idx, best := score
    }
    if (found && best < WorkspaceSwitcher.SAME_TITLE && !this._isRestart(this._gone[found], app.ProcessId))
      found := 0
    if (!found)
      return this._homes[root] := this.Active
    gone := this._gone.RemoveAt(found)
    this._restarted[app.ProcessId] := true
    this._homes[root] := gone.Workspace
    this._placeAt(root, gone)
    if (best < WorkspaceSwitcher.SAME_TITLE)
      this._guesses[root] := {Gone: gone, At: A_TickCount, Title: title}
    this._log("Window " root " (" app.App ", '" title "') took workspace " gone.Workspace " of the closed window '" gone.Title "'" (best < WorkspaceSwitcher.SAME_TITLE ? ", a guess" : ""))
    this._changed()
    return gone.Workspace
  }

  ; A guess by the program alone is for a restart: the closed window came from the state file (a start of Haribol, a reboot), its process had more windows, or the new process already got an old window back.
  _isRestart(gone, processId) {
    if (gone.HasOwnProp("Restored") || this._restarted.Has(processId))
      return true
    count := 0
    for other in this._gone {
      if (other.App = gone.App && other.ProcessId = gone.ProcessId)
        count++
    }
    return count > 1
  }

  ; The workspace of the nearest parent process that has windows on workspaces, or 0. The active workspace when it has a window of that process (one VS Code process has the windows of all workspaces), else a workspace where a window of it had the focus last, else any of its workspaces.
  ; A window on another workspace makes the new window a request in the dock (OnFocused), so the user stays where they are.
  _parentHome(processId) {
    for parent in this._windows.ParentsOf(processId) {
      homes := []
      for other, home in this._homes {
        if (this._windows.ProcessOf(other) != parent)
          continue
        if (home = this.Active || !home)
          return this.Active
        homes.Push(home)
      }
      for home in homes {
        if (this._lastFocus.Has(home) && this._windows.ProcessOf(this._lastFocus[home]) = parent)
          return home
      }
      if (homes.Length)
        return homes[1]
    }
    return 0
  }

  ; Its old place. On another workspace the window gets it when that workspace is shown.
  _placeAt(root, gone) {
    if (gone.Share = "")
      return
    frame := WorkspaceSwitcher.FrameOf(gone.Share, this._windows.Monitors())
    if ((gone.Workspace = this.Active || !gone.Workspace) && !this._hidden.Has(root))
      this._windows.Place(root, frame)
    else
      this._hidden[root] := frame
  }

  ; The title of a window changed. A window with a guessed old window gets the closed window with the most similar title, also one that another guessed window has: then the two change.
  ; Only once, at the first new title, in GUESS_MS after it appeared, and only until the user chose it: later titles are files and pages of the user.
  OnTitleChanged(windowHwnd) {
    root := this._windows.RootOf(windowHwnd)
    ; A rule by the title: the window opened before its program gave it the title.
    if (this._ruleWait.Has(root)) {
      came := this._ruleWait.Delete(root)
      if (A_TickCount - came <= WorkspaceSwitcher.GUESS_MS && this._windows.Exists(root) && (ruled := this.RuleOf.Call(root, true)) && ruled != this._homes.Get(root, ruled)) {
        this._log("Window " root " ('" this._windows.TitleOf(root) "') goes to workspace " ruled ": a window rule fits its new title")
        this.MoveWindow(root, ruled)
        this._changed()
        return
      }
    }
    if (!this._guesses.Has(root))
      return
    guess := this._guesses[root]
    if (A_TickCount - guess.At > WorkspaceSwitcher.GUESS_MS || !this._windows.Exists(root)) {
      this._guesses.Delete(root)
      return
    }
    title := this._windows.TitleOf(root), app := this._apps[root]
    if (title == guess.Title)
      return
    own := WorkspaceSwitcher.TitleScore(title, guess.Gone.Title)
    bestGain := 0, bestIdx := 0, bestOther := 0
    for idx, gone in this._gone {
      if (gone.App = app.App && gone.ProcessId != app.ProcessId && (gain := WorkspaceSwitcher.TitleScore(title, gone.Title) - own) > bestGain)
        bestGain := gain, bestIdx := idx, bestOther := 0
    }
    for other, otherGuess in this._guesses {
      if (other = root || this._apps.Get(other, {App: ""}).App != app.App || !this._windows.Exists(other))
        continue
      otherTitle := this._windows.TitleOf(other)
      gain := WorkspaceSwitcher.TitleScore(title, otherGuess.Gone.Title) + WorkspaceSwitcher.TitleScore(otherTitle, guess.Gone.Title) - own - WorkspaceSwitcher.TitleScore(otherTitle, otherGuess.Gone.Title)
      if (gain > bestGain)
        bestGain := gain, bestIdx := 0, bestOther := other
    }
    if (bestOther) {
      taken := this._guesses[bestOther].Gone
      this._give(bestOther, guess.Gone)
      this._give(root, taken)
    } else if (bestIdx) {
      taken := this._gone.RemoveAt(bestIdx)
      this._gone.Push(guess.Gone)
      this._give(root, taken)
    }
    this._guesses.Delete(root)
    if (bestGain)
      this._arrange(this.Read()), this._changed()
  }

  _give(root, gone) {
    this._guesses[root].Gone := gone
    this._homes[root] := gone.Workspace
    this._placeAt(root, gone)
    this._log("Window " root " ('" this._windows.TitleOf(root) "') now has workspace " gone.Workspace " of the closed window '" gone.Title "'")
  }

  ; How similar two titles are: SAME_TITLE for the same title, else the number of words they share. VS Code shows the folder and the file, and the file can change.
  static TitleScore(title, oldTitle) {
    if (title = "" || oldTitle = "")
      return 0
    if (title == oldTitle)
      return WorkspaceSwitcher.SAME_TITLE
    words := Map(), score := 0, position := 1
    words.CaseSense := false
    while (position := RegExMatch(oldTitle, "(*UCP)[\w.!]{2,}", &match, position))
      words[match[0]] := true, position += match.Len
    position := 1
    while (position := RegExMatch(title, "(*UCP)[\w.!]{2,}", &match, position)) {
      if (words.Has(match[0]))
        score += 1, words.Delete(match[0])
      position += match.Len
    }
    return score
  }

  _log(text) {
    if (this.OnLog)
      this.OnLog.Call(text)
  }

  _forgetClosedHomes() {
    closed := []
    for root, workspace in this._homes {
      if (!this._windows.Exists(root))
        closed.Push(root)
    }
    for root in closed {
      if (this._apps.Has(root)) {
        app := this._apps[root]
        this._gone.Push({App: app.App, ProcessId: app.ProcessId, Workspace: this._homes[root], Share: this._layouts.Get(this._monitorsKey, Map()).Get(root, ""), Title: app.HasOwnProp("Title") ? app.Title : ""})
        if (this._gone.Length > WorkspaceSwitcher.GONE_COUNT)
          this._gone.RemoveAt(1)
        this._apps.Delete(root)
      }
      this._homes.Delete(root)
      if (this._guesses.Has(root))
        this._guesses.Delete(root)
    }
    if (closed.Length)
      this._changed()
  }

  ; Windows can use the handle of a closed window again for a new one.
  _forgetClosed(entries) {
    closed := []
    for windowHwnd, value in entries {
      if (!this._windows.Exists(windowHwnd))
        closed.Push(windowHwnd)
    }
    for windowHwnd in closed
      entries.Delete(windowHwnd)
  }

  ; The window that was active when the user left the workspace, 0 when not known.
  LastFocusOf(workspace) => this._lastFocus.Get(workspace, 0)

  RememberFocus() {
    windowHwnd := this._windows.Foreground()
    if (this._homes.Get(this._windows.RootOf(windowHwnd), -1) = this.Active)
      this._lastFocus[this.Active] := windowHwnd
  }

  ; The wanted window when it is on the active workspace, else the top one. 0 is the desktop: keys must not go to a window that the user cannot see.
  _focus(list, wantedHwnd:=0) {
    targetHwnd := 0
    for window in list {
      if (window.Workspace != this.Active)
        continue
      if (window.Hwnd = wantedHwnd) {
        targetHwnd := wantedHwnd
        break
      }
      if (!targetHwnd && !window.Minimized)
        targetHwnd := window.Hwnd
    }
    this._foreground := targetHwnd
    this._windows.Focus(targetHwnd)
  }

  _changed() {
    if (this.OnChanged)
      this.OnChanged.Call()
  }
}
