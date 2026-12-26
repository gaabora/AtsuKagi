#Include ..\..\lib\WindowLook.ahk
#Include ..\..\lib\Animation.ahk
#Include ..\..\lib\WindowThumbnail.ahk

; The dock: a bar at an edge of the primary monitor with the windows of the active workspace, and the requests of windows of other workspaces that wanted the focus.
; One layered window draws all of it (LayeredCanvas): a dark glass panel with round corners and a light rim, the icons, which grow under the pointer, a dot of the window color under the active window, a label, and a bounce for a new request. A second window under the panel blurs what is behind it (setting Glass, not in a remote session).
; The window never takes the focus (WS_EX_NOACTIVATE), so it is in no workspace, and WinDrag and the borders leave it alone (tool window). Windows draws the preview (DWM thumbnail).
; Its only regular work is a look at the pointer (POLL_MS), because Windows has no event for "the pointer rests at the edge". It reads the windows only when it shows itself. A frame timer runs only while something moves.
class WorkspaceDock {
  static POLL_MS := 150
  ; The pointer rests this long at the edge before the dock comes, so a quick way to a tab or a menu at the edge does not open it.
  static REVEAL_MS := 300
  static HIDE_MS := 700
  ; A new request opens the dock this long, also without the pointer, and its icon bounces.
  static REQUEST_MS := 4000
  static BOUNCE_MS := 1800
  static REQUEST_COUNT := 5
  ; A window that flashes again and again bounces at most this often.
  static REPEAT_MS := 10000
  static SHOW_MS := 420
  static HIDE_ANIMATION_MS := 180
  static FRAME_MS := 10
  static PREVIEW_DELAY_MS := 450
  static PREVIEW_WIDTH := 320
  static PREVIEW_HEIGHT := 200
  static LABEL_WIDTH := 300
  static LABEL_HEIGHT := 26
  ; The gap between the panel and the edge of the screen.
  static MARGIN := 4
  ; The color of the active workspace on the overview button when that workspace has no color of its own.
  static ACCENT := 0x3D7EFF

  ; Called with a window and its workspace when the user clicks a request.
  OnOpen := 0
  ; Called when the user clicks the overview button.
  OnOverview := 0
  ; Returns true while the dock must stay away, for example while the overview is open.
  IsBlocked := 0
  ; Returns true while the dock must stay open, also without the pointer: above the overview (setting DockInOverview).
  IsHeld := 0
  ; Called with a window and its workspace before a click on a window or a request does its own work. Returns true when it did the work, for example the overview closed and opened the window.
  OnPick := 0
  ; (windowHwnd) puts the program of the window on all workspaces, or takes it off. IsProgramEverywhere(windowHwnd) tells which it is.
  OnProgramEverywhere := 0
  IsProgramEverywhere := 0
  ; (windowHwnd) puts the program of the window into the window rule of its workspace, or takes it out. ProgramWorkspaceOf(windowHwnd) gives the workspace of its rule, or 0.
  OnProgramWorkspace := 0
  ProgramWorkspaceOf := 0
  ; (windowHwnd) opens the card "Make a rule" for the window.
  OnMakeRule := 0
  ; Magnify: the size of the icon under the pointer, in percent of Size. 100 is off. OverviewButton: the first button opens the overview.
  ; View: "Icons", or "Stage": live pictures of the windows, and the window under the pointer comes above the others after StageDelay ms. StageSize: the width of a picture in pixels.
  Settings := {Edge: "left", Size: 40, AutoHide: true, Magnify: 150, Glass: true, OverviewButton: true, View: "Icons", StageSize: 160, StageDelay: 200, DeskColor: "Icon"}

  __New(switcher, windows) {
    this._switcher := switcher
    this._windows := windows
    this._gui := 0
    this._glass := 0
    this._glassBox := ""
    this._canvas := 0
    this._mark := 0
    this._markKey := ""
    this._place := 0          ; the window on the screen {X, Y, W, H}
    this._rect := 0           ; the panel at rest on the screen {Left, Top, Right, Bottom}
    this._metrics := 0
    this._rest := []          ; the middle of each icon at rest, along the edge
    this._panel := 0          ; the panel of the last frame, along the edge {A, Length}
    this._cells := []         ; the icons of the last frame {Entry, A, Length, Size}
    this._entries := []       ; {Hwnd, Workspace, Request, Minimized, Focused, Everywhere, Title, Color, Bitmap}
    this._bitmaps := Map()    ; window -> {Icon, Bitmap}
    this._thumbnails := Map() ; window -> its live picture on the dock, in the Stage view
    this._peekHwnd := 0       ; the window that came above the others in the Stage view
    this._stack := 0          ; the order of the windows before it came
    this._order := Map()      ; workspace -> windows in the order they came to the dock
    this._requests := []      ; {Hwnd, Workspace, At}, the newest first
    this._bounceAt := 0
    this._key := ""
    this._painted := ""
    this._isShown := false
    this._isTicking := false
    this._slideFrom := 0, this._slideTo := 0, this._slideStart := 0, this._slideMs := 0, this._slideEase := "Linear"
    this._hover := 0
    this._hovered := 0
    this._hoveredSince := 0
    this._preview := 0
    this._previewEntry := 0
    this._isMenuOpen := false
    this._edgeSince := 0
    this._awaySince := 0
    this._openUntil := 0
    this._pollTimer := ObjBindMethod(this, "_poll")
    this._frameTimer := ObjBindMethod(this, "_frame")
    this._refreshTimer := ObjBindMethod(this, "Refresh")
    this._mouseHandler := ObjBindMethod(this, "_onMouse")
    this._colorHandler := (*) => this._isShown && this.Refresh()
  }

  Start() {
    this._key := ""
    OnMessage(0x200, this._mouseHandler), OnMessage(0x202, this._mouseHandler), OnMessage(0x205, this._mouseHandler)
    WindowColors.Listeners.Push(this._colorHandler)
    SetTimer(this._pollTimer, WorkspaceDock.POLL_MS)
    this.Refresh()
  }

  Stop() {
    SetTimer(this._pollTimer, 0)
    SetTimer(this._frameTimer, 0)
    OnMessage(0x200, this._mouseHandler, 0), OnMessage(0x202, this._mouseHandler, 0), OnMessage(0x205, this._mouseHandler, 0)
    for idx, listener in WindowColors.Listeners {
      if (listener = this._colorHandler) {
        WindowColors.Listeners.RemoveAt(idx)
        break
      }
    }
    this._hidePreview()
    this._endPeek()
    this._releaseThumbnails()
    for each in [this._gui, this._glass, this._mark] {
      if (each)
        each.Destroy()
    }
    if (this._canvas)
      this._canvas.Dispose()
    for windowHwnd, cached in this._bitmaps
      DllCall("gdiplus\GdipDisposeImage", "Ptr", cached.Bitmap)
    this._bitmaps := Map()
    this._gui := 0, this._glass := 0, this._mark := 0, this._canvas := 0, this._rect := 0, this._glassBox := "", this._markKey := ""
    this._isShown := false, this._isTicking := false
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
    if ((this._isShown || A_TickCount < this._openUntil || this._isHeld()) && !this._isBlocked())
      this._show()
    else
      this._hide()
  }

  ; The room of the dock at its edge, in screen pixels, for the overview: {Edge, Size}.
  Room() {
    if (!this._metrics)
      this._entries := this._readEntries(), this._key := "", this._layout()
    return {Edge: this.Settings.Edge, Size: WorkspaceDock.MARGIN + this._metrics.Thickness}
  }

  ; Above the windows that came later, such as the overview. The dock belongs to the glass window, so the glass comes first.
  Raise() {
    for each in [this._glass, this._gui] {
      if (each)
        DllCall("SetWindowPos", "Ptr", each.Hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    }
  }

  _isBlocked() => (this.IsBlocked && this.IsBlocked.Call()) || (!this._isHeld() && this._windows.IsFullScreen(this._windows.Foreground()))
  _isHeld() => this.IsHeld && this.IsHeld.Call()

  ; A request is done when the user is on its workspace, or when its window closed.
  _dropHandled() {
    count := this._requests.Length
    loop count {
      idx := count - A_Index + 1
      workspace := this._switcher.WorkspaceOf(this._requests[idx].Hwnd)
      if (!this._windows.Exists(this._requests[idx].Hwnd) || workspace = 0 || workspace = this._switcher.Active)
        this._requests.RemoveAt(idx)
    }
  }

  _poll() {
    Critical
    if (this._isBlocked()) {
      this._hide(true)
      return
    }
    CoordMode("Mouse", "Screen")
    MouseGetPos(&pointerX, &pointerY)
    if (!this._isShown) {
      if (!this.Settings.AutoHide || A_TickCount < this._openUntil || this._isHeld()) {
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
    isInside := this._isInside(this._pointOf(pointerX, pointerY))
    if (isInside)
      this._tick()
    if (this._preview && this._preview.IsAuto && A_TickCount >= this._openUntil)
      this._hidePreview(), this._tick()
    ; The pointer on the card of a request keeps the dock, so a click on the card can open it.
    preview := this._preview
    isOnPreview := preview && pointerX >= preview.X && pointerX < preview.X + preview.W && pointerY >= preview.Y && pointerY < preview.Y + preview.H
    if (isInside || isOnPreview || !this.Settings.AutoHide || this._isMenuOpen || A_TickCount < this._openUntil || this._isHeld())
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
    entries := this._readEntries()
    key := this.Settings.Edge this.Settings.Size this.Settings.Magnify this.Settings.Glass this.Settings.View this.Settings.StageSize
    isListed := false
    for entry in entries {
      key .= "|" entry.Hwnd (entry.Request ? "r" : "")
      isListed := isListed || (!entry.Request && entry.Hwnd = this._peekHwnd)
    }
    ; Another workspace, or the window closed.
    if (this._peekHwnd && !isListed)
      this._endPeek()
    this._entries := entries
    if (key != this._key || !this._gui)
      this._key := key, this._layout()
    this._syncThumbnails()
    this._painted := ""
    if (!this._isShown) {
      this._isShown := true, this._awaySince := 0
      this._startSlide(1)
    } else
      this._tick()
    this._updateMark()
  }

  ; immediate: no animation, for a full screen window or the overview.
  _hide(immediate:=false) {
    if (this._isShown) {
      this._hidePreview()
      this._endPeek()
      this._isShown := false
      if (immediate)
        this._slideMs := 0, this._slideFrom := 0, this._slideTo := 0
      this._startSlide(0, immediate)
    }
    this._edgeSince := 0, this._awaySince := 0
    this._updateMark()
  }

  _startSlide(target, immediate:=false) {
    if (!this._gui)
      return
    from := this._slideValue(Animation.Now())
    this._slideFrom := from, this._slideTo := target, this._slideStart := Animation.Now()
    this._slideMs := immediate || !Animation.Enabled() ? 0 : target ? WorkspaceDock.SHOW_MS : WorkspaceDock.HIDE_ANIMATION_MS
    this._slideEase := target ? "Spring" : "EaseIn"
    if (target) {
      ; The first frame is ready before the window shows, so nothing blinks.
      this._painted := ""
      this._frame()
      DllCall("ShowWindow", "Ptr", this._gui.Hwnd, "Int", 4)
      if (this._glass)
        DllCall("ShowWindow", "Ptr", this._glass.Hwnd, "Int", 4)
    }
    this._tick()
    if (!this._slideMs)
      this._frame()
  }

  _slideValue(now) {
    progress := this._slideMs > 0 ? Min(1, (now - this._slideStart) / this._slideMs) : 1
    return this._slideFrom + (this._slideTo - this._slideFrom) * Animation.%this._slideEase%(progress)
  }

  _tick() {
    if (this._isTicking || !this._gui)
      return
    this._isTicking := true
    SetTimer(this._frameTimer, WorkspaceDock.FRAME_MS)
  }

  _frame() {
    Critical
    try this._nextFrame()
    catch Error as err {
      ; A window that came above the others for a moment must not stay there.
      this._endPeek()
      throw err
    }
  }

  _nextFrame() {
    if (!this._gui) {
      SetTimer(this._frameTimer, 0), this._isTicking := false
      return
    }
    now := Animation.Now()
    isSliding := this._slideMs > 0 && now - this._slideStart < this._slideMs
    slide := this._slideValue(now)
    if (!isSliding && this._slideTo = 0) {
      SetTimer(this._frameTimer, 0), this._isTicking := false
      DllCall("ShowWindow", "Ptr", this._gui.Hwnd, "Int", 0)
      if (this._glass)
        DllCall("ShowWindow", "Ptr", this._glass.Hwnd, "Int", 0)
      ; The pictures stay: a picture takes about 20 ms to register (2026-12-25), and a hidden window draws none.
      this._hover := 0, this._hovered := 0, this._painted := ""
      return
    }
    CoordMode("Mouse", "Screen")
    MouseGetPos(&pointerX, &pointerY)
    point := this._pointOf(pointerX, pointerY)
    isInside := this._isShown && this._isInside(point)
    target := isInside && this._metrics.Grow > 1 ? 1 : 0
    this._hover := Abs(target - this._hover) < 0.03 ? target : this._hover + (target - this._hover) * 0.3
    elapsed := A_TickCount - this._bounceAt
    bounce := this._requests.Length && elapsed < WorkspaceDock.BOUNCE_MS && Animation.Enabled() ? Animation.Bounce(elapsed / WorkspaceDock.BOUNCE_MS) : 0
    hovered := isInside ? this._cellAt(point.Along) : 0
    isStage := this._metrics.Stage
    if (hovered != this._hovered) {
      this._hovered := hovered, this._hoveredSince := A_TickCount
      this._hidePreview()
    } else if (!isStage && hovered && !hovered.Overview && !this._previewEntry && !isSliding && A_TickCount - this._hoveredSince >= WorkspaceDock.PREVIEW_DELAY_MS)
      this._showPreview(hovered)
    if (isStage)
      this._updatePeek(hovered)
    newest := this._requests.Length && A_TickCount < this._openUntil && !hovered ? this._newestRequestEntry() : 0
    ; A new request shows the live picture of its window next to its icon, also without the pointer. A minimized window has no picture, so it keeps the label.
    if (!isStage && newest && !newest.Minimized && !this._previewEntry && !isSliding)
      this._showPreview(newest, true)
    label := hovered && !this._previewEntry ? hovered : newest && !this._previewEntry ? newest : 0
    key := Round(slide, 3) "|" Round(this._hover, 2) "|" (this._hover ? Round(point.Along) : "") "|" Round(bounce, 2) "|" (label ? (label.Overview ? -1 : label.Hwnd) : 0)
    if (key != this._painted)
      this._paint(slide, bounce, this._hover ? point.Along : "", label), this._painted := key
    if (!isSliding && !isInside && this._hover = 0 && !bounce)
      SetTimer(this._frameTimer, 0), this._isTicking := false
  }

  ; The windows of the active workspace without their dialogs, in the order they came, then the requests. Each one with its color and its picture.
  _readEntries() {
    active := this._switcher.Active, foreground := this._windows.Foreground()
    list := [], shown := Map(), known := Map()
    all := Map()
    for window in this._switcher.Read() {
      all[window.Hwnd] := window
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
    if (this.Settings.OverviewButton)
      entries.Push({Hwnd: 0, Overview: true, Workspace: active, Request: false, Minimized: false, Focused: false, Everywhere: false, Title: "Workspaces", Color: 0x3D7EFF, Bitmap: 0})
    for windowHwnd in order {
      window := shown[windowHwnd]
      entries.Push({Hwnd: windowHwnd, Overview: false, Workspace: active, Request: false, Minimized: window.Minimized, Focused: windowHwnd = foreground, Everywhere: window.Everywhere, Title: this._windows.TitleOf(windowHwnd)})
    }
    for request in this._requests
      entries.Push({Hwnd: request.Hwnd, Overview: false, Workspace: request.Workspace, Request: true, Minimized: all.Has(request.Hwnd) && all[request.Hwnd].Minimized, Focused: false, Everywhere: false, Title: this._windows.TitleOf(request.Hwnd)})
    used := Map()
    for entry in entries {
      if (entry.Overview)
        continue
      entry.Color := WindowColors.Of(entry.Hwnd)
      entry.Bitmap := this._bitmapOf(entry.Hwnd)
      used[entry.Hwnd] := true
    }
    for windowHwnd, cached in this._bitmaps.Clone() {
      if (!used.Has(windowHwnd))
        DllCall("gdiplus\GdipDisposeImage", "Ptr", cached.Bitmap), this._bitmaps.Delete(windowHwnd)
    }
    return entries
  }

  _bitmapOf(windowHwnd) {
    icon := this._windows.IconOf(windowHwnd, true)
    cached := this._bitmaps.Get(windowHwnd, 0)
    if (cached && cached.Icon = icon)
      return cached.Bitmap
    if (cached)
      DllCall("gdiplus\GdipDisposeImage", "Ptr", cached.Bitmap)
    bitmap := LayeredPaint.IconBitmap(icon)
    this._bitmaps[windowHwnd] := {Icon: icon, Bitmap: bitmap}
    return bitmap
  }

  _newestRequestEntry() {
    for entry in this._entries {
      if (entry.Request && entry.Hwnd = this._requests[1].Hwnd)
        return entry
    }
    return 0
  }

  ; The sizes, the window and the icons at rest. The window has room for the grown icons, the bounce and a label; its empty pixels let the clicks through.
  _layout() {
    isStage := this.Settings.View = "Stage", isVertical := this.Settings.Edge = "left" || this.Settings.Edge = "right"
    size := this.Settings.Size, grow := isStage ? 1 : Max(1, this.Settings.Magnify / 100)
    pad := Round(size * 0.2), gap := Round(size * 0.18), monitor := this._monitor()
    this._metrics := {Size: size, Grow: grow, Pad: pad, Gap: gap, Separator: 2 * gap + 1, Stage: isStage, PictureAlong: size, PictureAcross: size}
    if (isStage)
      this._fitPictures(monitor, isVertical)
    thickness := this._metrics.PictureAcross + 2 * pad
    this._metrics.Thickness := thickness, this._metrics.Radius := isStage ? 14 : Round(thickness * 0.3)
    this._rest := []
    cursor := pad
    for entry in this._entries {
      if (this._startsGroup(A_Index))
        cursor += this._metrics.Separator
      length := this._lengthOf(entry)
      this._rest.Push(cursor + length / 2)
      cursor += length + gap
    }
    restLength := this._entries.Length ? cursor - gap + pad : 2 * pad + 100
    this._metrics.RestLength := restLength
    along := restLength + Round(size * (grow - 1) * 2.6) + (isVertical ? 40 : WorkspaceDock.LABEL_WIDTH)
    along := Min(along, isVertical ? monitor.Height : monitor.Width)
    away := WorkspaceDock.MARGIN + thickness + Round(size * (grow - 1)) + Round(size * 0.6) + 12 + (isVertical ? WorkspaceDock.LABEL_WIDTH : WorkspaceDock.LABEL_HEIGHT + 8)
    this._metrics.Along := along, this._metrics.Away := away
    width := isVertical ? away : along, height := isVertical ? along : away
    switch this.Settings.Edge {
      case "top": this._place := {X: monitor.Left + (monitor.Width - width) // 2, Y: monitor.Top, W: width, H: height}
      case "bottom": this._place := {X: monitor.Left + (monitor.Width - width) // 2, Y: monitor.Top + monitor.Height - height, W: width, H: height}
      case "right": this._place := {X: monitor.Left + monitor.Width - width, Y: monitor.Top + (monitor.Height - height) // 2, W: width, H: height}
      default: this._place := {X: monitor.Left, Y: monitor.Top + (monitor.Height - height) // 2, W: width, H: height}
    }
    restStart := (along - restLength) / 2
    loop this._rest.Length
      this._rest[A_Index] += restStart
    box := this._box(restStart, WorkspaceDock.MARGIN, restLength, thickness)
    this._rect := {Left: this._place.X + box[1], Top: this._place.Y + box[2], Right: this._place.X + box[1] + box[3], Bottom: this._place.Y + box[2] + box[4]}
    this._panel := {A: restStart, Length: restLength}
    this._makeWindows()
    if (!this._canvas || this._canvas.Width != width || this._canvas.Height != height) {
      if (this._canvas)
        this._canvas.Dispose()
      this._canvas := LayeredCanvas(width, height)
    }
    if (this._glass)
      DllCall("SetWindowPos", "Ptr", this._glass.Hwnd, "Ptr", 0, "Int", this._place.X, "Int", this._place.Y, "Int", width, "Int", height, "UInt", 0x14)
    this._glassBox := ""
  }

  ; Stage view: a picture has the shape of the monitor and is StageSize wide. With many windows the pictures get smaller, so that all of them fit along the edge.
  _fitPictures(monitor, isVertical) {
    metrics := this._metrics
    width := this.Settings.StageSize, height := width * monitor.Height / monitor.Width
    along := isVertical ? height : width, across := isVertical ? width : height
    fixed := 2 * metrics.Pad, count := 0
    for entry in this._entries {
      fixed += (A_Index > 1 ? metrics.Gap : 0) + (this._startsGroup(A_Index) ? metrics.Separator : 0) + (entry.Overview ? metrics.Size : 0)
      count += !entry.Overview
    }
    room := (isVertical ? monitor.Height : monitor.Width - WorkspaceDock.LABEL_WIDTH) - 40
    if (count && fixed + count * along > room) {
      scale := Max(0.2, (room - fixed) / (count * along))
      along *= scale, across *= scale
    }
    metrics.PictureAlong := Round(along), metrics.PictureAcross := Max(metrics.Size, Round(across))
  }

  ; The room of an entry along the edge at rest.
  _lengthOf(entry) => this._metrics.Stage && !entry.Overview ? this._metrics.PictureAlong : this._metrics.Size

  _makeWindows() {
    isGlass := this.Settings.Glass && !DllCall("GetSystemMetrics", "Int", 0x1000)
    if (this._gui && !!this._glass = isGlass)
      return
    ; The pictures belong to the old window.
    this._releaseThumbnails()
    for each in [this._gui, this._glass] {
      if (each)
        each.Destroy()
    }
    this._glass := 0
    owner := ""
    if (isGlass) {
      ; Clicks go through it (WS_EX_TRANSPARENT). Its black is the blur of the windows behind it (ACCENT_ENABLE_BLURBEHIND through WCA_ACCENT_POLICY).
      this._glass := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08000020", "Haribol dock glass")
      this._glass.BackColor := "000000"
      accent := Buffer(16, 0), NumPut("Int", 3, accent)
      data := Buffer(A_PtrSize * 3, 0)
      NumPut("Int", 19, data, 0), NumPut("Ptr", accent.Ptr, data, A_PtrSize), NumPut("UPtr", accent.Size, data, A_PtrSize * 2)
      DllCall("SetWindowCompositionAttribute", "Ptr", this._glass.Hwnd, "Ptr", data)
      this._glass.Show("Hide NA")
      ; The dock belongs to the glass window, so it always stays above it.
      owner := " +Owner" this._glass.Hwnd
    }
    ; WS_EX_NOACTIVATE | WS_EX_LAYERED.
    this._gui := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08080000" owner, "Haribol dock")
    this._glassBox := ""
  }

  ; A box given along the edge (a) and away from it (d), on the canvas.
  _box(along, away, alongLength, awayLength) {
    switch this.Settings.Edge {
      case "top": return [along, away, alongLength, awayLength]
      case "bottom": return [along, this._metrics.Away - away - awayLength, alongLength, awayLength]
      case "right": return [this._metrics.Away - away - awayLength, along, awayLength, alongLength]
      default: return [away, along, awayLength, alongLength]
    }
  }

  ; A point of the screen as {Along, Away} on the canvas.
  _pointOf(screenX, screenY) {
    if (!this._place)
      return {Along: -1, Away: -1}
    x := screenX - this._place.X, y := screenY - this._place.Y
    switch this.Settings.Edge {
      case "top": return {Along: x, Away: y}
      case "bottom": return {Along: x, Away: this._place.H - y}
      case "right": return {Along: y, Away: this._place.W - x}
      default: return {Along: y, Away: x}
    }
  }

  _isInside(point) {
    if (!this._panel || !this._metrics)
      return false
    metrics := this._metrics
    return point.Along >= this._panel.A - 10 && point.Along < this._panel.A + this._panel.Length + 10 && point.Away >= -2 && point.Away < WorkspaceDock.MARGIN + metrics.Thickness + metrics.Size * (metrics.Grow - 1) * this._hover + 10
  }

  _cellAt(along) {
    for cell in this._cells {
      if (along >= cell.A && along < cell.A + cell.Length)
        return cell.Entry
    }
    return 0
  }

  ; One frame. slide: 0 away beyond the edge, 1 in place (a spring goes a little past 1). pointer: the place of the pointer along the edge, or "" when the icons keep their size.
  _paint(slide, bounce, pointer, label) {
    metrics := this._metrics, canvas := this._canvas
    size := metrics.Size, pad := metrics.Pad, gap := metrics.Gap, thickness := metrics.Thickness
    canvas.Clear()
    ; Icons near the pointer grow, along a bell curve over about three icons.
    sizes := [], total := 2 * pad
    for entry in this._entries {
      grown := pointer = "" ? this._lengthOf(entry) : size * (1 +(metrics.Grow - 1) * this._hover * Exp(-((this._rest[A_Index] - pointer) / (size * 1.5)) ** 2))
      sizes.Push(grown)
      total += grown + (A_Index > 1 ? gap : 0)
      if (this._startsGroup(A_Index))
        total += metrics.Separator
    }
    if (!this._entries.Length)
      total := metrics.RestLength
    start := (metrics.Along - total) / 2
    away := WorkspaceDock.MARGIN - (1 - slide) * (WorkspaceDock.MARGIN + thickness + size * metrics.Grow)
    this._panel := {A: start, Length: total}
    this._fade := Max(0, Min(1, slide * 1.6))
    panel := this._box(start, away, total, thickness)
    canvas.Shadow(panel[1], panel[2], panel[3], panel[4], metrics.Radius, 8, 70)
    ; DeskColor Dock: a light tint and the rim of the panel in the color of the active workspace. The tint stays dark, so the white text stays readable.
    deskColor := this.Settings.DeskColor = "Dock" ? this._deskColor() : -1
    fill := deskColor >= 0 ? WorkspaceDock._mix(0x1C1C22, deskColor, 0.18) : 0x1C1C22
    canvas.FillRound(panel[1], panel[2], panel[3], panel[4], metrics.Radius, (this._glass ? 0xA0000000 : 0xEB000000) | fill)
    canvas.StrokeRound(panel[1] + 0.5, panel[2] + 0.5, panel[3] - 1, panel[4] - 1, metrics.Radius, deskColor >= 0 ? 0xB0000000 | deskColor : 0x40FFFFFF, deskColor >= 0 ? 1.5 : 1)
    this._updateGlass(panel, metrics.Radius)
    this._cells := []
    cursor := start + pad, labelBox := 0
    for entry in this._entries {
      if (this._startsGroup(A_Index)) {
        line := this._box(cursor + gap, away + pad, 1, thickness - 2 * pad)
        canvas.FillRound(line[1], line[2], line[3], line[4], 0, 0x50FFFFFF)
        cursor += metrics.Separator
      }
      grown := sizes[A_Index]
      ; The entries stay while the dock slides away after a click on a request, and the request is gone then.
      lift := bounce && entry.Request && this._requests.Length && entry.Hwnd = this._requests[1].Hwnd ? bounce * size * 0.6 : 0
      ; A picture of the Stage view, and the overview button among them, is in the middle across the panel.
      across := metrics.Stage && !entry.Overview ? metrics.PictureAcross : grown
      icon := this._box(cursor, away + pad + lift + (metrics.Stage ? (metrics.PictureAcross - across) / 2 : 0), grown, across)
      this._drawIcon(entry, icon, grown)
      if (entry.Focused) {
        dot := this._box(cursor + grown / 2 - 2.5, away + pad / 2 - 2.5, 5, 5)
        canvas.FillRound(dot[1], dot[2], 5, 5, 2.5, 0xFF000000 | WorkspaceDock._lighter(entry.Color))
      }
      this._cells.Push({Entry: entry, A: cursor - gap / 2, Length: grown + gap})
      if (label = entry)
        labelBox := {Along: cursor + grown / 2, Away: away + pad + lift + across + 8}
      cursor += grown + gap
    }
    if (!this._entries.Length)
      canvas.DrawText("No windows", panel[1], panel[2], panel[3], panel[4], 0xC0FFFFFF, 13, 1)
    if (labelBox)
      this._drawLabel(label, labelBox)
    canvas.Commit(this._gui.Hwnd, this._place.X, this._place.Y, Round(255 * this._fade))
  }

  ; A thin line comes before the first window after the overview button, and before the first request.
  _startsGroup(index) {
    if (index < 2)
      return false
    entry := this._entries[index], previous := this._entries[index - 1]
    return entry.Overview != previous.Overview || entry.Request != previous.Request
  }

  _drawIcon(entry, box, grown) {
    if (entry.Overview)
      this._drawOverviewIcon(box, grown)
    else if (this._metrics.Stage)
      this._drawStageCard(entry, box)
    else
      this._drawWindowIcon(entry, box, grown)
  }

  ; Stage view: a dark card with the live picture of the window, a light rim for the active one. A minimized window, or one without a picture, has its icon there.
  _drawStageCard(entry, box) {
    canvas := this._canvas
    canvas.FillRound(box[1], box[2], box[3], box[4], 6, 0xFF2A2A31)
    canvas.StrokeRound(box[1] + 0.5, box[2] + 0.5, box[3] - 1, box[4] - 1, 6, entry.Focused ? 0xB0FFFFFF : 0x30FFFFFF)
    thumbnail := this._thumbnails.Get(entry.Hwnd, 0)
    picture := thumbnail ? WindowThumbnail.Fit(thumbnail, box[1] + 3, box[2] + 3, box[3] - 6, box[4] - 6) : 0
    if (picture) {
      WindowThumbnail.Show(thumbnail, picture.Left, picture.Top, picture.Right, picture.Bottom, true, 0, this._fade)
      return
    }
    side := Min(box[3], box[4]) * 0.55
    this._drawWindowIcon(entry, [box[1] + (box[3] - side) / 2, box[2] + (box[4] - side) / 2, side, side], side)
  }

  ; The icon, or a tile of the window color with the first letter of the title. A minimized window is pale.
  _drawWindowIcon(entry, box, grown) {
    opacity := entry.Minimized ? 0.45 : 1
    if (entry.Bitmap) {
      this._canvas.DrawBitmap(entry.Bitmap, box[1], box[2], box[3], box[4], opacity)
      return
    }
    alpha := Round(255 * opacity) << 24
    this._canvas.FillRoundGradient(box[1], box[2], box[3], box[4], grown * 0.22, alpha | WorkspaceDock._lighter(entry.Color), alpha | entry.Color)
    this._canvas.DrawText(SubStr(entry.Title, 1, 1), box[1], box[2], box[3], box[4], alpha | 0xFFFFFF, Round(grown * 0.5), 1, true)
  }

  ; The overview button: the eight workspaces as dots around the empty middle of the map. The active workspace is a big tile in its place, in the color of that workspace (setting DeskColor Icon) or in the accent color.
  _drawOverviewIcon(box, grown) {
    canvas := this._canvas, left := box[1], top := box[2], radius := grown * 0.22
    canvas.FillRound(left, top, grown, grown, radius, 0xFF2B2E36)
    canvas.StrokeRound(left + 0.5, top + 0.5, grown - 1, grown - 1, radius, 0x30FFFFFF)
    dot := grown * 0.105, tile := grown * 0.3
    deskColor := this.Settings.DeskColor = "Icon" ? this._deskColor() : -1
    ; Directions are bits: up 1, right 2, down 4, left 8.
    for direction, workspace in WorkspaceSwitcher.BY_DIRECTION {
      across := !!(direction & 2) - !!(direction & 8), down := !!(direction & 4) - !!(direction & 1)
      if (workspace = this._switcher.Active)
        canvas.FillRound(left + grown * (0.5 + across * 0.24) - tile / 2, top + grown * (0.5 + down * 0.24) - tile / 2, tile, tile, tile * 0.27, 0xFF000000 | (deskColor >= 0 ? deskColor : WorkspaceDock.ACCENT))
      else
        canvas.FillRound(left + grown * (0.5 + across * 0.3) - dot / 2, top + grown * (0.5 + down * 0.3) - dot / 2, dot, dot, dot / 2, 0x6BFFFFFF)
    }
  }

  ; The color (RRGGBB as a number) that the user gave the active workspace, -1 when it has none.
  _deskColor(workspace:=0) {
    look := this._switcher.LookOf(workspace ? workspace : this._switcher.Active)
    return look.Color != "" ? Integer("0x" look.Color) : -1
  }
  ; A round label next to the icon, away from the edge. A request shows the name of its workspace and a dot of its color.
  _drawLabel(entry, place) {
    canvas := this._canvas, height := WorkspaceDock.LABEL_HEIGHT
    text := (entry.Request ? this._workspaceName(entry.Workspace) ": " : "") (entry.Title != "" ? entry.Title : "Window")
    dotRoom := entry.Request ? 14 : 0
    width := Min(WorkspaceDock.LABEL_WIDTH, canvas.TextWidth(text, 13) + 22 + dotRoom)
    isVertical := this.Settings.Edge = "left" || this.Settings.Edge = "right"
    alongLength := isVertical ? height : width, awayLength := isVertical ? width : height
    along := Max(2, Min(place.Along - alongLength / 2, this._metrics.Along - alongLength - 2))
    box := this._box(along, place.Away, alongLength, awayLength)
    canvas.Shadow(box[1], box[2], box[3], box[4], height / 2, 5, 60)
    canvas.FillRound(box[1], box[2], box[3], box[4], height / 2, 0xEE26262C)
    canvas.StrokeRound(box[1] + 0.5, box[2] + 0.5, box[3] - 1, box[4] - 1, height / 2, 0x38FFFFFF)
    if (entry.Request)
      canvas.FillRound(box[1] + 11, box[2] + height / 2 - 4, 8, 8, 4, 0xFF000000 | entry.Color)
    canvas.DrawText(text, box[1] + 11 + dotRoom, box[2], box[3] - 22 - dotRoom, box[4], 0xFFEDEDED, 13)
  }

  ; The blur window follows the panel, with the same round corners.
  _updateGlass(panel, radius) {
    if (!this._glass)
      return
    key := Round(panel[1]) "," Round(panel[2]) "," Round(panel[3]) "," Round(panel[4])
    if (key = this._glassBox)
      return
    this._glassBox := key
    region := DllCall("CreateRoundRectRgn", "Int", Round(panel[1]), "Int", Round(panel[2]), "Int", Round(panel[1] + panel[3]) + 1, "Int", Round(panel[2] + panel[4]) + 1, "Int", radius * 2, "Int", radius * 2, "Ptr")
    DllCall("SetWindowRgn", "Ptr", this._glass.Hwnd, "Ptr", region, "Int", true)
  }

  ; share 0..1 of the second color.
  static _mix(color, other, share) {
    mixed := 0
    loop 3 {
      shift := (A_Index - 1) * 8
      mixed |= Round(((color >> shift) & 0xFF) * (1 - share) + ((other >> shift) & 0xFF) * share) << shift
    }
    return mixed
  }

  static _lighter(color) {
    red := (color >> 16) & 0xFF, green := (color >> 8) & 0xFF, blue := color & 0xFF
    return Round(red + (255 - red) * 0.35) << 16 | Round(green + (255 - green) * 0.35) << 8 | Round(blue + (255 - blue) * 0.35)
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

  ; A small strip at the edge while requests wait and the dock is away: in the color of the workspace of the newest request, else of its window.
  _updateMark() {
    isWanted := this._requests.Length && !this._isShown && !this._isBlocked()
    color := isWanted && this.Settings.DeskColor != "Off" ? this._deskColor(this._requests[1].Workspace) : -1
    color := isWanted && color < 0 ? WindowColors.Of(this._requests[1].Hwnd) : color
    key := isWanted ? this.Settings.Edge color : ""
    if (key = this._markKey)
      return
    this._markKey := key
    if (!isWanted) {
      if (this._mark)
        DllCall("ShowWindow", "Ptr", this._mark.Hwnd, "Int", 0)
      return
    }
    ; Clicks go through it: WS_EX_LAYERED with WS_EX_TRANSPARENT.
    if (!this._mark)
      this._mark := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08080020", "Haribol dock mark")
    isVertical := this.Settings.Edge = "left" || this.Settings.Edge = "right"
    width := isVertical ? 5 : 80, height := isVertical ? 80 : 5
    place := this._placeOf(width, height), canvas := LayeredCanvas(width, height)
    canvas.FillRound(0, 0, width, height, 2.5, 0xF0000000 | color)
    canvas.Commit(this._mark.Hwnd, place.X, place.Y)
    canvas.Dispose()
    DllCall("ShowWindow", "Ptr", this._mark.Hwnd, "Int", 4)
  }

  ; A card with the title and the live picture of the window, next to its icon, beyond the grown icons. A click on it is a click on the icon. isAuto: the smaller card of a new request, beyond its bounce too.
  _showPreview(entry, isAuto:=false) {
    this._hidePreview()
    ; By the window: the cells can be from the frame before a new read of the windows. A window without a cell yet waits for the next frame.
    along := ""
    for cell in this._cells
      along := cell.Entry.Hwnd = entry.Hwnd ? cell.A + cell.Length / 2 : along
    if (along = "")
      return
    scale := isAuto ? 0.75 : 1
    width := Round(WorkspaceDock.PREVIEW_WIDTH * scale), inner := width - 20
    preview := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x08000000 +Owner" this._gui.Hwnd, "Haribol dock preview")
    preview.BackColor := "1C1C22"
    preview.SetFont("s9 cEDEDED", "Segoe UI")
    preview.Add("Text", "x10 y8 w" inner " h18 0x4000 BackgroundTrans", (entry.Request ? this._workspaceName(entry.Workspace) ": " : "") this._windows.TitleOf(entry.Hwnd))
    height := 34, thumbnail := 0
    ; Windows has no picture of a minimized window, only a white card.
    if (!entry.Minimized) {
      thumbnail := WindowThumbnail.Register(preview.Hwnd, entry.Hwnd)
      size := thumbnail ? WindowThumbnail.SourceSize(thumbnail) : 0
      if (size && size.Width && size.Height) {
        pictureHeight := Min(Round(WorkspaceDock.PREVIEW_HEIGHT * scale), Round(inner * size.Height / size.Width))
        picture := WindowThumbnail.Fit(thumbnail, 10, 32, inner, pictureHeight)
        WindowThumbnail.Show(thumbnail, picture.Left, picture.Top, picture.Right, picture.Bottom)
        height += pictureHeight + 10
      }
    }
    metrics := this._metrics, place := this._place
    away := WorkspaceDock.MARGIN + metrics.Thickness + metrics.Size * (metrics.Grow - 1) + 10 + (isAuto ? Round(metrics.Size * 0.6) : 0)
    switch this.Settings.Edge {
      case "top": x := place.X + along - width // 2, y := place.Y + away
      case "bottom": x := place.X + along - width // 2, y := place.Y + place.H - away - height
      case "right": x := place.X + place.W - away - width, y := place.Y + along - height // 2
      default: x := place.X + away, y := place.Y + along - height // 2
    }
    monitor := this._monitor()
    x := Max(monitor.Left, Min(x, monitor.Left + monitor.Width - width)), y := Max(monitor.Top, Min(y, monitor.Top + monitor.Height - height))
    preview.Show("NA Hide x" x " y" y " w" width " h" height)
    WinSetRegion("0-0 W" width " H" height " R16-16", preview.Hwnd)
    preview.Show("NA")
    this._preview := {Gui: preview, Thumbnail: thumbnail, IsAuto: isAuto, X: x, Y: y, W: width, H: height}, this._previewEntry := entry
    this._painted := ""
  }

  _hidePreview() {
    if (this._preview) {
      WindowThumbnail.Release(this._preview.Thumbnail)
      this._preview.Gui.Destroy()
      this._painted := ""
    }
    this._preview := 0, this._previewEntry := 0
  }

  ; Stage view: each window has its live picture on the dock while the dock is open. Windows has no picture of a minimized window.
  _syncThumbnails() {
    used := Map()
    if (this._metrics.Stage) {
      for entry in this._entries {
        if (entry.Overview || entry.Minimized)
          continue
        used[entry.Hwnd] := true
        if (!this._thumbnails.Has(entry.Hwnd))
          this._thumbnails[entry.Hwnd] := WindowThumbnail.Register(this._gui.Hwnd, entry.Hwnd)
      }
    }
    for windowHwnd, thumbnail in this._thumbnails.Clone() {
      if (!used.Has(windowHwnd))
        WindowThumbnail.Release(thumbnail), this._thumbnails.Delete(windowHwnd)
    }
  }

  _releaseThumbnails() {
    for windowHwnd, thumbnail in this._thumbnails
      WindowThumbnail.Release(thumbnail)
    this._thumbnails := Map()
  }

  ; Stage view: the window under the pointer comes above the other windows after it rests StageDelay ms there; after that the next one comes at once, so nothing blinks between them.
  _updatePeek(hovered) {
    if (!hovered || hovered.Overview || hovered.Request || hovered.Minimized) {
      this._endPeek()
      return
    }
    if (hovered.Hwnd != this._peekHwnd && (this._peekHwnd || A_TickCount - this._hoveredSince >= this.Settings.StageDelay))
      this._peekAt(hovered.Hwnd)
  }

  ; The window comes above the others without the focus. The order of the windows from before the first one is kept, so each one can go back exactly. A window on top of all stays where it is.
  _peekAt(windowHwnd) {
    previous := this._peekHwnd
    if (!this._stack)
      this._stack := this._windows.ZOrder()
    ; The new one comes first, so the windows below never show between the two.
    if (!this._windows.IsPinned(windowHwnd))
      this._windows.Raise(windowHwnd, false)
    this._peekHwnd := windowHwnd
    if (previous)
      this._putBack(previous)
  }

  ; isKept: the user clicked the window, so it stays in front. A window that got the focus in the meantime stays too.
  _endPeek(isKept:=false) {
    if (this._peekHwnd && !isKept && this._windows.Foreground() != this._peekHwnd)
      this._putBack(this._peekHwnd)
    this._peekHwnd := 0, this._stack := 0
  }

  ; Directly under the nearest window that was above it before, and that is still there. A window that was the top one goes under the window that came forward now.
  _putBack(windowHwnd) {
    if (!this._windows.Exists(windowHwnd) || this._windows.IsPinned(windowHwnd))
      return
    for idx, stacked in this._stack {
      if (stacked != windowHwnd)
        continue
      loop idx - 1 {
        above := this._stack[idx - A_Index]
        if (above != this._peekHwnd && this._windows.Exists(above) && !this._windows.IsPinned(above))
          return this._windows.PutBelow(windowHwnd, above)
      }
      if (this._peekHwnd != windowHwnd)
        this._windows.PutBelow(windowHwnd, this._peekHwnd)
      return
    }
  }

  ; Moves start the frames; a release of a button on an icon clicks it.
  _onMouse(wParam, lParam, msg, windowHwnd) {
    if (this._preview && windowHwnd = this._preview.Gui.Hwnd) {
      ; Later, because the click destroys the card that gets this message.
      entry := this._previewEntry
      if (msg = 0x202)
        SetTimer(() => this._onClick(entry), -1)
      return 0
    }
    if (!this._gui || windowHwnd != this._gui.Hwnd)
      return
    if (msg = 0x200) {
      this._tick()
      return
    }
    ; The canvas is the client area. Signed, a window can reach beyond a monitor.
    canvasX := lParam << 48 >> 48, canvasY := lParam << 32 >> 48
    entry := this._cellAt(this._pointOf(this._place.X + canvasX, this._place.Y + canvasY).Along)
    if (!entry)
      return 0
    if (msg = 0x202)
      this._onClick(entry)
    else if (!entry.Overview)
      this._onContextMenu(entry)
    return 0
  }

  ; Like a button of the taskbar: the active window minimizes, another one comes. A request goes to its workspace.
  _onClick(entry, *) {
    if (entry.Overview) {
      this._hide()
      if (this.OnOverview)
        this.OnOverview.Call()
      return
    }
    if (this.OnPick && this.OnPick.Call(entry.Hwnd, entry.Workspace)) {
      this._forget(entry.Hwnd)
      return
    }
    if (entry.Request) {
      this._open(entry)
      return
    }
    if (this._metrics.Stage) {
      ; The window that came forward stays there and gets the focus.
      this._endPeek(this._peekHwnd = entry.Hwnd)
      this._windows.Focus(entry.Hwnd)
    } else if (!entry.Minimized && this._windows.Foreground() = entry.Hwnd)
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

  ; The commands of the overview menu that make sense without the map, and the color of the window.
  _onContextMenu(entry) {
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
      if (this.OnProgramEverywhere) {
        commands.Add("Always for this program", (*) => this.OnProgramEverywhere.Call(windowHwnd))
        if (this.IsProgramEverywhere && this.IsProgramEverywhere.Call(windowHwnd))
          commands.Check("Always for this program")
      }
      if (this.OnProgramWorkspace && entry.Workspace >= 1) {
        ruled := this.ProgramWorkspaceOf ? this.ProgramWorkspaceOf.Call(windowHwnd) : 0
        label := ruled && ruled != entry.Workspace ? "Always open on " StrReplace(this._workspaceName(ruled), "&", "&&") : "Always open on this workspace"
        commands.Add(label, (*) => this.OnProgramWorkspace.Call(windowHwnd))
        if (ruled)
          commands.Check(label)
      }
      if (this.OnMakeRule)
        commands.Add("Make a rule...", (*) => this.OnMakeRule.Call(windowHwnd))
      targets := Menu()
      loop 8 {
        if (A_Index != this._switcher.Active)
          targets.Add(StrReplace(this._workspaceName(A_Index), "&", "&&"), ((workspace, *) => this._switcher.MoveWindow(windowHwnd, workspace)).Bind(A_Index))
      }
      commands.Add("Move to", targets)
    }
    WindowColors.AddMenu(commands, windowHwnd)
    if (!entry.Request) {
      commands.Add()
      commands.Add("Close", (*) => this._windows.Close(windowHwnd))
    }
    ; A menu needs the focus. Give it back afterwards to the window that had it, when the command left that window on the screen.
    before := this._windows.Foreground()
    this._isMenuOpen := true
    this._hidePreview()
    this._endPeek()
    ; A thread of a message monitor is critical, and a critical thread does not start the command of a menu item.
    Critical("Off")
    try commands.Show()
    finally this._isMenuOpen := false
    if (this._windows.ProcessOf(this._windows.Foreground()) = ProcessExist() && this._windows.IsShown(before))
      this._windows.Focus(before)
    SetTimer(this._refreshTimer, -250)
  }
}
