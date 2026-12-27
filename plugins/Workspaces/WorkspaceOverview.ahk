#Include ..\..\lib\WindowThumbnail.ahk

; The map of the eight workspaces. Windows itself draws the live pictures of the windows (DWM thumbnails), so there is no capture and no image cache. A web page above them shows names, icons and menus (WorkspaceView.ahk).
; The map is one big plane: each workspace is a full-size screen on it. A camera looks at the plane. Open and close only move the camera, so the end of a zoom is exactly the real desktop.
class WorkspaceOverview {
  static CELLS := [[1, 0], [2, 0], [2, 1], [2, 2], [1, 2], [0, 2], [0, 1], [0, 0]]
  ; Between the workspaces and at the screen edges, in pixels of the page (96 DPI), when the settings have none (OverviewGap). The upright toolbar at the left of a workspace (32 px, `workspaceToolsWidth` in ui/src/model.ts) fits there with 4 px on each side.
  static GAP := 40
  ; The strip of the quick panel without a dock, in pixels of the page: the dock margin and a panel of 40 px icons.
  static QUICK_ROOM := 60
  ; The frame of a window is inside its rectangle, so its picture is smaller by this much. `frameWidth` in ui/src/model.ts must be the same.
  static FRAME := 4
  static DRAG_START := 6
  ; While the user drags an edge, the real window gets its new size this often.
  static RESIZE_MS := 40
  ; A program needs some time to close or minimize its window.
  static REFRESH_MS := 250
  static BUTTONS := ["LButton", "MButton", "RButton"]

  IsOpen := false
  AnimationMs := 150
  ; Called with a direction bit for each direction key.
  OnDirection := 0
  ; Returns {Screen, Windows, Resistance, QuickKey, StickyKey, Color} of WinDrag and {Middle, ShiftMiddle, Outline, Buttons, Options}.
  ReadSettings := 0
  ; Called with a plugin, a key and the new value when the user changes a setting in the middle of the map.
  OnSetting := 0
  ; Called when the user wants the settings window.
  OnAllSettings := 0
  ; (windowHwnd) puts the program of the window on all workspaces, or takes it off. IsProgramEverywhere(windowHwnd) tells which it is.
  OnProgramEverywhere := 0
  IsProgramEverywhere := 0
  ; (windowHwnd) puts the program of the window into the window rule of its workspace, or takes it out. ProgramWorkspaceOf(windowHwnd) gives the workspace of its rule, or 0.
  OnProgramWorkspace := 0
  ProgramWorkspaceOf := 0
  ; The items of the quick panel (WorkspaceQuick), or 0.
  Quick := 0
  ; The card "Make a rule": RuleWindows(windowHwnd) gives the windows that appeared lately, the given one first ({id, time, program, className, title, open}). RulePreview(entryText) gives {matches, problem}. RuleSave(json of {entry, action, workspace}) saves the rule and gives "" or why not.
  RuleWindows := 0
  RulePreview := 0
  RuleSave := 0
  _rule := 0

  __New(switcher, windows) {
    this._switcher := switcher
    this._windows := windows
    this._items := []
    this._drag := 0
    this._sprites := 0
    this._lift := 0
    this._busy := false
    this._gui := 0
    this._view := 0
    this._isPreparing := false
    this._refreshTimer := ObjBindMethod(this, "_refresh")
    ; Across and between the rows. Open reads them from the settings.
    this._gapX := WorkspaceOverview.GAP, this._gapY := WorkspaceOverview.GAP
    this._room := {left: 0, top: 0, right: 0, bottom: 0}, this._quickRect := 0
    DllCall("LoadLibrary", "Str", "dwmapi.dll")
    OnError(ObjBindMethod(this, "_onError"), -1)
  }

  ; The map is above all windows. An error window would be below it and stop the script, so nothing could close the map. Take the map away first; then the handler of AKApp writes the error down and shows it.
  _onError(thrown, *) {
    if (!this._gui)
      return 0
    try this._destroy()
    this._busy := false
    return 0
  }

  ; Start the page before the first open, because it takes about 0.6 s.
  ; The start waits for messages, so the timer of Prepare and a key of Open can run in it. Without the flag both make a page, and the one that the overview forgets stays on the screen.
  Prepare() {
    if (this._view || this._isPreparing)
      return
    this._isPreparing := true
    try this._view := WorkspaceView(ObjBindMethod(this, "_onPageMessage"))
    finally this._isPreparing := false
  }

  Open() {
    ; The page is not ready yet: a second start now would make a second page.
    if (this.IsOpen || this._busy || this._isPreparing)
      return
    this._busy := true
    try {
      this._switcher.RememberFocus()
      this._screen := this._windows.Screen()
      this._settings := this.ReadSettings.Call()
      this._readGaps()
      this._gui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale", "Haribol workspaces")
      this._gui.BackColor := "000000"
      this._loadItems()
      this._draw(this._cameraOf(this._switcher.Active))
      this._gui.Show("NA x" this._screen.Left " y" this._screen.Top " w" this._screen.Width " h" this._screen.Height)
      this.Prepare()
      this._view.Show(this._screen)
      this._takeFocus()
      this.IsOpen := true
      ; The page places the labels while the map still zooms.
      this._postState()
      this._animate(this._cameraOf(this._switcher.Active), this._mapCamera())
      this._view.Post("show")
    } catch Error as openError {
      this._destroy()
      throw openError
    } finally this._busy := false
    this._postIcons()
  }

  ; The card "Make a rule" in the middle of the map, for a window or for the window under the pointer. It opens the overview first.
  OpenRule(windowHwnd) {
    if (!this.RuleWindows)
      return
    this._rule := Map("recent", this.RuleWindows.Call(windowHwnd), "pick", windowHwnd, "matches", [], "problem", "")
    ; The first state of the page has the card.
    if (this.IsOpen)
      this._postState()
    else
      this.Open()
  }

  ; Close, and go to a workspace when one is given. The windows move behind the map while it zooms. With isFocusKept the window that has the focus keeps it.
  Close(workspace:=0, windowHwnd:=0, isFocusKept:=false) {
    if (!this.IsOpen || this._busy)
      return
    this._rule := 0
    this._busy := true
    try {
      this._drag := 0
      if (item := this._itemOf(windowHwnd))
        item.DeleteProp("Covered")
      this._view.Post("hide")
      if (isFocusKept)
        this._switcher.Arrange()
      else
        this._switcher.Switch(workspace ? workspace : this._switcher.Active, windowHwnd)
      this._animate(this._mapCamera(), this._cameraOf(this._switcher.Active))
    } finally {
      this._destroy()
      this._busy := false
    }
  }

  ; One gap in all directions. The toolbar of a workspace lies in it, so nothing moves when it comes. The dock above the map (DockRoom: {Edge, Size}) takes its room at its edge, so the map moves away from it.
  _readGaps() {
    gap := this._settings.HasOwnProp("Gap") ? this._settings.Gap : WorkspaceOverview.GAP
    this._gapX := this._gapY := Round(gap * A_ScreenDPI / 96)
    this._room := {left: 0, top: 0, right: 0, bottom: 0}, this._quickRect := 0
    dock := this._settings.HasOwnProp("DockRoom") ? this._settings.DockRoom : 0
    if (dock)
      this._room.%dock.Edge% := dock.Size
    ; The quick panel is a strip as wide as the dock at the other side (at the right when the dock is at the top or the bottom). Auto: only when the map leaves that much room anyway, so the workspaces do not get smaller.
    mode := this._settings.HasOwnProp("QuickPanel") ? this._settings.QuickPanel : "off"
    if (!this.Quick || mode = "off")
      return
    if (this._settings.HasOwnProp("QuickItems"))
      this.Quick.Load(this._settings.QuickItems)
    size := dock ? dock.Size : Round(WorkspaceOverview.QUICK_ROOM * A_ScreenDPI / 96)
    side := dock && dock.Edge = "right" ? "left" : "right"
    free := this._screen.Width - this._room.left - this._room.right - 3 * this._screen.Width * this._mapZoom() - 4 * this._gapX
    if (mode = "auto" && free < size)
      return
    this._room.%side% += size
    this._quickRect := {Left: side = "left" ? this._room.left - size : this._screen.Width - this._room.right, Top: 0, Width: size, Height: this._screen.Height}
  }

  _destroy() {
    SetTimer(this._refreshTimer, 0)
    if (this._view)
      this._view.Hide()
    this._dropSprites()
    this._dropLift()
    this._releaseItems(this._items)
    this._items := []
    if (this._gui)
      this._gui.Destroy()
    this._gui := 0
    this._drag := 0
    this.IsOpen := false
  }

  ; Both windows of the map go above all others, the page on top.
  _takeFocus() {
    this._windows.SetPinned(this._gui.Hwnd, true)
    this._windows.SetPinned(this._view.Hwnd, true)
    this._windows.Focus(this._view.Hwnd)
    this._view.FocusPage()
  }

  ; The list goes from the bottom to the top, as Windows draws the pictures.
  _loadItems() {
    desktopHwnd := DllCall("FindWindow", "Str", "Progman", "Ptr", 0, "Ptr")
    taskbarHwnd := DllCall("FindWindow", "Str", "Shell_TrayWnd", "Ptr", 0, "Ptr")
    taskbarFrame := this._windows.FrameOf(taskbarHwnd)
    for workspace, cell in WorkspaceOverview.CELLS
      this._addItem({Hwnd: 0, Source: desktopHwnd, Workspace: workspace, Frame: this._screen})
    list := this._switcher.Read(), items := []
    loop list.Length {
      window := list[list.Length - A_Index + 1]
      window.Insets := this._windows.InsetsOf(window)
      frame := {Left: window.Frame.Left + window.Insets.Left, Top: window.Frame.Top + window.Insets.Top, Width: window.Frame.Width + window.Insets.Width, Height: window.Frame.Height + window.Insets.Height}
      title := "", app := ""
      try title := WinGetTitle(window.Hwnd), app := WinGetProcessName(window.Hwnd)
      ; An owned window without a title is a shadow or a tool part of its owner, not a window for the user.
      isLabelled := title != "" || window.Root = window.Hwnd, isFull := this._windows.IsFull(window), isPinned := this._windows.IsPinned(window.Hwnd)
      ; A window that fills its monitor has a frame only when it is always on top.
      items.Push({Hwnd: window.Hwnd, Source: window.Hwnd, Workspace: window.Workspace, Frame: frame, Window: window, Title: title, App: app, Labelled: isLabelled, Full: isFull, Pinned: isPinned, Framed: isLabelled && (!isFull || isPinned)})
    }
    this._liftCovered(items)
    for item in items
      this._addItem(item)
    for workspace, cell in WorkspaceOverview.CELLS
      this._addItem({Hwnd: 0, Source: taskbarHwnd, Workspace: workspace, Frame: taskbarFrame})
  }

  ; A window that is wholly behind a larger one comes directly above it, so the user can take it. Only on the map: the desktop does not change, and _place fades the window out with the zoom.
  _liftCovered(items) {
    loop items.Length {
      idx := items.Length - A_Index + 1, item := items[idx], place := 0
      loop items.Length - idx {
        other := items[idx + A_Index]
        if (item.Labelled && other.Labelled && other.Workspace = item.Workspace && !item.Window.Minimized && !other.Window.Minimized && WindowShape.IsBehind(this._edges(item.Frame), this._edges(other.Frame), this._edges(this._screen)))
          place := idx + A_Index
      }
      if (place) {
        items.RemoveAt(idx)
        items.InsertAt(place, item)
        item.Covered := true
      }
    }
  }

  ; Windows has no picture of a minimized window, only a white card. Such a window has only its icon.
  _addItem(item) {
    item.Thumbnail := item.Hwnd && item.Window.Minimized ? 0 : this._register(item.Source)
    this._items.Push(item)
  }

  _register(sourceHwnd, targetHwnd:=0) => WindowThumbnail.Register(targetHwnd ? targetHwnd : this._gui.Hwnd, sourceHwnd)

  ; In a drag the picture of the window, its frame and its name are in this window above the page, so the outlines, names and dimming of the page do not cover them. WS_EX_NOREDIRECTIONBITMAP: it is transparent. It takes the pointer, so it is there only while a drag needs it: Haribol! itself follows the pointer then.
  _liftHwnd() {
    if (!this._lift) {
      this._lift := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08200000 +Owner" this._view.Hwnd)
      this._lift.Show("NA x" this._screen.Left " y" this._screen.Top " w" this._screen.Width " h" this._screen.Height)
    }
    return this._lift.Hwnd
  }

  _dropLift() {
    if (this._lift)
      this._lift.Destroy()
    this._lift := 0
  }

  _releaseItems(items) {
    for item in items
      WindowThumbnail.Release(item.Thumbnail)
  }

  ; Read all windows again after a command. The new pictures come before the old ones go, so nothing blinks.
  _refresh() {
    if (!this.IsOpen || this._busy)
      return
    if (this._drag) {
      SetTimer(this._refreshTimer, -WorkspaceOverview.REFRESH_MS)
      return
    }
    ; A restored window of another workspace came to the screen.
    this._switcher.Arrange()
    oldItems := this._items, this._items := []
    this._loadItems()
    this._draw(this._mapCamera())
    this._releaseItems(oldItems)
    this._takeFocus()
    this._postState()
    this._postIcons()
  }

  ; The page gets all places in pixels of the map, the top window first.
  _postState() {
    camera := this._mapCamera(), cells := [], items := []
    for workspace, cell in WorkspaceOverview.CELLS {
      look := this._switcher.LookOf(workspace)
      cells.Push(Map("workspace", workspace, "rect", this._pageRect(this._toScreen(camera, this._cellRect(workspace))), "name", look.Name, "color", look.Color, "active", workspace = this._switcher.Active))
    }
    loop this._items.Length {
      item := this._items[this._items.Length - A_Index + 1]
      if (!item.Hwnd)
        continue
      items.Push(Map("id", item.Hwnd, "workspace", item.Workspace, "rect", this._pageRect(this._toScreen(camera, this._itemRect(item))), "title", item.Title, "minimized", item.Window.Minimized, "pinned", item.Pinned, "full", item.Full, "framed", item.Framed, "focused", item.Hwnd = this._switcher.LastFocusOf(item.Workspace), "labelled", item.Labelled, "covered", item.HasOwnProp("Covered"), "maximized", item.Window.Maximized, "everywhere", item.Window.Everywhere, "always", this.IsProgramEverywhere && this.IsProgramEverywhere.Call(item.Hwnd) ? 1 : 0, "ruled", this.ProgramWorkspaceOf ? this.ProgramWorkspaceOf.Call(item.Hwnd) : 0, "app", item.App))
    }
    settings := Map("middle", this._settings.Middle, "shiftMiddle", this._settings.ShiftMiddle, "quickKey", this._settings.QuickKey, "stickyKey", this._settings.StickyKey, "color", "#" this._settings.Color, "pinned", "#" this._settings.Pinned, "outline", this._settings.Outline ? 1 : 0, "buttons", this._settings.Buttons, "options", this._settings.Options, "menuOpen", this._settings.HasOwnProp("MenuOpen") ? this._settings.MenuOpen : "Click")
    state := Map("cells", cells, "height", this._screen.Height, "center", this._pageRect(this._toScreen(camera, this._planeRect(1, 1))), "items", items, "settings", settings)
    if (this._quickRect)
      state["quick"] := Map("rect", this._pageRect(this._quickRect), "items", this.Quick.ForPage())
    if (this._rule)
      state["rule"] := this._rule
    this._view.Post("state", "state", state)
  }

  _pageRect(rect) => Map("left", rect.Left, "top", rect.Top, "width", rect.Width, "height", rect.Height)

  _postIcons() {
    handles := []
    for item in this._items {
      if (item.Hwnd && item.Labelled)
        handles.Push(item.Hwnd)
    }
    ; An item of the quick panel has the number -1, -2 and so on (`quickIconId` in ui/src/model.ts). Without an icon of its own the page draws a sign.
    if (this._quickRect) {
      loop this.Quick.Count {
        if (this.Quick.IconOf(A_Index))
          handles.Push(-A_Index)
      }
    }
    this._view.ForgetIcons(handles)
    this._view.PostIcons(handles, (handle) => handle < 0 ? this.Quick.IconOf(-handle) : this._windows.IconOf(handle))
  }

  ; The place of a screen on the plane, by column and row.
  _planeRect(column, row) {
    zoom := this._mapZoom()
    return {Left: column * (this._screen.Width + this._gapX / zoom), Top: row * (this._screen.Height + this._gapY / zoom), Width: this._screen.Width, Height: this._screen.Height}
  }

  _cellRect(workspace) => this._planeRect(WorkspaceOverview.CELLS[workspace]*)

  _itemRect(item) {
    cell := this._cellRect(item.Workspace)
    return {Left: cell.Left + item.Frame.Left - this._screen.Left, Top: cell.Top + item.Frame.Top - this._screen.Top, Width: item.Frame.Width, Height: item.Frame.Height}
  }

  ; A camera is the part of the plane that fills the screen.
  _cameraOf(workspace) {
    cell := this._cellRect(workspace)
    return {Left: cell.Left, Top: cell.Top, Width: cell.Width}
  }

  ; The map is in the middle of the screen without the room of the dock.
  _mapCamera() {
    last := this._planeRect(2, 2), zoom := this._mapZoom(), room := this._room
    middleX := room.left + (this._screen.Width - room.left - room.right) / 2, middleY := room.top + (this._screen.Height - room.top - room.bottom) / 2
    return {Left: (last.Left + last.Width) / 2 - middleX / zoom, Top: (last.Top + last.Height) / 2 - middleY / zoom, Width: this._screen.Width / zoom}
  }

  _toScreen(camera, rect) {
    zoom := this._screen.Width / camera.Width
    return {Left: Round((rect.Left - camera.Left) * zoom), Top: Round((rect.Top - camera.Top) * zoom), Width: Round(rect.Width * zoom), Height: Round(rect.Height * zoom)}
  }

  _draw(camera) {
    ; The frames grow with the zoom, so an opened workspace is exactly the desktop.
    frame := WorkspaceOverview.FRAME * (camera.Width - this._screen.Width) / (this._screen.Width / this._mapZoom() - this._screen.Width)
    for item in this._items
      this._place(item, this._toScreen(camera, this._itemRect(item)), frame, this._toScreen(camera, this._cellRect(item.Workspace)))
  }

  ; clip is the workspace on the map: a window that hangs over the edge of the screen must not cover the next workspace. 0 for a window that the user drags.
  _place(item, rect, frame, clip:=0) {
    if (!item.Thumbnail)
      return
    if (item.Hwnd && item.Framed)
      rect := {Left: rect.Left + Round(frame), Top: rect.Top + Round(frame), Width: Max(1, rect.Width - 2 * Round(frame)), Height: Max(1, rect.Height - 2 * Round(frame))}
    opacity := item.HasOwnProp("Covered") ? Min(1, frame / WorkspaceOverview.FRAME) : 1
    left := rect.Left, top := rect.Top, right := left + rect.Width, bottom := top + rect.Height
    if (clip)
      left := Max(left, clip.Left), top := Max(top, clip.Top), right := Min(right, clip.Left + clip.Width), bottom := Min(bottom, clip.Top + clip.Height)
    if (left != rect.Left || top != rect.Top || right != rect.Left + rect.Width || bottom != rect.Top + rect.Height) {
      if (right <= left || bottom <= top) {
        ; Nothing of it is on the screen.
        WindowThumbnail.Show(item.Thumbnail, 0, 0, 0, 0, false)
        return
      }
      size := WindowThumbnail.SourceSize(item.Thumbnail)
      scaleX := size.Width / rect.Width, scaleY := size.Height / rect.Height
      WindowThumbnail.Show(item.Thumbnail, left, top, right, bottom, true, {Left: Round((left - rect.Left) * scaleX), Top: Round((top - rect.Top) * scaleY), Width: Round((right - left) * scaleX), Height: Round((bottom - top) * scaleY)}, opacity)
    } else
      WindowThumbnail.Show(item.Thumbnail, left, top, right, bottom, true, 0, opacity)
  }

  ; The page draws two or three frames later than Windows moves a picture. So in a drag the name and the frame are pictures too: parts of the page itself, from its strip below the screen. Windows moves them together with the window.
  _takeSprites(message) {
    drag := this._drag
    if (!drag || !drag.Moved || drag.Item.Hwnd != message["id"])
      return
    if (!this._sprites)
      this._sprites := {Frame: this._register(this._view.Hwnd, this._liftHwnd()), Label: this._register(this._view.Hwnd, this._liftHwnd())}
    this._sprites.FrameSource := this._sourceRect(message["frame"])
    this._sprites.LabelSource := this._sourceRect(message["label"])
    this._sprites.X := message["offsetX"], this._sprites.Y := message["offsetY"]
    this._placeSprites(drag)
  }

  _sourceRect(rect) => {Left: rect["left"], Top: rect["top"], Width: rect["width"], Height: rect["height"]}

  ; A minimized window has no picture, so its icon is at the pointer.
  _placeSprites(drag) {
    sprites := this._sprites
    if (!sprites)
      return
    isMinimized := drag.Item.Window.Minimized
    if (isMinimized)
      rect := {Left: drag.PointerX, Top: drag.PointerY, Width: 0, Height: 0}
    else
      rect := this._drag ? this._onMap(drag.Place, drag.Shapes[drag.Item]) : this._toScreen(this._mapCamera(), this._itemRect(drag.Item))
    WindowThumbnail.Show(sprites.Frame, rect.Left, rect.Top, rect.Left + rect.Width, rect.Top + rect.Height, !isMinimized, sprites.FrameSource)
    label := sprites.LabelSource
    left := Round(rect.Left + rect.Width / 2 + sprites.X - label.Width / 2), top := Round(rect.Top + rect.Height / 2 + sprites.Y - label.Height / 2)
    WindowThumbnail.Show(sprites.Label, left, top, left + label.Width, top + label.Height, true, label)
  }

  _dropSprites() {
    if (this._sprites) {
      WindowThumbnail.Release(this._sprites.Frame)
      WindowThumbnail.Release(this._sprites.Label)
    }
    this._sprites := 0
    if (!this._drag)
      this._dropLift()
  }

  _animate(fromCamera, toCamera) {
    startedAt := this._now()
    while (this.AnimationMs > 0 && (part := (this._now() - startedAt) / this.AnimationMs) < 1) {
      eased := 1 - (1 - part) ** 3
      this._draw({Left: fromCamera.Left + (toCamera.Left - fromCamera.Left) * eased, Top: fromCamera.Top + (toCamera.Top - fromCamera.Top) * eased, Width: fromCamera.Width + (toCamera.Width - fromCamera.Width) * eased})
      DllCall("dwmapi\DwmFlush")
    }
    this._draw(toCamera)
    DllCall("dwmapi\DwmFlush")
  }

  _now() {
    static frequency := (DllCall("QueryPerformanceFrequency", "Int64*", &ticks := 0), ticks)
    DllCall("QueryPerformanceCounter", "Int64*", &counter := 0)
    return counter * 1000 / frequency
  }

  _onPageMessage(message) {
    if (!this.IsOpen || this._busy)
      return
    switch message["type"] {
      case "close":
        ; Esc during a drag only stops the drag (_onPress).
        if (!this._drag)
          this.Close()
      case "direction": this.OnDirection.Call(message["bit"])
      case "press": this._onPress(message["button"], this._itemOf(message["id"]), message["workspace"])
      case "sprites": this._takeSprites(message)
      case "settled":
        ; The page shows the name at its new place.
        if (!this._drag)
          this._dropSprites()
      case "setting":
        this.OnSetting.Call(message["plugin"], message["key"], message["value"])
        this._settings := this.ReadSettings.Call()
        this._postState()
      case "settings":
        this.Close()
        this.OnAllSettings.Call()
      case "command": this._run(message["name"], this._itemOf(message.Get("id", 0)), message.Get("workspace", 0), message.Get("value", ""), message.Get("color", ""))
    }
  }

  _run(command, item, workspace, value, color) {
    switch command {
      case "look":
        this._switcher.SetLook(workspace, value, color)
        this._postState()
      case "swap":
        this._switcher.Swap(workspace, value)
        this._refresh()
      case "tile": this._tile(workspace)
      case "move-all", "minimize-all", "restore-all":
        for other in this._windowsOf(workspace) {
          if (command = "move-all")
            this._drop(other, value)
          else if (command = "minimize-all")
            this._windows.Minimize(other.Hwnd)
          else if (other.Window.Minimized)
            this._windows.Restore(other.Hwnd)
        }
        this._refreshSoon()
      case "rule":
        if (item)
          this.OpenRule(item.Hwnd)
      case "rule-preview":
        if (this._rule) {
          preview := this.RulePreview.Call(value)
          this._rule["matches"] := preview.matches, this._rule["problem"] := preview.problem
          this._postState()
        }
      case "rule-save":
        if (this._rule) {
          problem := this.RuleSave.Call(value)
          if (problem = "")
            this._rule := 0
          else
            this._rule["problem"] := problem
          this._postState()
        }
      case "rule-close":
        this._rule := 0
        this._postState()
      case "quick": this._runQuick(Integer(value) + 1)
      case "quick-add":
        if (this.Quick && this.Quick.Add(value, this._gui.Hwnd))
          this._takeFocus(), this._postQuick()
      case "quick-remove":
        this.Quick.Remove(Integer(value) + 1)
        this._postQuick()
      case "quick-move":
        parts := StrSplit(value, ",")
        this.Quick.Move(Integer(parts[1]) + 1, Integer(parts[2]))
        this._postQuick()
      default:
        if (item)
          this._runOnWindow(command, item, value)
    }
  }

  ; A switch changes in the overview. Anything else opens after the overview closed, so its window comes above the desktop.
  _runQuick(idx) {
    if (!this.Quick || idx < 1 || idx > this.Quick.Count)
      return
    if (this.Quick.Stays(idx)) {
      this.Quick.Run(idx)
      this._settings := this.ReadSettings.Call()
      this._postState()
      return
    }
    this.Close()
    this.Quick.Run(idx)
  }

  ; The numbers of the items changed: their icons come again.
  _postQuick() {
    this._view.ForgetIcons([])
    ; The page keeps the icon of a number. An item without an icon must not show the one of the item that had its number before.
    loop this.Quick.Count {
      if (!this.Quick.IconOf(A_Index))
        this._view.Post("icon", "id", -A_Index, "url", "")
    }
    this._postState()
    this._postIcons()
  }

  _runOnWindow(command, item, value:="") {
    switch command {
      case "none": return
      case "open":
        this.Close(item.Workspace, item.Hwnd)
        return
      case "place": this._drop(item, item.Workspace, WindowShape.Part(this._areaOf(item), value*))
      case "move": this._drop(item, value)
      case "pin":
        this._windows.SetPinned(item.Hwnd, !this._windows.IsPinned(item.Hwnd))
        ; The window must not stay above the map.
        this._takeFocus()
      case "everywhere": this._switcher.SetEverywhere(item.Hwnd, !item.Window.Everywhere)
      case "everywhereProgram":
        if (this.OnProgramEverywhere)
          this.OnProgramEverywhere.Call(item.Hwnd)
      case "workspaceProgram":
        if (this.OnProgramWorkspace)
          this.OnProgramWorkspace.Call(item.Hwnd)
      case "maximize":
        this._windows.SetMaximized(item.Hwnd, !item.Window.Maximized)
        this._switcher.Refit(item.Hwnd)
        ; Windows activates a maximized window.
        this._takeFocus()
      case "close": this._windows.Close(item.Hwnd)
      case "minimize", "restore":
        if (item.Window.Minimized)
          this._windows.Restore(item.Hwnd)
        else
          this._windows.Minimize(item.Hwnd)
    }
    this._refreshSoon()
  }

  _refreshSoon() => SetTimer(this._refreshTimer, -WorkspaceOverview.REFRESH_MS)

  ; Windows on the same monitor share it.
  _tile(workspace) {
    groups := Map()
    for item in this._windowsOf(workspace) {
      if (item.Window.Minimized)
        continue
      area := this._areaOf(item), key := area.left "," area.top
      if (!groups.Has(key))
        groups[key] := {Area: area, Items: []}
      groups[key].Items.Push(item)
    }
    for key, group in groups {
      for idx, rect in WindowShape.Tile(group.Items.Length, group.Area)
        this._drop(group.Items[idx], workspace, rect)
    }
    this._refreshSoon()
  }

  ; The main windows of a workspace, the top one first. Dialogs follow their owner.
  _windowsOf(workspace) {
    found := []
    loop this._items.Length {
      item := this._items[this._items.Length - A_Index + 1]
      if (item.Hwnd && item.Workspace = workspace && item.Window.Root = item.Hwnd)
        found.Push(item)
    }
    return found
  }

  _itemOf(windowHwnd) {
    for item in this._items {
      if (item.Hwnd && item.Hwnd = windowHwnd)
        return item
    }
    return 0
  }

  _areaOf(item) => this._windows.WorkAreaAt(item.Frame.Left + item.Frame.Width // 2, item.Frame.Top + item.Frame.Height // 2)

  ; The left button moves a window, the right button resizes it. The page only tells that a button went down: from there the pointer is read here for each picture of the screen.
  _onPress(button, item, workspace) {
    if (this._drag || button > 2)
      return
    if (button = 1) {
      if (item)
        this._runOnWindow(GetKeyState("Shift") ? this._settings.ShiftMiddle : this._settings.Middle, item)
      return
    }
    pointer := this._pointer()
    drag := this._drag := {X: pointer.X, Y: pointer.Y, Item: item, Workspace: workspace, Moved: false, Resize: button = 2, Quick: false, Grab: 0, Nearby: Map(), Shapes: Map(), Guides: [], ResizedAt: 0}
    seen := ""
    while (this._drag = drag) {
      pointer := this._pointer()
      if (GetKeyState("Escape")) {
        this._endDrag(true)
        return
      }
      if (!GetKeyState(WorkspaceOverview.BUTTONS[button + 1])) {
        this._onRelease(drag, pointer)
        return
      }
      ; The keys change the mode of a drag, also while the pointer rests.
      now := pointer.X "," pointer.Y "," GetKeyState(this._settings.QuickKey) GetKeyState(this._settings.StickyKey)
      if (now != seen)
        this._onMove(drag, pointer)
      seen := now
      DllCall("dwmapi\DwmFlush")
    }
  }

  _pointer() {
    DllCall("GetCursorPos", "Int64*", &point := 0)
    return {X: (point << 32 >> 32) - this._screen.Left, Y: (point >> 32) - this._screen.Top}
  }

  _onMove(drag, pointer) {
    if (!drag.Item || (!drag.Moved && Max(Abs(pointer.X - drag.X), Abs(pointer.Y - drag.Y)) < WorkspaceOverview.DRAG_START))
      return
    if (!drag.Moved) {
      drag.Moved := true
      drag.Source := this._edges(this._itemRect(drag.Item))
      this._dropSprites()
      this._raise(drag.Item, true)
    }
    drag.PointerX := pointer.X, drag.PointerY := pointer.Y
    size := "", rects := Map()
    if (!drag.Item.Window.Minimized) {
      this._dragTo(drag, pointer.X, pointer.Y)
      rect := drag.Shapes[drag.Item]
      size := Round(rect.right - rect.left) " × " Round(rect.bottom - rect.top)
      ; The names move with the pictures.
      for item, itemRect in drag.Shapes
        rects[String(item.Hwnd)] := this._pageRect(this._onMap(item = drag.Item ? drag.Place : item.Workspace, itemRect))
    }
    this._placeSprites(drag)
    this._view.Post("drag", "drag", Map("id", drag.Item.Hwnd, "resize", drag.Resize, "left", pointer.X, "top", pointer.Y, "size", size, "guides", drag.Guides, "rects", rects))
  }

  _onRelease(drag, pointer) {
    if (drag.Moved) {
      this._endDrag(false, this._workspaceAt(pointer.X, pointer.Y))
      return
    }
    this._drag := 0
    if (drag.Resize)
      this._view.Post("menu", "left", pointer.X, "top", pointer.Y, "id", drag.Item ? drag.Item.Hwnd : 0, "workspace", drag.Workspace)
    else if (drag.Item && drag.Item.Window.Minimized)
      this._runOnWindow("restore", drag.Item)
    else if (drag.Item)
      this.Close(drag.Item.Workspace, drag.Item.Hwnd)
    else
      this.Close(drag.Workspace)
  }

  ; The new rectangles of the dragged window and of the neighbors that change with it: {left, top, right, bottom} on the desktop of one workspace.
  _dragTo(drag, pointerX, pointerY) {
    item := drag.Item, shapes := Map(), drag.Guides := []
    workspace := drag.Resize ? item.Workspace : this._workspaceAt(pointerX, pointerY)
    base := workspace ? workspace : item.Workspace
    pointer := this._toDesktop(base, pointerX, pointerY)
    area := this._windows.WorkAreaAt(Round(pointer.X), Round(pointer.Y))
    if (!drag.Nearby.Has(base))
      drag.Nearby[base] := this._readNearby(item, base, area)
    nearby := drag.Nearby[base]
    if (workspace && GetKeyState(this._settings.QuickKey)) {
      drag.Quick := true
      shapes[item] := WindowShape.QuickPosition(pointer.X, pointer.Y, area)
      if (GetKeyState(this._settings.StickyKey)) {
        for other in nearby.Items
          other.Minimum := this._minimumOf(other.Item)
        for other, rect in WindowShape.MakeRoom(shapes[item], nearby.Items, base = item.Workspace ? this._edges(item.Frame) : 0)
          shapes[other.Item] := rect
      }
    } else {
      if (drag.Quick) {
        ; The key is up again: go on from the quick position.
        drag.Quick := false, drag.X := pointerX, drag.Y := pointerY, drag.Grab := 0
        drag.Source := this._toPlane(drag.Place, drag.Shapes[item])
      }
      zoom := this._mapZoom()
      deltaX := (pointerX - drag.X) / zoom, deltaY := (pointerY - drag.Y) / zoom
      ; The hand works on the small map, so the magnet is as wide there as WinDrag has it on the desktop.
      magnet := {screen: this._settings.Screen / zoom, windows: this._settings.Windows / zoom}
      source := this._fromPlane(base, drag.Source)
      if (drag.Resize)
        result := this._resizeTo(drag, source, deltaX, deltaY, area, nearby, magnet, shapes)
      else {
        moved := WindowShape.Shift(source, deltaX, deltaY)
        result := workspace ? WindowShape.Move(moved, area, nearby.Edges, magnet) : {Rect: moved, SnapX: 0, SnapY: 0}
      }
      shapes[item] := result.Rect
      for axis, snap in Map("x", result.SnapX, "y", result.SnapY) {
        if (snap) {
          line := WindowEdgeSnap.GuideArea(axis, snap, result.Rect, nearby.Edges[axis], magnet.windows, area)
          if (axis = "x")
            line.left := line.right := snap.guide
          else
            line.top := line.bottom := snap.guide
          drag.Guides.Push(this._pageRect(this._onMap(base, line)))
        }
      }
    }
    ; A neighbor that does not change any more goes back.
    for other, rect in drag.Shapes {
      if (!shapes.Has(other))
        shapes[other] := this._edges(other.Frame)
    }
    drag.Shapes := shapes, drag.Place := base
    for other, rect in shapes
      this._place(other, this._onMap(other = item ? base : other.Workspace, rect), WorkspaceOverview.FRAME, other = item ? 0 : this._toScreen(this._mapCamera(), this._cellRect(other.Workspace)))
    if (A_TickCount - drag.ResizedAt >= WorkspaceOverview.RESIZE_MS) {
      drag.ResizedAt := A_TickCount
      for other, rect in shapes {
        ; A maximized neighbor changes only at the end, because Esc could not maximize it again.
        if (other = item || !other.Window.Maximized)
          this._resizeWindow(other, rect)
      }
    }
  }

  ; With the sticky key, the neighbors on the same line move with the edge.
  _resizeTo(drag, source, deltaX, deltaY, area, nearby, magnet, shapes) {
    if (!drag.Grab) {
      pointer := this._toDesktop(drag.Item.Workspace, drag.X, drag.Y)
      drag.Grab := WindowShape.Grab(source, pointer.X, pointer.Y, area, nearby.Edges)
    }
    isSticky := GetKeyState(this._settings.StickyKey), limits := {}, links := {}
    for axis in ["X", "Y"] {
      edge := drag.Grab.%axis%
      links.%axis% := isSticky ? WindowShape.Links(source, edge, nearby.Sizable) : []
      for link in links.%axis%
        link.Minimum := this._minimumOf(link.Item.Item)
      limits.%axis% := WindowShape.Limits(source, edge, this._minimumOf(drag.Item), area, links.%axis%)
    }
    result := WindowShape.Resize(source, drag.Grab, deltaX, deltaY, this._settings.Resistance, area, nearby.Edges, magnet, limits)
    for axis in ["X", "Y"] {
      edge := drag.Grab.%axis%
      for link in links.%axis% {
        linked := link.Item.Item
        if (!shapes.Has(linked))
          shapes[linked] := link.Rect.Clone()
        shapes[linked].%link.Edge% += result.Rect.%edge% - source.%edge%
      }
    }
    return result
  }

  ; The other windows of a workspace, the top one first: their visible edges, all of them, and the ones that can resize together with the dragged window.
  _readNearby(dragged, workspace, area) {
    frames := [], items := [], sizable := []
    loop this._items.Length {
      other := this._items[this._items.Length - A_Index + 1]
      if (!other.Hwnd || other = dragged || other.Workspace != workspace || other.Window.Minimized)
        continue
      frame := this._edges(other.Frame)
      frames.Push(frame)
      items.Push({Item: other, Rect: frame})
      if (!other.Window.Maximized)
        sizable.Push(items[items.Length])
    }
    return {Edges: WindowEdgeSnap.VisibleEdges(frames, area), Items: items, Sizable: sizable}
  }

  _minimumOf(item) => item.HasOwnProp("Minimum") ? item.Minimum : item.Minimum := this._windows.MinimumOf(item.Window)

  ; Give the real window the new size at once, so its live picture is right. A window that only moves keeps its size, so nothing happens.
  _resizeWindow(item, rect) {
    window := item.Window
    width := Round(rect.right - rect.left) - window.Insets.Width, height := Round(rect.bottom - rect.top) - window.Insets.Height
    if (item.HasOwnProp("Size") ? item.Size = width "x" height : width = window.Frame.Width && height = window.Frame.Height)
      return
    if (window.Maximized) {
      this._windows.Unmaximize(window)
      width := Round(rect.right - rect.left) - window.Insets.Width, height := Round(rect.bottom - rect.top) - window.Insets.Height
    }
    item.Size := width "x" height
    this._windows.Resize(item.Hwnd, width, height)
  }

  _endDrag(isCancelled, workspace:=0) {
    drag := this._drag, item := drag.Item
    this._drag := 0
    if (!drag.Moved)
      return
    if (drag.Resize)
      workspace := item.Workspace
    if (isCancelled || !workspace) {
      for other, rect in drag.Shapes {
        if (other.HasOwnProp("Size"))
          this._drop(other, other.Workspace, this._edges(other.Frame))
      }
    } else if (item.Window.Minimized)
      this._drop(item, workspace)
    else {
      for other, rect in drag.Shapes {
        if (other = item) {
          this._drop(item, workspace, drag.Resize || drag.Quick ? rect : this._keepInside(rect))
          ; The map shows it above the others, so the desktop must too.
          this._windows.Raise(item.Hwnd)
        } else
          this._drop(other, other.Workspace, rect)
      }
    }
    ; The picture goes below the page again, so the page shows the name and the outline above it. The sprites stay above until the page has them.
    this._raise(item)
    if (!this._sprites)
      this._dropLift()
    this._draw(this._mapCamera())
    this._placeSprites(drag)
    this._view.Post("drag", "drag", 0)
    this._postState()
  }

  ; Put the real window where its picture is. A maximized window that only changes the workspace stays maximized.
  _drop(item, workspace, rect:=0) {
    window := item.Window, frame := 0
    if (rect) {
      this._resizeWindow(item, rect)
      if (!window.Maximized) {
        item.Frame := {Left: Round(rect.left), Top: Round(rect.top), Width: Round(rect.right - rect.left), Height: Round(rect.bottom - rect.top)}
        frame := {Left: item.Frame.Left - window.Insets.Left, Top: item.Frame.Top - window.Insets.Top, Width: item.Frame.Width - window.Insets.Width, Height: item.Frame.Height - window.Insets.Height}
        window.Frame := frame
      }
    }
    if (item.HasOwnProp("Size"))
      item.DeleteProp("Size")
    this._switcher.MoveWindow(item.Hwnd, workspace, frame)
    for other in this._items {
      if (other.Hwnd && other.Window.Root = window.Root)
        other.Workspace := workspace
    }
  }

  _keepInside(rect) {
    screen := this._edges(this._screen)
    return WindowShape.Shift(rect, Max(screen.left - rect.left, Min(0, screen.right - rect.right)), Max(screen.top - rect.top, Min(0, screen.bottom - rect.bottom)))
  }

  ; Windows draws a new picture above the others. isLifted: above the page too, for a drag.
  _raise(item, isLifted:=false) {
    for idx, other in this._items {
      if (other = item) {
        this._items.RemoveAt(idx)
        break
      }
    }
    WindowThumbnail.Release(item.Thumbnail)
    item.DeleteProp("Covered")
    item.Thumbnail := item.Window.Minimized ? 0 : this._register(item.Source, isLifted ? this._liftHwnd() : 0)
    this._items.Push(item)
  }

  _workspaceAt(pointerX, pointerY) {
    camera := this._mapCamera()
    for workspace, cell in WorkspaceOverview.CELLS {
      if (this._contains(this._toScreen(camera, this._cellRect(workspace)), pointerX, pointerY))
        return workspace
    }
    return 0
  }

  _contains(rect, pointerX, pointerY) => pointerX >= rect.Left && pointerX < rect.Left + rect.Width && pointerY >= rect.Top && pointerY < rect.Top + rect.Height

  _edges(rect) => {left: rect.Left, top: rect.Top, right: rect.Left + rect.Width, bottom: rect.Top + rect.Height}

  ; As large as three screens and four gaps allow.
  _mapZoom() => Min((this._screen.Width - this._room.left - this._room.right - 4 * this._gapX) / (3 * this._screen.Width), (this._screen.Height - this._room.top - this._room.bottom - 4 * this._gapY) / (3 * this._screen.Height))

  ; From the map to the desktop of a workspace.
  _toDesktop(workspace, pointerX, pointerY) {
    camera := this._mapCamera(), cell := this._cellRect(workspace), zoom := this._mapZoom()
    return {X: camera.Left + pointerX / zoom - cell.Left + this._screen.Left, Y: camera.Top + pointerY / zoom - cell.Top + this._screen.Top}
  }

  _toPlane(workspace, rect) {
    cell := this._cellRect(workspace)
    return WindowShape.Shift(rect, cell.Left - this._screen.Left, cell.Top - this._screen.Top)
  }

  _fromPlane(workspace, rect) {
    cell := this._cellRect(workspace)
    return WindowShape.Shift(rect, this._screen.Left - cell.Left, this._screen.Top - cell.Top)
  }

  _onMap(workspace, rect) {
    rect := this._toPlane(workspace, rect)
    return this._toScreen(this._mapCamera(), {Left: rect.left, Top: rect.top, Width: rect.right - rect.left, Height: rect.bottom - rect.top})
  }
}
