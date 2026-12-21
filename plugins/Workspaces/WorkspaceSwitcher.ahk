; Which window belongs to which workspace, and the switch itself. No operating system call belongs here: `windows` does that work (WorkspaceWindows.ahk).
class WorkspaceSwitcher {
  ; Directions are bits: up 1, right 2, down 4, left 8. Two of them name a corner.
  static BY_DIRECTION := Map(1, 1, 3, 2, 2, 3, 6, 4, 4, 5, 12, 6, 8, 7, 9, 8)

  __New(windows) {
    this._windows := windows
    this.Active := 1
    this._homes := Map()       ; root window -> workspace, 0 for all workspaces
    this._hidden := Map()      ; window that this class moved away -> the frame to return to
    this._lastFocus := Map()   ; workspace -> window
    this._looks := Map()       ; workspace -> {Name, Color}
    this._foreground := 0
    this._beforeTaskbar := 0  ; the window that had the focus before the taskbar got it
    this.OnChanged := 0
  }

  ; All windows, the top one first, each with its workspace and the frame the user knows. A new window belongs to the active workspace. A window on all workspaces has the active one and Everywhere.
  Read() {
    this._forgetClosed(this._homes)
    this._forgetClosed(this._hidden)
    list := this._windows.List()
    for window in list {
      if (!this._homes.Has(window.Root))
        this._homes[window.Root] := this.Active
      window.Everywhere := !this._homes[window.Root]
      window.Workspace := window.Everywhere ? this.Active : this._homes[window.Root]
      if (this._hidden.Has(window.Hwnd))
        window.Frame := this._hidden[window.Hwnd]
    }
    return list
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
    if (IsObject(frame))
      this._hidden[windowHwnd] := frame
    this._arrange(this.Read())
    this._changed()
  }

  ; On all workspaces, or only on the active one again.
  SetEverywhere(windowHwnd, isEverywhere) {
    this._homes[this._windows.RootOf(windowHwnd)] := isEverywhere ? 0 : this.Active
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
    if (this._windows.IsTaskbar(windowHwnd) && !this._windows.IsTaskbar(previousHwnd))
      this._beforeTaskbar := previousHwnd
    this._foreground := windowHwnd
    ; An old event: something else has the focus now. To follow it would jump back to the old workspace.
    if (this._windows.Foreground() != windowHwnd)
      return
    ; A click on the taskbar gives it the focus first. What counts is the window before it: a click on the button of the active window minimizes it, and Windows then picks the next window itself.
    if (this._windows.IsTaskbar(previousHwnd))
      previousHwnd := this._beforeTaskbar
    workspace := this._homes.Get(this._windows.RootOf(windowHwnd), this.Active)
    if (workspace = this.Active || !workspace)
      return
    ; When a window closes or minimizes, Windows itself picks the next one, also from another workspace. That is not a choice of the user.
    if (previousHwnd && !this._windows.IsShown(previousHwnd)) {
      this._focus(this.Read())
      return
    }
    this.Switch(workspace, windowHwnd)
  }

  ; Bring every window back to the screen, for an exit. The workspaces stay known for the next start.
  ShowAll() {
    for window in this.Read() {
      if (this._hidden.Has(window.Hwnd) || window.Away)
        this._windows.Show(window, false)
    }
    this._hidden := Map()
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
    for windowHwnd, workspace in this._homes {
      if (processId := this._windows.ProcessOf(windowHwnd))
        text .= "home|" windowHwnd "|" processId "|" workspace "`n"
    }
    for windowHwnd, frame in this._hidden {
      if (processId := this._windows.ProcessOf(windowHwnd))
        text .= "hidden|" windowHwnd "|" processId "|" frame.Left "|" frame.Top "|" frame.Width "|" frame.Height "`n"
    }
    return text
  }

  ; A window handle is valid only while the same process owns it.
  Restore(text) {
    loop parse text, "`n", "`r" {
      part := StrSplit(A_LoopField, "|")
      if (part.Length = 2 && part[1] = "active")
        this.Active := Min(8, Max(1, Integer(part[2])))
      else if (part.Length = 4 && part[1] = "look")
        this._looks[Integer(part[2])] := {Name: part[4], Color: part[3]}
      else if (part.Length >= 4 && this._windows.ProcessOf(Integer(part[2])) = Integer(part[3])) {
        if (part[1] = "home")
          this._homes[Integer(part[2])] := Min(8, Max(0, Integer(part[4])))
        else if (part.Length = 7)
          this._hidden[Integer(part[2])] := {Left: Integer(part[4]), Top: Integer(part[5]), Width: Integer(part[6]), Height: Integer(part[7])}
      }
    }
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
