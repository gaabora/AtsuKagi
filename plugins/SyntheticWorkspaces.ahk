#Include SyntheticWorkspaces\WorkspaceService.ahk
#Include SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include SyntheticWorkspaces\Windows\WindowEventService.ahk
#Include SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk
#Include SyntheticWorkspaces\InputBindings.ahk
#Include SyntheticWorkspaces\Windows\InputBackend.ahk
#Include SyntheticWorkspaces\WorkspacePersistence.ahk
#Include SyntheticWorkspaces\WorkspaceStateStore.ahk
#Include SyntheticWorkspaces\Windows\StateFileBackend.ahk
#Include ..\includes\InputRouter.ahk

class SyntheticWorkspaces extends AKPlugin {
  __New(app, service:=0, inputBackendFactory:=0) {
    super.__New(app)
    this._stateLoadWarning := false
    if (IsObject(service))
      this._service := service
    else if (service = 0) {
      configFilePath := this.App.GetConfigFilePath()
      SplitPath(configFilePath, , &configDirectory)
      if (configDirectory = "")
        configDirectory := A_ScriptDir
      stateStore := SyntheticWorkspaceStateStore(WindowsSyntheticWorkspaceStateFileBackend(configDirectory "\synthetic-workspaces.json"))
      this._stateLoadWarning := !stateStore.Load()
      workspaceModel := SyntheticWorkspaceStateSchema.ToModel(stateStore.Current)
      persistence := SyntheticWorkspacePersistence(stateStore)
      placementBackend := WindowsSyntheticWorkspacePlacementBackend()
      monitorBackend := WindowsSyntheticWorkspaceMonitorBackend()
      windowBackend := WindowsSyntheticWorkspaceWindowBackend(this._isWorkspaceWindowBlocklisted.Bind(this), 0, 0, placementBackend.IsInternalWindow.Bind(placementBackend), monitorBackend)
      windowEventService := WindowsSyntheticWorkspaceWindowEventService()
      workspaceRuntime := SyntheticWorkspaceRuntime(workspaceModel, windowBackend, 0, windowEventService, placementBackend, monitorBackend, persistence)
      this._service := SyntheticWorkspaceService(workspaceModel, workspaceRuntime)
    }
    else
      throw TypeError("Synthetic Workspaces service must be an object")
    this._exitFn := 0
    this._exitRegistered := false
    this._inputRouter := 0
    this._inputBackend := 0
    this._inputBackendFactory := inputBackendFactory
    this._inputReady := false
    this._inputConfigured := false
    this._inputRuntimeDisabled := false
    this._closingInput := false
    this._overviewInputOpen := false
  }

  __DescribePlugin() {
    return Map(
      "plugin", Map(
        "id", "SyntheticWorkspaces",
        "title", "Synthetic Workspaces",
        "description", "Manage eight directional workspaces without changing Windows virtual desktops",
        "category", "Window Management"
      ),
      "page", Map(
        "description", "Configure synthetic workspace behavior",
        "icon", "icons10-grid-2"
      ),
      "config", [
        Map("key", "WorkspaceInputEnabled", "label", "CapsLock workspace input", "description", "Use CapsLock with physical WASD keys for workspaces and keep configured tap, Alt and Ctrl actions", "type", "boolean", "control", "switch", "default", true, "section", "Keyboard"),
        Map("key", "WorkspaceSwitchMode", "label", "Workspace switch timing", "description", "Switch after a stable 100 ms chord or once when CapsLock is released", "type", "string", "control", "select", "default", "while-held", "section", "Keyboard", "options", [Map("value", "while-held", "label", "After 100 ms"), Map("value", "on-release", "label", "On CapsLock release")])
      ],
      "actions", [
        Map("action", "SwitchSyntheticWorkspace", "label", "Switch synthetic workspace", "description", "Switch to the workspace currently mapped to a direction slot", "params", ["slot"], "category", "Workspace Navigation"),
        Map("action", "MoveWindowToSyntheticWorkspace", "label", "Move window to synthetic workspace", "description", "Move a specific or active window to the workspace mapped to a direction slot", "params", [Map("name", "slot"), Map("name", "hwnd", "default", 0)], "category", "Window Management"),
        Map("action", "MoveWindowAndSwitchSyntheticWorkspace", "label", "Move window and switch synthetic workspace", "description", "Move a specific or active window to a direction slot and switch to its workspace", "params", [Map("name", "slot"), Map("name", "hwnd", "default", 0)], "category", "Window Management"),
        Map("action", "ShowSyntheticWorkspaceOverview", "label", "Show synthetic workspace overview", "description", "Open the synthetic workspace overview", "params", [], "category", "Workspace Overview"),
        Map("action", "HideSyntheticWorkspaceOverview", "label", "Hide synthetic workspace overview", "description", "Close the synthetic workspace overview", "params", [], "category", "Workspace Overview"),
        Map("action", "ToggleSyntheticWorkspaceOverview", "label", "Toggle synthetic workspace overview", "description", "Open or close the synthetic workspace overview", "params", [], "category", "Workspace Overview"),
        Map("action", "DisableSyntheticWorkspaces", "label", "Disable synthetic workspaces", "description", "Stop synthetic workspace services and restore safe window access", "params", [], "category", "Recovery"),
        Map("action", "RestoreAllSyntheticWorkspaceWindows", "label", "Restore all synthetic workspace windows", "description", "Make every window managed by synthetic workspaces reachable", "params", [], "category", "Recovery", "trayLabel", "Restore synthetic workspace windows")
      ],
      "hooks", []
    )
  }

  _processPluginConfig() {
    this.__ApplyDefaultConfig()
  }

  _init() {
    if (this._stateLoadWarning)
      this.outputDebugLine(SyntheticWorkspaces.LOG_WARNING, "Workspace state could not be loaded. The saved file was not changed and automatic saves are blocked.", Map("source", "SyntheticWorkspaces"))
    if (!this._exitRegistered) {
      this._exitFn := this._onExit.Bind(this)
      OnExit(this._exitFn)
      this._exitRegistered := true
    }
    try return this._service.Start()
    catch Error as startError {
      this._unregisterExitCallback()
      throw startError
    }
  }

  OnPluginsReady() {
    this._inputReady := true
    return this._configureWorkspaceInput()
  }

  OnConfigChanged(key, value) {
    if (key != "WorkspaceInputEnabled" && key != "WorkspaceSwitchMode")
      return
    try this._configureWorkspaceInput()
    finally this.App.RebindAllHotkeys()
  }

  _configureWorkspaceInput() {
    if (!this._inputReady)
      return false
    enabledValue := this.Config.Has("WorkspaceInputEnabled") ? this.Config["WorkspaceInputEnabled"] : true
    inputEnabled := enabledValue = true || StrLower(Trim("" enabledValue)) = "true"
    if (!inputEnabled || this._inputRuntimeDisabled || !this._service.IsRunning()) {
      this._stopWorkspaceInput()
      return false
    }
    switchMode := this.Config.Has("WorkspaceSwitchMode") ? this.Config["WorkspaceSwitchMode"] : "while-held"
    hotkeys := this.App.Config.Has("HOTKEYS") ? this.App.Config["HOTKEYS"] : Map()
    session := SyntheticWorkspaceCapsLockSession(SyntheticWorkspaceInputBindings.Build(hotkeys, switchMode))
    if (!IsObject(this._inputRouter))
      this._inputRouter := AKInputRouter(this.App.RunAction.Bind(this.App), session)
    else
      this._inputRouter.SetCapsSession(session)
    this._inputRouter.SetEnabled(true)
    this._inputConfigured := true
    this.App.RegisterInputRouter(this._inputRouter, this._ownsInputBinding.Bind(this), this._configureWorkspaceInput.Bind(this))
    try {
      if (!IsObject(this._inputBackend)) {
        this._inputBackend := IsObject(this._inputBackendFactory) ? this._inputBackendFactory.Call(this._inputRouter, this._isInputBlocked.Bind(this)) : WindowsSyntheticWorkspaceInputBackend(this._inputRouter, this._isInputBlocked.Bind(this))
        this._inputBackend.OnStopped := this._onInputBackendStopped.Bind(this)
      }
      return this._inputBackend.Start()
    }
    catch Error as backendStartError {
      this._closeWorkspaceInput()
      throw backendStartError
    }
  }

  _ownsInputBinding(hotkeyText) {
    return this._inputConfigured && SyntheticWorkspaceInputBindings.GetOwnedBindingId(hotkeyText) != ""
  }

  _isInputBlocked() {
    return this._inputRuntimeDisabled || this.App.IsInputRoutingBlocked()
  }

  _stopWorkspaceInput() {
    if (IsObject(this._inputRouter))
      this._inputRouter.SetEnabled(false)
    if (IsObject(this._inputBackend))
      this._inputBackend.Stop()
  }

  _onInputBackendStopped() {
    if (this._closingInput)
      return
    this._inputConfigured := false
    this.App.UnregisterInputRouter(this._inputRouter)
    this.App.RebindAllHotkeys()
  }

  _closeWorkspaceInput() {
    this._closingInput := true
    try {
      if (IsObject(this._inputRouter))
        this._inputRouter.SetEnabled(false)
      if (IsObject(this._inputBackend))
        this._inputBackend.Close()
    } finally {
      if (IsObject(this._inputRouter) && HasMethod(this.App, "UnregisterInputRouter"))
        this.App.UnregisterInputRouter(this._inputRouter)
      this._inputConfigured := false
      this._closingInput := false
    }
  }

  SwitchSyntheticWorkspace(slot) {
    return this._service.SwitchSyntheticWorkspace(slot)
  }

  MoveWindowToSyntheticWorkspace(slot, hwnd:=0) {
    return this._service.MoveWindowToSyntheticWorkspace(slot, hwnd)
  }

  MoveWindowAndSwitchSyntheticWorkspace(slot, hwnd:=0) {
    return this._service.MoveWindowAndSwitchSyntheticWorkspace(slot, hwnd)
  }

  ShowSyntheticWorkspaceOverview() {
    result := this._service.ShowSyntheticWorkspaceOverview()
    this._setOverviewInputOpen(true)
    return result
  }

  HideSyntheticWorkspaceOverview() {
    try return this._service.HideSyntheticWorkspaceOverview()
    finally this._setOverviewInputOpen(false)
  }

  ToggleSyntheticWorkspaceOverview() {
    result := this._service.ToggleSyntheticWorkspaceOverview()
    this._setOverviewInputOpen(!this._overviewInputOpen)
    return result
  }

  _setOverviewInputOpen(isOpen) {
    this._overviewInputOpen := !!isOpen
    if (IsObject(this._inputRouter))
      this._inputRouter.SetOverviewOpen(isOpen, this._inputRouter.GetHeldSnapshot())
  }

  DisableSyntheticWorkspaces() {
    this._inputRuntimeDisabled := true
    result := false
    try this._stopWorkspaceInput()
    finally {
      try result := this._service.DisableSyntheticWorkspaces()
      finally this._unregisterExitCallback()
    }
    return result
  }

  RestoreAllSyntheticWorkspaceWindows() {
    this._inputRuntimeDisabled := true
    result := false
    try this._stopWorkspaceInput()
    finally result := this._service.RestoreAllSyntheticWorkspaceWindows()
    return result
  }

  BeforeAppSuspend() {
    if (IsObject(this._inputRouter))
      this._inputRouter.SetBlocked("suspended", true)
    if (!this._service.IsRunning())
      return false
    try return this._service.PrepareForSuspend()
    catch Error as suspendError {
      try this._service.Stop()
      throw suspendError
    }
  }

  AfterAppResume() {
    if (!this._service.IsRunning())
      return false
    try {
      result := this._service.ResumeAfterSuspend()
      this._inputRuntimeDisabled := false
      if (IsObject(this._inputRouter))
        this._inputRouter.SetBlocked("suspended", false)
      this._configureWorkspaceInput()
      return result
    }
    catch Error as resumeError {
      try this._service.Stop()
      throw resumeError
    }
  }

  _isWorkspaceWindowBlocklisted(windowHwnd) {
    return this.IsWindowBlocklisted(windowHwnd, "SyntheticWorkspaces")
  }

  _shutdown() {
    this._unregisterExitCallback()
    try this._closeWorkspaceInput()
    finally this._service.Stop()
    return true
  }

  _unregisterExitCallback() {
    if (!this._exitRegistered)
      return
    OnExit(this._exitFn, 0)
    this._exitRegistered := false
  }

  _onExit(*) {
    try this._shutdown()
    return 0
  }
}
