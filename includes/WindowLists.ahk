#Include WindowPatterns.ahk
#Include ActionFormat.ahk
#Include ..\lib\IniFile.ahk

; Rules for the shared window lists of [BLOCKLISTS] that the user edits on the settings page. AKApp saves them.
class WindowLists {
  ; Lists that the code uses by name: the user can edit their windows, but not rename or delete them.
  static FIXED := Map(
    "NoMoveResize", "Used by Window Stash: it leaves these windows alone.",
    "NoCtrlCHotkey", "Used by Text Locale Manager: it sends no Ctrl+C to these windows.",
    "Global", "Used by all window actions: they change nothing in these windows.",
    "AllWorkspaces", "Used by Workspaces: these programs are on all workspaces. They never go away and never ask in the dock."
  )

  ; OnWorkspace1 to OnWorkspace8: a new window of these programs opens on that workspace (Workspaces). The window menu of the dock and the overview makes them. Not in the default config: a list comes when it gets its first window.
  ; AutoClose and NotManaged too, also made when they get their first entry.
  static __New() {
    loop 8
      this.FIXED["OnWorkspace" A_Index] := "Used by Workspaces: a new window of these programs opens on workspace " A_Index "."
    this.FIXED["AutoClose"] := "Used by Workspaces: a window of these entries gets one normal close request when it appears. Each entry needs a program and a title or a class."
    this.FIXED["NotManaged"] := "Used by Workspaces: no workspace hides or moves these windows."
  }

  ; Windows of Windows itself that no rule closes: the sign-in, the UAC prompt, the shell and the desktop window manager.
  static SYSTEM_PROGRAMS := ["csrss.exe", "dwm.exe", "winlogon.exe", "LogonUI.exe", "consent.exe", "sihost.exe", "ShellExperienceHost.exe", "StartMenuExperienceHost.exe", "SearchHost.exe", "SearchApp.exe", "LockApp.exe", "explorer.exe"]

  ; True for a program of Windows itself, in any case of letters.
  static IsSystemProgram(program) {
    for system in this.SYSTEM_PROGRAMS {
      if (system = program)
        return true
    }
    return false
  }

  ; Why an entry of AutoClose cannot close windows, or "". It needs the program (not one of Windows itself) and also a title or a class, so it cannot close every window of a program by mistake.
  static CloseProblem(pattern) {
    if (pattern.HasOwnProp("problem"))
      return pattern.problem
    hasProgram := false, hasMore := false
    for part in pattern.kind = "all" ? pattern.parts : [pattern] {
      if (part.kind = "exe")
        hasProgram := !this.IsSystemProgram(part.text)
      else if (part.kind != "path")
        hasMore := true
    }
    return hasProgram && hasMore ? "" : "A rule that closes windows needs a program (not a window of Windows itself) and also a title or a class, for example exe:tool.exe +title:Update: " WindowPatterns.Text(pattern)
  }

  ; Lists of the windows of Windows itself. They come with the app and are not in the config: the user cannot change, rename or delete them, and an update can change them.
  ; These windows are on all workspaces, and a program cannot move or resize them well. Code, hotkeys and actions use them by name, as the lists of [BLOCKLISTS].
  static BUILT_IN := Map(
    "Desktop", "class:Progman, class:WorkerW",
    ; The taskbars of all monitors and the previews of their buttons.
    "Taskbar", "class:Shell_TrayWnd, class:Shell_SecondaryTrayWnd, class:TaskListThumbnailWnd",
    ; The window of the hidden tray icons, Windows 10 and Windows 11. The visible icons are in the taskbar.
    "Tray", "class:NotifyIconOverflowWindow, class:TopLevelWindowForOverflowXamlIsland",
    ; The classic start menu, and the new start menu and search.
    "StartMenu", "class:DV2ControlHost, class:Windows.UI.Core.CoreWindow",
    ; Alt+Tab of Windows 10, Windows 11 and the old one. Before and after it, an empty ForegroundStaging window has the focus for a moment.
    "AltTab", "class:MultitaskingViewFrame, class:XamlExplorerHostIslandWindow, class:TaskSwitcherWnd, class:ForegroundStaging")
  static _builtInPatterns := Map()

  ; True when the window fits one of these built-in lists, or one of all of them for "". windows reads the window, see WindowReader.
  static FitsBuiltIn(hwnd, listNames := "", windows := WindowReader) {
    for listName in IsObject(listNames) ? listNames : [this.BUILT_IN*] {
      if (!this._builtInPatterns.Has(listName))
        this._builtInPatterns[listName] := WindowPatterns.ParseList(this.BUILT_IN[listName])
      if (WindowPatterns.Matches(this._builtInPatterns[listName], hwnd, windows))
        return true
    }
    return false
  }

  ; Why a list cannot have this name, or "". names are the names of the other lists.
  static NameProblem(name, names) {
    if (name = "")
      return "Type a name for the list."
    if (StrLen(name) > 60 || !RegExMatch(name, "^[\p{L}\p{N}_][\p{L}\p{N}_ .\-]*$"))
      return "A list name can have letters, digits, spaces, dots, - and _, up to 60 characters."
    ; IniFile makes a property for each name, so a name of its own methods would break the section.
    if (SubStr(name, 1, 2) = "__" || HasProp(IniFile.IniSection.Prototype, name))
      return "This name is reserved. Choose another name."
    for known in names {
      if (StrCompare(known, name, "Locale") = 0)
        return "There is already a list with the name " known "."
    }
    for builtInName in this.BUILT_IN {
      if (builtInName = name)
        return "A built-in list has this name. Choose another name."
    }
    for fixedName in this.FIXED {
      if (fixedName = name && !(fixedName == name))
        return "Write this name as " fixedName "."
    }
    return this.IsSavable(name) ? "" : "The config file cannot keep all letters of this name."
  }

  ; The text of a list for the config. Returns {text, problem}. listName AutoClose checks each entry with CloseProblem.
  static Write(windows, listName:="") {
    listText := ""
    for entry in windows {
      if (IsObject(entry))
        return {text: "", problem: "A window list can hold only texts."}
      if (RegExMatch(entry, "[,\r\n]"))
        return {text: "", problem: "A window list cannot have a comma in its text: " entry}
      for pattern in WindowPatterns.Parse([entry]) {
        if (pattern.HasOwnProp("problem"))
          return {text: "", problem: pattern.problem}
        if (listName = "AutoClose" && (problem := this.CloseProblem(pattern)) != "")
          return {text: "", problem: problem}
        listText .= (listText = "" ? "" : ", ") WindowPatterns.Text(pattern)
      }
    }
    return this.IsSavable(listText) ? {text: listText, problem: ""} : {text: "", problem: "The config file cannot keep all letters of these windows. Use another part of the title or path."}
  }

  ; The config file is in the code page of Windows, which does not have every letter.
  static IsSavable(text) {
    encoded := Buffer(StrPut(text, "CP0"))
    StrPut(text, encoded, "CP0")
    return StrGet(encoded, "CP0") == text
  }

  ; Gives a list another name in an action text, also in nested actions. definitionOf(actionName) returns the action description or 0. A text that cannot be read stays.
  static RenameInAction(actionText, oldName, newName, definitionOf) {
    call := ActionFormat.ParseCall(actionText)
    definition := definitionOf(call.name)
    if (!(definition is Map))
      return actionText
    bound := ActionFormat.Bind(call.arguments, definition)
    changed := false
    for idx, param in bound.problems.Length ? [] : ActionFormat.Params(definition) || [] {
      if (idx > bound.values.Length || !bound.values.Has(idx))
        continue
      value := "" bound.values[idx]
      next := param["name"] = "blocklistName" ? (value == oldName ? newName : value) : param.Get("type", "string") = "action" ? this.RenameInAction(value, oldName, newName, definitionOf) : value
      if (next == value)
        continue
      bound.values[idx] := next
      changed := true
    }
    return changed ? ActionFormat.Write(definition, bound.values) : actionText
  }
}
