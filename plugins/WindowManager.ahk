#Include ..\lib\WindowInfo.ahk

class WindowManager extends AKPlugin {
  _fullScreenWindowStates := Map()
  _fallbackBorders := Map()
  _fallbackBorderTimer := ""
  _fallbackBorderEventHandler := ""
  _fallbackBorderEventCallback := 0
  _fallbackBorderEventHook := 0
  _windowBorderColors := Map()
  _movedBorderTimer := ""
  _movedBorderDelayMs := 150
  _pinnedBorderTimer := ""
  _pinnedBorderIntervalMs := 2000
  _pinnedHwnds := Map()
  _borderUpdateTimer := ""
  _borderUpdatePending := false
  _activeBorderDirty := false
  _activeBorderHwnd := 0
  _activeBorderColor := -1
  _activeBorderOriginalNative := 0xFFFFFFFF
  _activeBorderEventHandler := ""
  _activeBorderEventCallback := 0
  _activeBorderEventHook := 0
  _borderExitHandler := ""
  _borderSuspended := false

  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "WindowManager",
        "title", "Window Manager",
        "description", "Manage windows: minimize, transparency, maximize, fullscreen, frames, and top-most behavior",
        "category", "Window Management"
      ),
      "page", Map(
        "description", "Configure window-management behavior and action-related settings",
        "icon", "icons10-window"
      ),
      "config", [
        Map(
          "key", "WindowTransparencyValue",
          "label", "Window Transparency",
          "description", "Transparency for on-top overlays",
          "type", "integer", "control", "range", "default", 120, "section", "General", "validation", Map("min", 10, "max", 250, "step", 10)
        ),
        Map(
          "key", "WindowOnTopBorderColor",
          "label", "On-Top Border Color",
          "description", "Border color for always-on-top window highlight",
          "type", "color", "control", "color", "default", "0xAACCFF", "section", "Window highlights"
        ),
        Map(
          "key", "ActiveWindowBorderEnabled", "label", "Highlight active window",
          "description", "Draw a border around the active window, except a maximized or fullscreen one. Its previous border returns when focus changes",
          "type", "boolean", "control", "checkbox", "default", true, "section", "Window highlights"
        ),
        Map(
          "key", "ActiveWindowBorderUseAccent", "label", "Use Windows accent color",
          "description", "Use the current Windows theme accent for the active window border",
          "type", "boolean", "control", "checkbox", "default", true, "section", "Window highlights"
        ),
        Map(
          "key", "ActiveWindowBorderColor", "label", "Custom active border color",
          "description", "Used when Use Windows accent color is off",
          "type", "color", "control", "color", "default", "0x0078D7", "section", "Window highlights"
        ),
        Map(
          "key", "HideBorderWhileMoving", "label", "Hide borders while a window moves",
          "description", "A border is a separate window and can be one frame late. With this option it comes back when the window rests",
          "type", "boolean", "control", "checkbox", "default", true, "section", "Window highlights"
        ),
        Map(
          "key", "WindowBorderThickness", "label", "Border thickness",
          "description", "In pixels, for all window borders",
          "type", "integer", "control", "range", "default", 2, "validation", Map("min", 1, "max", 10, "step", 1), "section", "Window highlights"
        ),
        Map(
          "key", "WindowBorderOpacity", "label", "Border opacity (%)",
          "description", "For all window borders. 100 is a solid color",
          "type", "integer", "control", "range", "default", 60, "validation", Map("min", 10, "max", 100, "step", 5), "section", "Window highlights"
        ),
        Map(
          "key", "WindowBorderRadius", "label", "Border corner radius",
          "description", "Round corners in pixels for all window borders. The border is then around the window. A thin border allows only a small radius: about 3 for each pixel of thickness. Zero draws it square, on the edges of the window",
          "type", "integer", "control", "range", "default", 8, "validation", Map("min", 0, "max", 10, "step", 1), "section", "Window highlights"
        ),
        Map(
          "key", "WindowBorderStyle", "label", "Border style",
          "description", "A line around the window, a glow in the border color that fades out, or a dark shadow",
          "type", "string", "control", "select", "options", [Map("value", "outline", "label", "Outline"), Map("value", "glow", "label", "Glow"), Map("value", "shadow", "label", "Shadow")], "default", "outline", "section", "Window highlights"
        ),
        Map(
          "key", "WindowTitlebarAreaHeight",
          "label", "Titlebar area height",
          "description", "Height in pixels used to detect titlebar hover area",
          "type", "integer", "control", "range", "default", 32, "validation", Map("min", 0, "max", 128, "step", 2)
        )
      ],
      "actions", [
        Map("action", "ShowWindowList", "label", "Show window list", "description", "List current windows with class and state", "category", "Info"),
        Map("action", "ShowHoveredWindowInfo", "label", "Show hovered window info", "description", "Show diagnostics for the window under cursor", "category", "Info"),
        Map("action", "ShowWindowInfo", "label", "Show active window info", "description", "Show diagnostics for a specific or active window", "category", "Info", "params", [Map("name", "hwnd", "default", 0)]),
        Map("action", "MinimizeWindow", "label", "Minimize window", "description", "Minimize a specific or active window", "category", "State", "params", [Map("name", "hwnd", "default", 0)]),
        Map("action", "MinimizeHoveredWindow", "label", "Minimize hovered window", "description", "Minimize the window currently under cursor", "category", "State"),
        Map("action", "CloseWindow", "label", "Close window", "description", "Close a specific or active window", "category", "State", "params", [Map("name", "hwnd", "default", 0)]),
        Map("action", "CloseHoveredWindow", "label", "Close hovered window", "description", "Close the window currently under cursor", "category", "State"),
        Map("action", "ToggleWindowMaximized", "label", "Toggle maximize", "description", "Toggle maximized state for a specific or active window", "category", "State", "params", [Map("name", "hwnd", "default", 0)]),
        Map("action", "ToggleHoveredWindowMaximized", "label", "Toggle maximize (hovered)", "description", "Toggle maximized state for hovered window", "category", "State"),
        Map("action", "ToggleHoveredWindowOnTop", "label", "Toggle always on top (hovered)", "description", "Toggle top-most state for a hovered non-maximized, non-fullscreen window", "category", "On Top", "params", [Map("name", "BorderColor", "default", -1)]),
        Map("action", "ToggleWindowOnTop", "label", "Toggle always on top", "description", "Toggle top-most state for a non-maximized, non-fullscreen specific or active window", "category", "On Top", "params", [Map("name", "BorderColor", "default", -1), Map("name", "hwnd", "default", 0)]),
        Map("action", "ToggleWindowFullScreen", "label", "Toggle fullscreen", "description", "Toggle fullscreen mode for a specific or active window", "category", "State", "params", [Map("name", "hwnd", "default", 0)]),
        Map("action", "ToggleHoveredWindowFullScreen", "label", "Toggle fullscreen (hovered)", "description", "Toggle fullscreen mode for hovered window", "category", "State"),
        Map("action", "ToggleWindowFrame", "label", "Toggle frame", "description", "Toggle window frame for a specific or active window", "category", "Frame", "params", [Map("name", "hwnd", "default", 0)]),
        Map("action", "ToggleHoveredWindowFrame", "label", "Toggle frame (hovered)", "description", "Toggle window frame for hovered window", "category", "Frame"),
        Map("action", "ToggleWindowTransparency", "label", "Toggle transparency", "description", "Toggle transparency for a specific or active window", "category", "Transparency", "params", [Map("name", "TransparencyValue", "default", 128), Map("name", "hwnd", "default", 0)]),
        Map("action", "ToggleHoveredWindowTransparency", "label", "Toggle transparency (hovered)", "description", "Toggle transparency for hovered window", "category", "Transparency", "params", [Map("name", "TransparencyValue", "default", 128)]),
        Map("action", "IncreaseWindowTransparency", "label", "Increase transparency", "description", "Increase transparency level for a specific or active window", "category", "Transparency", "params", [Map("name", "ByValue", "default", 32), Map("name", "hwnd", "default", 0)]),
        Map("action", "IncreaseHoveredWindowTransparency", "label", "Increase transparency (hovered)", "description", "Increase transparency level for hovered window", "category", "Transparency", "params", [Map("name", "ByValue", "default", 32)]),
        Map("action", "DecreaseWindowTransparency", "label", "Decrease transparency", "description", "Decrease transparency level for a specific or active window", "category", "Transparency", "params", [Map("name", "ByValue", "default", 32), Map("name", "hwnd", "default", 0)]),
        Map("action", "DecreaseHoveredWindowTransparency", "label", "Decrease transparency (hovered)", "description", "Decrease transparency level for hovered window", "category", "Transparency", "params", [Map("name", "ByValue", "default", 32)]),
        Map("action", "SetWindowBorderColor", "label", "Set border color", "description", "Apply border color to a specific or active window", "category", "Frame", "params", [Map("name", "color", "default", -1), Map("name", "hwnd", "default", 0)]),
        Map("action", "ToggleTaskView", "label", "Toggle task view", "description", "Open or close Windows Task View", "category", "System"),
        Map("action", "IsMouseOverTaskbar", "label", "Is mouse over taskbar", "description", "Check whether cursor is over taskbar region", "category", "Detection"),
        Map("action", "IsMouseOverWindowTitlebar", "label", "Is mouse over titlebar", "description", "Check whether cursor is over a window titlebar region", "category", "Detection"),
        Map("action", "IsMouseOverWindowAnyBorder", "label", "Is mouse over any border", "description", "Check whether cursor is over any window border", "category", "Detection"),
        Map("action", "IsMouseOverWindowResizableBorder", "label", "Is mouse over resizable border", "description", "Check whether cursor is over a resizable border region", "category", "Detection")
      ],
      "hooks", []
    )
  }

  _processPluginConfig() {
    this.__ApplyDefaultConfig()
  }

  _init() {
    this._borderUpdateTimer := ObjBindMethod(this, "_flushBorderUpdates")
    this._fallbackBorderTimer := ObjBindMethod(this, "_updateFallbackBorders")
    this._borderExitHandler := ObjBindMethod(this, "_disposeWindowBorders")
    OnExit(this._borderExitHandler)
    this._configureActiveBorder()
    this._pinnedBorderTimer := ObjBindMethod(this, "_syncPinnedBorders")
    SetTimer(this._pinnedBorderTimer, this._pinnedBorderIntervalMs)
  }

  OnConfigChanged(key, value) {
    if (key = "ActiveWindowBorderEnabled" || key = "ActiveWindowBorderUseAccent" || key = "ActiveWindowBorderColor")
      this._configureActiveBorder()
    else if (key = "WindowOnTopBorderColor") {
      for hwnd in this._pinnedHwnds
        this.SetWindowBorderColor(value, hwnd)
    } else if (key = "WindowBorderRadius" || key = "WindowBorderThickness" || key = "WindowBorderOpacity" || key = "WindowBorderStyle") {
      for hwnd, state in this._fallbackBorders {
        state.frame := ""
        this._updateFallbackBorder(hwnd, state)
      }
    }
  }

  BeforeAppSuspend() {
    this._borderSuspended := true
    this._configureActiveBorder()
  }

  AfterAppResume() {
    this._borderSuspended := false
    this._configureActiveBorder()
  }

  ShowHoveredWindowInfo() { ;;;
    MouseGetPos(,, &hwnd)
    this.ShowWindowInfo(hwnd)
  }

  ShowWindowInfo(hwnd:=0) { ;;;
    if (hwnd=0)
      hwnd := WinGetID("A")
    vPName := WinGetProcessName("ahk_id " hwnd)
    vPPath := WinGetProcessPath("ahk_id " hwnd)
    vPID := WinGetPID("ahk_id " hwnd)
    this.ShowNotice("WindowClass: "  GetWindowClass(hwnd) "`nHoveredArea: " this._getHoveredAreaName() "`nPID" vPID "`nProcessName: " vPName, 'Window info')
  }

  ShowWindowList() { ;;;
    windowList := WinGetList()
    text := ""
    For hwnd in windowList {
      className := WinGetClass("ahk_id " hwnd)
      try {
        fileName := WinGetProcessName("ahk_id " hwnd)
        minMaxState := WinGetMinMax("ahk_id " hwnd)
      } catch Error as err {
        fileName := Format("{1}: {2} for hwnd {3}"
            , type(err), err.Message, hwnd)
        minMaxState := '?'
      }
      text .= fileName " class=" className ", minMax=" minMaxState "`n"
    }
    this.ShowNotice(text, 'Windows list', 0) 
  }

  MinimizeWindow(hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    PostMessage(0x112, 0xF020,,, "ahk_id " hwnd) ; 0x112 = WM_SYSCOMMAND, 0xF020 = SC_MINIMIZE
    ; WinMinimize, ahk_id %hwnd%
    this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd))
  }

  MinimizeHoveredWindow() { ;;;
    MouseGetPos(,, &hwnd)
    this.MinimizeWindow(hwnd)  
  }
  
  CloseWindow(hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd))
    WinClose("ahk_id " hwnd)
  }

  CloseHoveredWindow() { ;;;
    MouseGetPos(,, &hwnd)
    this.CloseWindow(hwnd)  
  }

  ToggleWindowMaximized(hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    windowState := WinGetMinMax("ahk_id " hwnd)
    if (windowState = 1) {
      WinRestore("ahk_id " hwnd)
      this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "OFF"))
    } else {
      WinMaximize("ahk_id " hwnd)
      this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "ON"))
    }
  }

  ToggleHoveredWindowMaximized() { ;;;
    MouseGetPos(,, &hwnd)
    this.ToggleWindowMaximized(hwnd)  
  }

  ToggleHoveredWindowOnTop(BorderColor:=-1) { ;;;
    MouseGetPos(,, &hwnd)
    this.ToggleWindowOnTop(BorderColor, hwnd)  
  }
  ToggleWindowOnTop(BorderColor:=-1, hwnd:=0) { ;;;
    HexColor := (BorderColor = -1) ? this.Config.WindowOnTopBorderColor : BorderColor

    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    windowStyle := WinGetExStyle("ahk_id " . hwnd)
    if (windowStyle & 0x8) { ; 0x8 is WS_EX_TOPMOST.
        WinSetAlwaysOnTop(False, "ahk_id " . hwnd)
        this.SetWindowBorderColor(,hwnd)
        this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "OFF"))
      } else {
        if (WinGetMinMax("ahk_id " hwnd) = 1 || this._isWindowFullscreen(hwnd)) {
          MouseGetPos(&tooltipX, &tooltipY)
          this.ToolTip("Always on top is unavailable for maximized or fullscreen windows", tooltipX + 16, tooltipY + 16, 2500)
          return
        }
        WinSetAlwaysOnTop(True, "ahk_id " . hwnd)
        this.SetWindowBorderColor(HexColor, hwnd)
        this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "ON"))
    }
  }

  ToggleWindowFullScreen(hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    if (this._fullScreenWindowStates.Has(hwnd)) {
      originalState := this._fullScreenWindowStates[hwnd]
      WinRestore("ahk_id " hwnd)
      WinSetStyle(originalState.style, "ahk_id " hwnd)
      WinMove(originalState.x, originalState.y, originalState.w, originalState.h, "ahk_id " hwnd)
      if (originalState.minMax = 1)
        WinMaximize("ahk_id " hwnd)
      else if (originalState.minMax = -1)
        WinMinimize("ahk_id " hwnd)
      this._fullScreenWindowStates.Delete(hwnd)
      this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "OFF"))
      return
    }

    minMaxState := WinGetMinMax("ahk_id " hwnd)
    originalStyle := WinGetStyle("ahk_id " hwnd)
    if (minMaxState != 0)
      WinRestore("ahk_id " hwnd)
    WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
    this._fullScreenWindowStates[hwnd] := {
      style: originalStyle,
      minMax: minMaxState,
      x: x,
      y: y,
      w: w,
      h: h
    }

    this._setWindowStyleState(hwnd, WindowFlags.WS_CAPTION, false)
    this._setWindowStyleState(hwnd, WindowFlags.WS_SIZEBOX, false)
    WinMaximize("ahk_id " hwnd)
    this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "ON"))
  }

  ToggleHoveredWindowFullScreen() { ;;;
    MouseGetPos(,, &hwnd)
    this.ToggleWindowFullScreen(hwnd)  
  }


  ToggleWindowFrame(hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    WinGetPos(&Xpos, &Ypos, &Width, &Height, "ahk_id " hwnd)

    if (this._hasWindowStyle(hwnd, WindowFlags.WS_CAPTION)) {
      this._setWindowStyleState(hwnd, WindowFlags.WS_CAPTION, false)
      ; this._setWindowStyleState(hwnd, WindowFlags.WS_SIZEBOX, false)
      
      this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "ON"))
    } else {
      this._setWindowStyleState(hwnd, WindowFlags.WS_CAPTION, true)
      ; this._setWindowStyleState(hwnd, WindowFlags.WS_SIZEBOX, true)
      
      this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "OFF"))
    }
    WinMove(Xpos, Ypos, Width, Height, "ahk_id " hwnd)
  }

  ToggleHoveredWindowFrame() { ;;;
    MouseGetPos(,, &hwnd)
    this.ToggleWindowFrame(hwnd)  
  }

  ToggleWindowTransparency(TransparencyValue:=-1, hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    if (TransparencyValue = -1)
      TransparencyValue := this.Config.WindowTransparencyValue

    Transparency := WinGetTransparent("ahk_id " . hwnd)
    if (Transparency = "") {
      WinSetTransparent(TransparencyValue, "ahk_id " . hwnd)
      this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "ON"))
    } else {
      WinSetTransparent("OFF", "ahk_id " . hwnd)
      this.ShowInfo(this._getFunctionExecutedMessage(A_ThisFunc, hwnd, "OFF"))
    }
  }

  ToggleHoveredWindowTransparency(TransparencyValue:=-1) { ;;;
    MouseGetPos(,, &hwnd)
    this.ToggleWindowTransparency(TransparencyValue, hwnd)  
  }

  IncreaseWindowTransparency(ByValue:=32, hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    ; DetectHiddenWindows(true)
    Transparency := WinGetTransparent("ahk_id " . hwnd)
    if (Transparency = "")
      Transparency := 255
    Transparency := Transparency + ByValue
    if (Transparency > 255 || Transparency < 0) 
      Transparency := 255
    this.ShowInfo(Transparency)
    WinSetTransparent(Transparency, "ahk_id " . hwnd)
  }

  IncreaseHoveredWindowTransparency(ByValue:=32) { ;;;
    MouseGetPos(,, &hwnd)
    this.IncreaseWindowTransparency(ByValue, hwnd)  
  }

  DecreaseWindowTransparency(ByValue:=32, hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return

    ; DetectHiddenWindows(true)
    Transparency := WinGetTransparent("ahk_id " . hwnd)
    if (Transparency = "")
      Transparency := 255
    Transparency := Transparency - ByValue
    if (Transparency > 255 || Transparency < ByValue) 
      Transparency := ByValue
    this.ShowInfo(Transparency)
    WinSetTransparent(Transparency, "ahk_id " . hwnd)
  }

  DecreaseHoveredWindowTransparency(ByValue:=32) { ;;;
    MouseGetPos(,, &hwnd)
    this.DecreaseWindowTransparency(ByValue, hwnd)  
  }

  SetWindowBorderColor(color:=-1, hwnd:=0) { ;;;
    if (!this._checkHwnd(&hwnd, A_ThisFunc))
      return false

    color := this._parseBorderColor(color)
    if (color = -1) {
      if (this._windowBorderColors.Has(hwnd))
        this._windowBorderColors.Delete(hwnd)
      if (hwnd = this._activeBorderHwnd)
        this._activeBorderOriginalNative := WindowFlags.DWM_COLOR_DEFAULT
    } else this._windowBorderColors[hwnd] := color
    result := this._applyWindowBorderColor(hwnd = this._activeBorderHwnd ? this._activeBorderColor : color, hwnd)
    this._refreshBorderMaintenance()
    return result
  }

  _applyWindowBorderColor(color, hwnd) {
    if (!DllCall("IsWindow", "Ptr", hwnd, "Int"))
      return false
    colorRef := WindowFlags.DWM_COLOR_DEFAULT
    if (color != -1) {
      red := (color & 0xFF0000) >> 16
      green := (color & 0xFF00) >> 8
      blue := color & 0xFF
      colorRef := (blue << 16) | (green << 8) | red
    }

    nativeResult := this._setNativeBorderColor(hwnd, colorRef)

    if (color = -1 || nativeResult = 0) {
      this._removeFallbackBorder(hwnd)
      return nativeResult = 0
    }

    return this._setFallbackBorder(hwnd, color)
  }

  ; builtin in win10+ todo if ever need win 7 support
  ; FocuslessScroll(scrollStep:=120) { ; -120 for other direction
  ;   Critical
  ;   WM_MOUSEACTIVATE := 0x20A
  ;   MouseGetPos, xMou, yMou, WinID, Control1
  ;   MouseGetPos,,,, Control2, 2
  ;   MouseGetPos,,,, Control3, 3
  ;   ;TrayTip,, winid %WinID%   ctl1 _%Control1%_   ctl2 _%Control2%_   ctl3 _%Control3%_

  ;   wParam := scrollStep << 16
  ;   If(GetKeyState("Shift", "P"))
  ;       wParam := wParam | 0x4
  ;   If(GetKeyState("Ctrl", "P"))
  ;       wParam := wParam | 0x8

  ;   if (Control2 = "") {
  ;     PostMessage, WM_MOUSEACTIVATE, wParam, (yMou << 16) | (xMou &0xFFFF),, ahk_id %WinID%  ; SendMessage does not work for TotalCommander Lister
  ;   } else {
  ;     if (Control2 != Control3)
  ;       SendMessage, WM_MOUSEACTIVATE, wParam, (yMou << 16) | (xMou &0xFFFF),, ahk_id %Control3%
  ;     else
  ;       SendMessage, WM_MOUSEACTIVATE, wParam, (yMou << 16) | (xMou &0xFFFF),, ahk_id %Control2%
  ;   }
  ; }

  ToggleTaskView() { ;;;
    Run('shell:::{3080F90E-D7AD-11D9-BD98-0000947B0257}')
  }

  IsMouseOverTaskbar() { ;;;
    MouseGetPos(, , &hwnd)
    hoverTaskbar := WinExist("ahk_class Shell_TrayWnd ahk_id " hwnd)
    hoverSecondaryTaskbar := WinExist("ahk_class Shell_SecondaryTrayWnd ahk_id " hwnd)
    return hoverTaskbar || hoverSecondaryTaskbar
  }

  IsMouseOverWindowTitlebar() { ;;;
    ; treat top area as titlebar for windows without standard CAPTION
    CoordMode("Mouse", "Client")
    MouseGetPos(, &y)
    if (y < this.Config.WindowTitlebarAreaHeight) {
      return !this.IsMouseOverTaskbar()
    }
    return false
    ; areaCode := this._getHoveredWindowAreaCode()
    ; return (areaCode = 2 || areaCode = 3 || areaCode = 8 || areaCode = 9 || areaCode = 20 || areaCode = 21) && !this.IsMouseOverTaskbar()
  }

  IsMouseOverWindowAnyBorder() { ;;;
    areaCode := this._getHoveredWindowAreaCode()
    return (areaCode >= 10 && areaCode <= 18) && !this.IsMouseOverTaskbar()
  }

  IsMouseOverWindowResizableBorder() { ;;;
    areaCode := this._getHoveredWindowAreaCode()
    return (areaCode >= 10 && areaCode <= 17) && !this.IsMouseOverTaskbar()
  }

  _getHoveredAreaName() {
    if (this.IsMouseOverTaskbar())
      return "TASKBAR"
    areaCode := this._getHoveredWindowAreaCode()
    switch areaCode  {
      case -2:  ; HTERROR             (-2)      On the screen background or on a dividing line between windows (same as HTNOWHERE, except that the DefWindowProc function produces a system beep to indicate an error).
        return "ERROR"
      case -1:  ; HTTRANSPARENT       (-1)      In a window currently covered by another window in the same thread (the message will be sent to underlying windows in the same thread until one of them returns a code that is not HTTRANSPARENT).
        return "TRANSPARENT"
      case 0:    ; HTNOWHERE           0        On the screen background or on a dividing line between windows.
        return "NOWHERE"
      case 1:    ; HTCLIENT            1        In a client area.
        return "CLIENT"
      case 2:    ; HTCAPTION           2        In a title bar.
        return "CAPTION"
      case 3:    ; HTSYSMENU           3        In a window menu or in a Close button in a child window.
        return "SYSMENU"
      case 4:    ; HTGROWBOX or HTSIZE 4        In a size box (same as HTSIZE).
        return "GROWBOX"
      case 5:    ; HTMENU              5        In a menu (works for basic menus like notepad, not for menu **bars like in MS Word)
        return "MENU"
      case 6:    ; HTHSCROLL           6        In a horizontal scroll bar.
        return "HSCROLL"
      case 7:    ; HTVSCROLL           7        In the vertical scroll bar.
        return "VSCROLL"
      case 8:    ; HTMINBUTTON         8        In a Minimize button.
        return "MINBUTTON"
      case 9:    ; HTMAXBUTTON         9        In a Maximize button.
        return "MAXBUTTON"
      case 10:  ; HTLEFT              10      In the left border of a resizable window (the user can click the mouse to resize the window horizontally).
        return "LEFT"
      case 11:  ; HTRIGHT             11      In the right border of a resizable window (the user can click the mouse to resize the window horizontally).
        return "RIGHT"
      case 12:  ; HTTOP               12      In the upper-horizontal border of a window.
        return "TOP"
      case 13:  ; HTTOPLEFT           13      In the upper-left corner of a window border.
        return "TOPLEFT"
      case 14:  ; HTTOPRIGHT          14      In the upper-right corner of a window border.
        return "TOPRIGHT"
      case 15:  ; HTBOTTOM            15      In the lower-horizontal border of a resizable window (the user can click the mouse to resize the window vertically).
        return "BOTTOM"
      case 16:  ; HTBOTTOMLEFT        16      In the lower-left corner of a border of a resizable window (the user can click the mouse to resize the window diagonally).
        return "BOTTOMLEFT"
      case 17:  ; HTBOTTOMRIGHT       17      In the lower-right corner of a border of a resizable window (the user can click the mouse to resize the window diagonally).
        return "BOTTOMRIGHT"
      case 18:  ; HTBORDER            18      In the border of a window that does not have a sizing border.
        return "BORDER"
      case 20:  ; HTCLOSE             20      In a Close button.
        return "CLOSE"
      case 21:  ; HTHELP              21      In a Help button.
        return "HELP"
      default:
        return "UNKNOWN_" areaCode
    }
  }

  _getHoveredWindowAreaCode() {
    CoordMode("Mouse", "Screen")
    MouseGetPos(&x, &y, &hwnd)
    try {
      ErrorLevel := SendMessage(WindowFlags.WM_NCHITTEST, 0, (x & 0xFFFF) | (y & 0xFFFF) << 16, , "ahk_id " hwnd,,,, 300)
      return 1 * ErrorLevel
    } catch {
      return -2
    }
  }

  _getFunctionExecutedMessage(fnName, hwnd, state:="") {
    return this.beautifyActionName(fnName) " " (state="" ? "" : state " ") this._getWindowDescription(hwnd)
  }

  _getWindowDescription(hwnd) {
    windowClass := GetWindowClass(hwnd)
    vPName := WinGetProcessName("ahk_id " hwnd)
    return vPName " (" windowClass ")"
  }
  
  _checkHwnd(&hwnd, fnName) {
    if (hwnd=0)
      hwnd := WinGetID("A")
    if (this.IsWindowBlocklisted(hwnd, fnName)) {
      this.ShowInfo(this.beautifyActionName(fnName) " disabled for blocklisted " this._getWindowDescription(hwnd))
      return false
    }
    return true
  }

  _hasWindowStyle(hwnd, style) {
    windowStyle := WinGetStyle("ahk_id " hwnd)
    return !!(windowStyle & style)
  }

  _setWindowStyleState(hwnd, style, enable) {
    prefix := (enable) ? '+' : '-'
    WinSetStyle(Format("{2}{1:#x}", style, prefix), "ahk_id " hwnd)
  }

  _isWindowFullscreen(hwnd) {
    if (this._fullScreenWindowStates.Has(hwnd))
      return true

    frame := this._getVisibleWindowFrame(hwnd)
    if (!IsObject(frame))
      return false

    Loop MonitorGetCount() {
      MonitorGet(A_Index, &left, &top, &right, &bottom)
      if (Abs(frame.x - left) <= 2
          && Abs(frame.y - top) <= 2
          && Abs(frame.x + frame.w - right) <= 2
          && Abs(frame.y + frame.h - bottom) <= 2)
        return true
    }
    return false
  }

  _parseBorderColor(color) {
    if (color = -1)
      return -1
    if (Type(color) = "String" && RegExMatch(Trim(color), "i)^(?:0x|#)?([0-9a-f]{6})$", &match))
      return Integer("0x" match[1])
    return Integer(color) & 0xFFFFFF
  }

  _setNativeBorderColor(hwnd, colorRef) {
    try return DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", WindowFlags.DWMWA_BORDER_COLOR, "UInt*", colorRef, "UInt", Win32Sizes.DWORD)
    return -1
  }

  _getNativeBorderColor(hwnd) {
    colorRef := WindowFlags.DWM_COLOR_DEFAULT
    try DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", WindowFlags.DWMWA_BORDER_COLOR, "UInt*", &colorRef, "UInt", Win32Sizes.DWORD)
    return colorRef
  }

  _getThemeAccentColor() {
    color := 0x0078D7
    opaque := 0
    try DllCall("dwmapi\DwmGetColorizationColor", "UInt*", &color, "Int*", &opaque)
    return color & 0xFFFFFF
  }

  _configureActiveBorder() {
    if (this.Config.ActiveWindowBorderEnabled && !this._borderSuspended) {
      if (!this._activeBorderEventHook) {
        this._activeBorderEventHandler := ObjBindMethod(this, "_onActiveBorderWinEvent")
        this._activeBorderEventCallback := CallbackCreate(this._activeBorderEventHandler, "F", 7)
        this._activeBorderEventHook := DllCall("SetWinEventHook", "UInt", WinEventConstants.EVENT_SYSTEM_FOREGROUND, "UInt", WinEventConstants.EVENT_SYSTEM_FOREGROUND,
          "Ptr", 0, "Ptr", this._activeBorderEventCallback, "UInt", 0, "UInt", 0, "UInt", WinEventFlags.OUTOFCONTEXT, "Ptr")
        if (!this._activeBorderEventHook) {
          CallbackFree(this._activeBorderEventCallback)
          this._activeBorderEventCallback := 0
          this._activeBorderEventHandler := ""
        }
      }
    } else this._stopActiveBorderTracking()
    this._updateActiveWindowBorder()
    this._refreshBorderMaintenance()
  }

  _stopActiveBorderTracking() {
    if (this._activeBorderEventHook)
      DllCall("UnhookWinEvent", "Ptr", this._activeBorderEventHook)
    if (this._activeBorderEventCallback)
      CallbackFree(this._activeBorderEventCallback)
    this._activeBorderEventHook := 0
    this._activeBorderEventCallback := 0
    this._activeBorderEventHandler := ""
  }

  _onActiveBorderWinEvent(hook, event, hwnd, idObject, idChild, eventThread, eventTime) {
    this._activeBorderDirty := true
    this._queueBorderUpdate()
  }

  _getActiveBorderTarget() {
    if (!this.Config.ActiveWindowBorderEnabled || this._borderSuspended)
      return 0
    hwnd := this._getForegroundWindow()
    if (!hwnd || !this._isWindowVisibleForBorder(hwnd))
      return 0
    try {
      windowClass := WinGetClass("ahk_id " hwnd)
      if (windowClass = "Progman" || windowClass = "WorkerW" || windowClass = "Shell_TrayWnd" || windowClass = "Shell_SecondaryTrayWnd" || windowClass = "#32768")
        return 0
      ; A maximized or fullscreen window has no visible edges. WS_EX_TOOLWINDOW: menus, palettes and the workspace overview.
      if (WinGetMinMax("ahk_id " hwnd) = 1 || this._isWindowFullscreen(hwnd) || WinGetExStyle("ahk_id " hwnd) & 0x80)
        return 0
      if (this.IsWindowBlocklisted(hwnd, "WindowManager.HighlightActiveWindow"))
        return 0
      return hwnd
    }
    return 0
  }

  _updateActiveWindowBorder() {
    hwnd := this._getActiveBorderTarget()
    color := -1
    if (hwnd) {
      color := this._getThemeAccentColor()
      if (!this.Config.ActiveWindowBorderUseAccent)
        try color := this._parseBorderColor(this.Config.ActiveWindowBorderColor)
    }
    if (hwnd = this._activeBorderHwnd && color = this._activeBorderColor)
      return
    if (hwnd != this._activeBorderHwnd) {
      previousHwnd := this._activeBorderHwnd
      this._activeBorderHwnd := 0
      if (previousHwnd) {
        if (this._windowBorderColors.Has(previousHwnd))
          this._applyWindowBorderColor(this._windowBorderColors[previousHwnd], previousHwnd)
        else {
          this._removeFallbackBorder(previousHwnd)
          this._setNativeBorderColor(previousHwnd, this._activeBorderOriginalNative)
        }
      }
      this._activeBorderOriginalNative := hwnd && !this._windowBorderColors.Has(hwnd) ? this._getNativeBorderColor(hwnd) : WindowFlags.DWM_COLOR_DEFAULT
    }
    this._activeBorderHwnd := hwnd
    this._activeBorderColor := color
    if (hwnd)
      this._applyWindowBorderColor(color, hwnd)
  }

  ; Other programs and the workspace overview can also keep a window on top, and Windows sends no event for that. So look now and then: such a window gets the same border, and loses it when it is not on top any more.
  _syncPinnedBorders() {
    if (this._borderSuspended)
      return
    previous := this._pinnedHwnds
    this._pinnedHwnds := Map()
    for hwnd in this._findPinnedWindows() {
      this._pinnedHwnds[hwnd] := true
      if (!this._windowBorderColors.Has(hwnd))
        this.SetWindowBorderColor(this.Config.WindowOnTopBorderColor, hwnd)
    }
    for hwnd in previous {
      if (!this._pinnedHwnds.Has(hwnd) && DllCall("IsWindow", "Ptr", hwnd, "Int"))
        this.SetWindowBorderColor(-1, hwnd)
    }
  }

  ; Only windows that a user can pin: with a title, without an owner, not maximized or fullscreen. Tool windows and overlays that let clicks through are on top by design.
  _findPinnedWindows() {
    found := []
    ownProcess := ProcessExist()
    for hwnd in WinGetList() {
      ; A window can close at any moment.
      try {
        ; WS_EX_TOPMOST, without WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW and WS_EX_TRANSPARENT.
        if ((WinGetExStyle(hwnd) & 0x080000A8) = 0x8 && WinGetTitle(hwnd) != "" && WinGetPID(hwnd) != ownProcess && !DllCall("GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr")
            && WinGetMinMax(hwnd) != 1 && !WindowInfo.IsCloaked(hwnd) && !this._isWindowFullscreen(hwnd) && !this.IsWindowBlocklisted(hwnd, "WindowManager.Prototype.SetWindowBorderColor"))
          found.Push(hwnd)
      }
    }
    return found
  }

  _refreshBorderMaintenance() {
    if (!IsObject(this._fallbackBorderTimer))
      this._fallbackBorderTimer := ObjBindMethod(this, "_updateFallbackBorders")
    needed := this._fallbackBorders.Count || this._windowBorderColors.Count || this.Config.ActiveWindowBorderEnabled && !this._borderSuspended
    SetTimer(this._fallbackBorderTimer, needed ? 250 : 0)
  }

  _queueBorderUpdate() {
    if (this._borderUpdatePending)
      return
    if (!IsObject(this._borderUpdateTimer))
      this._borderUpdateTimer := ObjBindMethod(this, "_flushBorderUpdates")
    this._borderUpdatePending := true
    SetTimer(this._borderUpdateTimer, -16)
  }

  _flushBorderUpdates() {
    this._borderUpdatePending := false
    if (this._activeBorderDirty) {
      this._activeBorderDirty := false
      this._updateActiveWindowBorder()
    }
  }

  _disposeWindowBorders(*) {
    this._borderSuspended := true
    this._stopActiveBorderTracking()
    this._stopFallbackBorderTracking()
    if (IsObject(this._fallbackBorderTimer))
      SetTimer(this._fallbackBorderTimer, 0)
    if (IsObject(this._borderUpdateTimer))
      SetTimer(this._borderUpdateTimer, 0)
    for borderTimer in [this._pinnedBorderTimer, this._movedBorderTimer] {
      if (IsObject(borderTimer))
        SetTimer(borderTimer, 0)
    }
    if (this._activeBorderHwnd && !this._windowBorderColors.Has(this._activeBorderHwnd))
      this._setNativeBorderColor(this._activeBorderHwnd, this._activeBorderOriginalNative)
    for hwnd in this._windowBorderColors
      this._setNativeBorderColor(hwnd, WindowFlags.DWM_COLOR_DEFAULT)
    for hwnd, state in this._fallbackBorders
      try state.gui.Destroy()
    this._fallbackBorders.Clear()
    this._windowBorderColors.Clear()
    this._activeBorderHwnd := 0
    this._borderUpdatePending := false
  }

  _setFallbackBorder(hwnd, color) {
    if (this._fallbackBorders.Has(hwnd)) {
      state := this._fallbackBorders[hwnd]
      if (state.foregroundOnly && hwnd != this._activeBorderHwnd) {
        this._removeFallbackBorder(hwnd)
        return false
      }
      if (state.color != color) {
        ; Paint again with the new color.
        state.color := color, state.frame := ""
        this._updateFallbackBorder(hwnd, state)
      }
      return true
    }

    foregroundOnly := false
    try borderGui := this._createFallbackBorderGui(hwnd)
    catch OSError {
      if (hwnd != this._activeBorderHwnd || hwnd != this._getForegroundWindow())
        return false
      foregroundOnly := true
      try borderGui := this._createFallbackBorderGui()
      catch OSError
        return false
      if (!IsObject(borderGui))
        return false
    }
    borderGui.Show("Hide NoActivate")
    this._fallbackBorders[hwnd] := {
      gui: borderGui,
      color: color,
      frame: "",
      shape: "",
      isMoving: false,
      visible: false,
      foregroundOnly: foregroundOnly
    }

    if (!this._updateFallbackBorder(hwnd, this._fallbackBorders[hwnd])) {
      this._removeFallbackBorder(hwnd)
      return false
    }
    this._startFallbackBorderTracking()
    this._refreshBorderMaintenance()
    return true
  }

  _getForegroundWindow() => DllCall("GetForegroundWindow", "Ptr")

  _createFallbackBorderGui(ownerHwnd := 0) {
    ; WS_EX_LAYERED lets WS_EX_TRANSPARENT pass clicks to other apps, and the border can be transparent.
    options := "-Caption +ToolWindow +E0x20 +E0x08000000 +E0x80000"
    if (ownerHwnd)
      return Gui(options " +Owner" ownerHwnd)

    return Gui(options " +AlwaysOnTop")
  }

  ; A larger radius would leave the square corner of the window outside the border.
  _borderRadius() => Min(this.Config.WindowBorderRadius, Floor(this.Config.WindowBorderThickness * 3.4))

  _removeFallbackBorder(hwnd) {
    if (!this._fallbackBorders.Has(hwnd))
      return

    ; Out of the map before Destroy: Destroy lets a timer run, and that timer can remove the same border.
    state := this._fallbackBorders.Delete(hwnd)
    try state.gui.Destroy()
    if (this._fallbackBorders.Count = 0) {
      this._stopFallbackBorderTracking()
    }
  }

  _startFallbackBorderTracking() {
    if (this._fallbackBorderEventHook)
      return

    this._fallbackBorderEventHandler := ObjBindMethod(this, "_onFallbackBorderWinEvent")
    this._fallbackBorderEventCallback := CallbackCreate(this._fallbackBorderEventHandler, "F", 7)
    this._fallbackBorderEventHook := DllCall("SetWinEventHook",
      "UInt", WinEventConstants.EVENT_OBJECT_LOCATIONCHANGE,
      "UInt", WinEventConstants.EVENT_OBJECT_LOCATIONCHANGE,
      "Ptr", 0,
      "Ptr", this._fallbackBorderEventCallback,
      "UInt", 0,
      "UInt", 0,
      "UInt", WinEventFlags.OUTOFCONTEXT,
      "Ptr"
    )
    if (!this._fallbackBorderEventHook) {
      CallbackFree(this._fallbackBorderEventCallback)
      this._fallbackBorderEventCallback := 0
      this._fallbackBorderEventHandler := ""
    }
  }

  _stopFallbackBorderTracking() {
    if (this._fallbackBorderEventHook)
      DllCall("UnhookWinEvent", "Ptr", this._fallbackBorderEventHook)
    if (this._fallbackBorderEventCallback)
      CallbackFree(this._fallbackBorderEventCallback)
    this._fallbackBorderEventHook := 0
    this._fallbackBorderEventCallback := 0
    this._fallbackBorderEventHandler := ""
  }

  _onFallbackBorderWinEvent(hook, event, hwnd, idObject, idChild, eventThread, eventTime) {
    if (idObject != WinEventConstants.OBJID_WINDOW
        || idChild != WinEventConstants.CHILDID_SELF
        || !this._fallbackBorders.Has(hwnd))
      return
    ; At once, not with a timer: a timer comes one or two frames later, and WinDrag holds all timers back until the drag ends.
    state := this._fallbackBorders[hwnd]
    if (this.Config.HideBorderWhileMoving)
      this._hideMovedBorder(hwnd, state)
    else
      this._updateFallbackBorder(hwnd, state)
  }

  ; Each move starts the wait again. A WinDrag drag holds the timer back until it ends.
  _hideMovedBorder(hwnd, state) {
    frame := this._getVisibleWindowFrame(hwnd)
    if (!state.isMoving && (!state.visible || !IsObject(frame) || (frame.x = state.frame.x && frame.y = state.frame.y && frame.w = state.frame.w && frame.h = state.frame.h)))
      return
    if (state.visible)
      try state.gui.Hide()
    state.visible := false, state.isMoving := true
    if (!IsObject(this._movedBorderTimer))
      this._movedBorderTimer := ObjBindMethod(this, "_showMovedBorders")
    SetTimer(this._movedBorderTimer, -this._movedBorderDelayMs)
  }

  _showMovedBorders() {
    ; The user holds the window still, but the drag goes on.
    if (this._isMouseButtonDown()) {
      SetTimer(this._movedBorderTimer, -this._movedBorderDelayMs)
      return
    }
    staleHwnds := []
    for hwnd, state in this._fallbackBorders {
      if (state.isMoving) {
        state.isMoving := false
        if (!this._updateFallbackBorder(hwnd, state))
          staleHwnds.Push(hwnd)
      }
    }
    for hwnd in staleHwnds
      this._removeFallbackBorder(hwnd)
  }

  _isMouseButtonDown() => GetKeyState("LButton", "P") || GetKeyState("RButton", "P")

  _updateFallbackBorders() {
    this._updateActiveWindowBorder()
    staleColors := []
    for hwnd in this._windowBorderColors {
      if (!DllCall("IsWindow", "Ptr", hwnd, "Int"))
        staleColors.Push(hwnd)
    }
    for hwnd in staleColors
      this._windowBorderColors.Delete(hwnd)
    staleHwnds := []
    for hwnd, state in this._fallbackBorders {
      if (!this._updateFallbackBorder(hwnd, state))
        staleHwnds.Push(hwnd)
    }
    for hwnd in staleHwnds
      this._removeFallbackBorder(hwnd)
    this._refreshBorderMaintenance()
  }

  _updateFallbackBorder(hwnd, state) {
    if (!DllCall("IsWindow", "Ptr", hwnd, "Int"))
      return false
    ; Windows destroys the border together with the window that owns it, also when the handle of that window is valid again for a new window.
    try borderHwnd := state.gui.Hwnd
    catch
      return false
    if (state.isMoving)
      return true

    if ((state.foregroundOnly && hwnd != this._getForegroundWindow()) || !this._isWindowVisibleForBorder(hwnd)) {
      if (state.visible)
        try state.gui.Hide()
      state.visible := false
      return true
    }

    frame := this._getVisibleWindowFrame(hwnd)
    if (!IsObject(frame)) {
      if (state.visible)
        try state.gui.Hide()
      state.visible := false
      return true
    }

    if (!IsObject(state.frame)
        || state.frame.x != frame.x || state.frame.y != frame.y
        || state.frame.w != frame.w || state.frame.h != frame.h
    ) {
      ring := this._ringOf(frame)
      shape := ring.w " " ring.h " " ring.squareSides " " ring.margin
      sizeChanged := !IsObject(state.frame) || state.shape != shape
      flags := WindowFlags.SWP_NOZORDER | WindowFlags.SWP_NOACTIVATE | WindowFlags.SWP_NOOWNERZORDER | WindowFlags.SWP_NOSENDCHANGING
      if (!sizeChanged)
        flags |= WindowFlags.SWP_NOSIZE
      DllCall(
        "SetWindowPos",
        "Ptr", state.gui.Hwnd,
        "Ptr", 0,
        "Int", Round(ring.x),
        "Int", Round(ring.y),
        "Int", Round(ring.w),
        "Int", Round(ring.h),
        "UInt", flags
      )
      if (sizeChanged)
        this._paintBorder(state, ring)
      state.frame := frame, state.shape := shape
    }
    if (!state.visible) {
      ; The window can close between the check above and here, and Windows destroys the border with it.
      try state.gui.Show("NoActivate")
      catch
        return false
      state.visible := true
    }
    return true
  }

  _isWindowVisibleForBorder(hwnd) {
    try {
      if (!DllCall("IsWindowVisible", "Ptr", hwnd, "Int") || WinGetMinMax("ahk_id " hwnd) = -1)
        return false
    } catch {
      return false
    }

    return !WindowInfo.IsCloaked(hwnd)
  }

  _getVisibleWindowFrame(hwnd) {
    try {
      frame := WindowInfo.ReadDwmFrame(hwnd)
      if (IsObject(frame))
        return {x: frame.left, y: frame.top, w: frame.right - frame.left, h: frame.bottom - frame.top}
    }

    try {
      WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
      return {x: x, y: y, w: w, h: h}
    }
    return false
  }

  ; The place of the border. Windows 10 cannot round a window itself, so a round border goes around the window and fills its corners. At the edge of a monitor there is no room, so that side (left 1, top 2, right 4, bottom 8) goes inside and has square corners.
  ; A glow or a shadow fades out around the window on all sides; outside a monitor nobody sees it.
  _ringOf(frame) {
    if (this.Config.WindowBorderStyle != "outline") {
      margin := this._glowSize()
      return {x: frame.x - margin, y: frame.y - margin, w: frame.w + 2 * margin, h: frame.h + 2 * margin, squareSides: 0, margin: margin}
    }
    if (!this.Config.WindowBorderRadius)
      return {x: frame.x, y: frame.y, w: frame.w, h: frame.h, squareSides: 15, margin: 0}
    thickness := this.Config.WindowBorderThickness, right := frame.x + frame.w, bottom := frame.y + frame.h
    sides := 0
    loop MonitorGetCount() {
      MonitorGet(A_Index, &monitorLeft, &monitorTop, &monitorRight, &monitorBottom)
      if (frame.x >= monitorRight || right <= monitorLeft || frame.y >= monitorBottom || bottom <= monitorTop)
        continue
      sides |= (Abs(frame.x - monitorLeft) < thickness) | (Abs(frame.y - monitorTop) < thickness) << 1 | (Abs(right - monitorRight) < thickness) << 2 | (Abs(bottom - monitorBottom) < thickness) << 3
    }
    left := frame.x - (sides & 1 ? 0 : thickness), top := frame.y - (sides & 2 ? 0 : thickness)
    return {x: left, y: top, w: right + (sides & 4 ? 0 : thickness) - left, h: bottom + (sides & 8 ? 0 : thickness) - top, squareSides: sides, margin: thickness}
  }

  _glowSize() => 6 + 3 * this.Config.WindowBorderThickness

  ; The rings of a border, each {box, radii, hole, holeRadii, alpha}; a box is [left, top, right, bottom] in the border window, radii go clockwise from the top left corner.
  _ringsOf(ring) {
    width := Max(1, Round(ring.w)), height := Max(1, Round(ring.h))
    if (this.Config.WindowBorderStyle = "outline") {
      thickness := Min(this.Config.WindowBorderThickness, Floor(Min(width, height) / 2))
      radius := ring.squareSides = 15 ? 0 : this._borderRadius(), sides := ring.squareSides
      ; A corner at a square side stays square. The hole is round too: the border lies on the square corner of the window, so the window looks round.
      radii := [sides & 3 ? 0 : radius, sides & 6 ? 0 : radius, sides & 12 ? 0 : radius, sides & 9 ? 0 : radius]
      holeRadii := [Max(0, radii[1] - thickness), Max(0, radii[2] - thickness), Max(0, radii[3] - thickness), Max(0, radii[4] - thickness)]
      return [{box: [0, 0, width, height], radii: radii, hole: [thickness, thickness, width - thickness, height - thickness], holeRadii: holeRadii, alpha: 255}]
    }
    ; Each ring one pixel wide, fainter outward. The first hole is the square window itself.
    rings := [], margin := ring.margin
    loop margin {
      step := A_Index - 1, fade := 1 - step / margin
      rings.Push({box: [margin - step - 1, margin - step - 1, width - margin + step + 1, height - margin + step + 1], radii: [step + 1, step + 1, step + 1, step + 1], hole: [margin - step, margin - step, width - margin + step, height - margin + step], holeRadii: [step, step, step, step], alpha: Round(230 * fade * fade)})
    }
    return rings
  }

  ; Antialiased, with an alpha for each pixel (UpdateLayeredWindow): round corners have no steps, and a glow can fade. Only a new size or color paints again; a move only moves the window.
  _paintBorder(state, ring) {
    static token := (DllCall("LoadLibrary", "Str", "gdiplus.dll"), NumPut("UInt", 1, startup := Buffer(24, 0)), DllCall("gdiplus\GdiplusStartup", "Ptr*", &started := 0, "Ptr", startup, "Ptr", 0), started)
    width := Max(1, Round(ring.w)), height := Max(1, Round(ring.h))
    info := Buffer(40, 0)
    NumPut("UInt", 40, "Int", width, "Int", -height, "UShort", 1, "UShort", 32, info)
    screenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
    memoryDc := DllCall("CreateCompatibleDC", "Ptr", screenDc, "Ptr")
    picture := DllCall("CreateDIBSection", "Ptr", memoryDc, "Ptr", info, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    previous := DllCall("SelectObject", "Ptr", memoryDc, "Ptr", picture, "Ptr")
    ; PixelFormat32bppPARGB, on the memory of the picture. SmoothingModeAntiAlias.
    DllCall("gdiplus\GdipCreateBitmapFromScan0", "Int", width, "Int", height, "Int", width * 4, "Int", 0xE200B, "Ptr", bits, "Ptr*", &image := 0)
    DllCall("gdiplus\GdipGetImageGraphicsContext", "Ptr", image, "Ptr*", &graphics := 0)
    DllCall("gdiplus\GdipSetSmoothingMode", "Ptr", graphics, "Int", 4)
    color := this.Config.WindowBorderStyle = "shadow" ? 0 : state.color & 0xFFFFFF
    for each in this._ringsOf(ring) {
      ; FillModeAlternate: the hole stays empty.
      DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path := 0)
      this._addRoundBox(path, each.box, each.radii)
      this._addRoundBox(path, each.hole, each.holeRadii)
      DllCall("gdiplus\GdipCreateSolidFill", "UInt", each.alpha << 24 | color, "Ptr*", &brush := 0)
      DllCall("gdiplus\GdipFillPath", "Ptr", graphics, "Ptr", brush, "Ptr", path)
      DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
      DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    }
    DllCall("gdiplus\GdipDeleteGraphics", "Ptr", graphics)
    DllCall("gdiplus\GdipDisposeImage", "Ptr", image)
    size := Buffer(8), NumPut("Int", width, "Int", height, size)
    ; AC_SRC_OVER with the opacity of the setting and AC_SRC_ALPHA. ULW_ALPHA. No place: the window keeps its own.
    blend := Round(this.Config.WindowBorderOpacity * 2.55) << 16 | 1 << 24
    DllCall("UpdateLayeredWindow", "Ptr", state.gui.Hwnd, "Ptr", screenDc, "Ptr", 0, "Ptr", size, "Ptr", memoryDc, "Int64*", 0, "UInt", 0, "UInt*", blend, "UInt", 2)
    DllCall("SelectObject", "Ptr", memoryDc, "Ptr", previous)
    DllCall("DeleteObject", "Ptr", picture)
    DllCall("DeleteDC", "Ptr", memoryDc)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", screenDc)
  }

  _addRoundBox(path, box, radii) {
    left := box[1], top := box[2], right := box[3], bottom := box[4]
    if (right <= left || bottom <= top)
      return
    corners := [[left, top, 180], [right, top, 270], [right, bottom, 0], [left, bottom, 90]]
    for corner in corners {
      radius := Min(radii[A_Index], (right - left) / 2, (bottom - top) / 2)
      ; The circle of the corner lies inside the box.
      cornerLeft := A_Index = 2 || A_Index = 3 ? corner[1] - 2 * radius : corner[1]
      cornerTop := A_Index >= 3 ? corner[2] - 2 * radius : corner[2]
      if (radius > 0)
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", cornerLeft, "Float", cornerTop, "Float", 2 * radius, "Float", 2 * radius, "Float", corner[3], "Float", 90)
      else
        DllCall("gdiplus\GdipAddPathLine", "Ptr", path, "Float", corner[1], "Float", corner[2], "Float", corner[1], "Float", corner[2])
    }
    DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
  }

  _setWindowCloaked(hwnd, cloaked) {
    if (!WinExist("ahk_id " hwnd))
      return

    cloakValue := cloaked ? 1 : 0
    try DllCall(
      "dwmapi\DwmSetWindowAttribute",
      "Ptr", hwnd,
      "UInt", WindowFlags.DWMWA_CLOAK,
      "Int*", cloakValue,
      "UInt", Win32Sizes.DWORD
    )
  }
}
