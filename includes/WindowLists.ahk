#Include WindowPatterns.ahk

; Rules for the shared window lists of [BLOCKLISTS] that the user edits on the settings page. AKApp saves them.
class WindowLists {
  ; Lists that the code uses by name: the user can edit their windows, but not rename or delete them.
  static FIXED := Map(
    "NoMoveResize", "Used by Window Stash: it leaves these windows alone.",
    "NoCtrlCHotkey", "Used by Text Locale Manager: it sends no Ctrl+C to these windows.",
    "Global", "Used by all window actions: they change nothing in these windows."
  )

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
    for fixedName in this.FIXED {
      if (fixedName = name && !(fixedName == name))
        return "Write this name as " fixedName "."
    }
    return this.IsSavable(name) ? "" : "The config file cannot keep all letters of this name."
  }

  ; The text of a list for the config. Returns {text, problem}.
  static Write(windows) {
    listText := ""
    for entry in windows {
      if (IsObject(entry))
        return {text: "", problem: "A window list can hold only texts."}
      if (RegExMatch(entry, "[,\r\n]"))
        return {text: "", problem: "A window list cannot have a comma in its text: " entry}
      for pattern in WindowPatterns.Parse([entry])
        listText .= (listText = "" ? "" : ", ") pattern.kind ":" pattern.text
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
