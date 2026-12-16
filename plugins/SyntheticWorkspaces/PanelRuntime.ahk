; The panel: a bar with the windows of the active workspace, groups of the other workspaces, a workspace map and a clock.
; This class is portable. The host (Windows\PanelHost.ahk) owns the window, the app bar, the menus and the native window commands.
class SyntheticWorkspacePanelRuntime {
  static COMMANDS := ["GetPanelState", "ActivatePanelWindow", "SwitchWorkspace", "OpenPanelMenu"]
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

  __New(workspaceRuntime, host, settings:=0) {
    this.Runtime := workspaceRuntime
    this.Host := host
    this.Settings := settings is Map ? settings : SyntheticWorkspacePanelRuntime.DefaultSettings()
    this._running := false
    this._changeCallback := this._onChanged.Bind(this)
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
    this._running := true
    this.Host.Open(this.HandleCommand.Bind(this), this.GetState(), this.Settings)
    return true
  }

  Stop() {
    if (!this._running)
      return false
    this._running := false
    this.Runtime.RemoveChangeListener(this._changeCallback)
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
    return Map("revision", this._revision, "activeWorkspaceId", activeWorkspaceId, "activeWindowId", activeWindowId, "switchingEnabled", !!runtime.IsSwitchingEnabled(), "settings", this.Settings, "workspaces", workspaces)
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
        case "PanelWindowAction":
          this.WindowAction(this._requireId(payload, "runtimeRecordId"), payload.Get("action", ""), payload.Get("workspaceId", ""))
        default:
          throw ValueError("Unknown panel command")
      }
      return Map("ok", true)
    } catch Error as commandError {
      this.LastError := commandError.Message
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

  ; A click on a window button: activate the window. On the window that is already active, minimize it. A window on another workspace switches to that workspace.
  ActivateWindow(runtimeRecordId) {
    record := this._requireRecord(runtimeRecordId)
    if (record.WorkspaceId = this.Runtime.Model.GetActiveWorkspaceId() && !record.State.Observed.Get("minimized", false) && this.Runtime.GetLastActiveRuntimeId() = runtimeRecordId) {
      this.Host.WindowCommand(record.Hwnd, "minimize")
      return true
    }
    return this.Runtime.FocusWorkspaceWindow(runtimeRecordId, Map("command", "PanelActivate"))
  }

  SwitchWorkspace(workspaceId) {
    this.Runtime.Model.GetWorkspace(workspaceId)
    return this.Runtime.SwitchWorkspace(workspaceId, Map("command", "PanelSwitch"))
  }

  WindowAction(runtimeRecordId, action, workspaceId:="") {
    record := this._requireRecord(runtimeRecordId)
    switch action {
      case "activate":
        return this.Runtime.FocusWorkspaceWindow(runtimeRecordId, Map("command", "PanelActivate"))
      case "minimize", "maximize", "restore", "close":
        return this.Host.WindowCommand(record.Hwnd, action)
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
    items.Push(Map("separator", true))
    items.Push(this._item("Close", "close", runtimeRecordId))
    return items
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
      return this.WindowAction(item["runtimeRecordId"], item["action"], item.Get("workspaceId", ""))
    } catch Error as menuError {
      this.LastError := menuError.Message
      return false
    }
  }
}
