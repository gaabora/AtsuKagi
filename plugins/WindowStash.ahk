#Include ..\lib\WindowInfo.ahk
#Include ..\lib\WindowLook.ahk
#Include ..\lib\Animation.ahk

class WindowStash extends AKPlugin {
  StashedWindows := Map()
  RevealedHwnd := 0
  _pollFn := 0
  _exitFn := 0
  _displayChangeFn := 0
  _displayChangeTimerFn := 0
  _displaySignature := ""
  _handleMouseDownFn := 0
  _handleMenuFn := 0
  _colorChangedFn := 0
  _handleWindows := Map()
  _polling := false
  _draggingHandle := false
  _lastMouseX := ""
  _lastMouseY := ""
  _lastActiveHwnd := 0
  _animating := false
  _overlayGui := ""

  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "WindowStash",
        "title", "Window Stash",
        "description", "Temporarily hide windows at a screen edge and reveal them with an always-available handle",
        "category", "Window Management"
      ),
      "page", Map(
        "description", "Configure edge-stashed window behavior",
        "icon", "icons10-window"
      ),
      "config", [
        Map(
          "key", "HoverTolerance",
          "label", "Hide tolerance",
          "description", "Extra space in pixels around a revealed window before it hides",
          "type", "integer", "control", "range", "default", 15, "section", "Behavior",
          "validation", Map("min", 0, "max", 64, "step", 1)
        ),
        Map(
          "key", "PollInterval",
          "label", "Polling interval",
          "description", "Milliseconds between pointer and active-window checks",
          "type", "integer", "control", "range", "default", 50, "section", "Behavior",
          "validation", Map("min", 20, "max", 250, "step", 10)
        ),
        Map(
          "key", "ShiftFocusWhenStashed",
          "label", "Shift focus",
          "description", "Focus another window when the active window is hidden",
          "type", "boolean", "control", "switch", "default", true, "section", "Behavior"
        ),
        Map(
          "key", "RestorePositionOnUnstash",
          "label", "Restore position on unstash",
          "description", "Return the window to its position from before it was stashed",
          "type", "boolean", "control", "switch", "default", false, "section", "Behavior"
        ),
        Map(
          "key", "WindowEdgeOffset",
          "label", "Window edge offset",
          "description", "Gap in pixels between a revealed stashed window and its screen edge",
          "type", "integer", "control", "range", "default", 0, "section", "Behavior",
          "validation", Map("min", 0, "max", 200, "step", 1)
        ),
        Map(
          "key", "AnimateTransitions",
          "label", "Animate transitions",
          "description", "Animate windows while stashing, revealing, and restoring",
          "type", "boolean", "control", "switch", "default", true, "section", "Visuals"
        ),
        Map(
          "key", "AnimationDuration",
          "label", "Animation duration",
          "description", "Duration of stash transitions in milliseconds",
          "type", "integer", "control", "range", "default", 180, "section", "Visuals",
          "validation", Map("min", 50, "max", 500, "step", 10)
        ),
        Map(
          "key", "RestoreSettleDelay",
          "label", "Window settle delay",
          "description", "Wait in milliseconds before showing or minimizing a stashed window, to reduce blinking",
          "type", "integer", "control", "range", "default", 200, "section", "Visuals",
          "validation", Map("min", 0, "max", 1000, "step", 10)
        ),
        Map(
          "key", "ShowWindowContent",
          "label", "Show window content",
          "description", "Animate the live window; when disabled, animate a colored rectangle and move the window at the end",
          "type", "boolean", "control", "switch", "default", true, "section", "Visuals"
        ),
        Map(
          "key", "OverlayColor",
          "label", "Ghost color",
          "description", "Color of the animated rectangle shown instead of window content, when the handle color source is Fixed",
          "type", "color", "control", "color", "default", "6B8AFD", "section", "Visuals"
        ),
        Map(
          "key", "OverlayOpacity",
          "label", "Ghost opacity",
          "description", "Opacity of the animated rectangle",
          "type", "integer", "control", "range", "default", 210, "section", "Visuals",
          "validation", Map("min", 20, "max", 255, "step", 5)
        ),
        Map(
          "key", "HandleColorSource",
          "label", "Handle color source",
          "description", "Window: the color of the window (auto from its icon, or set with a right click on the handle). Fixed: the colors below",
          "type", "string", "control", "select", "default", "window", "section", "Handle",
          "options", [Map("value", "window", "label", "Window"), Map("value", "fixed", "label", "Fixed")]
        ),
        Map(
          "key", "HandleColor",
          "label", "Handle color",
          "description", "Color of the stash handle, when the color source is Fixed",
          "type", "color", "control", "color", "default", "FF2D55", "section", "Handle"
        ),
        Map(
          "key", "HandleGripColor",
          "label", "Handle grip color",
          "description", "Color of the smaller grip line inside the handle",
          "type", "color", "control", "color", "default", "202020", "section", "Handle"
        ),
        Map(
          "key", "HandleOpacity",
          "label", "Handle opacity",
          "description", "Opacity of the stash handle",
          "type", "integer", "control", "range", "default", 245, "section", "Handle",
          "validation", Map("min", 40, "max", 255, "step", 5)
        ),
        Map(
          "key", "HandleThickness",
          "label", "Visible handle thickness",
          "description", "Visible thickness of the tab in pixels; a deeper part stays beyond the screen edge for pulling",
          "type", "integer", "control", "range", "default", 14, "section", "Handle",
          "validation", Map("min", 6, "max", 40, "step", 1)
        ),
        Map(
          "key", "HandleLength",
          "label", "Handle length",
          "description", "Length of the handle along the screen edge, in pixels",
          "type", "integer", "control", "range", "default", 72, "section", "Handle",
          "validation", Map("min", 24, "max", 240, "step", 4)
        ),
        Map(
          "key", "HandleDragDistance",
          "label", "Unstash drag distance",
          "description", "How far the handle must be pulled inward to unstash the window, in pixels",
          "type", "integer", "control", "range", "default", 120, "section", "Handle",
          "validation", Map("min", 40, "max", 400, "step", 10)
        ),
        Map(
          "key", "LockHandleDragAxis",
          "label", "Lock handle drag axis",
          "description", "Choose either repositioning or inward pulling for each handle drag",
          "type", "boolean", "control", "switch", "default", false, "section", "Handle"
        )
      ],
      "actions", [
        Map("action", "StashWindowLeft", "label", "Stash window left", "description", "Stash a specific or active window at the left screen edge", "category", "Stash", "params", [ActionFormat.WindowParam()]),
        Map("action", "StashWindowRight", "label", "Stash window right", "description", "Stash a specific or active window at the right screen edge", "category", "Stash", "params", [ActionFormat.WindowParam()]),
        Map("action", "StashWindowTop", "label", "Stash window top", "description", "Stash a specific or active window at the top screen edge", "category", "Stash", "params", [ActionFormat.WindowParam()]),
        Map("action", "StashWindowBottom", "label", "Stash window bottom", "description", "Stash a specific or active window at the bottom screen edge", "category", "Stash", "params", [ActionFormat.WindowParam()]),
        Map("action", "UnstashWindow", "label", "Unstash window", "description", "Restore a specific or active stashed window", "category", "Stash", "params", [ActionFormat.WindowParam()]),
        Map("action", "UnstashHoveredWindow", "label", "Unstash hovered window", "description", "Restore the stashed window under the pointer", "category", "Stash", "params", [], "target", "cursor"),
        Map("action", "RestoreAllStashedWindows", "label", "Restore all stashed windows", "description", "Restore every window managed by Window Stash", "category", "Stash", "params", [])
      ],
      "hooks", []
    )
  }

  _processPluginConfig() {
    this.__ApplyDefaultConfig()
  }

  _init() {
    this._pollFn := this._poll.Bind(this)
    this._exitFn := this._onExit.Bind(this)
    this._displayChangeFn := this._onDisplayChange.Bind(this)
    this._displayChangeTimerFn := this._applyDisplayChange.Bind(this)
    this._handleMouseDownFn := this._onHandleMouseDown.Bind(this)
    this._handleMenuFn := this._onHandleMenu.Bind(this)
    this._colorChangedFn := (*) => this._repaintHandles()
    WindowColors.Listeners.Push(this._colorChangedFn)
    this._displaySignature := this._getDisplaySignature()
    OnMessage(0x007E, this._displayChangeFn) ; WM_DISPLAYCHANGE
    OnMessage(0x001A, this._displayChangeFn) ; WM_SETTINGCHANGE
    OnMessage(0x0201, this._handleMouseDownFn) ; WM_LBUTTONDOWN
    OnMessage(0x0205, this._handleMenuFn) ; WM_RBUTTONUP
    OnExit(this._exitFn)
  }

  OnConfigChanged(key, value) {
    if (key = "PollInterval" && this.StashedWindows.Count) {
      SetTimer(this._pollFn, 0)
      SetTimer(this._pollFn, Integer(value))
      return
    }

    if (key = "HandleColor" || key = "HandleGripColor" || key = "HandleColorSource") {
      ; if (key = "HandleColor") {
      ;   this._setWindowBorderColor(hwnd, value)
      ;   info["stashBorderColor"] := this._getWindowBorderColor(hwnd)
      ; }
      this._repaintHandles()
      return
    }

    if (key = "HandleOpacity" || key = "HandleThickness" || key = "HandleLength" || key = "HandleDragDistance") {
      for hwnd, info in this.StashedWindows
        this._showHandle(hwnd, info)
      return
    }

    if (key = "WindowEdgeOffset") {
      for hwnd, info in this.StashedWindows {
        revealedFrame := this._getEdgeRevealedFrame(info["revealedFrame"], info["monitor"], info["edge"], info["frameInsets"])
        this._setRevealedFrame(info, revealedFrame)
        this._applyStashedWindowState(hwnd, info)
      }
      return
    }
  }

  StashWindowLeft(hwnd:=0) { ;;;
    return this._stashWindow(hwnd, "left")
  }

  StashWindowRight(hwnd:=0) { ;;;
    return this._stashWindow(hwnd, "right")
  }

  StashWindowTop(hwnd:=0) { ;;;
    return this._stashWindow(hwnd, "top")
  }

  StashWindowBottom(hwnd:=0) { ;;;
    return this._stashWindow(hwnd, "bottom")
  }

  UnstashWindow(hwnd:=0) { ;;;
    if (!hwnd)
      hwnd := WinExist("A")
    if (!this.StashedWindows.Has(hwnd) && this.RevealedHwnd)
      hwnd := this.RevealedHwnd
    if (!this.StashedWindows.Has(hwnd) && this.StashedWindows.Count = 1) {
      for stashedHwnd in this.StashedWindows {
        hwnd := stashedHwnd
        break
      }
    }
    return this._unstashWindow(hwnd, true)
  }

  UnstashHoveredWindow() { ;;;
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mouseX, &mouseY)
    hwnd := this._getStashedWindowAtPoint(mouseX, mouseY, true)
    if (!hwnd)
      return false
    return this._unstashWindow(hwnd, true)
  }

  RestoreAllStashedWindows() { ;;;
    hwnds := []
    for hwnd in this.StashedWindows
      hwnds.Push(hwnd)
    for hwnd in hwnds
      this._unstashWindow(hwnd, true)
    return true
  }

  _stashWindow(hwnd, edge) {
    if (!hwnd)
      hwnd := WinExist("A")
    if (!hwnd || !WinExist("ahk_id " hwnd))
      return false

    if (this.IsWindowBlocklisted(hwnd, A_ThisFunc) || this.IsInBlocklist("NoMoveResize", hwnd)) {
      this.ShowInfo("Window stashing is disabled for this window")
      return false
    }

    if (this.StashedWindows.Has(hwnd)) {
      info := this.StashedWindows[hwnd]
      if (info["edge"] = edge) {
        if (info["revealed"])
          this._hideWindow(hwnd)
        else
          this._revealWindow(hwnd, "activation")
        return true
      }

      currentFrame := info["revealed"] ? this._getWindowFrame(hwnd) : info["revealedFrame"]
      if (!currentFrame || this._isWindowMinimized(hwnd))
        currentFrame := info["revealedFrame"]
      currentMonitor := this._getMonitorForRect(currentFrame["x"], currentFrame["y"], currentFrame["w"], currentFrame["h"])
      targetMonitor := this._getMonitorForEdge(currentMonitor, edge)
      info["edge"] := edge
      revealedFrame := this._getEdgeRevealedFrame(currentFrame, targetMonitor, edge, info["frameInsets"])
      this._setRevealedFrame(info, revealedFrame, targetMonitor)
      this._restoreOverlappingWindows(hwnd, edge, info["monitor"], info["hiddenFrame"])
      if (info["revealed"])
        this._hideWindow(hwnd)
      else
        this._applyStashedWindowState(hwnd, info)
      return true
    }

    try {
      windowState := WinGetMinMax("ahk_id " hwnd)
      if (windowState = -1) {
        this.ShowInfo("Minimized windows cannot be stashed")
        return false
      }
      wasMaximized := windowState = 1
      if (wasMaximized)
        WinRestore("ahk_id " hwnd)
      WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
    } catch as err {
      this.outputDebugLine(AKApp.LOG_WARNING, "Unable to stash hwnd=" hwnd ": " err.Message)
      return false
    }

    currentMonitor := this._getMonitorForRect(x, y, w, h)
    monitor := this._getMonitorForEdge(currentMonitor, edge)
    originalFrame := Map("x", x, "y", y, "w", w, "h", h)
    frameInsets := this._getInvisibleBorderOffsets(hwnd, originalFrame)
    revealedFrame := wasMaximized
      ? Map(
        "x", monitor["left"] - frameInsets["left"],
        "y", monitor["top"] - frameInsets["top"],
        "w", monitor["right"] - monitor["left"] + frameInsets["left"] + frameInsets["right"],
        "h", monitor["bottom"] - monitor["top"] + frameInsets["top"] + frameInsets["bottom"]
      )
      : this._getEdgeRevealedFrame(originalFrame, monitor, edge, frameInsets)
    hiddenFrame := this._getHiddenFrame(revealedFrame, monitor, edge)

    this._restoreOverlappingWindows(hwnd, edge, monitor, hiddenFrame)
    this.StashedWindows[hwnd] := Map(
      "edge", edge,
      "monitor", monitor,
      "originalFrame", originalFrame,
      "wasMaximized", wasMaximized,
      "frameInsets", frameInsets,
      "revealedFrame", revealedFrame,
      "hiddenFrame", hiddenFrame,
      "revealed", true,
      "revealMode", "",
      "activationRevealUntil", 0,
      "restoreRevealUntil", 0,
      "suppressHandleHover", false,
      "suppressActivationReveal", false,
      "parkedMinimized", false,
      "transitionsDisabledByStash", false,
      "restoreTransitionsDisabled", "",
      "restoreTransparency", "",
      "transparencySuppressedByStash", false,
      ; "borderColor", this._getWindowBorderColor(hwnd),
      ; "stashBorderColor", "",
      "handleGui", "",
      "handleFrame", "",
      "handleOpacity", "",
      "handleColor", ""
    )

    ; this._setWindowBorderColor(hwnd, this.Config.HandleColor)
    ; this.StashedWindows[hwnd]["stashBorderColor"] := this._getWindowBorderColor(hwnd)
    this._hideWindow(hwnd)
    this._startPolling()
    return true
  }

  _unstashWindow(hwnd, restoreFrame, alreadyRevealed:=false) {
    if (!this.StashedWindows.Has(hwnd))
      return false

    info := this.StashedWindows[hwnd]
    this._destroyHandle(info)
    ; this._restoreWindowBorderColor(hwnd, info)
    if (restoreFrame && WinExist("ahk_id " hwnd)) {
      if (alreadyRevealed)
        this._restoreWindowTransparency(hwnd, info)
      else
        this._prepareRestoredWindow(hwnd, info, info["hiddenFrame"])
      this._transitionWindow(hwnd, this._getUnstashFrame(info, info["revealedFrame"]))
      if (info["wasMaximized"])
        try WinMaximize("ahk_id " hwnd)
      this._restoreWindowTransitions(hwnd, info)
    }

    this.StashedWindows.Delete(hwnd)
    if (this.RevealedHwnd = hwnd)
      this.RevealedHwnd := 0
    if (!this.StashedWindows.Count)
      this._stopPolling()
    return true
  }

  _revealWindow(hwnd, revealMode:="hover") {
    if (!this.StashedWindows.Has(hwnd) || !WinExist("ahk_id " hwnd)) {
      this._unstashWindow(hwnd, false)
      return false
    }

    info := this.StashedWindows[hwnd]
    if (this.RevealedHwnd && this.RevealedHwnd != hwnd)
      this._hideWindow(this.RevealedHwnd, false)

    this._logState("reveal", hwnd, info, "mode=" revealMode)
    wasParked := info["parkedMinimized"] || this._isWindowMinimized(hwnd)
    directExternalRestore := revealMode = "activation" && wasParked
    if (directExternalRestore) {
      restored := 1
      ; restored := this._prepareRestoredWindow(hwnd, info, info["revealedFrame"], true)
      this._restoreWindowTransparency(hwnd, info)
    } else {
      restored := this._prepareRestoredWindow(hwnd, info, info["hiddenFrame"])
      this._transitionWindow(hwnd, info["revealedFrame"])
    }
    this._restoreWindowTransitions(hwnd, info)
    info["revealed"] := true
    info["revealMode"] := revealMode
    info["restoreRevealUntil"] := restored ? A_TickCount + 300 : 0
    info["activationRevealUntil"] := revealMode = "activation"
      ? A_TickCount + Max(500, Integer(this.Config.AnimationDuration) + 250)
      : 0
    info["suppressActivationReveal"] := false
    this.RevealedHwnd := hwnd
    this._showHandle(hwnd, info)

    if (this.Config.ShiftFocusWhenStashed)
      try WinActivate("ahk_id " hwnd)
    return true
  }

  _hideWindow(hwnd, shiftFocus:=true) {
    if (!this.StashedWindows.Has(hwnd) || !WinExist("ahk_id " hwnd)) {
      this._unstashWindow(hwnd, false)
      return false
    }

    info := this.StashedWindows[hwnd]
    this._logState("hide", hwnd, info, "shiftFocus=" shiftFocus)
    if (shiftFocus && this.Config.ShiftFocusWhenStashed && WinExist("A") = hwnd)
      this._focusAnotherWindow(hwnd)

    this._transitionWindow(hwnd, info["hiddenFrame"])
    this._markWindowHidden(hwnd, info)
    this._applyStashedWindowState(hwnd, info)
    return true
  }

  _markWindowHidden(hwnd, info) {
    info["revealed"] := false
    info["revealMode"] := ""
    info["activationRevealUntil"] := 0
    info["restoreRevealUntil"] := 0
    if (this.RevealedHwnd = hwnd)
      this.RevealedHwnd := 0
  }

  _applyStashedWindowState(hwnd, info) {
    if (info["revealed"])
      this._moveWindow(hwnd, info["revealedFrame"])
    else
      this._parkHiddenWindow(hwnd, info)
    this._showHandle(hwnd, info)
  }

  _startPolling() {
    if (this.StashedWindows.Count != 1)
      return

    CoordMode("Mouse", "Screen")
    MouseGetPos(&mouseX, &mouseY)
    this._lastMouseX := mouseX
    this._lastMouseY := mouseY
    this._lastActiveHwnd := WinExist("A")
    SetTimer(this._pollFn, Integer(this.Config.PollInterval))
  }

  _stopPolling() {
    if (this._pollFn)
      SetTimer(this._pollFn, 0)
    this._lastMouseX := ""
    this._lastMouseY := ""
    this._lastActiveHwnd := 0
  }

  _poll() {
    if (this._polling || this._draggingHandle)
      return
    this._polling := true

    try {
      missing := []
      for hwnd in this.StashedWindows {
        if (!WinExist("ahk_id " hwnd))
          missing.Push(hwnd)
      }
      for hwnd in missing
        this._unstashWindow(hwnd, false)
      if (!this.StashedWindows.Count)
        return

      CoordMode("Mouse", "Screen")
      MouseGetPos(&mouseX, &mouseY)
      activeHwnd := WinExist("A")
      mouseMoved := mouseX != this._lastMouseX || mouseY != this._lastMouseY
      activeChanged := activeHwnd != this._lastActiveHwnd
      previousActiveHwnd := this._lastActiveHwnd
      this._lastMouseX := mouseX
      this._lastMouseY := mouseY
      this._lastActiveHwnd := activeHwnd
      if (activeChanged) {
        this._raiseHandles()
        if (this.StashedWindows.Has(activeHwnd))
          this._logState("active changed", activeHwnd, this.StashedWindows[activeHwnd], "from=" previousActiveHwnd)
      }

      for hwnd, info in this.StashedWindows {
        if (info["suppressHandleHover"] && (!IsObject(info["handleFrame"]) || !this._pointInFrame(mouseX, mouseY, info["handleFrame"])))
          info["suppressHandleHover"] := false
        if (info["suppressActivationReveal"] && activeHwnd && activeHwnd != hwnd) {
          info["suppressActivationReveal"] := false
          this._logState("activation suppression cleared", hwnd, info, "active=" activeHwnd)
        }
      }

      if (this.StashedWindows.Has(activeHwnd) && !this.StashedWindows[activeHwnd]["revealed"]) {
        activeInfo := this.StashedWindows[activeHwnd]
        if (activeInfo["suppressActivationReveal"] || this._isWindowMinimized(activeHwnd)) {
          if (activeChanged)
            this._logState("activation reveal suppressed", activeHwnd, activeInfo)
        } else {
          this._revealWindow(activeHwnd, "activation")
          return
        }
      }

      if (this.RevealedHwnd)
        this._updateRevealedFrame(this.RevealedHwnd)

      if (mouseMoved) {
        hoveredHwnd := this._getStashedWindowAtPoint(mouseX, mouseY)
        if (hoveredHwnd) {
          this._revealWindow(hoveredHwnd, "hover")
          return
        }
      }

      if (!this.RevealedHwnd)
        return

      revealedInfo := this.StashedWindows[this.RevealedHwnd]
      pointerOutside := !this._isPointerInRevealArea(revealedInfo, mouseX, mouseY)

      if (revealedInfo["revealMode"] = "handle")
        return

      if (revealedInfo["revealMode"] = "activation") {
        activationSettled := A_TickCount >= revealedInfo["activationRevealUntil"]
        if (activeHwnd && activeHwnd != this.RevealedHwnd && pointerOutside && activationSettled && (activeChanged || mouseMoved))
          this._hideWindow(this.RevealedHwnd, false)
        return
      }

      restoreSettled := A_TickCount >= revealedInfo["restoreRevealUntil"]
      if (pointerOutside && restoreSettled && (mouseMoved || activeChanged))
        this._hideWindow(this.RevealedHwnd, activeHwnd = this.RevealedHwnd)
    } finally {
      this._polling := false
    }
  }

  _getStashedWindowAtPoint(x, y, includeRevealed:=false) {
    for hwnd, info in this.StashedWindows {
      if (!info["revealed"] && !info["suppressHandleHover"] && IsObject(info["handleFrame"]) && this._pointInFrame(x, y, info["handleFrame"]))
        return hwnd
    }

    if (includeRevealed) {
      for hwnd in WinGetList() {
        if (!this.StashedWindows.Has(hwnd))
          continue
        info := this.StashedWindows[hwnd]
        if (info["revealed"] && this._pointInFrame(x, y, info["revealedFrame"]))
          return hwnd
      }
    }
    return 0
  }

  _updateRevealedFrame(hwnd) {
    if (this._animating || !this.StashedWindows.Has(hwnd))
      return

    info := this.StashedWindows[hwnd]
    if (!info["revealed"])
      return

    if (this._isWindowMinimized(hwnd)) {
      this._markWindowHidden(hwnd, info)
      info["suppressActivationReveal"] := true
      info["parkedMinimized"] := true
      this._suppressWindowTransitions(hwnd, info)
      this._logState("external minimize detected", hwnd, info, "transitionsDisabled=" info["transitionsDisabledByStash"])
      this._showHandle(hwnd, info)
      return
    }

    currentFrame := this._getWindowFrame(hwnd)
    if (!currentFrame || this._framesEqual(currentFrame, info["revealedFrame"]))
      return

    monitor := this._getMonitorForRect(currentFrame["x"], currentFrame["y"], currentFrame["w"], currentFrame["h"])
    info["frameInsets"] := this._getInvisibleBorderOffsets(hwnd, currentFrame)
    this._setRevealedFrame(info, currentFrame, monitor)
    this._showHandle(hwnd, info)
  }

  _onDisplayChange(*) {
    SetTimer(this._displayChangeTimerFn, 0)
    SetTimer(this._displayChangeTimerFn, -250)
  }

  _applyDisplayChange() {
    signature := this._getDisplaySignature()
    if (signature = this._displaySignature)
      return

    if (this._animating || this._draggingHandle) {
      SetTimer(this._displayChangeTimerFn, -100)
      return
    }
    this._displaySignature := signature

    hwnds := []
    for hwnd, info in this.StashedWindows {
      if (!WinExist("ahk_id " hwnd))
        continue
      hwnds.Push(hwnd)

      originalMonitor := this._getMonitorForRect(info["originalFrame"]["x"], info["originalFrame"]["y"], info["originalFrame"]["w"], info["originalFrame"]["h"])
      info["originalFrame"] := this._getClampedFrame(info["originalFrame"], originalMonitor)

      currentMonitor := this._getMonitorForRect(info["revealedFrame"]["x"], info["revealedFrame"]["y"], info["revealedFrame"]["w"], info["revealedFrame"]["h"])
      targetMonitor := this._getMonitorForEdge(currentMonitor, info["edge"])
      revealedFrame := this._getEdgeRevealedFrame(info["revealedFrame"], targetMonitor, info["edge"], info["frameInsets"])
      this._setRevealedFrame(info, revealedFrame, targetMonitor)
      this._applyStashedWindowState(hwnd, info)
    }

    for hwnd in hwnds {
      if (!this.StashedWindows.Has(hwnd))
        continue
      info := this.StashedWindows[hwnd]
      this._restoreOverlappingWindows(hwnd, info["edge"], info["monitor"], info["hiddenFrame"])
    }
  }

  _restoreOverlappingWindows(newHwnd, edge, monitor, hiddenFrame) {
    overlapping := []
    for hwnd, info in this.StashedWindows {
      if (hwnd = newHwnd || info["edge"] != edge || info["monitor"]["index"] != monitor["index"])
        continue
      if (this._framesOverlapAlongEdge(hiddenFrame, info["hiddenFrame"], edge))
        overlapping.Push(hwnd)
    }
    for hwnd in overlapping
      this._unstashWindow(hwnd, true)
  }

  _framesOverlapAlongEdge(first, second, edge) {
    if (edge = "top" || edge = "bottom")
      return first["x"] < second["x"] + second["w"] && second["x"] < first["x"] + first["w"]
    return first["y"] < second["y"] + second["h"] && second["y"] < first["y"] + first["h"]
  }

  ; Not WindowInfo.MonitorAt: a rectangle outside every monitor gets the monitor with the largest overlap, then the nearest one.
  _getMonitorForRect(x, y, w, h) {
    centerX := x + w / 2
    centerY := y + h / 2
    monitorCount := MonitorGetCount()
    bestIndex := MonitorGetPrimary()
    bestOverlap := -1
    bestDistance := 0x7FFFFFFFFFFFFFFF

    Loop monitorCount {
      MonitorGet(A_Index, &left, &top, &right, &bottom)
      if (centerX >= left && centerX < right && centerY >= top && centerY < bottom)
        return this._getMonitorInfo(A_Index)

      overlapWidth := Max(0, Min(x + w, right) - Max(x, left))
      overlapHeight := Max(0, Min(y + h, bottom) - Max(y, top))
      overlapArea := overlapWidth * overlapHeight
      distanceX := centerX < left ? left - centerX : centerX >= right ? centerX - right : 0
      distanceY := centerY < top ? top - centerY : centerY >= bottom ? centerY - bottom : 0
      distance := distanceX * distanceX + distanceY * distanceY

      if (overlapArea > bestOverlap || (overlapArea = bestOverlap && distance < bestDistance)) {
        bestIndex := A_Index
        bestOverlap := overlapArea
        bestDistance := distance
      }
    }
    return this._getMonitorInfo(bestIndex)
  }

  _getMonitorInfo(index) {
    MonitorGet(index, &fullLeft, &fullTop, &fullRight, &fullBottom)
    MonitorGetWorkArea(index, &left, &top, &right, &bottom)
    return Map(
      "index", index,
      "left", left, "top", top, "right", right, "bottom", bottom,
      "fullLeft", fullLeft, "fullTop", fullTop, "fullRight", fullRight, "fullBottom", fullBottom
    )
  }

  _getDisplaySignature() {
    signature := ""
    Loop MonitorGetCount() {
      monitor := this._getMonitorInfo(A_Index)
      signature .= Format("{1}:{2},{3},{4},{5},{6},{7},{8},{9};", A_Index,
        monitor["fullLeft"], monitor["fullTop"], monitor["fullRight"], monitor["fullBottom"],
        monitor["left"], monitor["top"], monitor["right"], monitor["bottom"]
      )
    }
    return signature
  }

  _getMonitorForEdge(currentMonitor, edge) {
    target := currentMonitor
    Loop MonitorGetCount() {
      candidate := this._getMonitorInfo(A_Index)

      if (edge = "left" || edge = "right") {
        overlap := Min(currentMonitor["fullBottom"], candidate["fullBottom"]) - Max(currentMonitor["fullTop"], candidate["fullTop"])
        if (overlap < 100)
          continue
        if (edge = "left" && candidate["fullLeft"] < target["fullLeft"])
          target := candidate
        if (edge = "right" && candidate["fullRight"] > target["fullRight"])
          target := candidate
      } else {
        overlap := Min(currentMonitor["fullRight"], candidate["fullRight"]) - Max(currentMonitor["fullLeft"], candidate["fullLeft"])
        if (overlap < 100)
          continue
        if (edge = "top" && candidate["fullTop"] < target["fullTop"])
          target := candidate
        if (edge = "bottom" && candidate["fullBottom"] > target["fullBottom"])
          target := candidate
      }
    }
    return target
  }

  _getEdgeRevealedFrame(frame, monitor, edge, insets:="") {
    result := this._getClampedFrame(frame, monitor)
    width := result["w"]
    height := result["h"]
    x := result["x"]
    y := result["y"]
    configuredOffset := Max(0, Integer(this.Config.WindowEdgeOffset))
    if (!IsObject(insets))
      insets := Map("left", 0, "top", 0, "right", 0, "bottom", 0)
    visibleWidth := Max(1, width - insets["left"] - insets["right"])
    visibleHeight := Max(1, height - insets["top"] - insets["bottom"])

    switch edge {
      case "left":
        offset := Min(configuredOffset, Max(0, monitor["right"] - monitor["left"] - visibleWidth))
        x := monitor["left"] + offset - insets["left"]
      case "right":
        offset := Min(configuredOffset, Max(0, monitor["right"] - monitor["left"] - visibleWidth))
        x := monitor["right"] - width - offset + insets["right"]
      case "top":
        offset := Min(configuredOffset, Max(0, monitor["bottom"] - monitor["top"] - visibleHeight))
        y := monitor["top"] + offset - insets["top"]
      case "bottom":
        offset := Min(configuredOffset, Max(0, monitor["bottom"] - monitor["top"] - visibleHeight))
        y := monitor["bottom"] - height - offset + insets["bottom"]
    }
    return Map("x", x, "y", y, "w", width, "h", height)
  }

  _getClampedFrame(frame, monitor) {
    width := Min(frame["w"], monitor["right"] - monitor["left"])
    height := Min(frame["h"], monitor["bottom"] - monitor["top"])
    x := this._clamp(frame["x"], monitor["left"], monitor["right"] - width)
    y := this._clamp(frame["y"], monitor["top"], monitor["bottom"] - height)
    return Map("x", x, "y", y, "w", width, "h", height)
  }

  _getInvisibleBorderOffsets(hwnd, frame:="") {
    insets := Map("left", 0, "top", 0, "right", 0, "bottom", 0)
    if (!WinExist("ahk_id " hwnd))
      return insets

    if (!IsObject(frame)) {
      frame := this._getWindowFrame(hwnd)
      if (!frame)
        return insets
    }

    visibleFrame := WindowInfo.ReadDwmFrame(hwnd)
    if (!IsObject(visibleFrame))
      return insets

    insets["left"] := Max(0, visibleFrame.left - frame["x"])
    insets["top"] := Max(0, visibleFrame.top - frame["y"])
    insets["right"] := Max(0, frame["x"] + frame["w"] - visibleFrame.right)
    insets["bottom"] := Max(0, frame["y"] + frame["h"] - visibleFrame.bottom)
    return insets
  }

  _getHiddenFrame(frame, monitor, edge) {
    x := frame["x"]
    y := frame["y"]

    switch edge {
      case "left":
        x := monitor["left"] - frame["w"]
      case "right":
        x := monitor["right"]
      case "top":
        y := monitor["top"] - frame["h"]
      case "bottom":
        y := monitor["bottom"]
    }
    return Map("x", x, "y", y, "w", frame["w"], "h", frame["h"])
  }

  _setRevealedFrame(info, frame, monitor:="") {
    if (IsObject(monitor))
      info["monitor"] := monitor
    info["revealedFrame"] := frame
    info["hiddenFrame"] := this._getHiddenFrame(frame, info["monitor"], info["edge"])
    return info["hiddenFrame"]
  }

  _showHandle(hwnd, info, inwardOffset:=0) {
    created := false
    if (!IsObject(info["handleGui"])) {
      ; WS_EX_NOACTIVATE | WS_EX_LAYERED: drawn with an alpha for each pixel (LayeredCanvas), so the corners are smooth.
      handleGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08080000")
      info["handleGui"] := handleGui
      this._handleWindows[handleGui.Hwnd] := hwnd
      created := true
    }

    frame := this._getHandleFrame(info, inwardOffset)
    pullProgress := this._clamp(inwardOffset / Max(1, Integer(this.Config.HandleDragDistance)), 0, 1)
    opacity := Round(Number(this.Config.HandleOpacity) * ((1 - pullProgress) ** 2))
    color := this._handleColorOf(hwnd)
    frameChanged := !IsObject(info["handleFrame"]) || !this._framesEqual(info["handleFrame"], frame)
    if (frameChanged || info["handleOpacity"] != opacity || info["handleColor"] != color) {
      info["handleFrame"] := frame, info["handleOpacity"] := opacity, info["handleColor"] := color
      this._paintHandle(info, frame, opacity, color)
    }
    if (created) {
      DllCall("ShowWindow", "Ptr", info["handleGui"].Hwnd, "Int", 4) ; SW_SHOWNOACTIVATE
      this._forceTopmost(info["handleGui"].Hwnd)
    }
  }

  ; A round tab in the color of the window: lighter on the side away from the screen edge, a thin light rim, and a grip line in the middle of the visible part.
  _paintHandle(info, frame, opacity, color) {
    width := Max(1, Round(frame["w"])), height := Max(1, Round(frame["h"]))
    edge := info["edge"], isSide := edge = "left" || edge = "right"
    thickness := Integer(this.Config.HandleThickness)
    radius := Max(2, Min(thickness, Floor(Min(width, height) / 2)))
    lighter := this._mixColor(color, 0xFFFFFF, 0.3)
    canvas := LayeredCanvas(width, height)
    isToward := edge = "right" || edge = "bottom"
    canvas.FillRoundGradient(0, 0, width, height, radius, 0xFF000000 | (isToward ? lighter : color), 0xFF000000 | (isToward ? color : lighter), !isSide)
    canvas.StrokeRound(0.5, 0.5, width - 1, height - 1, radius, 0x55FFFFFF)
    gripThickness := Max(2, Min(4, Floor(thickness / 3)))
    gripLength := Max(8, Round((isSide ? height : width) * 0.42))
    if (isSide) {
      gripWidth := gripThickness, gripHeight := Min(gripLength, height - 4)
      gripX := (edge = "left" ? width - thickness / 2 : thickness / 2) - gripWidth / 2, gripY := (height - gripHeight) / 2
    } else {
      gripWidth := Min(gripLength, width - 4), gripHeight := gripThickness
      gripX := (width - gripWidth) / 2, gripY := (edge = "top" ? height - thickness / 2 : thickness / 2) - gripHeight / 2
    }
    if (this.Config.HandleColorSource = "fixed")
      gripColor := 0xFF000000 | Integer("0x" this._normalizeColor(this.Config.HandleGripColor))
    else
      gripColor := this._brightnessOf(color) > 160 ? 0x99000000 : 0xC0FFFFFF
    canvas.FillRound(gripX, gripY, gripWidth, gripHeight, gripThickness / 2, gripColor)
    canvas.Commit(info["handleGui"].Hwnd, frame["x"], frame["y"], opacity)
    canvas.Dispose()
  }

  _handleColorOf(hwnd) {
    if (this.Config.HandleColorSource = "fixed")
      return Integer("0x" this._normalizeColor(this.Config.HandleColor))
    return WindowColors.Of(hwnd)
  }

  _repaintHandles() {
    for hwnd, info in this.StashedWindows {
      if (!IsObject(info["handleGui"]))
        continue
      info["handleColor"] := ""
      this._showHandle(hwnd, info)
    }
  }

  ; A right click on a handle: unstash, or set the color of the window.
  _onHandleMenu(wParam, lParam, msg, sourceHwnd) {
    if (!this._handleWindows.Has(sourceHwnd) || this._draggingHandle)
      return
    hwnd := this._handleWindows[sourceHwnd]
    commands := Menu()
    commands.Add("Unstash", (*) => this.UnstashWindow(hwnd))
    WindowColors.AddMenu(commands, hwnd)
    ; A thread of a message monitor is critical, and a critical thread does not start the command of a menu item.
    Critical("Off")
    commands.Show()
    return 0
  }

  _mixColor(color, other, amount) {
    mixed := 0
    for shift in [16, 8, 0]
      mixed |= Round(((color >> shift) & 0xFF) * (1 - amount) + ((other >> shift) & 0xFF) * amount) << shift
    return mixed
  }

  _brightnessOf(color) => (((color >> 16) & 0xFF) * 299 + ((color >> 8) & 0xFF) * 587 + (color & 0xFF) * 114) / 1000

  _getHandleFrame(info, inwardOffset:=0) {
    monitor := info["monitor"]
    revealedFrame := info["revealedFrame"]
    thickness := Integer(this.Config.HandleThickness)
    hiddenDepth := Max(thickness * 2, Integer(this.Config.HandleDragDistance))
    configuredLength := Integer(this.Config.HandleLength)
    pullProgress := this._clamp(inwardOffset / Max(1, Integer(this.Config.HandleDragDistance)), 0, 1)
    pulledLength := Max(thickness * 2, Round(configuredLength * (1 - 0.55 * pullProgress)))

    if (info["edge"] = "top" || info["edge"] = "bottom") {
      length := Min(pulledLength, monitor["right"] - monitor["left"])
      x := this._clamp(
        revealedFrame["x"] + (revealedFrame["w"] - length) / 2,
        monitor["left"],
        monitor["right"] - length
      )
      y := info["edge"] = "top"
        ? monitor["top"] - hiddenDepth
        : monitor["bottom"] - thickness - inwardOffset
      return Map(
        "x", x, "y", y,
        "w", length, "h", hiddenDepth + thickness + inwardOffset
      )
    }

    length := Min(pulledLength, monitor["bottom"] - monitor["top"])
    y := this._clamp(
      revealedFrame["y"] + (revealedFrame["h"] - length) / 2,
      monitor["top"],
      monitor["bottom"] - length
    )
    x := info["edge"] = "left"
      ? monitor["left"] - hiddenDepth
      : monitor["right"] - thickness - inwardOffset
    return Map("x", x, "y", y, "w", hiddenDepth + thickness + inwardOffset, "h", length)
  }

  _destroyHandle(info) {
    if (!info.Has("handleGui") || !IsObject(info["handleGui"])) {
      if (info.Has("handleFrame"))
        info["handleFrame"] := ""
      if (info.Has("handleOpacity"))
        info["handleOpacity"] := ""
      return
    }

    handleHwnd := info["handleGui"].Hwnd
    if (this._handleWindows.Has(handleHwnd))
      this._handleWindows.Delete(handleHwnd)
    try info["handleGui"].Destroy()
    info["handleGui"] := ""
    info["handleFrame"] := ""
    info["handleOpacity"] := ""
    info["handleColor"] := ""
  }

  _onHandleMouseDown(wParam, lParam, msg, sourceHwnd) {
    if (!this._handleWindows.Has(sourceHwnd) || this._draggingHandle)
      return

    hwnd := this._handleWindows[sourceHwnd]
    if (!this.StashedWindows.Has(hwnd))
      return

    info := this.StashedWindows[hwnd]

    CoordMode("Mouse", "Screen")
    MouseGetPos(&startX, &startY)
    targetDistance := Max(1, Integer(this.Config.HandleDragDistance))
    clickTolerance := 4
    lastDistance := 0
    maxMovement := 0
    dragDirection := ""
    startedRevealed := info["revealed"]
    if (startedRevealed && this._isWindowMinimized(hwnd)) {
      startedRevealed := false
      this._markWindowHidden(hwnd, info)
      info["parkedMinimized"] := true
    }
    baseRevealedFrame := startedRevealed ? this._getWindowFrame(hwnd) : info["revealedFrame"]
    if (!baseRevealedFrame)
      return
    movedRevealedFrame := baseRevealedFrame
    movedHiddenFrame := this._setRevealedFrame(info, movedRevealedFrame)
    this._draggingHandle := true

    try {
      while GetKeyState("LButton", "P") {
        MouseGetPos(&mouseX, &mouseY)
        maxMovement := Max(maxMovement, Abs(mouseX - startX), Abs(mouseY - startY))
        rawAlongDistance := this._getAlongEdgeDragDistance(info["edge"], startX, startY, mouseX, mouseY)
        rawInwardDistance := Max(0, this._getInwardDragDistance(info["edge"], startX, startY, mouseX, mouseY))
        if (!this.Config.LockHandleDragAxis)
          dragDirection := "free"
        else if (dragDirection = "" && maxMovement > clickTolerance)
          dragDirection := rawInwardDistance > Abs(rawAlongDistance) * 1.15 ? "inward" : "along"

        alongDistance := dragDirection = "along" || dragDirection = "free" ? rawAlongDistance : 0
        movedRevealedFrame := this._moveFrameAlongEdge(baseRevealedFrame, info["monitor"], info["edge"], alongDistance)
        movedHiddenFrame := this._setRevealedFrame(info, movedRevealedFrame)

        inwardDistance := dragDirection = "inward" || dragDirection = "free" ? rawInwardDistance : 0
        lastDistance := this._clamp(inwardDistance, 0, targetDistance)
        edgeFrame := info["revealed"] ? movedRevealedFrame : movedHiddenFrame

        if (dragDirection = "along" || dragDirection = "free") {
          if (startedRevealed && this.Config.ShowWindowContent)
            this._moveWindow(hwnd, edgeFrame)
          else if (startedRevealed && !this.Config.ShowWindowContent)
            this._showOverlay(edgeFrame)
        }
        this._showHandle(hwnd, info, lastDistance)
        Sleep(10)
      }

      if (lastDistance >= targetDistance) {
        this._unstashWindow(hwnd, true, startedRevealed)
      } else if (maxMovement <= clickTolerance) {
        this._setRevealedFrame(info, baseRevealedFrame)
        if (startedRevealed) {
          info["suppressHandleHover"] := true
          this._hideWindow(hwnd)
        } else {
          info["suppressHandleHover"] := false
          this._revealWindow(hwnd, "handle")
        }
      } else {
        edgeFrame := info["revealed"] ? movedRevealedFrame : movedHiddenFrame
        if (dragDirection = "along" || dragDirection = "free") {
          this._restoreOverlappingWindows(hwnd, info["edge"], info["monitor"], movedHiddenFrame)
          if (startedRevealed)
            this._moveWindow(hwnd, edgeFrame)
          else
            this._parkHiddenWindow(hwnd, info)
        } else if (startedRevealed)
          this._moveWindow(hwnd, edgeFrame)
        this._showHandle(hwnd, info)
      }
    } finally {
      this._destroyOverlay()
      this._draggingHandle := false
    }
  }

  _getInwardDragDistance(edge, startX, startY, mouseX, mouseY) {
    switch edge {
      case "left":
        return mouseX - startX
      case "right":
        return startX - mouseX
      case "top":
        return mouseY - startY
      case "bottom":
        return startY - mouseY
    }
    return 0
  }

  _getAlongEdgeDragDistance(edge, startX, startY, mouseX, mouseY) {
    return edge = "top" || edge = "bottom" ? mouseX - startX : mouseY - startY
  }

  _moveFrameAlongEdge(frame, monitor, edge, distance) {
    x := frame["x"]
    y := frame["y"]

    if (edge = "top" || edge = "bottom")
      x := this._clamp(x + distance, monitor["left"], monitor["right"] - frame["w"])
    else
      y := this._clamp(y + distance, monitor["top"], monitor["bottom"] - frame["h"])

    return Map("x", x, "y", y, "w", frame["w"], "h", frame["h"])
  }

  _getUnstashFrame(info, revealedFrame) {
    if (this.Config.RestorePositionOnUnstash)
      return info["originalFrame"]

    return revealedFrame
  }

  _restoreParkedWindow(hwnd, info, restoreFrame:="") {
    if (!WinExist("ahk_id " hwnd))
      return false

    windowState := 0
    restored := false
    try windowState := WinGetMinMax("ahk_id " hwnd)
    wasParked := info["parkedMinimized"]
    if (wasParked || windowState = -1) {
      this._logState("restore parked", hwnd, info, "windowState=" windowState)
      if (IsObject(restoreFrame))
        this._moveWindow(hwnd, restoreFrame)
      if (windowState = -1) {
        try {
          WinRestore("ahk_id " hwnd)
          restored := true
        }
      }
      if (IsObject(restoreFrame))
        this._moveWindow(hwnd, restoreFrame)
    }
    info["parkedMinimized"] := false
    return restored || wasParked
  }

  _prepareRestoredWindow(hwnd, info, startFrame, keepTransparent:=false) {
    shouldRestore := info["parkedMinimized"] || this._isWindowMinimized(hwnd)
    if (shouldRestore) {
      this._suppressWindowTransparency(hwnd, info)
      this._logState("restore suppression", hwnd, info, "transparent=" info["transparencySuppressedByStash"])
    }

    restored := this._restoreParkedWindow(hwnd, info, startFrame)
    if (restored && info["transparencySuppressedByStash"])
      try WinSetTransparent(0, "ahk_id " hwnd)
    this._moveWindow(hwnd, startFrame)
    if (restored && Integer(this.Config.RestoreSettleDelay) > 0)
      Sleep(Integer(this.Config.RestoreSettleDelay))
    if (!keepTransparent)
      this._restoreWindowTransparency(hwnd, info)
    return restored
  }

  _parkHiddenWindow(hwnd, info) {
    if (!WinExist("ahk_id " hwnd))
      return

    this._suppressWindowTransparency(hwnd, info)
    this._restoreParkedWindow(hwnd, info, info["revealedFrame"])
    this._moveWindow(hwnd, info["revealedFrame"])
    if (Integer(this.Config.RestoreSettleDelay) > 0)
      Sleep(Integer(this.Config.RestoreSettleDelay))
    this._suppressWindowTransitions(hwnd, info)
    try WinMinimize("ahk_id " hwnd)
    info["parkedMinimized"] := this._isWindowMinimized(hwnd)
    if (!info["parkedMinimized"]) {
      this._moveWindow(hwnd, info["hiddenFrame"])
      this._restoreWindowTransitions(hwnd, info)
    }
    this._restoreWindowTransparency(hwnd, info)
    this._logState("park minimized", hwnd, info)
  }

  _setWindowTransitionsDisabled(hwnd, disabled) {
    if (!WinExist("ahk_id " hwnd))
      return false

    value := disabled ? 1 : 0
    try {
      return DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", WindowFlags.DWMWA_TRANSITIONS_FORCEDISABLED, "Int*", value, "UInt", Win32Sizes.DWORD) = 0
    }
    return false
  }

  _getWindowTransitionsDisabled(hwnd) {
    if (!WinExist("ahk_id " hwnd))
      return ""

    value := 0
    try {
      if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", WindowFlags.DWMWA_TRANSITIONS_FORCEDISABLED, "Int*", &value, "UInt", Win32Sizes.DWORD) = 0)
        return value
    }
    return ""
  }

  _suppressWindowTransitions(hwnd, info) {
    if (info["transitionsDisabledByStash"])
      return

    originalValue := this._getWindowTransitionsDisabled(hwnd)
    if (originalValue = "" || !this._setWindowTransitionsDisabled(hwnd, true))
      return

    info["restoreTransitionsDisabled"] := originalValue
    info["transitionsDisabledByStash"] := true
  }

  _restoreWindowTransitions(hwnd, info) {
    if (!info["transitionsDisabledByStash"])
      return

    if (!this._setWindowTransitionsDisabled(hwnd, info["restoreTransitionsDisabled"]))
      return

    info["restoreTransitionsDisabled"] := ""
    info["transitionsDisabledByStash"] := false
  }

  _restoreWindowTransparency(hwnd, info) {
    if (!info["transparencySuppressedByStash"])
      return

    restored := false
    try {
      if (info["restoreTransparency"] = "")
        WinSetTransparent("OFF", "ahk_id " hwnd)
      else
        WinSetTransparent(info["restoreTransparency"], "ahk_id " hwnd)
      restored := true
    }
    if (!restored)
      return

    info["restoreTransparency"] := ""
    info["transparencySuppressedByStash"] := false
  }

  _suppressWindowTransparency(hwnd, info) {
    if (info["transparencySuppressedByStash"] || !WinExist("ahk_id " hwnd))
      return

    info["restoreTransparency"] := ""
    try info["restoreTransparency"] := WinGetTransparent("ahk_id " hwnd)
    try {
      WinSetTransparent(0, "ahk_id " hwnd)
      info["transparencySuppressedByStash"] := true
    }
  }

  _logState(event, hwnd, info, details:="") {
    if (this.debugLevel < AKApp.LOG_TRACE)
      return
    windowState := ""
    try windowState := WinGetMinMax("ahk_id " hwnd)
    message := event " hwnd=" hwnd " active=" WinExist("A") " windowState=" windowState
    message .= " revealed=" info["revealed"] " revealMode=" info["revealMode"]
    message .= " parkedMinimized=" info["parkedMinimized"] " suppressActivationReveal=" info["suppressActivationReveal"]
    message .= " transparencySuppressed=" info["transparencySuppressedByStash"]
    if (info["activationRevealUntil"])
      message .= " activationGraceRemaining=" Max(0, info["activationRevealUntil"] - A_TickCount)
    if (details != "")
      message .= " " details
    this.outputDebugLine(AKApp.LOG_TRACE, message)
  }

  ; _setWindowBorderColor(hwnd, color) {
  ;   if (!WinExist("ahk_id " hwnd))
  ;     return

  ;   colorValue := color = -1 ? -1 : "0x" this._normalizeColor(color)
  ;   try this.RunAction("SetWindowBorderColor(" colorValue ", " hwnd ")")
  ; }

  ; _getWindowBorderColor(hwnd) {
  ;   if (!WinExist("ahk_id " hwnd))
  ;     return ""

  ;   color := 0
  ;   try {
  ;     if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", WindowFlags.DWMWA_BORDER_COLOR, "UInt*", &color, "UInt", Win32Sizes.DWORD) = 0)
  ;       return color
  ;   }
  ;   return ""
  ; }

  ; _restoreWindowBorderColor(hwnd, info) {
  ;   if (!WinExist("ahk_id " hwnd) || !info.Has("borderColor"))
  ;     return

  ;   currentColor := this._getWindowBorderColor(hwnd)
  ;   if (info.Has("stashBorderColor") && info["stashBorderColor"] != "" && currentColor != info["stashBorderColor"])
  ;     return

  ;   borderColor := info["borderColor"]
  ;   if (borderColor = "" || borderColor = WindowFlags.DWM_COLOR_DEFAULT)
  ;     this._setWindowBorderColor(hwnd, -1)
  ;   else
  ;     this._setWindowBorderColor(hwnd, this._colorRefToRgb(borderColor))
  ; }

  _colorRefToRgb(colorRef) {
    red := colorRef & 0xFF
    green := (colorRef >> 8) & 0xFF
    blue := (colorRef >> 16) & 0xFF
    return (red << 16) | (green << 8) | blue
  }

  _normalizeColor(color) {
    return RegExReplace("" color, "i)^0x", "")
  }

  _raiseHandles() {
    for hwnd, info in this.StashedWindows {
      if (IsObject(info["handleGui"]))
        this._forceTopmost(info["handleGui"].Hwnd)
    }
  }

  _forceTopmost(hwnd) {
    try DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", WindowFlags.HWND_TOPMOST, "Int", 0, "Int", 0, "Int", 0, "Int", 0,
      "UInt", WindowFlags.SWP_NOSIZE | WindowFlags.SWP_NOMOVE | WindowFlags.SWP_NOACTIVATE | WindowFlags.SWP_SHOWWINDOW
    )
  }

  _moveWindow(hwnd, frame) {
    try WinMove(frame["x"], frame["y"], frame["w"], frame["h"], "ahk_id " hwnd)
  }

  _getWindowFrame(hwnd) {
    try {
      WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
      return Map("x", x, "y", y, "w", w, "h", h)
    } catch {
      return false
    }
  }

  _isWindowMinimized(hwnd) {
    try return WinGetMinMax("ahk_id " hwnd) = -1
    return false
  }

  _framesEqual(first, second, tolerance:=1) {
    return Abs(first["x"] - second["x"]) <= tolerance
      && Abs(first["y"] - second["y"]) <= tolerance
      && Abs(first["w"] - second["w"]) <= tolerance
      && Abs(first["h"] - second["h"]) <= tolerance
  }

  _transitionWindow(hwnd, targetFrame) {
    startFrame := this._getWindowFrame(hwnd)
    if (!startFrame)
      return false

    if (!this.Config.AnimateTransitions || this._framesEqual(startFrame, targetFrame)) {
      this._moveWindow(hwnd, targetFrame)
      return true
    }

    criticalState := Critical()
    Critical("On")
    this._animating := true

    try {
      showContent := this.Config.ShowWindowContent
      if (!showContent)
        this._createOverlay(hwnd)

      ; By time and in step with the screen, so a slow window does not make the move longer. Fast at first, soft at the end.
      showFrame(eased) {
        frame := this._interpolateFrame(startFrame, targetFrame, eased)
        if (showContent)
          this._moveWindow(hwnd, frame)
        else
          this._showOverlay(frame)
      }
      Animation.Play(Max(1, Integer(this.Config.AnimationDuration)), showFrame, "EaseOut")

      if (!showContent)
        this._moveWindow(hwnd, targetFrame)
      return true
    } finally {
      this._destroyOverlay()
      this._animating := false
      Critical(criticalState)
    }
  }

  _interpolateFrame(startFrame, targetFrame, progress) {
    return Map(
      "x", Round(startFrame["x"] + (targetFrame["x"] - startFrame["x"]) * progress),
      "y", Round(startFrame["y"] + (targetFrame["y"] - startFrame["y"]) * progress),
      "w", Round(startFrame["w"] + (targetFrame["w"] - startFrame["w"]) * progress),
      "h", Round(startFrame["h"] + (targetFrame["h"] - startFrame["h"]) * progress)
    )
  }

  _createOverlay(hwnd:=0) {
    this._destroyOverlay()
    this._overlayGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20")
    this._overlayGui.BackColor := hwnd && this.Config.HandleColorSource != "fixed" ? Format("{:06X}", WindowColors.Of(hwnd)) : this.Config.OverlayColor
    this._overlayGui.Show("Hide NoActivate")
    WinSetTransparent(Number(this.Config.OverlayOpacity), "ahk_id " this._overlayGui.Hwnd)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", this._overlayGui.Hwnd, "UInt", WindowFlags.DWMWA_WINDOW_CORNER_PREFERENCE, "Int*", WindowFlags.DWMWCP_ROUND, "UInt", Win32Sizes.DWORD)
  }

  _showOverlay(frame) {
    if (!IsObject(this._overlayGui))
      this._createOverlay()
    this._overlayGui.Show("x" Round(frame["x"]) " y" Round(frame["y"]) " w" Round(frame["w"]) " h" Round(frame["h"]) " NoActivate")
  }

  _destroyOverlay() {
    if (!IsObject(this._overlayGui))
      return
    try this._overlayGui.Destroy()
    this._overlayGui := ""
  }

  _focusAnotherWindow(hiddenHwnd) {
    for hwnd in WinGetList() {
      if (hwnd = hiddenHwnd || this.StashedWindows.Has(hwnd))
        continue
      try {
        if (!DllCall("IsWindowVisible", "ptr", hwnd) || WinGetMinMax("ahk_id " hwnd) = -1)
          continue
        if (WinGetTitle("ahk_id " hwnd) = "")
          continue
        WinActivate("ahk_id " hwnd)
        return
      }
    }
  }

  _pointInFrame(x, y, frame, tolerance:=0) {
    return x >= frame["x"] - tolerance
      && x < frame["x"] + frame["w"] + tolerance
      && y >= frame["y"] - tolerance
      && y < frame["y"] + frame["h"] + tolerance
  }

  _isPointerInRevealArea(info, x, y) {
    frame := info["revealedFrame"]
    monitor := info["monitor"]
    tolerance := Integer(this.Config.HoverTolerance)

    switch info["edge"] {
      case "left":
        return x >= monitor["left"] - tolerance
          && x < frame["x"] + frame["w"] + tolerance
          && y >= frame["y"] - tolerance
          && y < frame["y"] + frame["h"] + tolerance
      case "right":
        return x >= frame["x"] - tolerance
          && x < monitor["right"] + tolerance
          && y >= frame["y"] - tolerance
          && y < frame["y"] + frame["h"] + tolerance
      case "top":
        return x >= frame["x"] - tolerance
          && x < frame["x"] + frame["w"] + tolerance
          && y >= monitor["top"] - tolerance
          && y < frame["y"] + frame["h"] + tolerance
      case "bottom":
        return x >= frame["x"] - tolerance
          && x < frame["x"] + frame["w"] + tolerance
          && y >= frame["y"] - tolerance
          && y < monitor["bottom"] + tolerance
    }
    return this._pointInFrame(x, y, frame, tolerance)
  }

  _clamp(value, minimum, maximum) {
    return Max(minimum, Min(value, maximum))
  }

  _onExit(*) {
    this._stopPolling()
    SetTimer(this._displayChangeTimerFn, 0)
    OnMessage(0x007E, this._displayChangeFn, 0)
    OnMessage(0x001A, this._displayChangeFn, 0)
    OnMessage(0x0201, this._handleMouseDownFn, 0)
    OnMessage(0x0205, this._handleMenuFn, 0)
    for hwnd, info in this.StashedWindows {
      this._destroyHandle(info)
      if (!WinExist("ahk_id " hwnd))
        continue
      this._restoreParkedWindow(hwnd, info)
      ; this._restoreWindowBorderColor(hwnd, info)
      this._moveWindow(hwnd, info["originalFrame"])
      if (info["wasMaximized"])
        try WinMaximize("ahk_id " hwnd)
      this._restoreWindowTransparency(hwnd, info)
      this._restoreWindowTransitions(hwnd, info)
    }
    this._destroyOverlay()
  }
}
