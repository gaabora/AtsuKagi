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
#Include SyntheticWorkspaces\OverviewInputBindings.ahk
#Include SyntheticWorkspaces\OverviewRuntime.ahk
#Include SyntheticWorkspaces\Windows\OverviewHost.ahk
#Include ..\includes\InputRouter.ahk

class SyntheticWorkspaces extends AKPlugin {
  __New(app, service:=0, inputBackendFactory:=0) {
    super.__New(app)
    this._stateLoadWarning := false
    this._overviewRuntime := 0
    this._overviewHost := 0
    this._placementBackend := 0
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
      this._placementBackend := placementBackend
      monitorBackend := WindowsSyntheticWorkspaceMonitorBackend()
      this._overviewHost := WindowsSyntheticWorkspaceOverviewHost(monitorBackend)
      windowBackend := WindowsSyntheticWorkspaceWindowBackend(this._isWorkspaceWindowBlocklisted.Bind(this), 0, 0, this._isInternalWorkspaceWindow.Bind(this), monitorBackend)
      windowEventService := WindowsSyntheticWorkspaceWindowEventService()
      workspaceRuntime := SyntheticWorkspaceRuntime(workspaceModel, windowBackend, 0, windowEventService, placementBackend, monitorBackend, persistence)
      workspaceRuntime.InternalWindowCallback := this._overviewHost.IsInternalWindow.Bind(this._overviewHost)
      this._overviewRuntime := SyntheticWorkspaceOverviewRuntime(workspaceRuntime, this._overviewHost)
      this._overviewRuntime.OnOpenChanged := this._setOverviewInputOpen.Bind(this)
      this._service := SyntheticWorkspaceService(workspaceModel, workspaceRuntime, this._overviewRuntime)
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
    this._overviewContextToken := 0
    this._capsInputEnabled := false
    this._overviewKeyIds := []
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
        Map("key", "WorkspaceSwitchMode", "label", "Workspace switch timing", "description", "Switch after a stable 100 ms chord or once when CapsLock is released", "type", "string", "control", "select", "default", "while-held", "section", "Keyboard", "options", [Map("value", "while-held", "label", "After 100 ms"), Map("value", "on-release", "label", "On CapsLock release")]),
        Map("key", "OverviewConfirmKeys", "label", "Extra overview confirm keys", "description", "Comma-separated single keys, for example e, f. Enter always confirms. Leave empty for Enter only", "type", "string", "control", "text", "default", "e", "section", "Overview"),
        Map("key", "OverviewBackKeys", "label", "Extra overview back keys", "description", "Comma-separated single keys, for example q, r. Escape always goes back. Do not use WASD or confirm keys", "type", "string", "control", "text", "default", "q", "section", "Overview"),
        Map("key", "DimOtherMonitorsInOverview", "label", "Dim other monitors in overview", "description", "Keep the active workspace visible under a dim layer on other monitors", "type", "boolean", "control", "switch", "default", true, "section", "Overview")
      ],
      "actions", [
        Map("action", "SwitchSyntheticWorkspace", "label", "Switch synthetic workspace", "description", "Switch to the workspace currently mapped to a direction slot", "params", ["slot"], "category", "Workspace Navigation"),
        Map("action", "MoveWindowToSyntheticWorkspace", "label", "Move window to synthetic workspace", "description", "Move a specific or active window to the workspace mapped to a direction slot", "params", [Map("name", "slot"), Map("name", "hwnd", "default", 0)], "category", "Window Management"),
        Map("action", "MoveWindowAndSwitchSyntheticWorkspace", "label", "Move window and switch synthetic workspace", "description", "Move a specific or active window to a direction slot and switch to its workspace", "params", [Map("name", "slot"), Map("name", "hwnd", "default", 0)], "category", "Window Management"),
        Map("action", "ShowSyntheticWorkspaceOverview", "label", "Show synthetic workspace overview", "description", "Open the synthetic workspace overview", "params", [], "category", "Workspace Overview"),
        Map("action", "HideSyntheticWorkspaceOverview", "label", "Hide synthetic workspace overview", "description", "Close the synthetic workspace overview", "params", [], "category", "Workspace Overview"),
        Map("action", "ToggleSyntheticWorkspaceOverview", "label", "Toggle synthetic workspace overview", "description", "Open or close the synthetic workspace overview", "params", [], "category", "Workspace Overview"),
        Map("action", "NavigateSyntheticWorkspaceOverview", "label", "Navigate workspace overview", "description", "Select north, south, west or east, confirm a selection, or go back while the overview is active", "params", ["action"], "category", "Workspace Overview"),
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
    this._configureOverviewOptions()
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
    if (key != "WorkspaceInputEnabled" && key != "WorkspaceSwitchMode" && key != "OverviewConfirmKeys" && key != "OverviewBackKeys" && key != "DimOtherMonitorsInOverview")
      return
    try this._configureWorkspaceInput()
    finally this.App.RebindAllHotkeys()
  }

  _configureWorkspaceInput() {
    if (!this._inputReady)
      return false
    enabledValue := this.Config.Has("WorkspaceInputEnabled") ? this.Config["WorkspaceInputEnabled"] : true
    inputEnabled := enabledValue = true || StrLower(Trim("" enabledValue)) = "true"
    overviewBindings := this._configureOverviewOptions()
    this._overviewKeyIds := overviewBindings["keyIds"]
    this._capsInputEnabled := inputEnabled
    if ((!inputEnabled && !this._overviewInputOpen) || this._inputRuntimeDisabled || !this._service.IsRunning()) {
      this._stopWorkspaceInput()
      return false
    }
    switchMode := this.Config.Has("WorkspaceSwitchMode") ? this.Config["WorkspaceSwitchMode"] : "while-held"
    hotkeys := this.App.Config.Has("HOTKEYS") ? this.App.Config["HOTKEYS"] : Map()
    session := inputEnabled ? SyntheticWorkspaceCapsLockSession(SyntheticWorkspaceInputBindings.Build(hotkeys, switchMode)) : 0
    if (!IsObject(this._inputRouter))
      this._inputRouter := AKInputRouter(this.App.RunAction.Bind(this.App), session)
    else
      this._inputRouter.SetCapsSession(session)
    if (this._overviewInputOpen && !this._inputRouter.GetMappingsSnapshot()["overviewOpen"])
      this._inputRouter.SetOverviewOpen(true, this._inputRouter.GetHeldSnapshot())
    this._refreshOverviewContext(overviewBindings)
    this._inputRouter.SetEnabled(true)
    this._inputConfigured := true
    try {
      if (!IsObject(this._inputBackend)) {
        this._inputBackend := IsObject(this._inputBackendFactory) ? this._inputBackendFactory.Call(this._inputRouter, this._isInputBlocked.Bind(this)) : WindowsSyntheticWorkspaceInputBackend(this._inputRouter, this._isInputBlocked.Bind(this))
        this._inputBackend.OnStopped := this._onInputBackendStopped.Bind(this)
        this._inputBackend.OnGuardsDrained := this._onInputGuardsDrained.Bind(this)
      }
      if (HasMethod(this._inputBackend, "ConfigureContextKeys"))
        this._inputBackend.ConfigureContextKeys(overviewBindings["keyIds"])
      this.App.RegisterInputRouter(this._inputRouter, this._ownsInputBinding.Bind(this), this._configureWorkspaceInput.Bind(this))
      return this._inputBackend.Start()
    }
    catch Error as backendStartError {
      this._closeWorkspaceInput()
      throw backendStartError
    }
  }

  _ownsInputBinding(hotkeyText) {
    if (!this._inputConfigured)
      return false
    keepsGuards := IsObject(this._inputRouter) && this._inputRouter.HasReleaseGuards()
    if ((this._capsInputEnabled || keepsGuards) && SyntheticWorkspaceInputBindings.GetOwnedBindingId(hotkeyText) != "")
      return true
    ownedKeys := Map()
    if (this._overviewInputOpen) {
      for keyId in this._overviewKeyIds
        ownedKeys[keyId] := true
    }
    if (keepsGuards) {
      for keyId in this._inputRouter.GetMappingsSnapshot()["releaseGuards"]
        ownedKeys[keyId] := true
    }
    for keyText in StrSplit(StrLower(Trim(hotkeyText)), "&") {
      keyText := RegExReplace(Trim(keyText), "i)\s+up$", "")
      keyText := RegExReplace(keyText, "^[~*$<>!^+#]+", "")
      keyId := AKInputRouter.NormalizeKeyId(keyText)
      if (IsObject(this._inputBackend) && HasMethod(this._inputBackend, "GetBindingKeyId"))
        keyId := this._inputBackend.GetBindingKeyId(keyId)
      if (ownedKeys.Has(keyId))
        return true
    }
    return false
  }

  _onInputGuardsDrained() {
    if (this._inputReady && !this._closingInput)
      this.App.RebindAllHotkeys()
  }

  _isInputBlocked() {
    return this._inputRuntimeDisabled || this.App.IsInputRoutingBlocked()
  }

  _isOverviewInputActive() {
    return this._overviewInputOpen && (!IsObject(this._overviewHost) || this._overviewHost.IsForeground())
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
    this._setOverviewInputOpen(IsObject(this._overviewRuntime) ? this._overviewRuntime.IsOpen() : !this._overviewInputOpen)
    return result
  }

  _setOverviewInputOpen(isOpen) {
    changed := this._overviewInputOpen != !!isOpen
    this._overviewInputOpen := !!isOpen
    if (IsObject(this._inputRouter))
      this._inputRouter.SetOverviewOpen(isOpen, this._inputRouter.GetHeldSnapshot())
    if (changed && this._inputReady && !this._inputRuntimeDisabled) {
      this._configureWorkspaceInput()
      this.App.RebindAllHotkeys()
    }
  }

  _configureOverviewOptions() {
    confirmKeys := this.Config.Has("OverviewConfirmKeys") ? this.Config["OverviewConfirmKeys"] : "e"
    backKeys := this.Config.Has("OverviewBackKeys") ? this.Config["OverviewBackKeys"] : "q"
    bindings := SyntheticWorkspaceOverviewInputBindings.Build(confirmKeys, backKeys)
    if (IsObject(this._overviewRuntime)) {
      this._overviewRuntime.InputSettings := bindings["settings"]
      dimValue := this.Config.Has("DimOtherMonitorsInOverview") ? this.Config["DimOtherMonitorsInOverview"] : true
      this._overviewRuntime.DimOtherMonitors := dimValue = true || StrLower(Trim("" dimValue)) = "true"
      if (HasMethod(this._overviewRuntime, "RequestUpdate"))
        this._overviewRuntime.RequestUpdate()
    }
    return bindings
  }

  _refreshOverviewContext(bindings) {
    if (this._overviewContextToken)
      this._inputRouter.PopContext(this._overviewContextToken)
    this._overviewContextToken := 0
    if (this._overviewInputOpen)
      this._overviewContextToken := this._inputRouter.PushContext("overview-space", bindings["bindings"], this._isOverviewInputActive.Bind(this))
  }

  NavigateSyntheticWorkspaceOverview(action) {
    if (!this._isOverviewInputActive())
      return false
    return this._service.NavigateOverview(action)
  }

  _isInternalWorkspaceWindow(windowHwnd) {
    return (IsObject(this._placementBackend) && this._placementBackend.IsInternalWindow(windowHwnd)) || (IsObject(this._overviewHost) && this._overviewHost.IsInternalWindow(windowHwnd))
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
    this._inputReady := false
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
