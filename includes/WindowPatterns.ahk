#Include ..\lib\WindowInfo.ahk

; Window patterns say which windows a list or a hotkey means:
;   exe:Program.exe    - the program of the window, the whole file name
;   class:ClassName    - the window class. A text without a prefix is a class name too
;   path:part          - a part of the full program path
;   title:part         - a part of the window title
;   title~:expression  - a regular expression on the title. A comma separates entries, so write \x2C for a comma in it
; Upper and lower case are the same. A space and + before another pattern join both in one entry: all of them must fit, for example "exe:bun.exe +title:Rachana". A + without a known kind and a colon after it stays text, so old entries with + or & in a title read as before.
; This is the one matcher of the app: [BLOCKLISTS], the window exclusions of hotkeys and the window rules of Workspaces use it.
class WindowPatterns {
  static KINDS := "exe|class|path|title~|title"

  ; Array of texts -> Array of {kind, text}, and for an entry of several patterns {kind: "all", text, parts}. A regular expression with an error gets problem and fits no window. Empty entries are skipped.
  static Parse(entries) {
    patterns := []
    for entry in entries {
      parts := []
      for partText in StrSplit(RegExReplace(Trim("" entry), "is)\s+\+\s*(?=(?:" this.KINDS "):)", "`n"), "`n") {
        if (part := this._parsePart(partText))
          parts.Push(part)
      }
      if (parts.Length = 1)
        patterns.Push(parts[1])
      else if (parts.Length > 1) {
        pattern := {kind: "all", parts: parts}
        pattern.text := this.Text(pattern)
        for part in parts {
          if (part.HasOwnProp("problem"))
            pattern.problem := part.problem
        }
        patterns.Push(pattern)
      }
    }
    return patterns
  }

  static _parsePart(partText) {
    partText := Trim(partText), kind := "class"
    if (RegExMatch(partText, "is)^(" this.KINDS "):(.*)$", &match))
      kind := StrLower(match[1]), partText := Trim(match[2])
    if (partText = "")
      return 0
    part := {kind: kind, text: partText}
    if (kind = "title~") {
      try RegExMatch("", "i)" partText)
      catch as err
        part.problem := "The expression " partText " has an error: " err.Message
    }
    return part
  }

  ; The text of one pattern, as the config keeps it.
  static Text(pattern) {
    if (pattern.kind != "all")
      return pattern.kind ":" pattern.text
    text := ""
    for part in pattern.parts
      text .= (text = "" ? "" : " +") part.kind ":" part.text
    return text
  }

  ; How narrow a pattern is: the number of its parts. A narrower rule wins over a wider one.
  static Narrowness(pattern) => pattern.kind = "all" ? pattern.parts.Length : 1

  ; The text of one [BLOCKLISTS] entry: patterns with commas between them.
  static ParseList(listText) => this.Parse(StrSplit("" listText, ","))

  ; True when one pattern fits the window. windows reads the window, see WindowReader. Each property is read at most once.
  static Matches(patterns, hwnd, windows) {
    if (!hwnd)
      return false
    known := Map()
    for pattern in patterns {
      if (this._fits(pattern, hwnd, windows, known))
        return true
    }
    return false
  }

  ; The first of the narrowest patterns that fit the window, or 0.
  static Best(patterns, hwnd, windows) {
    best := 0, known := Map()
    if (!hwnd)
      return 0
    for pattern in patterns {
      if ((!best || this.Narrowness(pattern) > this.Narrowness(best)) && this._fits(pattern, hwnd, windows, known))
        best := pattern
    }
    return best
  }

  static _fits(pattern, hwnd, windows, known) {
    kind := pattern.kind
    if (kind = "all") {
      for part in pattern.parts {
        if (!this._fits(part, hwnd, windows, known))
          return false
      }
      return true
    }
    if (kind = "title~" && pattern.HasOwnProp("problem"))
      return false
    read := kind = "title~" ? "title" : kind
    if (!known.Has(read))
      known[read] := read = "exe" ? windows.Program(hwnd) : read = "path" ? windows.Path(hwnd) : read = "title" ? windows.Title(hwnd) : windows.ClassName(hwnd)
    value := known[read]
    if (value = "")
      return false
    if (kind = "title~")
      return RegExMatch(value, "i)" pattern.text) > 0
    return kind = "path" || kind = "title" ? InStr(value, pattern.text, "Locale") : StrCompare(value, pattern.text, "Locale") = 0
  }

  ; One entry per program for the settings page: Map("program", "title", "pattern"). windowList is an Array of {program, title}, the front window first.
  ; Store apps share one host program, so their entry is the title.
  static Programs(windowList) {
    programs := []
    seen := Map()
    seen.CaseSense := "Off"
    for item in windowList {
      if (item.program = "" || item.title = "")
        continue
      isStoreApp := item.program = "ApplicationFrameHost.exe"
      pattern := isStoreApp ? "title:" item.title : "exe:" item.program
      if (seen.Has(pattern))
        continue
      seen[pattern] := true
      programs.Push(Map("program", isStoreApp ? item.title : item.program, "title", item.title, "pattern", pattern))
    }
    return programs
  }
}

; Reads windows of Windows. It only reads. A window that closes at this moment gives "". A pure handle finds a hidden window too: Windows gives the focus to a window before it is visible, for example the start menu.
class WindowReader {
  static Active() => WinExist("A")

  static UnderCursor() {
    hwnd := 0
    MouseGetPos(,, &hwnd)
    return hwnd ? hwnd : 0
  }

  static Program(hwnd) {
    try return WinGetProcessName(hwnd)
    return ""
  }

  static Path(hwnd) {
    try return WinGetProcessPath(hwnd)
    return ""
  }

  static ClassName(hwnd) {
    try return WinGetClass(hwnd)
    return ""
  }

  static Title(hwnd) {
    try return WinGetTitle(hwnd)
    return ""
  }

  ; Visible windows with a title, the front one first, without the windows of this app: {program, title, hwnd}.
  static OpenWindows() {
    found := []
    ownProcess := DllCall("GetCurrentProcessId", "UInt")
    for hwnd in WinGetList() {
      try {
        if (!DllCall("IsWindowVisible", "Ptr", hwnd) || WindowInfo.IsCloaked(hwnd) || WinGetPID("ahk_id " hwnd) = ownProcess || this.ClassName(hwnd) = "Progman")
          continue
        found.Push({program: this.Program(hwnd), title: this.Title(hwnd), hwnd: hwnd})
      }
    }
    return found
  }
}
