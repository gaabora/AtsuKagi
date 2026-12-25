#Include ..\lib\WindowLook.ahk
#Include WindowPatterns.ahk

; The Window colors page of the settings window (ui/). The colors and their rules are in lib/WindowLook.ahk (WindowColors): this class only
; lists the programs and passes a change on, so the dock and the stash handles get it at once through WindowColors.Listeners.
; A row is a program (lowercase process name) that has a saved color or an open window now.
class WindowColorSettings {
  static ICON_SIZE := 32

  ; windows: WindowReader or a test fake with OpenWindows() -> Array of {program, title, hwnd}. colors: WindowColors. icons: WindowIcons.
  __New(windows:=WindowReader, colors:=WindowColors, icons:=WindowIcons) {
    this.windows := windows
    this.colors := colors
    this.icons := icons
    this._iconUrls := Map()   ; program -> PNG data address, kept while the app runs
  }

  ; Array of Map: program, title, hasWindow, canPick (a window that is not minimized), source ("auto", "own", "picked"), color "#RRGGBB" ("" when
  ; it is not known: auto without a window) and icon (a data address, "" without a window). WindowColors keeps the auto color of a program, and this
  ; class keeps its icon, so only the first read of a program is slow.
  List() {
    rows := Map(), order := []
    for item in this.windows.OpenWindows() {
      program := StrLower(item.program)
      if (program = "" || !item.HasOwnProp("hwnd") || !item.hwnd)
        continue
      if (!rows.Has(program)) {
        rows[program] := {title: item.title, hwnd: item.hwnd, canPick: false}
        order.Push(program)
      }
      rows[program].canPick := rows[program].canPick || !DllCall("IsIconic", "Ptr", item.hwnd)
    }
    saved := Map()
    for program, rule in this.colors.Saved() {
      saved[StrLower(program)] := rule
      if (!rows.Has(StrLower(program))) {
        rows[StrLower(program)] := {title: "", hwnd: 0, canPick: false}
        order.Push(StrLower(program))
      }
    }
    list := []
    for program in order {
      row := rows[program]
      rule := saved.Get(program, 0)
      color := rule ? rule.Color : row.hwnd ? this.colors.Of(row.hwnd) : ""
      list.Push(Map("program", program, "title", row.title, "hasWindow", !!row.hwnd, "canPick", row.canPick, "source", rule ? rule.Source : "auto", "color", color = "" ? "" : Format("#{:06X}", color & 0xFFFFFF), "icon", row.hwnd ? this._iconOf(program, row.hwnd) : ""))
    }
    return list
  }

  ; color: "auto", "#RRGGBB" or "RRGGBB". The program needs no open window.
  Set(program, color) {
    program := WindowColorSettings._program(program)
    this.colors.SetProgram(program, color = "auto" ? "auto" : WindowColorSettings._color(color), "own")
  }

  ; Opens the picture of a window of the program (WindowColors.Pick). A click there saves the color as picked; the page hears it from the listener.
  Pick(program) {
    program := WindowColorSettings._program(program)
    windowHwnd := this._windowOf(program, true)
    if (!windowHwnd)
      throw ValueError(this._windowOf(program, false) ? "The windows of " program " are minimized. Restore one to pick a color from it." : "No window of " program " is open.")
    this.colors.Pick(windowHwnd, color => this.colors.SetProgram(program, color, "picked"))
  }

  ; --- The host calls of the settings page: JSON text with ok and error ---
  ListJson() {
    try return jsongo.Stringify(Map("ok", true, "programs", this.List()))
    catch Error as readError
      return jsongo.Stringify(Map("ok", false, "error", "The window colors could not be read: " readError.Message))
  }

  SetJson(program, color) {
    try {
      this.Set(program, color)
      return jsongo.Stringify(Map("ok", true))
    } catch Error as setError
      return jsongo.Stringify(Map("ok", false, "error", setError.Message))
  }

  PickJson(program) {
    try {
      this.Pick(program)
      return jsongo.Stringify(Map("ok", true))
    } catch Error as pickError
      return jsongo.Stringify(Map("ok", false, "error", pickError.Message))
  }

  _iconOf(program, windowHwnd) {
    if (!this._iconUrls.Has(program)) {
      try this._iconUrls[program] := this.icons.Url(this.icons.Of(windowHwnd, true), WindowColorSettings.ICON_SIZE)
      catch
        return ""
    }
    return this._iconUrls[program]
  }

  ; The front window of the program; with notMinimized only one that is not minimized.
  _windowOf(program, notMinimized) {
    for item in this.windows.OpenWindows() {
      if (item.HasOwnProp("hwnd") && item.hwnd && StrLower(item.program) = program && (!notMinimized || !DllCall("IsIconic", "Ptr", item.hwnd)))
        return item.hwnd
    }
    return 0
  }

  ; A process name as the key of window-colors.ini: no path, no "=" and no line break.
  static _program(program) {
    program := StrLower(Trim("" program))
    if (program = "" || StrLen(program) > 260 || RegExMatch(program, '[\\/:*?"<>|=\x00-\x1F]'))
      throw ValueError('Cannot use the program name "' program '". Use the name of the program file, for example "code.exe".')
    return program
  }

  static _color(color) {
    text := RegExReplace(Trim("" color), "i)^(#|0x)")
    if (!RegExMatch(text, "^[0-9A-Fa-f]{6}$"))
      throw ValueError('Cannot use the color "' color '". Use #RRGGBB, for example "#3A7BD5".')
    return Integer("0x" text)
  }
}
