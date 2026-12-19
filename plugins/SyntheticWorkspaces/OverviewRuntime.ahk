#Include WorkspaceGeometry.ahk
#Include WorkspaceTiles.ahk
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
    ; Called with a text when a toggle that had to wait could not run.
    this.OnDeferredError := 0
    ; The platform timer for that wait: called with (callback, periodMs), 0 stops it.
    this.SetWaitTimer := 0
    ; The toggle that waits for the running action: "open", "close" or "".
    this._waitingToggle := ""
    this._waitingToggleSince := 0
    this._waitingToggleTimer := this._runWaitingToggle.Bind(this)
    this.SettingsService := 0
    this._thumbnailAppIds := Map()
    this._thumbnailViewIds := Map()
    this._borderColors := Map()
    this.LastError := ""
    this._running := false
    this._open := false
    this._overviewSessionId := 0
    this._draft := Map()
    this._layoutDraft := Map()
    ; True after the draft was refused on exit. The next Close then leaves without the draft, so a bad draft never locks the overview.
    this._exitRefused := false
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
    this.Host.CanRunCommand := this._canRunViewCommand.Bind(this)
    this._running := true
    return true
  }

  Stop() {
    if (!this._running)
      return false
    this._cancelWaitingToggle()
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

  ; Change the view host, for example to the separate overview process or back to the local WebView. Only while the overview is closed.
  UseHost(host) {
    if (this._open || this._commandScopeDepth || !IsObject(host))
      return false
    if (host = this.Host)
      return true
    host.OnCommandStarted := this._beginCommandScope.Bind(this)
    host.OnCommandFinished := this._endCommandScope.Bind(this)
    host.CanRunCommand := this._canRunViewCommand.Bind(this)
    this.Host := host
    return true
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
    this._setRuntimeOverviewOpen(true)
    this._trace("overview.open", Map("result", "requested"))
    try {
      try this.Host.SendDiagnostics(this.Diagnostics.GetSnapshot())
      this.Host.SendActivity(this.Runtime.GetActivity())
      state := this.GetState(true)
      if (this.UseOverviewV2 && this._thumbnailAvailable() && HasMethod(this.Host, "SetWarmThumbnailReader"))
        this.Host.SetWarmThumbnailReader(this._readWarmThumbnailGeneration.Bind(this))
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

  ; The key can come while a switch or an overview command still ends. Then the toggle waits for it instead of failing.
  Toggle() {
    if (this._running && this._mustWaitForAction() && (!this._open || this.Runtime.IsSwitchingEnabled())) {
      if (this._waitingToggle = "") {
        this._waitingToggle := this._open ? "close" : "open"
        this._waitingToggleSince := A_TickCount
        this._trace("overview.toggle", Map("result", "waiting", "operation", this._waitingToggle))
        this._setWaitTimer(25)
      }
      return false
    }
    this._cancelWaitingToggle()
    return this._open ? this.ApplyAndHide() : this.Show()
  }

  ; False while another thread is inside the engine. A view command interrupts that thread, so it cannot wait here; the view asks again.
  _canRunViewCommand() {
    if (this._handlingCommand || this._buildingState || this._runtimeIsBusy())
      return false
    return !HasMethod(this.Runtime, "IsDeliveringWindowEvents") || !this.Runtime.IsDeliveringWindowEvents()
  }

  ; Many window events can wait on a loaded computer. Deliver them for a short time.
  _settleWindowEvents() {
    startedAt := A_TickCount
    loop {
      if (this.Runtime.DrainPendingWindowEvents())
        return true
      if (A_TickCount - startedAt >= 300)
        return false
    }
  }

  _mustWaitForAction() => this._commandScopeDepth || this._handlingCommand || this._buildingState || this._runtimeIsBusy()

  _cancelWaitingToggle() {
    this._waitingToggle := ""
    this._setWaitTimer(0)
  }

  _setWaitTimer(periodMs) {
    if (IsObject(this.SetWaitTimer))
      this.SetWaitTimer.Call(this._waitingToggleTimer, periodMs)
  }

  _runWaitingToggle() {
    operation := this._waitingToggle
    expired := A_TickCount - this._waitingToggleSince > 8000
    if (this._running && operation != "" && !expired && this._mustWaitForAction())
      return
    this._cancelWaitingToggle()
    ; The action that ran meanwhile can already have opened or closed the overview.
    if (!this._running || operation = "" || (operation = "open") = !!this._open)
      return
    try {
      if (expired)
        throw Error("The running workspace action did not finish in time")
      operation = "open" ? this.Show() : this.ApplyAndHide()
    } catch Error as toggleError {
      reason := SyntheticWorkspaceDiagnostics.SafeText(toggleError.Message)
      this._trace("overview.toggle", Map("result", "failed", "operation", operation, "reason", reason), -1, "warning")
      if (IsObject(this.OnDeferredError))
        try this.OnDeferredError.Call(reason)
    }
  }

  ApplyAndHide() => this.UseOverviewV2 ? this._applyNativeOverviewExit() : this.Hide()

  ApplyAndSwitch(workspaceId) => this._applyNativeOverviewExit(workspaceId)

  _applyNativeOverviewExit(workspaceId:="") {
    if (!this._open)
      return false
    if (workspaceId = "" && !this.Runtime.IsSwitchingEnabled())
      return this._close(false)
    if (this._commandScopeDepth || this._runtimeIsBusy())
      throw Error("Wait for the current workspace action to finish")
    context := Map("command", workspaceId = "" ? "CloseWorkspaceOverview" : "SwitchWorkspace")
    transition := 0
    this._beginCommandScope()
    try {
      if (workspaceId != "" || this._hasDraft())
        transition := this._beginDesktopTransition(context, workspaceId)
      return this._exitV2(workspaceId, "", context, transition)
    }
    catch Error as exitError {
      this.LastError := this.Runtime.IsSwitchingEnabled() ? SyntheticWorkspaceDiagnostics.SafeText(exitError.Message) : this._stoppedMessage()
      this._dismissStoppedOverview(transition)
      throw Error(this.LastError)
    }
    finally {
      this._finishDesktopTransition(transition, false)
      this._endCommandScope()
    }
  }

  HandleInput(action, keyId:="") {
    if (!this._open)
      return false
    ; A direction alone selects a window. With "space-" it selects a workspace, with "move-" it moves the window, with "send-" it sends the window to the next workspace.
    if (!RegExMatch(action, "^(?:(?:space|move|send)-)?(?:north|south|west|east)$|^(?:confirm|back)$"))
      throw ValueError("Unknown overview input action")
    this._trace("overview.input", Map("action", action, "keyId", keyId, "result", "received"))
    this.Host.SendInput(action, keyId)
    return true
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

  GetSelfTestState() => this._lastState is Map ? this._clone(this._lastState) : 0

  GetState(profile:=false, revisionOnly:=false) {
    if (this._runtimeIsBusy() || this._buildingState) {
      if (IsObject(this._lastState))
        return this._clone(this._lastState)
      throw Error("Wait for the workspace switch to finish")
    }
    this._buildingState := true
    pausesBackground := HasMethod(this.Runtime, "BeginOverviewCommand")
    if (pausesBackground)
      this.Runtime.BeginOverviewCommand()
    try return this._buildState(profile, revisionOnly)
    finally {
      this._buildingState := false
      if (pausesBackground)
        this.Runtime.EndOverviewCommand()
    }
  }

  _buildState(profile, revisionOnly:=false) {
    startedAt := profile ? this._diagnosticNow() : -1
    state := this._projectState()
    if (this.UseOverviewV2) {
      this._draftBaseState := state
      state := this._projectDraft(state)
    }
    if (profile)
      this._trace("overview.project", Map("count", this.Runtime.Cache.Count()), startedAt)
    return this._publishSnapshot(state, profile, revisionOnly)
  }

  _publishSnapshot(state, profile, revisionOnly:=false) {
    startedAt := profile ? this._diagnosticNow() : -1
    commandFingerprint := this._commandFingerprint(state)
    if (commandFingerprint != this._lastCommandFingerprint) {
      this._commandRevision += 1
      this._lastCommandFingerprint := commandFingerprint
    }
    state["commandRevision"] := this._commandRevision
    if (revisionOnly) {
      if (profile)
        this._trace("overview.revision", Map("currentRevision", this._commandRevision), startedAt)
      return state
    }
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
      if (this.UseOverviewV2) {
        workspaceCommand["tiledMonitorKeys"] := workspace["tiledMonitorKeys"]
        if (state.Get("tileEditingEnabled", false))
          workspaceCommand["tileLayouts"] := workspace.Get("tileLayouts", [])
      }
      workspaces.Push(workspaceCommand)
    }
    commandState := Map("isOpen", state["isOpen"], "overviewSessionId", state["overviewSessionId"], "switchingEnabled", state["switchingEnabled"], "workspaces", workspaces)
    if (this.UseOverviewV2) {
      commandState["resizeGesture"] := state["resizeGesture"], commandState["draftRevision"] := this._draftRevision
      commandState["tileEditingEnabled"] := state.Get("tileEditingEnabled", false)
    }
    return this._json(commandState)
  }

  HandleCommand(commandName, payload:=0, viewMonitor:=0) {
    if (commandName = "GetWorkspaceOverviewState")
      return this._handleCommand(commandName, payload)
    stage := this._isDraftStage(commandName)
    if (this._handlingCommand || this._buildingState) {
      this._trace("command.refused", Map("command", commandName, "errorCode", "workspace-busy", "requestId", payload is Map ? payload.Get("requestId", "") : ""))
      return this._reply(false, payload is Map ? payload.Get("requestId", "") : "", "workspace-busy", "Wait for the overview command to finish", stage ? this._draftReplyState() : 0)
    }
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
      if (reply["ok"] && (commandName = "ResizeWorkspaceWindow" || commandName = "StageWorkspaceLayout"))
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
    transition := 0
    try {
      this._requireRunning()
      if (!(payload is Map))
        throw ValueError("The overview command must contain a JSON object")
      this._validateCommand(commandName, payload)
      if (commandName = "SetWindowOutlineColor" || commandName = "SetWorkspaceAppearance")
        this._requireOverviewSession(payload)
      placement := payload.Has("placement") ? this._placementForView(payload["placement"], viewMonitor) : 0
      if (commandName = "GetWorkspaceOverviewState")
        return this._reply(true, requestId)
      requestFingerprint := commandName "|" this._json(payload)
      if (commandName = "SetWindowOutlineColor") {
        if (!(viewMonitor is Map))
          throw ValueError("Select a window in this monitor view")
        requestFingerprint .= "|view:" viewMonitor["key"]
      }
      if (this._requestReplies.Has(requestId)) {
        if (this._requestFingerprints[requestId] != requestFingerprint)
          return this._reply(false, requestId, "request-id-reused", "This request ID was already used for another command")
        return this._clone(this._requestReplies[requestId])
      }
      if (!this._open)
        return this._rememberReply(requestId, requestFingerprint, this._reply(false, requestId, "overview-closed", "The workspace overview is closed"))
      if (this._runtimeIsBusy())
        return this._reply(false, requestId, "workspace-busy", "Wait for the workspace switch to finish")
      context := Map("requestId", requestId, "command", commandName)
      if (this.UseOverviewV2 && this.Runtime.IsSwitchingEnabled()
        && (commandName = "SwitchWorkspace" || commandName = "FocusWorkspaceWindow" || (commandName = "CloseWorkspaceOverview" && this._hasDraft())))
        transition := this._beginDesktopTransition(context, this._transitionDestination(commandName, payload))
      if (commandName != "CloseWorkspaceOverview") {
        if (!this.Runtime.IsSwitchingEnabled() && commandName != "SetWorkspaceAppearance")
          return this._rememberReply(requestId, requestFingerprint, this._reply(false, requestId, "workspace-stopped", this._stoppedMessage()))
        ; Under the cover, events that still wait after a short time do not stop the exit: the switch reads its windows again, and a refusal only shows the overview again.
        if (commandName != "SetWorkspaceAppearance" && !(IsObject(transition) ? this._settleWindowEvents() || true : this.Runtime.DrainPendingWindowEvents()))
          return this._reply(false, requestId, "workspace-busy", "Wait for the workspace window updates to finish")
        if (!this.Runtime.IsSwitchingEnabled() && commandName != "SetWorkspaceAppearance")
          return this._rememberReply(requestId, requestFingerprint, this._reply(false, requestId, "workspace-stopped", this._stoppedMessage()))
        ; An exit needs only the command revision. The full snapshot is the slowest script work before a switch.
        state := this.GetState(commandName != "SetWorkspaceAppearance", IsObject(transition))
        if (payload["basedOnRevision"] != state["commandRevision"])
          return this._rememberReply(requestId, requestFingerprint, this._reply(false, requestId, "stale-revision", "The workspace state changed. Select the item again"))
      }
      if (this.UseOverviewV2 && commandName = "CloseWorkspaceOverview" && this.Runtime.IsSwitchingEnabled() && payload["basedOnRevision"] != this.GetState(false, IsObject(transition))["commandRevision"])
        return this._reply(false, requestId, "stale-revision", "The workspace state changed. Try again")
      switch commandName {
        case "SwitchWorkspace":
          if (this.UseOverviewV2)
            this._exitV2(payload["workspaceId"], "", context, transition)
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
            this._exitV2(IsObject(edit) ? edit["workspaceId"] : record.WorkspaceId, record.RuntimeRecordId, context, transition)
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
        case "SetWindowOutlineColor":
          record := this._requireRecord(payload["runtimeRecordId"])
          if (record.Classification != "managed" || !this._isPreviewRoot(record) || !this._outlineCardOnMonitor(record, state, viewMonitor))
            throw ValueError("Select a managed window in this monitor view")
          if (this.Runtime.Persistence.SaveOutlineColor(record, payload["color"]))
            this.RequestUpdate()
        case "SetWorkspaceAppearance":
          request := Map("workspaceId", payload["workspaceId"], "customName", payload["customName"], "customColor", payload["customColor"])
          if (payload.Has("wallpaper"))
            request["wallpaper"] := payload["wallpaper"]
          result := this.SettingsService.SaveAppearance(request)
          if (!result["ok"])
            throw ValueError(result["error"])
          this.RequestUpdate()
          ; The host opens the file dialog after this command returns to the view, and calls back with the chosen file.
          if (payload.Get("pickWallpaper", false))
            this.Host.PickPictureFile(this._acceptPickedWallpaper.Bind(this, payload["workspaceId"], payload["overviewSessionId"]))
        case "CloseWorkspaceOverview":
          if (this.UseOverviewV2)
            this._exitV2("", "", context, transition)
          else this._close(true, requestId)
      }
      this.LastError := ""
      return this._rememberReply(requestId, requestFingerprint, this._reply(true, requestId))
    } catch Error as commandError {
      this.LastError := this.Runtime.IsSwitchingEnabled() ? SyntheticWorkspaceDiagnostics.SafeText(commandError.Message) : this._stoppedMessage()
      this._dismissStoppedOverview(transition)
      reply := this._reply(false, Type(requestId) = "String" ? requestId : "", "command-rejected", this.LastError)
      if (requestFingerprint != "")
        return this._rememberReply(requestId, requestFingerprint, reply)
      return reply
    } finally this._finishDesktopTransition(transition, false)
  }

  ; Saves the picture file chosen in the host dialog as the desktop picture of the workspace. The overview must still be open in the same session.
  _acceptPickedWallpaper(workspaceId, overviewSessionId, picked) {
    if (picked = "" || !this._open || !this.Runtime.IsSwitchingEnabled())
      return
    try {
      if (overviewSessionId != this._overviewSessionId)
        return
      workspace := this.Runtime.Model.GetWorkspace(workspaceId)
      result := this.SettingsService.SaveAppearance(Map("workspaceId", workspaceId, "customName", workspace.CustomName, "customColor", workspace.CustomColor, "wallpaper", picked))
      if (!result["ok"])
        throw ValueError(result["error"])
      this.RequestUpdate()
    } catch Error as pickError {
      this.LastError := SyntheticWorkspaceDiagnostics.SafeText(pickError.Message)
      try this.Runtime._trace("wallpaper.pick-failed", Map(), -1, "warning", Map("reason", SyntheticWorkspaceDiagnostics.SafeText(pickError.Message " in " pickError.What " line " pickError.Line)))
    }
  }

  _close(restoreFocus, requestId:="", keepTransition:=false) {
    capturedFocusId := this._capturedFocusId
    this._capturedFocusId := ""
    this._open := false
    this._exitRefused := false
    this._draft.Clear()
    this._borderColors.Clear()
    this._layoutDraft.Clear()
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
    try this.Host.Hide(keepTransition)
    catch Error as hostError {
      if (!IsObject(closeError))
        closeError := hostError
    }
    try this._notifyOpenChanged(false)
    catch Error as inputError {
      if (!IsObject(closeError))
        closeError := inputError
    }
    details := Map("result", IsObject(closeError) ? "failed" : "closed", "operation", restoreFocus ? "restore-focus" : "selection")
    if (requestId != "")
      details["requestId"] := requestId
    if (restoreFocus) {
      try {
        if (!this.Runtime.RestoreOverviewFocus(capturedFocusId, Map("requestId", requestId)))
          details["reason"] := "Focus was not requested or not accepted"
      } catch Error as focusError
        details["reason"] := SyntheticWorkspaceDiagnostics.SafeText(focusError.Message)
    }
    this._trace("overview.close", details)
    this._setRuntimeOverviewOpen(false)
    this.RequestDiagnosticsUpdate()
    this.RequestActivityUpdate()
    if (IsObject(closeError))
      throw closeError
    return true
  }

  _setRuntimeOverviewOpen(open) {
    if (HasMethod(this.Runtime, "SetOverviewOpen"))
      try this.Runtime.SetOverviewOpen(open)
  }

  _dismissStoppedOverview(transition) {
    if (!this._open || !this.UseOverviewV2 || this.Runtime.IsSwitchingEnabled())
      return
    ; Hide cancels the transition. Do not send a later completion that reveals the old view.
    if (IsObject(transition))
      transition.Finished := true
    try this._close(false)
  }

  _transitionDestination(commandName, payload) {
    if (commandName = "SwitchWorkspace")
      return payload["workspaceId"]
    if (commandName = "FocusWorkspaceWindow") {
      runtimeRecordId := payload["runtimeRecordId"]
      edit := this._draft.Get(runtimeRecordId, 0)
      record := this.Runtime.Cache.GetByRuntimeId(runtimeRecordId)
      return IsObject(edit) ? edit["workspaceId"] : (IsObject(record) ? record.WorkspaceId : "")
    }
    return ""
  }

  _beginDesktopTransition(context, workspaceId:="") {
    if (!this.UseOverviewV2 || !HasMethod(this.Host, "BeginDesktopTransition") || !HasMethod(this.Host, "FinishDesktopTransition"))
      return 0
    ; OverviewMotion=off: no cover. The open overview hides the window moves, and it closes at once when the windows are in place.
    if (this.Host.HasProp("MotionMode") && this.Host.MotionMode = "off")
      return 0
    sessionId := this._overviewSessionId
    startedAt := this._diagnosticNow()
    if (HasMethod(this.Host, "StartDesktopTransition") && this.Runtime.HasProp("AwaitCover")) {
      if (!this.Host.StartDesktopTransition(workspaceId))
        throw Error("The desktop transition could not start. The workspace was not changed.")
      transition := {Context: context, BlackAt: startedAt, Finished: false, Pending: true, StartedAt: startedAt, SessionId: sessionId}
      this.Runtime.AwaitCover := this._awaitDesktopTransition.Bind(this, transition)
      return transition
    }
    ready := false
    canGuard := HasMethod(this.Runtime, "SetOverviewTransitionPending")
    if (canGuard)
      this.Runtime.SetOverviewTransitionPending(true)
    try {
      try ready := this.Host.BeginDesktopTransition(workspaceId, this._thumbnailAvailable() ? this._readWarmThumbnailGeneration.Bind(this) : 0)
    } finally {
      if (canGuard)
        this.Runtime.SetOverviewTransitionPending(false)
    }
    details := context.Clone()
    details["result"] := ready ? "ready" : "unavailable"
    if (!ready && this.Host.HasProp("LastError"))
      details["reason"] := SyntheticWorkspaceDiagnostics.SafeText(this.Host.LastError)
    zoom := this.Host.HasProp("DesktopTransitionMode") && this.Host.DesktopTransitionMode = "zoom"
    this._trace(zoom ? "overview.transition.cover" : "overview.transition.black", details, startedAt, ready ? "debug" : "error")
    if (!ready || !this._open || !this._running || sessionId != this._overviewSessionId) {
      if (ready)
        try this.Host.FinishDesktopTransition(false)
      if (this._open && this._running && sessionId = this._overviewSessionId && context["command"] = "CloseWorkspaceOverview"
        && ((!this._draft.Count && !this._layoutDraft.Count) || this._exitRefused || !this.Runtime.IsSwitchingEnabled()))
        return 0
      throw Error("The desktop transition could not start. The workspace was not changed.")
    }
    return {Context: context, BlackAt: this._diagnosticNow(), Finished: false, Pending: false}
  }

  ; The switch calls this after its preparation and before it moves a window. False: the desktop is not covered, and no window may move.
  _awaitDesktopTransition(transition) {
    if (!transition.Pending)
      return true
    transition.Pending := false
    ready := false
    try ready := this.Host.AwaitDesktopTransition()
    details := transition.Context.Clone()
    details["result"] := ready ? "ready" : "unavailable"
    if (!ready && this.Host.HasProp("LastError"))
      details["reason"] := SyntheticWorkspaceDiagnostics.SafeText(this.Host.LastError)
    this._trace("overview.transition.cover", details, transition.StartedAt, ready ? "debug" : "error")
    transition.BlackAt := this._diagnosticNow()
    return ready && this._open && this._running && transition.SessionId = this._overviewSessionId
  }

  _finishDesktopTransition(transition, success) {
    if (!IsObject(transition) || transition.Finished)
      return
    transition.Finished := true
    if (this.Runtime.HasProp("AwaitCover"))
      this.Runtime.AwaitCover := 0
    revealed := false
    try revealed := this.Host.FinishDesktopTransition(success)
    details := transition.Context.Clone()
    details["result"] := success ? "desktop" : "overview"
    details["success"] := !!revealed
    if (!revealed && this.Host.HasProp("LastError"))
      details["reason"] := SyntheticWorkspaceDiagnostics.SafeText(this.Host.LastError)
    this._trace("overview.transition.hold", details, transition.BlackAt, revealed ? "debug" : "error")
  }

  ; A Close without draft changes moves no windows, so it needs no black or zoom cover. A refused draft is discarded on the next Close, so it needs none either.
  _hasDraft() => (this._draft.Count || this._layoutDraft.Count) && !this._exitRefused

  _exitV2(workspaceId, focusRuntimeId, context, transition:=0) {
    closing := workspaceId = ""
    ; A Close that started no transition restores focus itself. Only a failed transition start skips the focus request.
    transitionSkipped := closing && !IsObject(transition) && !this._hasDraft()
    if (closing && this._exitRefused && (this._draft.Count || this._layoutDraft.Count)) {
      details := context.Clone()
      details["windowCount"] := this._draft.Count
      details["layoutCount"] := this._layoutDraft.Count
      this._trace("overview.draft-discarded", details, -1, "warn")
      this._draft.Clear()
      this._layoutDraft.Clear()
    }
    if (closing && ((!this._draft.Count && !this._layoutDraft.Count) || !this.Runtime.IsSwitchingEnabled())) {
      restoreFocus := IsObject(transition) || transitionSkipped || !HasMethod(this.Host, "BeginDesktopTransition")
      try return this._close(restoreFocus, context.Get("requestId", ""), IsObject(transition))
      finally this._finishDesktopTransition(transition, true)
    }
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
    present := IsObject(transition) ? this._finishDesktopTransition.Bind(this, transition, true) : 0
    hasDraft := this._draft.Count || this._layoutDraft.Count
    try {
      if (this._layoutDraft.Count)
        committed := this.Runtime.ApplyOverviewDraft(workspaceId, this._clone(this._draft), focusRuntimeId, false, context, this._clone(this._layoutDraft), present)
      else if (this._draft.Count)
        committed := this.Runtime.ApplyOverviewDraft(workspaceId, this._clone(this._draft), focusRuntimeId, false, context, 0, present)
      else if (focusRuntimeId != "")
        committed := this.Runtime.FocusWorkspaceWindow(focusRuntimeId, context, present)
      else committed := this.Runtime.SwitchWorkspace(workspaceId, context, present)
    } catch Error as applyError {
      if (hasDraft)
        this._exitRefused := true
      throw hasDraft ? Error(applyError.Message ". Close the overview again to discard the changes") : applyError
    }
    if (!committed) {
      if (hasDraft)
        this._exitRefused := true
      throw Error(hasDraft ? "Window changes could not be applied. Close the overview again to discard the changes" : "The workspace could not be changed. The overview is still open")
    }
    try return this._close(false, context.Get("requestId", ""), IsObject(transition))
    finally this._finishDesktopTransition(transition, true)
  }

  _isDraftStage(commandName) {
    return this.UseOverviewV2 && (commandName = "MoveWorkspaceWindow" || commandName = "ResizeWorkspaceWindow" || commandName = "StageWorkspaceLayout")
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
      layoutCommand := commandName = "StageWorkspaceLayout"
      isResize := commandName = "ResizeWorkspaceWindow"
      target := layoutCommand ? this._tileMonitor(payload, viewMonitor) : isResize ? this._resizeForView(payload, viewMonitor) : this._placementForView(payload["placement"], viewMonitor)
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
      if (layoutCommand)
        this._stageLayoutDraft(payload, state, target, viewMonitor)
      else
        this._stageDraftFrame(payload["runtimeRecordId"], payload["workspaceId"], target, state, viewMonitor, isResize)
      ; A changed draft gets a new apply attempt before Close discards it.
      this._exitRefused := false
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

  _tileEditingEnabled() => this.UseOverviewV2 && this.Runtime.HasProp("TilingEnabled") && !!this.Runtime.TilingEnabled && HasMethod(this.Runtime, "GetOverviewTileRoot")

  _tileMonitor(payload, viewMonitor) {
    monitorKey := payload["monitorKey"]
    if (!(viewMonitor is Map) || Type(monitorKey) != "String" || monitorKey = "" || StrLen(monitorKey) > 1024 || monitorKey !== viewMonitor.Get("key", ""))
      throw ValueError("The tile monitor changed. Open the overview again")
    return Map("key", monitorKey, "workLeft", viewMonitor["workLeft"], "workTop", viewMonitor["workTop"],
      "workRight", viewMonitor["workLeft"] + viewMonitor["workWidth"], "workBottom", viewMonitor["workTop"] + viewMonitor["workHeight"])
  }

  _viewTileRoot(workspace, monitorKey) {
    for layout in workspace.Get("tileLayouts", []) {
      if (layout["monitorKey"] == monitorKey)
        return layout["root"]
    }
    return 0
  }

  _viewTileMode(workspace, monitorKey) {
    for layout in workspace.Get("tileLayouts", []) {
      if (layout["monitorKey"] == monitorKey)
        return layout.Get("mode", "overlap")
    }
    return "overlap"
  }

  _stageLayoutDraft(payload, state, monitor, viewMonitor) {
    monitorKey := monitor["key"]
    if (!(payload["updates"] is Array) || !payload["updates"].Length || payload["updates"].Length > 2)
      throw ValueError("Select one or two workspaces on this monitor")
    workspaces := Map()
    cards := Map()
    otherMonitorTiles := Map()
    for workspace in state["workspaces"] {
      workspaceId := workspace["id"]
      workspaces[workspaceId] := workspace
      for card in workspace["windows"]
        cards[card["runtimeRecordId"]] := {WorkspaceId: workspaceId, Card: card}
      for layout in workspace.Get("tileLayouts", []) {
        if (layout["monitorKey"] == monitorKey)
          continue
        layoutTiles := Map()
        SyntheticWorkspaceTiles.Validate(layout["root"], layoutTiles)
        for runtimeId in layoutTiles
          otherMonitorTiles[runtimeId] := true
      }
    }

    movedId := ""
    movedTo := ""
    placement := 0
    if (payload.Has("move")) {
      request := payload["move"]
      if (!(request is Map) || !request.Has("runtimeRecordId") || !request.Has("workspaceId") || request.Count != (request.Has("placement") ? 3 : 2))
        throw ValueError("The moved window is invalid")
      movedId := request["runtimeRecordId"]
      movedTo := request["workspaceId"]
      if (Type(movedId) != "String" || Type(movedTo) != "String" || !cards.Has(movedId) || !workspaces.Has(movedTo))
        throw ValueError("The moved window or workspace is no longer available")
      this._checkFullscreenDrop(cards[movedId].Card, cards[movedId].WorkspaceId, workspaces[movedTo], monitorKey)
      if (otherMonitorTiles.Has(movedId))
        throw ValueError("Move this layout window on its main monitor")
      if (request.Has("placement"))
        placement := this._placementForView(request["placement"], viewMonitor)
    }

    changes := Map()
    claimed := Map()
    monitors := this.Runtime.GetMonitors()
    for update in payload["updates"] {
      if (!(update is Map) || update.Count != (update.Has("mode") ? 4 : 3) || !update.Has("workspaceId") || !update.Has("root") || Type(update.Get("enabled", "")) != "Integer"
        || (update["enabled"] != 0 && update["enabled"] != 1) || Type(update["workspaceId"]) != "String" || (update.Get("mode", "overlap") !== "overlap" && update.Get("mode", "overlap") !== "strict"))
        throw ValueError("The tile layout update is invalid")
      workspaceId := update["workspaceId"]
      if (!workspaces.Has(workspaceId) || changes.Has(workspaceId))
        throw ValueError("The tile workspace is invalid")
      if (!update["enabled"] && !(Type(update["root"]) = "String" && update["root"] = ""))
        throw ValueError("A disabled tile layout must be empty")
      workspace := workspaces[workspaceId]
      oldRoot := this._viewTileRoot(workspace, monitorKey)
      if (Type(oldRoot) = "Integer") {
        for tiledKey in workspace["tiledMonitorKeys"] {
          if (tiledKey == monitorKey)
            throw ValueError("This workspace uses another layout on this monitor")
        }
      }
      oldFrames := Type(oldRoot) = "Integer" ? Map() : SyntheticWorkspaceTiles.GetFrames(oldRoot, monitor)
      root := SyntheticWorkspaceTiles.Validate(update["root"])
      frames := SyntheticWorkspaceTiles.GetFrames(root, monitor)
      for runtimeId, frame in frames {
        if (!cards.Has(runtimeId) || claimed.Has(runtimeId) || otherMonitorTiles.Has(runtimeId) || (runtimeId = movedId ? movedTo != workspaceId : cards[runtimeId].WorkspaceId != workspaceId))
          throw ValueError("A tile refers to the wrong workspace or window")
        ; Use the same rule as the apply step, so a staged tile does not fail later.
        restores := cards[runtimeId].Card.Get("maximized", false) && cards[runtimeId].Card["canResize"]
        if (HasMethod(this.Runtime, "GetOverviewTileRefusal") && (refusal := this.Runtime.GetOverviewTileRefusal(runtimeId, monitorKey, restores)) != "")
          throw ValueError("This window cannot use a tile: " runtimeId " " refusal)
        claimed[runtimeId] := true
      }
      ; Without a mode the update keeps the mode that the workspace has now.
      tileMode := update.Has("mode") ? update["mode"] : this._viewTileMode(workspace, monitorKey)
      changes[workspaceId] := {Enabled: update["enabled"], Root: root, OldFrames: oldFrames, Frames: frames, Mode: tileMode}
    }
    if (movedId != "") {
      sourceId := cards[movedId].WorkspaceId
      destinationRoot := this._viewTileRoot(workspaces[movedTo], monitorKey)
      sourceRoot := this._viewTileRoot(workspaces[sourceId], monitorKey)
      if (!changes.Has(sourceId) && Type(sourceRoot) != "Integer" && SyntheticWorkspaceTiles.GetFrames(sourceRoot, monitor).Has(movedId))
        throw ValueError("The original tile must be updated before moving this window")
      if (IsObject(placement) = claimed.Has(movedId))
        throw ValueError("A window can use a tile or a floating position, not both")
      if (IsObject(placement) && (changes.Has(movedTo) ? changes[movedTo].Enabled && changes[movedTo].Mode = "strict" : this._viewTileMode(workspaces[movedTo], monitorKey) = "strict" && Type(destinationRoot) != "Integer"))
        throw ValueError("This workspace uses strict tiles. Drop the window on a tile")
      if (!changes.Has(movedTo) && Type(destinationRoot) = "Integer") {
        for tiledKey in workspaces[movedTo]["tiledMonitorKeys"] {
          if (tiledKey == monitorKey)
            throw ValueError("This workspace uses another layout on this monitor")
        }
      }
    }

    nextDraft := this._draft.Clone()
    nextLayouts := this._clone(this._layoutDraft)
    for workspaceId, change in changes {
      enabled := change.Enabled
      for runtimeId, frame in change.Frames
        this._stageLayoutFrame(nextDraft, cards[runtimeId], runtimeId, workspaceId, frame, monitor, viewMonitor, monitors, "tile")
      for runtimeId, frame in change.OldFrames {
        if (change.Frames.Has(runtimeId) || runtimeId = movedId)
          continue
        if (enabled)
          throw ValueError("Move a window out of its tile before removing it")
        info := cards.Get(runtimeId, 0)
        if (!IsObject(info) || !info.Card["canPlace"])
          continue
        saved := HasMethod(this.Runtime, "GetOverviewFloatingFrame") ? this.Runtime.GetOverviewFloatingFrame(runtimeId, monitorKey) : 0
        pin := this._draftBasePins.Get(runtimeId, 0)
        if (!(saved is Map) && pin is Map)
          saved := SyntheticWorkspaceGeometry.Clamp(this._readPinVisibleFrame(pin, monitors), monitor)
        if (saved is Map)
          this._stageLayoutFrame(nextDraft, info, runtimeId, workspaceId, saved, monitor, viewMonitor, monitors, "float", true)
      }
      ; A plain edit staged before tiling turned on now floats over the tiles. Without this, the apply step refuses the whole draft.
      if (enabled) {
        for runtimeId, edit in nextDraft.Clone() {
          if (edit["workspaceId"] = workspaceId && edit["monitorKey"] = monitorKey && edit.Get("layoutKind", "") = "") {
            edit := edit.Clone()
            edit["layoutKind"] := "float"
            nextDraft[runtimeId] := edit
          }
        }
      }
      layouts := nextLayouts.Get(workspaceId, 0)
      if (!(layouts is Map))
        layouts := nextLayouts[workspaceId] := Map()
      layouts[monitorKey] := Map("enabled", enabled, "root", change.Root, "mode", change.Mode)
    }
    if (IsObject(placement))
      this._stageLayoutFrame(nextDraft, cards[movedId], movedId, movedTo, placement, monitor, viewMonitor, monitors, "float", true)
    this._draft := nextDraft
    this._layoutDraft := nextLayouts
    this._draftRevision += 1
  }

  _stageLayoutFrame(draft, info, runtimeId, workspaceId, frame, monitor, viewMonitor, monitors, layoutKind, force:=false) {
    pin := this._draftBasePins.Get(runtimeId, 0)
    card := info.Card
    ; A maximized window can take a tile: the apply step restores it to normal first. It cannot float with a new frame here.
    restores := card.Get("maximized", false) && layoutKind = "tile" && card["canResize"]
    if (!(pin is Map) || !card["canPlace"] || (card.Get("maximized", false) && !restores) || !this._validFrame(frame))
      throw ValueError("A layout window is no longer available")
    prior := card["geometry"]
    left := viewMonitor.Get("left", monitor["workLeft"])
    top := viewMonitor.Get("top", monitor["workTop"])
    right := viewMonitor.Has("width") ? left + viewMonitor["width"] : monitor["workRight"]
    bottom := viewMonitor.Has("height") ? top + viewMonitor["height"] : monitor["workBottom"]
    if (prior["left"] >= right || prior["left"] + prior["width"] <= left || prior["top"] >= bottom || prior["top"] + prior["height"] <= top)
      throw ValueError("The layout window is not on the selected monitor")
    ; A tile fits the work area. A floating window can hang partly outside it.
    fits := frame["left"] >= monitor["workLeft"] && frame["top"] >= monitor["workTop"]
      && frame["left"] + frame["width"] <= monitor["workRight"] && frame["top"] + frame["height"] <= monitor["workBottom"]
    if (layoutKind = "tile" ? !fits : !SyntheticWorkspaceGeometry.IsReachable(frame, monitor))
      throw ValueError("A layout window does not fit the work area")
    original := pin["expected"]
    if (SyntheticWorkspaceGeometry.FindMonitorForRect(this._readPinVisibleFrame(pin, monitors), monitors)["key"] !== monitor["key"])
      throw ValueError("Move this layout window on its main monitor")
    changesSize := frame["width"] != original["width"] || frame["height"] != original["height"]
    if (((layoutKind = "tile" || changesSize) && !card["canResize"])
      || (changesSize && (frame["width"] < Min(160, original["width"]) || frame["height"] < Min(64, original["height"]))))
      throw ValueError("A layout window does not fit at this size")
    if (!force && !restores && workspaceId = pin["sourceWorkspaceId"] && this._sameFrame(original, frame) && this._sameFrame(prior, frame)) {
      if (draft.Has(runtimeId))
        draft.Delete(runtimeId)
      return
    }
    edit := this._frameFields(frame)
    edit["monitorKey"] := monitor["key"], edit["layoutKind"] := layoutKind
    edit["sourceWorkspaceId"] := pin["sourceWorkspaceId"], edit["workspaceId"] := workspaceId, edit["expected"] := original
    if (restores)
      edit["restoreMaximized"] := true
    for field in ["workLeft", "workTop", "workRight", "workBottom"]
      edit[field] := monitor[field]
    draft[runtimeId] := edit
  }

  ; The native frame of a hidden window is outside the desktop. Use its preview frame for monitor checks. The edit still sends the native frame as "expected".
  _readPinVisibleFrame(pin, monitors) {
    return SyntheticWorkspaceGeometry.IsOutsideMonitors(pin["expected"], monitors) ? pin["preview"] : pin["expected"]
  }

  _projectDraftTileLayout(workspace, changes) {
    keys := []
    layouts := []
    for monitorKey in workspace["tiledMonitorKeys"] {
      if (!changes.Has(monitorKey))
        keys.Push(monitorKey)
    }
    for layout in workspace.Get("tileLayouts", []) {
      if (!changes.Has(layout["monitorKey"]))
        layouts.Push(layout)
    }
    for monitorKey, update in changes {
      if (update["enabled"]) {
        keys.Push(monitorKey)
        layouts.Push(Map("monitorKey", monitorKey, "root", update["root"], "mode", update.Get("mode", "overlap")))
      }
    }
    workspace["tiledMonitorKeys"] := keys
    workspace["tileLayouts"] := layouts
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
    floats := this._floatsOverTiles(runtimeId, source, destination, target["monitorKey"])
    prior := card["geometry"]
    left := viewMonitor.Get("left", target["workLeft"])
    top := viewMonitor.Get("top", target["workTop"])
    right := viewMonitor.Has("width") ? left + viewMonitor["width"] : target["workRight"]
    bottom := viewMonitor.Has("height") ? top + viewMonitor["height"] : target["workBottom"]
    this._checkFullscreenDrop(card, source["id"], destination, target["monitorKey"])
    if (prior["left"] >= right || prior["left"] + prior["width"] <= left || prior["top"] >= bottom || prior["top"] + prior["height"] <= top)
      throw ValueError("The source window is not on the selected monitor")
    keepsMaximized := card.Get("maximized", false) && !isResize && this._sameFrame(prior, target)
    if (!keepsMaximized && !SyntheticWorkspaceGeometry.IsReachable(target, target))
      throw ValueError("The window must stay reachable in the selected monitor work area")
    if (isResize) {
      if (source != destination || !card["canResize"] || !this._sameFrame(prior, target["expected"]) || (!card.Get("maximized", false) && !this._isDraftResizeAnchored(prior, target)))
        throw ValueError("The resize does not match the current window frame")
      original := this._draft.Get(runtimeId, pin)["expected"]
      if (target["width"] < Min(160, original["width"]) || target["height"] < Min(64, original["height"]))
        throw ValueError("The draft window frame is too small")
      if (!card.Get("maximized", false) && !SyntheticWorkspaceGeometry.IsReachable(prior, target))
        throw ValueError("The original window must be reachable in the selected monitor work area")
    } else if ((prior["width"] != target["width"] || prior["height"] != target["height"]) && !SyntheticWorkspaceGeometry.IsFitToWorkArea(prior, target, target, card["canResize"]))
      throw ValueError("Moving through the overview must keep the window size")
    if (source = destination && this._sameFrame(prior, target))
      return
    previous := this._draft.Get(runtimeId, pin)
    if (previous.Get("restoreMaximized", false) || (card.Get("maximized", false) && isResize))
      target["restoreMaximized"] := true
    target["sourceWorkspaceId"] := previous["sourceWorkspaceId"]
    target["workspaceId"] := workspaceId
    target["expected"] := previous["expected"]
    if (floats)
      target["layoutKind"] := "float"
    if (!target.Get("restoreMaximized", false) && workspaceId = pin["sourceWorkspaceId"] && this._sameFrame(pin["preview"], target)) {
      if (this._draft.Has(runtimeId))
        this._draft.Delete(runtimeId)
    } else this._draft[runtimeId] := target
    this._draftRevision += 1
  }

  ; A plain move or resize into or out of a workspace with live tiles on this monitor makes the window float over the tiles. Return true when it floats.
  ; Refuse only an old template layout, and a window that still has a tile in its source workspace: the tile tree must change first.
  _floatsOverTiles(runtimeId, source, destination, monitorKey) {
    floats := false
    for workspace in [source, destination] {
      tiled := false
      for tiledKey in workspace["tiledMonitorKeys"] {
        if (tiledKey == monitorKey)
          tiled := true
      }
      if (!tiled)
        continue
      root := this._viewTileRoot(workspace, monitorKey)
      if (Type(root) = "Integer" || !this._tileEditingEnabled())
        throw ValueError("This workspace has tiling enabled on the selected monitor")
      tileIds := Map()
      SyntheticWorkspaceTiles.Validate(root, tileIds)
      if (workspace = source && tileIds.Has(runtimeId))
        throw ValueError("Move a window out of its tile before removing it")
      ; A window that cannot take a tile can stay where it is in strict tiles, but no window floats into them.
      if (workspace = destination && source != destination && this._viewTileMode(workspace, monitorKey) = "strict")
        throw ValueError("This workspace uses strict tiles. Drop the window on a tile")
      floats := true
    }
    return floats
  }

  _isDraftResizeAnchored(prior, target) {
    return (target["left"] = prior["left"] || target["left"] + target["width"] = prior["left"] + prior["width"])
      && (target["top"] = prior["top"] || target["top"] + target["height"] = prior["top"] + prior["height"])
  }

  _checkFullscreenDrop(card, sourceId, destination, monitorKey) {
    if (sourceId = destination["id"] || card.Get("topmost", false))
      return
    for occupant in destination["windows"] {
      if (occupant.Get("fullscreenMonitorKey", "") = monitorKey)
        throw ValueError("A fullscreen window uses this workspace on this monitor")
    }
  }

  _projectDraft(base) {
    state := base.Clone()
    state["draftCount"] := Max(this._draft.Count, this._layoutDraft.Count)
    if (!state["draftCount"])
      return state
    workspaces := Map()
    state["workspaces"] := []
    for workspace in base["workspaces"] {
      copy := workspace.Clone()
      copy["windows"] := []
      if (this._layoutDraft.Has(copy["id"]))
        this._projectDraftTileLayout(copy, this._layoutDraft[copy["id"]])
      workspaces[copy["id"]] := copy
      state["workspaces"].Push(copy)
    }
    ; A card is drawn above the cards before it. A window moved to another workspace goes last there, so it is on top and not hidden under a large window.
    movedWindows := []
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
          if (edit.Get("restoreMaximized", false))
            window["maximized"] := false
          if (workspaceId != workspace["id"]) {
            window["isActive"] := false
            if (state["activeWindowRuntimeId"] = runtimeId)
              state["activeWindowRuntimeId"] := ""
            if (window["focusRank"] > 0)
              window["focusRank"] += 100000
            ; The UI draws a staged move above the focused card of its new workspace.
            window["stagedMove"] := true
            movedWindows.Push(window)
            continue
          }
        }
        workspaces[workspaceId]["windows"].Push(window)
      }
    }
    for window in movedWindows
      workspaces[window["workspaceId"]]["windows"].Push(window)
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
      ; The asked frame, so the log shows when a window comes back to an old place after a move or a resize.
      for fieldName, value in payload {
        if (value is Map && value.Has("left") && value.Has("top") && value.Has("width") && value.Has("height")) {
          details["frame"] := fieldName " " Round(value["left"]) "," Round(value["top"]) "," Round(value["width"]) "x" Round(value["height"])
          break
        }
      }
      if (IsObject(record) && record.State.Observed.Has("geometry")) {
        geometry := record.State.Observed["geometry"]
        details["observedFrame"] := geometry["left"] "," geometry["top"] "," geometry["width"] "x" geometry["height"]
      }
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
    tileEditingEnabled := this._tileEditingEnabled()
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
        ; The card title carries the mark, so the current overview build shows it without a UI change.
        title := record.Responsive ? record.DisplayTitle : record.DisplayTitle " (not responding)"
        window := Map("runtimeRecordId", record.RuntimeRecordId, "workspaceId", workspaceId, "title", title, "appName", appName,
          "color", this._color(record.BaseColor, workspaceColor), "icon", icon, "geometry", geometry, "canPlace", canPlace,
          "thumbnailAppId", thumbnailAppId, "thumbnailMode", thumbnailMode,
          "isActive", record.RuntimeRecordId = activeWindowId, "isLastActive", workspaceId != activeWorkspaceId && record.RuntimeRecordId = lastActiveId,
          "unsupported", unsupported, "notResponding", !record.Responsive, "needsIdentityRule", !!record.NeedsIdentityRule, "identityReason", record.IdentityReason,
          "sessionLabel", record.IdentitySessionLabel, "saveStatus", record.IdentitySaveStatus)
        if (this.UseOverviewV2) {
          observed := record.State.Observed
          window["outlineOverride"] := record.OutlineColorOverride
          window["outlineSaveEligible"] := !!record.IdentitySaveEligible
          window["outlineSessionOnly"] := !!record.HasSessionOutlineColor
          window["borderColor"] := record.OutlineColorOverride = "" ? this._outlineBorderColor(record) : ""
          nativeFrame := observed.Get("geometry", 0)
          hasNativeFrame := this._validFrame(nativeFrame)
          window["canPlace"] := canPlace && hasNativeFrame
          ; A window hidden outside the desktop shows its desired frame. It can still be resized from there.
          window["canResize"] := window["canPlace"] && observed.Get("resizable", false) && (deferred is Map || this._sameFrame(geometry, nativeFrame) || SyntheticWorkspaceGeometry.IsOutsideMonitors(nativeFrame, rawMonitors))
          window["maximized"] := observed.Get("maximized", false) && !(deferred is Map && deferred.Get("restoreMaximized", false))
          fullscreen := !unsupported && (observed.Get("fullscreen", false) || observed.Get("minimized", false) && record.State.Desired.Get("fullscreen", false))
          window["fullscreenMonitorKey"] := fullscreen && rawMonitors.Length ? SyntheticWorkspaceGeometry.FindMonitorForRect(geometry, rawMonitors)["key"] : ""
          window["topmost"] := observed.Get("topmost", false) || (workspaceId != activeWorkspaceId && record.State.Desired.Get("topmost", false))
          window["normalGeometry"] := observed.Get("normalGeometry", Map())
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
        if (layoutName = "split" && !tileEditingEnabled)
          layoutName := "freeform"
        break
      }
      workspaceView := Map("id", workspaceId, "slot", slotId, "badge", slotDefaults["badge"], "directionLabel", slotDefaults["label"],
        "label", workspace.CustomName != "" ? workspace.CustomName : slotDefaults["badge"], "color", workspaceColor, "layoutName", layoutName,
        "windowCount", windows.Length, "isActive", workspaceId = activeWorkspaceId, "hasUnsupported", hasUnsupported, "windows", windows)
      if (this.UseOverviewV2) {
        tiledMonitorKeys := []
        for monitorKey, layout in workspace.LayoutsByMonitor {
          if (layout.Get("templateId", "freeform") != "freeform" && layout.Get("templateId", "freeform") != "split")
            tiledMonitorKeys.Push(monitorKey)
        }
        workspaceView["tiledMonitorKeys"] := tiledMonitorKeys
        if (IsObject(this.SettingsService)) {
          workspaceView["customName"] := workspace.CustomName
          workspaceView["customColor"] := workspace.CustomColor
          workspaceView["wallpaper"] := workspace.Wallpaper
          workspaceView["defaultColor"] := slotDefaults["color"]
        }
        if (tileEditingEnabled)
          this._projectLiveTileLayouts(workspaceView, rawMonitors)
      }
      workspaces.Push(workspaceView)
    }
    switchingEnabled := !!runtime.IsSwitchingEnabled()
    lastError := switchingEnabled ? this.LastError : this._stoppedMessage()
    if (lastError = "" && runtime.HasProp("Persistence") && IsObject(runtime.Persistence) && runtime.Persistence.LastError != "")
      lastError := "Changes are not saved. Check the workspace state file."
    state := Map("activeWorkspaceId", activeWorkspaceId, "activeWindowRuntimeId", activeWindowId, "isOpen", this._open, "overviewSessionId", this._overviewSessionId, "switchingEnabled", switchingEnabled, "moveSnap", this._moveSnap(),
      "monitors", monitors, "workspaces", workspaces, "input", this._clone(this.InputSettings), "lastError", lastError, "thumbnailCaptureAvailable", thumbnailAvailable)
    if (this.UseOverviewV2) {
      state["resizeGesture"] := this.ResizeGesture
      state["tileEditingEnabled"] := tileEditingEnabled
    }
    return state
  }

  static TILE_MISMATCH_MARK := " (did not fit its tile)"
  static TILE_MISMATCH_TOLERANCE := 16

  ; Return the real frame of a window on the active workspace that is visibly outside its tile, or 0. A small difference, such as a terminal that rounds its size to whole characters, is not a mismatch.
  _refusedTileFrame(runtimeId, tileFrame) {
    record := this.Runtime.Cache.GetByRuntimeId(runtimeId)
    if (!IsObject(record) || record.WorkspaceId != this.Runtime.Model.GetActiveWorkspaceId())
      return 0
    observed := record.State.Observed
    actual := observed.Get("geometry", 0)
    if (!observed.Get("visible", false) || observed.Get("minimized", false) || observed.Get("maximized", false) || !this._validFrame(actual))
      return 0
    limit := SyntheticWorkspaceOverviewRuntime.TILE_MISMATCH_TOLERANCE
    if (Abs(actual["left"] - tileFrame["left"]) <= limit && Abs(actual["top"] - tileFrame["top"]) <= limit
      && Abs(actual["left"] + actual["width"] - tileFrame["left"] - tileFrame["width"]) <= limit && Abs(actual["top"] + actual["height"] - tileFrame["top"] - tileFrame["height"]) <= limit)
      return 0
    return this._frameFields(actual)
  }

  _projectLiveTileLayouts(workspace, monitors) {
    workspace["tileLayouts"] := []
    for monitor in monitors {
      monitorKey := monitor["key"]
      root := this.Runtime.GetOverviewTileRoot(workspace["id"], monitorKey)
      if (Type(root) = "Integer")
        continue
      try frames := SyntheticWorkspaceTiles.GetFrames(root, monitor)
      catch ValueError {
        root := ""
        frames := Map()
      }
      workspace["tiledMonitorKeys"].Push(monitorKey)
      tileMode := HasMethod(this.Runtime, "GetOverviewTileMode") ? this.Runtime.GetOverviewTileMode(workspace["id"], monitorKey) : "overlap"
      workspace["tileLayouts"].Push(Map("monitorKey", monitorKey, "root", root, "mode", tileMode = "strict" ? "strict" : "overlap"))
      for card in workspace["windows"] {
        runtimeId := card["runtimeRecordId"]
        if (!frames.Has(runtimeId))
          continue
        ; A visible window that refused its tile frame shows where it really is, with a mark. Other cards show the tile.
        actual := this._refusedTileFrame(runtimeId, frames[runtimeId])
        if (IsObject(actual)) {
          card["geometry"] := actual
          card["tileMismatch"] := true
          if (!InStr(card["title"], SyntheticWorkspaceOverviewRuntime.TILE_MISMATCH_MARK))
            card["title"] := card["title"] SyntheticWorkspaceOverviewRuntime.TILE_MISMATCH_MARK
        } else
          card["geometry"] := frames[runtimeId]
        ; The frame the window had before it took a tile. A window that leaves its tile gets this size back.
        saved := HasMethod(this.Runtime, "GetOverviewFloatingFrame") ? this.Runtime.GetOverviewFloatingFrame(runtimeId, monitorKey) : 0
        if (saved is Map)
          card["floatGeometry"] := saved
      }
    }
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
    return record.Classification = "managed" && record.MetadataReadable && !record.SnapshotFailed && state.Get("visible", false) && !state.Get("minimized", false)
      && (this.UseOverviewV2 || !state.Get("maximized", false)) && !state.Get("fullscreen", false) && !state.Get("cloaked", false)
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

  _readWarmThumbnailGeneration(runtimeRecordId) {
    image := this.ThumbnailCoordinator.GetImage(runtimeRecordId)
    return image is Map ? image["generation"] : 0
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

  _outlineCardOnMonitor(record, state, monitor) {
    edit := this._draft.Get(record.RuntimeRecordId, 0)
    workspaceId := edit is Map ? edit["workspaceId"] : record.WorkspaceId
    for workspace in state["workspaces"] {
      if (workspace["id"] != workspaceId)
        continue
      for card in workspace["windows"] {
        if (card["runtimeRecordId"] != record.RuntimeRecordId)
          continue
        frame := card["geometry"]
        return frame["left"] < monitor["left"] + monitor["width"] && frame["left"] + frame["width"] > monitor["left"]
          && frame["top"] < monitor["top"] + monitor["height"] && frame["top"] + frame["height"] > monitor["top"]
      }
    }
    return false
  }

  _outlineBorderColor(record) {
    if (!this._open || record.Classification != "managed" || !this.Runtime.HasProp("WindowBackend") || !HasMethod(this.Runtime.WindowBackend, "ReadOutlineBorderColor"))
      return ""
    runtimeId := record.RuntimeRecordId
    if (!this._borderColors.Has(runtimeId)) {
      color := ""
      try color := this.Runtime.WindowBackend.ReadOutlineBorderColor(record.Hwnd, record.Pid)
      this._borderColors[runtimeId] := this._color(color, "")
    }
    return this._borderColors[runtimeId]
  }

  _stoppedMessage() {
    return "Workspace switching is stopped. Restore the windows or reload the app."
  }

  _previewGeometry(record, monitors) {
    observed := record.State.Observed
    desired := record.State.Desired
    geometry := desired.Get("geometry", observed.Get("geometry", Map()))
    ; A saved placement without a frame (a restart restored it, and its workspace did not open yet) is newer than the observed frame.
    if (!desired.Has("geometry") && desired.Get("placement", 0) is Map && monitors.Length)
      try geometry := SyntheticWorkspaceGeometry.Resolve(desired["placement"], monitors)["geometry"]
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
      case "StageWorkspaceLayout":
        if (!this._tileEditingEnabled())
          throw ValueError("Window tiling in the overview is off")
        requiredKeys.Push("overviewSessionId", "monitorKey", "updates")
      case "SetWorkspaceThumbnailMode":
        requiredKeys.Push("runtimeRecordId", "thumbnailMode")
      case "SetWindowOutlineColor":
        if (!this.UseOverviewV2)
          throw ValueError("Outline editing needs overview v2")
        requiredKeys.Push("runtimeRecordId", "overviewSessionId", "color")
      case "SetWorkspaceAppearance":
        if (!this.UseOverviewV2 || !IsObject(this.SettingsService))
          throw ValueError("Workspace appearance editing is not available")
        if (payload.Has("pickWallpaper") && !HasMethod(this.Host, "PickPictureFile"))
          throw ValueError("This overview cannot open a file dialog")
        requiredKeys.Push("workspaceId", "overviewSessionId", "customName", "customColor")
      case "CloseWorkspaceOverview":
      default:
        throw ValueError("Unknown overview command")
    }
    for keyName, value in payload {
      if (commandName = "GetWorkspaceOverviewState" && keyName = "requestId")
        continue
      if (commandName = "MoveWorkspaceWindow" && keyName == "placement")
        continue
      if (commandName = "StageWorkspaceLayout" && keyName == "move")
        continue
      if (commandName = "SetWorkspaceAppearance" && (keyName == "wallpaper" || keyName == "pickWallpaper"))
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
    if (payload.Has("pickWallpaper") && (payload["pickWallpaper"] !== true || payload.Has("wallpaper")))
      throw ValueError("Ask for a picture file or send a picture path, not both")
    if (payload.Has("wallpaper"))
      SyntheticWorkspaceStateSchema.Wallpaper(payload["wallpaper"])
    if (payload.Has("thumbnailMode") && !SyntheticWorkspaceStateSchema.IsThumbnailMode(payload["thumbnailMode"]))
      throw ValueError("The thumbnail mode is invalid")
    if (payload.Has("color") && (Type(payload["color"]) != "String" || (payload["color"] != "" && !RegExMatch(payload["color"], "i)^#[0-9a-f]{6}\z"))))
      throw ValueError("Select a six-digit outline color or reset it")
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
