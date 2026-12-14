#Include WorkspaceModel.ahk

class SyntheticWorkspaceService {
  __New(workspaceModel:=0, workspaceRuntime:=0, overviewRuntime:=0) {
    if (!IsObject(workspaceModel)) {
      if (workspaceModel != 0)
        throw TypeError("Workspace model must be a SyntheticWorkspaceModel")
      workspaceModel := SyntheticWorkspaceService.CreateDefaultModel()
    }
    if (!(workspaceModel is SyntheticWorkspaceModel))
      throw TypeError("Workspace model must be a SyntheticWorkspaceModel")
    this.Model := workspaceModel
    this._workspaceRuntime := workspaceRuntime
    this._overviewRuntime := overviewRuntime
    this._isRunning := false
    this._starting := false
    this.StartupProgress := 0
  }

  static CreateDefaultModel() {
    workspaces := []
    slotMap := Map()
    workspaceNumber := 1
    for slotId in SyntheticWorkspaceModel.GetSlotIds() {
      workspaceId := "workspace-" workspaceNumber
      workspaces.Push(SyntheticWorkspaceRecord(workspaceId))
      slotMap[slotId] := workspaceId
      workspaceNumber += 1
    }
    return SyntheticWorkspaceModel(workspaces, slotMap, slotMap["n"])
  }

  Start() {
    if (this._isRunning || this._starting)
      return false
    this._starting := true
    workspaceStarted := false
    try {
      if (IsObject(this._workspaceRuntime)) {
        this._reportStartupStage("Starting the workspace runtime")
        this._requireStartupActive()
        this._callCapability(this._workspaceRuntime, "Start", "workspace runtime lifecycle")
        workspaceStarted := true
        this._requireStartupActive()
      }
      if (IsObject(this._overviewRuntime)) {
        this._reportStartupStage("Starting the overview runtime")
        this._requireStartupActive()
        this._callCapability(this._overviewRuntime, "Start", "overview runtime lifecycle")
        this._requireStartupActive()
      }
      this._requireStartupActive()
      this._isRunning := true
      this._reportStartupStage("Workspace services are ready")
      this._requireStartupActive()
      return true
    } catch Error as startError {
      if (workspaceStarted)
        try this._callCapability(this._workspaceRuntime, "Stop", "workspace runtime lifecycle")
      this._isRunning := false
      throw startError
    } finally this._starting := false
  }

  Stop() {
    if (!this._isRunning && !this._starting)
      return false
    this._isRunning := false
    this._starting := false
    stopError := 0
    if (IsObject(this._overviewRuntime)) {
      try this._callCapability(this._overviewRuntime, "Stop", "overview runtime lifecycle")
      catch Error as overviewStopError
        stopError := overviewStopError
    }
    if (IsObject(this._workspaceRuntime)) {
      try this._callCapability(this._workspaceRuntime, "Stop", "workspace runtime lifecycle")
      catch Error as workspaceStopError {
        if (!IsObject(stopError))
          stopError := workspaceStopError
      }
    }
    if (IsObject(stopError))
      throw stopError
    return true
  }

  IsRunning() {
    return this._isRunning
  }

  _reportStartupStage(stage) {
    if (IsObject(this.StartupProgress))
      try this.StartupProgress.Call(stage)
  }

  _requireStartupActive() {
    if (!this._starting)
      throw Error("Workspace startup was cancelled")
  }

  SwitchSyntheticWorkspace(slotId) {
    this._requireRunning()
    workspaceId := this.Model.GetWorkspaceIdForSlot(slotId)
    overview := this._overviewRuntime
    if (IsObject(overview) && HasProp(overview, "UseOverviewV2") && overview.UseOverviewV2 && overview.IsOpen())
      return this._callCapability(overview, "ApplyAndSwitch", "applying the overview draft and switching workspace", workspaceId)
    if (IsObject(this._workspaceRuntime) && HasMethod(this._workspaceRuntime, "RequestWorkspaceSwitch"))
      return this._workspaceRuntime.RequestWorkspaceSwitch(workspaceId)
    return this._callCapability(this._workspaceRuntime, "SwitchWorkspace", "workspace switching", workspaceId)
  }

  MoveWindowToSyntheticWorkspace(slotId, hwnd:=0) {
    this._requireRunning()
    workspaceId := this.Model.GetWorkspaceIdForSlot(slotId)
    return this._callCapability(this._workspaceRuntime, "MoveWindowToWorkspace", "moving a window to a workspace", workspaceId, hwnd)
  }

  MoveWindowAndSwitchSyntheticWorkspace(slotId, hwnd:=0) {
    this._requireRunning()
    workspaceId := this.Model.GetWorkspaceIdForSlot(slotId)
    return this._callCapability(this._workspaceRuntime, "MoveWindowAndSwitchWorkspace", "moving a window and switching workspace", workspaceId, hwnd)
  }

  ShowSyntheticWorkspaceOverview() {
    this._requireRunning()
    return this._callCapability(this._overviewRuntime, "Show", "showing the workspace overview")
  }

  HideSyntheticWorkspaceOverview() {
    this._requireRunning()
    methodName := IsObject(this._overviewRuntime) && HasMethod(this._overviewRuntime, "ApplyAndHide") ? "ApplyAndHide" : "Hide"
    return this._callCapability(this._overviewRuntime, methodName, "closing the workspace overview")
  }

  ToggleSyntheticWorkspaceOverview() {
    this._requireRunning()
    return this._callCapability(this._overviewRuntime, "Toggle", "toggling the workspace overview")
  }

  NavigateOverview(action, keyId:="") {
    this._requireRunning()
    return this._callCapability(this._overviewRuntime, "HandleInput", "overview navigation", action, keyId)
  }

  DisableSyntheticWorkspaces() {
    this._requireRunning()
    return this.Stop()
  }

  RestoreAllSyntheticWorkspaceWindows() {
    this._requireRunning()
    restoreResult := false
    try {
      if (IsObject(this._overviewRuntime))
        this._callCapability(this._overviewRuntime, "Hide", "hiding the workspace overview for recovery")
    } finally {
      restoreResult := this._callCapability(this._workspaceRuntime, "RestoreAllWindows", "restoring synthetic workspace windows")
    }
    return restoreResult
  }

  PrepareForSuspend() {
    this._requireRunning()
    if (IsObject(this._overviewRuntime))
      this._callCapability(this._overviewRuntime, "Hide", "hiding the workspace overview before suspend")
    return this._callCapability(this._workspaceRuntime, "PrepareForSuspend", "preparing synthetic workspaces for suspend")
  }

  ResumeAfterSuspend() {
    this._requireRunning()
    return this._callCapability(this._workspaceRuntime, "ResumeAfterSuspend", "resuming synthetic workspaces")
  }

  _requireRunning() {
    if (!this._isRunning)
      throw Error("Synthetic Workspaces service is not running")
  }

  _callCapability(target, methodName, capabilityName, params*) {
    if (!IsObject(target) || !HasMethod(target, methodName))
      throw Error("Synthetic Workspaces capability unavailable: " capabilityName)
    return target.%methodName%(params*)
  }
}
