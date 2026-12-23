#Include WindowPatterns.ahk

; The windows where one hotkey is off. [HOTKEY_EXCLUSIONS] keeps it as JSON with the same key as in [HOTKEYS]:
;   RButton={"check":"auto","lists":["NoRightClickGesture"],"windows":["exe:reaper.exe","title:Notes"]}
; "check" is the window to look at: auto, cursor, active or either. "lists" are names from [BLOCKLISTS]. "windows" are window patterns.
class HotkeyExclusions {
  static CHECKS := ["auto", "cursor", "active", "either"]
  static MOUSE_KEY := "i)^(?:[LRM]Button|XButton[12]|Wheel(?:Up|Down|Left|Right)|vk(?:0?[12456]|9[C-F])(?:sc[0-9a-f]+)?)$"

  ; Reads the JSON text. Returns {value, problem}: value is Map("check", "lists", "windows"), or 0 when nothing is excluded or the text is wrong.
  static Read(jsonText) {
    if (Trim("" jsonText) = "")
      return {value: 0, problem: ""}
    parsed := 0
    try parsed := jsongo.Parse("" jsonText)
    if (!(parsed is Map))
      return {value: 0, problem: "the text is not a JSON object"}
    check := parsed.Get("check", "auto")
    known := false
    for name in this.CHECKS
      known := known || !IsObject(check) && name = check
    if (!known)
      return {value: 0, problem: '"check" must be auto, cursor, active or either'}
    value := Map("check", StrLower(check))
    for key in ["lists", "windows"] {
      entries := parsed.Get(key, [])
      if (!(entries is Array))
        return {value: 0, problem: '"' key '" must be a list'}
      value[key] := []
      for entry in entries {
        if (IsObject(entry))
          return {value: 0, problem: '"' key '" must hold only texts'}
        if (Trim("" entry) != "")
          value[key].Push(Trim("" entry))
      }
    }
    return {value: value["lists"].Length || value["windows"].Length ? value : 0, problem: ""}
  }

  ; The JSON text for the config, "" when nothing is excluded. Only ASCII, so the text does not depend on the encoding of the config file.
  static Write(value) {
    if (!(value is Map) || !value["lists"].Length && !value["windows"].Length)
      return ""
    parts := []
    for key in ["lists", "windows"] {
      entries := ""
      for entry in value[key]
        entries .= (entries = "" ? "" : ",") this._quote(entry)
      parts.Push('"' key '":[' entries ']')
    }
    return '{"check":"' value["check"] '",' parts[1] "," parts[2] "}"
  }

  ; The window that "auto" means: the window the action works on, else the one that fits the keys.
  ; definition is the action description and values are its values in order (ActionFormat).
  static AutoWindow(hotkeyText, definition, values) {
    if (definition is Map) {
      if (definition.Get("target", "") = "cursor")
        return "cursor"
      for idx, param in ActionFormat.Params(definition) || [] {
        if (param.Get("type", "string") != "window")
          continue
        window := idx <= values.Length && values.Has(idx) && "" values[idx] != "" ? values[idx] : param.Get("default", "active")
        if (window = "cursor" || window = "active")
          return window
      }
    }
    return this.HasMouseKey(hotkeyText) ? "cursor" : "active"
  }

  ; A mouse button or the wheel, also with modifiers or in "A & B".
  static HasMouseKey(hotkeyText) {
    for part in StrSplit("" hotkeyText, "&", " `t") {
      if (RegExMatch(RegExReplace(RegExReplace(part, "^[*~$<>^!+#]+"), "i)\s+up$"), this.MOUSE_KEY))
        return true
    }
    return false
  }

  ; A function for HotIf: false in an excluded window, so the key acts there as if there is no hotkey. windows reads the windows (WindowReader).
  ; Windows waits for it at each key press: it only reads and compares, writes no log, and after an error the hotkey works.
  static Condition(window, patterns, windows) => (*) => !HotkeyExclusions.IsOff(window, patterns, windows)

  static IsOff(window, patterns, windows) {
    try {
      hovered := window = "active" ? 0 : windows.UnderCursor()
      if (WindowPatterns.Matches(patterns, hovered, windows))
        return true
      active := window = "cursor" ? 0 : windows.Active()
      return active != hovered && WindowPatterns.Matches(patterns, active, windows)
    }
    return false
  }

  ; Both conditions must allow the key. 0 means no condition.
  static Both(first, second) {
    if (!IsObject(first) || !IsObject(second))
      return IsObject(first) ? first : second
    return (params*) => first(params*) && second(params*)
  }

  static _quote(text) {
    quoted := ""
    Loop Parse, StrReplace(StrReplace(text, "\", "\\"), '"', '\"') {
      code := Ord(A_LoopField)
      quoted .= code < 32 || code > 126 ? Format("\u{:04X}", code) : A_LoopField
    }
    return '"' quoted '"'
  }
}
