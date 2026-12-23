; Actions for clicks and the wheel on the Haribol! tray icon, alone or with one held modifier key.
; Each pair of a modifier and a gesture is one [GENERAL] setting, for example TrayDoubleClick or TrayCtrlWheelUp.
; A value is "none", "settings", "overview", or an action text as in [HOTKEYS]. The right button always opens the tray menu.
class TrayIconActions {
  static MODIFIERS := ["", "Ctrl", "Shift", "Alt", "Win"]
  static GESTURES := [["Click", "Click"], ["DoubleClick", "Double click"], ["MiddleClick", "Middle click"], ["WheelUp", "Wheel up"], ["WheelDown", "Wheel down"]]
  static DEFAULTS := Map("TrayClick", "overview", "TrayDoubleClick", "settings")
  static HOTKEY_PREFIXES := Map("", "", "Ctrl", "^", "Shift", "+", "Alt", "!", "Win", "#")
  static OVERVIEW_ACTIONS := ["ToggleWorkspaceOverview", "ToggleSyntheticWorkspaceOverview"]
  static WM_TRAYICON := 0x404 ; AHK_NOTIFYICON: AutoHotkey gets the mouse messages of its icon with it
  static WM_MOUSEMOVE := 0x200, WM_LBUTTONDOWN := 0x201, WM_LBUTTONUP := 0x202, WM_LBUTTONDBLCLK := 0x203, WM_MBUTTONUP := 0x208
  static HOVER_CHECK_MS := 100
  static WHEEL_THROTTLE_MS := 50
  static HOVER_GAP_MS := 2000
  static TASKBAR_CLASSES := ["Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland"]

  __New(App) {
    this.App := App
    this._pendingClick := ""
    this._doubleClick := ""
    this._wheelHotkeys := []
    this._iconRect := 0
    this._lastWheelAt := 0
    this._lastHoverAt := 0
    this._userWindow := 0
    this._clickTimer := ObjBindMethod(this, "_runPendingClick")
    this._hoverTimer := ObjBindMethod(this, "_checkHover")
    ; One object for the whole run: AutoHotkey finds a hotkey variant again by its condition object.
    this._wheelCondition := (*) => this._isPointerOverIcon()
  }

  Start() {
    OnMessage(TrayIconActions.WM_TRAYICON, ObjBindMethod(this, "_onTrayMessage"))
  }

  static DescribeFields() {
    fields := []
    for modifier in TrayIconActions.MODIFIERS {
      for gesture in TrayIconActions.GESTURES {
        key := "Tray" modifier gesture[1]
        label := modifier = "" ? gesture[2] : modifier " + " StrLower(gesture[2])
        fields.Push(Map("key", key, "label", label, "description", "On the tray icon: none, settings, overview, or an action", "type", "string", "control", "tray-action", "default", TrayIconActions.DEFAULTS.Get(key, "none"), "section", "Tray icon"))
      }
    }
    return fields
  }

  static IsKey(key) => !!RegExMatch(key, "^Tray(Ctrl|Shift|Alt|Win)?(Click|DoubleClick|MiddleClick|WheelUp|WheelDown)$")

  ; The configured action, or "" for nothing.
  ActionFor(key) {
    general := this.App.Config.GENERAL
    action := Trim(general.Has(key) ? "" general.%key% : TrayIconActions.DEFAULTS.Get(key, "none"))
    return action = "none" ? "" : action
  }

  ; Text for the user when a value cannot be saved, else "".
  Problem(action) {
    actionText := Trim("" action)
    if (actionText = "" || actionText = "none" || actionText = "settings" || actionText = "overview")
      return ""
    if (!this.App.IsActionAvailable(actionText))
      return "Action not found: " actionText
    problems := this.App.GetActionProblems(actionText)
    return problems.Length ? problems[1]["message"] : ""
  }

  Run(action) {
    if (action = "settings") {
      this.App.GUI.ShowSettings()
      return
    }
    if (action = "overview") {
      for actionName in TrayIconActions.OVERVIEW_ACTIONS {
        if (this.App.IsActionAvailable(actionName)) {
          this.App.RunActionWithResult(actionName)
          return
        }
      }
      this.App.ShowInfo("Turn on the Workspaces plugin, or choose another action for the tray icon in Settings.", "No workspace overview", 6000, "warning")
      return
    }
    this._returnToUserWindow()
    this.App.RunActionWithResult(action)
  }

  ; A click on the icon can make the taskbar the active window. The pointer comes over the icon before the click, so the window that was active then is known.
  _rememberUserWindow() {
    hwnd := this._activeWindow()
    if (hwnd && !this._isTaskbar(hwnd))
      this._userWindow := hwnd
    else if (A_TickCount - this._lastHoverAt > TrayIconActions.HOVER_GAP_MS)
      this._userWindow := 0
    this._lastHoverAt := A_TickCount
  }

  ; An action for the active window must not get the taskbar. Without a known window nothing changes.
  _returnToUserWindow() {
    hwnd := this._activeWindow()
    if ((!hwnd || this._isTaskbar(hwnd)) && this._userWindow && this._isShown(this._userWindow))
      this._activateWindow(this._userWindow)
  }

  _isTaskbar(hwnd) {
    windowClass := this._classOf(hwnd)
    for taskbarClass in TrayIconActions.TASKBAR_CLASSES {
      if (windowClass = taskbarClass)
        return true
    }
    return false
  }

  ; Windows sends down, up, double click, up. The action runs after the button is up, so the taskbar does not take the focus back.
  _onTrayMessage(wParam, lParam, *) {
    switch lParam {
      case TrayIconActions.WM_MOUSEMOVE:
        this._onHover(wParam)
        return
      case TrayIconActions.WM_LBUTTONDOWN:
        this._doubleClick := ""
      case TrayIconActions.WM_LBUTTONDBLCLK:
        this._doubleClick := this._actionNow("DoubleClick")
        if (this._doubleClick != "")
          this._cancelPendingClick()
      case TrayIconActions.WM_LBUTTONUP:
        this._onLeftUp()
      case TrayIconActions.WM_MBUTTONUP:
        this._runSoon(this._actionNow("MiddleClick"))
      default:
        return
    }
    return 0
  }

  _onLeftUp() {
    if (this._doubleClick != "") {
      action := this._doubleClick
      this._doubleClick := ""
      this._runSoon(action)
      return
    }
    action := this._actionNow("Click")
    if (action = "")
      return
    ; Only a double click with an action of its own makes the single click wait.
    if (this._actionNow("DoubleClick") = "") {
      this._runSoon(action)
      return
    }
    this._pendingClick := action
    this._setTimer(this._clickTimer, -this._doubleClickMs())
  }

  _runPendingClick() {
    action := this._pendingClick
    this._pendingClick := ""
    if (action != "")
      this.Run(action)
  }

  _cancelPendingClick() {
    this._pendingClick := ""
    this._setTimer(this._clickTimer, 0)
  }

  ; Leaves the message handler before the action runs.
  _runSoon(action) {
    if (action != "")
      this._setTimer(ObjBindMethod(this, "Run", action), -1)
  }

  _actionNow(gesture) {
    held := this._heldModifiers()
    return held.Length > 1 ? "" : this.ActionFor("Tray" (held.Length ? held[1] : "") gesture)
  }

  ; Windows sends no wheel messages to a tray icon. The wheel hotkeys are on only while the pointer is over the icon, so scrolling in other places never waits for them.
  _onHover(iconId) {
    this._rememberUserWindow()
    if (this._wheelHotkeys.Length)
      return
    wanted := []
    for modifier in TrayIconActions.MODIFIERS {
      for gesture in ["WheelUp", "WheelDown"] {
        if (this.ActionFor("Tray" modifier gesture) != "")
          wanted.Push(["Tray" modifier gesture, TrayIconActions.HOTKEY_PREFIXES[modifier] gesture])
      }
    }
    if (!wanted.Length)
      return
    this._iconRect := this._readIconRect(iconId)
    if (!this._isPointerOverIcon())
      return
    for entry in wanted {
      try {
        this._setWheelHotkey(entry[2], ObjBindMethod(this, "_onWheel", entry[1]))
        this._wheelHotkeys.Push(entry[2])
      } catch Error as hotkeyError
        this.App.outputDebugLine(AKApp.LOG_ERROR, "Tray wheel hotkey " entry[2] " failed: " hotkeyError.Message, Map("source", "tray"))
    }
    this._setTimer(this._hoverTimer, TrayIconActions.HOVER_CHECK_MS)
  }

  _checkHover() {
    if (this._isPointerOverIcon())
      return
    this._setTimer(this._hoverTimer, 0)
    for hotkeyName in this._wheelHotkeys
      try this._setWheelHotkey(hotkeyName, "Off")
    this._wheelHotkeys := []
  }

  _onWheel(key, *) {
    if (A_TickCount - this._lastWheelAt < TrayIconActions.WHEEL_THROTTLE_MS)
      return
    this._lastWheelAt := A_TickCount
    action := this.ActionFor(key)
    if (action != "")
      this.Run(action)
  }

  _isPointerOverIcon() {
    if (!IsObject(this._iconRect))
      return false
    point := this._readPointer()
    return point.x >= this._iconRect.left && point.x < this._iconRect.right && point.y >= this._iconRect.top && point.y < this._iconRect.bottom
  }

  ; --- Windows calls ---

  _setTimer(callback, period) => SetTimer(callback, period)

  _activeWindow() => DllCall("GetForegroundWindow", "Ptr")

  _classOf(hwnd) {
    try return WinGetClass("ahk_id " hwnd)
    return ""
  }

  _isShown(hwnd) => DllCall("IsWindowVisible", "Ptr", hwnd) && !DllCall("IsIconic", "Ptr", hwnd)

  _activateWindow(hwnd) {
    try WinActivate("ahk_id " hwnd)
  }

  _doubleClickMs() => DllCall("GetDoubleClickTime", "UInt")

  _heldModifiers() {
    held := []
    for modifier in ["Ctrl", "Shift", "Alt"] {
      if (GetKeyState(modifier))
        held.Push(modifier)
    }
    if (GetKeyState("LWin") || GetKeyState("RWin"))
      held.Push("Win")
    return held
  }

  _setWheelHotkey(name, callback) {
    HotIf(this._wheelCondition)
    try {
      if (callback = "Off")
        Hotkey(name, "Off")
      else
        Hotkey(name, callback, "On")
    } finally HotIf()
  }

  ; The icon rectangle and the pointer are read in real pixels (per-monitor DPI), so they match on every monitor.
  _inRealPixels(readFn) {
    previous := DllCall("SetThreadDpiAwarenessContext", "Ptr", -4, "Ptr")
    try return readFn()
    finally DllCall("SetThreadDpiAwarenessContext", "Ptr", previous, "Ptr")
  }

  _readPointer() => this._inRealPixels(() => TrayIconActions._cursorPos())

  static _cursorPos() {
    point := Buffer(8, 0)
    DllCall("GetCursorPos", "Ptr", point)
    return {x: NumGet(point, 0, "Int"), y: NumGet(point, 4, "Int")}
  }

  _readIconRect(iconId) => this._inRealPixels(() => TrayIconActions._notifyIconRect(iconId))

  static _notifyIconRect(iconId) {
    identifier := Buffer(16 + 3 * A_PtrSize, 0) ; NOTIFYICONIDENTIFIER: size, window, icon ID, GUID
    NumPut("UInt", identifier.Size, identifier, 0)
    NumPut("Ptr", A_ScriptHwnd, identifier, A_PtrSize)
    NumPut("UInt", iconId, identifier, 2 * A_PtrSize)
    rect := Buffer(16, 0)
    if (DllCall("shell32\Shell_NotifyIconGetRect", "Ptr", identifier, "Ptr", rect, "Int") != 0)
      return 0
    return {left: NumGet(rect, 0, "Int"), top: NumGet(rect, 4, "Int"), right: NumGet(rect, 8, "Int"), bottom: NumGet(rect, 12, "Int")}
  }
}
