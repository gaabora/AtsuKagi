; The dock: a small bar at an edge of the primary monitor with the windows of the active workspace, and the requests of windows of other workspaces that wanted the focus.
; It is a window of Haribol that never takes the focus (WS_EX_NOACTIVATE), so it is in no workspace, and WinDrag and the borders leave it alone (tool window). Windows draws the preview (DWM thumbnail).
; Its only regular work is a look at the pointer (POLL_MS), because Windows has no event for "the pointer rests at the edge". It reads the windows only when it shows itself.
class WorkspaceDock {
  static POLL_MS := 150
  ; The pointer rests this long at the edge before the dock comes, so a quick way to a tab or a menu at the edge does not open it.
  static REVEAL_MS := 300
  static HIDE_MS := 700
  ; A new request opens the dock this long, also without the pointer, and its icon bounces.
  static REQUEST_MS := 4000
  static BOUNCE_MS := 2000
  static BOUNCE := 8
  static REQUEST_COUNT := 5
  ; A window that flashes again and again bounces at most this often.
  static REPEAT_MS := 10000
  static PAD := 6
  static TEXT_WIDTH := 200
  static PREVIEW_WIDTH := 320
  static PREVIEW_HEIGHT := 200

  ; Called with a window and its workspace when the user clicks a request.
  OnOpen := 0
  ; Returns true while the dock must stay away, for example while the overview is open.
  IsBlocked := 0
  Settings := {Edge: "left", Size: 32, AutoHide: true}

  __New(switcher, windows) {
    this._switcher := switcher
    this._windows := windows
    this._gui := 0
    this._rect := 0
    this._mark := 0
    this._isMarkShown := false
    this._preview := 0
    this._previewEntry := 0
    this._items := Map()      ; control -> entry {Hwnd, Workspace, Request, Minimized, Focused, Everywhere, Title}
    this._order := Map()      ; workspace -> windows in the order they came to the dock
    this._requests := []      ; {Hwnd, Workspace, At}, the newest first
    this._bouncing := []      ; {Control, X, Y} of the newest request
    this._bounceAt := 0
    this._key := ""
    this._isShown := false
    this._isMenuOpen := false
    this._edgeSince := 0
    this._awaySince := 0
    this._openUntil := 0
    this._pollTimer := ObjBindMethod(this, "_poll")
    this._bounceTimer := ObjBindMethod(this, "_bounce")
    this._refreshTimer := ObjBindMethod(this, "Refresh")
  }

  Start() {
    this._key := ""
    SetTimer(this._pollTimer, WorkspaceDock.POLL_MS)
    this.Refresh()
  }

  Stop() {
    SetTimer(this._pollTimer, 0)
    SetTimer(this._bounceTimer, 0)
    this._hidePreview()
    if (this._gui)
      this._gui.Destroy()
    if (this._mark)
      this._mark.Destroy()
    this._gui := 0, this._mark := 0, this._rect := 0
    this._isShown := false, this._isMarkShown := false
  }

  ; A window of another workspace wanted the focus. It comes into the dock, and the dock opens for a moment.
  Request(windowHwnd, workspace) {
    Critical
    for idx, request in this._requests {
      if (request.Hwnd = windowHwnd) {
        if (A_TickCount - request.At < WorkspaceDock.REPEAT_MS)
          return
        this._requests.RemoveAt(idx)
        break
      }
    }
    this._requests.InsertAt(1, {Hwnd: windowHwnd, Workspace: workspace, At: A_TickCount})
    if (this._requests.Length > WorkspaceDock.REQUEST_COUNT)
      this._requests.Pop()
    this._openUntil := A_TickCount + WorkspaceDock.REQUEST_MS
    this._bounceAt := A_TickCount
    this.Refresh()
  }

  ; After a switch or a focus change. Reads the windows only when the dock is open.
  Refresh() {
    Critical
    this._dropHandled()
    if ((this._isShown || A_TickCount < this._openUntil) && !this._isBlocked())
      this._show()
    else
      this._hide()
  }

  _isBlocked() => (this.IsBlocked && this.IsBlocked.Call()) || this._windows.IsFullScreen(this._windows.Foreground())

  ; A request is done when the user is on its workspace, or when its window closed.
  _dropHandled() {
    loop this._requests.Length {
      idx := this._requests.Length - A_Index + 1
      workspace := this._switcher.WorkspaceOf(this._requests[idx].Hwnd)
      if (!this._windows.Exists(this._requests[idx].Hwnd) || workspace = 0 || workspace = this._switcher.Active)
        this._requests.RemoveAt(idx)
    }
  }

  _poll() {
    Critical
    if (this._isBlocked()) {
      this._hide()
      return
    }
    CoordMode("Mouse", "Screen")
    MouseGetPos(&pointerX, &pointerY, , &controlHwnd, 2)
    if (!this._isShown) {
      if (!this.Settings.AutoHide || A_TickCount < this._openUntil) {
        this._show()
        return
      }
      this._updateMark()
      if (!this._atEdge(pointerX, pointerY))
        this._edgeSince := 0
      else if (!this._edgeSince)
        this._edgeSince := A_TickCount
      else if (A_TickCount - this._edgeSince >= WorkspaceDock.REVEAL_MS)
        this._show()
      return
    }
    rect := this._rect, margin := 12
    isInside := pointerX >= rect.Left - margin && pointerX < rect.Right + margin && pointerY >= rect.Top - margin && pointerY < rect.Bottom + margin
    this._showPreview(isInside ? controlHwnd : 0)
    if (isInside || !this.Settings.AutoHide || this._isMenuOpen || A_TickCount < this._openUntil)
      this._awaySince := 0
    else if (!this._awaySince)
      this._awaySince := A_TickCount
    else if (A_TickCount - this._awaySince >= WorkspaceDock.HIDE_MS)
      this._hide()
  }

  ; At the edge of the primary monitor, and along the dock when it is known.
  _atEdge(pointerX, pointerY) {
    bounds := StrSplit(this._monitor().Bounds, ",")
    if (pointerX < bounds[1] || pointerX >= bounds[3] || pointerY < bounds[2] || pointerY >= bounds[4])
      return false
    rect := this._rect
    switch this.Settings.Edge {
      case "top": return pointerY <= bounds[2] && (!rect || pointerX >= rect.Left && pointerX < rect.Right)
      case "bottom": return pointerY >= bounds[4] - 1 && (!rect || pointerX >= rect.Left && pointerX < rect.Right)
      case "right": return pointerX >= bounds[3] - 1 && (!rect || pointerY >= rect.Top && pointerY < rect.Bottom)
      default: return pointerX <= bounds[1] && (!rect || pointerY >= rect.Top && pointerY < rect.Bottom)
    }
  }

  _monitor() {
    monitors := this._windows.Monitors()
    for monitor in monitors {
      if (monitor.Primary)
        return monitor
    }
    return monitors[1]
  }

  _show() {
    entries := this._entries()
    key := this.Settings.Edge this.Settings.Size
    for entry in entries
      key .= "|" entry.Hwnd (entry.Request ? "r" : entry.Focused ? "f" : entry.Minimized ? "m" : "")
    if (this._isShown && key = this._key)
      return
    ; The new bar comes before the old one goes, so nothing blinks.
    old := this._gui
    this._hidePreview()
    size := this._build(entries)
    this._key := key
    place := this._placeOf(size.Width, size.Height)
    this._rect := {Left: place.X, Top: place.Y, Right: place.X + size.Width, Bottom: place.Y + size.Height}
    this._gui.Show("NA x" place.X " y" place.Y " w" size.Width " h" size.Height)
    if (old)
      old.Destroy()
    this._isShown := true, this._awaySince := 0
    this._updateMark()
    if (this._bouncing.Length && A_TickCount - this._bounceAt < WorkspaceDock.BOUNCE_MS)
      SetTimer(this._bounceTimer, 30)
  }

  _hide() {
    if (this._isShown) {
      this._hidePreview()
      this._gui.Hide()
      SetTimer(this._bounceTimer, 0)
    }
    this._isShown := false, this._edgeSince := 0, this._awaySince := 0
    this._updateMark()
  }

  ; The windows of the active workspace without their dialogs, in the order they came, then the requests.
  _entries() {
    active := this._switcher.Active, foreground := this._windows.Foreground()
    list := [], shown := Map(), known := Map()
    for window in this._switcher.Read() {
      if (window.Workspace = active && window.Root = window.Hwnd)
        list.Push(window), shown[window.Hwnd] := window
    }
    order := []
    for windowHwnd in this._order.Get(active, []) {
      known[windowHwnd] := true
      if (shown.Has(windowHwnd))
        order.Push(windowHwnd)
    }
    for window in list {
      if (!known.Has(window.Hwnd))
        order.Push(window.Hwnd)
    }
    this._order[active] := order
    entries := []
    for windowHwnd in order {
      window := shown[windowHwnd]
      entries.Push({Hwnd: windowHwnd, Workspace: active, Request: false, Minimized: window.Minimized, Focused: windowHwnd = foreground, Everywhere: window.Everywhere, Title: this._windows.TitleOf(windowHwnd)})
    }
    for request in this._requests
      entries.Push({Hwnd: request.Hwnd, Workspace: request.Workspace, Request: true, Minimized: false, Focused: false, Everywhere: false, Title: this._windows.TitleOf(request.Hwnd)})
    return entries
  }

  ; Makes the bar and returns its size. An icon is the icon of the window, else the first letter of its title. A bar under it: light for the active window, grey for a minimized one.
  _build(entries) {
    size := this.Settings.Size, pad := WorkspaceDock.PAD, bounce := WorkspaceDock.BOUNCE, edge := this.Settings.Edge
    isVertical := edge = "left" || edge = "right"
    textWidth := 0
    for entry in entries
      textWidth := entry.Request ? WorkspaceDock.TEXT_WIDTH : textWidth
    dock := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08000000", "Haribol dock")
    dock.BackColor := "202020"
    dock.SetFont("s9 cE0E0E0", "Segoe UI")
    dock.OnEvent("ContextMenu", ObjBindMethod(this, "_onContextMenu"))
    this._gui := dock, this._items := Map(), this._bouncing := []
    ; The side away from the edge has room for the bounce.
    left := pad + (edge = "right" ? bounce : 0), top := pad + (edge = "bottom" ? bounce : 0)
    x := left, y := top, wasRequest := false
    for entry in entries {
      if (entry.Request && !wasRequest && A_Index > 1) {
        ; A line between the windows and the requests.
        if (isVertical)
          dock.Add("Text", "x" left " y" y " w" (size + 6 + textWidth) " h1 Background555555"), y += pad + 1
        else
          dock.Add("Text", "x" x " y" top " w1 h" size " Background555555"), x += pad + 1
      }
      wasRequest := entry.Request
      position := "x" x " y" y " w" size " h" size
      controls := []
      icon := this._windows.IconOf(entry.Hwnd)
      controls.Push(icon ? dock.Add("Picture", position, "HICON:*" icon) : dock.Add("Text", position " Center 0x200 Background3A3A3A", SubStr(entry.Title, 1, 1)))
      if (entry.Request)
        controls.Push(dock.Add("Text", "x" (x + size + 6) " y" y " w" textWidth " h" size " 0x4200", this._workspaceName(entry.Workspace) ": " entry.Title))
      else if (entry.Focused || entry.Minimized)
        dock.Add("Text", "x" x " y" (y + size + 1) " w" size " h3 Background" (entry.Focused ? "E0E0E0" : "707070"))
      for control in controls {
        control.OnEvent("Click", ObjBindMethod(this, "_onClick", entry))
        this._items[control.Hwnd] := entry
        if (entry.Request && entry.Hwnd = this._requests[1].Hwnd) {
          control.GetPos(&controlX, &controlY)
          this._bouncing.Push({Control: control, X: controlX, Y: controlY})
        }
      }
      if (isVertical)
        y += size + pad + 4
      else
        x += size + pad + (entry.Request ? 6 + textWidth : 0)
    }
    if (!entries.Length) {
      dock.Add("Text", "x" x " y" y " w80 h" size " 0x200", "No windows")
      isVertical ? (y += size + pad + 4) : (x += 80 + pad)
    }
    if (isVertical)
      return {Width: left + size + (textWidth ? 6 + textWidth : 0) + pad + (edge = "left" ? bounce : 0), Height: y}
    return {Width: x, Height: top + size + 4 + pad + (edge = "top" ? bounce : 0)}
  }

  ; In the middle of the edge, inside the work area.
  _placeOf(width, height) {
    monitor := this._monitor()
    switch this.Settings.Edge {
      case "top": return {X: monitor.Left + (monitor.Width - width) // 2, Y: monitor.Top}
      case "bottom": return {X: monitor.Left + (monitor.Width - width) // 2, Y: monitor.Top + monitor.Height - height}
      case "right": return {X: monitor.Left + monitor.Width - width, Y: monitor.Top + (monitor.Height - height) // 2}
      default: return {X: monitor.Left, Y: monitor.Top + (monitor.Height - height) // 2}
    }
  }

  _workspaceName(workspace) {
    look := this._switcher.LookOf(workspace)
    return look.Name != "" ? look.Name : "Workspace " workspace
  }

  ; Three jumps away from the edge, each one lower.
  _bounce() {
    elapsed := A_TickCount - this._bounceAt, edge := this.Settings.Edge
    isDone := !this._isShown || elapsed >= WorkspaceDock.BOUNCE_MS
    offset := isDone ? 0 : Round(Abs(Sin(elapsed * 3 * 3.14159 / WorkspaceDock.BOUNCE_MS)) * WorkspaceDock.BOUNCE * (1 - elapsed / WorkspaceDock.BOUNCE_MS))
    stepX := edge = "left" ? 1 : edge = "right" ? -1 : 0, stepY := edge = "top" ? 1 : edge = "bottom" ? -1 : 0
    for part in this._bouncing
      try part.Control.Move(part.X + stepX * offset, part.Y + stepY * offset)
    if (isDone)
      SetTimer(this._bounceTimer, 0)
  }

  ; A small strip at the edge while requests wait and the dock is away.
  _updateMark() {
    isWanted := this._requests.Length && !this._isShown && !this._isBlocked()
    if (isWanted = this._isMarkShown)
      return
    this._isMarkShown := isWanted
    if (!isWanted) {
      this._mark.Hide()
      return
    }
    if (!this._mark) {
      ; Clicks go through it: WS_EX_LAYERED with WS_EX_TRANSPARENT.
      this._mark := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08080020", "Haribol dock mark")
      this._mark.BackColor := "FFA000"
      DllCall("SetLayeredWindowAttributes", "Ptr", this._mark.Hwnd, "UInt", 0, "UChar", 230, "UInt", 2)
    }
    isVertical := this.Settings.Edge = "left" || this.Settings.Edge = "right"
    width := isVertical ? 3 : 80, height := isVertical ? 80 : 3
    place := this._placeOf(width, height)
    this._mark.Show("NA x" place.X " y" place.Y " w" width " h" height)
  }

  _showPreview(controlHwnd) {
    entry := this._items.Get(controlHwnd, 0)
    if (entry = this._previewEntry)
      return
    this._hidePreview()
    if (!entry)
      return
    width := WorkspaceDock.PREVIEW_WIDTH, inner := width - 16
    preview := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08000000 +Owner" this._gui.Hwnd, "Haribol dock preview")
    preview.BackColor := "202020"
    preview.SetFont("s9 cE0E0E0", "Segoe UI")
    preview.Add("Text", "x8 y6 w" inner " h18 0x4000", (entry.Request ? this._workspaceName(entry.Workspace) ": " : "") this._windows.TitleOf(entry.Hwnd))
    height := 30, thumbnail := 0
    ; Windows has no picture of a minimized window, only a white card.
    if (!entry.Minimized) {
      DllCall("dwmapi\DwmRegisterThumbnail", "Ptr", preview.Hwnd, "Ptr", entry.Hwnd, "Ptr*", &thumbnail := 0)
      DllCall("dwmapi\DwmQueryThumbnailSourceSize", "Ptr", thumbnail, "Int64*", &sourceSize := 0)
      sourceWidth := sourceSize & 0xFFFFFFFF, sourceHeight := sourceSize >> 32
      if (thumbnail && sourceWidth && sourceHeight) {
        pictureHeight := Min(WorkspaceDock.PREVIEW_HEIGHT, Round(inner * sourceHeight / sourceWidth))
        pictureWidth := Round(pictureHeight * sourceWidth / sourceHeight), pictureLeft := 8 + (inner - pictureWidth) // 2
        ; DWM_THUMBNAIL_PROPERTIES, packed. Flags: destination 1, opacity 4, visible 8.
        properties := Buffer(45, 0)
        NumPut("UInt", 13, "Int", pictureLeft, "Int", 30, "Int", pictureLeft + pictureWidth, "Int", 30 + pictureHeight, properties)
        NumPut("UChar", 255, "Int", 1, properties, 36)
        DllCall("dwmapi\DwmUpdateThumbnailProperties", "Ptr", thumbnail, "Ptr", properties)
        height += pictureHeight + 8
      }
    }
    ; Next to the icon, on the side away from the edge, inside the monitor.
    WinGetPos(&controlX, &controlY, &controlWidth, &controlHeight, controlHwnd)
    rect := this._rect, monitor := this._monitor()
    switch this.Settings.Edge {
      case "top": x := controlX + (controlWidth - width) // 2, y := rect.Bottom + 8
      case "bottom": x := controlX + (controlWidth - width) // 2, y := rect.Top - 8 - height
      case "right": x := rect.Left - 8 - width, y := controlY + (controlHeight - height) // 2
      default: x := rect.Right + 8, y := controlY + (controlHeight - height) // 2
    }
    x := Max(monitor.Left, Min(x, monitor.Left + monitor.Width - width)), y := Max(monitor.Top, Min(y, monitor.Top + monitor.Height - height))
    preview.Show("NA x" x " y" y " w" width " h" height)
    this._preview := {Gui: preview, Thumbnail: thumbnail}, this._previewEntry := entry
  }

  _hidePreview() {
    if (this._preview) {
      if (this._preview.Thumbnail)
        DllCall("dwmapi\DwmUnregisterThumbnail", "Ptr", this._preview.Thumbnail)
      this._preview.Gui.Destroy()
    }
    this._preview := 0, this._previewEntry := 0
  }

  ; Like a button of the taskbar: the active window minimizes, another one comes. A request goes to its workspace.
  _onClick(entry, *) {
    if (entry.Request) {
      this._open(entry)
      return
    }
    if (!entry.Minimized && this._windows.Foreground() = entry.Hwnd)
      this._windows.Minimize(entry.Hwnd)
    else
      this._windows.Focus(entry.Hwnd)
    SetTimer(this._refreshTimer, -250)
  }

  _open(entry) {
    this._forget(entry.Hwnd)
    this._hide()
    if (this.OnOpen)
      this.OnOpen.Call(entry.Hwnd, entry.Workspace)
  }

  _forget(windowHwnd) {
    for idx, request in this._requests {
      if (request.Hwnd = windowHwnd)
        return this._requests.RemoveAt(idx)
    }
  }

  ; The commands of the overview menu that make sense without the map.
  _onContextMenu(dock, control, *) {
    entry := control ? this._items.Get(control.Hwnd, 0) : 0
    if (!entry)
      return
    windowHwnd := entry.Hwnd, commands := Menu()
    if (entry.Request) {
      commands.Add("Go to " StrReplace(this._workspaceName(entry.Workspace), "&", "&&"), (*) => this._open(entry))
      commands.Add("Dismiss", (*) => (this._forget(windowHwnd), this.Refresh()))
    } else {
      commands.Add(entry.Minimized ? "Restore" : "Minimize", (*) => entry.Minimized ? this._windows.Restore(windowHwnd) : this._windows.Minimize(windowHwnd))
      commands.Add("Keep on top", (*) => this._windows.SetPinned(windowHwnd, !this._windows.IsPinned(windowHwnd)))
      if (this._windows.IsPinned(windowHwnd))
        commands.Check("Keep on top")
      commands.Add("Show on all workspaces", (*) => this._switcher.SetEverywhere(windowHwnd, !entry.Everywhere))
      if (entry.Everywhere)
        commands.Check("Show on all workspaces")
      targets := Menu()
      loop 8 {
        if (A_Index != this._switcher.Active)
          targets.Add(StrReplace(this._workspaceName(A_Index), "&", "&&"), ((workspace, *) => this._switcher.MoveWindow(windowHwnd, workspace)).Bind(A_Index))
      }
      commands.Add("Move to", targets)
      commands.Add()
      commands.Add("Close", (*) => this._windows.Close(windowHwnd))
    }
    ; A menu needs the focus. Give it back afterwards to the window that had it, when the command left that window on the screen.
    before := this._windows.Foreground()
    this._isMenuOpen := true
    try commands.Show()
    finally this._isMenuOpen := false
    if (this._windows.ProcessOf(this._windows.Foreground()) = ProcessExist() && this._windows.IsShown(before))
      this._windows.Focus(before)
    SetTimer(this._refreshTimer, -250)
  }
}
