class GeneralHandlers extends AKPlugin {
  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "GeneralHandlers",
        "title", "General Handlers",
        "description", "Core action utilities: conditional execution, blocklist checks, key remapping, and helper actions",
        "category", "Core"
      ),
      "config", [],
      "actions", [
        Map("action", "IfThenElse", "label", "If then else", "description", "Run ThenActionString when IfActionString is truthy; otherwise run ElseActionString", "params", [Map("name", "IfActionString", "label", "If", "description", "This action runs first. Its result chooses the next one", "type", "action", "condition", true, "rowText", "if {}"), Map("name", "ThenActionString", "label", "Then", "description", "Runs when the result is true", "type", "action", "rowText", "then {}"), Map("name", "ElseActionString", "label", "Else", "description", "Runs when the result is false or empty", "type", "action", "rowText", "else {}")], "category", "Control Flow"),
        Map("action", "SkipIfBlocklisted", "label", "Skip if blocklisted", "description", "Skip action when hovered window matches named blocklist; optionally run fallback", "params", [Map("name", "blocklistName", "label", "Blocklist", "description", "Name of a list in the [BLOCKLISTS] section of config.ini", "type", "string"), Map("name", "actionString", "label", "Action", "description", "Runs when the window is not in the list", "type", "action"), Map("name", "fallbackAction", "label", "Else", "description", "Runs when the window is in the list. Without it the window gets the original key", "type", "action", "default", "", "defaultLabel", "The original key", "rowText", "else {}")], "target", "cursor", "category", "Control Flow"),
        Map("action", "RemapKeyTo", "label", "Remap key to", "description", "Send the provided key as input", "params", [Map("name", "Hotkey", "label", "Key", "description", "A key name such as Enter, or keys in the format of the AutoHotkey Send command", "type", "key", "rowText", "sends {}")], "category", "Input"),
        Map("action", "DoNothing", "label", "Do nothing", "description", "No-op action", "params", [], "category", "Utility"),
        Map("action", "ShowInfo", "label", "Show notification", "description", "Show a styled info, success, warning, or error notification", "params", [Map("name", "text", "label", "Text", "type", "string"), Map("name", "title", "label", "Title", "type", "string", "default", ""), Map("name", "timeout", "label", "Time (ms)", "description", "How long it is shown. -1 uses the notification settings", "type", "integer", "default", -1, "defaultLabel", "From settings", "validation", Map("min", 0, "step", 100)), Map("name", "style", "label", "Style", "type", "string", "default", "info", "options", [Map("value", "info", "label", "Info"), Map("value", "success", "label", "Success"), Map("value", "warning", "label", "Warning"), Map("value", "error", "label", "Error")])], "category", "Utility"),
        Map("action", "Run", "label", "Run command", "description", "Run a command line", "params", [Map("name", "cmdLine", "label", "Command", "description", "A program, file, folder or address, with its arguments", "type", "string", "control", "path", "rowText", "{}")], "category", "Utility")
      ]
    )
  }
  
  RemapKeyTo(Hotkey) { ;;;
    if (Hotkey = "")
      return

    InputString := RegExMatch(Hotkey, '^\s*\{') ? Hotkey : "{" Hotkey "}"
    SendInput(InputString)
  }

  DoNothing() { ;;;
    return
  }

  IfThenElse(IfActionString, ThenActionString, ElseActionString) { ;;;
    conditionResult := this.RunAction(IfActionString)
    this.outputDebugLine(AKApp.LOG_DEBUG, 'IfThenElse(' IfActionString ' = ' conditionResult ', ' ThenActionString ', ' ElseActionString ')')
    if (conditionResult) {
      this.RunAction(ThenActionString)
    } else {
      this.RunAction(ElseActionString)
    }
    return
  }

  ; Skip the action if the hovered window matches a named blocklist.
  ; If blocklisted: runs fallbackAction if provided, otherwise passes through the original key.
  ; Usage in config: SkipIfBlocklisted(NoRightClickGesture, EnterGestureMode(1, 4))
  ;                  SkipIfBlocklisted(NoCtrlCHotkey, SwitchSelectedTextCase(), DoNothing())
  SkipIfBlocklisted(blocklistName, actionString, fallbackAction:="") { ;;;
    MouseGetPos(,, &hwnd)
    if (this.App.IsInBlocklist(blocklistName, hwnd)) {
      this.outputDebugLine(AKApp.LOG_DEBUG, 'SkipIfBlocklisted(' blocklistName '): BLOCKED for hwnd=' hwnd)
      if (fallbackAction != "") {
        this.RunAction(fallbackAction)
      } else {
        ; Pass through the original key
        try {
          hotkeyInfo := ExtractHotkeyInfo(A_ThisHotkey)
          if (RegExMatch(hotkeyInfo.key, "i)^(LButton|RButton|MButton|XButton1|XButton2)$")) {
            SendEvent("{Blind}{" hotkeyInfo.key " down}")
            KeyWait(hotkeyInfo.key, "U")
            SendEvent("{Blind}{" hotkeyInfo.key " up}")
          } else {
            SendInput("{Blind}{" hotkeyInfo.key "}")
          }
        }
      }
      return
    }
    this.outputDebugLine(AKApp.LOG_DEBUG, 'SkipIfBlocklisted(' blocklistName '): ALLOWED, running ' actionString)
    this.RunAction(actionString)
  }

  ShowInfo(text, title:="", timeout:=-1, style:="info") {
    this.App.ShowInfo(text, title, timeout, style)
  }

  Run(cmdLine) { ;;;
    this.outputDebugLine(AKApp.LOG_DEBUG, 'Run(' cmdLine ')')
    Run(cmdLine)
  }

  ; SetTimer, CheckIdle, 5000
  ; CheckIdle:
  ; ControlSend, , {Escape},  ahk_class TRegCheckDlg ; fuck rad studio license manager popups
  ; if (A_TimeIdlePhysical > 10000) {
  ;   If ((A_Hour>8) && (A_Hour<17)) {
  ;     Send {Shift}
  ;   }
  ;   ; WriteLog(" and ")
  ; }
}
