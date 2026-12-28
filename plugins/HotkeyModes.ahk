#Include HotkeyModes\HotkeyModeTable.ahk
#Include HotkeyModes\HotkeyModeMenu.ahk

; Hotkey modes (leader key menus): EnterHotkeyMode(Windows) starts a mode of [HOTKEY_MODES]. A menu shows the keys of the mode; a key runs
; its action and ends the mode, opens a next level, or ends the mode. The rules of the table are in HotkeyModeTable.ahk.
; Safety: the mode is one InputHook. It ends after an action, Escape, another key, a click, another active window, the timeout, 60 s without
; a key, suspend and exit, and on any error. Modifier keys always reach the programs, so no key stays down; a key that went down before the
; mode (the F1 of Alt+F1) goes up as usual. The other hotkeys of the app are off while the mode is on: AKApp gives their keys to the mode.
class HotkeyModes extends AKPlugin {
  static WATCH_MS := 50
  static MODIFIERS := ["LCtrl", "RCtrl", "LAlt", "RAlt", "LShift", "RShift", "LWin", "RWin"]
  static MOUSE_BUTTONS := ["LButton", "RButton", "MButton", "XButton1", "XButton2"]
  ; A hotkey of the app that comes this soon after the end of a mode, with the key that ended it, is the same press.
  static SAME_PRESS_MS := 150

  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "HotkeyModes",
        "title", "Hotkey Modes",
        "description", "A hotkey opens a menu of keys: press one key to run its action. Escape or another key closes it",
        "category", "Input Management"
      ),
      "page", Map(
        "description", "Menus of keys that a hotkey opens, such as Alt+F1 and then E",
        "icon", "icons10-keyboard"
      ),
      "config", [],
      "actions", [Map("action", "EnterHotkeyMode", "label", "Open a hotkey mode", "description", "Show the menu of a hotkey mode. A key of the mode runs its action; Escape or another key closes it", "params", [Map("name", "mode", "label", "Mode", "description", "The name of the mode in [HOTKEY_MODES], for example Windows", "type", "string")])],
      "hooks", []
    )
  }

  _processPluginConfig() {
    ; The modes are the section [HOTKEY_MODES]; SaveModesJson writes it.
  }

  _init() {
    this._run := 0
    this._hook := 0
    this._menu := 0
    this._down := Map()
    this._lastKeyAt := 0
    this._startedAt := 0
    this._activeWindow := 0
    this._mouseAtStart := Map()
    this._ended := Map("code", 0, "at", 0)
    this._watchFn := ObjBindMethod(this, "_watch")
    this._showFn := ObjBindMethod(this, "_showMenu")
    this._table := HotkeyModeTable([], (*) => [])
    OnExit(ObjBindMethod(this, "_onExit"))
  }

  OnPluginsReady() {
    this._readTable()
    this.App.HotkeyModeFilter := ObjBindMethod(this, "_hotkeyDuringMode")
    ; The menu window loads now, so the first mode shows it at once.
    if this._table.Levels.Length
      this._prewarm()
  }

  BeforeAppSuspend() => this.Leave("suspend")

  ; --- Table ---

  _readTable() {
    section := this.App.Config.Has(HotkeyModeTable.SECTION) ? this.App.Config[HotkeyModeTable.SECTION] : 0
    this._table := HotkeyModeTable(HotkeyModeTable.EntriesOf(section), ObjBindMethod(this, "_actionProblems"))
    for problem in this._table.Problems
      this.outputDebugLine(AKBase.LOG_WARNING, "[HOTKEY_MODES] " problem, Map("source", "HotkeyModes", "settingRef", Map("page", "plugin-HotkeyModes")))
  }

  _actionProblems(actionText) {
    problems := []
    try {
      for problem in this.App.GetActionProblems(actionText)
        problems.Push(problem["message"])
    }
    return problems
  }

  ; --- Settings page ---

  GetModesJson() => jsongo.Stringify(this._pageState(this._table))

  ; payload: JSON {modes: [...]}. Saves only when every line is valid. The section is written as a whole.
  SaveModesJson(payload) {
    result := HotkeyModeTable.LinesOfPage(payload, ObjBindMethod(this, "_actionProblems"))
    if result.Has("error")
      return jsongo.Stringify(Map("ok", false, "error", result["error"]))
    if result["problems"].Length
      return jsongo.Stringify(Map("ok", false, "error", "Nothing was saved. " result["problems"][1], "problems", result["problems"]))
    section := Map()
    for line in result["lines"]
      section[line[1]] := line[2]
    this.Leave("reload")
    this.App.Config[HotkeyModeTable.SECTION] := section
    this.App.Config.Save()
    this._readTable()
    if (this._table.Levels.Length && !this._menu)
      this._prewarm()
    return jsongo.Stringify(this._pageState(this._table))
  }

  _pageState(table) => Map("ok", true, "modes", table.PageList(), "problems", table.Problems)

  ; --- Action ---

  ; Starts a mode. The same mode again while it is on ends it.
  EnterHotkeyMode(mode) {
    if this._run {
      this.Leave("again")
      return false
    }
    try {
      run := HotkeyModeRun(this._table, Trim(mode), this._heldModifiers())
    } catch Error as failure {
      this.ShowInfo(failure.Message, "Hotkey mode", 4000, "warning")
      return false
    }
    try {
      this._run := run
      this._down := Map()
      this._startedAt := this._lastKeyAt := A_TickCount
      this._activeWindow := this._activeId()
      this._mouseAtStart := Map()
      for button in HotkeyModes.MOUSE_BUTTONS
        if this._isPhysicallyDown(button)
          this._mouseAtStart[button] := true
      this._startHook()
      this._setWatch(true)
      this._scheduleMenu()
    } catch Error as failure {
      this.Leave("error")
      this.outputDebugLine(AKBase.LOG_ERROR, "Hotkey mode could not start: " failure.Message, Map("source", "HotkeyModes"))
      return false
    }
    return true
  }

  IsOn => !!this._run

  ; Ends the mode. reason: done, escape, other, passed, click, window, timeout, watchdog, suspend, reload, again, error, exit.
  Leave(reason := "ended") {
    if !this._run
      return false
    this._run := 0
    this._setWatch(false)
    SetTimer(this._showFn, 0)
    try this._stopHook()
    if this._menu
      try this._menu.Hide()
    if (reason = "watchdog")
      this.outputDebugLine(AKBase.LOG_INFO, "A hotkey mode got no key for 60 seconds and ended", Map("source", "HotkeyModes"))
    return true
  }

  ; --- Keys ---

  ; The InputHook and AKApp give each press here. code is the virtual key code.
  OnKeyDown(code) {
    if !this._run
      return
    try {
      if HotkeyModeTable.IsModifierCode(code) {
        this._refreshMenu()
        return
      }
      if this._down.Has(code)
        return
      this._down[code] := true
      this._lastKeyAt := A_TickCount
      step := this._run.Press(code, this._run.Counted(this._heldModifiers()))
      if (step["kind"] != "passed")
        this._maskMenuKey()
      switch step["kind"] {
        case "level":
          this._scheduleMenu()
        case "run":
          this._endWith(code, "done")
          action := step["action"]
          ; The action runs in its own thread after the hook is gone, so it can send keys.
          this._later(() => this.App.RunAction(action))
        case "passed":
          this._endWith(code, "passed")
          this._send("{Blind}{vk" Format("{:02X}", code) " down}")
        default:
          this._endWith(code, step["kind"])
      }
    } catch Error as failure {
      this.Leave("error")
      this.outputDebugLine(AKBase.LOG_ERROR, "Hotkey mode ended after an error: " failure.Message, Map("source", "HotkeyModes"))
    }
  }

  OnKeyUp(code) {
    if !this._run
      return
    if this._down.Has(code)
      this._down.Delete(code)
    if HotkeyModeTable.IsModifierCode(code) {
      for name in HotkeyModes.MODIFIERS
        if (GetKeyVK(name) = code)
          this._run.Released(name)
      this._refreshMenu()
    }
  }

  _endWith(code, reason) {
    this._ended := Map("code", code, "at", A_TickCount)
    this.Leave(reason)
  }

  ; AKApp asks here before it runs a hotkey. True: the hotkey does nothing, because its key belongs to the mode.
  _hotkeyDuringMode(hotkeyName) {
    code := this._codeOfHotkey(hotkeyName)
    if !this._run
      return code && code = this._ended["code"] && A_TickCount - this._ended["at"] < HotkeyModes.SAME_PRESS_MS
    if RegExMatch(hotkeyName, "i) up$")
      return true
    if code
      this.OnKeyDown(code)
    return true
  }

  _codeOfHotkey(hotkeyName) {
    name := RegExReplace(hotkeyName, "i) up$")
    if InStr(name, " & ")
      name := Trim(StrSplit(name, "&")[2])
    name := RegExReplace(name, "^[~*$<>^!+#]+(?=.)")
    return HotkeyModeTable.CodeOf(name)
  }

  _heldModifiers() {
    held := []
    for name in HotkeyModes.MODIFIERS
      if this._isDown(name)
        held.Push(name)
    return held
  }

  ; Alt or Win is down and the program did not see the key: a key without meaning, so their release opens no menu.
  _maskMenuKey() {
    if (this._isDown("LAlt") || this._isDown("RAlt") || this._isDown("LWin") || this._isDown("RWin"))
      this._send("{Blind}{vkE8}")
  }

  ; Clicks, another window, the timeout and the watchdog end the mode.
  _watch() {
    if !this._run
      return this._setWatch(false)
    for button in HotkeyModes.MOUSE_BUTTONS {
      down := this._isPhysicallyDown(button)
      if (down && !this._mouseAtStart.Has(button))
        return this.Leave("click")
      if (!down && this._mouseAtStart.Has(button))
        this._mouseAtStart.Delete(button)
    }
    active := this._activeId()
    if (active && this._activeWindow && active != this._activeWindow && !(this._menu && this._menu.Hwnd = active))
      return this.Leave("window")
    idle := A_TickCount - this._lastKeyAt
    timeout := this._run.Level["timeout"]
    if (timeout > 0 && idle >= timeout)
      return this.Leave("timeout")
    if (idle >= HotkeyModeTable.WATCHDOG_MS)
      return this.Leave("watchdog")
  }

  ; --- Menu ---

  _scheduleMenu() {
    show := this._run.Level["show"]
    if (show = "never") {
      if this._menu
        try this._menu.Hide()
      return
    }
    delay := IsInteger(show) ? show : 0
    if (delay > 0 && !(this._menu && this._menu.IsShown)) {
      SetTimer(this._showFn, -delay)
      return
    }
    this._showMenu()
  }

  _refreshMenu() {
    if (this._menu && this._menu.IsShown)
      this._showMenu()
  }

  _showMenu() {
    if !this._run
      return
    try {
      if !this._menu
        this._prewarm()
      held := this._heldModifiers()
      state := this._run.MenuState(this._run.Counted(held), held, ObjBindMethod(this, "_labelOf"))
      this._menu.ShowState(state, this._activeId())
    } catch Error as failure {
      ; The keys work without the menu.
      this.outputDebugLine(AKBase.LOG_WARNING, "The menu of a hotkey mode could not show: " failure.Message, Map("source", "HotkeyModes"))
    }
  }

  _labelOf(actionName) {
    label := actionName, group := ""
    try label := this.App._actionRegistry[actionName]["label"]
    try group := this.App.AvailableActions[actionName]["className"]
    return Map("label", label, "group", group)
  }

  _prewarm() {
    try this._menu := this._createMenu()
    catch Error as failure
      this.outputDebugLine(AKBase.LOG_WARNING, "The menu window of hotkey modes could not load: " failure.Message, Map("source", "HotkeyModes"))
  }

  ; --- OS calls, one place each, so tests can replace them ---

  _createMenu() => HotkeyModeMenu(this.App)

  _startHook() {
    hook := InputHook("L0 I1")
    hook.VisibleText := false
    hook.VisibleNonText := false
    hook.KeyOpt("{All}", "N")
    for name in HotkeyModes.MODIFIERS
      hook.KeyOpt("{" name "}", "V N")
    hook.OnKeyDown := (hook, code, *) => this.OnKeyDown(code)
    hook.OnKeyUp := (hook, code, *) => this.OnKeyUp(code)
    hook.Start()
    this._hook := hook
  }

  _stopHook() {
    hook := this._hook
    this._hook := 0
    if hook
      hook.Stop()
  }

  _later(callback) => SetTimer(callback, -1)

  _send(keys) => SendInput(keys)

  _setWatch(on) => SetTimer(this._watchFn, on ? HotkeyModes.WATCH_MS : 0)

  _isDown(name) => GetKeyState(name)

  _isPhysicallyDown(name) => GetKeyState(name, "P")

  _activeId() {
    try return WinExist("A")
    return 0
  }

  _onExit(*) {
    this.Leave("exit")
  }
}
