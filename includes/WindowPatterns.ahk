#Include ..\lib\WindowInfo.ahk

; Window patterns say which windows a list or a hotkey means:
;   exe:Program.exe    - the program of the window, the whole file name
;   class:ClassName    - the window class. A text without a prefix is a class name too
;   path:part          - a part of the full program path
;   title:part         - a part of the window title
; Upper and lower case are the same. This is the one matcher of the app: [BLOCKLISTS] and the window exclusions of hotkeys use it.
class WindowPatterns {
  ; Array of texts -> Array of {kind, text}. Empty entries are skipped.
  static Parse(entries) {
    patterns := []
    for entry in entries {
      entryText := Trim("" entry)
      kind := "class"
      if (RegExMatch(entryText, "is)^(exe|class|path|title):(.*)$", &match)) {
        kind := StrLower(match[1])
        entryText := Trim(match[2])
      }
      if (entryText != "")
        patterns.Push({kind: kind, text: entryText})
    }
    return patterns
  }

  ; The text of one [BLOCKLISTS] entry: patterns with commas between them.
  static ParseList(listText) => this.Parse(StrSplit("" listText, ","))

  ; True when one pattern fits the window. windows reads the window, see WindowReader. Each property is read at most once.
  static Matches(patterns, hwnd, windows) {
    if (!hwnd)
      return false
    known := Map()
    for pattern in patterns {
      kind := pattern.kind
      if (!known.Has(kind))
        known[kind] := kind = "exe" ? windows.Program(hwnd) : kind = "path" ? windows.Path(hwnd) : kind = "title" ? windows.Title(hwnd) : windows.ClassName(hwnd)
      value := known[kind]
      if (value = "")
        continue
      if (kind = "path" || kind = "title" ? InStr(value, pattern.text, "Locale") : StrCompare(value, pattern.text, "Locale") = 0)
        return true
    }
    return false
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
