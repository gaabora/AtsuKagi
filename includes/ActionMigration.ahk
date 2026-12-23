#Include ActionFormat.ahk
#Include ..\lib\AtomicFile.ahk
#Include ..\lib\jsongo.ahk

; Saved actions with an old "Hovered" name get the new form: MinimizeHoveredWindow becomes MinimizeWindow(window=cursor).
; It runs at each start before plugins read their files, and changes a file only when an old name is in it. Each file is copied to settings-backups first.
class ActionMigration {
  static BACKUP_FOLDER := "settings-backups"
  ; Old name: the new action, then the defaults of the values before the window. "" is a value without a default.
  static HOVERED_ACTIONS := Map(
    "ShowHoveredWindowInfo", ["ShowWindowInfo"],
    "MinimizeHoveredWindow", ["MinimizeWindow"],
    "CloseHoveredWindow", ["CloseWindow"],
    "ToggleHoveredWindowMaximized", ["ToggleWindowMaximized"],
    "ToggleHoveredWindowOnTop", ["ToggleWindowOnTop", -1],
    "ToggleHoveredWindowFullScreen", ["ToggleWindowFullScreen"],
    "ToggleHoveredWindowFrame", ["ToggleWindowFrame"],
    "ToggleHoveredWindowTransparency", ["ToggleWindowTransparency", -1],
    "IncreaseHoveredWindowTransparency", ["IncreaseWindowTransparency", 32],
    "DecreaseHoveredWindowTransparency", ["DecreaseWindowTransparency", 32],
    "MoveHoveredWindowToDesktop", ["MoveWindowToDesktop", ""],
    "MoveHoveredWindowToPrevDesktop", ["MoveWindowToPrevDesktop"],
    "MoveHoveredWindowToNextDesktop", ["MoveWindowToNextDesktop"],
    "GoWithHoveredWindowToDesktop", ["GoWithWindowToDesktop", ""],
    "GoWithHoveredWindowToPrevDesktop", ["GoWithWindowToPrevDesktop"],
    "GoWithHoveredWindowToNextDesktop", ["GoWithWindowToNextDesktop"]
  )
  ; Actions that run other actions, and the names of these values. "" is a value that is not an action. Plugins are not loaded yet when this runs.
  static NESTED_ACTIONS := Map(
    "IfThenElse", ["IfActionString", "ThenActionString", "ElseActionString"],
    "SkipIfBlocklisted", ["", "actionString", "fallbackAction"],
    "EnterGestureMode", ["", "", "runIfNoMove"]
  )

  ; config is the loaded IniFile of configPath. log(isError, message) writes to Logs.
  static Run(config, configPath, log) {
    SplitPath(configPath, , &folder)
    if (folder = "")
      folder := A_ScriptDir
    this._runStep(log, configPath, () => this.MigrateConfig(config, configPath, log))
    for fileName, convert in Map("automations.json", "ConvertAutomations", "device-input-bindings.json", "ConvertDeviceBindings") {
      path := folder "\" fileName
      if (FileExist(path))
        this._runStep(log, path, ObjBindMethod(this, "MigrateFile", path, ObjBindMethod(this, convert), log))
    }
  }

  static _runStep(log, path, step) {
    try step()
    catch Error as stepError
      log(true, "Old action names were not converted in " path ". The file stays as it is: " stepError.Message)
  }

  ; Hotkeys, and the clicks and wheel of the tray icon.
  static MigrateConfig(config, configPath, log) {
    changes := []
    for sectionName in ["HOTKEYS", "GENERAL"] {
      if (!config.Has(sectionName))
        continue
      for key, value in config[sectionName] {
        if (sectionName = "GENERAL" && !TrayIconActions.IsKey(key))
          continue
        converted := this.ConvertText("" value)
        if (converted != "" value)
          changes.Push([sectionName, key, converted])
      }
    }
    if (!changes.Length)
      return 0
    backupPath := this._backup(configPath)
    for change in changes
      config[change[1]][change[2]] := change[3]
    config.Save()
    log(false, "Converted " changes.Length " old action(s) in " configPath ". The old file is " backupPath)
    return changes.Length
  }

  static MigrateFile(path, convert, log) {
    text := FileRead(path, "UTF-8")
    converted := convert(text)
    if (converted == text)
      return false
    backupPath := this._backup(path)
    AtomicFile.WriteText(path, converted, "UTF-8-RAW")
    log(false, "Converted old action names in " path ". The old file is " backupPath)
    return true
  }

  static _backup(path) {
    SplitPath(path, &fileName, &folder)
    backupFolder := (folder = "" ? A_ScriptDir : folder) "\" this.BACKUP_FOLDER
    DirCreate(backupFolder)
    backupPath := backupFolder "\" fileName "." FormatTime(, "yyyyMMdd-HHmmss") ".bak"
    FileCopy(path, backupPath)
    return backupPath
  }

  ; Only the action texts change, so numbers, true and false of the other settings stay exactly as they are.
  static ConvertAutomations(text) {
    root := jsongo.Parse(text)
    if (!(root is Map) || !(root.Get("automations", 0) is Array))
      throw Error("It has no automations list")
    result := ""
    position := 1
    while (found := RegExMatch(text, '("action"\s*:\s*)("(?:[^"\\]|\\.)*+")', &match, position)) {
      actionText := jsongo.Parse("[" match[2] "]")[1]
      converted := this.ConvertText(actionText)
      result .= SubStr(text, position, found - position) match[1] (converted == actionText ? match[2] : SubStr(jsongo.Stringify([converted]), 2, -1))
      position := found + match.Len
    }
    result .= SubStr(text, position)
    jsongo.Parse(result)
    return result
  }

  static ConvertDeviceBindings(text) {
    root := jsongo.Parse(text)
    if (!(root is Map))
      throw Error("It is not a device assignments file")
    records := root.Get("devices", 0) is Map ? root["devices"] : Map("", root)
    changed := false
    for path, record in records {
      if (!(record is Map) || !(record.Get("bindings", 0) is Map))
        continue
      for key, action in record["bindings"].Clone() {
        converted := action is Map ? this._convertStructured(action) : this.ConvertText("" action)
        if (IsObject(converted) ? converted != action : converted != "" action) {
          record["bindings"][key] := converted
          changed := true
        }
      }
    }
    return changed ? jsongo.Stringify(root, , 2) : text
  }

  ; Returns the same text when there is no old name in it, or when an old action has values that it never accepted.
  static ConvertText(text) {
    if (!RegExMatch(text, "s)^\s*(\w+)(?:\((.*)\))?\s*$", &call))
      return text
    name := call[1]
    values := ActionFormat.Split(call[2])
    if (this.HOVERED_ACTIONS.Has(name)) {
      target := this.HOVERED_ACTIONS[name]
      if (values.Length > target.Length - 1)
        return text
      values.Push("window=cursor")
      return target[1] "(" this._join(values) ")"
    }
    if (!this.NESTED_ACTIONS.Has(name))
      return text
    nestedNames := this.NESTED_ACTIONS[name]
    changed := false
    for idx, value in values {
      prefix := ""
      nestedText := value
      if (RegExMatch(value, "s)^(\w+)(\s*=\s*)(.*)$", &named) && this._hasName(nestedNames, named[1])) {
        prefix := named[1] named[2]
        nestedText := named[3]
      } else if (idx > nestedNames.Length || nestedNames[idx] = "")
        continue
      converted := this.ConvertText(nestedText)
      if (converted != nestedText) {
        values[idx] := prefix converted
        changed := true
      }
    }
    return changed ? name "(" this._join(values) ")" : text
  }

  ; Device assignments keep the name and the values apart: {"name": "MinimizeWindow", "params": ["cursor"]}.
  static _convertStructured(action) {
    name := action.Get("name", "")
    values := action.Get("params", 0)
    if (!(values is Array))
      return action
    if (this.HOVERED_ACTIONS.Has(name)) {
      target := this.HOVERED_ACTIONS[name]
      if (values.Length > target.Length - 1)
        return action
      values := values.Clone()
      while (values.Length < target.Length - 1) {
        if (target[values.Length + 2] = "")
          return action
        values.Push(target[values.Length + 2])
      }
      values.Push("cursor")
      return Map("name", target[1], "params", values)
    }
    if (!this.NESTED_ACTIONS.Has(name))
      return action
    changed := false
    values := values.Clone()
    for idx, value in values {
      if (idx > this.NESTED_ACTIONS[name].Length || this.NESTED_ACTIONS[name][idx] = "" || IsObject(value))
        continue
      converted := this.ConvertText("" value)
      if (converted != "" value) {
        values[idx] := converted
        changed := true
      }
    }
    return changed ? Map("name", name, "params", values) : action
  }

  static _hasName(names, name) {
    for candidate in names {
      if (candidate != "" && candidate = name)
        return true
    }
    return false
  }

  static _join(values) {
    text := ""
    for value in values
      text .= (A_Index = 1 ? "" : ", ") value
    return text
  }
}
