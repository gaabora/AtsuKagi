; The map of the eight workspaces. Windows itself draws the live pictures of the windows (DWM thumbnails), so there is no web page, no capture and no image cache.
; The map is one big plane: each workspace is a full-size screen on it. A camera looks at the plane. Open and close only move the camera, so the end of a zoom is exactly the real desktop.
class WorkspaceOverview {
  static CELLS := [[1, 0], [2, 0], [2, 1], [2, 2], [1, 2], [0, 2], [0, 1], [0, 0]]
  static SCAN_DIRECTIONS := Map(0x11, 1, 0x20, 2, 0x1F, 4, 0x1E, 8, 0x148, 1, 0x14D, 2, 0x150, 4, 0x14B, 8)
  static GAP := 0.08
  static DRAG_START := 6
  static MESSAGES := [0x100, 0x104, 0x200, 0x201, 0x202, 0x204]

  IsOpen := false
  AnimationMs := 150
  ; Called with a direction bit for each direction key.
  OnDirection := 0

  __New(switcher, windows) {
    this._switcher := switcher
    this._windows := windows
    this._items := []
    this._drag := 0
    this._busy := false
    this._gui := 0
    this._onMessage := ObjBindMethod(this, "_handleMessage")
    DllCall("LoadLibrary", "Str", "dwmapi.dll")
  }

  Open() {
    if (this.IsOpen || this._busy)
      return
    this._busy := true
    try {
      this._switcher.RememberFocus()
      this._screen := this._windows.Screen()
      this._createGui()
      this._loadItems()
      this._draw(this._cameraOf(this._switcher.Active))
      this._gui.Show("NA x" this._screen.Left " y" this._screen.Top " w" this._screen.Width " h" this._screen.Height)
      this._windows.Focus(this._gui.Hwnd)
      for messageId in WorkspaceOverview.MESSAGES
        OnMessage(messageId, this._onMessage)
      this.IsOpen := true
      this._animate(this._cameraOf(this._switcher.Active), this._mapCamera())
    } catch Error as openError {
      this._destroy()
      throw openError
    } finally this._busy := false
  }

  ; Close, and go to a workspace when one is given. The windows move behind the map while it zooms.
  Close(workspace:=0, windowHwnd:=0) {
    if (!this.IsOpen || this._busy)
      return
    this._busy := true
    try {
      this._switcher.Switch(workspace ? workspace : this._switcher.Active, windowHwnd)
      this._animate(this._mapCamera(), this._cameraOf(this._switcher.Active))
    } finally {
      this._destroy()
      this._busy := false
    }
  }

  _createGui() {
    this._gui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale", "Haribol workspaces")
    this._gui.BackColor := "15181E"
    this._gui.MarginX := 0, this._gui.MarginY := 0
    camera := this._mapCamera()
    for workspace, cell in WorkspaceOverview.CELLS {
      rect := this._toScreen(camera, this._cellRect(workspace))
      border := workspace = this._switcher.Active ? 4 : 1
      this._gui.AddText("x" rect.Left - border " y" rect.Top - border " w" rect.Width + 2 * border " h" rect.Height + 2 * border " Background" (workspace = this._switcher.Active ? "4C8DFF" : "3A4150"))
    }
    middle := this._toScreen(camera, this._planeRect(1, 1))
    this._gui.SetFont("s16 cDDE3EE", "Segoe UI")
    this._title := this._gui.AddText("x" middle.Left + 20 " y" middle.Top + middle.Height // 3 " w" middle.Width - 40 " h" middle.Height // 3 " Center BackgroundTrans")
  }

  _destroy() {
    for messageId in WorkspaceOverview.MESSAGES
      OnMessage(messageId, this._onMessage, 0)
    this._releaseItems()
    if (this._gui)
      this._gui.Destroy()
    this._gui := 0
    this._drag := 0
    this.IsOpen := false
  }

  ; The list goes from the bottom to the top, as Windows draws the pictures.
  _loadItems() {
    desktopHwnd := DllCall("FindWindow", "Str", "Progman", "Ptr", 0, "Ptr")
    taskbarHwnd := DllCall("FindWindow", "Str", "Shell_TrayWnd", "Ptr", 0, "Ptr")
    taskbarFrame := this._windows.FrameOf(taskbarHwnd)
    for workspace, cell in WorkspaceOverview.CELLS
      this._addItem({Hwnd: 0, Source: desktopHwnd, Workspace: workspace, Frame: this._screen})
    list := this._switcher.Read()
    minimizedCounts := Map()
    loop list.Length {
      window := list[list.Length - A_Index + 1]
      window.Insets := this._windows.InsetsOf(window)
      frame := {Left: window.Frame.Left + window.Insets.Left, Top: window.Frame.Top + window.Insets.Top, Width: window.Frame.Width + window.Insets.Width, Height: window.Frame.Height + window.Insets.Height}
      if (window.Minimized) {
        ; Windows has only a small picture of a minimized window. Put them in a row at the bottom.
        position := minimizedCounts.Get(window.Workspace, 0)
        minimizedCounts[window.Workspace] := position + 1
        frame := {Left: this._screen.Left + 24 + position * 226, Top: this._screen.Top + this._screen.Height - 200, Width: 202, Height: 137}
      }
      this._addItem({Hwnd: window.Hwnd, Source: window.Hwnd, Workspace: window.Workspace, Frame: frame, Window: window})
    }
    for workspace, cell in WorkspaceOverview.CELLS
      this._addItem({Hwnd: 0, Source: taskbarHwnd, Workspace: workspace, Frame: taskbarFrame})
  }

  _addItem(item) {
    item.Thumbnail := this._register(item.Source)
    this._items.Push(item)
  }

  _register(sourceHwnd) {
    DllCall("dwmapi\DwmRegisterThumbnail", "Ptr", this._gui.Hwnd, "Ptr", sourceHwnd, "Ptr*", &thumbnail := 0)
    return thumbnail
  }

  _releaseItems() {
    for item in this._items
      DllCall("dwmapi\DwmUnregisterThumbnail", "Ptr", item.Thumbnail)
    this._items := []
  }

  ; The place of a screen on the plane, by column and row.
  _planeRect(column, row) {
    step := 1 + WorkspaceOverview.GAP
    return {Left: column * this._screen.Width * step, Top: row * this._screen.Height * step, Width: this._screen.Width, Height: this._screen.Height}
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

  _mapCamera() {
    size := 3 + 4 * WorkspaceOverview.GAP
    return {Left: -WorkspaceOverview.GAP * this._screen.Width, Top: -WorkspaceOverview.GAP * this._screen.Height, Width: size * this._screen.Width}
  }

  _toScreen(camera, rect) {
    zoom := this._screen.Width / camera.Width
    return {Left: Round((rect.Left - camera.Left) * zoom), Top: Round((rect.Top - camera.Top) * zoom), Width: Round(rect.Width * zoom), Height: Round(rect.Height * zoom)}
  }

  _draw(camera) {
    for item in this._items
      this._place(item, this._toScreen(camera, this._itemRect(item)))
  }

  _place(item, rect) {
    ; DWM_THUMBNAIL_PROPERTIES, packed. Flags: destination 1, visible 8.
    properties := Buffer(45, 0)
    NumPut("UInt", 9, "Int", rect.Left, "Int", rect.Top, "Int", rect.Left + rect.Width, "Int", rect.Top + rect.Height, properties)
    NumPut("Int", 1, properties, 37)
    DllCall("dwmapi\DwmUpdateThumbnailProperties", "Ptr", item.Thumbnail, "Ptr", properties)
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

  _handleMessage(wParam, lParam, messageId, windowHwnd) {
    if (!this._gui || DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", 2, "Ptr") != this._gui.Hwnd)
      return
    if (this._busy)
      return 0
    if (messageId = 0x100 || messageId = 0x104)
      return this._onKey(wParam, (lParam >> 16) & 0x1FF)
    if (messageId = 0x204) {
      this.Close()
      return 0
    }
    ; The pointer, not lParam: a click on a text control has its own coordinates.
    DllCall("GetCursorPos", "Int64*", &point := 0)
    pointerX := (point << 32 >> 32) - this._screen.Left, pointerY := (point >> 32) - this._screen.Top
    switch messageId {
      case 0x201: this._onDown(pointerX, pointerY)
      case 0x200: this._onMove(pointerX, pointerY)
      case 0x202: this._onUp(pointerX, pointerY)
    }
    return 0
  }

  ; Esc and Q close. A direction key, or two together, goes to that workspace. Scan codes, so the keyboard layout does not matter.
  _onKey(virtualKey, scanCode) {
    if (virtualKey = 0x1B || scanCode = 0x10)
      this.Close()
    else if (WorkspaceOverview.SCAN_DIRECTIONS.Has(scanCode))
      this.OnDirection.Call(WorkspaceOverview.SCAN_DIRECTIONS[scanCode])
    else
      return
    return 0
  }

  _onDown(pointerX, pointerY) {
    this._drag := {X: pointerX, Y: pointerY, Item: this._itemAt(pointerX, pointerY), Moved: false}
    DllCall("SetCapture", "Ptr", this._gui.Hwnd)
  }

  _onMove(pointerX, pointerY) {
    drag := this._drag
    if (!drag) {
      item := this._itemAt(pointerX, pointerY)
      title := ""
      if (item)
        try title := WinGetTitle(item.Hwnd)
      if (this._title.Value != title)
        this._title.Value := title
      return
    }
    if (!drag.Item || (!drag.Moved && Max(Abs(pointerX - drag.X), Abs(pointerY - drag.Y)) < WorkspaceOverview.DRAG_START))
      return
    if (!drag.Moved) {
      drag.Moved := true
      this._raise(drag.Item)
    }
    rect := this._toScreen(this._mapCamera(), this._itemRect(drag.Item))
    rect.Left += pointerX - drag.X, rect.Top += pointerY - drag.Y
    this._place(drag.Item, rect)
  }

  _onUp(pointerX, pointerY) {
    drag := this._drag
    this._drag := 0
    DllCall("ReleaseCapture")
    if (!drag)
      return
    workspace := this._workspaceAt(pointerX, pointerY)
    if (!drag.Moved) {
      if (drag.Item)
        this.Close(drag.Item.Workspace, drag.Item.Hwnd)
      else if (workspace)
        this.Close(workspace)
      return
    }
    if (workspace)
      this._drop(drag, workspace, pointerX, pointerY)
    this._draw(this._mapCamera())
  }

  _drop(drag, workspace, pointerX, pointerY) {
    item := drag.Item, window := item.Window, frame := 0
    if (!window.Minimized && !window.Maximized) {
      zoom := this._screen.Width / this._mapCamera().Width
      before := this._cellRect(item.Workspace), after := this._cellRect(workspace)
      frame := window.Frame.Clone()
      frame.Left := this._keepInside(frame.Left + Round((pointerX - drag.X) / zoom + before.Left - after.Left), frame.Width, this._screen.Left, this._screen.Width)
      frame.Top := this._keepInside(frame.Top + Round((pointerY - drag.Y) / zoom + before.Top - after.Top), frame.Height, this._screen.Top, this._screen.Height)
      item.Frame := {Left: frame.Left + window.Insets.Left, Top: frame.Top + window.Insets.Top, Width: item.Frame.Width, Height: item.Frame.Height}
      window.Frame := frame
    }
    this._switcher.MoveWindow(item.Hwnd, workspace, frame)
    for other in this._items {
      if (other.Hwnd && other.Window.Root = window.Root)
        other.Workspace := workspace
    }
  }

  _keepInside(position, size, screenStart, screenSize) => Max(screenStart, Min(position, screenStart + screenSize - Min(size, screenSize)))

  ; Windows draws a new picture above the others.
  _raise(item) {
    for idx, other in this._items {
      if (other = item) {
        this._items.RemoveAt(idx)
        break
      }
    }
    DllCall("dwmapi\DwmUnregisterThumbnail", "Ptr", item.Thumbnail)
    this._addItem(item)
  }

  _itemAt(pointerX, pointerY) {
    camera := this._mapCamera()
    loop this._items.Length {
      item := this._items[this._items.Length - A_Index + 1]
      if (item.Hwnd && this._contains(this._toScreen(camera, this._itemRect(item)), pointerX, pointerY))
        return item
    }
    return 0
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
}
