#Include ..\..\lib\jsongo.ahk

; The panel: a bar with the windows of the active workspace, groups of the other workspaces, a workspace map and a clock.
; This class is portable. The host (Windows\PanelHost.ahk) owns the window, the app bar, the menus and the native window commands.
class SyntheticWorkspacePanelRuntime {
  static COMMANDS := ["GetPanelState", "ActivatePanelWindow", "SwitchWorkspace", "OpenPanelMenu", "RunPanelCommand", "ClickTrayIcon"]
  static TOOLBAR_DISPLAYS := Map("icons", true, "text", true, "both", true)
  static TOOLBAR_ROWS := Map("", true, "top", true, "bottom", true)
  static TOOLBAR_LIMIT := 64

  ; Commands that every toolbar knows. A file can replace them by id.
  static BuiltInCommands() => Map(
    "overview", Map("id", "overview", "label", "Workspace overview", "icon", "▦", "action", "ToggleSyntheticWorkspaceOverview"),
    "settings", Map("id", "settings", "label", "Haribol settings", "icon", "⚙", "builtin", "settings"))

  static DefaultToolbar() => SyntheticWorkspacePanelRuntime.ParseToolbar("")

  ; The toolbar file has the KoMandir toolbar form (KoMandir src/toolbar-file.ts and src/file-manager/toolbar.ts): {"default": layout, "current": layout}, where a layout has "display", "items" (command ids, or groups {id, label, icon, commands, hidden}) and "appearance" (by id or "group:" id: display and row). A plain layout without "default" also works.
  ; Programs use the form of KoMandir custom commands: "commands": [{id, label, icon, tooltip, executable, arguments, workingDirectory, windowMode, iconSource}], used in items as "custom:" id. Haribol adds "action" (a Haribol action, the same text as in a hotkey) in place of "executable".
  ; An invalid entry is left out, so one typing error does not remove the whole toolbar. A file that is not JSON gives the default toolbar and an error text.
  static ParseToolbar(text, &problem:="") {
    problem := ""
    raw := Map()
    if (Trim(text) != "") {
      previousSilent := jsongo.silent_error
      try {
        jsongo.silent_error := false
        raw := jsongo.Parse(text)
      } catch Error as parseError {
        problem := "The toolbar file is not valid JSON: " parseError.Message
        raw := Map()
      } finally jsongo.silent_error := previousSilent
      if (!(raw is Map)) {
        problem := "The toolbar file must contain a JSON object"
        raw := Map()
      }
    }
    commands := SyntheticWorkspacePanelRuntime.BuiltInCommands()
    rawCommands := raw.Get("commands", [])
    if (rawCommands is Array) {
      for definition in rawCommands {
        command := SyntheticWorkspacePanelRuntime._parseCommand(definition)
        if (command is Map)
          commands[command["id"]] := command
        else if (problem = "")
          problem := "A toolbar command needs an id, a label and an executable or action"
      }
    }
    layout := raw.Get("current", 0) is Map ? raw["current"] : raw.Get("default", 0) is Map ? raw["default"] : raw
    display := layout.Get("display", "icons")
    display := Type(display) = "String" && SyntheticWorkspacePanelRuntime.TOOLBAR_DISPLAYS.Has(display) ? display : "icons"
    appearance := layout.Get("appearance", Map())
    appearance := appearance is Map ? appearance : Map()
    rawItems := layout.Get("items", ["overview", "settings"])
    items := []
    if (rawItems is Array) {
      for rawItem in rawItems {
        if (items.Length >= SyntheticWorkspacePanelRuntime.TOOLBAR_LIMIT)
          break
        if (Type(rawItem) = "String" && commands.Has(rawItem)) {
          items.Push(SyntheticWorkspacePanelRuntime._withAppearance(Map("kind", "command", "id", rawItem), appearance.Get(rawItem, 0), display))
        } else if (rawItem is Map && Type(rawItem.Get("id", 0)) = "String" && RegExMatch(rawItem["id"], "^[\w-]{1,80}$") && rawItem.Get("commands", 0) is Array) {
          if (rawItem.Get("hidden", false))
            continue
          groupCommands := []
          for commandId in rawItem["commands"] {
            if (Type(commandId) = "String" && commands.Has(commandId) && groupCommands.Length < SyntheticWorkspacePanelRuntime.TOOLBAR_LIMIT)
              groupCommands.Push(commandId)
          }
          label := SyntheticWorkspacePanelRuntime._text(rawItem.Get("label", ""), 100)
          if (groupCommands.Length && label != "")
            items.Push(SyntheticWorkspacePanelRuntime._withAppearance(Map("kind", "group", "id", rawItem["id"], "label", label, "icon", SyntheticWorkspacePanelRuntime._text(rawItem.Get("icon", ""), 260), "commands", groupCommands), appearance.Get("group:" rawItem["id"], 0), display))
        } else if (problem = "")
          problem := "The toolbar has an unknown item"
      }
    }
    return Map("display", display, "items", items, "commands", commands)
  }

  static _parseCommand(definition) {
    if (!(definition is Map) || Type(definition.Get("id", 0)) != "String" || !RegExMatch(definition["id"], "^[a-z0-9-]{1,80}$"))
      return 0
    label := SyntheticWorkspacePanelRuntime._text(definition.Get("label", ""), 100)
    action := SyntheticWorkspacePanelRuntime._text(definition.Get("action", ""), 1024)
    executable := SyntheticWorkspacePanelRuntime._text(definition.Get("executable", ""), 32767)
    if (label = "" || (action = "") = (executable = ""))
      return 0
    command := Map("id", "custom:" definition["id"], "label", label, "icon", SyntheticWorkspacePanelRuntime._text(definition.Get("icon", ""), 260), "tooltip", SyntheticWorkspacePanelRuntime._text(definition.Get("tooltip", ""), 256), "iconFile", "")
    source := definition.Get("iconSource", 0)
    if (source is Map && source.Get("kind", "") = "file" && Type(source.Get("path", 0)) = "String" && source["path"] != "")
      command["iconFile"] := source["path"] "," (source.Get("index", 0) is Integer ? source["index"] : 0)
    if (action != "") {
      command["action"] := action
      return command
    }
    arguments := definition.Get("arguments", [])
    if (!(arguments is Array))
      return 0
    command["run"] := executable
    command["arguments"] := []
    for argument in arguments {
      if (Type(argument) != "String")
        return 0
      command["arguments"].Push(argument)
    }
    command["dir"] := SyntheticWorkspacePanelRuntime._text(definition.Get("workingDirectory", ""), 32767)
    mode := definition.Get("windowMode", "normal")
    command["windowMode"] := mode = "minimized" || mode = "maximized" ? mode : "normal"
    if (source is Map && source.Get("kind", "") = "program" && command["iconFile"] = "")
      command["iconFile"] := executable
    return command
  }

  ; One argument for a Windows command line (CommandLineToArgvW rules): quotes around text with spaces or quotes; a quote and the backslashes before it get a backslash.
  static QuoteArgument(argument) {
    if (argument != "" && !RegExMatch(argument, "[\s`"]"))
      return argument
    quoted := RegExReplace(argument, "(\\*)`"", "$1$1\`"")
    quoted := RegExReplace(quoted, "(\\+)$", "$1$1")
    return "`"" quoted "`""
  }

  static _withAppearance(item, appearance, display) {
    itemDisplay := appearance is Map ? appearance.Get("display", "") : ""
    row := appearance is Map ? appearance.Get("row", "") : ""
    item["display"] := Type(itemDisplay) = "String" && SyntheticWorkspacePanelRuntime.TOOLBAR_DISPLAYS.Has(itemDisplay) ? itemDisplay : display
    item["row"] := Type(row) = "String" && SyntheticWorkspacePanelRuntime.TOOLBAR_ROWS.Has(row) ? row : ""
    return item
  }
  static _text(value, limit) => Type(value) = "String" ? SubStr(Trim(value), 1, limit) : ""
  static EDGES := Map("bottom", true, "top", true, "left", true, "right", true)
  static OTHER_MODES := Map("groups", true, "windows", true, "hidden", true)

  ; Defaults of the panel settings. The plugin reads the configured values with ParseSettings.
  static DefaultSettings() => Map("edge", "bottom", "size", 40, "monitors", "primary", "reserveSpace", true, "autoHide", false, "showTitles", true, "otherWorkspaces", "groups", "buttonWidth", 200)

  static ParseSettings(read) {
    settings := SyntheticWorkspacePanelRuntime.DefaultSettings()
    edge := StrLower(Trim("" read("PanelEdge", "bottom")))
    settings["edge"] := SyntheticWorkspacePanelRuntime.EDGES.Has(edge) ? edge : "bottom"
    settings["size"] := SyntheticWorkspacePanelRuntime._integer(read("PanelSize", 40), 24, 120, 40)
    settings["monitors"] := StrLower(Trim("" read("PanelMonitors", "primary"))) = "all" ? "all" : "primary"
    settings["reserveSpace"] := SyntheticWorkspacePanelRuntime._boolean(read("PanelReserveSpace", true))
    settings["autoHide"] := SyntheticWorkspacePanelRuntime._boolean(read("PanelAutoHide", false))
    settings["showTitles"] := SyntheticWorkspacePanelRuntime._boolean(read("PanelShowTitles", true))
    other := StrLower(Trim("" read("PanelOtherWorkspaces", "groups")))
    settings["otherWorkspaces"] := SyntheticWorkspacePanelRuntime.OTHER_MODES.Has(other) ? other : "groups"
    settings["buttonWidth"] := SyntheticWorkspacePanelRuntime._integer(read("PanelButtonWidth", 200), 80, 400, 200)
    return settings
  }

  static _integer(value, minimum, maximum, fallback) {
    value := Trim("" value)
    return RegExMatch(value, "^\d{1,4}$") ? Max(minimum, Min(maximum, Integer(value))) : fallback
  }

  static _boolean(value) => value = true || StrLower(Trim("" value)) = "true" || Trim("" value) = "1"

  __New(workspaceRuntime, host, settings:=0, toolbar:=0, commandRunner:=0) {
    this.Runtime := workspaceRuntime
    this.Host := host
    this.Settings := settings is Map ? settings : SyntheticWorkspacePanelRuntime.DefaultSettings()
    this.Toolbar := toolbar is Map ? toolbar : SyntheticWorkspacePanelRuntime.DefaultToolbar()
    ; The plugin runs a command: a Haribol action string, a program, or a built-in such as the settings window.
    this.CommandRunner := commandRunner
    ; The notification icons (PanelTray.ahk) and the platform part that draws them and sends clicks. Both are optional.
    this.Tray := 0
    this.TrayHost := 0
    this._running := false
    this._changeCallback := this._onChanged.Bind(this)
    this._waitingSwitch := 0
    this._waitingSwitchSince := 0
    this._waitingSwitchCallback := this._runWaitingSwitch.Bind(this)
    this._pushScheduled := false
    this._pushCallback := this._push.Bind(this)
    this._revision := 0
    this._lastSignature := ""
    this.LastError := ""
  }

  Start() {
    if (this._running)
      return false
    this.Runtime.AddChangeListener(this._changeCallback)
    if (IsObject(this.Tray))
      this.Tray.OnChanged := this._changeCallback
    this._running := true
    this.Host.Open(this.HandleCommand.Bind(this), this.GetState(), this.Settings)
    return true
  }

  Stop() {
    if (!this._running)
      return false
    this._running := false
    this._waitingSwitch := 0
    this.Runtime.RemoveChangeListener(this._changeCallback)
    if (IsObject(this.Tray))
      this.Tray.OnChanged := 0
    this.Host.Close()
    return true
  }

  IsRunning() => this._running

  _onChanged() {
    if (!this._running || this._pushScheduled)
      return
    this._pushScheduled := true
    this.Host.Schedule(this._pushCallback, 30)
  }

  _push() {
    this._pushScheduled := false
    if (!this._running)
      return
    try {
      state := this.GetState()
      this.Host.SendState(state)
    } catch Error as pushError
      this.LastError := pushError.Message
  }

  GetState() {
    runtime := this.Runtime
    activeWorkspaceId := runtime.Model.GetActiveWorkspaceId()
    activeWindowId := runtime.GetLastActiveRuntimeId()
    defaults := SyntheticWorkspaceSettingsDescriptor.GetSlotInfo()
    workspaces := []
    for slotId in SyntheticWorkspaceModel.GetSlotIds() {
      workspaceId := runtime.Model.GetWorkspaceIdForSlot(slotId)
      workspace := runtime.Model.GetWorkspace(workspaceId)
      slotDefaults := defaults[slotId]
      color := this._color(workspace.CustomColor, slotDefaults["color"])
      windows := []
      for record in this._windowsInOrder(workspaceId) {
        observed := record.State.Observed
        appName := RegExReplace(record.ExecutableName, "i)\.exe$", "")
        windows.Push(Map("runtimeRecordId", record.RuntimeRecordId, "title", record.DisplayTitle, "appName", appName != "" ? appName : record.WindowClass,
          "icon", this._icon(record), "color", this._color(record.BaseColor, color), "isActive", record.RuntimeRecordId = activeWindowId,
          "minimized", !!observed.Get("minimized", false), "notResponding", !record.Responsive))
      }
      workspaces.Push(Map("id", workspaceId, "slot", slotId, "badge", slotDefaults["badge"], "label", workspace.CustomName != "" ? workspace.CustomName : slotDefaults["label"],
        "color", color, "isActive", workspaceId = activeWorkspaceId, "windows", windows))
    }
    this._revision += 1
    return Map("revision", this._revision, "toolbar", this._toolbarView(), "tray", this._trayView(), "activeWorkspaceId", activeWorkspaceId, "activeWindowId", activeWindowId, "switchingEnabled", !!runtime.IsSwitchingEnabled(), "settings", this.Settings, "workspaces", workspaces)
  }

  ; Windows keep the order in which Haribol first saw them, so buttons do not jump when the focus changes.
  _windowsInOrder(workspaceId) {
    windows := []
    for record in this.Runtime.Cache.GetByWorkspaceId(workspaceId) {
      if (this._isPanelWindow(record))
        windows.Push(record)
    }
    count := windows.Length
    loop count - 1 {
      swapped := false
      loop count - A_Index {
        if (this._runtimeNumber(windows[A_Index]) > this._runtimeNumber(windows[A_Index + 1])) {
          held := windows[A_Index]
          windows[A_Index] := windows[A_Index + 1]
          windows[A_Index + 1] := held
          swapped := true
        }
      }
      if (!swapped)
        break
    }
    return windows
  }

  _runtimeNumber(record) => RegExMatch(record.RuntimeRecordId, "(\d+)$", &number) ? Integer(number[1]) : 0

  ; Only top-level windows that Haribol manages get a button: no owned dialogs, no tool windows that Haribol ignores.
  _isPanelWindow(record) {
    return record.Classification = "managed" && !record.OwnerHwnd && (!record.RootOwnerHwnd || record.RootOwnerHwnd = record.Hwnd) && record.State.Observed.Get("visible", false) && !record.State.Observed.Get("cloaked", false)
  }

  _icon(record) {
    icon := ""
    if (HasMethod(this.Host, "ResolveIcon"))
      try icon := this.Host.ResolveIcon(record)
    return Type(icon) = "String" && RegExMatch(icon, "i)^data:image/(png|x-icon|vnd\.microsoft\.icon);base64,[A-Za-z0-9+/=\r\n]+$") ? icon : ""
  }

  _color(value, fallback) {
    value := LTrim("" value, "#")
    return RegExMatch(value, "i)^[0-9a-f]{6}$") ? "#" StrUpper(value) : fallback
  }

  ; The view gets labels and icons only. Actions, programs and parameters stay in the host.
  _toolbarView() {
    items := []
    for item in this.Toolbar["items"] {
      if (item["kind"] = "command") {
        command := this.Toolbar["commands"][item["id"]]
        items.Push(Map("kind", "command", "id", item["id"], "label", command["label"], "tooltip", command.Get("tooltip", "") != "" ? command["tooltip"] : command["label"], "icon", this._commandIcon(command), "display", item["display"], "row", item["row"]))
      } else
        items.Push(Map("kind", "group", "id", item["id"], "label", item["label"], "tooltip", item["label"], "icon", this._iconText(item["icon"], ""), "display", item["display"], "row", item["row"]))
    }
    return items
  }

  _commandIcon(command) => command.Get("iconFile", "") != "" ? this._iconText("", command["iconFile"]) : this._iconText(command["icon"], command.Get("run", ""))

  ; An icon is a short text (a symbol), a file with an icon, or empty: then a program command shows the icon of its program.
  _iconText(icon, run) {
    if (icon != "" && StrLen(icon) <= 4 && !InStr(icon, "\") && !InStr(icon, "/") && !InStr(icon, "."))
      return Map("text", icon)
    ; A KoMandir catalog icon name is not a file here. Then the program shows its own icon.
    source := icon != "" && RegExMatch(icon, "[\\/.]") ? icon : run
    if (source = "" || !HasMethod(this.Host, "ResolveFileIcon"))
      return icon != "" ? Map("text", SubStr(icon, 1, 1)) : ""
    image := ""
    try image := this.Host.ResolveFileIcon(source)
    return Type(image) = "String" && RegExMatch(image, "i)^data:image/png;base64,[A-Za-z0-9+/=\r\n]+$") ? Map("image", image) : ""
  }

  _trayView() {
    items := []
    if (!IsObject(this.Tray))
      return items
    for icon in this.Tray.Visible() {
      image := ""
      if (IsObject(this.TrayHost))
        try image := this.TrayHost.IconImage(icon)
      items.Push(Map("id", icon["id"], "tip", icon["tip"], "icon", Type(image) = "String" && RegExMatch(image, "i)^data:image/png;base64,[A-Za-z0-9+/=\r\n]+$") ? image : ""))
    }
    return items
  }

  ClickTrayIcon(id, button, x, y) {
    if (!IsObject(this.Tray) || !IsObject(this.TrayHost))
      throw Error("The tray is off")
    icon := this.Tray.Get(id)
    if (!(icon is Map))
      throw ValueError("The tray icon is gone")
    if (!(x is Integer) || !(y is Integer))
      throw ValueError("A tray click needs a screen point")
    return this.TrayHost.Click(icon, button, x, y)
  }

  RunCommand(commandId) {
    if (!this.Toolbar["commands"].Has(commandId))
      throw ValueError("Unknown toolbar command")
    if (!IsObject(this.CommandRunner))
      throw Error("Toolbar commands are not available")
    command := this.Toolbar["commands"][commandId]
    ; A command can open a window, for example the overview. Run it after the view call returns.
    this.Host.Schedule(this._runCommandNow.Bind(this, command), 1)
    return true
  }

  _runCommandNow(command) {
    try this.CommandRunner.Call(command)
    catch Error as runError
      this.LastError := runError.Message
  }

  BuildToolbarGroupMenu(groupId) {
    for item in this.Toolbar["items"] {
      if (item["kind"] != "group" || item["id"] != groupId)
        continue
      items := []
      for commandId in item["commands"] {
        command := this.Toolbar["commands"][commandId]
        items.Push(Map("label", StrReplace(command["label"], "&", "&&"), "action", "command", "commandId", commandId, "iconPath", command.Get("iconFile", "") != "" ? command["iconFile"] : command.Get("run", "")))
      }
      return items
    }
    throw ValueError("Unknown toolbar group")
  }

  HandleCommand(commandName, payload:=0) {
    if (!(payload is Map))
      payload := Map()
    try {
      switch commandName {
        case "GetPanelState":
          return Map("ok", true, "state", this.GetState())
        case "ActivatePanelWindow":
          this.ActivateWindow(this._requireId(payload, "runtimeRecordId"))
        case "SwitchWorkspace":
          this.SwitchWorkspace(this._requireId(payload, "workspaceId"))
        case "OpenPanelMenu":
          this.OpenMenu(payload)
        case "ClickTrayIcon":
          button := payload.Get("button", "")
          if (button != "left" && button != "right" && button != "double" && button != "middle")
            throw ValueError("Unknown tray button")
          this.ClickTrayIcon(this._requireId(payload, "id"), button, payload.Get("x", 0), payload.Get("y", 0))
        case "RunPanelCommand":
          this.RunCommand(this._requireId(payload, "id"))
        case "PanelWindowAction":
          this.WindowAction(this._requireId(payload, "runtimeRecordId"), payload.Get("action", ""), payload.Get("workspaceId", ""))
        default:
          throw ValueError("Unknown panel command")
      }
      return Map("ok", true)
    } catch Error as commandError {
      this.LastError := commandError.Message
      ; The view shows nothing for a refused command. The plugin writes it to the log.
      if (HasProp(this, "OnCommandFailed") && IsObject(this.OnCommandFailed))
        try this.OnCommandFailed.Call(commandName, commandError)
      return Map("ok", false, "error", commandError.Message)
    }
  }

  _requireId(payload, name) {
    value := payload.Get(name, "")
    if (Type(value) != "String" || value = "" || StrLen(value) > 128)
      throw ValueError("The panel command needs " name)
    return value
  }

  _requireRecord(runtimeRecordId) {
    record := this.Runtime.Cache.GetByRuntimeId(runtimeRecordId)
    if (!IsObject(record) || !this._isPanelWindow(record))
      throw ValueError("The window is no longer available")
    return record
  }

  ; A click can come while a switch or a background repair still runs. Then it waits for the end, up to 8 s, and only the latest click counts.
  _runOrWait(switchAction) {
    if (!this._mustWaitForAction()) {
      this._waitingSwitch := 0
      return switchAction.Call()
    }
    isScheduled := IsObject(this._waitingSwitch)
    this._waitingSwitch := switchAction
    this._waitingSwitchSince := A_TickCount
    if (!isScheduled)
      this.Host.Schedule(this._waitingSwitchCallback, 25)
    return true
  }

  _mustWaitForAction() => HasMethod(this.Runtime, "IsBusy") && this.Runtime.IsBusy() && this.Runtime.IsSwitchingEnabled()

  _runWaitingSwitch() {
    switchAction := this._waitingSwitch
    if (!this._running || !IsObject(switchAction))
      return
    expired := A_TickCount - this._waitingSwitchSince > 8000
    if (!expired && this._mustWaitForAction()) {
      this.Host.Schedule(this._waitingSwitchCallback, 25)
      return
    }
    this._waitingSwitch := 0
    try switchAction.Call()
    catch Error as switchError {
      this.LastError := switchError.Message
      if (HasProp(this, "OnCommandFailed") && IsObject(this.OnCommandFailed))
        try this.OnCommandFailed.Call("WaitingPanelSwitch", switchError)
    }
  }

  ; A click on a window button: activate the window. On the window that is already active, minimize it. A window on another workspace switches to that workspace.
  ActivateWindow(runtimeRecordId) {
    record := this._requireRecord(runtimeRecordId)
    if (record.WorkspaceId = this.Runtime.Model.GetActiveWorkspaceId() && !record.State.Observed.Get("minimized", false) && this.Runtime.GetLastActiveRuntimeId() = runtimeRecordId) {
      if (HasMethod(this.Runtime, "ExpectMinimize"))
        this.Runtime.ExpectMinimize()
      this.Host.WindowCommand(record.Hwnd, "minimize")
      return true
    }
    return this._focusWindow(runtimeRecordId)
  }

  _focusWindow(runtimeRecordId) => this._runOrWait(() => this.Runtime.FocusWorkspaceWindow(runtimeRecordId, Map("command", "PanelActivate")))

  SwitchWorkspace(workspaceId) {
    this.Runtime.Model.GetWorkspace(workspaceId)
    return this._runOrWait(() => this._switchNow(workspaceId))
  }

  ; The browser delivers repeated clicks one after another when a slow switch ends. Do not run the same switch again for them.
  _switchNow(workspaceId) {
    if (workspaceId = this.Runtime.Model.GetActiveWorkspaceId() && this.HasOwnProp("_lastSwitchEndedAt") && A_TickCount - this._lastSwitchEndedAt < 1000)
      return true
    try return this.Runtime.SwitchWorkspace(workspaceId, Map("command", "PanelSwitch"))
    finally this._lastSwitchEndedAt := A_TickCount
  }

  WindowAction(runtimeRecordId, action, workspaceId:="") {
    record := this._requireRecord(runtimeRecordId)
    switch action {
      case "activate":
        return this._focusWindow(runtimeRecordId)
      case "minimize", "maximize", "restore", "close":
        if ((action = "minimize" || action = "close") && record.WorkspaceId = this.Runtime.Model.GetActiveWorkspaceId() && HasMethod(this.Runtime, "ExpectMinimize"))
          this.Runtime.ExpectMinimize()
        return this.Host.WindowCommand(record.Hwnd, action)
      case "notice-on":
        persistence := this._persistence()
        if (!IsObject(persistence) || !HasMethod(persistence, "ClearNewWindowNoticeOff"))
          throw Error("Notice rules are not available")
        return persistence.ClearNewWindowNoticeOff(record)
      case "pin", "unpin":
        persistence := this._persistence()
        if (!IsObject(persistence))
          throw Error("Pins are not available")
        return persistence.SetAppPin(record, action = "pin" ? record.WorkspaceId : "")
      case "move":
        this.Runtime.Model.GetWorkspace(workspaceId)
        return this.Runtime.MoveWindowToWorkspace(workspaceId, record.Hwnd, true, runtimeRecordId, Map("command", "PanelMove"))
      default:
        throw ValueError("Unknown window action")
    }
  }

  ; The view asks for a menu at a screen point. The host shows it after the view call returns.
  OpenMenu(payload) {
    kind := payload.Get("kind", "")
    x := payload.Get("x", 0)
    y := payload.Get("y", 0)
    if (!(x is Integer) || !(y is Integer))
      throw ValueError("The menu needs a screen point")
    switch kind {
      case "window":
        items := this.BuildWindowMenu(this._requireId(payload, "id"))
      case "group":
        items := this.BuildGroupMenu(this._requireId(payload, "id"))
      case "toolbar":
        items := this.BuildToolbarGroupMenu(this._requireId(payload, "id"))
      default:
        throw ValueError("Unknown panel menu")
    }
    this.Host.ShowMenu(items, x, y, this._runMenuItem.Bind(this))
    return true
  }

  BuildWindowMenu(runtimeRecordId) {
    record := this._requireRecord(runtimeRecordId)
    observed := record.State.Observed
    minimized := observed.Get("minimized", false)
    maximized := observed.Get("maximized", false)
    items := []
    items.Push(this._item("Activate", "activate", runtimeRecordId))
    items.Push(this._item("Restore", "restore", runtimeRecordId, !minimized && !maximized))
    items.Push(this._item("Minimize", "minimize", runtimeRecordId, minimized))
    items.Push(this._item("Maximize", "maximize", runtimeRecordId, maximized))
    moves := []
    defaults := SyntheticWorkspaceSettingsDescriptor.GetSlotInfo()
    for slotId in SyntheticWorkspaceModel.GetSlotIds() {
      workspaceId := this.Runtime.Model.GetWorkspaceIdForSlot(slotId)
      workspace := this.Runtime.Model.GetWorkspace(workspaceId)
      label := defaults[slotId]["badge"] " " (workspace.CustomName != "" ? workspace.CustomName : defaults[slotId]["label"])
      item := this._item(label, "move", runtimeRecordId, workspaceId = record.WorkspaceId)
      item["workspaceId"] := workspaceId
      moves.Push(item)
    }
    items.Push(Map("label", "Move to workspace", "items", moves))
    ; A pinned app opens its new windows on its workspace.
    persistence := this._persistence()
    if (IsObject(persistence) && persistence.GetThumbnailAppKey(record) != "") {
      pinnedId := persistence.GetAppPin(record)
      appName := StrReplace(RegExReplace(record.ExecutableName, "i)\.exe$", ""), "&", "&&")
      if (pinnedId = "")
        items.Push(this._item("Pin " appName " to this workspace", "pin", runtimeRecordId, record.WorkspaceId = ""))
      else
        items.Push(this._item("Unpin " appName " from " this._workspaceLabel(pinnedId), "unpin", runtimeRecordId))
      if (HasMethod(persistence, "IsNewWindowNoticeOff") && persistence.IsNewWindowNoticeOff(record))
        items.Push(this._item("Show notices for " appName " again", "notice-on", runtimeRecordId))
    }
    items.Push(Map("separator", true))
    items.Push(this._item("Close", "close", runtimeRecordId))
    return items
  }

  _persistence() {
    persistence := HasProp(this.Runtime, "Persistence") ? this.Runtime.Persistence : 0
    return IsObject(persistence) && HasMethod(persistence, "GetAppPin") && HasMethod(persistence, "SetAppPin") ? persistence : 0
  }

  _workspaceLabel(workspaceId) {
    defaults := SyntheticWorkspaceSettingsDescriptor.GetSlotInfo()
    for slotId in SyntheticWorkspaceModel.GetSlotIds() {
      if (this.Runtime.Model.GetWorkspaceIdForSlot(slotId) != workspaceId)
        continue
      workspace := this.Runtime.Model.GetWorkspace(workspaceId)
      return defaults[slotId]["badge"] " " (workspace.CustomName != "" ? workspace.CustomName : defaults[slotId]["label"])
    }
    return workspaceId
  }

  BuildGroupMenu(workspaceId) {
    workspace := this.Runtime.Model.GetWorkspace(workspaceId)
    items := []
    switchItem := Map("label", "Switch to this workspace", "action", "switch", "workspaceId", workspaceId)
    items.Push(switchItem)
    windows := this._windowsInOrder(workspaceId)
    if (windows.Length)
      items.Push(Map("separator", true))
    for record in windows {
      item := this._item(this._menuTitle(record), "activate", record.RuntimeRecordId)
      item["hwnd"] := record.Hwnd
      item["iconHandle"] := record.HasProp("Icon") ? record.Icon : 0
      items.Push(item)
    }
    return items
  }

  _menuTitle(record) {
    title := record.DisplayTitle != "" ? record.DisplayTitle : RegExReplace(record.ExecutableName, "i)\.exe$", "")
    title := StrReplace(title, "&", "&&")
    return StrLen(title) > 80 ? SubStr(title, 1, 79) "…" : title
  }

  _item(label, action, runtimeRecordId, disabled:=false) => Map("label", label, "action", action, "runtimeRecordId", runtimeRecordId, "disabled", !!disabled)

  _runMenuItem(item) {
    try {
      if (item["action"] = "switch")
        return this.SwitchWorkspace(item["workspaceId"])
      if (item["action"] = "command")
        return this.RunCommand(item["commandId"])
      return this.WindowAction(item["runtimeRecordId"], item["action"], item.Get("workspaceId", ""))
    } catch Error as menuError {
      this.LastError := menuError.Message
      return false
    }
  }
}
