#Include WorkspaceGeometry.ahk
#Include SettingsDescriptor.ahk
#Include WorkspaceDiagnostics.ahk
#Include WorkspaceStateSchema.ahk
#Include ..\..\lib\jsongo.ahk

class SyntheticWorkspaceOverviewRuntime {
  __New(workspaceRuntime, host) {
    this.Runtime := workspaceRuntime
    this.Host := host
    this.Diagnostics := workspaceRuntime.HasProp("Diagnostics") && IsObject(workspaceRuntime.Diagnostics) ? workspaceRuntime.Diagnostics : SyntheticWorkspaceDiagnostics()
    this.OnDiagnostics := 0
    this.DimOtherMonitors := true
    this.ShowOnAllMonitors := false
    this.UseOverviewV2 := false
    this.ResizeGesture := "right"
    this.OverviewSnapEnabled := false
    this.OverviewSnapThreshold := 8
    this.InputSettings := Map("confirmKeys", ["Enter", "E"], "backKeys", ["Escape", "Q"], "ownedCodes", [])
    this.OnOpenChanged := 0
    this.ReadMoveSnap := 0
    this.ThumbnailCoordinator := 0
    this._thumbnailAppIds := Map()
    this._thumbnailViewIds := Map()
    this.LastError := ""
    this._running := false
    this._open := false
    this._overviewSessionId := 0
    this._draft := Map()
    this._draftRevision := 0
    this._draftBaseState := 0
    this._draftBasePins := Map()
    this._capturedFocusId := ""
    this._revision := 0
    this._lastFingerprint := ""
    this._commandRevision := 0
    this._lastCommandFingerprint := ""
    this._lastState := 0
    this._lastSentRevision := -1
    this._pushScheduled := false
    this._requestReplies := Map()
    this._requestFingerprints := Map()
    this._requestOrder := []
    this._previousChangeCallback := 0
    this._changeCallback := this.RequestUpdate.Bind(this)
    this._pushCallback := this._pushState.Bind(this)
    this._commandCallback := this.HandleCommand.Bind(this)
    this._diagnosticsCallback := this.RequestDiagnosticsUpdate.Bind(this)
    this._diagnosticsPushCallback := this._flushDiagnostics.Bind(this)
    this._diagnosticsScheduled := false
    this._lastDiagnosticsSequence := -1
    this._previousDiagnosticsCallback := 0
    this._activityCallback := this.RequestActivityUpdate.Bind(this)
    this._activityPushCallback := this._flushActivity.Bind(this)
    this._activityScheduled := false
    this._previousActivityCallback := 0
    this._lastActivitySequence := -1
    this._commandScopeDepth := 0
    this._handlingCommand := false
    this._buildingState := false
  }

  Start() {
    if (this._running)
      return false
    this._previousChangeCallback := this.Runtime.HasProp("OnChanged") ? this.Runtime.OnChanged : 0
    this.Runtime.OnChanged := this._changeCallback
    this._previousDiagnosticsCallback := this.Diagnostics.OnChanged
    this.Diagnostics.OnChanged := this._diagnosticsCallback
    this._previousActivityCallback := this.Runtime.HasProp("OnActivityChanged") ? this.Runtime.OnActivityChanged : 0
    this.Runtime.OnActivityChanged := this._activityCallback
    this.Host.OnCommandStarted := this._beginCommandScope.Bind(this)
    this.Host.OnCommandFinished := this._endCommandScope.Bind(this)
    this._running := true
    return true
  }

  Stop() {
    if (!this._running)
      return false
    stopError := 0
    try this.Hide()
    catch Error as closeError
      stopError := closeError
    this._flushDiagnostics()
    try this.Host.CancelActivity()
    catch Any {
    }
    try this.Host.CancelDiagnostics()
    catch Any {
    }
    try this.Host.Close()
    catch Error as hostError {
      if (!IsObject(stopError))
        stopError := hostError
    }
    this.Runtime.OnChanged := this._previousChangeCallback
    this._previousChangeCallback := 0
    this.Diagnostics.OnChanged := this._previousDiagnosticsCallback
    this._previousDiagnosticsCallback := 0
    this.Runtime.OnActivityChanged := this._previousActivityCallback
    this._previousActivityCallback := 0
    this._activityScheduled := false
    this._diagnosticsScheduled := false
    this._commandScopeDepth := 0
    this._handlingCommand := false
    this._running := false
    if (IsObject(stopError))
      throw stopError
    return true
  }

  IsOpen() {
    return this._open
  }

  Show() {
    if (this._commandScopeDepth)
      throw Error("Wait for the overview command to finish")
    this._beginCommandScope()
    try return this._show()
    finally this._endCommandScope()
  }

  _show() {
    this._requireRunning()
    if (this._open)
      return false
    if (this._runtimeIsBusy())
      throw Error("Wait for the workspace switch to finish")
    this._capturedFocusId := this.Runtime.CaptureOverviewFocus()
    this._overviewSessionId += 1
    this._open := true
    this._trace("overview.open", Map("result", "requested"))
    try {
      try this.Host.SendDiagnostics(this.Diagnostics.GetSnapshot())
      this.Host.SendActivity(this.Runtime.GetActivity())
      state := this.GetState(true)
      startedAt := this.UseOverviewV2 ? this._diagnosticNow() : -1
      if (this.ShowOnAllMonitors)
        this.Host.Open(this._commandCallback, state, false, true)
      else
        this.Host.Open(this._commandCallback, state, this.DimOtherMonitors)
      if (this.UseOverviewV2)
        this._trace("overview.open.host", Map(), startedAt)
      this._lastSentRevision := state["modelRevision"]
      startedAt := this.UseOverviewV2 ? this._diagnosticNow() : -1
      this._syncThumbnailView(state)
      if (this.UseOverviewV2)
        this._trace("overview.open.thumbnail-arm", Map(), startedAt)
      startedAt := this.UseOverviewV2 ? this._diagnosticNow() : -1
      this._notifyOpenChanged(true)
      if (this.UseOverviewV2)
        this._trace("overview.open.input", Map(), startedAt)
      return true
    } catch Error as openError {
      try this._close(true)
      throw openError
    }
  }

  Hide() {
    if (!this._open)
      return false
    return this._close(true)
  }

  Toggle() {
    return this._open ? this.ApplyAndHide() : this.Show()
  }

  ApplyAndHide() => this.UseOverviewV2 ? this._applyNativeOverviewExit() : this.Hide()

  ApplyAndSwitch(workspaceId) => this._applyNativeOverviewExit(workspaceId)

  _applyNativeOverviewExit(workspaceId:="") {
    if (!this._open)
      return false
    if (this._commandScopeDepth || this._runtimeIsBusy())
      throw Error("Wait for the current workspace action to finish")
    this._beginCommandScope()
    try return this._exitV2(workspaceId, "", Map("command", workspaceId = "" ? "CloseWorkspaceOverview" : "SwitchWorkspace"))
    catch Error as exitError {
      this.LastError := this.Runtime.IsSwitchingEnabled() ? SyntheticWorkspaceDiagnostics.SafeText(exitError.Message) : this._stoppedMessage()
      throw Error(this.LastError)
    }
    finally this._endCommandScope()
  }

  HandleInput(action, keyId:="") {
    if (!this._open)
      return false
    for allowedAction in ["north", "south", "west", "east", "confirm", "back"] {
      if (action = allowedAction) {
        this._trace("overview.input", Map("action", action, "keyId", keyId, "result", "received"))
        this.Host.SendInput(action, keyId)
        return true
      }
    }
    throw ValueError("Unknown overview input action")
  }

  RequestUpdate() {
    if (!this._running || !this._open || this._pushScheduled)
      return false
    this._pushScheduled := true
    try this.Host.Schedule(this._pushCallback, 50)
    catch Error as scheduleError {
      this._pushScheduled := false
      this.LastError := scheduleError.Message
      return false
    }
    return true
  }

  GetState(profile:=false) {
    if (this._runtimeIsBusy() || this._buildingState) {
      if (IsObject(this._lastState))
        return this._clone(this._lastState)
      throw Error("Wait for the workspace switch to finish")
    }
    this._buildingState := true
    pausesBackground := HasMethod(this.Runtime, "BeginOverviewCommand")
    if (pausesBackground)
      this.Runtime.BeginOverviewCommand()
    try return this._buildState(profile)
    finally {
      this._buildingState := false
      if (pausesBackground)
        this.Runtime.EndOverviewCommand()
    }
  }

  _buildState(profile) {
    startedAt := profile ? this._diagnosticNow() : -1
    state := this._projectState()
    if (this.UseOverviewV2) {
      this._draftBaseState := state
      state := this._projectDraft(state)
    }
    if (profile)
      this._trace("overview.project", Map("count", this.Runtime.Cache.Count()), startedAt)
    return this._publishSnapshot(state, profile)
  }

  _publishSnapshot(state, profile) {
    startedAt := profile ? this._diagnosticNow() : -1
    commandFingerprint := this._commandFingerprint(state)
    if (commandFingerprint != this._lastCommandFingerprint) {
      this._commandRevision += 1
      this._lastCommandFingerprint := commandFingerprint
    }
    state["commandRevision"] := this._commandRevision
    fingerprint := this._json(state) "|" this.Runtime.Model.GetRevision()
    if (fingerprint != this._lastFingerprint) {
      this._revision := Max(this._revision + 1, this.Runtime.Model.GetRevision())
      this._lastFingerprint := fingerprint
    }
    state["modelRevision"] := this._revision
    this._lastState := this._clone(state)
    if (profile)
      this._trace("overview.snapshot", Map("currentRevision", this._commandRevision), startedAt)
    return state
  }

  _commandFingerprint(state) {
    workspaces := []
    for workspace in state["workspaces"] {
      windows := []
      for record in workspace["windows"] {
        window := Map("runtimeRecordId", record["runtimeRecordId"], "unsupported", record["unsupported"], "thumbnailAppId", record["thumbnailAppId"])
        if (this.UseOverviewV2)
          window["canResize"] := record["canResize"]
        windows.Push(window)
      }
      workspaceCommand := Map("id", workspace["id"], "slot", workspace["slot"], "windows", windows)
      if (this.UseOverviewV2)
        workspaceCommand["tiledMonitorKeys"] := workspace["tiledMonitorKeys"]
      workspaces.Push(workspaceCommand)
    }
    commandState := Map("isOpen", state["isOpen"], "overviewSessionId", state["overviewSessionId"], "switchingEnabled", state["switchingEnabled"], "workspaces", workspaces)
    if (this.UseOverviewV2)
      commandState["resizeGesture"] := state["resizeGesture"], commandState["draftRevision"] := this._draftRevision
    return this._json(commandState)
  }

  HandleCommand(commandName, payload:=0, viewMonitor:=0) {
    if (commandName = "GetWorkspaceOverviewState")
      return this._handleCommand(commandName, payload)
    stage := this._isDraftStage(commandName)
    if (this._handlingCommand || this._buildingState)
      return this._reply(false, payload is Map ? payload.Get("requestId", "") : "", "workspace-busy", "Wait for the overview command to finish", stage ? this._draftReplyState() : 0)
    this._handlingCommand := true
    if (stage)
      this._commandScopeDepth += 1
    else this._beginCommandScope()
    try return this._runCommand(commandName, payload, viewMonitor)
    finally {
      this._handlingCommand := false
      if (stage) {
        this._commandScopeDepth -= 1
        this.RequestDiagnosticsUpdate()
      } else this._endCommandScope()
    }
  }

  _runCommand(commandName, payload, viewMonitor) {
    startedAt := this._diagnosticNow()
    details := this._commandDetails(commandName, payload)
    replayed := details.Has("requestId") && Type(details["requestId"]) = "String" && this._requestReplies.Has(details["requestId"])
    this._trace("command.start", details)
    try {
      reply := this._handleCommand(commandName, payload, viewMonitor)
      details["result"] := reply["ok"] ? "accepted" : "rejected"
      details["currentRevision"] := this._commandRevision
      if (reply.Has("error")) {
        details["errorCode"] := reply["error"]["code"]
        details["reason"] := reply["error"]["message"]
      }
      runtimeId := details.Get("runtimeRecordId", "")
      record := Type(runtimeId) = "String" ? this.Runtime.Cache.GetByRuntimeId(runtimeId) : 0
      if (IsObject(record))
        details["actualWorkspaceId"] := record.WorkspaceId
      details["activeWorkspaceId"] := this.Runtime.Model.GetActiveWorkspaceId()
      if (reply["ok"] && commandName = "MoveWorkspaceWindow")
        details["result"] := this.UseOverviewV2 ? "staged" : IsObject(record) && record.WorkspaceId = details.Get("destinationWorkspaceId", "") ? "confirmed" : "not-moved"
      if (reply["ok"] && this._isDraftStage(commandName) && commandName = "ResizeWorkspaceWindow")
        details["result"] := "staged"
      details["replayed"] := replayed && (!reply.Has("error") || reply["error"]["code"] != "request-id-reused")
      if (details["replayed"])
        details["result"] := "cached-reply; no command repeated"
      this._trace("command.end", details, startedAt, reply["ok"] ? "debug" : "error")
      return reply
    } catch Error as diagnosticCommandError {
      details["result"] := "failed"
      details["reason"] := diagnosticCommandError.Message
      this._trace("command.end", details, startedAt, "error")
      throw diagnosticCommandError
    }
  }

  _handleCommand(commandName, payload:=0, viewMonitor:=0) {
    if (this._isDraftStage(commandName))
      return this._stageDraftCommand(commandName, payload, viewMonitor)
    requestId := payload is Map ? payload.Get("requestId", "") : ""
    requestFingerprint := ""
    try {
      this._requireRunning()
      if (!(payload is Map))
        throw ValueError("The overview command must contain a JSON object")
      this._validateCommand(commandName, payload)
      placement := payload.Has("placement") ? this._placementForView(payload["placement"], viewMonitor) : 0
      if (commandName = "GetWorkspaceOverviewState")
        return this._reply(true, requestId)
      requestFingerprint := commandName "|" this._json(payload)
      if (this._requestReplies.Has(requestId)) {
        if (this._requestFingerprints[requestId] != requestFingerprint)
          return this._reply(false, requestId, "request-id-reused", "This request ID was already used for another command")
        return this._clone(this._requestReplies[requestId])
      }
      if (!this._open)
        return this._rememberReply(requestId, requestFingerprint, this._reply(false, requestId, "overview-closed", "The workspace overview is closed"))
      if (this._runtimeIsBusy())
        return this._reply(false, requestId, "workspace-busy", "Wait for the workspace switch to finish")
      if (commandName != "CloseWorkspaceOverview") {
        if (!this.Runtime.IsSwitchingEnabled())
          return this._rememberReply(requestId, requestFingerprint, this._reply(false, requestId, "workspace-stopped", this._stoppedMessage()))
        if (!this.Runtime.DrainPendingWindowEvents())
          return this._reply(false, requestId, "workspace-busy", "Wait for the workspace window updates to finish")
        if (!this.Runtime.IsSwitchingEnabled())
          return this._rememberReply(requestId, requestFingerprint, this._reply(false, requestId, "workspace-stopped", this._stoppedMessage()))
        state := this.GetState(true)
        if (payload["basedOnRevision"] != state["commandRevision"])
          return this._rememberReply(requestId, requestFingerprint, this._reply(false, requestId, "stale-revision", "The workspace state changed. Select the item again"))
      }
      if (this.UseOverviewV2 && commandName = "CloseWorkspaceOverview" && this.Runtime.IsSwitchingEnabled() && payload["basedOnRevision"] != this.GetState()["commandRevision"])
        return this._reply(false, requestId, "stale-revision", "The workspace state changed. Try again")
      context := Map("requestId", requestId, "command", commandName)
      switch commandName {
        case "SwitchWorkspace":
          if (this.UseOverviewV2)
            this._exitV2(payload["workspaceId"], "", context)
          else {
            this.Runtime.Model.GetWorkspace(payload["workspaceId"])
            this._close(false)
            this.Runtime.SwitchWorkspace(payload["workspaceId"], context)
          }
        case "FocusWorkspaceWindow":
          record := this._requireRecord(payload["runtimeRecordId"])
          if (record.Classification != "managed" && record.Classification != "owned-dialog")
            throw ValueError("This window cannot receive focus through the overview")
          if (this.UseOverviewV2) {
            edit := this._draft.Get(record.RuntimeRecordId, 0)
            this._exitV2(IsObject(edit) ? edit["workspaceId"] : record.WorkspaceId, record.RuntimeRecordId, context)
          } else {
            this._close(false)
            this.Runtime.FocusWorkspaceWindow(record.RuntimeRecordId, context)
          }
        case "MoveWorkspaceWindow":
          this.Runtime.Model.GetWorkspace(payload["workspaceId"])
          record := this._requireRecord(payload["runtimeRecordId"])
          if (IsObject(placement))
            this.Runtime.MoveWindowToWorkspace(payload["workspaceId"], record.Hwnd, true, record.RuntimeRecordId, context, placement)
          else
            this.Runtime.MoveWindowToWorkspace(payload["workspaceId"], record.Hwnd, true, record.RuntimeRecordId, context)
        case "SetWorkspaceThumbnailMode":
          this._setThumbnailMode(payload["runtimeRecordId"], payload["thumbnailMode"])
        case "CloseWorkspaceOverview":
          if (this.UseOverviewV2)
            this._exitV2("", "", context)
          else this.Hide()
      }
      this.LastError := ""
      return this._rememberReply(requestId, requestFingerprint, this._reply(true, requestId))
    } catch Error as commandError {
      this.LastError := this.Runtime.IsSwitchingEnabled() ? SyntheticWorkspaceDiagnostics.SafeText(commandError.Message) : this._stoppedMessage()
      reply := this._reply(false, Type(requestId) = "String" ? requestId : "", "command-rejected", this.LastError)
      if (requestFingerprint != "")
        return this._rememberReply(requestId, requestFingerprint, reply)
      return reply
    }
  }

  _close(restoreFocus) {
    capturedFocusId := this._capturedFocusId
    this._capturedFocusId := ""
    this._open := false
    this._draft.Clear()
    this._draftBasePins.Clear()
    this._draftBaseState := 0
    this._thumbnailAppIds.Clear()
    this._thumbnailViewIds.Clear()
    if (IsObject(this.ThumbnailCoordinator))
      try this.ThumbnailCoordinator.SetPreviewVisible(Map())
    this._pushScheduled := false
    this._diagnosticsScheduled := false
    this._activityScheduled := false
    closeError := 0
    try this.Host.CancelScheduled()
    catch Error as timerError
      closeError := timerError
    try this.Host.Hide()
    catch Error as hostError {
      if (!IsObject(closeError))
        closeError := hostError
    }
    try this._notifyOpenChanged(false)
    catch Error as inputError {
      if (!IsObject(closeError))
        closeError := inputError
    }
    if (restoreFocus) {
      try this.Runtime.RestoreOverviewFocus(capturedFocusId)
      catch Error as focusError {
        if (!IsObject(closeError))
          closeError := focusError
      }
    }
    this._trace("overview.close", Map("result", IsObject(closeError) ? "failed" : "closed", "operation", restoreFocus ? "restore-focus" : "selection"))
    this.RequestDiagnosticsUpdate()
    this.RequestActivityUpdate()
    if (IsObject(closeError))
      throw closeError
    return true
  }

  _exitV2(workspaceId, focusRuntimeId, context) {
    closing := workspaceId = ""
    if (closing && (!this._draft.Count || !this.Runtime.IsSwitchingEnabled()))
      return this._close(true)
    if (closing) {
      workspaceId := this.Runtime.Model.GetActiveWorkspaceId()
      focusRecord := this.Runtime.Cache.GetByRuntimeId(this._capturedFocusId)
      if (IsObject(focusRecord) && focusRecord.WorkspaceId = workspaceId) {
        focusEdit := this._draft.Get(focusRecord.RuntimeRecordId, 0)
        if (!IsObject(focusEdit) || focusEdit["workspaceId"] = workspaceId)
          focusRuntimeId := focusRecord.RuntimeRecordId
      }
    }
    this.Runtime.Model.GetWorkspace(workspaceId)
    if (this._draft.Count)
      committed := this.Runtime.ApplyOverviewDraft(workspaceId, this._clone(this._draft), focusRuntimeId, false, context)
    else if (focusRuntimeId != "")
      committed := this.Runtime.FocusWorkspaceWindow(focusRuntimeId, context)
    else committed := this.Runtime.SwitchWorkspace(workspaceId, context)
    if (!committed)
      throw Error("Window changes could not be applied. The overview is still open")
    return this._close(false)
  }

  _isDraftStage(commandName) {
    return this.UseOverviewV2 && (commandName = "MoveWorkspaceWindow" || commandName = "ResizeWorkspaceWindow")
  }

  _draftReplyState() {
    return this._lastState is Map ? this._lastState : Map("isOpen", false, "modelRevision", this._revision)
  }

  _stageDraftCommand(commandName, payload, viewMonitor) {
    requestId := payload is Map ? payload.Get("requestId", "") : ""
    fingerprint := ""
    try {
      this._requireRunning()
      if (!(payload is Map))
        throw ValueError("The overview command must contain a JSON object")
      this._validateCommand(commandName, payload)
      this._requireOverviewSession(payload)
      state := this._draftReplyState()
      if (!this._open || !(this._draftBaseState is Map))
        return this._reply(false, requestId, "overview-closed", "The workspace overview is closed", state)
      isResize := commandName = "ResizeWorkspaceWindow"
      target := isResize ? this._resizeForView(payload, viewMonitor) : this._placementForView(payload["placement"], viewMonitor)
      fingerprint := commandName "|" this._json(payload)
      if (this._requestReplies.Has(requestId)) {
        if (this._requestFingerprints[requestId] != fingerprint)
          return this._reply(false, requestId, "request-id-reused", "This request ID was already used for another command", state)
        return this._clone(this._requestReplies[requestId])
      }
      if (this._runtimeIsBusy())
        return this._reply(false, requestId, "workspace-busy", "Wait for the workspace switch to finish", state)
      if (!this.Runtime.IsSwitchingEnabled() || !state["switchingEnabled"])
        return this._reply(false, requestId, "workspace-stopped", this._stoppedMessage(), state)
      if (payload["basedOnRevision"] != state["commandRevision"])
        return this._reply(false, requestId, "stale-revision", "The workspace state changed. Select the item again", state)
      this._stageDraftFrame(payload["runtimeRecordId"], payload["workspaceId"], target, state, viewMonitor, isResize)
      this.LastError := ""
      state := this._projectDraft(this._draftBaseState)
      state["lastError"] := ""
      state := this._publishSnapshot(state, false)
      reply := this._rememberReply(requestId, fingerprint, this._reply(true, requestId, "", "", state))
      try {
        this.Host.SendState(state)
        this._lastSentRevision := state["modelRevision"]
      }
      return reply
    } catch Error as stageError {
      safeRequestId := Type(requestId) = "String" ? requestId : ""
      return this._reply(false, safeRequestId, "command-rejected", SyntheticWorkspaceDiagnostics.SafeText(stageError.Message), this._draftReplyState())
    }
  }

  _stageDraftFrame(runtimeId, workspaceId, target, state, viewMonitor, isResize) {
    pin := this._draftBasePins.Get(runtimeId, 0)
    if (!(pin is Map))
      throw ValueError("The selected window is no longer available")
    card := 0
    source := 0
    destination := 0
    for workspace in state["workspaces"] {
      if (workspace["id"] = workspaceId)
        destination := workspace
      for window in workspace["windows"] {
        if (window["runtimeRecordId"] = runtimeId) {
          card := window
          source := workspace
          break
        }
      }
    }
    if (!IsObject(card) || !IsObject(destination) || !card["canPlace"])
      throw ValueError("The selected window cannot be placed in this workspace")
    for workspace in [source, destination] {
      for monitorKey in workspace["tiledMonitorKeys"] {
        if (monitorKey = target["monitorKey"])
          throw ValueError("This workspace has tiling enabled on the selected monitor")
      }
    }
    prior := card["geometry"]
    left := viewMonitor.Get("left", target["workLeft"])
    top := viewMonitor.Get("top", target["workTop"])
    right := viewMonitor.Has("width") ? left + viewMonitor["width"] : target["workRight"]
    bottom := viewMonitor.Has("height") ? top + viewMonitor["height"] : target["workBottom"]
    if (prior["left"] >= right || prior["left"] + prior["width"] <= left || prior["top"] >= bottom || prior["top"] + prior["height"] <= top)
      throw ValueError("The source window is not on the selected monitor")
    if (target["left"] < target["workLeft"] || target["top"] < target["workTop"] || target["left"] + target["width"] > target["workRight"] || target["top"] + target["height"] > target["workBottom"])
      throw ValueError("The window must fit in the selected monitor work area")
    if (isResize) {
      if (source != destination || !card["canResize"] || !this._sameFrame(prior, target["expected"]) || !this._isDraftResizeAnchored(prior, target))
        throw ValueError("The resize does not match the current window frame")
      original := this._draft.Get(runtimeId, pin)["expected"]
      if (target["width"] < Min(160, original["width"]) || target["height"] < Min(64, original["height"]))
        throw ValueError("The draft window frame is too small")
      if (prior["left"] < target["workLeft"] || prior["top"] < target["workTop"] || prior["left"] + prior["width"] > target["workRight"] || prior["top"] + prior["height"] > target["workBottom"])
        throw ValueError("The original window must fit in the selected monitor work area")
    } else if (prior["width"] != target["width"] || prior["height"] != target["height"])
      throw ValueError("Moving through the overview must keep the window size")
    if (source = destination && this._sameFrame(prior, target))
      return
    previous := this._draft.Get(runtimeId, pin)
    target["sourceWorkspaceId"] := previous["sourceWorkspaceId"]
    target["workspaceId"] := workspaceId
    target["expected"] := previous["expected"]
    if (workspaceId = pin["sourceWorkspaceId"] && this._sameFrame(pin["preview"], target)) {
      if (this._draft.Has(runtimeId))
        this._draft.Delete(runtimeId)
    } else this._draft[runtimeId] := target
    this._draftRevision += 1
  }

  _isDraftResizeAnchored(prior, target) {
    return (target["left"] = prior["left"] || target["left"] + target["width"] = prior["left"] + prior["width"])
      && (target["top"] = prior["top"] || target["top"] + target["height"] = prior["top"] + prior["height"])
  }

  _projectDraft(base) {
    state := base.Clone()
    state["draftCount"] := this._draft.Count
    if (!this._draft.Count)
      return state
    workspaces := Map()
    state["workspaces"] := []
    for workspace in base["workspaces"] {
      copy := workspace.Clone()
      copy["windows"] := []
      workspaces[copy["id"]] := copy
      state["workspaces"].Push(copy)
    }
    for workspace in base["workspaces"] {
      for window in workspace["windows"] {
        runtimeId := window["runtimeRecordId"]
        edit := this._draft.Get(runtimeId, 0)
        workspaceId := workspace["id"]
        if (IsObject(edit) && workspaces.Has(edit["workspaceId"])) {
          workspaceId := edit["workspaceId"]
          window := window.Clone()
          window["workspaceId"] := workspaceId
          window["geometry"] := this._frameFields(edit)
          if (workspaceId != workspace["id"]) {
            window["isActive"] := false
            if (state["activeWindowRuntimeId"] = runtimeId)
              state["activeWindowRuntimeId"] := ""
            if (window["focusRank"] > 0)
              window["focusRank"] += 100000
          }
        }
        workspaces[workspaceId]["windows"].Push(window)
      }
    }
    for workspace in state["workspaces"]
      workspace["windowCount"] := workspace["windows"].Length
    return state
  }

  _notifyOpenChanged(isOpen) {
    startedAt := this._diagnosticNow()
    try {
      if (IsObject(this.OnOpenChanged))
        this.OnOpenChanged.Call(isOpen)
    } finally this._trace("overview.input-config", Map("result", isOpen ? "open" : "closed"), startedAt)
  }

  RequestDiagnosticsUpdate() {
    if (!this._running || this._diagnosticsScheduled)
      return false
    this._diagnosticsScheduled := true
    try {
      this.Host.ScheduleDiagnostics(this._diagnosticsPushCallback, 50)
      return true
    } catch Any {
      this._diagnosticsScheduled := false
      return false
    }
    this._diagnosticsScheduled := false
    return false
  }

  _flushDiagnostics() {
    this._diagnosticsScheduled := false
    if (this._commandScopeDepth)
      return
    try {
      snapshot := this.Diagnostics.GetSnapshot()
      if (snapshot["sequence"] = this._lastDiagnosticsSequence)
        return
      this._lastDiagnosticsSequence := snapshot["sequence"]
      try this.Host.SendDiagnostics(snapshot)
      if (IsObject(this.OnDiagnostics))
        try this.OnDiagnostics.Call(snapshot)
    } catch Any {
    }
  }

  _runtimeIsBusy() {
    return HasMethod(this.Runtime, "IsBusy") ? this.Runtime.IsBusy() : this.Runtime.IsApplyingTransaction()
  }

  _beginCommandScope() {
    this._commandScopeDepth += 1
    if (HasMethod(this.Runtime, "BeginOverviewCommand"))
      this.Runtime.BeginOverviewCommand()
  }

  _endCommandScope() {
    if (!this._commandScopeDepth)
      return
    try {
      if (HasMethod(this.Runtime, "EndOverviewCommand"))
        this.Runtime.EndOverviewCommand()
    } finally this._commandScopeDepth -= 1
    if (!this._commandScopeDepth) {
      this.RequestUpdate()
      this.RequestDiagnosticsUpdate()
      this.RequestActivityUpdate()
    }
  }

  RequestActivityUpdate() {
    if (!this._running || this._activityScheduled)
      return false
    this._activityScheduled := true
    try {
      this.Host.ScheduleActivity(this._activityPushCallback, 10)
      return true
    } catch Any {
      this._activityScheduled := false
      return false
    }
  }

  _flushActivity() {
    this._activityScheduled := false
    try {
      activity := this.Runtime.GetActivity()
      if (!activity["busy"] && this._open && this._pushScheduled) {
        this.Host.CancelScheduled()
        this._pushState()
        activity := this.Runtime.GetActivity()
      }
      if (activity["sequence"] = this._lastActivitySequence)
        return
      this._lastActivitySequence := activity["sequence"]
      this.Host.SendActivity(activity)
    } catch Any {
    }
  }

  _diagnosticNow() {
    try return this.Diagnostics.Now()
    catch Any
      return -1
  }

  _trace(stage, details:=0, startedAt:=-1, level:="debug") {
    try this.Diagnostics.Write(stage, details, startedAt, level)
    catch Any {
    }
  }

  _commandDetails(commandName, payload) {
    details := Map("command", commandName)
    try {
      if (!(payload is Map))
        return details
      for fieldName in ["requestId", "runtimeRecordId"] {
        if (payload.Has(fieldName))
          details[fieldName] := payload[fieldName]
      }
      details["requestedRevision"] := payload.Get("basedOnRevision", -1)
      details["currentRevision"] := this._commandRevision
      runtimeId := payload.Get("runtimeRecordId", "")
      record := Type(runtimeId) = "String" ? this.Runtime.Cache.GetByRuntimeId(runtimeId) : 0
      sourceId := IsObject(record) ? record.WorkspaceId : this.Runtime.Model.GetActiveWorkspaceId()
      destinationId := payload.Get("workspaceId", sourceId)
      details["sourceWorkspaceId"] := sourceId
      details["destinationWorkspaceId"] := destinationId
      details["sourceSlot"] := this.Runtime.Model.GetSlotForWorkspace(sourceId)
      details["destinationSlot"] := this.Runtime.Model.GetSlotForWorkspace(destinationId)
      if (IsObject(record))
        details["appName"] := record.ExecutableName
    } catch Any {
    }
    return details
  }

  _pushState() {
    this._pushScheduled := false
    if (!this._running || !this._open)
      return
    if (this._runtimeIsBusy() || this._commandScopeDepth || this._buildingState) {
      this.RequestUpdate()
      return
    }
    try {
      state := this.GetState()
      if (this._lastSentRevision != state["modelRevision"]) {
        this.Host.SendState(state)
        this._lastSentRevision := state["modelRevision"]
        this._syncThumbnailView(state)
      }
    } catch Error as pushError
      this.LastError := pushError.Message
  }

  _projectState() {
    runtime := this.Runtime
    if (this.UseOverviewV2)
      this._draftBasePins := Map()
    monitors := []
    rawMonitors := runtime.GetMonitors()
    for monitor in rawMonitors {
      left := monitor.Get("workLeft", monitor.Get("left", 0))
      top := monitor.Get("workTop", monitor.Get("top", 0))
      monitors.Push(Map("key", monitor["key"], "left", left, "top", top, "width", monitor["workRight"] - left, "height", monitor["workBottom"] - top, "primary", !!monitor.Get("primary", false)))
    }
    liveFocusId := runtime.CaptureOverviewFocus()
    activeWindowId := this._rootRuntimeId(liveFocusId != "" ? liveFocusId : this._capturedFocusId)
    activeWorkspaceId := runtime.Model.GetActiveWorkspaceId()
    workspaces := []
    defaults := this._slotDefaults()
    thumbnailAvailable := this._thumbnailAvailable()
    for slotId in SyntheticWorkspaceModel.GetSlotIds() {
      workspaceId := runtime.Model.GetWorkspaceIdForSlot(slotId)
      workspace := runtime.Model.GetWorkspace(workspaceId)
      slotDefaults := defaults[slotId]
      workspaceColor := this._color(workspace.CustomColor, slotDefaults["color"])
      windows := []
      hasUnsupported := false
      lastActiveId := this.UseOverviewV2 ? "" : this._lastActiveRuntimeId(workspace)
      focusRanks := Map()
      if (this.UseOverviewV2) {
        for rank, runtimeId in workspace.FocusHistory
          focusRanks[runtimeId] := rank
      }
      for record in runtime.Cache.GetByWorkspaceId(workspaceId) {
        if (!this._isPreviewRoot(record))
          continue
        unsupported := record.Classification = "unsupported"
        hasUnsupported := hasUnsupported || unsupported
        icon := ""
        if (HasMethod(this.Host, "ResolveIcon"))
          try icon := this.Host.ResolveIcon(record)
        if (Type(icon) != "String" || !RegExMatch(icon, "i)^data:image/(png|x-icon|vnd\.microsoft\.icon);base64,[A-Za-z0-9+/=\r\n]+$"))
          icon := ""
        appName := RegExReplace(record.ExecutableName, "i)\.exe$", "")
        if (appName = "")
          appName := record.WindowClass
        thumbnailAppId := ""
        thumbnailMode := ""
        if (thumbnailAvailable && !unsupported) {
          appKey := runtime.Persistence.GetThumbnailAppKey(record)
          if (appKey != "") {
            if (!this._thumbnailAppIds.Has(appKey))
              this._thumbnailAppIds[appKey] := "app-" (this._thumbnailAppIds.Count + 1)
            thumbnailAppId := this._thumbnailAppIds[appKey]
            thumbnailMode := runtime.Persistence.GetThumbnailMode(record)
          }
        }
        deferred := 0
        if (this.UseOverviewV2 && HasMethod(runtime, "GetDeferredOverviewPlacement"))
          deferred := runtime.GetDeferredOverviewPlacement(record.RuntimeRecordId)
        geometry := deferred is Map ? this._frameFields(deferred) : this._previewGeometry(record, rawMonitors)
        canPlace := this._canPlace(record)
        window := Map("runtimeRecordId", record.RuntimeRecordId, "workspaceId", workspaceId, "title", record.DisplayTitle, "appName", appName,
          "color", this._color(record.BaseColor, workspaceColor), "icon", icon, "geometry", geometry, "canPlace", canPlace,
          "thumbnailAppId", thumbnailAppId, "thumbnailMode", thumbnailMode,
          "isActive", record.RuntimeRecordId = activeWindowId, "isLastActive", workspaceId != activeWorkspaceId && record.RuntimeRecordId = lastActiveId,
          "unsupported", unsupported, "needsIdentityRule", !!record.NeedsIdentityRule, "identityReason", record.IdentityReason,
          "sessionLabel", record.IdentitySessionLabel, "saveStatus", record.IdentitySaveStatus)
        if (this.UseOverviewV2) {
          observed := record.State.Observed
          nativeFrame := observed.Get("geometry", 0)
          hasNativeFrame := this._validFrame(nativeFrame)
          window["canPlace"] := canPlace && hasNativeFrame
          window["canResize"] := window["canPlace"] && observed.Get("resizable", false) && (deferred is Map || this._sameFrame(geometry, nativeFrame))
          if (window["canPlace"])
            this._draftBasePins[record.RuntimeRecordId] := Map("sourceWorkspaceId", workspaceId, "expected", this._frameFields(nativeFrame), "preview", geometry)
          canFocus := record.Classification = "managed" && observed["visible"] && !observed["cloaked"] && !record.State.Desired.Get("minimized", observed["minimized"])
          window["focusRank"] := canFocus ? focusRanks.Get(record.RuntimeRecordId, workspace.FocusHistory.Length + Max(0, observed["stackIndex"]) + 1) : 0
        }
        windows.Push(window)
      }
      layoutName := "freeform"
      for monitorKey, layout in workspace.LayoutsByMonitor {
        layoutName := layout.Get("templateId", "freeform")
        break
      }
      workspaceView := Map("id", workspaceId, "slot", slotId, "badge", slotDefaults["badge"], "directionLabel", slotDefaults["label"],
        "label", workspace.CustomName != "" ? workspace.CustomName : slotDefaults["badge"], "color", workspaceColor, "layoutName", layoutName,
        "windowCount", windows.Length, "isActive", workspaceId = activeWorkspaceId, "hasUnsupported", hasUnsupported, "windows", windows)
      if (this.UseOverviewV2) {
        tiledMonitorKeys := []
        for monitorKey, layout in workspace.LayoutsByMonitor {
          if (layout.Get("templateId", "freeform") != "freeform")
            tiledMonitorKeys.Push(monitorKey)
        }
        workspaceView["tiledMonitorKeys"] := tiledMonitorKeys
      }
      workspaces.Push(workspaceView)
    }
    switchingEnabled := !!runtime.IsSwitchingEnabled()
    lastError := switchingEnabled ? this.LastError : this._stoppedMessage()
    if (lastError = "" && runtime.HasProp("Persistence") && IsObject(runtime.Persistence) && runtime.Persistence.LastError != "")
      lastError := "Changes are not saved. Check the workspace state file."
    state := Map("activeWorkspaceId", activeWorkspaceId, "activeWindowRuntimeId", activeWindowId, "isOpen", this._open, "overviewSessionId", this._overviewSessionId, "switchingEnabled", switchingEnabled, "moveSnap", this._moveSnap(),
      "monitors", monitors, "workspaces", workspaces, "input", this._clone(this.InputSettings), "lastError", lastError, "thumbnailCaptureAvailable", thumbnailAvailable)
    if (this.UseOverviewV2)
      state["resizeGesture"] := this.ResizeGesture
    return state
  }

  _sameFrame(first, second) {
    if (!(second is Map))
      return false
    for field in ["left", "top", "width", "height"] {
      if (first[field] != second.Get(field, ""))
        return false
    }
    return true
  }

  _frameFields(frame) => Map("left", frame["left"], "top", frame["top"], "width", frame["width"], "height", frame["height"])

  _validFrame(frame) {
    if (!(frame is Map))
      return false
    for field in ["left", "top", "width", "height"] {
      value := frame.Get(field, "")
      if (Type(value) != "Integer" || Abs(value) > 1000000 || ((field = "width" || field = "height") && value <= 0))
        return false
    }
    return true
  }

  _canPlace(record) {
    state := record.State.Observed
    return record.Classification = "managed" && record.Responsive && record.MetadataReadable && !record.SnapshotFailed && state.Get("visible", false) && !state.Get("minimized", false)
      && !state.Get("maximized", false) && !state.Get("fullscreen", false) && !state.Get("cloaked", false)
  }

  _moveSnap() {
    if (this.UseOverviewV2) {
      distance := this.OverviewSnapThreshold
      enabled := this.OverviewSnapEnabled && distance > 0
      return Map("enabled", enabled, "distance", distance, "neighborEnabled", enabled, "neighborDistance", distance)
    }
    if (IsObject(this.ReadMoveSnap)) {
      try {
        options := this.ReadMoveSnap.Call()
        if (options is Map)
          return options
      }
    }
    return Map("enabled", true, "distance", 10, "neighborEnabled", true, "neighborDistance", 20)
  }

  PublishThumbnail(runtimeRecordId, generation, dataUri) {
    if (!this._open) {
      if (this.UseOverviewV2 && dataUri = "" && HasMethod(this.Host, "ForgetThumbnail"))
        try return this.Host.ForgetThumbnail(runtimeRecordId, generation)
      return false
    }
    if (!HasMethod(this.Host, "SendThumbnail"))
      return false
    try return this.Host.SendThumbnail(this._overviewSessionId, runtimeRecordId, generation, dataUri)
    return false
  }

  _thumbnailAvailable() {
    return IsObject(this.ThumbnailCoordinator) && this.ThumbnailCoordinator.Available() && this.Runtime.HasProp("Persistence") && IsObject(this.Runtime.Persistence)
  }

  _syncThumbnailView(state) {
    if (!this._thumbnailAvailable() || !HasMethod(this.Host, "GetVisiblePreviewMonitors"))
      return
    try {
      visibleIds := Map()
      monitors := this.Host.GetVisiblePreviewMonitors()
      for workspace in state["workspaces"] {
        for preview in workspace["windows"] {
          if (preview["thumbnailAppId"] = "")
            continue
          rect := preview["geometry"]
          for monitor in monitors {
            if (rect["left"] < monitor["left"] + monitor["width"] && rect["left"] + rect["width"] > monitor["left"] && rect["top"] < monitor["top"] + monitor["height"] && rect["top"] + rect["height"] > monitor["top"]) {
              visibleIds[preview["runtimeRecordId"]] := true
              break
            }
          }
        }
      }
      this.ThumbnailCoordinator.SetPreviewVisible(visibleIds)
      this._thumbnailViewIds := visibleIds
    }
  }

  _setThumbnailMode(runtimeRecordId, mode) {
    if (!this._thumbnailAvailable())
      throw Error("Window thumbnails are unavailable on this installation.")
    record := this._requireRecord(runtimeRecordId)
    if (record.Classification != "managed" || !this._isPreviewRoot(record) || !this._thumbnailViewIds.Has(runtimeRecordId))
      throw ValueError("Select a visible application from the overview.")
    if (this.Runtime.Persistence.SaveThumbnailMode(record, mode)) {
      try this.ThumbnailCoordinator.RefreshPolicies()
      this.RequestUpdate()
    }
  }

  _stoppedMessage() {
    return "Workspace switching is stopped. Restore the windows or reload the app."
  }

  _previewGeometry(record, monitors) {
    observed := record.State.Observed
    desired := record.State.Desired
    geometry := desired.Get("geometry", observed.Get("geometry", Map()))
    if (record.Classification != "unsupported" && record.WorkspaceId = this.Runtime.Model.GetActiveWorkspaceId() && !observed.Get("minimized", false))
      geometry := observed.Get("geometry", geometry)
    if (!(geometry is Map) || !geometry.Has("width") || !geometry.Has("height") || geometry["width"] <= 0 || geometry["height"] <= 0)
      geometry := Map("left", 0, "top", 0, "width", 320, "height", 200)
    if (!monitors.Length)
      return this._clone(geometry)
    for monitor in monitors {
      if (geometry["left"] < monitor["workRight"] && geometry["left"] + geometry["width"] > monitor["workLeft"] && geometry["top"] < monitor["workBottom"] && geometry["top"] + geometry["height"] > monitor["workTop"])
        return this._clone(geometry)
    }
    if (desired.Get("placement", 0) is Map)
      return SyntheticWorkspaceGeometry.Resolve(desired["placement"], monitors)["geometry"]
    return SyntheticWorkspaceGeometry.Clamp(geometry, SyntheticWorkspaceGeometry.FindMonitorForRect(geometry, monitors))
  }

  _isPreviewRoot(record) {
    return (record.Classification = "managed" || record.Classification = "unsupported") && !record.OwnerHwnd && (!record.RootOwnerHwnd || record.RootOwnerHwnd = record.Hwnd)
  }

  _rootRuntimeId(runtimeId) {
    record := this.Runtime.Cache.GetByRuntimeId(runtimeId)
    if (!IsObject(record))
      return ""
    rootRecord := this.Runtime.Cache.GetByHwnd(record.RootOwnerHwnd)
    return IsObject(rootRecord) && this._isPreviewRoot(rootRecord) ? rootRecord.RuntimeRecordId : record.RuntimeRecordId
  }

  _lastActiveRuntimeId(workspace) {
    for runtimeId in workspace.FocusHistory {
      record := this.Runtime.Cache.GetByRuntimeId(runtimeId)
      if (IsObject(record) && record.WorkspaceId = workspace.Id && this._isPreviewRoot(record))
        return runtimeId
    }
    return ""
  }

  _requireRecord(runtimeId) {
    record := this.Runtime.Cache.GetByRuntimeId(runtimeId)
    if (!IsObject(record) || record.WorkspaceId = "" || (record.Classification != "managed" && record.Classification != "owned-dialog" && record.Classification != "unsupported"))
      throw ValueError("The selected window is no longer available")
    this.Runtime.Model.GetWorkspace(record.WorkspaceId)
    return record
  }

  _validateCommand(commandName, payload) {
    requiredKeys := ["requestId", "basedOnRevision"]
    switch commandName {
      case "GetWorkspaceOverviewState":
        requiredKeys := []
      case "SwitchWorkspace":
        requiredKeys.Push("workspaceId")
      case "FocusWorkspaceWindow":
        requiredKeys.Push("runtimeRecordId")
      case "MoveWorkspaceWindow":
        requiredKeys.Push("workspaceId", "runtimeRecordId")
        if (this.UseOverviewV2)
          requiredKeys.Push("overviewSessionId", "placement")
      case "ResizeWorkspaceWindow":
        if (!this.UseOverviewV2)
          throw ValueError("Resizing in the overview is off")
        requiredKeys.Push("workspaceId", "runtimeRecordId", "overviewSessionId", "resize")
      case "SetWorkspaceThumbnailMode":
        requiredKeys.Push("runtimeRecordId", "thumbnailMode")
      case "CloseWorkspaceOverview":
      default:
        throw ValueError("Unknown overview command")
    }
    for keyName, value in payload {
      if (commandName = "GetWorkspaceOverviewState" && keyName = "requestId")
        continue
      if (commandName = "MoveWorkspaceWindow" && keyName == "placement")
        continue
      allowed := false
      for requiredKey in requiredKeys {
        if (keyName == requiredKey)
          allowed := true
      }
      if (!allowed)
        throw ValueError("The overview command contains an unknown field")
    }
    for requiredKey in requiredKeys {
      if (!payload.Has(requiredKey))
        throw ValueError("The overview command is missing " requiredKey)
    }
    if (payload.Has("requestId") && (Type(payload["requestId"]) != "String" || !RegExMatch(payload["requestId"], "^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$")))
      throw ValueError("The overview request ID is invalid")
    if (payload.Has("basedOnRevision") && (Type(payload["basedOnRevision"]) != "Integer" || payload["basedOnRevision"] < 0))
      throw ValueError("The overview revision is invalid")
    for referenceName in ["workspaceId", "runtimeRecordId"] {
      if (payload.Has(referenceName) && (Type(payload[referenceName]) != "String" || StrLen(payload[referenceName]) > 128 || payload[referenceName] = ""))
        throw ValueError("The overview " referenceName " is invalid")
    }
    if (payload.Has("thumbnailMode") && !SyntheticWorkspaceStateSchema.IsThumbnailMode(payload["thumbnailMode"]))
      throw ValueError("The thumbnail mode is invalid")
  }

  _placementForView(placement, viewMonitor) {
    if (!(placement is Map) || placement.Count != 5 || Type(placement.Get("monitorKey", 0)) != "String" || StrLen(placement["monitorKey"]) > 1024)
      throw ValueError("The drop position is invalid")
    for field in ["left", "top", "width", "height"] {
      value := placement.Get(field, "")
      if (Type(value) != "Integer" || Abs(value) > 1000000 || ((field = "width" || field = "height") && value <= 0))
        throw ValueError("The drop position is invalid")
    }
    if (!(viewMonitor is Map) || placement["monitorKey"] == "" || placement["monitorKey"] !== viewMonitor.Get("key", ""))
      throw ValueError("The drop monitor changed. Open the overview again")
    pinnedPlacement := placement.Clone()
    pinnedPlacement["workLeft"] := viewMonitor["workLeft"]
    pinnedPlacement["workTop"] := viewMonitor["workTop"]
    pinnedPlacement["workRight"] := viewMonitor["workLeft"] + viewMonitor["workWidth"]
    pinnedPlacement["workBottom"] := viewMonitor["workTop"] + viewMonitor["workHeight"]
    return pinnedPlacement
  }

  _resizeForView(payload, viewMonitor) {
    if (!this.UseOverviewV2 || this.ResizeGesture = "off")
      throw ValueError("Resizing in the overview is off")
    resize := payload["resize"]
    if (!(resize is Map) || resize.Count != 6 || !resize.Has("expected"))
      throw ValueError("The resize frame is invalid")
    expected := resize["expected"]
    if (!this._validFrame(expected) || expected.Count != 4)
      throw ValueError("The original window frame is invalid")
    target := resize.Clone()
    target.Delete("expected")
    pinned := this._placementForView(target, viewMonitor)
    pinned["expected"] := expected.Clone()
    return pinned
  }

  _requireOverviewSession(payload) {
    if (Type(payload["overviewSessionId"]) != "Integer" || payload["overviewSessionId"] != this._overviewSessionId)
      throw ValueError("The overview session changed. Try again")
  }

  _reply(ok, requestId, errorCode:="", errorMessage:="", state:=0) {
    if (!IsObject(state))
      state := this.GetState(this._handlingCommand)
    reply := Map("ok", !!ok, "requestId", requestId, "modelRevision", state["modelRevision"], "state", state)
    if (!ok)
      reply["error"] := Map("code", errorCode, "message", errorMessage)
    return reply
  }

  _rememberReply(requestId, fingerprint, reply) {
    startedAt := this._diagnosticNow()
    if (!this._requestReplies.Has(requestId))
      this._requestOrder.Push(requestId)
    this._requestReplies[requestId] := this._clone(reply)
    this._trace("overview.reply-cache", Map("requestId", requestId), startedAt)
    this._requestFingerprints[requestId] := fingerprint
    if (this._requestOrder.Length > 128) {
      oldRequestId := this._requestOrder.RemoveAt(1)
      this._requestReplies.Delete(oldRequestId)
      this._requestFingerprints.Delete(oldRequestId)
    }
    return reply
  }

  _requireRunning() {
    if (!this._running)
      throw Error("The workspace overview is not running")
  }

  _color(value, fallback) {
    value := LTrim("" value, "#")
    return RegExMatch(value, "i)^[0-9a-f]{6}$") ? "#" StrUpper(value) : fallback
  }

  _slotDefaults() {
    return SyntheticWorkspaceSettingsDescriptor.GetSlotInfo()
  }

  _json(value) {
    return jsongo.Stringify(value)
  }

  _clone(value) {
    if (value is Map) {
      result := Map()
      for propertyName, propertyValue in value
        result[propertyName] := this._clone(propertyValue)
      return result
    }
    if (value is Array) {
      result := []
      for item in value
        result.Push(this._clone(item))
      return result
    }
    return value
  }
}
