; Window rules that act when a window appears, and the windows that appeared lately, for a new rule.
; The rules are the window lists of [BLOCKLISTS] (WindowPatterns): AutoClose closes a window, NotManaged keeps it out of the workspaces. The lists OnWorkspace1 to 8 are in Workspaces.ahk.
; A window that is shown for a moment is still in Recent: the last 50 top windows, in memory only, never on disk.
class WorkspaceRules {
  static RECENT := 50
  ; A rule that closes windows needs the program and also a title or a class, so it cannot close every window of a program by mistake.
  static CLOSE_LIST := "AutoClose"
  static IGNORE_LIST := "NotManaged"
  ; Short-lived windows that are no window of the user: tooltips, menus, shadows, drag images.
  static SKIPPED_CLASSES := Map("tooltips_class32", 1, "#32768", 1, "SysShadow", 1, "SysDragImage", 1, "IME", 1, "MSCTFIME UI", 1, "ForegroundStaging", 1)

  ; (listName) => the text of a window list, "" when there is none. OnClosed(entryText, program, title) after a rule closed a window. OnLog(text).
  ReadList := 0
  OnClosed := 0
  OnLog := 0

  __New() {
    this.Recent := []          ; {Hwnd, Time, Program, Class, Title}, the newest last
    this._closeText := "", this._closeRules := [], this._closed := Map(), this._closeWait := Map()
    this._ignoreText := "", this._ignoreRules := [], this._ignored := Map()
    this._ownProcess := ProcessExist()
    this._callback := CallbackCreate(ObjBindMethod(this, "_onShow"), , 7)
    this._hook := 0
  }

  Start() {
    ; EVENT_OBJECT_SHOW of other processes only (WINEVENT_SKIPOWNPROCESS). Most of them are parts of windows and return at the first check.
    if (!this._hook)
      this._hook := DllCall("SetWinEventHook", "UInt", 0x8002, "UInt", 0x8002, "Ptr", 0, "Ptr", this._callback, "UInt", 0, "UInt", 0, "UInt", 2, "Ptr")
  }

  Stop() {
    if (this._hook)
      DllCall("UnhookWinEvent", "Ptr", this._hook), this._hook := 0
  }

  ; True for a window of the list NotManaged: no workspace hides or moves it. The answer is kept for each window until the list changes.
  IsIgnored(windowHwnd) {
    this._readRules()
    if (!this._ignoreRules.Length)
      return false
    if (!this._ignored.Has(windowHwnd))
      this._ignored[windowHwnd] := WindowPatterns.Matches(this._ignoreRules, windowHwnd, WindowReader)
    return this._ignored[windowHwnd]
  }

  _onShow(hookHandle, eventId, windowHwnd, objectId, childId, *) {
    if (objectId != 0 || childId != 0 || DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", 2, "Ptr") != windowHwnd)
      return
    try {
      className := WinGetClass(windowHwnd)
      if (WorkspaceRules.SKIPPED_CLASSES.Has(className))
        return
      program := WinGetProcessName(windowHwnd), title := WinGetTitle(windowHwnd)
    } catch
      return
    this.Recent.Push({Hwnd: windowHwnd, Time: A_Now, Program: program, Class: className, Title: title})
    if (this.Recent.Length > WorkspaceRules.RECENT)
      this.Recent.RemoveAt(1)
    this._tryClose(windowHwnd, program)
  }

  ; The title of a window changed (HSHELL_REDRAW): its rule can fit now, once. The entry in Recent gets the new title.
  OnTitleChanged(windowHwnd) {
    loop this.Recent.Length {
      entry := this.Recent[this.Recent.Length - A_Index + 1]
      if (entry.Hwnd = windowHwnd) {
        try entry.Title := WinGetTitle(windowHwnd)
        break
      }
    }
    if (this._closeWait.Has(windowHwnd)) {
      this._closeWait.Delete(windowHwnd)
      try this._tryClose(windowHwnd, WinGetProcessName(windowHwnd), false)
    }
  }

  _tryClose(windowHwnd, program, canWait:=true) {
    this._readRules()
    if (!this._closeRules.Length || this._closed.Has(windowHwnd) || WindowLists.IsSystemProgram(program) || WindowLists.FitsBuiltIn(windowHwnd))
      return
    if (pattern := WindowPatterns.Best(this._closeRules, windowHwnd, WindowReader)) {
      ; Once for each window: a window that ignores WM_CLOSE stays.
      this._closed[windowHwnd] := true
      title := WindowReader.Title(windowHwnd)
      PostMessage(0x10, 0, 0, , windowHwnd)
      if (this.OnLog)
        this.OnLog.Call("Window rule " WindowPatterns.Text(pattern) " closed the window '" title "' of " program)
      if (this.OnClosed)
        this.OnClosed.Call(WindowPatterns.Text(pattern), program, title)
      return
    }
    ; The program fits a rule and the title can come later.
    if (canWait) {
      for rule in this._closeRules {
        for part in rule.parts {
          if (part.kind = "exe" && part.text = program) {
            if (this._closeWait.Count > 100)
              this._closeWait := Map()
            this._closeWait[windowHwnd] := true
            return
          }
        }
      }
    }
  }

  ; The rules again when a list changed. An entry of AutoClose without a program and a title or class is left out, with one line in the log.
  _readRules() {
    closeText := this.ReadList ? this.ReadList.Call(WorkspaceRules.CLOSE_LIST) : ""
    if (closeText != this._closeText) {
      this._closeText := closeText, this._closeRules := []
      for pattern in WindowPatterns.ParseList(closeText) {
        if ((problem := WindowLists.CloseProblem(pattern)) = "")
          this._closeRules.Push(pattern)
        else if (this.OnLog)
          this.OnLog.Call("The window list " WorkspaceRules.CLOSE_LIST " has an entry that closes nothing. " problem)
      }
    }
    ignoreText := this.ReadList ? this.ReadList.Call(WorkspaceRules.IGNORE_LIST) : ""
    if (ignoreText != this._ignoreText || this._ignored.Count > 1000)
      this._ignoreText := ignoreText, this._ignoreRules := WindowPatterns.ParseList(ignoreText), this._ignored := Map()
    if (this._closed.Count > 1000)
      this._closed := Map()
  }
}

