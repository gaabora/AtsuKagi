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
          "description", "Round corners for all window borders. The border is then around the window. A thin border allows only a small radius: about 3 for each pixel of thickness. Zero draws it square, on the edges of the window",
          "type", "integer", "control", "range", "default", 8, "validation", Map("min", 0, "max", 10, "step", 1), "section", "Window highlights"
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
    } else if (key = "WindowBorderRadius" || key = "WindowBorderThickness" || key = "WindowBorderOpacity") {
      for hwnd, state in this._fallbackBorders {
        this._setBorderOpacity(state.gui)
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
      state.gui.BackColor := Format("{:06X}", color & 0xFFFFFF)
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
    borderGui.BackColor := Format("{:06X}", color & 0xFFFFFF)
    this._setBorderOpacity(borderGui)
    borderGui.Show("Hide NoActivate")
    this._fallbackBorders[hwnd] := {
      gui: borderGui,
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

    borderGui := Gui(options " +AlwaysOnTop")
    if (DllCall("SetLayeredWindowAttributes", "Ptr", borderGui.Hwnd, "UInt", 0, "UChar", 255, "UInt", 0x2, "Int"))
      return borderGui
    borderGui.Destroy()
    return false
  }

  ; LWA_ALPHA.
  _setBorderOpacity(borderGui) => DllCall("SetLayeredWindowAttributes", "Ptr", borderGui.Hwnd, "UInt", 0, "UChar", Round(this.Config.WindowBorderOpacity * 2.55), "UInt", 0x2)

  ; A larger radius would leave the square corner of the window outside the border.
  _borderRadius() => Min(this.Config.WindowBorderRadius, Floor(this.Config.WindowBorderThickness * 3.4))

  _removeFallbackBorder(hwnd) {
    if (!this._fallbackBorders.Has(hwnd))
      return

    state := this._fallbackBorders[hwnd]
    try state.gui.Destroy()
    this._fallbackBorders.Delete(hwnd)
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
    for hwnd, state in this._fallbackBorders {
      if (state.isMoving) {
        state.isMoving := false
        this._updateFallbackBorder(hwnd, state)
      }
    }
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
      shape := ring.w " " ring.h " " ring.squareSides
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
        this._setFallbackBorderRegion(state.gui.Hwnd, ring.w, ring.h, ring.squareSides)
      state.frame := frame, state.shape := shape
    }
    if (!state.visible) {
      state.gui.Show("NoActivate")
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
  _ringOf(frame) {
    if (!this.Config.WindowBorderRadius)
      return {x: frame.x, y: frame.y, w: frame.w, h: frame.h, squareSides: 15}
    thickness := this.Config.WindowBorderThickness, right := frame.x + frame.w, bottom := frame.y + frame.h
    sides := 0
    loop MonitorGetCount() {
      MonitorGet(A_Index, &monitorLeft, &monitorTop, &monitorRight, &monitorBottom)
      if (frame.x >= monitorRight || right <= monitorLeft || frame.y >= monitorBottom || bottom <= monitorTop)
        continue
      sides |= (Abs(frame.x - monitorLeft) < thickness) | (Abs(frame.y - monitorTop) < thickness) << 1 | (Abs(right - monitorRight) < thickness) << 2 | (Abs(bottom - monitorBottom) < thickness) << 3
    }
    left := frame.x - (sides & 1 ? 0 : thickness), top := frame.y - (sides & 2 ? 0 : thickness)
    return {x: left, y: top, w: right + (sides & 4 ? 0 : thickness) - left, h: bottom + (sides & 8 ? 0 : thickness) - top, squareSides: sides}
  }

  _setFallbackBorderRegion(guiHwnd, width, height, squareSides:=15) {
    width := Max(1, Round(width))
    height := Max(1, Round(height))
    thickness := Min(this.Config.WindowBorderThickness, Floor(Min(width, height) / 2))
    radius := squareSides = 15 ? 0 : this._borderRadius()
    outerRegion := radius ? DllCall("CreateRoundRectRgn", "Int", 0, "Int", 0, "Int", width + 1, "Int", height + 1, "Int", radius * 2, "Int", radius * 2, "Ptr") : DllCall("CreateRectRgn", "Int", 0, "Int", 0, "Int", width, "Int", height, "Ptr")
    ; RGN_OR: a strip along a square side fills its two corners.
    for side, strip in Map(1, [0, 0, radius, height], 2, [0, 0, width, radius], 4, [width - radius, 0, width, height], 8, [0, height - radius, width, height]) {
      if (radius && squareSides & side) {
        stripRegion := DllCall("CreateRectRgn", "Int", strip[1], "Int", strip[2], "Int", strip[3], "Int", strip[4], "Ptr")
        DllCall("CombineRgn", "Ptr", outerRegion, "Ptr", outerRegion, "Ptr", stripRegion, "Int", 2)
        DllCall("DeleteObject", "Ptr", stripRegion)
      }
    }

    if (thickness > 0 && width > thickness * 2 && height > thickness * 2) {
      innerRegion := DllCall("CreateRectRgn", "Int", thickness, "Int", thickness, "Int", width - thickness, "Int", height - thickness, "Ptr")
      DllCall("CombineRgn", "Ptr", outerRegion, "Ptr", outerRegion, "Ptr", innerRegion, "Int", 4)
      DllCall("DeleteObject", "Ptr", innerRegion)
    }

    if (!DllCall("SetWindowRgn", "Ptr", guiHwnd, "Ptr", outerRegion, "Int", true))
      DllCall("DeleteObject", "Ptr", outerRegion)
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
