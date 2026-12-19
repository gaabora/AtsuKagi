#Include ..\lib\WindowEdgeSnap.ahk
#Include ..\lib\WindowInfo.ahk
#Include ..\lib\DragTrace.ahk

class WinDrag extends AKPlugin {
  _overlayGui := ""
  _snapPreviewGui := ""
  _moveGuides := Map()
  _infoTipGui := ""
  _infoTipTextCtrl := ""
  _lastInfoTipText := ""
  _infoTipVisible := false
  _snappedWindows := Map()
  windowState := {}
  _trace := 0
  ; The newest frame that waits for the dragged window, and the frame that the window got last.
  _dragTarget := 0
  _dragSent := 0
  _workspacePlugin := 0
  _servedAt := 0

  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "WinDrag",
        "title", "WinDrag",
        "description", "Enhanced window moving/resizing with drag from any place on window instead of titlebar/borders",
        "category", "Window Management"
      ),
      "page", Map(
        "description", "Configure drag-anywhere movement, resizing, snapping, and preview behavior",
        "icon", "icons10-resize-four-directions"
      ),
      "config", [
        Map(
          "key", "QuickPositionHotkey",
          "label", "Quick position hotkey",
          "description", "Hold to snap the window into quick-position regions",
          "type", "hotkey",
          "default", "LCtrl",
          "section", "Movement",
        ),
        Map(
          "key", "EnableSnapping",
          "label", "Enable snapping",
          "description", "Snap dragged or resized windows to monitor edges",
          "type", "boolean",
          "default", true,
          "section", "Snapping",
        ),
        Map(
          "key", "SnappingDistance",
          "label", "Magnetic snap distance (px)",
          "description", "Pixel distance threshold for magnetic edge snapping during drag",
          "type", "integer", "control", "range", "default", 10, "validation", Map("min", 10, "max", 100, "step", 2),
          "section", "Snapping",
        ),
        Map(
          "key", "CompensateInvisibleBorders",
          "label", "Compensate invisible DWM borders",
          "description", "Use visible window bounds so edge snapping lands flush on screen edges",
          "type", "boolean",
          "default", true,
          "section", "Snapping",
        ),
        Map(
          "key", "SnapOnRelease",
          "label", "Edge snap on release",
          "description", "Show edge snap targets while dragging and apply them when mouse is released",
          "type", "boolean",
          "default", true,
          "section", "Snapping",
        ),
        Map(
          "key", "SnapEdgeThreshold", ; TODO: ADVANCED: review consistency of setting keys (everywhere, not only this) and rename better way
          "label", "Edge snap threshold (px)",
          "description", "How close cursor must be to a screen edge to trigger edge snap preview",
          "type", "integer", "control", "range", "default", 50, "validation", Map("min", 10, "max", 100, "step", 2),
          "section", "Snapping",
        ),
        Map(
          "key", "SnapHalfScreen",
          "label", "Snap to left/right half",
          "description", "Enable half-screen edge snap targets",
          "type", "boolean",
          "default", true,
          "section", "Snapping",
        ),
        Map(
          "key", "SnapMaximizeOnTop",
          "label", "Maximize on top edge snap",
          "description", "Enable maximize target at the top screen edge",
          "type", "boolean",
          "default", true,
          "section", "Snapping",
        ),
        Map(
          "key", "SnapMinimizeOnBottom",
          "label", "Minimize on bottom edge snap",
          "description", "Enable minimize target at the bottom screen edge",
          "type", "boolean",
          "default", false,
          "section", "Snapping",
        ),
        Map(
          "key", "SnapLeftRightTiles",
          "label", "Enable left/right tile snap",
          "description", "Reserved for expanded edge tile layouts",
          "type", "boolean",
          "default", false,
          "section", "Snapping",
        ),
        Map(
          "key", "SnapQuarterCorners",
          "label", "Snap quarter corners",
          "description", "Enable quarter-screen snap targets in all four corners",
          "type", "boolean",
          "default", true,
          "section", "Snapping",
        ),
        Map(
          "key", "SnapToWindows",
          "label", "Snap to other windows",
          "description", "Magnetically snap to edges of other visible windows during move and resize",
          "type", "boolean",
          "default", true,
          "section", "Snapping",
        ),
        Map(
          "key", "SnapToWindowsDistance",
          "label", "Window snap distance (px)",
          "description", "Pixel threshold for snapping to other window edges. Larger values = stronger pull",
          "type", "integer", "control", "range", "default", 20, "validation", Map("min", 10, "max", 100, "step", 2),
          "section", "Snapping",
        ),
        Map(
          "key", "ResizeAxisThreshold",
          "label", "Resize axis resistance (px)",
          "description", "Secondary axis is suppressed during resize until mouse moves this many pixels. Doubled when the edge is docked to a screen or window edge",
          "type", "integer", "control", "range", "default", 50, "validation", Map("min", 10, "max", 500, "step", 10),
          "section", "Behavior",
        ),
        Map(
          "key", "StickyResizeModifier",
          "label", "Sticky resize modifier",
          "description", "Hold this key during resize to also resize neighboring windows that share an edge",
          "type", "hotkey",
          "default", "LShift",
          "section", "Behavior",
        ),
        Map(
          "key", "ShowWindowContentOnMove",
          "label", "Show window content while moving",
          "description", "When disabled, show only a frame preview instead of moving the live window",
          "type", "boolean",
          "default", true,
          "section", "Visuals",
        ),
        Map(
          "key", "ShowWindowContentOnResize",
          "label", "Show window content while resizing",
          "description", "When disabled, show only a frame preview instead of resizing the live window",
          "type", "boolean",
          "default", true,
          "section", "Visuals",
        ),
        Map(
          "key", "ShowWindowContentOnQuickPosition",
          "label", "Show window content on quick position",
          "description", "When disabled, show only a frame preview when using quick position snap",
          "type", "boolean",
          "default", true,
          "section", "Visuals",
        ),
        Map(
          "key", "BringToFront",
          "label", "Bring window to front",
          "description", "Activate the target window when move or resize mode begins",
          "type", "boolean",
          "default", false,
          "section", "Behavior",
        ),
        Map(
          "key", "ShowGeometryTooltip",
          "label", "Show geometry tooltip",
          "description", "Display a tooltip with window position and size during move and resize",
          "type", "boolean",
          "default", true,
          "section", "Visuals",
        ),
        Map(
          "key", "OverlayColor",
          "label", "Overlay color",
          "description", "Hex color for the drag frame overlay",
          "type", "color", "control", "color", "default", "2080DD",
          "section", "Visuals",
        ),
        Map(
          "key", "OverlayOpacity",
          "label", "Overlay opacity",
          "description", "Transparency level for the drag frame overlay",
          "type", "integer", "control", "range", "default", 80, "validation", Map("min", 10, "max", 250, "step", 10),
          "section", "Visuals",
        ),
        Map(
          "key", "UseSetWindowPos",
          "label", "Use SetWindowPos for dragging",
          "description", "Use the native SetWindowPos API during live move and resize updates",
          "type", "boolean",
          "default", true,
          "section", "Performance",
        ),
        Map(
          "key", "DebugLog",
          "label", "Write a drag log",
          "description", "Write each step of a drag with its time to logs\windrag-<date>.log. It has program names and window positions, but no window titles. Use it only to find a problem",
          "type", "boolean",
          "default", false,
          "section", "Performance",
        ),
      ],
      "actions", [
        Map(
          "action", "EnterWindowMovingMode",
          "label", "Move window",
          "description", "Move a window by dragging from anywhere on it",
          "params", [],
          "category", "Window Movement",
          "relatedConfig", ["QuickPositionHotkey", "EnableSnapping", "SnappingDistance", "CompensateInvisibleBorders", "SnapOnRelease", "SnapEdgeThreshold", "SnapHalfScreen", "SnapQuarterCorners", "SnapToWindows", "SnapToWindowsDistance", "SnapMaximizeOnTop", "SnapMinimizeOnBottom", "SnapLeftRightTiles", "ShowWindowContentOnMove", "ShowWindowContentOnQuickPosition", "UseSetWindowPos", "BringToFront", "OverlayColor", "OverlayOpacity"]
        ),
        Map(
          "action", "EnterWindowResizingMode",
          "label", "Resize window",
          "description", "Resize a window by dragging from anywhere on it",
          "params", [],
          "category", "Window Movement",
          "relatedConfig", ["QuickPositionHotkey", "EnableSnapping", "SnappingDistance", "CompensateInvisibleBorders", "SnapOnRelease", "SnapEdgeThreshold", "SnapHalfScreen", "SnapQuarterCorners", "SnapToWindows", "SnapToWindowsDistance", "ResizeAxisThreshold", "StickyResizeModifier", "SnapMaximizeOnTop", "SnapMinimizeOnBottom", "SnapLeftRightTiles", "ShowWindowContentOnResize", "ShowWindowContentOnQuickPosition", "UseSetWindowPos", "BringToFront", "OverlayColor", "OverlayOpacity"]
        ),
        Map(
          "action", "EnterWindowQuickPositioningMode",
          "label", "Quick position window",
          "description", "Instantly snap the window under the cursor to a grid zone based on cursor position",
          "params", [],
          "category", "Window Movement",
          "relatedConfig", ["CompensateInvisibleBorders"]
        )
      ],
      "hooks", []
    )
  }

  _processPluginConfig() {
    this.__ApplyDefaultConfig()
  }

  EnterWindowQuickPositioningMode() {
    ctx := {}
    if (!this._initDragSession(&ctx, A_ThisFunc))
      return
    this._runDrag(this._quickPositionWindow.Bind(this, ctx))
  }

  _quickPositionWindow(ctx) {
    if (!this.Config.ShowWindowContentOnQuickPosition)
      this._createOverlay()

    xWinDst := ctx.xWinSrc
    yWinDst := ctx.yWinSrc
    wWinDst := ctx.wWinSrc
    hWinDst := ctx.hWinSrc
    insets := { left: ctx.leftInset, top: ctx.topInset, right: ctx.rightInset, bottom: ctx.bottomInset }

    Loop {
      pollStatus := this._nextDragInput(ctx)
      if (pollStatus = "released")
        break
      if (pollStatus = "cancelled") {
        this.restoreOriginalWindowState(ctx.hwnd)
        break
      }

      this.quickPositionWindowOnEdge(ctx.hwnd, &xWinDst, &yWinDst, &wWinDst, &hWinDst)
      this._renderDragFeedback(ctx.hwnd, xWinDst, yWinDst, wWinDst, hWinDst, insets, true, "ShowWindowContentOnQuickPosition")
      this._updateInfoTip(this.formatWindowGeometryInfo(xWinDst, yWinDst, wWinDst, hWinDst), xWinDst + wWinDst / 2, yWinDst + hWinDst / 2)
    }

    this._finalizeDragFeedback(ctx.hwnd, xWinDst, yWinDst, wWinDst, hWinDst, insets, true, "ShowWindowContentOnQuickPosition", ctx.EscButtonState != "U")

    this._destroyInfoTip()
    this.disableEscapeHook()
    return
  }
  
  EnterWindowMovingMode() { ;;;
    this._destroySnapPreview()
    
    ctx := {}
    if (!this._initDragSession(&ctx, A_ThisFunc))
      return

    try this._runDrag(this._moveWindow.Bind(this, ctx))
    finally this._destroyMoveGuides()
  }

  ; The drag loop and all timers of Haribol share one thread. A timer that runs during a drag stops the window until it ends, and a window check of Synthetic Workspaces can take 0.5 s or more. Critical holds the timers back until the drag ends.
  _runDrag(dragLoop) {
    previousCritical := Critical("On")
    try dragLoop.Call()
    finally {
      Critical(previousCritical)
      this._finishTrace()
    }
  }

  _isTraceOn() => this.Config.Has("DebugLog") && !!this.Config["DebugLog"]

  _tracePath() => A_ScriptDir "\logs\windrag-" FormatTime(A_NowUTC, "yyyy-MM-dd") ".log"

  _traceMark(phase) {
    if (IsObject(this._trace))
      this._trace.Mark(phase)
  }

  _traceNote(text) {
    if (IsObject(this._trace))
      this._trace.Note(text)
  }

  _readTraceState(hwnd, mouseButton) {
    frame := "gone"
    try {
      WinGetPos(&left, &top, &width, &height, "ahk_id " hwnd)
      frame := left "," top " " width "x" height
    }
    keys := ""
    for keyName in ["Alt", "Shift", "Ctrl", "LWin"]
      keys .= GetKeyState(keyName, "P") ? keyName " " : ""
    return "window=" frame " button=" GetKeyState(mouseButton, "P") "/" GetKeyState(mouseButton) " keys=" Trim(keys) " guides=" this._moveGuides.Count
  }

  ; Write the result of the drag, and 0.7 s later where the window is then: another part of Haribol can move it back.
  _finishTrace() {
    trace := this._trace
    this._trace := 0
    if (!IsObject(trace))
      return
    hwnd := trace.Hwnd
    mouseButton := trace.MouseButton
    trace.Finish(this._readTraceState(hwnd, mouseButton))
    SetTimer(() => (trace.Add("AFTER " this._readTraceState(hwnd, mouseButton)), trace.Flush()), -700)
  }

  _moveWindow(ctx) {
    if (!this.Config.ShowWindowContentOnMove)
      this._createOverlay()

    ; Handle snapped window (drag-to-unstick)
    if (this._snappedWindows.Has(ctx.hwnd)) {
      snapState := this._snappedWindows[ctx.hwnd]
      this._snappedWindows.Delete(ctx.hwnd)
      this._setCornerRounding(ctx.hwnd, WindowFlags.DWMWCP_DEFAULT)
      ; Preserve cursor's relative position within the window
      WinGetPos(&snapX, &snapY, &snapW, &snapH, "ahk_id " ctx.hwnd)
      ratioX := (snapW > 0) ? (ctx.xMouSrc - snapX) / snapW : 0.5
      ratioY := (snapH > 0) ? (ctx.yMouSrc - snapY) / snapH : 0.5
      newX := Round(ctx.xMouSrc - snapState["w"] * ratioX)
      newY := Round(ctx.yMouSrc - snapState["h"] * ratioY)
      this._applyWindowRect(
        ctx.hwnd,
        newX,
        newY,
        snapState["w"],
        snapState["h"]
      )
      ; Re-grab source coords and state after unstick so drag offsets and cancel work correctly
      this.saveOriginalWindowState(ctx.hwnd)
      WinGetPos(&xSrc, &ySrc, &wSrc, &hSrc, "ahk_id " ctx.hwnd)
      ctx.xWinSrc := xSrc
      ctx.yWinSrc := ySrc
      ctx.wWinSrc := wSrc
      ctx.hWinSrc := hSrc
    }

    xWinDst := ctx.xWinSrc
    yWinDst := ctx.yWinSrc
    wWinDst := ctx.wWinSrc
    hWinDst := ctx.hWinSrc
    pendingSnapZone := ""
    snapSettings := this.GetMoveSnapSettings()
    screenDistance := snapSettings["enabled"] ? snapSettings["distance"] : 0
    neighborDistance := snapSettings["neighborEnabled"] ? snapSettings["neighborDistance"] : 0
    monitorFrames := screenDistance || neighborDistance ? this._readMoveSnapMonitors() : []
    this._traceMark("start")
    neighborFrames := neighborDistance ? this._getNeighborFrames(ctx.hwnd) : []
    if (IsObject(this._trace)) {
      neighborsAt := this._trace._markedAt
      this._trace.Mark("neighbors")
      this._trace.Add(Format("neighbors {} in {:.1f} ms, screen snap {} px, window snap {} px", neighborFrames.Length, this._trace._markedAt - neighborsAt, screenDistance, neighborDistance))
    }
    lastMonitor := 0
    neighborEdges := Map("x", [], "y", [])
    insets := { left: ctx.leftInset, top: ctx.topInset, right: ctx.rightInset, bottom: ctx.bottomInset }
    wasQuickPositioning := false

    Loop {
      pollStatus := this._nextDragInput(ctx)
      if (pollStatus = "released")
        break
      if (pollStatus = "cancelled") {
        this.restoreOriginalWindowState(ctx.hwnd)
        break
      }

      ctx.isQuickPositioning := false
      pendingSnapZone := ""
      if (ctx.quickPositionHotkey_wasUp && IsHotkeyStatePressed(ctx.quickPositionHotkey)) {
        this._hideMoveGuides()
        ctx.isQuickPositioning := true
        wasQuickPositioning := true
        this.quickPositionWindowOnEdge(ctx.hwnd, &xWinDst, &yWinDst, &wWinDst, &hWinDst)
      } else {
        ; Rebase after QP release so the window continues from its QP position
        if (wasQuickPositioning) {
          wasQuickPositioning := false
          ctx.xWinSrc := xWinDst
          ctx.yWinSrc := yWinDst
          ctx.wWinSrc := wWinDst
          ctx.hWinSrc := hWinDst
          ctx.xMouSrc := ctx.xMouLst
          ctx.yMouSrc := ctx.yMouLst
          ctx.xMouDif := 0
          ctx.yMouDif := 0
          ; No longer snapped — restore rounding and clear snap tracking
          this._snappedWindows.Delete(ctx.hwnd)
          this._setCornerRounding(ctx.hwnd, WindowFlags.DWMWCP_DEFAULT)
        }
        xWinDst := ctx.xWinSrc + ctx.xMouDif
        yWinDst := ctx.yWinSrc + ctx.yMouDif

        monitor := this._moveSnapMonitorAt(monitorFrames, ctx.xMouLst, ctx.yMouLst)
        if (IsObject(monitor) && this._isSnapHeld(ctx)) {
          if (lastMonitor != monitor) {
            lastMonitor := monitor
            neighborEdges := this._neighborAxes(neighborFrames, monitor.workArea)
          }
          visible := this._getVisibleRect(xWinDst, yWinDst, wWinDst, hWinDst, insets.left, insets.top, insets.right, insets.bottom)
          workArea := monitor.workArea
          horizontal := WindowEdgeSnap.FindAxis(visible.left, visible.right, workArea.left, workArea.right, screenDistance, this._nearEdges(neighborEdges["x"], visible.top, visible.bottom, neighborDistance), neighborDistance)
          vertical := WindowEdgeSnap.FindAxis(visible.top, visible.bottom, workArea.top, workArea.bottom, screenDistance, this._nearEdges(neighborEdges["y"], visible.left, visible.right, neighborDistance), neighborDistance)
          if (IsObject(horizontal))
            xWinDst += horizontal.offset
          if (IsObject(vertical))
            yWinDst += vertical.offset
          this._traceMark("snap")
          this._traceNote("snap=" (IsObject(horizontal) ? horizontal.offset : "-") "," (IsObject(vertical) ? vertical.offset : "-"))
          this._showMoveGuide("x", horizontal, this._guideArea("x", horizontal, visible, neighborEdges["x"], neighborDistance, workArea))
          this._showMoveGuide("y", vertical, this._guideArea("y", vertical, visible, neighborEdges["y"], neighborDistance, workArea))
        } else this._hideMoveGuides()
      }
      this._traceMark("guides")

      this._handleSnapPreview(ctx.xMouLst, ctx.yMouLst, ctx.isQuickPositioning, &pendingSnapZone)
      this._traceMark("preview")

      this._renderDragFeedback(ctx.hwnd, xWinDst, yWinDst, wWinDst, hWinDst, insets, ctx.isQuickPositioning, "ShowWindowContentOnMove")
      this._updateInfoTip(this.formatWindowGeometryInfo(xWinDst, yWinDst, wWinDst, hWinDst), xWinDst + wWinDst/2, yWinDst + hWinDst/2)
    }

    this._hideMoveGuides()
    this._hideSnapPreview()
    this._destroySnapPreview()

    this._finalizeDragFeedback(ctx.hwnd, xWinDst, yWinDst, wWinDst, hWinDst, insets, ctx.isQuickPositioning, "ShowWindowContentOnMove", ctx.EscButtonState != "U")

    if (ctx.EscButtonState = "U" && IsObject(pendingSnapZone)) {
      this._applySnapZone(ctx.hwnd, pendingSnapZone, insets)
    }

    this._destroyInfoTip()
    this.disableEscapeHook()
    return
  }

  GetMoveSnapSettings() {
    screenDistance := this.Config.SnappingDistance
    neighborDistance := this.Config.SnapToWindowsDistance
    return Map("enabled", !!this.Config.EnableSnapping, "distance", IsNumber(screenDistance) ? Min(100, Max(0, Round(screenDistance))) : 10,
      "neighborEnabled", !!this.Config.SnapToWindows, "neighborDistance", IsNumber(neighborDistance) ? Min(100, Max(0, Round(neighborDistance))) : 20)
  }

  IsSnapGuideWindow(windowHwnd) {
    for axis, guide in this._moveGuides {
      if (guide.hwnd = windowHwnd)
        return true
    }
    return false
  }

  _readMoveSnapMonitors() {
    monitors := []
    Loop MonitorGetCount() {
      MonitorGet(A_Index, &screenLeft, &screenTop, &screenRight, &screenBottom)
      MonitorGetWorkArea(A_Index, &workLeft, &workTop, &workRight, &workBottom)
      monitors.Push({left: screenLeft, top: screenTop, right: screenRight, bottom: screenBottom, workArea: {left: workLeft, top: workTop, right: workRight, bottom: workBottom}})
    }
    return monitors
  }

  _moveSnapMonitorAt(monitors, pointerX, pointerY) {
    for monitor in monitors {
      if (pointerX >= monitor.left && pointerX < monitor.right && pointerY >= monitor.top && pointerY < monitor.bottom)
        return monitor
    }
    return 0
  }

  _showMoveGuide(axis, snap, area) {
    if (!IsObject(snap)) {
      this._hideMoveGuide(axis)
      return
    }
    guide := this._moveGuides.Has(axis) ? this._moveGuides[axis] : 0
    try {
      if (!IsObject(guide)) {
        ; The layered transparent tool window cannot take focus or mouse input.
        guideGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08080020 -DPIScale")
        guide := {gui: guideGui, hwnd: guideGui.Hwnd, bounds: ""}
        this._moveGuides[axis] := guide
        guideGui.BackColor := this.Config.OverlayColor
        if (!DllCall("SetLayeredWindowAttributes", "Ptr", guide.hwnd, "UInt", 0, "UChar", 220, "UInt", 2))
          throw OSError()
        this._setCornerRounding(guide.hwnd, WindowFlags.DWMWCP_DONOTROUND)
      }
      lineWidth := axis = "x" ? 2 : area.right - area.left
      lineHeight := axis = "y" ? 2 : area.bottom - area.top
      lineLeft := axis = "x" ? Min(area.right - lineWidth, Max(area.left, Round(snap.guide))) : area.left
      lineTop := axis = "y" ? Min(area.bottom - lineHeight, Max(area.top, Round(snap.guide))) : area.top
      bounds := "x" lineLeft " y" lineTop " w" lineWidth " h" lineHeight
      if (guide.bounds != bounds) {
        guide.gui.Show(bounds " NoActivate")
        guide.bounds := bounds
      }
    } catch {
      if (IsObject(guide)) {
        try guide.gui.Destroy()
        if (this._moveGuides.Has(axis))
          this._moveGuides.Delete(axis)
      }
    }
  }

  _hideMoveGuide(axis) {
    if (!this._moveGuides.Has(axis))
      return
    guide := this._moveGuides[axis]
    if (guide.bounds != "") {
      try guide.gui.Hide()
      guide.bounds := ""
    }
  }

  _hideMoveGuides() {
    this._hideMoveGuide("x")
    this._hideMoveGuide("y")
  }

  _destroyMoveGuides() {
    for axis, guide in this._moveGuides
      try guide.gui.Destroy()
    this._moveGuides.Clear()
  }

  EnterWindowResizingMode() { ;;;
    ctx := {}
    if (!this._initDragSession(&ctx, A_ThisFunc))
      return
    this._runDrag(this._resizeWindow.Bind(this, ctx))
  }

  _resizeWindow(ctx) {
    RestoreOnResize := 1
    Use9WindowAreasToResize := 0

    ; ; Check window has sizing border 
    ; style := WinGetStyle("ahk_id " ctx.hwnd)
    ; if (!(style & WindowFlags.WS_SIZEBOX)) { //FIXME: for this block make it still possible to resize the window, but just add some threshold before resize try to start
    ;   this._destroyInfoTip()
    ;   this.disableEscapeHook()
    ;   return
    ; }

    if (!this.Config.ShowWindowContentOnResize)
      this._createOverlay()

    ; Resize-specific setup
    if (RestoreOnResize) {
      IsMaximized := WinGetMinMax("ahk_id " ctx.hwnd)
      if (IsMaximized) {
        GetCurrentScreenBorders(&CurScrLeft, &CurScrRight, &CurScrTop, &CurScrBottom)
        WinRestore("ahk_id " ctx.hwnd)
        this.saveOriginalWindowState(ctx.hwnd)
        this.windowState.max := 1
        WinMove(CurScrLeft, CurScrTop, CurScrRight - CurScrLeft, CurScrBottom - CurScrTop, "ahk_id " ctx.hwnd)
      }
    }

    xWinDst := ctx.xWinSrc
    yWinDst := ctx.yWinSrc
    wWinDst := ctx.wWinSrc
    hWinDst := ctx.hWinSrc
    insets := { left: ctx.leftInset, top: ctx.topInset, right: ctx.rightInset, bottom: ctx.bottomInset }

    ; Calculate resize multipliers
    mul := this._calcResizeMultipliers(ctx.xMouSrc, ctx.yMouSrc, ctx.xWinSrc, ctx.yWinSrc, ctx.wWinSrc, ctx.hWinSrc, Use9WindowAreasToResize)
    xMul := mul["xMul"]
    yMul := mul["yMul"]

    snappingDistance := Number(this.Config.SnappingDistance)
    windowSnappingDistance := Number(this.Config.SnapToWindowsDistance)
    resizeAxisThreshold := Number(this.Config.ResizeAxisThreshold)
    neighborEdges := this.Config.SnapToWindows ? this._getNeighborEdges(ctx.hwnd) : Map("x", [], "y", [])

    ; Query minimum tracking size so we can clamp and prevent sliding at min size
    minSize := this._getMinTrackSize(ctx.hwnd)

    ; Detect docked edges
    GetCurrentScreenBorders(&CurScrLeft, &CurScrRight, &CurScrTop, &CurScrBottom)
    screenRect := { left: CurScrLeft, right: CurScrRight, top: CurScrTop, bottom: CurScrBottom, x: CurScrLeft, y: CurScrTop, w: CurScrRight - CurScrLeft, h: CurScrBottom - CurScrTop }
    winRect := { x: ctx.xWinSrc, y: ctx.yWinSrc, w: ctx.wWinSrc, h: ctx.hWinSrc }
    dockState := this._detectDockedEdges(winRect, insets, screenRect, neighborEdges, 3)
    wasQuickPositioning := false

    ; Sticky resize setup
    stickyKey := this.Config.StickyResizeModifier
    stickyNeighbors := this._getStickyNeighbors(ctx.hwnd, insets, xMul, yMul)
    stickyOrigX := ctx.xWinSrc
    stickyOrigW := ctx.wWinSrc
    stickyOrigY := ctx.yWinSrc
    stickyOrigH := ctx.hWinSrc

    Loop {
      pollStatus := this._nextDragInput(ctx, stickyKey)
      if (pollStatus = "released")
        break
      if (pollStatus = "cancelled") {
        this.restoreOriginalWindowState(ctx.hwnd)
        this._restoreStickyNeighbors(stickyNeighbors)
        break
      }

      ctx.isQuickPositioning := false

      ; Apply axis resistance
      xMouDif := ctx.xMouDif
      yMouDif := ctx.yMouDif
      this._applyAxisResistance(&xMouDif, &yMouDif, resizeAxisThreshold, xMul, yMul, dockState)

      if (ctx.quickPositionHotkey_wasUp && IsHotkeyStatePressed(ctx.quickPositionHotkey)) {
        ctx.isQuickPositioning := true
        wasQuickPositioning := true
        this.quickPositionWindowOnEdge(ctx.hwnd, &xWinDst, &yWinDst, &wWinDst, &hWinDst)
      } else {
        ; Rebase after QP release so the window continues from its QP geometry
        if (wasQuickPositioning) {
          wasQuickPositioning := false
          ctx.xWinSrc := xWinDst
          ctx.yWinSrc := yWinDst
          ctx.wWinSrc := wWinDst
          ctx.hWinSrc := hWinDst
          ctx.xMouSrc := ctx.xMouLst
          ctx.yMouSrc := ctx.yMouLst
          xMouDif := 0
          yMouDif := 0
          ; No longer snapped — restore rounding and clear snap tracking
          this._snappedWindows.Delete(ctx.hwnd)
          this._setCornerRounding(ctx.hwnd, WindowFlags.DWMWCP_DEFAULT)
          ; Re-query min size and dock state for the new geometry
          minSize := this._getMinTrackSize(ctx.hwnd)
          winRect := { x: ctx.xWinSrc, y: ctx.yWinSrc, w: ctx.wWinSrc, h: ctx.hWinSrc }
          dockState := this._detectDockedEdges(winRect, insets, screenRect, neighborEdges, 3)
          ; Re-detect sticky neighbors from new geometry
          stickyNeighbors := this._getStickyNeighbors(ctx.hwnd, insets, xMul, yMul)
          stickyOrigX := ctx.xWinSrc
          stickyOrigW := ctx.wWinSrc
          stickyOrigY := ctx.yWinSrc
          stickyOrigH := ctx.hWinSrc
        }

        if (this.Config.EnableSnapping && this._isSnapHeld(ctx)) {
          xWinDst := ctx.xWinSrc + (xMul = 1 ? 1 : 0) * xMouDif
          yWinDst := ctx.yWinSrc + (yMul = 1 ? 1 : 0) * yMouDif
          wWinDst := ctx.wWinSrc - xMul * xMouDif
          hWinDst := ctx.hWinSrc - yMul * yMouDif

          GetCurrentScreenBorders(&CurScrLeft, &CurScrRight, &CurScrTop, &CurScrBottom)
          screenRect := { left: CurScrLeft, right: CurScrRight, top: CurScrTop, bottom: CurScrBottom }

          this._snapToScreenEdges(&xWinDst, &yWinDst, &wWinDst, &hWinDst, insets, snappingDistance, screenRect, xMul, yMul)

          if (this.Config.SnapToWindows) {
            this._snapToNeighborEdges(&xWinDst, &yWinDst, &wWinDst, &hWinDst, insets, windowSnappingDistance, neighborEdges, xMul, yMul)
          }
        } else {
          xWinDst := ctx.xWinSrc + (xMul = 1 ? 1 : 0) * xMouDif
          yWinDst := ctx.yWinSrc + (yMul = 1 ? 1 : 0) * yMouDif
          wWinDst := ctx.wWinSrc - xMul * xMouDif
          hWinDst := ctx.hWinSrc - yMul * yMouDif
        }
      }

      ; Apply oversize resistance
      if (!ctx.isQuickPositioning) {
        GetCurrentScreenBorders(&CurScrLeft, &CurScrRight, &CurScrTop, &CurScrBottom)
        screenRect := { left: CurScrLeft, right: CurScrRight, top: CurScrTop, bottom: CurScrBottom }
        this._applyOversizeResistance(&xWinDst, &yWinDst, &wWinDst, &hWinDst, insets, screenRect, xMul, yMul)
      }

      ; Clamp to minimum window size, pinning the fixed edge
      if (!ctx.isQuickPositioning)
        this._clampToMinSize(&xWinDst, &yWinDst, &wWinDst, &hWinDst, ctx.xWinSrc, ctx.yWinSrc, ctx.wWinSrc, ctx.hWinSrc, xMul, yMul, minSize)

      this._renderDragFeedback(ctx.hwnd, xWinDst, yWinDst, wWinDst, hWinDst, insets, ctx.isQuickPositioning, "ShowWindowContentOnResize")
      this._updateInfoTip(this.formatWindowGeometryInfo(xWinDst, yWinDst, wWinDst, hWinDst), xWinDst + wWinDst / 2, yWinDst + hWinDst / 2)

      ; Sticky resize: co-resize neighboring windows sharing an edge
      if (!ctx.isQuickPositioning && stickyKey && GetKeyState(stickyKey, "P") && stickyNeighbors.Length > 0) {
        dLeft := xWinDst - stickyOrigX
        dRight := (xWinDst + wWinDst) - (stickyOrigX + stickyOrigW)
        dTop := yWinDst - stickyOrigY
        dBottom := (yWinDst + hWinDst) - (stickyOrigY + stickyOrigH)
        this._applyStickyResize(stickyNeighbors, dLeft, dRight, dTop, dBottom)
      }
    }

    this._finalizeDragFeedback(ctx.hwnd, xWinDst, yWinDst, wWinDst, hWinDst, insets, ctx.isQuickPositioning, "ShowWindowContentOnResize", ctx.EscButtonState != "U")

    this._destroyInfoTip()
    this.disableEscapeHook()
    return
  }

  _initDragSession(&ctx, callerName) {
    CoordMode("Mouse", "Screen")
    CoordMode("Pixel", "Screen")
    CoordMode("ToolTip", "Screen")
    sessionAt := DragTrace.Now()

    this.initEscapeHook()
    this.disableEscapeHook()

    MouseGetPos(&xMouSrc, &yMouSrc, &hwnd)
    hotkeyInfo := ExtractHotkeyInfo(A_ThisHotkey)
    MouseButton := hotkeyInfo.key

    if (!hwnd || this._isSystemWindow(hwnd)) {
      if (this._isTraceOn())
        this._writeRefusal(hwnd, "system window")
      return false
    }

    if (this.IsWindowBlocklisted(hwnd, callerName)) {
      if (this._isTraceOn())
        this._writeRefusal(hwnd, "blocklist")
      SendEvent("{Blind}{" MouseButton " down}")
      KeyWait(MouseButton, "U")
      SendEvent("{Blind}{" MouseButton " up}")
      return false
    }

    this.saveOriginalWindowState(hwnd)
    this.enableEscapeHook()
    this._dragTarget := 0
    this._dragSent := 0
    this._workspacePlugin := 0
    if (HasMethod(this.App, "_findPluginInstanceById"))
      try this._workspacePlugin := this.App._findPluginInstanceById("SyntheticWorkspaces")

    if (this.Config.BringToFront)
      WinActivate("ahk_id " hwnd)

    IsMaximized := WinGetMinMax("ahk_id " hwnd)
    if (IsMaximized) {
      WinRestore("ahk_id " hwnd)
      this.saveOriginalWindowState(hwnd)
      this.windowState.max := 1
    }

    this._createInfoTip()

    QuickPositionHotkey := ResolveHotkeyStateKeyName(this.Config.QuickPositionHotkey, "LWin")
    QuickPositionHotkey_wasUp := !IsHotkeyStatePressed(QuickPositionHotkey)

    WinGetPos(&xWinSrc, &yWinSrc, &wWinSrc, &hWinSrc, "ahk_id " hwnd)

    leftInset := 0
    topInset := 0
    rightInset := 0
    bottomInset := 0
    this._getInvisibleBorderOffsets(hwnd, &leftInset, &topInset, &rightInset, &bottomInset)

    ctx := {
      hwnd: hwnd,
      mouseButton: MouseButton,
      dragModifiers: hotkeyInfo.modifiers,
      xMouSrc: xMouSrc,
      yMouSrc: yMouSrc,
      xWinSrc: xWinSrc,
      yWinSrc: yWinSrc,
      wWinSrc: wWinSrc,
      hWinSrc: hWinSrc,
      leftInset: leftInset,
      topInset: topInset,
      rightInset: rightInset,
      bottomInset: bottomInset,
      quickPositionHotkey: QuickPositionHotkey,
      quickPositionHotkey_wasUp: QuickPositionHotkey_wasUp,
      EscButtonState: "U",
      isQuickPositioning: false,
      lastInputState: ""
    }
    if (this._isTraceOn()) {
      processName := "?"
      try processName := WinGetProcessName("ahk_id " hwnd)
      this._trace := DragTrace(this._tracePath(), callerName " " A_ThisHotkey " " processName " at " xMouSrc "," yMouSrc " " this._readTraceState(hwnd, MouseButton) Format(" prepare={:.1f} ms", DragTrace.Now() - sessionAt))
      this._trace.Hwnd := hwnd
      this._trace.MouseButton := MouseButton
    }
    return true
  }

  _writeRefusal(hwnd, reason) {
    windowName := "no window"
    try windowName := WinGetProcessName("ahk_id " hwnd) " " WinGetClass("ahk_id " hwnd)
    DragTrace.Write(this._tracePath(), FormatTime(A_NowUTC, "HH:mm:ss") " REFUSED " reason ": " windowName "`n")
  }

  ; Wait until the pointer or a modifier changes, so a still pointer does not move the window again. The first call returns at once.
  _nextDragInput(ctx, modifierKey := "") {
    trace := this._trace
    if (IsObject(trace)) {
      trace.Note(this._readTraceState(ctx.hwnd, ctx.mouseButton))
      trace.EndStep()
    }
    Loop {
      pollStatus := this._pollDragInput(ctx)
      if (IsObject(trace))
        trace.Poll(() => this._readTraceState(ctx.hwnd, ctx.mouseButton))
      this._flushDragFrame()
      this._serveDuringDrag()
      if (pollStatus != "continue") {
        this._finishDragFrames(pollStatus = "released")
        if (IsObject(trace))
          trace.Add(pollStatus)
        return pollStatus
      }
      inputState := ctx.xMouLst "," ctx.yMouLst "," IsHotkeyStatePressed(ctx.quickPositionHotkey) "," IsHotkeyStatePressed(modifierKey) "," this._isSnapHeld(ctx)
      if (inputState != ctx.lastInputState) {
        ctx.lastInputState := inputState
        if (IsObject(trace)) {
          trace.BeginStep()
          trace.Note("pointer=" ctx.xMouLst "," ctx.yMouLst)
        }
        return pollStatus
      }
      this._pauseDragPoll()
    }
  }

  ; Send the frame without waiting for the program of the window: a slow program needs 20 to 110 ms for one move, and the drag stood still for that time.
  ; Only one frame is on its way. While the window did not take it yet, the newest frame waits and older ones are dropped, so the window does not trail behind the pointer.
  _sendDragFrame(hwnd, x, y, w, h) {
    this._dragTarget := {hwnd: hwnd, x: Round(x), y: Round(y), w: Round(w), h: Round(h)}
    this._flushDragFrame()
  }

  _flushDragFrame(force := false) {
    target := this._dragTarget
    if (!IsObject(target) || (!force && !this._isDragFrameTaken()))
      return
    this._dragTarget := 0
    if (!this.Config.UseSetWindowPos) {
      this._applyWindowRect(target.hwnd, target.x, target.y, target.w, target.h)
      return
    }
    this._dragSent := {hwnd: target.hwnd, before: this._frameText(target.hwnd), wanted: target.x "," target.y "," target.w "," target.h, at: A_TickCount}
    DllCall("SetWindowPos", "Ptr", target.hwnd, "Ptr", 0, "Int", target.x, "Int", target.y, "Int", target.w, "Int", target.h, "UInt", WindowFlags.SWP_NOZORDER | WindowFlags.SWP_NOACTIVATE | WindowFlags.SWP_ASYNCWINDOWPOS)
  }

  ; A window can limit its size, so any change counts. A window that does not change at all gets the next frame after 100 ms.
  _isDragFrameTaken() {
    sent := this._dragSent
    if (!IsObject(sent))
      return true
    current := this._frameText(sent.hwnd)
    return current = sent.wanted || current != sent.before || A_TickCount - sent.at >= 100
  }

  ; GetWindowRect does not wait for the program of the window.
  _frameText(hwnd) {
    rect := Buffer(16, 0)
    if (!DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rect))
      return ""
    left := NumGet(rect, 0, "Int"), top := NumGet(rect, 4, "Int")
    return left "," top "," (NumGet(rect, 8, "Int") - left) "," (NumGet(rect, 12, "Int") - top)
  }

  ; Before the drag ends or is undone, the last frame must be in place. Else it would arrive after the snap zone or the original frame.
  _finishDragFrames(applyNewest) {
    if (applyNewest)
      this._flushDragFrame(true)
    this._dragTarget := 0
    if (!IsObject(this._dragSent))
      return
    endAt := A_TickCount + 300
    while (A_TickCount < endAt && this._frameText(this._dragSent.hwnd) != this._dragSent.wanted && A_TickCount - this._dragSent.at < 100)
      this._pauseDragPoll()
    this._dragSent := 0
  }

  _serveDuringDrag() {
    if (!IsObject(this._workspacePlugin) || A_TickCount - this._servedAt < 500)
      return
    this._servedAt := A_TickCount
    if (HasMethod(this._workspacePlugin, "ServeOverviewProcess"))
      try this._workspacePlugin.ServeOverviewProcess()
  }

  ; The window snaps to edges while a modifier of the drag hotkey is down. After the user releases all of them, the window follows the pointer freely until the mouse button is up. A hotkey without modifiers always snaps.
  _isSnapHeld(ctx) {
    for modifier in ctx.dragModifiers {
      if (this._isModifierDown(modifier))
        return true
    }
    return !ctx.dragModifiers.Length
  }

  _isModifierDown(modifier) => IsHotkeyStatePressed(ResolveHotkeyStateKeyName(modifier)) || (modifier = "#" && IsHotkeyStatePressed("RWin"))

  ; AHK Sleep takes about 15 ms, which is too long for a smooth drag. This pause takes 1 to 2 ms.
  _pauseDragPoll() {
    DllCall("Winmm\timeBeginPeriod", "UInt", 1)
    DllCall("Sleep", "UInt", 1)
    DllCall("Winmm\timeEndPeriod", "UInt", 1)
  }

  _pollDragInput(ctx) {
    mouseButtonState := GetKeyState(ctx.mouseButton, "P") ? "D" : "U"
    if (mouseButtonState = "U")
      return "released"

    escButtonState := GetKeyState("Escape", "P") ? "D" : "U"
    if (escButtonState = "D") {
      ctx.EscButtonState := escButtonState
      return "cancelled"
    }

    if (!ctx.quickPositionHotkey_wasUp)
      ctx.quickPositionHotkey_wasUp := !IsHotkeyStatePressed(ctx.quickPositionHotkey)

    MouseGetPos(&xMouLst, &yMouLst)
    ctx.xMouLst := xMouLst
    ctx.yMouLst := yMouLst
    ctx.xMouDif := xMouLst - ctx.xMouSrc
    ctx.yMouDif := yMouLst - ctx.yMouSrc

    return "continue"
  }

  saveOriginalWindowState(hwnd) {
    max := WinGetMinMax("ahk_id " hwnd)
    WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)

    this.windowState := { max: max, x: x, y: y, w: w, h: h }
    OutputDebug("SAVE state: max: " max ", x: " x ", y: " y ", w: " w ", h: " h "`n")
  }
  
  restoreOriginalWindowState(hwnd) {
    max := this.windowState.max
    x := this.windowState.x
    y := this.windowState.y
    w := this.windowState.w
    h := this.windowState.h
    
    OutputDebug("LOAD state: max: " max ", x: " x ", y: " y ", w: " w ", h: " h "`n")
    IsMaximized := WinGetMinMax("ahk_id " hwnd)
    if (IsMaximized && ! this.windowState.max) {
      WinRestore("ahk_id " hwnd)
      WinMove(x, y, w, h, "ahk_id " hwnd)
    } else if (! IsMaximized && this.windowState.max) {
      WinMove(x, y, w, h, "ahk_id " hwnd)
      WinMaximize("ahk_id " hwnd)
    } else {
      WinMove(x, y, w, h, "ahk_id " hwnd)
    }
  }

  _applyWindowRect(hwnd, x, y, w, h) {
    if (this.Config.UseSetWindowPos) {
      try {
        DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", Round(x), "Int", Round(y), "Int", Round(w), "Int", Round(h), "UInt", WindowFlags.SWP_NOZORDER | WindowFlags.SWP_NOACTIVATE)
        return
      }
    }

    WinMove(x, y, w, h, "ahk_id " hwnd)
  }

  _applyVisibleWindowRect(hwnd, x, y, w, h, leftInset, topInset, rightInset, bottomInset) {
    this._applyWindowRect(
      hwnd,
      x - leftInset,
      y - topInset,
      w + leftInset + rightInset,
      h + topInset + bottomInset
    )
  }

  _getVisibleRect(x, y, w, h, leftInset, topInset, rightInset, bottomInset) {
    return {
      left: x + leftInset,
      top: y + topInset,
      right: x + w - rightInset,
      bottom: y + h - bottomInset
    }
  }

  _detectDockedEdges(winRect, insets, screenRect, neighborEdges, tolerance) {
    visLeft := winRect.x + insets.left
    visTop := winRect.y + insets.top
    visRight := winRect.x + winRect.w - insets.right
    visBottom := winRect.y + winRect.h - insets.bottom

    docked := { left: false, right: false, top: false, bottom: false }

    if (Abs(visLeft - screenRect.left) <= tolerance)
      docked.left := true
    if (Abs(visRight - screenRect.right) <= tolerance)
      docked.right := true
    if (Abs(visTop - screenRect.top) <= tolerance)
      docked.top := true
    if (Abs(visBottom - screenRect.bottom) <= tolerance)
      docked.bottom := true

    for edge in neighborEdges["x"] {
      if (Abs(visLeft - edge) <= tolerance)
        docked.left := true
      if (Abs(visRight - edge) <= tolerance)
        docked.right := true
    }
    for edge in neighborEdges["y"] {
      if (Abs(visTop - edge) <= tolerance)
        docked.top := true
      if (Abs(visBottom - edge) <= tolerance)
        docked.bottom := true
    }

    return docked
  }

  _calcResizeMultipliers(mouseX, mouseY, winX, winY, winW, winH, use9Areas) {
    if (use9Areas) {
      xMul := 0
      yMul := 0
      if (mouseX < winX + winW / 3)
        xMul := 1
      if (mouseX > winX + winW * 2/3)
        xMul := -1
      if (mouseY < winY + winH / 3)
        yMul := 1
      if (mouseY > winY + winH * 2/3)
        yMul := -1
    } else {
      xMul := (mouseX < winX + winW / 2) ? 1 : -1
      yMul := (mouseY < winY + winH / 2) ? 1 : -1
    }
    return Map("xMul", xMul, "yMul", yMul)
  }

  _applyAxisResistance(&xMouDif, &yMouDif, threshold, xMul, yMul, dockState) {
    if (threshold <= 0)
      return

    absX := Abs(xMouDif)
    absY := Abs(yMouDif)
    xEdgeDocked := (xMul > 0 && dockState.left) || (xMul < 0 && dockState.right)
    yEdgeDocked := (yMul > 0 && dockState.top) || (yMul < 0 && dockState.bottom)

    if (absX >= absY) {
      yThresh := yEdgeDocked ? threshold * 2 : threshold
      if (absY < yThresh)
        yMouDif := 0
    } else {
      xThresh := xEdgeDocked ? threshold * 2 : threshold
      if (absX < xThresh)
        xMouDif := 0
    }
  }

  _applyOversizeResistance(&x, &y, &w, &h, insets, screenRect, xMul, yMul) {
    scrW := screenRect.right - screenRect.left
    scrH := screenRect.bottom - screenRect.top
    oversizeThreshX := Round(scrW * 0.3)
    oversizeThreshY := Round(scrH * 0.3)

    visLeft := x + insets.left
    if (visLeft < screenRect.left && xMul > 0) {
      absorbed := Min(screenRect.left - visLeft, oversizeThreshX)
      x += absorbed
      w -= absorbed
    }

    visRight := x + w - insets.right
    if (visRight > screenRect.right && xMul < 0) {
      absorbed := Min(visRight - screenRect.right, oversizeThreshX)
      w -= absorbed
    }

    visTop := y + insets.top
    if (visTop < screenRect.top && yMul > 0) {
      absorbed := Min(screenRect.top - visTop, oversizeThreshY)
      y += absorbed
      h -= absorbed
    }

    visBottom := y + h - insets.bottom
    if (visBottom > screenRect.bottom && yMul < 0) {
      absorbed := Min(visBottom - screenRect.bottom, oversizeThreshY)
      h -= absorbed
    }
  }

  _getMinTrackSize(hwnd) {
    ; Query the window's minimum tracking size via WM_GETMINMAXINFO
    mmi := Buffer(40, 0)
    try SendMessage(WindowFlags.WM_GETMINMAXINFO, 0, mmi.Ptr, "ahk_id " hwnd)
    minW := NumGet(mmi, 24, "Int") ; ptMinTrackSize.x
    minH := NumGet(mmi, 28, "Int") ; ptMinTrackSize.y
    ; Fall back to system defaults if the window returned zeros
    if (minW <= 0)
      minW := DllCall("GetSystemMetrics", "Int", WindowFlags.SM_CXMINTRACK)
    if (minH <= 0)
      minH := DllCall("GetSystemMetrics", "Int", WindowFlags.SM_CYMINTRACK)
    return { w: minW, h: minH }
  }

  _clampToMinSize(&x, &y, &w, &h, xSrc, ySrc, wSrc, hSrc, xMul, yMul, minSize) {
    if (w < minSize.w) {
      w := minSize.w
      ; Pin the fixed edge: when dragging from left (xMul=1), right edge is fixed
      if (xMul > 0)
        x := xSrc + wSrc - minSize.w
    }
    if (h < minSize.h) {
      h := minSize.h
      ; Pin the fixed edge: when dragging from top (yMul=1), bottom edge is fixed
      if (yMul > 0)
        y := ySrc + hSrc - minSize.h
    }
  }

  _getInvisibleBorderOffsets(hwnd, &leftInset, &topInset, &rightInset, &bottomInset) {
    leftInset := 0
    topInset := 0
    rightInset := 0
    bottomInset := 0

    if (!this.Config.CompensateInvisibleBorders)
      return false

    WinGetPos(&winX, &winY, &winW, &winH, "ahk_id " hwnd)
    frame := WindowInfo.ReadDwmFrame(hwnd)
    if (!IsObject(frame))
      return false

    leftInset := Max(0, frame.left - winX)
    topInset := Max(0, frame.top - winY)
    rightInset := Max(0, (winX + winW) - frame.right)
    bottomInset := Max(0, (winY + winH) - frame.bottom)
    return true
  }

  _isSystemWindow(hwnd) {
    if (!hwnd)
      return true

    if (!DllCall("IsWindowVisible", "Ptr", hwnd))
      return true

    if (WindowInfo.IsCloaked(hwnd))
      return true

    exStyle := WinGetExStyle("ahk_id " hwnd)
    if (exStyle & WindowFlags.WS_EX_TOOLWINDOW)
      return true
    if (exStyle & WindowFlags.WS_EX_LAYERED)
      return true

    className := ""
    try className := WinGetClass("ahk_id " hwnd)
    if (className = "Shell_TrayWnd" || className = "Shell_SecondaryTrayWnd" || className = "Windows.UI.Core.CoreWindow" || className = "Button" || className = "SysPager" || className = "WorkerW" || className = "Progman")
      return true

    processName := ""
    try processName := WinGetProcessName("ahk_id " hwnd)
    if (processName = "StartMenuExperienceHost.exe" || processName = "SearchHost.exe")
      return true

    return false
  }

  formatWindowGeometryInfo(x, y, w, h) {
    return "x: " . Round(x) . ", y: " . Round(y) . "`n(" . Round(w) . " x " . Round(h) . ")"
  }

  quickPositionWindowOnEdge(hwnd, &xWin, &yWin, &wWin, &hWin) {
    ; 16-zone grid: mouse position maps to a grid cell (0..15 on each axis).
    ; Cells fold symmetrically around the center, giving 8 size tiers per axis.
    ; The sizeSteps array maps folded index (1..8) to the fraction of screen filled.
    static sizeSteps := [1/4, 1/3, 0.382, 1/2, 0.618, 2/3, 3/4, 1]

    CurScrLeft := 0
    CurScrRight := A_ScreenWidth
    CurScrTop := 0
    CurScrBottom := A_ScreenHeight
    GetCurrentScreenBorders(&CurScrLeft, &CurScrRight, &CurScrTop, &CurScrBottom)
    scrWidth  := CurScrRight - CurScrLeft
    scrHeight := CurScrBottom - CurScrTop
    MouseGetPos(&mouseX, &mouseY)

    localX := mouseX - CurScrLeft
    localY := mouseY - CurScrTop

    cellX := Floor((16 * localX) / scrWidth)  ; 0..15
    cellY := Floor((16 * localY) / scrHeight) ; 0..15

    ; Fold to symmetric index (1..8): cells 0..7 → 1..8, cells 8..15 → 8..1
    foldX := (cellX < 8) ? cellX + 1 : 16 - cellX
    foldY := (cellY < 8) ? cellY + 1 : 16 - cellY

    ; Center zone detection (mouse near screen center)
    dxCenter := Abs(localX - scrWidth / 2)
    dyCenter := Abs(localY - scrHeight / 2)
    cellW := scrWidth / 16
    cellH := scrHeight / 16

    if (dxCenter < cellW * 0.33 && dyCenter < cellH * 0.33) {
      ; Inner center — 33% of screen
      xWin := CurScrLeft + 0.33 * scrWidth
      yWin := CurScrTop + 0.33 * scrHeight
      wWin := scrWidth * 0.33
      hWin := scrHeight * 0.33
    } else if (dxCenter < cellW * 0.66 && dyCenter < cellH * 0.66) {
      ; Middle center — 50% of screen
      xWin := CurScrLeft + 0.25 * scrWidth
      yWin := CurScrTop + 0.25 * scrHeight
      wWin := scrWidth * 0.5
      hWin := scrHeight * 0.5
    } else if (dxCenter < cellW && dyCenter < cellH) {
      ; Outer center — golden ratio inset
      inset := 0.382 * 0.382
      xWin := CurScrLeft + inset * scrWidth
      yWin := CurScrTop + inset * scrHeight
      wWin := scrWidth * (1 - 2 * inset)
      hWin := scrHeight * (1 - 2 * inset)
    } else {
      ; Edge/corner tile — look up size from sizeSteps
      wWin := scrWidth * sizeSteps[foldX]
      hWin := scrHeight * sizeSteps[foldY]

      xWin := (cellX < 8) ? CurScrLeft : CurScrLeft + scrWidth - wWin
      yWin := (cellY < 8) ? CurScrTop : CurScrTop + scrHeight - hWin
    }

    ; Track pre-snap state and set square corners
    if (!this._snappedWindows.Has(hwnd)) {
      WinGetPos(&preX, &preY, &preW, &preH, "ahk_id " hwnd)
      this._snappedWindows[hwnd] := Map("x", preX, "y", preY, "w", preW, "h", preH)
    }
    this._setCornerRounding(hwnd, WindowFlags.DWMWCP_DONOTROUND)
  }

  _setCornerRounding(hwnd, mode) {
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", WindowFlags.DWMWA_WINDOW_CORNER_PREFERENCE, "Int*", mode, "UInt", Win32Sizes.DWORD)
  }

  _createOverlay() {
    this._destroyOverlay()
    this._overlayGui := this._createOverlayGui()
  }

  _showOverlay(x, y, w, h) {
    if (!IsObject(this._overlayGui))
      this._createOverlay()
    this._overlayGui.Show("x" Round(x) " y" Round(y) " w" Round(w) " h" Round(h) " NoActivate")
  }

  _destroyOverlay() {
    if (IsObject(this._overlayGui)) {
      try this._overlayGui.Destroy()
      this._overlayGui := ""
    }
  }

  _createOverlayGui() {
    overlayGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20")
    overlayGui.BackColor := this.Config.OverlayColor
    overlayGui.Show("Hide NoActivate") ; Show hidden first to establish the window
    WinSetTransparent(Number(this.Config.OverlayOpacity), "ahk_id " overlayGui.Hwnd)
    this._setCornerRounding(overlayGui.Hwnd, WindowFlags.DWMWCP_ROUND)
    return overlayGui
  }

  _createSnapPreview() {
    this._destroySnapPreview()
    this._snapPreviewGui := this._createOverlayGui()
  }

  _showSnapPreview(x, y, w, h) {
    if (!IsObject(this._snapPreviewGui))
      this._createSnapPreview()
    this._snapPreviewGui.Show("x" Round(x) " y" Round(y) " w" Round(w) " h" Round(h) " NoActivate")
  }

  _hideSnapPreview() {
    if (IsObject(this._snapPreviewGui) && DllCall("IsWindowVisible", "Ptr", this._snapPreviewGui.Hwnd)) {
      try this._snapPreviewGui.Show("Hide")
    }
  }

  _destroySnapPreview() {
    if (IsObject(this._snapPreviewGui)) {
      try this._snapPreviewGui.Destroy()
      this._snapPreviewGui := ""
    }
  }

  _snapToScreenEdges(&x, &y, &w, &h, insets, snapDist, screenRect, xMul, yMul) {
    vis := this._getVisibleRect(x, y, w, h, insets.left, insets.top, insets.right, insets.bottom)

    if (vis.left < screenRect.left + snapDist) && (vis.left > screenRect.left - snapDist) && (xMul > 0) {
      oldX := x
      x := screenRect.left - insets.left
      w := w + (oldX - x)
    }
    if (vis.top < screenRect.top + snapDist) && (vis.top > screenRect.top - snapDist) && (yMul > 0) {
      oldY := y
      y := screenRect.top - insets.top
      h := h + (oldY - y)
    }
    if (vis.right > screenRect.right - snapDist) && (vis.right < screenRect.right + snapDist) && (xMul < 0) {
      w := screenRect.right - x + insets.right
    }
    if (vis.bottom > screenRect.bottom - snapDist) && (vis.bottom < screenRect.bottom + snapDist) && (yMul < 0) {
      h := screenRect.bottom - y + insets.bottom
    }
  }

  _snapToNeighborEdges(&x, &y, &w, &h, insets, snapDist, neighborEdges, xMul, yMul) {
    vis := this._getVisibleRect(x, y, w, h, insets.left, insets.top, insets.right, insets.bottom)

    for edge in neighborEdges["x"] {
      if (xMul > 0 && Abs(vis.left - edge) <= snapDist) {
        oldX := x
        x := edge - insets.left
        w := w + (oldX - x)
        break
      }
      if (xMul < 0 && Abs(vis.right - edge) <= snapDist) {
        w := edge - x + insets.right
        break
      }
    }

    for edge in neighborEdges["y"] {
      if (yMul > 0 && Abs(vis.top - edge) <= snapDist) {
        oldY := y
        y := edge - insets.top
        h := h + (oldY - y)
        break
      }
      if (yMul < 0 && Abs(vis.bottom - edge) <= snapDist) {
        h := edge - y + insets.bottom
        break
      }
    }
  }

  _getNeighborEdges(excludeHwnd) {
    axes := this._neighborAxes(this._getNeighborFrames(excludeHwnd))
    result := Map("x", [], "y", [])
    for axis, edges in axes {
      for edge in edges
        result[axis].Push(edge.position)
    }
    return result
  }

  ; The positions of the edges next to the moving window. An edge far above, below or beside it does not attract it.
  _nearEdges(edges, spanStart, spanEnd, distance) {
    positions := []
    for edge in edges {
      if (edge.start <= spanEnd + distance && edge.end >= spanStart - distance)
        positions.Push(edge.position)
    }
    return positions
  }

  ; The guide line is as long as the moving window together with the edge that attracts it, not as the screen.
  _guideArea(axis, snap, visible, edges, distance, workArea) {
    if (!IsObject(snap))
      return workArea
    spanStart := axis = "x" ? visible.top : visible.left
    spanEnd := axis = "x" ? visible.bottom : visible.right
    lineStart := spanStart
    lineEnd := spanEnd
    if (!snap.screen) {
      for edge in edges {
        if (edge.position = snap.guide && edge.start <= spanEnd + distance && edge.end >= spanStart - distance) {
          lineStart := Min(lineStart, edge.start)
          lineEnd := Max(lineEnd, edge.end)
        }
      }
    }
    if (axis = "x")
      return {left: workArea.left, right: workArea.right, top: Max(workArea.top, lineStart), bottom: Min(workArea.bottom, lineEnd)}
    return {left: Max(workArea.left, lineStart), right: Min(workArea.right, lineEnd), top: workArea.top, bottom: workArea.bottom}
  }

  ; The parts of an edge that no window above covers. The frames are in z-order, the top window first. A part shorter than 24 px is left out.
  _visibleEdgeParts(frames, frameIndex, axis, position) {
    frame := frames[frameIndex]
    parts := [axis = "x" ? {start: frame.top, end: frame.bottom} : {start: frame.left, end: frame.right}]
    Loop frameIndex - 1 {
      above := frames[A_Index]
      if (axis = "x" ? (above.left >= position || above.right <= position) : (above.top >= position || above.bottom <= position))
        continue
      coverStart := axis = "x" ? above.top : above.left
      coverEnd := axis = "x" ? above.bottom : above.right
      remaining := []
      for part in parts {
        if (part.end <= coverStart || part.start >= coverEnd) {
          remaining.Push(part)
          continue
        }
        if (coverStart - part.start >= 24)
          remaining.Push({start: part.start, end: coverStart})
        if (part.end - coverEnd >= 24)
          remaining.Push({start: coverEnd, end: part.end})
      }
      parts := remaining
      if (!parts.Length)
        break
    }
    return parts
  }

  ; The visible edges of the frames as {position, start, end}. With an area: only the edges in it.
  _neighborAxes(frames, area:=0) {
    xEdges := []
    yEdges := []
    for frameIndex, frame in frames {
      if (IsObject(area) && (frame.left >= area.right || frame.right <= area.left || frame.top >= area.bottom || frame.bottom <= area.top))
        continue
      for edge in [frame.left, frame.right] {
        if (!IsObject(area) || (edge >= area.left && edge <= area.right)) {
          for part in this._visibleEdgeParts(frames, frameIndex, "x", edge)
            xEdges.Push({position: edge, start: part.start, end: part.end})
        }
      }
      for edge in [frame.top, frame.bottom] {
        if (!IsObject(area) || (edge >= area.top && edge <= area.bottom)) {
          for part in this._visibleEdgeParts(frames, frameIndex, "y", edge)
            yEdges.Push({position: edge, start: part.start, end: part.end})
        }
      }
    }
    return Map("x", xEdges, "y", yEdges)
  }

  _getNeighborFrames(excludeHwnd) {
    frames := []
    workspacePlugin := 0
    if (HasMethod(this.App, "_findPluginInstanceById"))
      try workspacePlugin := this.App._findPluginInstanceById("SyntheticWorkspaces")
    checkWorkspace := IsObject(workspacePlugin) && HasMethod(workspacePlugin, "IsWinDragSnapCandidate")

    for hwnd in WinGetList() {
      if (hwnd = excludeHwnd)
        continue
      try {
        if (WinGetMinMax("ahk_id " hwnd) = -1 || this._isSystemWindow(hwnd))
          continue
        if (checkWorkspace && !workspacePlugin.IsWinDragSnapCandidate(hwnd))
          continue
        frame := WindowInfo.ReadDwmFrame(hwnd)
        if (IsObject(frame) && frame.right > frame.left && frame.bottom > frame.top)
          frames.Push(frame)
      } catch
        continue
    }
    return frames
  }

  _getStickyNeighbors(hwnd, insets, xMul, yMul) {
    ; Find windows whose edges touch the edges being resized.
    ; "follows" flags: neighbor's opposite edge touches my edge (e.g. neighbor is to my right).
    ; "aligns" flags: perpendicular neighbor's same-side edge is co-linear with mine
    ;   (e.g. neighbor below me has its left edge aligned with my left edge).
    WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hwnd)
    vis := this._getVisibleRect(wx, wy, ww, wh, insets.left, insets.top, insets.right, insets.bottom)
    tolerance := 5
    neighbors := []

    for otherHwnd in WinGetList() {
      if (otherHwnd = hwnd)
        continue
      try {
        if (WinGetMinMax("ahk_id " otherHwnd) != 0)
          continue
      } catch
        continue
      if (this._isSystemWindow(otherHwnd))
        continue

      nli := 0, nti := 0, nri := 0, nbi := 0
      this._getInvisibleBorderOffsets(otherHwnd, &nli, &nti, &nri, &nbi)
      WinGetPos(&nx, &ny, &nw, &nh, "ahk_id " otherHwnd)
      nVis := this._getVisibleRect(nx, ny, nw, nh, nli, nti, nri, nbi)

      ; Windows must overlap on the perpendicular axis to share an edge
      vOverlap := (nVis.top < vis.bottom - tolerance) && (nVis.bottom > vis.top + tolerance)
      hOverlap := (nVis.left < vis.right - tolerance) && (nVis.right > vis.left + tolerance)

      ; Adjacency detection (ungated by xMul/yMul)
      isRight := vOverlap && Abs(nVis.left - vis.right) <= tolerance
      isLeft  := vOverlap && Abs(nVis.right - vis.left) <= tolerance
      isBelow := hOverlap && Abs(nVis.top - vis.bottom) <= tolerance
      isAbove := hOverlap && Abs(nVis.bottom - vis.top) <= tolerance

      fRight := false, fLeft := false, fBottom := false, fTop := false
      aLeft := false, aRight := false, aTop := false, aBottom := false

      ; Direct edge followers: neighbor's opposite edge touches my moving edge
      if (xMul < 0 && isRight)
        fRight := true
      if (xMul > 0 && isLeft)
        fLeft := true
      if (yMul < 0 && isBelow)
        fBottom := true
      if (yMul > 0 && isAbove)
        fTop := true

      ; Aligned edges: perpendicular neighbor's same-side edge matches mine
      if ((isBelow || isAbove) && xMul > 0 && Abs(nVis.left - vis.left) <= tolerance)
        aLeft := true
      if ((isBelow || isAbove) && xMul < 0 && Abs(nVis.right - vis.right) <= tolerance)
        aRight := true
      if ((isLeft || isRight) && yMul > 0 && Abs(nVis.top - vis.top) <= tolerance)
        aTop := true
      if ((isLeft || isRight) && yMul < 0 && Abs(nVis.bottom - vis.bottom) <= tolerance)
        aBottom := true

      if (fRight || fLeft || fBottom || fTop || aLeft || aRight || aTop || aBottom)
        neighbors.Push({ hwnd: otherHwnd, origX: nx, origY: ny, origW: nw, origH: nh,
          followsRight: fRight, followsLeft: fLeft, followsBottom: fBottom, followsTop: fTop,
          alignsLeft: aLeft, alignsRight: aRight, alignsTop: aTop, alignsBottom: aBottom })
    }
    return neighbors
  }

  _applyStickyResize(neighbors, dLeft, dRight, dTop, dBottom) {
    for n in neighbors {
      nx := n.origX + (n.followsRight ? dRight : 0) + (n.alignsLeft ? dLeft : 0)
      nw := n.origW - (n.followsRight ? dRight : 0) + (n.followsLeft ? dLeft : 0) - (n.alignsLeft ? dLeft : 0) + (n.alignsRight ? dRight : 0)
      ny := n.origY + (n.followsBottom ? dBottom : 0) + (n.alignsTop ? dTop : 0)
      nh := n.origH - (n.followsBottom ? dBottom : 0) + (n.followsTop ? dTop : 0) - (n.alignsTop ? dTop : 0) + (n.alignsBottom ? dBottom : 0)
      this._applyWindowRect(n.hwnd, nx, ny, nw, nh)
    }
  }

  _restoreStickyNeighbors(neighbors) {
    for n in neighbors
      this._applyWindowRect(n.hwnd, n.origX, n.origY, n.origW, n.origH)
  }

  _renderDragFeedback(hwnd, x, y, w, h, insets, isQuickPositioning, showContentKey) {
    this._traceMark("compute")
    showContent := isQuickPositioning ? this.Config.ShowWindowContentOnQuickPosition : this.Config[showContentKey]
    if (showContent) {
      if (isQuickPositioning)
        this._sendDragFrame(hwnd, x - insets.left, y - insets.top, w + insets.left + insets.right, h + insets.top + insets.bottom)
      else
        this._sendDragFrame(hwnd, x, y, w, h)
    } else {
      this._showOverlay(x, y, w, h)
    }
    this._traceMark("move")
    this._traceNote("target=" Round(x) "," Round(y) " " Round(w) "x" Round(h))
  }

  _finalizeDragFeedback(hwnd, x, y, w, h, insets, isQuickPositioning, showContentKey, cancelled) {
    showContent := isQuickPositioning ? this.Config.ShowWindowContentOnQuickPosition : this.Config[showContentKey]
    if (!showContent) {
      this._destroyOverlay()
      if (!cancelled) {
        if (isQuickPositioning)
          this._applyVisibleWindowRect(hwnd, x, y, w, h, insets.left, insets.top, insets.right, insets.bottom)
        else
          this._applyWindowRect(hwnd, x, y, w, h)
      }
    }
  }

  _handleSnapPreview(mouseX, mouseY, isQuickPositioning, &pendingSnapZone) {
    if (!isQuickPositioning && this.Config.SnapOnRelease) {
      zone := ""
      if (this._detectSnapZone(mouseX, mouseY, &zone)) {
        pendingSnapZone := zone
        this._showSnapPreview(zone["x"], zone["y"], zone["w"], zone["h"])
      } else {
        this._hideSnapPreview()
      }
    } else {
      this._hideSnapPreview()
    }
  }

  _applySnapZone(hwnd, zone, insets) {
    action := zone["action"]
    if (action = "minimize") {
      WinMinimize("ahk_id " hwnd)
    } else {
      WinGetPos(&preSnapX, &preSnapY, &preSnapW, &preSnapH, "ahk_id " hwnd)
      this._snappedWindows[hwnd] := Map("x", preSnapX, "y", preSnapY, "w", preSnapW, "h", preSnapH)
      this._applyVisibleWindowRect(
        hwnd,
        zone["x"],
        zone["y"],
        zone["w"],
        zone["h"],
        insets.left,
        insets.top,
        insets.right,
        insets.bottom
      )
      this._setCornerRounding(hwnd, WindowFlags.DWMWCP_DONOTROUND)
    }
  }

  _detectSnapZone(mouseX, mouseY, &zone) {
    zone := ""

    threshold := Max(1, Round(Number(this.Config.SnapEdgeThreshold)))

    ; Use the full monitor bounds to find which monitor the cursor is on,
    ; so snap zones still work when cursor enters the taskbar area.
    ; Then use MonitorGetWorkArea on that monitor for zone geometry.
    monitorIndex := WindowInfo.MonitorAt(mouseX, mouseY)
    if (!monitorIndex)
      return false
    MonitorGetWorkArea(monitorIndex, &CurScrLeft, &CurScrTop, &CurScrRight, &CurScrBottom)

    scrWidth := CurScrRight - CurScrLeft
    scrHeight := CurScrBottom - CurScrTop
    if (scrWidth <= 0 || scrHeight <= 0)
      return false

    leftHit := mouseX <= (CurScrLeft + threshold)
    rightHit := mouseX >= (CurScrRight - threshold)
    topHit := mouseY <= (CurScrTop + threshold)
    bottomHit := mouseY >= (CurScrBottom - threshold)

    ; Corners have priority over edges.
    if (this.Config.SnapQuarterCorners) {
      halfW := Round(scrWidth / 2)
      halfH := Round(scrHeight / 2)
      if (leftHit && topHit) {
        zone := Map("x", CurScrLeft, "y", CurScrTop, "w", halfW, "h", halfH, "action", "tile")
        return true
      }
      if (rightHit && topHit) {
        zone := Map("x", CurScrLeft + scrWidth - halfW, "y", CurScrTop, "w", halfW, "h", halfH, "action", "tile")
        return true
      }
      if (leftHit && bottomHit) {
        zone := Map("x", CurScrLeft, "y", CurScrTop + scrHeight - halfH, "w", halfW, "h", halfH, "action", "tile")
        return true
      }
      if (rightHit && bottomHit) {
        zone := Map("x", CurScrLeft + scrWidth - halfW, "y", CurScrTop + scrHeight - halfH, "w", halfW, "h", halfH, "action", "tile")
        return true
      }
    }

    if (this.Config.SnapMaximizeOnTop && topHit) {
      zone := Map("x", CurScrLeft, "y", CurScrTop, "w", scrWidth, "h", scrHeight, "action", "maximize")
      return true
    }

    if (this.Config.SnapMinimizeOnBottom && bottomHit) {
      previewHeight := Max(60, Round(scrHeight * 0.18))
      zone := Map("x", CurScrLeft, "y", CurScrBottom - previewHeight, "w", scrWidth, "h", previewHeight, "action", "minimize")
      return true
    }

    if (this.Config.SnapHalfScreen) {
      halfW := Round(scrWidth / 2)
      if (leftHit) {
        zone := Map("x", CurScrLeft, "y", CurScrTop, "w", halfW, "h", scrHeight, "action", "tile")
        return true
      }
      if (rightHit) {
        zone := Map("x", CurScrLeft + scrWidth - halfW, "y", CurScrTop, "w", halfW, "h", scrHeight, "action", "tile")
        return true
      }
    }

    return false
  }

  _createInfoTip() {
    if (!this.Config.ShowGeometryTooltip)
      return
    this._destroyInfoTip()
    this._infoTipGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20")
    this._infoTipGui.BackColor := "1A1A2E"
    this._infoTipGui.MarginX := 12
    this._infoTipGui.MarginY := 8
    this._infoTipGui.SetFont("s10 cE0E0E0", "Segoe UI")
    this._infoTipTextCtrl := this._infoTipGui.Add("Text", "vInfoText w160 R2 Center", "`n")
    this._infoTipGui.Show("AutoSize Hide NoActivate")
    WinSetTransparent(220, "ahk_id " this._infoTipGui.Hwnd)
    this._setCornerRounding(this._infoTipGui.Hwnd, WindowFlags.DWMWCP_ROUND)
    this._lastInfoTipText := ""
    this._infoTipVisible := false
  }

  _updateInfoTip(text, centerX, centerY) {
    this._drawInfoTip(text, centerX, centerY)
    this._traceMark("tooltip")
  }

  _drawInfoTip(text, centerX, centerY) {
    if (!IsObject(this._infoTipGui) || !IsObject(this._infoTipTextCtrl))
      this._createInfoTip()

    infoTipGui := this._infoTipGui
    infoTipTextCtrl := this._infoTipTextCtrl
    if (!IsObject(infoTipGui) || !IsObject(infoTipTextCtrl) || !infoTipGui.Hwnd) {
      this._createInfoTip()
      infoTipGui := this._infoTipGui
      infoTipTextCtrl := this._infoTipTextCtrl
    }

    if (!IsObject(infoTipGui) || !IsObject(infoTipTextCtrl) || !infoTipGui.Hwnd)
      return

    if (this._lastInfoTipText != text) {
      try infoTipTextCtrl.Text := text
      catch {
        this._createInfoTip()
        infoTipGui := this._infoTipGui
        infoTipTextCtrl := this._infoTipTextCtrl
        if (!IsObject(infoTipGui) || !IsObject(infoTipTextCtrl))
          return
        infoTipTextCtrl.Text := text
      }
      this._lastInfoTipText := text
    }
    try infoTipGui.GetPos(,, &tipW, &tipH)
    catch {
      this._createInfoTip()
      infoTipGui := this._infoTipGui
      infoTipTextCtrl := this._infoTipTextCtrl
      if (!IsObject(infoTipGui) || !IsObject(infoTipTextCtrl) || !infoTipGui.Hwnd)
        return
      tipW := 180
      tipH := 50
    }
    if (!tipW)
      tipW := 180
    if (!tipH)
      tipH := 50
    newX := Round(centerX - tipW / 2)
    newY := Round(centerY - tipH / 2)
    if (!this._infoTipVisible) {
      try infoTipGui.Show("x" newX " y" newY " NoActivate")
      catch {
        this._createInfoTip()
        infoTipGui := this._infoTipGui
        infoTipTextCtrl := this._infoTipTextCtrl
        if (!IsObject(infoTipGui) || !IsObject(infoTipTextCtrl) || !infoTipGui.Hwnd)
          return
        infoTipTextCtrl.Text := text
        infoTipGui.Show("x" newX " y" newY " NoActivate")
      }
      this._infoTipVisible := true
    } else {
      try DllCall("SetWindowPos", "Ptr", infoTipGui.Hwnd, "Ptr", 0
          , "Int", newX, "Int", newY, "Int", 0, "Int", 0
          , "UInt", WindowFlags.SWP_NOSIZE | WindowFlags.SWP_NOZORDER | WindowFlags.SWP_NOACTIVATE)
      catch {
        this._infoTipVisible := false
      }
    }
  }

  _destroyInfoTip() {
    if (IsObject(this._infoTipGui)) {
      try this._infoTipGui.Destroy()
    }
    this._infoTipGui := ""
    this._infoTipTextCtrl := ""
    this._lastInfoTipText := ""
    this._infoTipVisible := false
  }

  initEscapeHook() {
    doNothingFn := this.doNothing
    ; With any modifier: the drag keys themselves (Alt+Shift by default) are still down when the user presses Escape.
    Hotkey("*Escape", doNothingFn)
  }

  enableEscapeHook() {
    Hotkey("*Escape", "On")
  }
  disableEscapeHook() {
    Hotkey("*Escape", "Off")
  }

  doNothing(*) {
    return
  }
}
