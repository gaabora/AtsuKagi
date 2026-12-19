#Include RuntimeWindowCache.ahk
#Include WorkspaceGeometry.ahk
#Include WorkspaceTiles.ahk
#Include WorkspaceDiagnostics.ahk
#Include SettingsDescriptor.ahk

class SyntheticWorkspaceRuntime {
  ; Shortest time between two stack repairs. A window that keeps changing the stack cannot start a repair loop.
  static StackRepairIntervalMs := 1000
  static MinimizeHandoffMs := 1000
  static ArrivedElsewhereMs := 5000

  __New(workspaceModel, windowBackend, runtimeWindowCache:=0, windowEventService:=0, placementBackend:=0, monitorBackend:=0, persistence:=0, diagnostics:=0) {
    if (!(workspaceModel is SyntheticWorkspaceModel))
      throw TypeError("Workspace runtime requires a SyntheticWorkspaceModel")
    if (!IsObject(windowBackend) || !HasMethod(windowBackend, "ReadTopLevelWindowSnapshots"))
      throw TypeError("Workspace runtime requires a window snapshot backend")
    if (!IsObject(runtimeWindowCache))
      runtimeWindowCache := SyntheticWorkspaceRuntimeWindowCache()
    if (!(runtimeWindowCache is SyntheticWorkspaceRuntimeWindowCache))
      throw TypeError("Workspace runtime cache must be a SyntheticWorkspaceRuntimeWindowCache")
    if (IsObject(windowEventService) && (!HasMethod(windowEventService, "Start") || !HasMethod(windowEventService, "Stop")))
      throw TypeError("Workspace window event service requires Start and Stop methods")
    if (IsObject(windowEventService) && !HasMethod(windowBackend, "ReadWindowSnapshot"))
      throw TypeError("Event-driven workspace runtime requires single-window snapshots")
    if (IsObject(placementBackend) && (!HasMethod(placementBackend, "ApplyPlan") || !HasMethod(placementBackend, "VerifyPlan") || !HasMethod(placementBackend, "RollbackPlan") || !HasMethod(placementBackend, "EmergencyRestore")))
      throw TypeError("Workspace placement backend requires apply, verify, rollback, and emergency restore methods")
    this.Model := workspaceModel
    this.WindowBackend := windowBackend
    this.Cache := runtimeWindowCache
    this.ThumbnailCoordinator := 0
    this.TilingEnabled := false
    ; Off by default: windows in strict tiles change only when the user arranges them in the overview.
    this.StrictTilesAutoArrange := false
    this.WindowEventService := windowEventService
    this.PlacementBackend := placementBackend
    ; Optional. Shows the picture of the active workspace on the desktop: Apply(path, knownPictures) and Close().
    this.WallpaperBackend := 0
    ; Colors the desktop with the color of the workspace (setting DesktopTint). 0 when the setting is off.
    this.DesktopTint := 0
    ; Optional cross-fade for a switch without the overview (Windows\SwitchCover.ahk). Begin(monitors) -> bool, Reveal().
    this.SwitchCover := 0
    ; True for a reload of Haribol: Stop leaves the windows of other workspaces outside the monitors and keeps the wallpaper, and the next start hides them there again. So a reload does not show every window for a moment.
    this.KeepHiddenWindowsOnStop := false
    this._startupKeptHidden := []
    this.MonitorBackend := monitorBackend
    this.Persistence := persistence
    this.Diagnostics := IsObject(diagnostics) ? diagnostics : SyntheticWorkspaceDiagnostics()
    this._persistedRestoreRequested := false
    this._monitors := []
    this._monitorTopologyChanged := false
    this._transactionCandidates := Map()
    this._deferredOverviewPlacements := Map()
    this._backgroundFrameQueue := Map()
    this._backgroundFramesReadyAt := 0
    this._hiddenFrameQueue := Map()
    this._hiddenFrameRuntimeId := ""
    this._sessionTileLayouts := Map()
    this._transactionAssignments := Map()
    this._lastCommittedPlan := 0
    this._stackRepairRequested := false
    this._stackRepairTrigger := ""
    this._repairingWorkspaceStack := false
    this._lastStackRepairAt := 0
    this._stackRepairTimer := ObjBindMethod(this, "_onStackRepairTimer")
    this._activationTimer := ObjBindMethod(this, "_followActivation")
    this._prepareTimer := ObjBindMethod(this, "PrepareForSwitch")
    this._preparedAt := 0
    this._focusRefusedUntil := 0
    this._focusRefusedSource := ""
    this._activationRetries := 0
    this._strictTilesTimer := ObjBindMethod(this, "_maintainStrictTiles")
    this._strictTilesLast := Map("signature", "", "at", 0)
    this._queuedRepairSwitch := ""
    this._activationFollowHwnd := 0
    this._nativeEventCallback := this._handleNativeWindowEvent.Bind(this)
    this._reconciliationCallback := this.Reconcile.Bind(this)
    this._isRunning := false
    this._switchingEnabled := true
    this._suspended := false
    this._transactionGuard := false
    this._transactionPhase := ""
    this._nextTransactionNumber := 1
    this._activePlan := 0
    this._preserveForeground := false
    this.LastSwitchError := ""
    this.OnFailure := 0
    this.OnChanged := 0
    this._changeListeners := []
    this.OnActivityChanged := 0
    this._activitySequence := 0
    this._activityAttempt := 0
    this._preparingOperation := false
    ; True while SwitchWorkspace puts its cover on the screen. A newer switch request then only changes _coverDestination, the workspace that this switch goes to.
    this._coverPreparing := false
    this._coverDestination := ""
    this._activationEventTime := -1
    this._finishingTransaction := false
    this._overviewCommandDepth := 0
    this._overviewTransitionPending := false
    ; Set while the cover of an overview exit still goes up. A switch calls it before it moves the first window.
    this.AwaitCover := 0
    ; True while the overview is open or closing. Background stack repair waits until it closes, then runs once.
    this._overviewOpen := false
    this._eventUpdatesPending := false
    this._eventIdentityUpdatesPending := false
    this._flushingEventUpdates := false
    this.InternalWindowCallback := 0
    this.StartupProgress := 0
    this._starting := false
    this._arrivedElsewhere := Map()
    ; Called with the record of a new window that a user profile placed on a workspace that is not active.
    this.OnWindowArrivedElsewhere := 0
    this._windowEventDeliveryFailed := false
    this._requestedFocusRuntimeId := ""
    this._workspaceEntryHistory := []
    if (IsObject(this.Persistence))
      this.Persistence.Attach(this)
  }

  Start() {
    if (this._isRunning)
      return false
    this._isRunning := true
    this._starting := true
    this._windowEventDeliveryFailed := false
    try {
      if (IsObject(this.Persistence)) {
        this._reportStartupStage("Opening workspace persistence")
        this.Persistence.Open()
      }
      if (IsObject(this.PlacementBackend) && HasMethod(this.PlacementBackend, "Start")) {
        this._reportStartupStage("Starting desktop placement")
        this.PlacementBackend.Start()
      }
      this.Refresh()
      this._returnHiddenWindowsAtStartup()
      if (IsObject(this.WindowEventService)) {
        this._reportStartupStage("Starting window events")
        if (HasProp(this.WindowEventService, "OnBatchCompleted"))
          this.WindowEventService.OnBatchCompleted := this._flushWindowEventBatch.Bind(this)
        if (HasProp(this.WindowEventService, "OnHandlerError"))
          this.WindowEventService.OnHandlerError := this._onWindowEventHandlerError.Bind(this)
        this.WindowEventService.Start(this._nativeEventCallback, this._reconciliationCallback)
      }
      this._switchingEnabled := true
      this._suspended := false
      if (IsObject(this.Persistence)) {
        this._reportStartupStage("Restoring committed workspace state")
        if (IsObject(this.PlacementBackend) && this._hasRestoredWindowState())
          this._runSwitchTransaction(this.Model.GetActiveWorkspaceId(), Map())
        else
          this._savePersistedState(false)
      }
      this._startupKeptHidden := []
      this._reportStartupStage("The workspace runtime is ready")
      this._startThumbnails()
      return true
    } catch Error as startError {
      this._isRunning := false
      if (IsObject(this.WindowEventService))
        try this.WindowEventService.Stop()
      ; A failed start must not leave windows outside the monitors.
      if (this._startupKeptHidden.Length && IsObject(this.PlacementBackend))
        try this.PlacementBackend.ReturnWindowsOnScreen(this._startupKeptHidden)
      this._startupKeptHidden := []
      if (IsObject(this.PlacementBackend) && HasProp(this.PlacementBackend, "KeepHiddenOnClose"))
        this.PlacementBackend.KeepHiddenOnClose := false
      try this._closePlacementBackend()
      this.Cache.Clear()
      try this._closeWindowBackend()
      if (IsObject(this.Persistence))
        this.Persistence.Close()
      throw startError
    } finally this._starting := false
  }

  Stop() {
    if (!this._isRunning)
      return false
    this._queuedRepairSwitch := ""
    this._activationFollowHwnd := 0
    SetTimer(this._stackRepairTimer, 0)
    SetTimer(this._activationTimer, 0)
    SetTimer(this._prepareTimer, 0)
    this._preparedAt := 0
    SetTimer(this._strictTilesTimer, 0)
    this._lastStackRepairAt := 0
    this._stopThumbnails()
    if (!this._transactionGuard && this.IsSwitchingEnabled())
      this._captureVisibleFramesForExit()
    if (!this._transactionGuard)
      this._savePersistedState(true, false)
    ; The hand-off keeps the workspace of windows without a stable profile across a restart of Haribol.
    handoffWritten := false
    if (!this._transactionGuard && this.IsSwitchingEnabled() && IsObject(this.Persistence) && HasMethod(this.Persistence, "WriteHandoff")) {
      try {
        this.Persistence.WriteHandoff()
        handoffWritten := true
      }
    }
    ; Without a hand-off the next start cannot find the workspace of every window, so the windows must come back.
    keepHidden := this.KeepHiddenWindowsOnStop && handoffWritten
    this.KeepHiddenWindowsOnStop := false
    if (IsObject(this.PlacementBackend) && HasProp(this.PlacementBackend, "KeepHiddenOnClose"))
      this.PlacementBackend.KeepHiddenOnClose := keepHidden
    ; The placement backend returns hidden windows to their desired frames below. A frame staged in the overview is newer: the next start keeps the frame it finds on the screen.
    if (!this._transactionGuard)
      try this._takeDeferredPlacementsForRestore()
    this._isRunning := false
    if (IsObject(this.WallpaperBackend) && !keepHidden)
      try this.WallpaperBackend.Close()
    if (IsObject(this.DesktopTint))
      try this.DesktopTint.Close()
    stopError := 0
    if (IsObject(this.WindowEventService)) {
      try this.WindowEventService.Stop()
      catch Error as eventStopError
        stopError := eventStopError
    }
    try this._closePlacementBackend()
    catch Error as placementCloseError {
      if (!IsObject(stopError))
        stopError := placementCloseError
    }
    try this._closeWindowBackend()
    catch Error as backendCloseError {
      if (!IsObject(stopError))
        stopError := backendCloseError
    }
    this.Cache.Clear()
    this._deferredOverviewPlacements.Clear()
    this._backgroundFrameQueue.Clear()
    this._hiddenFrameQueue.Clear()
    this._sessionTileLayouts.Clear()
    if (IsObject(this.Persistence))
      this.Persistence.Close()
    this._switchingEnabled := false
    this._suspended := false
    this._transactionGuard := false
    this._preparingOperation := false
    this._activityAttempt := 0
    this._finishingTransaction := false
    this._overviewCommandDepth := 0
    this._overviewOpen := false
    this._eventUpdatesPending := false
    this._eventIdentityUpdatesPending := false
    this._publishActivity()
    if (IsObject(stopError))
      throw stopError
    return true
  }

  IsRunning() {
    return this._isRunning
  }

  IsApplyingTransaction() {
    return this._transactionGuard
  }

  IsBusy() {
    return this._transactionGuard || this._preparingOperation || this._finishingTransaction || this._overviewTransitionPending
  }

  IsDeliveringWindowEvents() => this._flushingEventUpdates || (IsObject(this.WindowEventService) && HasMethod(this.WindowEventService, "IsDeliveringEvent") && this.WindowEventService.IsDeliveringEvent())

  SetOverviewTransitionPending(pending) {
    this._overviewTransitionPending := pending
  }

  ; The overview calls this when it opens and after it has closed. A repair requested meanwhile runs once after close.
  SetOverviewOpen(open) {
    this._overviewOpen := !!open
    SetTimer(this._prepareTimer, this._overviewOpen && this._isRunning ? -SyntheticWorkspaceRuntime.PrepareDelayMs : 0)
    if (!this._overviewOpen && this._stackRepairRequested)
      this._requestStackRepair()
  }

  ; The read of all managed windows costs 0.1 to 0.3 s, and it was the longest step between a click in the overview and the desktop. Do it while the user still looks at the overview. Window events keep the cache current after that, and the exit then needs only a cheap check.
  ; The windows behind the open overview do not move by hand, and the check after the placement still finds a wrong result.
  static PrepareDelayMs := 200
  static PrepareEveryMs := 4000
  static PreparedMaxAgeMs := 7000

  PrepareForSwitch() {
    if (!this._isRunning || !this._overviewOpen)
      return false
    prepared := false
    if (this.IsSwitchingEnabled() && this.CanCaptureThumbnails()) {
      try prepared := this._cachedRefreshMiss(Map("command", "PrepareForSwitch"), true) = ""
    }
    if (this._isRunning && this._overviewOpen)
      SetTimer(this._prepareTimer, prepared ? -SyntheticWorkspaceRuntime.PrepareEveryMs : -SyntheticWorkspaceRuntime.PrepareDelayMs * 2)
    return prepared
  }

  ; The cache is current: window events keep it, and a reconciliation, a read ahead of a switch, or the last switch checked it a short time ago. A switch by hotkey, taskbar or overview then reads no window again; the next reconciliation after the switch finds what the events missed.
  ; Events were delivered and the monitors were read before this call.
  _isPreparedForSwitch() {
    if (!this._preparedAt || A_TickCount - this._preparedAt > SyntheticWorkspaceRuntime.PreparedMaxAgeMs)
      return false
    handles := []
    for record in this.Cache.GetAll() {
      if (this._getWindowRole(record, false) != "ignored")
        handles.Push(record.Hwnd)
    }
    return HasMethod(this.WindowBackend, "AreWindowsAlive") && this.WindowBackend.AreWindowsAlive(handles)
  }

  GetActivity() {
    phase := this._transactionGuard || this._finishingTransaction ? this._transactionPhase : this._preparingOperation ? "refresh-target" : ""
    if (phase = "" && this._overviewCommandDepth)
      phase := "overview-command"
    return Map("sequence", this._activitySequence, "busy", this.IsBusy() || this.IsBackgroundWorkPaused(), "phase", phase, "attempt", this._activityAttempt, "switchingEnabled", !!this.IsSwitchingEnabled())
  }

  IsBackgroundWorkPaused() => this._overviewCommandDepth > 0

  CanStartThumbnailWork() {
    return this.IsSwitchingEnabled() && this.CanCaptureThumbnails()
  }

  ; Thumbnail capture only reads window pixels, so it does not need workspace switching. It still waits for a transaction, startup, or event delivery to finish.
  CanCaptureThumbnails() {
    delivering := IsObject(this.WindowEventService) && HasMethod(this.WindowEventService, "IsDeliveringEvent") && this.WindowEventService.IsDeliveringEvent()
    return !this._starting && !this.IsBusy() && !this.IsBackgroundWorkPaused() && !this._flushingEventUpdates && !delivering
  }

  _startThumbnails() {
    if (IsObject(this.ThumbnailCoordinator))
      try this.ThumbnailCoordinator.Start()
  }

  _stopThumbnails() {
    if (IsObject(this.ThumbnailCoordinator))
      try this.ThumbnailCoordinator.Stop()
  }

  BeginOverviewCommand() {
    this._overviewCommandDepth += 1
    this._publishActivity()
  }

  EndOverviewCommand() {
    if (!this._overviewCommandDepth)
      return
    this._overviewCommandDepth -= 1
    this._publishActivity()
    if (!this._overviewCommandDepth) {
      if (this._eventIdentityUpdatesPending || this._stackRepairRequested)
        this._requestStackRepair()
      else if (this._eventUpdatesPending)
        this._flushWindowEventBatch()
    }
  }

  _publishActivity() {
    this._activitySequence += 1
    if (IsObject(this.OnActivityChanged)) {
      try this.OnActivityChanged.Call()
      catch Any {
      }
    }
  }

  _setTransactionPhase(phase, attempt:=-1) {
    this._transactionPhase := phase
    if (attempt >= 0)
      this._activityAttempt := attempt
    this._publishActivity()
  }

  _endPreparation() {
    if (!this._preparingOperation)
      return
    this._preparingOperation := false
    this._publishActivity()
  }

  DrainPendingWindowEvents() {
    if (!this._isRunning)
      throw Error("Synthetic workspace runtime is not running")
    if (this._transactionGuard)
      return false
    return this._drainCapturedWindowEvents()
  }

  GetMonitors() {
    return this._cloneValue(this._monitors)
  }

  CaptureOverviewFocus() {
    record := this.Cache.GetByHwnd(this._getForegroundHwnd())
    return IsObject(record) && this._isManageableRecord(record) && record.WorkspaceId = this.Model.GetActiveWorkspaceId() ? record.RuntimeRecordId : ""
  }

  RestoreOverviewFocus(runtimeRecordId, diagnosticContext:=0) {
    workspaceId := this.Model.GetActiveWorkspaceId()
    details := this._operationDetails(diagnosticContext, "RestoreOverviewFocus", runtimeRecordId, workspaceId, workspaceId)
    startedAt := this._diagnosticNow()
    result := "unavailable"
    try {
      if (!this.IsSwitchingEnabled() || this.IsBusy() || !HasMethod(this.PlacementBackend, "GetForegroundHwnd")
        || !HasMethod(this.PlacementBackend, "TryRestoreOverviewFocus") || !HasMethod(this.WindowBackend, "ReadFocusSnapshot"))
        return false
      foreground := this._getForegroundHwnd()
      if (foreground && !this._isInternalWindow(foreground)) {
        result := "foreground-preserved"
        return true
      }
      history := this.Model.GetWorkspace(workspaceId).FocusHistory.Clone()
      if (runtimeRecordId != "")
        this._moveRuntimeIdToHistoryFront(history, runtimeRecordId)
      candidates := []
      for record in this.Cache.GetByWorkspaceId(workspaceId) {
        observed := record.State.Observed
      if (record.OwnerDecoration || (record.Classification != "managed" && record.Classification != "owned-dialog") || !record.Pid || !record.Responsive || !observed["visible"] || observed["cloaked"] || observed["minimized"])
          continue
        candidates.Push(Map("hwnd", record.Hwnd, "record", record, "runtimeRecordId", record.RuntimeRecordId, "workspaceId", workspaceId, "classification", record.Classification,
          "rootOwnerHwnd", record.RootOwnerHwnd ? record.RootOwnerHwnd : record.Hwnd, "role", "active", "current", observed, "target", observed))
      }
      ; Try the selected window and one safe fallback. Stale cache entries must not delay Close.
      loop 2 {
        targetHwnd := this._selectDestinationFocus(workspaceId, history, candidates)
        if (!targetHwnd)
          break
        if (!this._closeFocusStillSafe(workspaceId)) {
          result := "state-changed"
          return false
        }
        for idx, candidate in candidates {
          if (candidate["hwnd"] != targetHwnd)
            continue
          record := candidate["record"]
          candidates.RemoveAt(idx)
          break
        }
        if (!this._matchesCloseFocusTarget(record, workspaceId))
          continue
        if (!this._closeFocusStillSafe(workspaceId) || record.WorkspaceId != workspaceId || this.Cache.GetByHwnd(targetHwnd) != record) {
          result := "state-changed"
          return false
        }
        details["runtimeRecordId"] := record.RuntimeRecordId
        accepted := this.PlacementBackend.TryRestoreOverviewFocus(targetHwnd, record.Pid, foreground)
        result := accepted ? "request-accepted" : "request-declined"
        return accepted
      }
      result := "no-valid-target"
      return false
    } catch Error {
      result := "focus-unavailable"
      return false
    } finally this._trace("overview.focus", details, startedAt, "debug", Map("result", result))
  }

  _closeFocusStillSafe(workspaceId) {
    return this.IsSwitchingEnabled() && !this.IsBusy() && this.Model.GetActiveWorkspaceId() = workspaceId
      && (!IsObject(this.WindowEventService) || (HasMethod(this.WindowEventService, "IsQueueSettled") && this.WindowEventService.IsQueueSettled()))
  }

  _matchesCloseFocusTarget(record, workspaceId) {
    if (!IsObject(record) || record.WorkspaceId != workspaceId || this.Cache.GetByHwnd(record.Hwnd) != record || this._isInternalWindow(record.Hwnd))
      return false
    snapshot := this.WindowBackend.ReadFocusSnapshot(record.Hwnd, record.State.Observed["stackIndex"])
    if (!(snapshot is Map) || snapshot.Get("hwnd", 0) != record.Hwnd || snapshot.Get("pid", 0) != record.Pid || snapshot.Get("windowClass", "") !== record.WindowClass
      || snapshot.Get("classification", "") != record.Classification || snapshot.Get("ownerHwnd", 0) != record.OwnerHwnd || snapshot.Get("rootOwnerHwnd", 0) != record.RootOwnerHwnd)
      return false
    if (!snapshot.Get("visible", false) || snapshot.Get("cloaked", false) || snapshot.Get("minimized", false) || !snapshot.Get("responsive", false) || !snapshot.Get("metadataReadable", false) || snapshot.Get("snapshotFailed", false))
      return false
    if (record.Classification = "managed")
      return true
    if (record.Classification != "owned-dialog")
      return false
    root := this.Cache.GetByHwnd(record.RootOwnerHwnd)
    return IsObject(root) && root.Classification = "managed" && this._matchesCloseFocusTarget(root, workspaceId)
  }

  FocusWorkspaceWindow(runtimeRecordId, diagnosticContext:=0, onPlacementCommitted:=0) {
    details := this._operationDetails(diagnosticContext, "FocusWorkspaceWindow", runtimeRecordId, this.Model.GetActiveWorkspaceId(), "")
    startedAt := this._diagnosticNow()
    succeeded := false
    reason := ""
    preparationStarted := false
    this._trace("operation.start", details)
    try {
      this._requireSwitchingAvailable()
      this._preparingOperation := true
      preparationStarted := true
      this._publishActivity()
      selection := Map("kind", "focus", "runtimeRecordId", runtimeRecordId)
      succeeded := this._runSwitchTransaction(this.Model.GetActiveWorkspaceId(), Map(), false, selection, details, 0, true, onPlacementCommitted)
      return succeeded
    } catch Error as operationError {
      reason := operationError.Message
      throw operationError
    } finally {
      if (preparationStarted)
        this._endPreparation()
      this._finishDiagnosticOperation(details, startedAt, succeeded, reason)
    }
  }

  Refresh(diagnosticContext:=0) {
    if (!this._isRunning)
      throw Error("Synthetic workspace runtime is not running")
    startedAt := diagnosticContext is Map ? this._diagnosticNow() : -1
    snapshotCount := 0
    succeeded := false
    reason := ""
    if (diagnosticContext is Map)
      this._trace("refresh.start", diagnosticContext)
    try {
      this._reportStartupStage("Reading workspace monitors")
      phaseStartedAt := diagnosticContext is Map ? this._diagnosticNow() : -1
      this._refreshMonitors()
      if (diagnosticContext is Map)
        this._trace("refresh.monitors", diagnosticContext, phaseStartedAt)
      this._reportStartupStage("Reading workspace window snapshots")
      phaseStartedAt := diagnosticContext is Map ? this._diagnosticNow() : -1
      guarded := this._transactionGuard && HasMethod(this.WindowBackend, "ReadGuardedWindowSnapshots")
      snapshots := guarded ? this.WindowBackend.ReadGuardedWindowSnapshots(this.Cache.GetByHwnd.Bind(this.Cache)) : this.WindowBackend.ReadTopLevelWindowSnapshots()
      if (diagnosticContext is Map)
        this._trace("refresh.native", diagnosticContext, phaseStartedAt)
      if (!(snapshots is Array))
        throw TypeError("Window backend must return an Array of snapshots")
      snapshotCount := snapshots.Length
      this._reportStartupStage("Updating the workspace cache: " snapshots.Length " snapshots")
      seenHwnds := Map()
      newRoots := []
      dialogSnapshots := []
      retainedCount := 0
      excludedCount := 0
      zeroFrameCount := 0
      phaseStartedAt := diagnosticContext is Map ? this._diagnosticNow() : -1
      for snapshot in snapshots {
        this._validateSnapshot(snapshot)
        windowHwnd := snapshot["hwnd"]
        if (!(guarded && snapshot.Has("retainedIgnored")) && this._isInternalWindow(windowHwnd)) {
          excludedCount += 1
          continue
        }
        if (seenHwnds.Has(windowHwnd))
          throw ValueError("Window backend returned duplicate HWND", -1, windowHwnd)
        seenHwnds[windowHwnd] := true
        existingRecord := this.Cache.GetByHwnd(windowHwnd)
        if (guarded && snapshot.Has("retainedIgnored")) {
          if (IsObject(existingRecord) && existingRecord.RuntimeRecordId = snapshot["retainedIgnored"] && existingRecord.Pid = snapshot["pid"]
            && existingRecord.Classification = "ignored" && existingRecord.ClassificationReason = snapshot["classificationReason"] && existingRecord.WorkspaceId = "") {
            existingRecord.UpdateObservedStackIndex(snapshot["stackIndex"])
            retainedCount += 1
            excludedCount += 1
            zeroFrameCount += existingRecord.ClassificationReason = "window has no usable frame"
            continue
          }
          snapshot := this.WindowBackend.ReadWindowSnapshot(windowHwnd)
          if (!IsObject(snapshot)) {
            seenHwnds.Delete(windowHwnd)
            continue
          }
          this._validateSnapshot(snapshot)
          if (this._isInternalWindow(windowHwnd))
            continue
        }
        workspaceId := this._resolveBaseWorkspaceId(snapshot["classification"], existingRecord, snapshot.Get("pid", 0), snapshot["classificationReason"])
        updatedRecord := this.Cache.Upsert(snapshot, workspaceId)
        if (updatedRecord != existingRecord)
          newRoots.Push(updatedRecord)
        excludedCount += snapshot["classification"] = "ignored" || snapshot["classification"] = "unsupported"
        zeroFrameCount += snapshot["classificationReason"] = "window has no usable frame"
        if (snapshot["classification"] = "owned-dialog")
          dialogSnapshots.Push(snapshot)
      }
      for snapshot in dialogSnapshots
        this._assignOwnedDialog(snapshot)
      for cachedHwnd in this.Cache.GetHwnds() {
        if (!seenHwnds.Has(cachedHwnd))
          this.Cache.RemoveByHwnd(cachedHwnd)
      }
      this._reportStartupStage("Checking recovered unsupported windows")
      this._repairRecoveredUnsupported()
      if (diagnosticContext is Map)
        this._trace("refresh.cache", diagnosticContext, phaseStartedAt, "debug", Map("count", snapshotCount, "actual", this.Cache.Count(), "excludedCount", excludedCount, "retainedCount", retainedCount, "zeroFrameCount", zeroFrameCount))
      this._reportStartupStage("Resolving saved window profiles: " this.Cache.Count() " windows")
      phaseStartedAt := diagnosticContext is Map ? this._diagnosticNow() : -1
      this._eventUpdatesPending := false
      this._eventIdentityUpdatesPending := false
      this._resolvePersistedWindows()
      if (!this._starting) {
        for record in newRoots
          this._routeNewWindow(record)
      }
      if (diagnosticContext is Map)
        this._trace("refresh.identity", diagnosticContext, phaseStartedAt)
      this._reportStartupStage("Workspace discovery is complete: " this.Cache.Count() " windows")
      this._notifyStateChanged()
      succeeded := true
      return this.Cache.Count()
    } catch Error as refreshError {
      reason := refreshError.Message
      throw refreshError
    } finally {
      if (diagnosticContext is Map)
        this._trace("refresh.end", diagnosticContext, startedAt, succeeded ? "debug" : "error", Map("success", succeeded, "count", snapshotCount, "actual", this.Cache.Count(), "reason", reason))
    }
  }

  Reconcile() {
    if (!this._isRunning)
      throw Error("Synthetic workspace runtime is not running")
    if (this.IsBusy() || this.IsBackgroundWorkPaused())
      return this.Cache.Count()
    if (!this._drainCapturedWindowEvents())
      return this.Cache.Count()
    if (IsObject(this.ThumbnailCoordinator))
      try this.ThumbnailCoordinator.RefreshProtection()
    this._refreshMonitors()
    if (!HasMethod(this.WindowBackend, "ReadReconciliationWindowSnapshots")) {
      this.Refresh()
      this._repairWorkspaceStack()
      this._savePersistedState(false)
      this._notifyStateChanged()
      return this.Cache.Count()
    }
    knownHidden := Map()
    for record in this.Cache.GetAll() {
      if (!record.State.Observed.Get("visible", false) && this._getWindowRole(record, false) = "ignored")
        knownHidden[record.Hwnd] := true
    }
    summaries := this.WindowBackend.ReadReconciliationWindowSnapshots(knownHidden)
    if (!(summaries is Array))
      throw TypeError("Window backend must return an Array of reconciliation snapshots")
    seenHwnds := Map()
    for summary in summaries {
      if (!(summary is Map) || !summary.Get("hwnd", 0))
        throw ValueError("Reconciliation snapshot must contain a valid HWND")
      windowHwnd := summary["hwnd"]
      if (this._isInternalWindow(windowHwnd))
        continue
      if (seenHwnds.Has(windowHwnd))
        throw ValueError("Window backend returned duplicate reconciliation HWND", -1, windowHwnd)
      seenHwnds[windowHwnd] := true
      existingRecord := this.Cache.GetByHwnd(windowHwnd)
      if (!IsObject(existingRecord) || (!summary.Get("stillHidden", false) && this._reconciliationSnapshotChanged(existingRecord, summary))) {
        priorRole := IsObject(existingRecord) ? this._getWindowRole(existingRecord, false) : "ignored"
        refreshedRecord := this._refreshWindow(windowHwnd)
        currentRole := IsObject(refreshedRecord) ? this._getWindowRole(refreshedRecord, false) : "ignored"
        if (priorRole != currentRole)
          this._requestStackRepair(true, "reconcile-role-changed")
        else if (this._isHiddenCandidate(refreshedRecord) && this._needsHiddenFrame(refreshedRecord))
          this._queueHiddenFrame(refreshedRecord)
      } else
        existingRecord.UpdateObservedStackIndex(summary.Get("stackIndex", existingRecord.State.Observed.Get("stackIndex", 0)))
    }
    for cachedHwnd in this.Cache.GetHwnds() {
      if (!seenHwnds.Has(cachedHwnd))
        this.Cache.RemoveByHwnd(cachedHwnd)
    }
    this._repairRecoveredUnsupported()
    this._eventUpdatesPending := false
    this._eventIdentityUpdatesPending := false
    this._resolvePersistedWindows()
    this._preparedAt := A_TickCount
    foregroundRecord := this.Cache.GetByHwnd(this._getForegroundHwnd())
    if (IsObject(foregroundRecord) && this._isManageableRecord(foregroundRecord)) {
      this._recordFocus(foregroundRecord, 0)
      ; While the overview is open, the user picks the workspace there. Another window that becomes active does not switch under the overview and its draft.
      if (this.IsSwitchingEnabled() && !this._overviewOpen && foregroundRecord.WorkspaceId != "" && foregroundRecord.WorkspaceId != this.Model.GetActiveWorkspaceId() && !this._skipMinimizeActivation(foregroundRecord)) {
        this._trace("switch.follow-activation", Map("command", "SwitchWorkspace", "destinationWorkspaceId", foregroundRecord.WorkspaceId, "runtimeRecordId", foregroundRecord.RuntimeRecordId, "appName", foregroundRecord.ExecutableName, "result", "reconcile"))
        ; This pass read every window, and the switch plans every window. A requested repair does not need a second full scan in the switch.
        this._stackRepairRequested := false
        this._stackRepairTrigger := ""
        this._activationFollowHwnd := 0
        this.SwitchWorkspace(foregroundRecord.WorkspaceId)
        return this.Cache.Count()
      }
    }
    this._repairWorkspaceStack()
    this._applyNextHiddenFrame()
    this._applyNextBackgroundFrame()
    this._savePersistedState(false)
    this._notifyStateChanged()
    return this.Cache.Count()
  }

  SetReconciliationPaused(paused) {
    if (!IsObject(this.WindowEventService) || !HasMethod(this.WindowEventService, "SetReconciliationPaused"))
      return false
    this.WindowEventService.SetReconciliationPaused(paused)
    return true
  }

  SwitchWorkspace(workspaceId, diagnosticContext:=0, onPlacementCommitted:=0) {
    if (this._coverPreparing && !IsObject(onPlacementCommitted)) {
      this.Model.GetWorkspace(workspaceId)
      this._coverDestination := workspaceId
      return true
    }
    preparationStarted := false
    details := this._operationDetails(diagnosticContext, "SwitchWorkspace", "", this.Model.GetActiveWorkspaceId(), workspaceId)
    startedAt := this._diagnosticNow()
    succeeded := false
    reason := ""
    this._trace("operation.start", details)
    cover := 0
    try {
      this._requireSwitchingAvailable()
      this.Model.GetWorkspace(workspaceId)
      ; A switch without the overview cross-fades: a copy of the screen covers the window moves and fades out when the windows are in place.
      if (!IsObject(onPlacementCommitted) && IsObject(this.SwitchCover) && workspaceId != this.Model.GetActiveWorkspaceId()) {
        coverStartedAt := this._diagnosticNow()
        ; The cover takes 0.1 to 0.6 s, and timers and events run meanwhile. Without this busy state a reconciliation started a second switch inside this one: the switch took twice as long, and the old copy of the screen came back after it.
        this._preparingOperation := true
        preparationStarted := true
        this._coverPreparing := true
        this._coverDestination := workspaceId
        this._publishActivity()
        try {
          monitors := this._monitors.Length ? this._monitors : (IsObject(this.MonitorBackend) ? this.MonitorBackend.ReadMonitors() : [])
          if (this.SwitchCover.Begin(monitors))
            cover := this.SwitchCover
        } finally this._coverPreparing := false
        workspaceId := this._coverDestination
        details["destinationWorkspaceId"] := workspaceId
        coverDetails := details.Clone()
        coverDetails["result"] := IsObject(cover) ? "ready" : "unavailable"
        if (this.SwitchCover.HasProp("LastCopy"))
          coverDetails["reasonCode"] := "copy-" this.SwitchCover.LastCopy
        if (!IsObject(cover))
          coverDetails["reason"] := this.SwitchCover.HasProp("LastError") ? this.SwitchCover.LastError : ""
        this._trace("switch.cover", coverDetails, coverStartedAt, "debug")
        if (IsObject(cover))
          onPlacementCommitted := ObjBindMethod(cover, "Reveal")
      }
      succeeded := this._runSwitchTransaction(workspaceId, Map(), false, 0, details, 0, true, onPlacementCommitted)
      return succeeded
    } catch Error as operationError {
      reason := operationError.Message
      throw operationError
    } finally {
      ; Also after a failure: the copy must never stay on the screen.
      if (IsObject(cover))
        try cover.Reveal()
      if (preparationStarted)
        this._endPreparation()
      this._finishDiagnosticOperation(details, startedAt, succeeded, reason)
    }
  }

  RequestWorkspaceSwitch(workspaceId) {
    if (!this._repairingWorkspaceStack || !this.IsSwitchingEnabled() || this.IsBackgroundWorkPaused())
      return this.SwitchWorkspace(workspaceId)
    this.Model.GetWorkspace(workspaceId)
    result := this._queuedRepairSwitch = "" ? "queued" : "replaced"
    this._queuedRepairSwitch := workspaceId
    this._trace("switch.queued", Map("command", "SwitchWorkspace", "destinationWorkspaceId", workspaceId, "result", result, "reason", "background-repair"))
    return true
  }

  MoveWindowToWorkspace(workspaceId, windowHwnd:=0, preserveForeground:=false, expectedRuntimeId:="", diagnosticContext:=0, placement:=0) {
    return this._changeWindowPlacement("move", workspaceId, windowHwnd, preserveForeground, expectedRuntimeId, diagnosticContext, placement)
  }

  ResizeWindowInWorkspace(workspaceId, windowHwnd, expectedRuntimeId, diagnosticContext, resize) {
    if (expectedRuntimeId = "" || !(resize is Map))
      throw ValueError("The resize selection is invalid")
    return this._changeWindowPlacement("resize", workspaceId, windowHwnd, true, expectedRuntimeId, diagnosticContext, resize)
  }

  ApplyOverviewDraft(destinationId, edits, focusRuntimeId:="", preserveForeground:=false, diagnosticContext:=0, layouts:=0, onPlacementCommitted:=0) {
    this._requireSwitchingAvailable()
    this.Model.GetWorkspace(destinationId)
    if (!(edits is Map) || Type(focusRuntimeId) != "String" || (layouts != 0 && (!(layouts is Map) || !this.TilingEnabled)))
      throw ValueError("The overview draft is invalid")
    selection := Map("kind", "overview-draft", "edits", this._cloneValue(edits), "runtimeRecordId", focusRuntimeId, "layouts", this._cloneValue(layouts))
    return this._runSwitchTransaction(destinationId, Map(), preserveForeground && focusRuntimeId = "", selection, diagnosticContext, 0, true, onPlacementCommitted)
  }

  GetOverviewTileRoot(workspaceId, monitorKey) {
    if (!this.TilingEnabled || !this._findMonitorByKey(monitorKey))
      return 0
    return this._readTileRoot(workspaceId, monitorKey, this._sessionTileLayouts, true)
  }

  ; The tile mode of a tiled workspace on a monitor: "overlap" or "strict". An empty string means no tiles there.
  GetOverviewTileMode(workspaceId, monitorKey) {
    if (!this.TilingEnabled)
      return ""
    stored := this.Model.GetWorkspace(workspaceId).LayoutsByMonitor.Get(monitorKey, 0)
    return stored is Map && stored["templateId"] = "split" ? stored.Get("tileMode", "overlap") : ""
  }

  GetOverviewFloatingFrame(runtimeRecordId, monitorKey) {
    if (!this.TilingEnabled)
      return 0
    monitor := this._findMonitorByKey(monitorKey)
    record := this.Cache.GetByRuntimeId(runtimeRecordId)
    if (!(monitor is Map) || !IsObject(record))
      return 0
    placement := record.State.Desired.Get("placement", 0)
    if (!(placement is Map))
      return 0
    return SyntheticWorkspaceGeometry.Resolve(placement, [monitor], monitorKey)["geometry"]
  }

  ; The saved form (monitor key and normalized frame) of a frame that waits for a closed workspace, or 0. The restart hand-off uses it, so a restart keeps the staged frame.
  GetDeferredPlacementForSave(runtimeRecordId) {
    edit := this._deferredOverviewPlacements.Get(runtimeRecordId, 0)
    record := this.Cache.GetByRuntimeId(runtimeRecordId)
    if (!(edit is Map) || !IsObject(record) || !this._overviewPlacementCurrent(record, edit) || edit.Get("layoutKind", "") = "tile" || edit.Get("restoreMaximized", false))
      return 0
    monitor := this._findMonitorByKey(edit["monitorKey"])
    return IsObject(monitor) ? SyntheticWorkspaceGeometry.Capture(this._readRequestedFrame(edit), monitor) : 0
  }

  GetDeferredOverviewPlacement(runtimeRecordId) {
    edit := this._deferredOverviewPlacements.Get(runtimeRecordId, 0)
    if (!(edit is Map) || !this.IsSwitchingEnabled() || !this._overviewPlacementCurrent(this.Cache.GetByRuntimeId(runtimeRecordId), edit))
      return 0
    target := this._readRequestedFrame(edit)
    target["monitorKey"] := edit["monitorKey"]
    return target
  }

  ; A window outside the desktop is not on screen, so a non-destination workspace needs no queued background moves.
  _isHiddenCandidate(record) {
    if (!this._hidesOffscreen() || !IsObject(record) || !this._isManageableRecord(record) || record.OwnerDecoration || record.Classification = "global")
      return false
    rootRecord := this.Cache.GetByHwnd(record.RootOwnerHwnd)
    if (record.Classification = "owned-dialog" && IsObject(rootRecord) && rootRecord.Classification = "global")
      return false
    return record.WorkspaceId != "" && record.WorkspaceId != this.Model.GetActiveWorkspaceId()
  }

  ; A normal hidden window that is on a monitor again must move back outside the desktop.
  _needsHiddenFrame(record) {
    observed := record.State.Observed
    geometry := observed.Get("geometry", 0)
    if (!observed.Get("visible", false) || observed.Get("cloaked", false) || observed.Get("minimized", false) || observed.Get("maximized", false) || observed.Get("fullscreen", false))
      return false
    return geometry is Map && geometry.Get("width", 0) > 0 && geometry.Get("height", 0) > 0 && this._monitors.Length && !this._isOutsideMonitors(geometry)
  }

  _queueHiddenFrame(record) {
    this._hiddenFrameQueue[record.RuntimeRecordId] := true
  }

  ; Move one hidden window that came back on screen. A refusal is only traced. It never stops switching.
  _applyNextHiddenFrame() {
    if (!this._hiddenFrameQueue.Count || !this._hidesOffscreen() || !this.CanStartThumbnailWork() || !IsObject(this._lastCommittedPlan) || this._stackRepairRequested)
      return false
    activeWorkspaceId := this.Model.GetActiveWorkspaceId()
    for runtimeId in this._hiddenFrameQueue.Clone() {
      this._hiddenFrameQueue.Delete(runtimeId)
      record := this.Cache.GetByRuntimeId(runtimeId)
      if (!this._isHiddenCandidate(record) || !this._needsHiddenFrame(record))
        continue
      context := Map("command", "HideWorkspaceWindow", "runtimeRecordId", runtimeId, "workspaceId", record.WorkspaceId)
      succeeded := false
      try succeeded := this._runSwitchTransaction(activeWorkspaceId, Map(), true, Map("kind", "hidden-frame", "runtimeRecordId", runtimeId), context)
      catch Error as hideError {
        context["reason"] := hideError.Message
        this._trace("hidden.frame.refused", context, -1, "warning")
      }
      if (this._hiddenFrameQueue.Count && IsObject(this.WindowEventService) && HasMethod(this.WindowEventService, "RequestReconciliation"))
        this.WindowEventService.RequestReconciliation()
      return succeeded
    }
    return false
  }

  _queueBackgroundFrames(deferred) {
    if (!HasMethod(this.PlacementBackend, "CanApplyBackgroundFrame") || this._hidesOffscreen())
      return
    for runtimeId, edit in deferred {
      if (edit = this._deferredOverviewPlacements.Get(runtimeId, 0) || !this._backgroundFrameEligible(this.Cache.GetByRuntimeId(runtimeId), edit))
        continue
      this._backgroundFrameQueue[runtimeId] := edit
      this._backgroundFramesReadyAt := A_TickCount + 2000
    }
  }

  _backgroundFrameEligible(record, edit) {
    if (!this._overviewPlacementCurrent(record, edit) || edit.Get("layoutKind", "") != "" || edit.Get("restoreMaximized", false)
      || !this._canPositionDropWindow(record) || record.State.Observed.Get("topmost", false) || record.State.Desired.Get("topmost", false)
      || !record.State.Observed.Get("resizable", false) || record.State.Observed["monitor"].Get("key", "") != edit["monitorKey"])
      return false
    prior := edit["expected"]
    monitor := this._findMonitorByKey(edit["monitorKey"])
    return prior["width"] = edit["width"] && prior["height"] = edit["height"] && !this._valuesEqual(prior, this._readRequestedFrame(edit))
      && this._frameFitsWorkArea(prior, monitor) && this._frameFitsWorkArea(edit, monitor)
  }

  _applyNextBackgroundFrame() {
    if (!this._backgroundFrameQueue.Count || A_TickCount < this._backgroundFramesReadyAt || !this.CanStartThumbnailWork()
      || !IsObject(this._lastCommittedPlan) || this._stackRepairRequested)
      return false
    activeWorkspaceId := this.Model.GetActiveWorkspaceId()
    for runtimeId, edit in this._backgroundFrameQueue.Clone() {
      this._backgroundFrameQueue.Delete(runtimeId)
      if (edit != this._deferredOverviewPlacements.Get(runtimeId, 0) || edit["workspaceId"] = activeWorkspaceId
        || !this._backgroundFrameEligible(this.Cache.GetByRuntimeId(runtimeId), edit))
        continue
      context := Map("command", "BackgroundWorkspaceFrame", "runtimeRecordId", runtimeId, "workspaceId", edit["workspaceId"])
      try {
        if (this._runSwitchTransaction(activeWorkspaceId, Map(), true, Map("kind", "background-frame", "runtimeRecordId", runtimeId, "edit", edit), context)) {
          this._deferredOverviewPlacements.Delete(runtimeId)
          return true
        }
      } catch Error as frameError {
        context["reason"] := frameError.Message
        this._trace("background.frame.refused", context, -1, "warning")
      }
      return false
    }
    return false
  }

  _changeWindowPlacement(kind, workspaceId, windowHwnd, preserveForeground, expectedRuntimeId, diagnosticContext, placement) {
    operation := kind = "resize" ? "ResizeWindowInWorkspace" : "MoveWindowToWorkspace"
    details := this._operationDetails(diagnosticContext, operation, expectedRuntimeId, "", workspaceId)
    startedAt := this._diagnosticNow()
    succeeded := false
    reason := ""
    preparationStarted := false
    this._trace("operation.start", details)
    try {
      this._requireSwitchingAvailable()
      this._preparingOperation := true
      preparationStarted := true
      this._publishActivity()
      this.Model.GetWorkspace(workspaceId)
      expectedRecord := expectedRuntimeId != "" ? this.Cache.GetByRuntimeId(expectedRuntimeId) : 0
      if (expectedRuntimeId != "" && (!IsObject(expectedRecord) || expectedRecord.Hwnd != windowHwnd))
        throw ValueError("The selected workspace window is no longer available")
      expectedSourceId := IsObject(expectedRecord) ? expectedRecord.WorkspaceId : ""
      if (expectedSourceId != "")
        details["sourceWorkspaceId"] := expectedSourceId
      selection := Map("kind", kind, "hwnd", windowHwnd, "runtimeRecordId", expectedRuntimeId, "sourceWorkspaceId", expectedSourceId, "workspaceId", workspaceId, "placement", placement)
      succeeded := this._runSwitchTransaction(this.Model.GetActiveWorkspaceId(), Map(), preserveForeground, selection, details)
      return succeeded
    } catch Error as operationError {
      reason := operationError.Message
      throw operationError
    } finally {
      if (preparationStarted)
        this._endPreparation()
      this._finishDiagnosticOperation(details, startedAt, succeeded, reason)
    }
  }

  MoveWindowAndSwitchWorkspace(workspaceId, windowHwnd:=0) {
    this._requireSwitchingAvailable()
    this.Model.GetWorkspace(workspaceId)
    this.Refresh()
    assignmentRollback := this._assignOwnerGroupToWorkspace(this._resolveActionRecord(windowHwnd), workspaceId)
    return this._runSwitchTransaction(workspaceId, assignmentRollback, false, 0, 0, 0, true)
  }

  RestoreAllWindows() {
    if (!this._isRunning)
      throw Error("Synthetic workspace runtime is not running")
    if (!IsObject(this.PlacementBackend))
      throw Error("Synthetic Workspaces capability unavailable: workspace placement")
    saveCurrentPlacement := !this._transactionGuard && this.IsSwitchingEnabled()
    this._queuedRepairSwitch := ""
    this._backgroundFrameQueue.Clear()
    this._hiddenFrameQueue.Clear()
    this._switchingEnabled := false
    this._stopThumbnails()
    this._publishActivity()
    this._lastCommittedPlan := 0
    if (!this._transactionGuard)
      try this.Refresh()
    if (saveCurrentPlacement) {
      this._saveActiveObservedAsDesired()
      this._takeDeferredPlacementsForRestore()
      if (IsObject(this.Persistence))
        this.Persistence.Save(true)
    }
    this._clearAllPending()
    restoreSucceeded := this._emergencyRestore(Map("command", "RestoreAllWindows"))
    this._switchingEnabled := false
    return restoreSucceeded
  }

  ; A frame staged in the overview for a window on a closed workspace waits in memory until that workspace opens. When all windows come back (exit, suspend), use it as the frame of the window, so it is restored and saved with the new size.
  _takeDeferredPlacementsForRestore() {
    for runtimeId, edit in this._deferredOverviewPlacements.Clone() {
      record := this.Cache.GetByRuntimeId(runtimeId)
      ; Switching is already off here, so read the edit itself. A stale edit (the window changed since) is not used.
      if (!IsObject(record) || !this._overviewPlacementCurrent(record, edit) || edit.Get("layoutKind", "") = "tile" || edit.Get("restoreMaximized", false))
        continue
      frame := this._readRequestedFrame(edit)
      desired := record.State.Desired
      if (desired.Get("maximized", false) || desired.Get("fullscreen", false) || desired.Get("minimized", false))
        continue
      try this._captureDesiredPlacement(desired, Map("geometry", frame, "topmost", desired.Get("topmost", false)))
    }
    this._deferredOverviewPlacements := Map()
  }

  PrepareForSuspend() {
    if (!this._isRunning || this._suspended)
      return false
    restoreSucceeded := this.RestoreAllWindows()
    this._suspended := true
    if (!restoreSucceeded)
      throw Error("Synthetic workspace suspend cleanup failed")
    return true
  }

  ResumeAfterSuspend() {
    if (!this._isRunning || !this._suspended)
      return false
    try {
      this.Refresh()
      this._switchingEnabled := true
      this._suspended := false
      this._startThumbnails()
      this._publishActivity()
      return true
    } catch Error as resumeError {
      this._switchingEnabled := false
      throw resumeError
    }
  }

  IsSwitchingEnabled() {
    return this._isRunning && this._switchingEnabled && !this._suspended
  }

  _runSwitchTransaction(destinationWorkspaceId, assignmentRollback, preserveForeground:=false, selection:=0, diagnosticContext:=0, priorCoverSample:=0, applyDeferred:=false, onPlacementCommitted:=0) {
    if (this._transactionGuard)
      throw Error("A synthetic workspace switch is already active")
    this.LastSwitchError := ""
    this._transactionGuard := true
    this._setTransactionPhase("refresh", 0)
    this._transactionCandidates := Map()
    this._transactionAssignments := assignmentRollback
    this._preserveForeground := preserveForeground
    this._requestedFocusRuntimeId := ""
    sourceWorkspaceId := this.Model.GetActiveWorkspaceId()
    traceDetails := this._operationDetails(diagnosticContext, "SwitchWorkspace", "", sourceWorkspaceId, destinationWorkspaceId)
    traceDestination := diagnosticContext is Map && (traceDetails["command"] = "SwitchWorkspace" || traceDetails["command"] = "RepairWorkspaceStack")
    transactionStartedAt := this._diagnosticNow()
    this._trace("transaction.start", traceDetails)
    ; Windows draws a new wallpaper about one second after the call. Start it now, while the overview still covers the desktop. A failed switch puts the active picture back through _notifyStateChanged.
    this._syncWallpaper(destinationWorkspaceId)
    this._syncDesktopTint(destinationWorkspaceId)
    plan := 0
    drop := 0
    overviewBatch := 0
    rollbackSnapshot := 0
    candidateFocusHistories := 0
    committed := false
    unsafeStack := false
    rollbackSucceeded := true
    checkingSelection := false
    lastFailureReason := "workspace switch verification failed"
    nativeApplyAttempted := false
    placementPresented := false
    placementVerified := false
    try {
      this.SetReconciliationPaused(true)
      if (!this._tryRefreshCachedSwitchWindows(traceDetails))
        this.Refresh(traceDetails)
      prepareStartedAt := this._diagnosticNow()
      if (selection is Map) {
        checkingSelection := true
        if (selection["kind"] = "move" || selection["kind"] = "resize") {
          isResize := selection["kind"] = "resize"
          windowHwnd := selection["hwnd"]
          expectedRuntimeId := selection["runtimeRecordId"]
          if (expectedRuntimeId != "") {
            record := this.Cache.GetByHwnd(windowHwnd)
            if (!IsObject(record) || record.RuntimeRecordId != expectedRuntimeId || record.WorkspaceId != selection["sourceWorkspaceId"])
              throw ValueError("The selected workspace window changed before the move")
          }
          if (!isResize)
            record := this._resolveActionRecord(windowHwnd)
          traceDetails["runtimeRecordId"] := record.RuntimeRecordId
          traceDetails["sourceWorkspaceId"] := record.WorkspaceId
          positionRequest := selection.Get("placement", 0)
          if (isResize) {
            if (record.WorkspaceId != selection["workspaceId"])
              throw ValueError("The selected window changed workspace before the resize")
            drop := this._preparePositionedDrop(record, selection["workspaceId"], positionRequest, true)
          } else if (IsObject(positionRequest) || positionRequest != 0)
            drop := this._preparePositionedDrop(record, selection["workspaceId"], positionRequest)
          if (!isResize) {
            assignmentRollback := this._assignOwnerGroupToWorkspace(record, selection["workspaceId"])
            this._transactionAssignments := assignmentRollback
          }
        } else if (selection["kind"] = "background-frame") {
          record := this.Cache.GetByRuntimeId(selection["runtimeRecordId"])
          edit := selection["edit"]
          if (!this._backgroundFrameEligible(record, edit) || record.WorkspaceId = sourceWorkspaceId)
            throw ValueError("The queued window is no longer safe to move")
          drop := this._prepareOverviewEdit(record, edit)
          if (drop.Positions.Count != 1)
            throw ValueError("A queued move must not move owned windows")
          ; Use the existing single-window apply and exact read-back, without focus or stack writes.
          drop.Resize := true
        } else if (selection["kind"] = "hidden-frame") {
          record := this.Cache.GetByRuntimeId(selection["runtimeRecordId"])
          if (!IsObject(record) || !this._isHiddenCandidate(record) || !this._needsHiddenFrame(record) || record.WorkspaceId = destinationWorkspaceId)
            throw ValueError("The hidden window is no longer safe to move")
          ; Plan a write for this window only. Other windows keep their current state.
          this._hiddenFrameRuntimeId := record.RuntimeRecordId
        } else if (selection["kind"] = "overview-draft") {
          overviewBatch := this._prepareOverviewBatch(destinationWorkspaceId, selection["edits"], selection["runtimeRecordId"], selection["layouts"])
          for editedRuntimeId, prepared in overviewBatch.Edits {
            if (prepared.Record.WorkspaceId = prepared.Drop.WorkspaceId)
              continue
            for runtimeRecordId, priorWorkspaceId in this._assignOwnerGroupToWorkspace(prepared.Record, prepared.Drop.WorkspaceId, prepared.Drop.Monitor["key"])
              assignmentRollback[runtimeRecordId] := priorWorkspaceId
          }
        } else {
          runtimeRecordId := selection["runtimeRecordId"]
          record := this.Cache.GetByRuntimeId(runtimeRecordId)
          available := IsObject(record) && this._isWorkspaceAssignableRecord(record) && this._isManageableRecord(record) && record.WorkspaceId != "" && record.State.Observed.Get("visible", false)
          if (!available)
            throw ValueError("The selected workspace window is no longer available")
          destinationWorkspaceId := record.WorkspaceId
          traceDetails["destinationWorkspaceId"] := destinationWorkspaceId
          this._requestedFocusRuntimeId := runtimeRecordId
        }
      }
      if (applyDeferred && !IsObject(overviewBatch) && (this._deferredOverviewPlacements.Count || this.TilingEnabled))
        overviewBatch := this._prepareOverviewBatch(destinationWorkspaceId)
      if (applyDeferred && this.TilingEnabled)
        this._prepareActiveTileDrops(destinationWorkspaceId, overviewBatch)
      checkingSelection := false
      priorFocusHwnd := this._getForegroundHwnd()
      rollbackSnapshot := this._captureRuntimeSnapshot()
      candidateFocusHistories := this._buildCandidateFocusHistories(sourceWorkspaceId, priorFocusHwnd)
      transactionId := "switch-" this._nextTransactionNumber
      this._nextTransactionNumber += 1
      traceDetails["transactionId"] := transactionId
      plan := this._buildSwitchPlan(transactionId, sourceWorkspaceId, destinationWorkspaceId, rollbackSnapshot, candidateFocusHistories, priorFocusHwnd, drop, overviewBatch)
      if (selection is Map && selection["kind"] = "background-frame")
        plan["backgroundFrame"] := true
      this._trace("plan.prepare", traceDetails, prepareStartedAt, "debug", Map("count", plan["windows"].Length))
      ; One pass: apply, one cheap check for the log, read back, commit. Outside events during the pass are normal events, not a reason to stop.
      traceDetails["attempt"] := 1
      if (traceDestination) {
        plan["captureDestinationBands"] := true
        this._traceDestinationWindows(plan, traceDetails, false, priorCoverSample)
      }
      if (IsObject(this.AwaitCover) && !this.AwaitCover.Call()) {
        checkingSelection := true
        throw ValueError("The desktop transition could not start. The workspace was not changed.")
      }
      this._markPlanPending(plan)
      this._activePlan := plan
      ; Deliver queued events first. They update the cache; only a lost event delivery stops the pass.
      this._setTransactionPhase("before-apply", 1)
      this._drainCapturedWindowEvents()
      if (this._windowEventDeliveryFailed)
        throw Error("Native window event delivery failed before placement")
      this._captureBeforeHide(plan)
      this._setTransactionPhase("apply", 1)
      applyResult := 0
      applyStartedAt := this._diagnosticNow()
      this._trace("apply.start", traceDetails, -1, "debug", Map("count", plan["windows"].Length, "pendingCount", plan["pendingEntries"].Length))
      nativeApplyAttempted := true
      try applyResult := this.PlacementBackend.ApplyPlan(plan)
      catch Error as applyError
        applyResult := Map("success", false, "unsafeStack", true, "reason", applyError.Message)
      applySucceeded := IsObject(applyResult) ? !!applyResult.Get("success", false) : !!applyResult
      if (IsObject(applyResult)) {
        unsafeStack := unsafeStack || !!applyResult.Get("unsafeStack", false)
        if (applyResult.Get("reason", "") != "")
          lastFailureReason := "phase=apply " applyResult["reason"]
      }
      if (!applySucceeded && lastFailureReason = "workspace switch verification failed")
        lastFailureReason := "phase=apply window state operation failed"
      this._trace("apply.end", traceDetails, applyStartedAt, applySucceeded ? "debug" : "warning", Map("success", applySucceeded, "result", plan.Get("applyParts", ""), "reason", applySucceeded ? "" : lastFailureReason))
      ; The backend reports a queued move of a window that is not responding once per new target.
      hungMoves := plan.Get("hungMoves", [])
      if (hungMoves.Length)
        this._trace("placement.hung-window", traceDetails, -1, "warning", Map("count", hungMoves.Length, "reason", SyntheticWorkspaceDiagnostics.SafeText(hungMoves[1])))
      if (plan.Get("focusRefused", "") != "") {
        this._trace("focus.refused", traceDetails, -1, "warning", Map("reason", plan["focusRefused"], "result", "placement-only"))
        ; Windows now gives the focus to some window, often one of the old workspace. That is not a choice of the user, so do not switch back to it.
        if (sourceWorkspaceId != destinationWorkspaceId) {
          this._focusRefusedUntil := A_TickCount + SyntheticWorkspaceRuntime.FocusRefusedMs
          this._focusRefusedSource := sourceWorkspaceId
        }
      }
      ; A single window write outside the active workspace refuses only that request.
      if (!applySucceeded && ((plan.Get("backgroundFrame", false) && !plan.Get("resizeQueued", false)) || plan.Get("geometryOnly", false)) && !this._windowEventDeliveryFailed) {
        checkingSelection := true
        throw ValueError(lastFailureReason)
      }
      ; A focus request that is still in progress can bring its window up late. Wait for it only, not for the check of all windows.
      if (applySucceeded && plan.Get("pendingFocusShellRaise", false) && HasMethod(this.PlacementBackend, "SettleFocus"))
        try this.PlacementBackend.SettleFocus(plan)
      ; The windows are in place. Start the reveal now: the check below and the read-back only read the windows, and a slow program makes them take half a second.
      if (applySucceeded && IsObject(onPlacementCommitted) && !plan.Get("pendingFocusShellRaise", false) && !IsObject(plan["resizeWindow"]) && !this._windowEventDeliveryFailed && this.IsRunning() && this.IsSwitchingEnabled()) {
        this._waitForWallpaper(traceDetails)
        placementPresented := true
        try onPlacementCommitted.Call()
      }
      verified := false
      if (applySucceeded) {
        this._setTransactionPhase("verify")
        verifyStartedAt := this._diagnosticNow()
        lastFailureReason := "phase=verify workspace switch verification failed"
        try verified := HasMethod(this.PlacementBackend, "FinishPlan") ? !!this.PlacementBackend.FinishPlan(plan) : !!this.PlacementBackend.VerifyPlan(plan)
        catch Error as verifyError {
          if (this._windowEventDeliveryFailed)
            throw verifyError
          lastFailureReason := "phase=verify " verifyError.Message
        }
        if (!verified && HasProp(this.PlacementBackend, "LastVerificationError") && Type(this.PlacementBackend.LastVerificationError) = "String" && this.PlacementBackend.LastVerificationError != "")
          lastFailureReason := "phase=verify " this.PlacementBackend.LastVerificationError
        unsafeStack := unsafeStack || plan.Get("unsafeStack", false)
        this._trace("verify.end", traceDetails, verifyStartedAt, verified ? "debug" : "warning", Map("success", verified, "reason", verified ? plan.Get("foregroundChanged", "") : lastFailureReason))
      }
      this._drainCapturedWindowEvents()
      if (this._windowEventDeliveryFailed)
        throw Error("Native window event delivery failed during placement")
      if (!this._transactionGuard || this._activePlan != plan || !this.IsRunning())
        throw Error("Synthetic workspace switch was stopped during placement")
      if (applySucceeded && verified && this.IsSwitchingEnabled()) {
        if (IsObject(onPlacementCommitted) && !placementPresented) {
          this._waitForWallpaper(traceDetails)
          placementPresented := true
          try onPlacementCommitted.Call()
        }
        this._setTransactionPhase("read-back")
        readBackStartedAt := this._diagnosticNow()
        try this._readBackPlan(plan, traceDetails)
        this._trace("read-back.end", traceDetails, readBackStartedAt)
        this._commitSwitchPlan(plan)
        if (IsObject(overviewBatch)) {
          try this._queueBackgroundFrames(overviewBatch.Deferred)
          this._deferredOverviewPlacements := overviewBatch.Deferred
          if (overviewBatch.Layouts.Count) {
            this._sessionTileLayouts := overviewBatch.SessionLayouts
            for workspaceId, nativeLayouts in overviewBatch.Layouts
              this.Model.GetWorkspace(workspaceId).LayoutsByMonitor := nativeLayouts
          }
        }
        this._trace("commit", traceDetails, -1, "debug", Map("committed", true, "activeWorkspaceId", this.Model.GetActiveWorkspaceId()))
        this._lastCommittedPlan := plan
        this._stackRepairRequested := false
        this._stackRepairTrigger := ""
        committed := true
        placementVerified := true
        if (!IsObject(plan["resizeWindow"]))
          this._syncCoverColor()
        if (traceDestination)
          this._traceDestinationWindows(plan, traceDetails, true)
        return true
      }
      ; This pass is partial, but the catch below still commits it. The windows do not move any more, so do not hold the cover for the read-back.
      if (IsObject(onPlacementCommitted) && !placementPresented && !plan.Get("resizeRestored", false)) {
        this._waitForWallpaper(traceDetails)
        placementPresented := true
        try onPlacementCommitted.Call()
      }
      throw Error("Synthetic workspace switch failed: " lastFailureReason)
    } catch Error as transactionError {
      if (!checkingSelection && !nativeApplyAttempted && !this._windowEventDeliveryFailed && this.IsSwitchingEnabled()) {
        this._trace("transaction.cancelled", traceDetails, -1, "warning", Map("reason", transactionError.Message, "committed", false))
        throw ValueError("The window changed before placement. Try the action again.", -1, "workspace-request-changed")
      }
      if ((checkingSelection || (IsObject(plan) && plan.Get("resizeRestored", false))) && !this._windowEventDeliveryFailed)
        throw transactionError
      ; Placement is best effort. Windows were written, so keep the new workspace assignments and the destination, log what did not land, and keep switching on.
      if (IsObject(plan) && !this._windowEventDeliveryFailed && this.IsRunning()) {
        this._acceptPartialPlan(plan, overviewBatch, traceDetails, transactionError.Message, unsafeStack)
        committed := true
        return true
      }
      this._switchingEnabled := false
      this._lastCommittedPlan := 0
      if (IsObject(plan)) {
        rollbackStartedAt := this._diagnosticNow()
        this._trace("rollback.start", traceDetails, -1, "warning", Map("reason", transactionError.Message))
        try rollbackSucceeded := !!this.PlacementBackend.RollbackPlan(plan)
        catch
          rollbackSucceeded := false
        this._trace("rollback.end", traceDetails, rollbackStartedAt, rollbackSucceeded ? "warning" : "error", Map("success", rollbackSucceeded))
      }
      if (IsObject(rollbackSnapshot))
        this._restoreRuntimeSnapshot(rollbackSnapshot)
      if (!unsafeStack && rollbackSucceeded && !this._windowEventDeliveryFailed && IsObject(plan) && plan.Get("rollbackConfirmed", false)) {
        recovered := false
        try {
          this._readBackPlan(plan, traceDetails, true)
          recovered := this.IsRunning() && !this._windowEventDeliveryFailed
          for windowPlan in plan["windows"] {
            record := this.Cache.GetByHwnd(windowPlan["hwnd"])
            if (!IsObject(record) || record.RuntimeRecordId != windowPlan["runtimeRecordId"] || record.Classification != windowPlan["classification"])
              recovered := false
          }
        }
        if (recovered) {
          this._switchingEnabled := true
          this._trace("transaction.recovered", traceDetails, -1, "warning", Map("reason", transactionError.Message, "committed", false, "result", "windows-restored-covers-removed"))
          throw ValueError("The window action failed. Its changes were restored; you can try again.", -1, "workspace-request-restored")
        }
      }
      this._reportFailure(transactionError.Message, traceDetails)
      if (unsafeStack || !rollbackSucceeded || this._windowEventDeliveryFailed) {
        try this._emergencyRestore(traceDetails)
        this._switchingEnabled := false
      }
      throw transactionError
    } finally {
      if (IsObject(plan) && traceDestination)
        plan["captureDestinationBands"] := false
      if (diagnosticContext is Map) {
        diagnosticContext["committed"] := committed
        for fieldName in ["transactionId", "attempt", "runtimeRecordId", "sourceWorkspaceId", "destinationWorkspaceId"] {
          if (traceDetails.Has(fieldName))
            diagnosticContext[fieldName] := traceDetails[fieldName]
        }
      }
      if (!committed)
        this._restoreAssignments(assignmentRollback)
      this._clearAllPending()
      ; The check and the read-back of this switch were good, so the next switch can use the cache at once. A partial switch needs a new read.
      this._preparedAt := placementVerified ? A_TickCount : 0
      this._finishingTransaction := true
      this._transactionGuard := false
      this._setTransactionPhase("cleanup")
      this._transactionCandidates := Map()
      this._transactionAssignments := Map()
      this._activePlan := 0
      this._preserveForeground := false
      this._requestedFocusRuntimeId := ""
      this._hiddenFrameRuntimeId := ""
      try {
        try {
          if (IsObject(plan) && HasMethod(this.PlacementBackend, "CompleteTransaction"))
            this.PlacementBackend.CompleteTransaction(plan["transactionId"])
        } finally this.SetReconciliationPaused(false)
        if (committed) {
          if (IsObject(onPlacementCommitted) && !placementPresented) {
            this._waitForWallpaper(traceDetails)
            try onPlacementCommitted.Call()
          }
          this._setTransactionPhase("save")
          saveStartedAt := this._diagnosticNow()
          ; Schedule the file write. A synchronous write took 250 to 500 ms here and held the overview exit. The store writes 250 ms later, when the runtime is idle, and Stop still saves at once.
          this._savePersistedState(false)
          this._trace("state.save", traceDetails, saveStartedAt)
        }
        this._trace("transaction.end", traceDetails, transactionStartedAt, committed ? "debug" : "error", Map("committed", committed, "switchingEnabled", this.IsSwitchingEnabled(), "activeWorkspaceId", this.Model.GetActiveWorkspaceId()))
        this._notifyStateChanged()
      } finally {
        this._finishingTransaction := false
        this._setTransactionPhase("", 0)
      }
    }
  }

  _buildSwitchPlan(transactionId, sourceWorkspaceId, destinationWorkspaceId, rollbackSnapshot, candidateFocusHistories, priorFocusHwnd, drop:=0, overviewBatch:=0) {
    if (this._requestedFocusRuntimeId != "") {
      focusRecord := this.Cache.GetByRuntimeId(this._requestedFocusRuntimeId)
      if (!IsObject(focusRecord) || !this._isManageableRecord(focusRecord) || focusRecord.WorkspaceId != destinationWorkspaceId)
        throw Error("The requested focus window changed during the workspace switch")
      rootRecord := this.Cache.GetByHwnd(focusRecord.RootOwnerHwnd)
      this._moveRuntimeIdToHistoryFront(candidateFocusHistories[destinationWorkspaceId], IsObject(rootRecord) ? rootRecord.RuntimeRecordId : focusRecord.RuntimeRecordId)
    }
    windowPlans := []
    hungWindows := []
    resizeWindow := 0
    isResize := IsObject(drop) && drop.Resize
    for record in this.Cache.GetAll() {
      if (this._getWindowRole(record, false) = "ignored" || this._isInternalWindow(record.Hwnd))
        continue
      individualDrop := IsObject(overviewBatch) ? overviewBatch.Frames.Get(record.RuntimeRecordId, drop) : drop
      windowPlan := this._buildWindowPlan(record, sourceWorkspaceId, destinationWorkspaceId, rollbackSnapshot, individualDrop)
      ; A window that is not responding cannot answer a normal move. It is not part of the checked pass, so it never makes a switch partial. The backend queues one move for it, which Windows applies when the window runs again.
      if (!record.Responsive) {
        if (windowPlan["applyGeometry"] && windowPlan["role"] != "ignored" && windowPlan["classification"] != "unsupported")
          hungWindows.Push(Map("hwnd", record.Hwnd, "record", record, "geometry", this._cloneValue(windowPlan["target"]["geometry"]), "hide", !!windowPlan["hideOffscreen"], "candidateDesired", windowPlan["candidateDesired"],
            "hideOffscreen", windowPlan["hideOffscreen"], "visibleFrame", windowPlan["visibleFrame"], "applyGeometry", true))
        continue
      }
      if (IsObject(overviewBatch) && overviewBatch.Frames.Has(record.RuntimeRecordId)) {
        windowPlan["draftFrame"] := true
        if (individualDrop.Resize && individualDrop.Root = record.RuntimeRecordId) {
          windowPlan["resizePid"] := record.Pid
          windowPlan["draftResize"] := true
          if (windowPlan.Get("applyMaximized", false) && this._valuesEqual(windowPlan["target"]["geometry"], windowPlan["current"].Get("normalGeometry", Map())))
            windowPlan["nativeRestorePosition"] := individualDrop.Positions[record.RuntimeRecordId]
        }
      }
      if (this._hiddenFrameRuntimeId != "") {
        ; A hidden-frame plan moves one inactive window back outside the desktop. It writes no other state.
        if (record.RuntimeRecordId != this._hiddenFrameRuntimeId) {
          windowPlan["target"] := this._cloneValue(windowPlan["current"])
          windowPlan["applyGeometry"] := false
          windowPlan["hideOffscreen"] := false
          windowPlan["restoreHiddenMaximized"] := false
          windowPlan["keepDesired"] := true
        } else
          windowPlan["target"]["topmost"] := !!windowPlan["current"].Get("topmost", false)
        windowPlan["applyTopmost"] := false
        windowPlan["applyMinimized"] := false
        windowPlan["applyMaximized"] := false
      }
      if (isResize) {
        windowPlan["target"] := this._cloneValue(windowPlan["current"])
        selected := record.RuntimeRecordId = drop.Root
        windowPlan["applyGeometry"] := selected
        windowPlan["applyTopmost"] := false
        windowPlan["applyMinimized"] := false
        windowPlan["moveOffscreen"] := false
        windowPlan["hideOffscreen"] := false
        windowPlan["restoreHiddenMaximized"] := false
        if (selected) {
          windowPlan["target"]["geometry"] := this._cloneValue(drop.Positions[drop.Root].Target)
          windowPlan["resizePid"] := record.Pid
          resizeWindow := windowPlan
        }
      }
      windowPlans.Push(windowPlan)
    }
    bandPlan := this._buildBandPlan(windowPlans)
    focusHwnd := this._preserveForeground ? 0 : this._selectDestinationFocus(destinationWorkspaceId, candidateFocusHistories[destinationWorkspaceId], windowPlans)
    plan := Map(
      "transactionId", transactionId,
      "sourceWorkspaceId", sourceWorkspaceId,
      "destinationWorkspaceId", destinationWorkspaceId,
      "priorFocusHwnd", priorFocusHwnd,
      "preserveForeground", this._preserveForeground,
      "backgroundRepair", this._repairingWorkspaceStack && this._hiddenFrameRuntimeId = "",
      "focusHwnd", focusHwnd,
      "focusHistories", candidateFocusHistories,
      "windows", windowPlans,
      "hungWindows", hungWindows,
      "resizeWindow", resizeWindow,
      "activeGroups", bandPlan["activeGroups"],
      "inactiveGroups", bandPlan["inactiveGroups"],
      "specialTopmostGroups", bandPlan["specialTopmostGroups"],
      "shellHwnds", bandPlan["shellHwnds"],
      "inactiveHwnds", bandPlan["inactiveHwnds"],
      "pendingEntries", [],
      "geometryOnly", this._hiddenFrameRuntimeId != ""
    )
    this._preparePendingEntries(plan)
    return plan
  }

  _buildWindowPlan(record, sourceWorkspaceId, destinationWorkspaceId, rollbackSnapshot, drop:=0) {
    currentState := this._cloneValue(record.State.Observed)
    if (rollbackSnapshot.Has(record.RuntimeRecordId))
      priorState := this._cloneValue(rollbackSnapshot[record.RuntimeRecordId]["observed"])
    else
      priorState := this._cloneValue(currentState)
    isRepairPass := this._transactionCandidates.Has(record.RuntimeRecordId)
    candidateDesired := this._cloneValue(isRepairPass ? this._transactionCandidates[record.RuntimeRecordId] : record.State.Desired)
    candidateDesired["workspaceId"] := record.WorkspaceId
    if (!candidateDesired.Has("geometry") || !(candidateDesired["geometry"] is Map) || !candidateDesired["geometry"].Count)
      candidateDesired["geometry"] := this._cloneValue(currentState.Get("geometry", Map()))
    if (!candidateDesired.Has("topmost"))
      candidateDesired["topmost"] := !!currentState.Get("topmost", false)
    if (!candidateDesired.Has("fullscreen"))
      candidateDesired["fullscreen"] := !!currentState.Get("fullscreen", false)
    if (!candidateDesired.Has("minimized"))
      candidateDesired["minimized"] := !!currentState.Get("minimized", false)
    priorWorkspaceId := this._transactionAssignments.Get(record.RuntimeRecordId, record.WorkspaceId)
    if (!isRepairPass && priorWorkspaceId = sourceWorkspaceId && this._isManageableRecord(record) && !record.RestoredPlacementPending)
      this._captureDesiredPlacement(candidateDesired, currentState)
    requestedFocus := this.Cache.GetByRuntimeId(this._requestedFocusRuntimeId)
    requestedRootHwnd := IsObject(requestedFocus) ? (requestedFocus.RootOwnerHwnd ? requestedFocus.RootOwnerHwnd : requestedFocus.Hwnd) : 0
    recordRootHwnd := record.RootOwnerHwnd ? record.RootOwnerHwnd : record.Hwnd
    isRequestedGroup := requestedRootHwnd && recordRootHwnd = requestedRootHwnd
    if (isRequestedGroup)
      candidateDesired["minimized"] := false
    dropGeometry := IsObject(drop) ? drop.Positions.Get(record.RuntimeRecordId, 0) : 0
    if (!IsObject(dropGeometry) && candidateDesired.Has("tilePlacement")) {
      tileMonitorKey := candidateDesired["tilePlacement"]
      tileLayout := record.WorkspaceId = "" ? 0 : this.Model.GetWorkspace(record.WorkspaceId).LayoutsByMonitor.Get(tileMonitorKey, 0)
      if (!this.TilingEnabled || priorWorkspaceId != record.WorkspaceId || !(tileLayout is Map) || tileLayout.Get("templateId", "") != "split")
        candidateDesired.Delete("tilePlacement")
    }
    if (IsObject(dropGeometry)) {
      if (HasProp(drop, "RestoreMaximized") && drop.RestoreMaximized) {
        candidateDesired["maximized"] := false
        candidateDesired["fullscreen"] := false
      } else if (currentState.Get("maximized", false))
        candidateDesired["specialMonitorKey"] := drop.Monitor["key"]
      if (drop.LayoutKind = "tile") {
        if (!candidateDesired.Has("placement"))
          this._captureDesiredPlacement(candidateDesired, currentState)
        candidateDesired["tilePlacement"] := drop.Monitor["key"]
      } else if (!currentState.Get("maximized", false) || !candidateDesired.Get("maximized", true)) {
        if (candidateDesired.Has("tilePlacement"))
          candidateDesired.Delete("tilePlacement")
        candidateDesired["geometry"] := this._cloneValue(dropGeometry.Target)
        candidateDesired["placement"] := SyntheticWorkspaceGeometry.Capture(dropGeometry.Target, drop.Monitor)
      }
      if (candidateDesired.Has("temporaryFallback"))
        candidateDesired.Delete("temporaryFallback")
    }
    rootRecord := this.Cache.GetByHwnd(record.RootOwnerHwnd)
    isGlobal := record.Classification = "global" || (record.Classification = "owned-dialog" && IsObject(rootRecord) && rootRecord.Classification = "global")
    isActive := isGlobal || (record.WorkspaceId != "" && record.WorkspaceId = destinationWorkspaceId)
    manageable := this._isManageableRecord(record)
    hidesOffscreen := this._hidesOffscreen()
    ; Offscreen mode hides a maximized window with minimize, because Windows owns its frame. Remember the state, so the entry restores it.
    if (hidesOffscreen && manageable && !isActive && !candidateDesired["fullscreen"] && !candidateDesired["minimized"] && currentState.Get("maximized", false) && !currentState.Get("minimized", false))
      candidateDesired["maximized"] := true
    ; The backend minimizes the ghost copy of a hung window that it hides, and the window is minimized when it responds. Remember this, so the window is restored when its workspace is active and it responds.
    if (manageable && hidesOffscreen && !isActive && !record.Responsive && !currentState.Get("minimized", false) && !candidateDesired["minimized"])
      candidateDesired["hungMinimized"] := true
    hungRestore := manageable && isActive && record.Responsive && candidateDesired.Get("hungMinimized", false) && currentState.Get("minimized", false)
    if (manageable && isActive && record.Responsive && candidateDesired.Has("hungMinimized"))
      candidateDesired.Delete("hungMinimized")
    if (!isRepairPass)
      this._transactionCandidates[record.RuntimeRecordId] := this._cloneValue(candidateDesired)
    currentlyMaximized := currentState.Get("maximized", false) && !currentState.Get("minimized", false)
    hideByMinimize := manageable && (!!candidateDesired["fullscreen"] || (hidesOffscreen && (!!candidateDesired.Get("maximized", false) || (!isActive && currentlyMaximized))))
    targetState := this._cloneValue(currentState)
    targetState["geometry"] := this._cloneValue(IsObject(dropGeometry) ? dropGeometry.Target
      : candidateDesired.Get("tilePlacement", false) ? currentState["geometry"] : candidateDesired["geometry"])
    targetState["topmost"] := manageable ? !!candidateDesired["topmost"] && isActive : !!currentState.Get("topmost", false)
    targetState["minimized"] := !!currentState.Get("minimized", false)
    targetState["maximized"] := candidateDesired.Get("maximized", currentState.Get("maximized", false))
    if (hideByMinimize)
      targetState["minimized"] := isActive ? !!candidateDesired["minimized"] : true
    if (isRequestedGroup && isActive)
      targetState["minimized"] := false
    if (hungRestore)
      targetState["minimized"] := !!candidateDesired["minimized"]
    if (this._starting || (this._repairingWorkspaceStack && !this._monitorTopologyChanged))
      targetState["geometry"] := currentState["geometry"].Clone()
    else if (isActive && this._isManageableRecord(record) && !IsObject(dropGeometry) && !candidateDesired.Get("tilePlacement", false)) {
      if (!currentState.Get("minimized", false) && (currentState.Get("maximized", false) || candidateDesired.Get("maximized", false))) {
        targetState["geometry"] := currentState["geometry"].Clone()
        candidateDesired["maximized"] := !!currentState.Get("maximized", false)
        targetState["maximized"] := candidateDesired["maximized"]
        candidateDesired["geometry"] := currentState["geometry"].Clone()
      } else
        this._resolveDesiredPlacement(candidateDesired, targetState)
    }
    role := this._getWindowRole(record, isActive)
    applyMaximized := IsObject(dropGeometry) && manageable && isActive && !!currentState.Get("maximized", false) != targetState["maximized"]
    applyGeometry := !hungRestore && (!this._repairingWorkspaceStack || this._monitorTopologyChanged) && !record.OwnerDecoration && manageable && (isActive || IsObject(dropGeometry)) && !targetState["minimized"] && (applyMaximized || !this._valuesEqual(currentState.Get("geometry", Map()), targetState["geometry"]))
    applyTopmost := manageable && !!currentState.Get("topmost", false) != targetState["topmost"]
    applyMinimized := manageable && (hideByMinimize || isRequestedGroup || hungRestore) && !!currentState.Get("minimized", false) != targetState["minimized"]
    ; Windows restores the maximized frame of a window that was hidden by minimize. Do not write a normal frame to it.
    restoreHiddenMaximized := hidesOffscreen && hideByMinimize && !candidateDesired["fullscreen"] && isActive && currentState.Get("minimized", false) && !targetState["minimized"]
    if (restoreHiddenMaximized) {
      targetState["maximized"] := true
      applyGeometry := false
    }
    ; Offscreen mode moves a normal inactive window outside the desktop with the same size. Every pass checks it, so a startup or a repair also hides a window that came back.
    hideOffscreen := hidesOffscreen && !isActive && manageable && !record.OwnerDecoration && !targetState["minimized"] && currentState.Get("visible", false)
      && !currentState.Get("cloaked", false) && !currentState.Get("minimized", false) && !currentState.Get("maximized", false)
    visibleFrame := 0
    if (hideOffscreen) {
      visibleFrame := this._readOnScreenFrame(IsObject(dropGeometry) ? dropGeometry.Target : candidateDesired["geometry"])
      targetState["geometry"] := this.PlacementBackend.GetHiddenFrame(visibleFrame)
      applyGeometry := !this._rectanglesEqual(currentState.Get("geometry", Map()), targetState["geometry"])
    }
    return Map(
      "record", record,
      "runtimeRecordId", record.RuntimeRecordId,
      "hwnd", record.Hwnd,
      "rootOwnerHwnd", record.RootOwnerHwnd ? record.RootOwnerHwnd : record.Hwnd,
      "classification", record.Classification,
      "workspaceId", record.WorkspaceId,
      "role", role,
      "prior", priorState,
      "current", currentState,
      "target", targetState,
      "candidateDesired", candidateDesired,
      "applyGeometry", applyGeometry,
      "applyTopmost", applyTopmost,
      "applyMinimized", applyMinimized,
      "applyMaximized", applyMaximized,
      "moveOffscreen", false,
      "hideOffscreen", hideOffscreen,
      "visibleFrame", visibleFrame,
      "restoreHiddenMaximized", restoreHiddenMaximized
    )
  }

  ; The placement backend owns the hiding strategy. The runtime only knows the mode name.
  _hidesOffscreen() {
    backend := this.PlacementBackend
    return IsObject(backend) && HasMethod(backend, "GetInactiveWindowHandling") && HasMethod(backend, "GetHiddenFrame") && backend.GetInactiveWindowHandling() = "offscreen"
  }

  _isOutsideMonitors(geometry) => SyntheticWorkspaceGeometry.IsOutsideMonitors(geometry, this._monitors)

  ; Return the frame on the nearest monitor when a frame is outside every monitor. A hidden frame must never become a visible frame.
  _readOnScreenFrame(geometry) {
    if (!this._isOutsideMonitors(geometry))
      return this._cloneValue(geometry)
    return SyntheticWorkspaceGeometry.Clamp(geometry, SyntheticWorkspaceGeometry.FindMonitorForRect(geometry, this._monitors))
  }

  ; Use the desired frame of a hidden window for planning. Its observed frame is outside the desktop.
  _planningFrame(record) {
    observed := record.State.Observed.Get("geometry", Map())
    desired := record.State.Desired.Get("geometry", 0)
    return this._isOutsideMonitors(observed) && desired is Map && desired.Count && !this._isOutsideMonitors(desired) ? desired : observed
  }

  _buildBandPlan(windowPlans) {
    hidesOffscreen := this._hidesOffscreen()
    groupsByRoot := Map()
    shellPlans := []
    inactiveHwnds := []
    for windowPlan in windowPlans {
      if (windowPlan["role"] = "shell") {
        this._insertWindowPlanByStack(shellPlans, windowPlan)
        continue
      }
      if (windowPlan["role"] != "active" && windowPlan["role"] != "inactive")
        continue
      if (windowPlan["role"] = "inactive")
        inactiveHwnds.Push(windowPlan["hwnd"])
      ; Hidden windows outside the desktop need no z-order band, so their z-order is free.
      if (windowPlan["target"]["minimized"] || (windowPlan["role"] = "inactive" && hidesOffscreen))
        continue
      rootOwnerHwnd := windowPlan["rootOwnerHwnd"]
      if (!groupsByRoot.Has(rootOwnerHwnd))
        groupsByRoot[rootOwnerHwnd] := []
      this._insertWindowPlanByStack(groupsByRoot[rootOwnerHwnd], windowPlan)
    }
    activeGroups := []
    tiledGroups := []
    inactiveGroups := []
    specialTopmostGroups := []
    for rootOwnerHwnd, groupPlans in groupsByRoot {
      groupHwnds := []
      groupIsTopmost := false
      groupIsTiled := false
      for windowPlan in groupPlans {
        groupHwnds.Push(windowPlan["hwnd"])
        groupIsTopmost := groupIsTopmost || !!windowPlan["target"]["topmost"]
        groupIsTiled := groupIsTiled || windowPlan["candidateDesired"].Get("tilePlacement", false)
      }
      if (groupIsTopmost) {
        for windowPlan in groupPlans {
          windowPlan["target"]["topmost"] := true
          windowPlan["applyTopmost"] := !windowPlan["current"].Get("topmost", false)
        }
      }
      if (groupIsTopmost)
        this._insertGroupByStack(specialTopmostGroups, groupHwnds, groupPlans[1]["current"].Get("stackIndex", 0))
      else if (groupPlans[1]["role"] = "active")
        this._insertGroupByStack(groupIsTiled ? tiledGroups : activeGroups, groupHwnds, groupPlans[1]["current"].Get("stackIndex", 0))
      else
        this._insertGroupByStack(inactiveGroups, groupHwnds, groupPlans[1]["current"].Get("stackIndex", 0))
    }
    shellHwnds := []
    for shellPlan in shellPlans
      shellHwnds.Push(shellPlan["hwnd"])
    for group in tiledGroups
      activeGroups.Push(group)
    return Map("activeGroups", this._unwrapGroups(activeGroups), "inactiveGroups", this._unwrapGroups(inactiveGroups), "specialTopmostGroups", this._unwrapGroups(specialTopmostGroups), "shellHwnds", shellHwnds, "inactiveHwnds", inactiveHwnds)
  }

  _preparePendingEntries(plan) {
    if (IsObject(plan["resizeWindow"])) {
      windowPlan := plan["resizeWindow"]
      this._addPendingEntry(plan, windowPlan, "geometry", windowPlan["prior"]["geometry"], windowPlan["target"]["geometry"])
      return
    }
    for windowPlan in plan["windows"] {
      if (windowPlan["applyGeometry"])
        this._addPendingEntry(plan, windowPlan, "geometry", windowPlan["prior"].Get("geometry", Map()), windowPlan["target"]["geometry"])
      if (windowPlan["applyTopmost"])
        this._addPendingEntry(plan, windowPlan, "topmost", windowPlan["prior"].Get("topmost", false), windowPlan["target"]["topmost"])
      if (windowPlan["applyMinimized"])
        this._addPendingEntry(plan, windowPlan, "minimized", windowPlan["prior"].Get("minimized", false), windowPlan["target"]["minimized"])
      if (windowPlan.Get("applyMaximized", false))
        this._addPendingEntry(plan, windowPlan, "maximized", windowPlan["prior"].Get("maximized", false), windowPlan["target"]["maximized"])
      ; Windows reports a minimized window as not maximized. Expect that change when a maximized window is hidden or shown again.
      else if (windowPlan["applyMinimized"] && windowPlan["target"]["minimized"] && windowPlan["current"].Get("maximized", false))
        this._addPendingEntry(plan, windowPlan, "maximized", true, false)
      else if (windowPlan.Get("restoreHiddenMaximized", false))
        this._addPendingEntry(plan, windowPlan, "maximized", false, true)
      if (windowPlan["role"] = "active" || windowPlan["role"] = "inactive")
        this._addPendingEntry(plan, windowPlan, "stack", windowPlan["prior"].Get("stackIndex", 0), windowPlan["role"])
      if (windowPlan["moveOffscreen"])
        this._addPendingEntry(plan, windowPlan, "offscreen", windowPlan["prior"].Get("geometry", Map()), "outside-virtual-desktop")
      if (windowPlan["hwnd"] = plan["focusHwnd"])
        this._addPendingEntry(plan, windowPlan, "focus", false, true)
    }
  }

  _addPendingEntry(plan, windowPlan, propertyName, priorValue, expectedValue) {
    plan["pendingEntries"].Push(Map("transactionId", plan["transactionId"], "runtimeRecordId", windowPlan["runtimeRecordId"], "property", propertyName, "prior", this._cloneValue(priorValue), "expected", this._cloneValue(expectedValue), "record", windowPlan["record"]))
  }

  _markPlanPending(plan) {
    for pendingEntry in plan["pendingEntries"]
      pendingEntry["record"].State.Pending[pendingEntry["property"]] := pendingEntry
  }

  _clearAllPending() {
    for record in this.Cache.GetAll()
      record.State.Pending := Map()
  }

  ; Ask for one image of each window that this plan moves off the screen. Windows that will be minimized go first: Windows cannot capture them after that.
  _captureBeforeHide(plan) {
    if (!IsObject(this.ThumbnailCoordinator) || !HasMethod(this.ThumbnailCoordinator, "CaptureBeforeHide") || IsObject(plan["resizeWindow"]) || plan.Get("geometryOnly", false))
      return
    minimizing := []
    moving := []
    for windowPlan in plan["windows"] {
      current := windowPlan["current"]
      if (windowPlan["role"] != "inactive" || !current.Get("visible", false) || current.Get("minimized", false) || !(current.Get("geometry", 0) is Map) || !current["geometry"].Count || this._isOutsideMonitors(current["geometry"]))
        continue
      if (windowPlan.Get("applyMinimized", false))
        minimizing.Push(windowPlan["runtimeRecordId"])
      else
        moving.Push(windowPlan["runtimeRecordId"])
    }
    for runtimeRecordId in moving
      minimizing.Push(runtimeRecordId)
    if (minimizing.Length)
      try this.ThumbnailCoordinator.CaptureBeforeHide(minimizing)
  }

  ; Commit a plan whose placement was not fully confirmed. Workspace assignments and the destination stay. Each window keeps the frame Windows gave it; the cache reads it back. Nothing is rolled back and switching stays on.
  _acceptPartialPlan(plan, overviewBatch, traceDetails, reason, unsafeStack) {
    this._setTransactionPhase("accept-partial")
    try this._readBackPlan(plan, traceDetails)
    this._commitSwitchPlan(plan)
    if (IsObject(overviewBatch)) {
      try this._queueBackgroundFrames(overviewBatch.Deferred)
      this._deferredOverviewPlacements := overviewBatch.Deferred
      if (overviewBatch.Layouts.Count) {
        this._sessionTileLayouts := overviewBatch.SessionLayouts
        for workspaceId, nativeLayouts in overviewBatch.Layouts
          this.Model.GetWorkspace(workspaceId).LayoutsByMonitor := nativeLayouts
      }
    }
    this._lastCommittedPlan := plan
    this._trace("placement.partial", traceDetails, -1, "warning", Map("reason", SyntheticWorkspaceDiagnostics.SafeText(reason), "committed", true, "activeWorkspaceId", this.Model.GetActiveWorkspaceId(), "unsafeStack", !!unsafeStack))
    ; One stack repair puts the shell band and covers back in order. It does not touch assignments.
    if (unsafeStack) {
      try this._requestStackRepair(true, "partial-placement")
    } else {
      ; Every window was planned, so an older repair request is done. A window that keeps its own size makes every pass partial; without this, each switch was followed by one more repair.
      this._stackRepairRequested := false
      this._stackRepairTrigger := ""
    }
    if (!IsObject(plan["resizeWindow"]))
      try this._syncCoverColor()
  }

  _commitSwitchPlan(plan) {
    if (IsObject(plan["resizeWindow"])) {
      resizeWindow := plan["resizeWindow"]
      record := this.Cache.GetByRuntimeId(resizeWindow["runtimeRecordId"])
      record.State.Desired := this._cloneValue(resizeWindow["candidateDesired"])
      record.RestoredPlacementPending := false
      this.Model.PublishRevision()
      return
    }
    for windowPlan in plan["windows"] {
      record := this.Cache.GetByRuntimeId(windowPlan["runtimeRecordId"])
      if (IsObject(record) && !windowPlan.Get("keepDesired", false)) {
        record.State.Desired := this._cloneValue(windowPlan["candidateDesired"])
        record.RestoredPlacementPending := false
        if (this._transactionAssignments.Has(record.RuntimeRecordId))
          record.IdentitySessionChanged := true
      }
    }
    ; A hung window is not in the checked pass, but its queued target is its new desired state.
    for entry in plan.Get("hungWindows", []) {
      record := entry["record"]
      if (IsObject(record) && entry.Has("candidateDesired")) {
        record.State.Desired := this._cloneValue(entry["candidateDesired"])
        record.RestoredPlacementPending := false
      }
    }
    for workspaceId, focusHistory in plan["focusHistories"]
      this.Model.GetWorkspace(workspaceId).FocusHistory := this._cloneValue(focusHistory)
    this.Model.CommitActiveWorkspace(plan["destinationWorkspaceId"])
    this._moveRuntimeIdToHistoryFront(this._workspaceEntryHistory, plan["destinationWorkspaceId"])
    this._monitorTopologyChanged := false
    this._persistedRestoreRequested := false
    focusedRecord := this.Cache.GetByHwnd(plan["focusHwnd"])
    if (IsObject(focusedRecord))
      this._recordFocus(focusedRecord, 0)
    if (HasMethod(this.Model, "PublishRevision"))
      this.Model.PublishRevision()
  }

  ; Refresh the cache with one targeted read instead of a full scan. A full scan costs 0.3 to 3 s with many windows.
  _tryRefreshCachedSwitchWindows(diagnosticContext) {
    miss := this._cachedRefreshMiss(diagnosticContext)
    if (miss = "")
      return true
    this._trace("refresh.cached-miss", diagnosticContext, -1, "debug", Map("reason", miss))
    return false
  }

  ; Return "" when the targeted refresh worked, or the reason for a full scan.
  ; preparing: the read runs ahead of a switch, from a timer. A command can interrupt it at any line.
  _cachedRefreshMiss(diagnosticContext, preparing:=false) {
    events := this.WindowEventService
    if (this._starting || this._windowEventDeliveryFailed
      || !IsObject(events) || !HasProp(events, "OnBatchCompleted") || !HasMethod(events, "IsQueueSettled")
      || !HasMethod(this.WindowBackend, "ReadWindowSnapshots"))
      return "unsupported"
    ; Editors and browsers send title and position events all the time. Deliver the queued ones first; they only update the cache.
    if (!events.IsQueueSettled())
      try this._drainCapturedWindowEvents(false)
    if (!events.IsQueueSettled())
      return "events-pending"
    ; Pending identity work alone does not need a full scan: this path resolves identities after the targeted read.
    ; A requested stack repair does not need one either: the window events already updated the cache, the read below checks each managed window, and the switch plans all of them again. Only a restore of saved windows still reads everything.
    if (this._persistedRestoreRequested)
      return "profile-restore"
    startedAt := this._diagnosticNow()
    this._refreshMonitors()
    if (this._monitorTopologyChanged)
      return "monitors-changed"
    if (!events.IsQueueSettled())
      return "events-pending"
    this._dropClosedWindows()
    if (!preparing && this._isPreparedForSwitch()) {
      if (this._eventIdentityUpdatesPending) {
        this._eventIdentityUpdatesPending := false
        this._resolvePersistedWindows()
      }
      this._trace("refresh.prepared", diagnosticContext, startedAt, "debug")
      return ""
    }
    transactionNumber := this._nextTransactionNumber
    targets := Map()
    handles := []
    for record in this.Cache.GetAll() {
      ; Unsupported roots can still affect saved identity rules.
      if (this._getWindowRole(record, false) = "ignored" && record.Classification != "unsupported")
        continue
      targets[record.Hwnd] := record
      handles.Push(record.Hwnd)
    }
    try snapshots := this.WindowBackend.ReadWindowSnapshots(handles)
    catch Error as readError
      return "read-failed: " readError.Message
    if (!(snapshots is Map) || snapshots.Count != targets.Count)
      return "window-count " (snapshots is Map ? snapshots.Count : 0) "/" targets.Count
    if (!events.IsQueueSettled())
      return "events-pending"
    ; A switch can run completely between two lines of a prepared read. Its windows have new places then: do not write the older ones over them.
    previousCritical := Critical(preparing ? "On" : A_IsCritical)
    try {
      if (preparing && (this._transactionGuard || this._nextTransactionNumber != transactionNumber || !this._overviewOpen || !events.IsQueueSettled()))
        return "interrupted"
      return this._acceptCachedSnapshots(targets, snapshots, diagnosticContext, startedAt, preparing)
    } finally Critical(previousCritical)
  }

  ; A window can close just before a switch, before its event arrives. Drop it here, as its event does. A full scan for it took about 0.8 s.
  _dropClosedWindows() {
    if (!HasMethod(this.WindowBackend, "FindClosedWindows"))
      return
    for windowHwnd in this.WindowBackend.FindClosedWindows(this.Cache.GetHwnds())
      this._handleNativeWindowEvent(Map("type", "destroy", "hwnd", windowHwnd))
  }

  _acceptCachedSnapshots(targets, snapshots, diagnosticContext, startedAt, preparing) {
    textChanged := false
    for windowHwnd, record in targets {
      sample := snapshots.Get(windowHwnd, 0)
      ; Structural identity must stay the same. Title, executable text and AppUserModelID can change often, for example in editors and browsers; update them in place.
      if (!(sample is Map) || sample.Get("hwnd", 0) != windowHwnd || sample.Get("pid", 0) != record.Pid || !record.Pid
        || sample.Get("classification", "") != record.Classification || sample.Get("ownerHwnd", 0) != record.OwnerHwnd || sample.Get("rootOwnerHwnd", windowHwnd) != record.RootOwnerHwnd
        || sample.Get("windowClass", "") !== record.WindowClass
        || !!sample.Get("metadataReadable", true) != record.MetadataReadable || !!sample.Get("snapshotFailed", false) != record.SnapshotFailed
        || !!sample.Get("isHaribolShell", false) != record.IsHaribolShell || !!sample.Get("ownerDecoration", false) != record.OwnerDecoration)
        return "window-changed " record.ExecutableName " " record.Classification "->" (sample is Map ? sample.Get("classification", "") : "none")
      this._validateSnapshot(sample)
      if (sample.Get("title", "") !== record.Title || sample.Get("executablePath", "") !== record.ExecutablePath || sample.Get("executableName", "") !== record.ExecutableName
        || sample.Get("appUserModelId", "") !== record.AppUserModelId)
        textChanged := true
    }
    for windowHwnd, record in targets {
      sameTitle := snapshots[windowHwnd].Get("title", "") == record.Title
      displayTitle := record.DisplayTitle
      baseColor := record.BaseColor
      record.UpdateSnapshot(snapshots[windowHwnd])
      if (sameTitle)
        record.DisplayTitle := displayTitle
      record.BaseColor := baseColor
    }
    ; Text changes can change a profile match. Resolve identities once, like the full refresh does.
    identityResolved := textChanged || this._eventIdentityUpdatesPending
    if (identityResolved) {
      this._eventIdentityUpdatesPending := false
      this._resolvePersistedWindows()
    }
    this._preparedAt := preparing ? A_TickCount : 0
    this._trace(preparing ? "refresh.prepare" : "refresh.cached", diagnosticContext, startedAt, "debug", Map("count", targets.Count, "identityResolved", identityResolved))
    return ""
  }

  ; A switch writes to about one third of the windows. The others were read just before, and their window events still update the cache, so a batch read-back skips them.
  _needsReadBack(plan, windowPlan) {
    for fieldName in ["applyGeometry", "applyTopmost", "applyMinimized", "applyMaximized", "restoreHiddenMaximized", "frameApplied", "applyFailed", "draftFrame", "resizePid", "queuedFrame"] {
      if (windowPlan.Get(fieldName, false))
        return true
    }
    return windowPlan["hwnd"] = plan.Get("focusHwnd", 0) || windowPlan["hwnd"] = plan.Get("priorFocusHwnd", 0) || windowPlan["hwnd"] = plan.Get("requestedFocusHwnd", 0)
  }

  _readBackPlan(plan, diagnosticContext:=0, readAll:=false) {
    if (!HasMethod(this.WindowBackend, "ReadWindowSnapshot")) {
      this.Refresh(diagnosticContext)
      return
    }
    batchSnapshots := 0
    if (HasMethod(this.WindowBackend, "ReadWindowSnapshots")) {
      windowHwnds := []
      for windowPlan in plan["windows"] {
        if (windowPlan["role"] != "ignored" && (readAll || this._needsReadBack(plan, windowPlan)))
          windowHwnds.Push(windowPlan["hwnd"])
      }
      batchSnapshots := this.WindowBackend.ReadWindowSnapshots(windowHwnds)
      if (!(batchSnapshots is Map))
        throw TypeError("Window read-back batch must be a Map")
    }
    ; The switch changed the order of all windows, also of those that it did not write to. Events do not carry the order.
    stackRanks := !readAll && batchSnapshots is Map && HasMethod(this.WindowBackend, "ReadStackRanks") ? this.WindowBackend.ReadStackRanks() : 0
    for windowPlan in plan["windows"] {
      if (windowPlan["role"] = "ignored")
        continue
      if (batchSnapshots is Map) {
        if (!readAll && !this._needsReadBack(plan, windowPlan)) {
          skippedRecord := this.Cache.GetByHwnd(windowPlan["hwnd"])
          if (IsObject(skippedRecord) && stackRanks is Map && stackRanks.Has(windowPlan["hwnd"]))
            skippedRecord.UpdateObservedStackIndex(stackRanks[windowPlan["hwnd"]])
          continue
        }
        if (!batchSnapshots.Has(windowPlan["hwnd"]))
          throw ValueError("Window read-back batch is incomplete")
        record := this._acceptWindowSnapshot(windowPlan["hwnd"], batchSnapshots[windowPlan["hwnd"]])
      } else
        record := this._refreshWindow(windowPlan["hwnd"])
    }
  }

  _captureRuntimeSnapshot() {
    snapshotByRuntimeId := Map()
    for record in this.Cache.GetAll() {
      if (this._getWindowRole(record, false) = "ignored")
        continue
      snapshotByRuntimeId[record.RuntimeRecordId] := Map("observed", this._cloneValue(record.State.Observed), "desired", this._cloneValue(record.State.Desired), "workspaceId", record.WorkspaceId)
    }
    return snapshotByRuntimeId
  }

  _restoreRuntimeSnapshot(snapshotByRuntimeId) {
    for runtimeRecordId, savedRecord in snapshotByRuntimeId {
      record := this.Cache.GetByRuntimeId(runtimeRecordId)
      if (!IsObject(record))
        continue
      record.State.Desired := this._cloneValue(savedRecord["desired"])
    }
  }

  _buildCandidateFocusHistories(sourceWorkspaceId, foregroundHwnd) {
    histories := Map()
    for workspaceId in this.Model.GetWorkspaceIds()
      histories[workspaceId] := this._cloneValue(this.Model.GetWorkspace(workspaceId).FocusHistory)
    foregroundRecord := foregroundHwnd ? this.Cache.GetByHwnd(foregroundHwnd) : 0
    if (IsObject(foregroundRecord) && foregroundRecord.WorkspaceId = sourceWorkspaceId && this._isManageableRecord(foregroundRecord))
      this._moveRuntimeIdToHistoryFront(histories[sourceWorkspaceId], foregroundRecord.RuntimeRecordId)
    return histories
  }

  _selectDestinationFocus(destinationWorkspaceId, focusHistory, windowPlans) {
    plansByRuntimeId := Map()
    focusCandidates := []
    for windowPlan in windowPlans {
      if (windowPlan["record"].OwnerDecoration)
        continue
      plansByRuntimeId[windowPlan["runtimeRecordId"]] := windowPlan
      if (windowPlan["role"] = "active" && !windowPlan["target"]["minimized"] && !!windowPlan["current"].Get("visible", false))
        this._insertWindowPlanByStack(focusCandidates, windowPlan)
    }
    for runtimeRecordId in focusHistory {
      if (!plansByRuntimeId.Has(runtimeRecordId))
        continue
      windowPlan := plansByRuntimeId[runtimeRecordId]
      if (windowPlan["workspaceId"] = destinationWorkspaceId && windowPlan["role"] = "active" && !windowPlan["target"]["minimized"] && !!windowPlan["current"].Get("visible", false))
        return this._selectGroupFocus(windowPlan, focusCandidates)
    }
    return focusCandidates.Length ? this._selectGroupFocus(focusCandidates[1], focusCandidates) : 0
  }

  _selectGroupFocus(windowPlan, focusCandidates) {
    popupHwnd := windowPlan["record"].PopupHwnd
    for candidate in focusCandidates {
      if (candidate["rootOwnerHwnd"] = windowPlan["rootOwnerHwnd"] && candidate["hwnd"] = popupHwnd)
        return popupHwnd
    }
    for candidate in focusCandidates {
      if (candidate["rootOwnerHwnd"] = windowPlan["rootOwnerHwnd"] && candidate["classification"] = "owned-dialog")
        return candidate["hwnd"]
    }
    return windowPlan["hwnd"]
  }

  _moveRuntimeIdToHistoryFront(focusHistory, runtimeRecordId) {
    for historyIndex, existingRuntimeId in focusHistory {
      if (existingRuntimeId = runtimeRecordId) {
        focusHistory.RemoveAt(historyIndex)
        break
      }
    }
    focusHistory.InsertAt(1, runtimeRecordId)
  }

  _prepareOverviewBatch(destinationWorkspaceId, edits:=0, focusRuntimeId:="", layouts:=0) {
    batch := {Edits: Map(), ActiveDrops: [], Frames: Map(), Deferred: this._deferredOverviewPlacements.Clone(), Layouts: Map(), SessionLayouts: this._sessionTileLayouts, Requests: layouts, DroppedTiles: Map(), PrunedLayouts: Map()}
    framesById := this._prepareLayoutChanges(batch, edits)
    if (edits is Map) {
      for runtimeRecordId, edit in edits.Clone() {
        record := this.Cache.GetByRuntimeId(runtimeRecordId)
        if (edit is Map && edit.Get("layoutKind", "") = "tile") {
          ; A dropped tile keeps the window where it is now.
          if (batch.DroppedTiles.Has(runtimeRecordId)) {
            edits.Delete(runtimeRecordId)
            continue
          }
          ; A pruned tree gives the remaining tiles new frames. Use the frames that native placement calculated.
          frame := framesById.Get(runtimeRecordId, 0)
          if (IsObject(frame) && batch.PrunedLayouts.Has(frame.WorkspaceId "|" frame.MonitorKey)) {
            edit := edit.Clone()
            for field in ["left", "top", "width", "height"]
              edit[field] := frame.Geometry[field]
            edits[runtimeRecordId] := edit
          }
        }
        ; Check the edit against the layouts that this draft applies, not the saved ones. A draft that turns tiling off makes a plain edit valid.
        drop := this._prepareOverviewEdit(record, edit, batch.Layouts)
        layoutKind := edit.Get("layoutKind", "")
        frame := framesById.Get(runtimeRecordId, 0)
        if (layoutKind = "tile" && (!IsObject(frame) || frame.WorkspaceId != drop.WorkspaceId || frame.MonitorKey != drop.Monitor["key"] || !this._valuesEqual(frame.Geometry, drop.Positions[runtimeRecordId].Target)))
          throw ValueError("The staged frame no longer matches the tile tree")
        if (layoutKind = "tile" && record.WorkspaceId != drop.WorkspaceId && this._keepsPriorTile(record, drop.Monitor["key"], batch.Requests))
          throw ValueError("The original tile must be updated before moving this window")
        if (layoutKind = "float" && (IsObject(frame) || this._keepsPriorTile(record, drop.Monitor["key"], batch.Requests)))
          throw ValueError("The window must leave its tile before it can float")
        batch.Edits[runtimeRecordId] := {Record: record, Drop: drop}
      }
    }
    if (focusRuntimeId != "") {
      record := this.Cache.GetByRuntimeId(focusRuntimeId)
      if (!IsObject(record) || (record.Classification != "managed" && record.Classification != "owned-dialog") || !record.State.Observed.Get("visible", false))
        throw ValueError("The selected overview window is no longer available")
      root := this.Cache.GetByHwnd(record.RootOwnerHwnd)
      focusEdit := batch.Edits.Get(IsObject(root) ? root.RuntimeRecordId : focusRuntimeId, 0)
      finalWorkspaceId := IsObject(focusEdit) ? focusEdit.Drop.WorkspaceId : record.WorkspaceId
      if (finalWorkspaceId != destinationWorkspaceId)
        throw ValueError("The selected window is not on the destination workspace")
      this._requestedFocusRuntimeId := focusRuntimeId
    }
    for runtimeRecordId, edit in this._deferredOverviewPlacements {
      if (batch.Edits.Has(runtimeRecordId) || framesById.Has(runtimeRecordId) || (edit.Get("layoutKind", "") != "" && !this.TilingEnabled)) {
        batch.Deferred.Delete(runtimeRecordId)
        continue
      }
      if (edit["workspaceId"] != destinationWorkspaceId)
        continue
      batch.Deferred.Delete(runtimeRecordId)
      ; Validate a held frame only when its workspace is selected.
      try this._addOverviewDrop(batch, this._prepareOverviewEdit(this.Cache.GetByRuntimeId(runtimeRecordId), edit))
      catch ValueError {
        ; A stale deferred rectangle must not block opening its workspace.
      }
    }
    hidesOffscreen := this._hidesOffscreen()
    for runtimeRecordId, prepared in batch.Edits {
      edit := edits[runtimeRecordId]
      if (prepared.Drop.WorkspaceId = destinationWorkspaceId)
        this._addOverviewDrop(batch, prepared.Drop)
      else if (hidesOffscreen && !prepared.Drop.Resize && edit.Get("layoutKind", "") = "") {
        ; Offscreen mode hides the window in this transaction, so its new frame becomes the desired frame now. Its read-back is the hidden frame, so do not add it to the active drops.
        for positionId, position in prepared.Drop.Positions
          batch.Frames[positionId] := prepared.Drop
      } else if (edit.Get("layoutKind", "") != "tile") {
        deferred := edits[runtimeRecordId].Clone()
        deferred["sourceWorkspaceId"] := deferred["workspaceId"]
        batch.Deferred[runtimeRecordId] := deferred
      }
    }
    return batch
  }

  _prepareLayoutChanges(batch, edits) {
    framesById := Map()
    if (!(batch.Requests is Map) || !batch.Requests.Count)
      return framesById
    batch.SessionLayouts := this._sessionTileLayouts.Clone()
    for workspaceId, requestsByMonitor in batch.Requests {
      workspace := this.Model.GetWorkspace(workspaceId)
      if (!(requestsByMonitor is Map) || !requestsByMonitor.Count || requestsByMonitor.Count > this._monitors.Length)
        throw ValueError("The layout change requires an available monitor")
      sessionLayouts := batch.SessionLayouts.Get(workspaceId, Map()).Clone()
      nativeLayouts := workspace.LayoutsByMonitor.Clone()
      for monitorKey, update in requestsByMonitor {
        monitor := this._findMonitorByKey(monitorKey)
        tileMode := update is Map ? update.Get("mode", "overlap") : ""
        if (!(monitor is Map) || !(update is Map) || update.Count != (update.Has("mode") ? 3 : 2) || !update.Has("root") || Type(update.Get("enabled", "")) != "Integer" || (update["enabled"] != 0 && update["enabled"] != 1)
          || (tileMode !== "overlap" && tileMode !== "strict"))
          throw ValueError("The layout change has an invalid mode or monitor")
        root := SyntheticWorkspaceTiles.Validate(update["root"])
        if (!update["enabled"]) {
          if (root is Map)
            throw ValueError("A freeform workspace cannot contain tiles")
          sessionLayouts[monitorKey] := 0
          if (nativeLayouts.Has(monitorKey))
            nativeLayouts.Delete(monitorKey)
          continue
        }
        root := this._pruneTileRoot(batch, edits, root, workspaceId, monitor, framesById)
        profiles := Map()
        for runtimeRecordId, frame in SyntheticWorkspaceTiles.GetFrames(root, monitor) {
          record := this.Cache.GetByRuntimeId(runtimeRecordId)
          framesById[runtimeRecordId] := {WorkspaceId: workspaceId, MonitorKey: monitorKey, Geometry: frame}
          if (record.IdentitySaveEligible && record.MatchedProfileId != "")
            profiles[runtimeRecordId] := record.MatchedProfileId
        }
        sessionLayouts[monitorKey] := root
        nativeLayouts[monitorKey] := Map("templateId", "split", "gaps", Map("outer", 0, "inner", 0), "profileOrder", [], "tileTree", SyntheticWorkspaceTiles.MapIds(root, profiles), "tileMode", tileMode)
      }
      batch.SessionLayouts[workspaceId] := sessionLayouts
      batch.Layouts[workspaceId] := nativeLayouts
    }
    return framesById
  }

  ; Remove every tile that cannot be applied now, so one closed, moved, minimized or maximized window does not block the rest of the draft. The window keeps its current frame and floats. A smaller tree gives larger tiles, so repeat until every remaining tile fits.
  _pruneTileRoot(batch, edits, root, workspaceId, monitor, framesById) {
    loop 33 {
      dropped := Map()
      kept := Map()
      for runtimeRecordId, frame in SyntheticWorkspaceTiles.GetFrames(root, monitor) {
        record := this.Cache.GetByRuntimeId(runtimeRecordId)
        frameEdit := edits is Map ? edits.Get(runtimeRecordId, 0) : 0
        reason := this._tileRefusalReason(record, monitor, frameEdit is Map && frameEdit.Get("restoreMaximized", false))
        if (reason = "" && framesById.Has(runtimeRecordId))
          reason := "used-by-another-tile"
        if (reason = "") {
          finalWorkspace := frameEdit is Map ? frameEdit.Get("workspaceId", record.WorkspaceId) : record.WorkspaceId
          if (finalWorkspace != workspaceId)
            reason := "moved-to-another-workspace"
        }
        if (reason = "") {
          original := frameEdit is Map && frameEdit.Get("restoreMaximized", false) ? frame : record.State.Observed["geometry"]
          if (frame["width"] < Min(160, original["width"]) || frame["height"] < Min(64, original["height"]))
            reason := "tile-too-small"
        }
        if (reason = "")
          kept[runtimeRecordId] := runtimeRecordId
        else
          dropped[runtimeRecordId] := reason
      }
      if (!dropped.Count)
        return root
      for runtimeRecordId, reason in dropped {
        batch.DroppedTiles[runtimeRecordId] := reason
        this._trace("overview.tile-dropped", Map("runtimeRecordId", runtimeRecordId, "destinationWorkspaceId", workspaceId, "reason", reason), -1, "warn")
      }
      batch.PrunedLayouts[workspaceId "|" monitor["key"]] := true
      root := SyntheticWorkspaceTiles.MapIds(root, kept)
    }
    throw ValueError("The tile layout could not be reduced to windows that fit")
  }

  _keepsPriorTile(record, monitorKey, requests) {
    root := this._readTileRoot(record.WorkspaceId, monitorKey, this._sessionTileLayouts, false)
    if (!(root is Map))
      return false
    ids := Map()
    SyntheticWorkspaceTiles.Validate(root, ids)
    if (!ids.Has(record.RuntimeRecordId))
      return false
    return !(requests is Map) || !requests.Get(record.WorkspaceId, Map()).Has(monitorKey)
  }

  _readTileRoot(workspaceId, monitorKey, sessionLayouts, availableOnly) {
    sessions := sessionLayouts.Get(workspaceId, Map())
    stored := this.Model.GetWorkspace(workspaceId).LayoutsByMonitor.Get(monitorKey, 0)
    if (sessions.Has(monitorKey)) {
      root := sessions[monitorKey]
      usesProfiles := false
    } else if (stored is Map && stored["templateId"] = "split") {
      root := stored["tileTree"]
      usesProfiles := true
    } else return 0
    if (!(root is Map))
      return root
    monitor := this._findMonitorByKey(monitorKey)
    ids := Map()
    for record in this.Cache.GetByWorkspaceId(workspaceId) {
      if (availableOnly && !this._canTileRecord(record, monitor))
        continue
      if (!usesProfiles)
        ids[record.RuntimeRecordId] := record.RuntimeRecordId
      else if (record.IdentitySaveEligible && record.MatchedProfileId != "")
        ids[record.MatchedProfileId] := record.RuntimeRecordId
    }
    return SyntheticWorkspaceTiles.MapIds(root, ids)
  }

  _canTileRecord(record, monitor) => this._tileRefusalReason(record, monitor) = ""

  ; Return the first condition that keeps a window out of a tile, or "" when the window can use a tile on this monitor.
  ; allowMaximized is for a staged tile that restores a maximized window to normal before it takes the tile frame.
  _tileRefusalReason(record, monitor, allowMaximized:=false) {
    if (!(monitor is Map))
      return "monitor-unavailable"
    if (!IsObject(record))
      return "window-closed"
    if (record.Classification != "managed")
      return "classification=" record.Classification
    if (record.OwnerHwnd || (record.RootOwnerHwnd && record.RootOwnerHwnd != record.Hwnd))
      return "owned-window"
    if (!record.Pid)
      return "no-process"
    if (!this._canPositionDropWindow(record, allowMaximized)) {
      observed := record.State.Observed
      desired := record.State.Desired
      for flag in ["minimized", "maximized", "fullscreen"] {
        if (observed.Get(flag, false) || desired.Get(flag, false))
          return "state=" flag
      }
      if (!observed.Get("visible", false) || observed.Get("cloaked", false))
        return "not-visible"
      return "not-responding-or-unreadable"
    }
    if (!record.State.Observed.Get("resizable", false))
      return "not-resizable"
    if (SyntheticWorkspaceGeometry.FindMonitorForRect(this._planningFrame(record), this._monitors)["key"] != monitor["key"])
      return "other-monitor"
    return ""
  }

  ; Return "" when the overview may put this window in a tile on this monitor, or the safe reason when it may not.
  GetOverviewTileRefusal(runtimeRecordId, monitorKey, allowMaximized:=false) {
    return this._tileRefusalReason(this.Cache.GetByRuntimeId(runtimeRecordId), this._findMonitorByKey(monitorKey), allowMaximized)
  }

  _prepareActiveTileDrops(workspaceId, batch) {
    for monitor in this._monitors {
      monitorKey := monitor["key"]
      root := this._readTileRoot(workspaceId, monitorKey, batch.SessionLayouts, false)
      if (!(root is Map))
        continue
      drops := []
      try {
        for runtimeRecordId, frame in SyntheticWorkspaceTiles.GetFrames(root, monitor) {
          record := this.Cache.GetByRuntimeId(runtimeRecordId)
          staged := batch.Edits.Get(runtimeRecordId, 0)
          restores := IsObject(staged) && staged.Drop.HasProp("RestoreMaximized") && staged.Drop.RestoreMaximized
          if (this._tileRefusalReason(record, monitor, restores) != "")
            throw ValueError("A window in the tile group is not available")
          if (batch.Frames.Has(runtimeRecordId))
            continue
          original := record.State.Observed["geometry"]
          placement := frame.Clone()
          placement["monitorKey"] := monitorKey
          for field in ["workLeft", "workTop", "workRight", "workBottom"]
            placement[field] := monitor[field]
          isResize := frame["width"] != original["width"] || frame["height"] != original["height"]
          if (isResize)
            placement["expected"] := original.Clone()
          drops.Push(this._preparePositionedDrop(record, workspaceId, placement, isResize, true, "tile"))
        }
      } catch ValueError as tileError {
        if (batch.Requests is Map && batch.Requests.Get(workspaceId, Map()).Has(monitorKey))
          throw tileError
        continue
      }
      for drop in drops
        this._addOverviewDrop(batch, drop)
    }
  }

  _prepareOverviewEdit(record, edit, pendingLayouts:=0) {
    if (!(edit is Map) || edit.Count != 12 + edit.Has("layoutKind") + edit.Has("restoreMaximized") || Type(edit.Get("workspaceId", 0)) != "String" || edit["workspaceId"] = "" || !this._overviewPlacementCurrent(record, edit))
      throw ValueError("A draft window, monitor, or original frame changed. Update the draft and try again")
    layoutKind := edit.Get("layoutKind", "")
    if (edit.Has("layoutKind") && (!this.TilingEnabled || (layoutKind !== "tile" && layoutKind !== "float")))
      throw ValueError("The draft window layout mode is invalid")
    target := this._readRequestedFrame(edit)
    expected := edit["expected"]
    if (!(expected is Map) || expected.Count != 4)
      throw ValueError("The original window frame is invalid")
    expected := this._readRequestedFrame(expected)
    if (edit.Has("restoreMaximized") && edit["restoreMaximized"] !== 1)
      throw ValueError("The restored window state is invalid")
    isResize := edit.Get("restoreMaximized", false) || target["width"] != expected["width"] || target["height"] != expected["height"]
    placement := edit.Clone()
    placement.Delete("sourceWorkspaceId")
    placement.Delete("workspaceId")
    if (placement.Has("layoutKind"))
      placement.Delete("layoutKind")
    if (placement.Has("restoreMaximized"))
      placement.Delete("restoreMaximized")
    if (!isResize)
      placement.Delete("expected")
    return this._preparePositionedDrop(record, edit["workspaceId"], placement, isResize, true, layoutKind, pendingLayouts)
  }

  _overviewPlacementCurrent(record, edit) {
    if (!this._canPositionDropWindow(record, true) || record.Classification != "managed" || record.OwnerHwnd || (record.RootOwnerHwnd && record.RootOwnerHwnd != record.Hwnd))
      return false
    if (record.WorkspaceId != edit.Get("sourceWorkspaceId", "") || !this._valuesEqual(record.State.Observed["geometry"], edit.Get("expected", 0)))
      return false
    monitor := this._findMonitorByKey(edit.Get("monitorKey", ""))
    if (!(monitor is Map))
      return false
    for fieldName in ["workLeft", "workTop", "workRight", "workBottom"] {
      if (Type(edit.Get(fieldName, "")) != "Integer" || edit[fieldName] != monitor[fieldName])
        return false
    }
    return true
  }

  _addOverviewDrop(batch, drop) {
    batch.ActiveDrops.Push(drop)
    for runtimeRecordId, position in drop.Positions
      batch.Frames[runtimeRecordId] := drop
  }

  _preparePositionedDrop(record, workspaceId, placement, isResize:=false, isDraft:=false, layoutKind:="", pendingLayouts:=0) {
    workAreaFields := ["workLeft", "workTop", "workRight", "workBottom"]
    if (!(placement is Map) || (isResize ? placement.Count != 10 : placement.Count != 5 && placement.Count != 9) || Type(placement.Get("monitorKey", 0)) != "String" || placement["monitorKey"] = "")
      throw ValueError("The drop position is invalid")
    if (!this._canPositionDropWindow(record, isDraft) || record.Classification != "managed" || record.OwnerHwnd || (record.RootOwnerHwnd && record.RootOwnerHwnd != record.Hwnd))
      throw ValueError("Only a normal visible application window can be placed here")
    monitor := this._findMonitorByKey(placement["monitorKey"])
    if (!(monitor is Map))
      throw ValueError("The drop monitor is no longer available")
    this._requireWorkspaceEntry(record, workspaceId, monitor["key"])
    layouts := pendingLayouts is Map && pendingLayouts.Has(workspaceId) ? pendingLayouts[workspaceId] : this.Model.GetWorkspace(workspaceId).LayoutsByMonitor
    if (layoutKind = "" && !(isDraft && record.State.Observed.Get("maximized", false) && this.TilingEnabled && layouts.Get(monitor["key"], Map()).Get("templateId", "") = "split"))
      this._requireFreeformDrop(layouts, monitor["key"])
    if (isResize || placement.Count = 9) {
      for fieldName in workAreaFields {
        if (!placement.Has(fieldName) || Type(placement[fieldName]) != "Integer" || placement[fieldName] != monitor[fieldName])
          throw ValueError("The drop monitor work area changed. Try again")
      }
    }
    priorGeometry := record.State.Observed["geometry"]
    targetGeometry := this._readRequestedFrame(placement)
    if (isDraft && !isResize && record.State.Observed.Get("maximized", false)) {
      if (!this._valuesEqual(priorGeometry, targetGeometry) || record.State.Observed["monitor"].Get("key", "") != monitor["key"])
        throw ValueError("Move a maximized window on its current monitor without changing its frame")
      positions := Map(record.RuntimeRecordId, {Prior: priorGeometry.Clone(), Target: targetGeometry})
      return {Root: record.RuntimeRecordId, RootHwnd: record.Hwnd, WorkspaceId: workspaceId, Monitor: monitor.Clone(), Positions: positions, Resize: false, Exact: true, LayoutKind: layoutKind}
    }
    if (isDraft && !SyntheticWorkspaceGeometry.IsReachable(targetGeometry, monitor))
      throw ValueError("The draft window frame does not fit the work area")
    if (isResize) {
      expected := placement.Get("expected", 0)
      if (!(expected is Map) || expected.Count != 4 || !this._valuesEqual(priorGeometry, this._readRequestedFrame(expected)))
        throw ValueError("The selected window changed size or position before the resize")
      if (!record.State.Observed.Get("resizable", false) || !record.Pid)
        throw ValueError("This window cannot be resized from the overview")
      if (isDraft) {
        if (targetGeometry["width"] < Min(160, priorGeometry["width"]) || targetGeometry["height"] < Min(64, priorGeometry["height"]))
          throw ValueError("The draft window frame is too small")
      } else {
        if (SyntheticWorkspaceGeometry.FindMonitorForRect(priorGeometry, this._monitors)["key"] != monitor["key"])
          throw ValueError("The selected window is no longer on the resize monitor")
        if (!this._isAnchoredResize(priorGeometry, targetGeometry) || !this._frameFitsWorkArea(targetGeometry, monitor))
          throw ValueError("The requested size must keep the opposite edges fixed and fit the work area")
      }
      positions := Map(record.RuntimeRecordId, {Prior: priorGeometry.Clone(), Target: targetGeometry})
      return {Root: record.RuntimeRecordId, RootHwnd: record.Hwnd, WorkspaceId: workspaceId, Monitor: monitor.Clone(), Positions: positions, Resize: true, Exact: true, LayoutKind: layoutKind, RestoreMaximized: isDraft && record.State.Observed.Get("maximized", false)}
    }
    if ((targetGeometry["width"] != priorGeometry["width"] || targetGeometry["height"] != priorGeometry["height"])
      && !(isDraft && SyntheticWorkspaceGeometry.IsFitToWorkArea(priorGeometry, targetGeometry, monitor, record.State.Observed.Get("resizable", false))))
      throw ValueError("The selected window size changed before the drop")
    workWidth := monitor["workRight"] - monitor["workLeft"]
    workHeight := monitor["workBottom"] - monitor["workTop"]
    if (targetGeometry["width"] > workWidth || targetGeometry["height"] > workHeight)
      throw ValueError("The selected window does not fit on the drop monitor")
    ; A draft keeps its reachable frame, also when it hangs partly outside the work area. A direct drop stays inside.
    if (!isDraft) {
      targetGeometry["left"] := Max(monitor["workLeft"], Min(targetGeometry["left"], monitor["workRight"] - targetGeometry["width"]))
      targetGeometry["top"] := Max(monitor["workTop"], Min(targetGeometry["top"], monitor["workBottom"] - targetGeometry["height"]))
    }
    positions := Map(record.RuntimeRecordId, {Prior: priorGeometry.Clone(), Target: targetGeometry})
    offsetLeft := targetGeometry["left"] - priorGeometry["left"]
    offsetTop := targetGeometry["top"] - priorGeometry["top"]
    for dialog in this.Cache.GetByWorkspaceId(record.WorkspaceId) {
      if (dialog.OwnerDecoration || dialog.Classification != "owned-dialog" || dialog.RootOwnerHwnd != record.Hwnd || !this._canPositionDropWindow(dialog))
        continue
      dialogPrior := dialog.State.Observed["geometry"]
      dialogTarget := dialogPrior.Clone()
      dialogTarget["left"] += offsetLeft
      dialogTarget["top"] += offsetTop
      if (!this._frameFitsWorkArea(dialogTarget, monitor))
        continue
      positions[dialog.RuntimeRecordId] := {Prior: dialogPrior.Clone(), Target: dialogTarget}
    }
    ; A window shrunk to fit the work area uses the resize apply and read-back.
    shrunk := targetGeometry["width"] != priorGeometry["width"] || targetGeometry["height"] != priorGeometry["height"]
    return {Root: record.RuntimeRecordId, RootHwnd: record.Hwnd, WorkspaceId: workspaceId, Monitor: monitor.Clone(), Positions: positions, Resize: shrunk, Exact: isDraft, LayoutKind: layoutKind}
  }

  _readRequestedFrame(request) {
    frame := Map()
    for fieldName in ["left", "top", "width", "height"] {
      if (!request.Has(fieldName) || Type(request[fieldName]) != "Integer" || Abs(request[fieldName]) > 1000000)
        throw ValueError("The window frame is invalid")
      frame[fieldName] := request[fieldName]
    }
    if (frame["width"] <= 0 || frame["height"] <= 0)
      throw ValueError("The window frame is invalid")
    return frame
  }

  _frameFitsWorkArea(frame, monitor) {
    return frame["left"] >= monitor["workLeft"] && frame["top"] >= monitor["workTop"] && frame["left"] + frame["width"] <= monitor["workRight"] && frame["top"] + frame["height"] <= monitor["workBottom"]
  }

  _isAnchoredResize(prior, target) {
    if (this._valuesEqual(prior, target) || target["width"] < Min(160, prior["width"]) || target["height"] < Min(64, prior["height"]))
      return false
    return (target["left"] = prior["left"] || target["left"] + target["width"] = prior["left"] + prior["width"])
      && (target["top"] = prior["top"] || target["top"] + target["height"] = prior["top"] + prior["height"])
  }

  _isExpectedResizeFrame(resizeWindow, frame) {
    if (!(frame is Map) || !frame.Get("width", 0) || !frame.Get("height", 0) || !frame.Has("left") || !frame.Has("top"))
      return false
    prior := resizeWindow["prior"]["geometry"]
    target := resizeWindow["target"]["geometry"]
    for axis in [["left", "width"], ["top", "height"]] {
      for edgeOffset in [0, 1] {
        priorEdge := prior[axis[1]] + edgeOffset * prior[axis[2]]
        targetEdge := target[axis[1]] + edgeOffset * target[axis[2]]
        actualEdge := frame[axis[1]] + edgeOffset * frame[axis[2]]
        if (actualEdge < Min(priorEdge, targetEdge) || actualEdge > Max(priorEdge, targetEdge))
          return false
      }
    }
    return true
  }

  _requireFreeformDrop(layouts, monitorKey) {
    layout := layouts.Get(monitorKey, 0)
    templateId := layout is Map ? layout.Get("templateId", "freeform") : "freeform"
    if (templateId != "freeform" && (templateId != "split" || this.TilingEnabled))
      throw ValueError("The selected workspace uses tiling on this monitor")
  }

  _canPositionDropWindow(record, allowMaximized:=false) {
    ; A window that is not responding can still get a queued move. See _buildSwitchPlan.
    if (!IsObject(record) || !record.MetadataReadable || record.SnapshotFailed)
      return false
    observed := record.State.Observed
    desired := record.State.Desired
    if (!observed.Get("visible", false) || observed.Get("cloaked", false))
      return false
    if (!allowMaximized && (observed.Get("maximized", false) || desired.Get("maximized", false)))
      return false
    for flag in ["minimized", "fullscreen"] {
      if (observed.Get(flag, false) || desired.Get(flag, false))
        return false
    }
    geometry := observed.Get("geometry", 0)
    return geometry is Map && geometry.Has("left") && geometry.Has("top") && geometry.Get("width", 0) > 0 && geometry.Get("height", 0) > 0
  }

  _positionedDropMemberStillCurrent(record, drop, runtimeRecordId) {
    if (!this._canPositionDropWindow(record, drop.Exact) || record.WorkspaceId != drop.WorkspaceId || (drop.Resize && !record.State.Observed.Get("resizable", false)))
      return false
    if (runtimeRecordId == drop.Root)
      return record.Hwnd = drop.RootHwnd && record.Classification = "managed" && !record.OwnerHwnd && (!record.RootOwnerHwnd || record.RootOwnerHwnd = record.Hwnd)
    return record.Classification = "owned-dialog" && record.RootOwnerHwnd = drop.RootHwnd
  }

  _assignOwnerGroupToWorkspace(record, workspaceId, monitorKey?) {
    this._requireWorkspaceEntry(record, workspaceId, IsSet(monitorKey) ? monitorKey : record.State.Observed.Get("monitor", Map()).Get("key", ""))
    rootOwnerHwnd := record.RootOwnerHwnd ? record.RootOwnerHwnd : record.Hwnd
    assignmentRollback := Map()
    for groupRecord in this.Cache.GetAll() {
      groupRootHwnd := groupRecord.RootOwnerHwnd ? groupRecord.RootOwnerHwnd : groupRecord.Hwnd
      if (groupRootHwnd != rootOwnerHwnd || !this._isWorkspaceAssignableRecord(groupRecord))
        continue
      assignmentRollback[groupRecord.RuntimeRecordId] := groupRecord.WorkspaceId
      groupRecord.AssignWorkspace(workspaceId)
    }
    return assignmentRollback
  }

  CanEnterWorkspace(record, workspaceId, monitorKey) {
    if (!IsObject(record) || record.OwnerHwnd || record.State.Observed.Get("topmost", false)
      || (record.WorkspaceId != this.Model.GetActiveWorkspaceId() && record.State.Desired.Get("topmost", false)))
      return true
    for candidate in this.Cache.GetByWorkspaceId(workspaceId) {
      observed := candidate.State.Observed
      if (candidate.RuntimeRecordId = record.RuntimeRecordId || candidate.Classification != "managed" || !(observed.Get("fullscreen", false) || observed.Get("minimized", false) && candidate.State.Desired.Get("fullscreen", false)))
        continue
      observedMonitor := observed.Get("monitor", Map()).Get("key", "")
      candidateMonitor := observed.Get("fullscreen", false) ? observedMonitor : candidate.State.Desired.Get("specialMonitorKey", observedMonitor)
      if (candidateMonitor = monitorKey)
        return false
    }
    return true
  }

  _requireWorkspaceEntry(record, workspaceId, monitorKey) {
    sourceMonitor := record.State.Observed.Get("monitor", Map()).Get("key", "")
    if ((record.WorkspaceId != workspaceId || sourceMonitor != monitorKey) && !this.CanEnterWorkspace(record, workspaceId, monitorKey))
      throw ValueError("A fullscreen window uses this workspace on the selected monitor. Use another workspace or a topmost window")
  }

  _routeNewWindow(record) {
    if (record.Classification != "managed" || record.OwnerHwnd || record.WorkspaceId = "")
      return
    monitorKey := record.State.Observed.Get("monitor", Map()).Get("key", "")
    if (this.CanEnterWorkspace(record, record.WorkspaceId, monitorKey))
      return
    choices := this._workspaceEntryHistory.Clone()
    for workspaceId in this.Model.GetWorkspaceIds()
      choices.Push(workspaceId)
    for workspaceId in choices {
      if (this.CanEnterWorkspace(record, workspaceId, monitorKey)) {
        record.AssignWorkspace(workspaceId)
        record.IdentitySessionChanged := true
        this._requestStackRepair(true, "fullscreen-window-entry")
        return
      }
    }
  }

  _restoreAssignments(assignmentRollback) {
    if (!(assignmentRollback is Map))
      return
    for runtimeRecordId, workspaceId in assignmentRollback {
      record := this.Cache.GetByRuntimeId(runtimeRecordId)
      if (IsObject(record))
        record.AssignWorkspace(workspaceId)
    }
  }

  _saveActiveObservedAsDesired() {
    activeWorkspaceId := this.Model.GetActiveWorkspaceId()
    for record in this.Cache.GetByWorkspaceId(activeWorkspaceId) {
      if (!this._isManageableRecord(record) || record.RestoredPlacementPending || record.OwnerDecoration || !record.State.Observed.Get("visible", false) || record.State.Observed.Get("cloaked", false))
        continue
      this._captureDesiredPlacement(record.State.Desired, record.State.Observed)
    }
  }

  _captureVisibleFramesForExit() {
    targets := []
    pins := Map()
    for record in this.Cache.GetAll() {
      state := record.State.Observed
      if (!this._isManageableRecord(record) || record.OwnerDecoration || !state["visible"] || state["minimized"] || state["cloaked"])
        continue
      ; A window on a closed workspace whose saved placement was not applied yet keeps that placement: its observed frame is older. Give it the frame of the placement, so the exit restore puts it there.
      if (record.RestoredPlacementPending && record.WorkspaceId != this.Model.GetActiveWorkspaceId() && record.State.Desired.Get("placement", 0) is Map) {
        if (!record.State.Desired.Has("geometry") && this._monitors.Length)
          try record.State.Desired["geometry"] := SyntheticWorkspaceGeometry.Resolve(record.State.Desired["placement"], this._monitors, this.MonitorBackend.GetFallbackMonitorKey(this._monitors))["geometry"]
        continue
      }
      targets.Push(record.Hwnd)
      pins[record.Hwnd] := {Record: record, Pid: record.Pid}
    }
    snapshots := Map()
    if (targets.Length && HasMethod(this.WindowBackend, "ReadWindowSnapshots"))
      try snapshots := this.WindowBackend.ReadWindowSnapshots(targets)
    for windowHwnd, pin in pins {
      snapshot := snapshots is Map ? snapshots.Get(windowHwnd, 0) : 0
      if (!HasMethod(this.WindowBackend, "ReadWindowSnapshots"))
        try snapshot := this.WindowBackend.ReadWindowSnapshot(windowHwnd)
      if (!(snapshot is Map) || snapshot.Get("pid", 0) != pin.Pid || snapshot.Get("classification", "") != pin.Record.Classification)
        continue
      pin.Record.UpdateSnapshot(snapshot)
      observed := pin.Record.State.Observed
      if (!observed["visible"] || observed["minimized"] || observed["cloaked"])
        continue
      observed := observed.Clone()
      if (pin.Record.WorkspaceId != this.Model.GetActiveWorkspaceId())
        observed["topmost"] := pin.Record.State.Desired.Get("topmost", observed["topmost"])
      pin.Record.RestoredPlacementPending := false
      this._captureDesiredPlacement(pin.Record.State.Desired, observed)
    }
  }

  _refreshMonitors() {
    if (!IsObject(this.MonitorBackend))
      return
    monitors := this.MonitorBackend.ReadMonitors()
    if (!(monitors is Array) || !monitors.Length)
      throw Error("No usable monitors are available for synthetic workspaces")
    if (!this._valuesEqual(monitors, this._monitors)) {
      this._stackRepairRequested := true
      this._stackRepairTrigger := "monitor-layout-changed"
      if (this._monitors.Length)
        this._monitorTopologyChanged := true
    }
    this._monitors := monitors
  }

  _captureDesiredPlacement(desiredState, observedState) {
    ; A window outside every monitor is hidden. Keep the desired state, so a hidden frame never becomes the saved frame.
    if (!observedState.Get("minimized", false) && this._isOutsideMonitors(observedState.Get("geometry", Map())))
      return
    desiredState["topmost"] := !!observedState.Get("topmost", false)
    desiredState["fullscreen"] := !!observedState.Get("fullscreen", false)
    desiredState["minimized"] := !!observedState.Get("minimized", false)
    desiredState["maximized"] := !!observedState.Get("maximized", false)
    if (desiredState["minimized"] || desiredState.Get("tilePlacement", false))
      return
    geometry := observedState.Get("geometry", Map())
    if (!geometry.Has("width") || !geometry.Has("height") || geometry["width"] <= 0 || geometry["height"] <= 0)
      return
    if (!this._monitors.Length) {
      desiredState["geometry"] := this._cloneValue(geometry)
      return
    }
    if (this._monitorTopologyChanged && (desiredState.Has("placement") || desiredState.Has("specialMonitorKey")))
      return
    temporaryFallback := desiredState.Get("temporaryFallback", 0)
    if (IsObject(temporaryFallback) && this._rectanglesEqual(geometry, temporaryFallback["geometry"]))
      return
    if (desiredState["fullscreen"] || desiredState["maximized"]) {
      if (desiredState.Has("specialMonitorKey") && !this._findMonitorByKey(desiredState["specialMonitorKey"]) && !IsObject(temporaryFallback))
        return
      desiredState["geometry"] := this._cloneValue(geometry)
      desiredState["specialMonitorKey"] := SyntheticWorkspaceGeometry.FindMonitorForRect(geometry, this._monitors)["key"]
      normalGeometry := observedState.Get("normalGeometry", Map())
      if (desiredState["maximized"] && normalGeometry.Get("width", 0) > 0 && normalGeometry.Get("height", 0) > 0) {
        desiredState["normalGeometry"] := normalGeometry.Clone()
        desiredState["placement"] := SyntheticWorkspaceGeometry.Capture(normalGeometry, SyntheticWorkspaceGeometry.FindMonitorForRect(normalGeometry, this._monitors))
      }
      return
    }
    savedPlacement := desiredState.Get("placement", 0)
    if (IsObject(savedPlacement) && !IsObject(temporaryFallback) && !this._findMonitorByKey(savedPlacement["monitorKey"]))
      return
    monitor := SyntheticWorkspaceGeometry.FindMonitorForRect(geometry, this._monitors)
    desiredState["geometry"] := this._cloneValue(geometry)
    desiredState["placement"] := SyntheticWorkspaceGeometry.Capture(geometry, monitor)
    if (desiredState.Has("temporaryFallback"))
      desiredState.Delete("temporaryFallback")
  }

  _resolveDesiredPlacement(desiredState, targetState) {
    if (!this._monitors.Length || targetState["minimized"])
      return
    if (desiredState.Get("fullscreen", false) || desiredState.Get("maximized", false)) {
      monitor := this._findMonitorByKey(desiredState.Get("specialMonitorKey", ""))
      isFallback := !IsObject(monitor)
      if (!IsObject(monitor))
        monitor := this._findMonitorByKey(this.MonitorBackend.GetFallbackMonitorKey(this._monitors))
      if (!IsObject(monitor))
        monitor := this._monitors[1]
      if (desiredState.Get("fullscreen", false))
        targetState["geometry"] := Map("left", monitor["left"], "top", monitor["top"], "width", monitor["right"] - monitor["left"], "height", monitor["bottom"] - monitor["top"])
      else
        targetState["geometry"] := Map("left", monitor["workLeft"], "top", monitor["workTop"], "width", monitor["workRight"] - monitor["workLeft"], "height", monitor["workBottom"] - monitor["workTop"])
      desiredState["geometry"] := this._cloneValue(targetState["geometry"])
      if (isFallback)
        desiredState["temporaryFallback"] := Map("geometry", this._cloneValue(targetState["geometry"]), "monitorKey", monitor["key"])
      else if (desiredState.Has("temporaryFallback"))
        desiredState.Delete("temporaryFallback")
      return
    }
    savedPlacement := desiredState.Get("placement", 0)
    if (!IsObject(savedPlacement)) {
      geometry := targetState.Get("geometry", Map())
      monitor := SyntheticWorkspaceGeometry.FindMonitorForRect(geometry, this._monitors)
      savedPlacement := SyntheticWorkspaceGeometry.Capture(geometry, monitor)
      desiredState["placement"] := savedPlacement
    }
    resolvedPlacement := SyntheticWorkspaceGeometry.Resolve(savedPlacement, this._monitors, this.MonitorBackend.GetFallbackMonitorKey(this._monitors))
    targetState["geometry"] := resolvedPlacement["geometry"]
    desiredState["geometry"] := this._cloneValue(resolvedPlacement["geometry"])
    if (resolvedPlacement["isFallback"])
      desiredState["temporaryFallback"] := Map("geometry", this._cloneValue(resolvedPlacement["geometry"]), "monitorKey", resolvedPlacement["monitorKey"])
    else if (desiredState.Has("temporaryFallback"))
      desiredState.Delete("temporaryFallback")
  }

  _findMonitorByKey(monitorKey) {
    for monitor in this._monitors {
      if (monitor["key"] = monitorKey)
        return monitor
    }
    return 0
  }

  _rectanglesEqual(firstRect, secondRect) {
    if (!(firstRect is Map) || !(secondRect is Map))
      return false
    for propertyName in ["left", "top", "width", "height"] {
      if (!firstRect.Has(propertyName) || !secondRect.Has(propertyName) || Abs(firstRect[propertyName] - secondRect[propertyName]) > 2)
        return false
    }
    return true
  }

  _requestStackRepair(forceReplan:=false, trigger:="window-event") {
    if (forceReplan && !this._stackRepairRequested)
      this._stackRepairTrigger := trigger
    this._stackRepairRequested := this._stackRepairRequested || forceReplan
    if (IsObject(this.WindowEventService) && HasMethod(this.WindowEventService, "RequestReconciliation"))
      this.WindowEventService.RequestReconciliation()
  }

  _repairWorkspaceStack() {
    ; Keep a requested repair while the overview is open. It covers the desktop, and its own exit runs a guarded transaction.
    if (!this.IsSwitchingEnabled() || this._repairingWorkspaceStack || this.IsBusy() || this.IsBackgroundWorkPaused() || this._overviewOpen || !IsObject(this.PlacementBackend))
      return
    if (!IsObject(this._lastCommittedPlan) && !this._persistedRestoreRequested)
      return
    stackValid := false
    priorCoverSample := 0
    priorPlan := this._lastCommittedPlan
    if (IsObject(priorPlan) && HasMethod(this.PlacementBackend, "VerifyStackPlan")) {
      priorPlan["captureDestinationBands"] := true
      priorPlan["destinationCoverSample"] := 0
      try stackValid := !!this.PlacementBackend.VerifyStackPlan(priorPlan)
      finally priorPlan["captureDestinationBands"] := false
      priorCoverSample := priorPlan["destinationCoverSample"]
    }
    if (stackValid && (!this._stackRepairRequested || this._isRedundantInventoryRepair(priorPlan))) {
      this._stackRepairRequested := false
      this._stackRepairTrigger := ""
      return
    }
    repairReason := this._stackRepairRequested ? (this._stackRepairTrigger != "" ? this._stackRepairTrigger : "replan-requested") : "stack-read-back-failed"
    ; A monitor change or a saved-state restore is not a loop. It repairs at once.
    waitMs := this._lastStackRepairAt && !this._monitorTopologyChanged && !this._persistedRestoreRequested ? this._lastStackRepairAt + SyntheticWorkspaceRuntime.StackRepairIntervalMs - A_TickCount : 0
    if (waitMs > 0) {
      ; Keep the request and run one repair when the interval ends.
      if (!this._stackRepairRequested)
        this._stackRepairTrigger := repairReason
      this._stackRepairRequested := true
      SetTimer(this._stackRepairTimer, -waitMs)
      return
    }
    this._lastStackRepairAt := A_TickCount
    this._trace("repair.start", Map("reason", repairReason, "property", "stack", "result", "requested"))
    this._stackRepairRequested := false
    this._stackRepairTrigger := ""
    activeWorkspaceId := this.Model.GetActiveWorkspaceId()
    foregroundRecord := this.Cache.GetByHwnd(this._getForegroundHwnd())
    ; The user activated a window on another workspace while Haribol was busy. If it still has focus, follow it with a switch. A repair would hide it again.
    followHwnd := this._activationFollowHwnd
    this._activationFollowHwnd := 0
    if (followHwnd && IsObject(foregroundRecord) && foregroundRecord.Hwnd = followHwnd && this._isManageableRecord(foregroundRecord)
      && foregroundRecord.WorkspaceId != "" && foregroundRecord.WorkspaceId != activeWorkspaceId && !this._skipMinimizeActivation(foregroundRecord)) {
      this._trace("switch.follow-activation", Map("command", "SwitchWorkspace", "destinationWorkspaceId", foregroundRecord.WorkspaceId, "runtimeRecordId", foregroundRecord.RuntimeRecordId, "result", "requested"))
      try this.SwitchWorkspace(foregroundRecord.WorkspaceId)
      catch Error as followError
        this._reportFailure(followError.Message)
      return
    }
    preserveForeground := !IsObject(foregroundRecord) || !this._isManageableRecord(foregroundRecord) || foregroundRecord.WorkspaceId = "" || foregroundRecord.WorkspaceId = activeWorkspaceId
    details := Map("command", "RepairWorkspaceStack", "reason", repairReason)
    this._repairingWorkspaceStack := true
    try this._runSwitchTransaction(activeWorkspaceId, Map(), preserveForeground, 0, details, priorCoverSample)
    catch Error as repairError {
      if (repairError.Extra = "workspace-request-changed" || repairError.Extra = "workspace-request-restored") {
        this._requestStackRepair(true, "repair-superseded")
        return
      }
      this._queuedRepairSwitch := ""
      this._reportFailure(repairError.Message)
      try this.RestoreAllWindows()
    } finally {
      destination := this._queuedRepairSwitch
      this._queuedRepairSwitch := ""
      this._repairingWorkspaceStack := false
      if (destination != "" && this.IsSwitchingEnabled() && !this.IsBusy() && !this.IsBackgroundWorkPaused())
        try this.SwitchWorkspace(destination)
    }
  }

  ; The switch for a window of another workspace that took the focus during an event delivery. A repair or a reconciliation that runs first uses the same remembered window.
  _followActivation() {
    windowHwnd := this._activationFollowHwnd
    if (!windowHwnd || !this._isRunning)
      return
    if (this.IsBackgroundWorkPaused()) {
      this._requestStackRepair(true, "inactive-window-activated")
      return
    }
    ; A short operation (a thumbnail, a hidden frame, another event) ends soon. Try again for about 1 s before the slow repair path.
    if (this.IsBusy() || (IsObject(this.WindowEventService) && HasMethod(this.WindowEventService, "IsDeliveringEvent") && this.WindowEventService.IsDeliveringEvent())) {
      this._activationRetries += 1
      if (this._activationRetries <= 40)
        SetTimer(this._activationTimer, -25)
      else
        this._requestStackRepair(true, "inactive-window-activated")
      return
    }
    this._activationFollowHwnd := 0
    record := this.Cache.GetByHwnd(windowHwnd)
    ; Another switch already opened the workspace of this window.
    if (IsObject(record) && record.WorkspaceId != "" && record.WorkspaceId = this.Model.GetActiveWorkspaceId())
      return
    if (!IsObject(record) || this._getForegroundHwnd() != windowHwnd || !this._isManageableRecord(record) || !this.IsSwitchingEnabled() || this._overviewOpen
      || record.WorkspaceId = "" || record.WorkspaceId = this.Model.GetActiveWorkspaceId() || this._skipMinimizeActivation(record)) {
      this._requestStackRepair(true, "inactive-window-activated")
      return
    }
    this._trace("switch.follow-activation", Map("command", "SwitchWorkspace", "destinationWorkspaceId", record.WorkspaceId, "runtimeRecordId", record.RuntimeRecordId, "appName", record.ExecutableName, "result", "after-event"), this._activationEventTime) ; The elapsed time is the delay since Windows reported the activation.
    ; The switch plans every window. The repair that the busy path requested for this activation is not needed after it.
    if (this._stackRepairTrigger = "inactive-window-activated") {
      this._stackRepairRequested := false
      this._stackRepairTrigger := ""
    }
    try this.SwitchWorkspace(record.WorkspaceId)
    catch Error as activationSwitchError
      this._reportFailure(activationSwitchError.Message)
  }

  _onStackRepairTimer() {
    if (this._isRunning && this._stackRepairRequested && IsObject(this.WindowEventService) && HasMethod(this.WindowEventService, "RequestReconciliation"))
      this.WindowEventService.RequestReconciliation()
  }

  _isRedundantInventoryRepair(plan) {
    if (this._persistedRestoreRequested || !RegExMatch(this._stackRepairTrigger, "^(reconcile-role-changed|event-(create|show|destroy|state|geometry|stack))$"))
      return false
    prior := Map()
    for windowPlan in plan["windows"]
      prior[windowPlan["runtimeRecordId"]] := windowPlan
    for record in this.Cache.GetAll() {
      root := this.Cache.GetByHwnd(record.RootOwnerHwnd)
      isGlobal := record.Classification = "global" || (record.Classification = "owned-dialog" && IsObject(root) && root.Classification = "global")
      role := this._getWindowRole(record, record.WorkspaceId = plan["destinationWorkspaceId"] || isGlobal)
      if (role = "ignored")
        continue
      entry := prior.Get(record.RuntimeRecordId, 0)
      if (!IsObject(entry) || entry["role"] != role || entry["workspaceId"] != record.WorkspaceId || entry["rootOwnerHwnd"] != (record.RootOwnerHwnd ? record.RootOwnerHwnd : record.Hwnd))
        return false
      prior.Delete(record.RuntimeRecordId)
    }
    return !prior.Count
  }

  GetWindowExclusionCounts() {
    counts := Map()
    for record in this.Cache.GetAll() {
      if (record.Classification = "ignored" || record.Classification = "unsupported") {
        reason := record.ClassificationReason
        counts[reason] := counts.Get(reason, 0) + 1
      }
    }
    return counts
  }

  _resolveActionRecord(windowHwnd) {
    if (!windowHwnd)
      windowHwnd := this._getForegroundHwnd()
    record := this.Cache.GetByHwnd(windowHwnd)
    if (!IsObject(record))
      throw Error("The selected window is not in the synthetic workspace cache")
    if (!this._isWorkspaceAssignableRecord(record))
      throw Error("The selected window cannot be assigned to a synthetic workspace")
    rootOwnerHwnd := record.RootOwnerHwnd ? record.RootOwnerHwnd : record.Hwnd
    rootRecord := this.Cache.GetByHwnd(rootOwnerHwnd)
    return IsObject(rootRecord) && this._isWorkspaceAssignableRecord(rootRecord) ? rootRecord : record
  }

  _getWindowRole(record, isActive) {
    if (record.Classification = "shell") {
      state := record.State.Observed
      return record.IsHaribolShell && record.Responsive && state["visible"] && !state["minimized"] && !state["cloaked"] ? "shell" : "ignored"
    }
    if (this._isManageableRecord(record))
      return isActive ? "active" : "inactive"
    return "ignored"
  }

  _isManageableRecord(record) {
    return record.Classification = "managed" || record.Classification = "owned-dialog" || record.Classification = "global"
  }

  _isWorkspaceAssignableRecord(record) {
    return record.Classification = "managed" || record.Classification = "owned-dialog"
  }

  _insertWindowPlanByStack(windowPlans, windowPlan) {
    insertIndex := windowPlans.Length + 1
    candidateStackIndex := windowPlan["current"].Get("stackIndex", 0)
    for idx, existingPlan in windowPlans {
      if (candidateStackIndex < existingPlan["current"].Get("stackIndex", 0)) {
        insertIndex := idx
        break
      }
    }
    windowPlans.InsertAt(insertIndex, windowPlan)
  }

  _insertGroupByStack(groups, groupHwnds, stackIndex) {
    groupEntry := Map("hwnds", groupHwnds, "stackIndex", stackIndex)
    insertIndex := groups.Length + 1
    for idx, existingGroup in groups {
      if (stackIndex < existingGroup["stackIndex"]) {
        insertIndex := idx
        break
      }
    }
    groups.InsertAt(insertIndex, groupEntry)
  }

  _unwrapGroups(groupEntries) {
    groups := []
    for groupEntry in groupEntries
      groups.Push(groupEntry["hwnds"])
    return groups
  }

  _getForegroundHwnd() {
    if (!IsObject(this.PlacementBackend) || !HasMethod(this.PlacementBackend, "GetForegroundHwnd"))
      return 0
    return this.PlacementBackend.GetForegroundHwnd()
  }

  _isInternalWindow(windowHwnd) {
    return (IsObject(this.PlacementBackend) && HasMethod(this.PlacementBackend, "IsInternalWindow") && this.PlacementBackend.IsInternalWindow(windowHwnd)) || (IsObject(this.InternalWindowCallback) && this.InternalWindowCallback.Call(windowHwnd))
  }

  _requireSwitchingAvailable() {
    if (!this._isRunning)
      throw Error("Synthetic workspace runtime is not running")
    if (!this._switchingEnabled || this._suspended)
      throw Error("Synthetic workspace switching is disabled until the runtime resumes")
    if (this.IsBusy())
      throw Error("A synthetic workspace switch is already active")
    if (!IsObject(this.PlacementBackend))
      throw Error("Synthetic Workspaces capability unavailable: workspace placement")
  }

  _cloneValue(value) {
    ; Clone copies the plain values at once. A switch copies some hundred maps, so this saves one call for each plain value.
    if (value is Map) {
      clonedMap := value.Clone()
      for propertyName, propertyValue in value {
        if (IsObject(propertyValue))
          clonedMap[propertyName] := this._cloneValue(propertyValue)
      }
      return clonedMap
    }
    if (value is Array) {
      clonedArray := value.Clone()
      for itemIndex, item in value {
        if (IsSet(item) && IsObject(item))
          clonedArray[itemIndex] := this._cloneValue(item)
      }
      return clonedArray
    }
    return value
  }

  _valuesEqual(firstValue, secondValue) {
    if (firstValue is Map) {
      if (!(secondValue is Map) || firstValue.Count != secondValue.Count)
        return false
      for propertyName, propertyValue in firstValue {
        if (!secondValue.Has(propertyName) || !this._valuesEqual(propertyValue, secondValue[propertyName]))
          return false
      }
      return true
    }
    if (firstValue is Array) {
      if (!(secondValue is Array) || firstValue.Length != secondValue.Length)
        return false
      for idx, item in firstValue {
        if (!this._valuesEqual(item, secondValue[idx]))
          return false
      }
      return true
    }
    return firstValue = secondValue
  }

  _resolveBaseWorkspaceId(classification, existingRecord, snapshotPid:=0, reason:="") {
    if (IsObject(existingRecord) && existingRecord.Pid && snapshotPid && existingRecord.Pid != snapshotPid)
      existingRecord := 0
    if (classification = "managed" || classification = "unsupported") {
      if (IsObject(existingRecord) && existingRecord.WorkspaceId != "")
        return existingRecord.WorkspaceId
      return this.Model.GetActiveWorkspaceId()
    }
    if (classification = "owned-dialog" && IsObject(existingRecord))
      return existingRecord.WorkspaceId
    if (classification = "ignored" && reason = "window has no usable frame" && IsObject(existingRecord))
      return existingRecord.WorkspaceId
    return ""
  }

  _assignOwnedDialog(snapshot) {
    dialogRecord := this.Cache.GetByHwnd(snapshot["hwnd"])
    rootOwnerHwnd := snapshot.Get("rootOwnerHwnd", 0)
    rootOwnerRecord := rootOwnerHwnd ? this.Cache.GetByHwnd(rootOwnerHwnd) : 0
    if (IsObject(rootOwnerRecord)) {
      dialogRecord.AssignWorkspace(rootOwnerRecord.WorkspaceId)
      if (rootOwnerRecord.Classification = "unsupported" || rootOwnerRecord.Classification = "ignored")
        dialogRecord.SetClassification("unsupported", "owned dialog root owner is unsupported")
      return
    }
    fallbackWorkspaceId := dialogRecord.WorkspaceId != "" ? dialogRecord.WorkspaceId : this.Model.GetActiveWorkspaceId()
    dialogRecord.AssignWorkspace(fallbackWorkspaceId)
    dialogRecord.SetClassification("unsupported", "owned dialog root owner is unavailable")
  }

  _handleNativeWindowEvent(eventData) {
    if (!this._isRunning)
      return false
    if (!(eventData is Map))
      throw TypeError("Native window event must be a Map")
    eventType := eventData.Get("type", "")
    windowHwnd := eventData.Get("hwnd", 0)
    if (!windowHwnd || this._isInternalWindow(windowHwnd))
      return false
    if (this._transactionGuard)
      return this._handleTransactionWindowEvent(eventType, windowHwnd)
    if (eventType = "destroy") {
      destroyedRecord := this.Cache.GetByHwnd(windowHwnd)
      affectsStack := IsObject(destroyedRecord) && this._getWindowRole(destroyedRecord, false) != "ignored"
      removed := this.Cache.RemoveByHwnd(windowHwnd)
      if (IsObject(destroyedRecord))
        this._requestStrictTiles(destroyedRecord.WorkspaceId)
      if (affectsStack)
        this._requestStackRepair(true, "event-destroy")
      if (affectsStack)
        this._queueWindowEventUpdate()
      return removed
    }
    if (eventType != "create" && eventType != "show" && eventType != "activate" && eventType != "title" && eventType != "state" && eventType != "geometry" && eventType != "stack")
      return false
    priorRecord := this.Cache.GetByHwnd(windowHwnd)
    if (IsObject(priorRecord) && (eventType = "geometry" || eventType = "state"))
      this._requestStrictTiles(priorRecord.WorkspaceId)
    if (eventType = "geometry" && this._tryUpdateActiveGeometry(windowHwnd, priorRecord))
      return true
    priorRole := IsObject(priorRecord) ? this._getWindowRole(priorRecord, false) : "ignored"
    priorMinimized := IsObject(priorRecord) && priorRecord.State.Observed.Get("minimized", false)
    record := this._refreshEventWindow(windowHwnd, eventType, priorRecord)
    if (!IsObject(record))
      return false
    if (eventType = "state" && !priorMinimized && record.State.Observed.Get("minimized", false) && record.WorkspaceId != "" && record.WorkspaceId = this.Model.GetActiveWorkspaceId())
      this.ExpectMinimize()
    if (eventType = "create" || eventType = "show")
      this._repairOwnedDialogsForRoot(windowHwnd)
    if (eventType = "create" || eventType = "show" || eventType = "state")
      this._requestStrictTiles(record.WorkspaceId)
    if (eventType = "activate" && this._isManageableRecord(record)) {
      this._recordFocus(record, eventData.Get("eventTime", 0))
      if (IsObject(this.PlacementBackend) && this.IsSwitchingEnabled() && !this._overviewOpen && record.WorkspaceId != "" && record.WorkspaceId != this.Model.GetActiveWorkspaceId() && this._skipMinimizeActivation(record)) {
      } else if (IsObject(this.PlacementBackend) && this.IsSwitchingEnabled() && !this._overviewOpen && record.WorkspaceId != "" && record.WorkspaceId != this.Model.GetActiveWorkspaceId()) {
        this._activationEventTime := eventData.Get("eventTime", -1)
        ; A switch cannot start inside event delivery or another transaction. Remember the window, so the next repair switches to its workspace instead of hiding it again (Alt+Tab).
        if (this._coverPreparing)
          this._coverDestination := record.WorkspaceId
        else if (this.IsBusy() || this.IsBackgroundWorkPaused()) {
          ; The repair is the safe path. The timer below can switch sooner, when the running operation ends.
          this._activationFollowHwnd := windowHwnd
          this._requestStackRepair(true, "inactive-window-activated")
          if (!this.IsBackgroundWorkPaused()) {
            this._activationRetries := 0
            SetTimer(this._activationTimer, -25)
          }
        } else if ((IsObject(this.WindowEventService) && HasMethod(this.WindowEventService, "IsDeliveringEvent") && this.WindowEventService.IsDeliveringEvent())) {
          ; A click on the taskbar. Switch right after this event delivery or the running operation, without the full window reconciliation (it cost 0.3 to 1 s before the switch).
          this._activationFollowHwnd := windowHwnd
          this._activationRetries := 0
          SetTimer(this._activationTimer, -1)
        } else {
          this._trace("switch.follow-activation", Map("command", "SwitchWorkspace", "destinationWorkspaceId", record.WorkspaceId, "runtimeRecordId", record.RuntimeRecordId, "appName", record.ExecutableName, "result", "direct"))
          try this.SwitchWorkspace(record.WorkspaceId)
          catch Error as activationSwitchError
            this._reportFailure(activationSwitchError.Message)
        }
      }
    }
    currentRole := this._getWindowRole(record, false)
    roleChanged := priorRole != currentRole
    if (!roleChanged && this._isHiddenCandidate(record)) {
      ; A hidden window has no z-order band, so its stack or frame events need no repair. Only a window that is on a monitor again needs work.
      observed := record.State.Observed
      if (this._needsHiddenFrame(record)) {
        this._queueHiddenFrame(record)
        this._requestStackRepair(false, "hidden-window-returned")
      } else if (!observed["minimized"] && (observed["maximized"] || observed["fullscreen"]) && observed["visible"] && !observed["cloaked"])
        this._requestStackRepair(true, "hidden-window-returned")
      this._queueWindowEventUpdate()
      return true
    }
    if (roleChanged || (currentRole != "ignored" && eventType != "title" && eventType != "activate"))
      this._requestStackRepair(roleChanged, "event-" eventType)
    if (currentRole != "ignored" || priorRole != "ignored")
      this._queueWindowEventUpdate()
    return true
  }

  ; Strict tiles outside the overview: a closed or minimized window gives its space to the others, a new window gets a tile, and a tiled window that was moved or resized by hand goes back to its tile.
  static StrictTilesDelayMs := 350
  static StrictTilesTolerance := 16
  static StrictTilesRetryMs := 5000

  _requestStrictTiles(workspaceId) {
    if (!this.TilingEnabled || !this.StrictTilesAutoArrange || workspaceId = "" || workspaceId != this.Model.GetActiveWorkspaceId() || !this._hasStrictTiles(workspaceId))
      return
    SetTimer(this._strictTilesTimer, -SyntheticWorkspaceRuntime.StrictTilesDelayMs)
  }

  _hasStrictTiles(workspaceId) {
    for monitorKey, layout in this.Model.GetWorkspace(workspaceId).LayoutsByMonitor {
      if (layout is Map && layout.Get("templateId", "") = "split" && layout.Get("tileMode", "overlap") = "strict")
        return true
    }
    return false
  }

  _maintainStrictTiles() {
    if (!this._isRunning || !this.TilingEnabled || !this.StrictTilesAutoArrange || this._overviewOpen)
      return
    ; Wait while Haribol is busy or a mouse button is down: the user may still drag the window.
    if (this.IsBusy() || this.IsBackgroundWorkPaused() || !this.IsSwitchingEnabled() || (IsObject(this.PlacementBackend) && HasMethod(this.PlacementBackend, "IsPointerButtonDown") && this.PlacementBackend.IsPointerButtonDown())) {
      SetTimer(this._strictTilesTimer, -SyntheticWorkspaceRuntime.StrictTilesDelayMs)
      return
    }
    workspaceId := this.Model.GetActiveWorkspaceId()
    plan := this._planStrictTiles(workspaceId)
    if (!plan.Count)
      return
    signature := workspaceId "|" this._strictTilesSignature(plan)
    ; A window that does not take its tile size must not cause a loop. Apply the same layout again only after a pause.
    if (signature = this._strictTilesLast["signature"] && A_TickCount - this._strictTilesLast["at"] < SyntheticWorkspaceRuntime.StrictTilesRetryMs)
      return
    this._strictTilesLast := Map("signature", signature, "at", A_TickCount)
    this._trace("tiles.strict", Map("command", "StrictTiles", "destinationWorkspaceId", workspaceId, "count", plan.Count))
    try this.ApplyOverviewDraft(workspaceId, Map(), "", true, Map("command", "StrictTiles"), Map(workspaceId, plan))
    catch Error as strictError
      this._trace("tiles.strict", Map("command", "StrictTiles", "destinationWorkspaceId", workspaceId, "result", "failed", "reason", strictError.Message), -1, "warn")
  }

  ; Return the layout updates (monitor key to update) that put every window of a strict workspace in its tile, or an empty map when every window is already there.
  _planStrictTiles(workspaceId) {
    plan := Map()
    for monitor in this._monitors {
      monitorKey := monitor["key"]
      stored := this.Model.GetWorkspace(workspaceId).LayoutsByMonitor.Get(monitorKey, 0)
      if (!(stored is Map) || stored.Get("templateId", "") != "split" || stored.Get("tileMode", "overlap") != "strict")
        continue
      before := this._readTileRoot(workspaceId, monitorKey, this._sessionTileLayouts, false)
      root := this._readTileRoot(workspaceId, monitorKey, this._sessionTileLayouts, true)
      ids := Map()
      if (root is Map)
        SyntheticWorkspaceTiles.Validate(root, ids)
      for record in this.Cache.GetByWorkspaceId(workspaceId) {
        if (ids.Has(record.RuntimeRecordId) || !this._canTileRecord(record, monitor))
          continue
        geometry := record.State.Observed["geometry"]
        root := SyntheticWorkspaceTiles.AddWindow(root, record.RuntimeRecordId, monitor, geometry["width"], geometry["height"])
      }
      if (!(root is Map))
        continue
      changed := !this._valuesEqual(root, before)
      if (!changed) {
        limit := SyntheticWorkspaceRuntime.StrictTilesTolerance
        for runtimeRecordId, frame in SyntheticWorkspaceTiles.GetFrames(root, monitor) {
          actual := this.Cache.GetByRuntimeId(runtimeRecordId).State.Observed["geometry"]
          for field in ["left", "top", "width", "height"] {
            if (Abs(actual[field] - frame[field]) > limit)
              changed := true
          }
        }
      }
      if (changed)
        plan[monitorKey] := Map("enabled", 1, "root", root, "mode", "strict")
    }
    return plan
  }

  ; The planned trees and the frames that the windows have now. A window that moved again by hand gives a new signature.
  _strictTilesSignature(plan) {
    text := ""
    for monitorKey, update in plan {
      text .= monitorKey "=" this._tileText(update["root"]) ";"
      for runtimeRecordId in SyntheticWorkspaceTiles.GetFrames(update["root"], this._findMonitorByKey(monitorKey)) {
        record := this.Cache.GetByRuntimeId(runtimeRecordId)
        if (IsObject(record)) {
          actual := record.State.Observed["geometry"]
          text .= runtimeRecordId ":" actual["left"] "," actual["top"] "," actual["width"] "," actual["height"] ";"
        }
      }
    }
    return text
  }

  _tileText(root) => !(root is Map) ? "" : root.Has("windowId") ? root["windowId"] : root["axis"] root["share"] "(" this._tileText(root["first"]) "," this._tileText(root["second"]) ")"

  _tryUpdateActiveGeometry(windowHwnd, record) {
    if (this.IsBusy() || !this.IsSwitchingEnabled() || !IsObject(record) || record.Classification != "managed" || record.WorkspaceId != this.Model.GetActiveWorkspaceId() || record.RestoredPlacementPending)
      return false
    if (!record.Pid || record.OwnerHwnd || record.RootOwnerHwnd != windowHwnd || !record.MetadataReadable || !record.Responsive || record.SnapshotFailed || !HasMethod(this.WindowBackend, "ReadGeometryEventSnapshot"))
      return false
    state := record.State.Observed
    if (!state["visible"] || state["minimized"] || state["maximized"] || state["fullscreen"] || state["cloaked"] || state["topmost"] || !state["monitor"].Count)
      return false
    snapshot := this.WindowBackend.ReadGeometryEventSnapshot(windowHwnd, state["stackIndex"])
    if (this.IsBusy() || !this.IsSwitchingEnabled() || this.Cache.GetByHwnd(windowHwnd) != record || record.State.Observed != state || record.WorkspaceId != this.Model.GetActiveWorkspaceId())
      return false
    if (!(snapshot is Map) || snapshot.Get("hwnd", 0) != windowHwnd || snapshot.Get("pid", 0) != record.Pid || snapshot.Get("classification", "") != record.Classification)
      return false
    if (snapshot.Get("ownerHwnd", 0) != record.OwnerHwnd || snapshot.Get("rootOwnerHwnd", 0) != record.RootOwnerHwnd || snapshot.Get("popupHwnd", 0) != record.PopupHwnd || !snapshot.Get("metadataReadable", true) || !snapshot.Get("responsive", true) || snapshot.Get("snapshotFailed", false))
      return false
    if (snapshot.Get("title", "") !== record.Title || snapshot.Get("normalizedTitle", record.NormalizedTitle) !== record.NormalizedTitle || snapshot.Get("executablePath", "") !== record.ExecutablePath || snapshot.Get("executableName", "") !== record.ExecutableName || snapshot.Get("windowClass", "") !== record.WindowClass)
      return false
    if (snapshot.Get("appUserModelId", "") !== record.AppUserModelId || !!snapshot.Get("appUserModelIdAvailable", false) != record.AppUserModelIdAvailable || !!snapshot.Get("captureProtected", false) != record.CaptureProtected || snapshot.Get("icon", 0) != record.Icon)
      return false
    for propertyName in ["visible", "minimized", "maximized", "fullscreen", "topmost", "cloaked", "resizable"] {
      if (!!snapshot.Get(propertyName, false) != state[propertyName])
        return false
    }
    if (snapshot.Get("stackIndex", 0) != state["stackIndex"] || !this._mapsEqual(state["monitor"], snapshot.Get("monitor", 0)))
      return false
    geometry := snapshot.Get("geometry", 0)
    if (!(geometry is Map) || !geometry.Has("left") || !geometry.Has("top") || geometry.Get("width", 0) <= 0 || geometry.Get("height", 0) <= 0 || !state["geometry"].Count)
      return false
    if (!this._mapsEqual(state["geometry"], geometry)) {
      this.Cache.UpdateObservedGeometry(record, geometry)
      this._captureDesiredPlacement(record.State.Desired, state)
      this._queueWindowEventUpdate(false)
    }
    return true
  }

  _queueWindowEventUpdate(needsIdentity:=true) {
    this._eventUpdatesPending := true
    this._eventIdentityUpdatesPending := this._eventIdentityUpdatesPending || needsIdentity
    if (!IsObject(this.WindowEventService) || !HasProp(this.WindowEventService, "OnBatchCompleted"))
      this._flushWindowEventBatch()
  }

  _flushWindowEventBatch(force:=false) {
    if (!this._isRunning || !this._eventUpdatesPending || this._transactionGuard || this._flushingEventUpdates || (!force && this.IsBackgroundWorkPaused()))
      return
    this._eventUpdatesPending := false
    needsIdentity := this._eventIdentityUpdatesPending
    this._eventIdentityUpdatesPending := false
    this._flushingEventUpdates := true
    try {
      if (needsIdentity) {
        repairWasRequested := this._stackRepairRequested
        this._resolvePersistedWindows()
        if (!repairWasRequested && this._stackRepairRequested)
          this._requestStackRepair(false, this._stackRepairTrigger != "" ? this._stackRepairTrigger : "profile-restore")
      }
      this._savePersistedState(false, needsIdentity)
      this._notifyStateChanged()
    } finally this._flushingEventUpdates := false
  }

  ; During a placement pass an event only updates the cache. It never stops or repeats the pass. A user move of a window that the pass does not move updates the frame the pass commits.
  _handleTransactionWindowEvent(eventType, windowHwnd) {
    priorRecord := this.Cache.GetByHwnd(windowHwnd)
    if (eventType = "destroy")
      return this.Cache.RemoveByHwnd(windowHwnd)
    if (eventType != "create" && eventType != "show" && eventType != "activate" && eventType != "title" && eventType != "state" && eventType != "geometry" && eventType != "stack")
      return false
    record := this._refreshEventWindow(windowHwnd, eventType, priorRecord)
    if (!IsObject(record))
      return false
    if (eventType = "geometry")
      this._keepUserGeometry(record)
    return true
  }
  ; An event handler threw. The event service skipped the event and asked for a full refresh. Log the place in the code so the bug can be found.
  _onWindowEventHandlerError(description, eventData) {
    this._eventHandlerErrorCount := (this.HasOwnProp("_eventHandlerErrorCount") ? this._eventHandlerErrorCount : 0) + 1
    count := this._eventHandlerErrorCount
    if (count > 5 && Mod(count, 100) != 0)
      return
    details := Map("reason", description, "count", count)
    if (eventData is Map) {
      details["eventType"] := eventData.Get("type", "")
      record := this.Cache.GetByHwnd(eventData.Get("hwnd", 0))
      if (IsObject(record))
        details["appName"] := record.ExecutableName
    }
    try this.Diagnostics.Write("event.handler-error", details, -1, "error")
  }

  _drainCapturedWindowEvents(markPendingAsStale:=true) {
    if (!IsObject(this.WindowEventService) || !HasMethod(this.WindowEventService, "DrainPending")) {
      this._flushWindowEventBatch(true)
      return true
    }
    result := markPendingAsStale ? this.WindowEventService.DrainPending(2048, 100) : this.WindowEventService.DrainPending(128, 16)
    if (IsObject(this._activePlan))
      this._activePlan["pendingWindowEventCount"] := result.Get("pending", 0)
    if (result["status"] = "failed") {
      firstFailure := !this._windowEventDeliveryFailed
      this._windowEventDeliveryFailed := true
      this._switchingEnabled := false
      this._reportFailure("Native window event delivery failed: " result.Get("reason", "unknown failure"))
      if (!this._transactionGuard && firstFailure) {
        this._lastCommittedPlan := 0
        if (IsObject(this.PlacementBackend))
          try this._emergencyRestore()
        this._clearAllPending()
        this._notifyStateChanged()
      }
      throw Error(this.LastSwitchError)
    }
    if (result["status"] = "settled" && !result.Get("pending", 0)) {
      this._flushWindowEventBatch(true)
      return true
    }
    return false
  }

  _keepUserGeometry(record) {
    if (!IsObject(this._activePlan))
      return false
    for windowPlan in this._activePlan["windows"] {
      if (windowPlan["runtimeRecordId"] != record.RuntimeRecordId)
        continue
      observed := record.State.Observed
      if (windowPlan["applyGeometry"] || !this._valuesEqual(observed["monitor"], windowPlan["current"]["monitor"]))
        return false
      for flag in ["minimized", "maximized", "fullscreen", "visible", "cloaked"] {
        if (observed[flag] != windowPlan["current"][flag])
          return false
      }
      windowPlan["target"]["geometry"] := this._cloneValue(observed["geometry"])
      if (record.WorkspaceId = this.Model.GetActiveWorkspaceId()) {
        this._captureDesiredPlacement(windowPlan["candidateDesired"], observed)
        this._transactionCandidates[record.RuntimeRecordId] := this._cloneValue(windowPlan["candidateDesired"])
      }
      return true
    }
    return false
  }

  _refreshWindow(windowHwnd) {
    snapshot := this.WindowBackend.ReadWindowSnapshot(windowHwnd)
    return this._acceptWindowSnapshot(windowHwnd, snapshot)
  }

  _refreshEventWindow(windowHwnd, eventType, priorRecord) {
    if (!IsObject(priorRecord) || eventType = "stack" || eventType = "create" || !HasMethod(this.WindowBackend, "ReadEventSnapshot"))
      return this._refreshWindow(windowHwnd)
    snapshot := this.WindowBackend.ReadEventSnapshot(windowHwnd, priorRecord.State.Observed.Get("stackIndex", 0))
    return this._acceptWindowSnapshot(windowHwnd, snapshot)
  }

  _acceptWindowSnapshot(windowHwnd, snapshot) {
    if (!(snapshot is Map) || this._isInternalWindow(windowHwnd)) {
      this.Cache.RemoveByHwnd(windowHwnd)
      return 0
    }
    this._validateSnapshot(snapshot)
    if (snapshot["hwnd"] != windowHwnd)
      throw ValueError("Window snapshot does not match the requested window")
    existingRecord := this.Cache.GetByHwnd(windowHwnd)
    workspaceId := this._resolveBaseWorkspaceId(snapshot["classification"], existingRecord, snapshot.Get("pid", 0), snapshot["classificationReason"])
    record := this.Cache.Upsert(snapshot, workspaceId)
    if (record != existingRecord && !this._starting && !this._transactionGuard)
      this._routeNewWindow(record)
    if (snapshot["classification"] = "owned-dialog")
      this._assignOwnedDialog(snapshot)
    return record
  }

  _repairOwnedDialogsForRoot(rootOwnerHwnd) {
    for record in this.Cache.GetAll() {
      if (record.Hwnd = rootOwnerHwnd || record.RootOwnerHwnd != rootOwnerHwnd)
        continue
      if (record.Classification = "unsupported" && record.ClassificationReason = "owned dialog root owner is unavailable")
        this._refreshWindow(record.Hwnd)
    }
  }

  _recordFocus(record, eventTime) {
    if (!this._isManageableRecord(record))
      return
    rootRecord := this.Cache.GetByHwnd(record.RootOwnerHwnd)
    if (IsObject(rootRecord) && this._isManageableRecord(rootRecord))
      record := rootRecord
    if (record.WorkspaceId = "")
      return
    record.LastFocusTime := eventTime ? eventTime : A_TickCount
    workspace := this.Model.GetWorkspace(record.WorkspaceId)
    for historyIndex, runtimeRecordId in workspace.FocusHistory {
      if (runtimeRecordId = record.RuntimeRecordId) {
        workspace.FocusHistory.RemoveAt(historyIndex)
        break
      }
    }
    workspace.FocusHistory.InsertAt(1, record.RuntimeRecordId)
  }

  _reconciliationSnapshotChanged(record, summary) {
    titleChanged := record.Title != summary.Get("title", record.Title)
    ownerChanged := record.OwnerHwnd != summary.Get("ownerHwnd", record.OwnerHwnd) || record.RootOwnerHwnd != summary.Get("rootOwnerHwnd", record.RootOwnerHwnd)
    responsivenessChanged := record.Responsive != !!summary.Get("responsive", record.Responsive)
    if (titleChanged || ownerChanged || responsivenessChanged)
      return true
    observedState := record.State.Observed
    stateProperties := ["visible", "minimized", "maximized", "topmost", "cloaked"]
    for propertyName in stateProperties {
      if (observedState.Get(propertyName, false) != !!summary.Get(propertyName, observedState.Get(propertyName, false)))
        return true
    }
    if (!this._mapsEqual(observedState.Get("geometry", 0), summary.Get("geometry", 0)))
      return true
    return false
  }

  _mapsEqual(firstMap, secondMap) {
    if (!(firstMap is Map) || !(secondMap is Map) || firstMap.Count != secondMap.Count)
      return false
    for propertyName, propertyValue in firstMap {
      if (!secondMap.Has(propertyName) || secondMap[propertyName] != propertyValue)
        return false
    }
    return true
  }

  _closeWindowBackend() {
    if (HasMethod(this.WindowBackend, "Close"))
      this.WindowBackend.Close()
  }

  _resolvePersistedWindows() {
    if (!IsObject(this.Persistence))
      return false
    restored := this.Persistence.ResolveWindows()
    if (HasMethod(this.Persistence, "TakeArrivedElsewhere")) {
      for record in this.Persistence.TakeArrivedElsewhere() {
        ; The window took the focus when it opened. Its activation must not switch to its pinned workspace; the user gets a notice instead.
        this._arrivedElsewhere[record.Hwnd] := A_TickCount + SyntheticWorkspaceRuntime.ArrivedElsewhereMs
        this._trace("window.arrived-elsewhere", Map("command", "ResolveWindows", "runtimeRecordId", record.RuntimeRecordId, "destinationWorkspaceId", record.WorkspaceId, "appName", record.ExecutableName))
        if (IsObject(this.OnWindowArrivedElsewhere))
          try this.OnWindowArrivedElsewhere.Call(record)
      }
    }
    if (this._starting) {
      for record in this.Cache.GetAll() {
        if (!record.RestoredPlacementPending)
          continue
        desired := record.State.Desired
        record.RestoredPlacementPending := false
        ; A window outside every monitor keeps its saved placement. Startup uses it to return the window to the screen.
        if (!record.State.Observed["minimized"] && this._isOutsideMonitors(record.State.Observed["geometry"]))
          continue
        desired.Delete("placement")
        if (this._isManageableRecord(record) && record.State.Observed["visible"] && !record.State.Observed["cloaked"])
          this._captureDesiredPlacement(desired, record.State.Observed)
      }
    }
    if (restored) {
      this._stackRepairRequested := true
      this._stackRepairTrigger := "profile-restore"
      this._persistedRestoreRequested := true
    }
    return restored
  }

  _notifyStateChanged() {
    if (this._transactionGuard)
      return
    this._syncCoverColor()
    this._syncWallpaper()
    this._syncDesktopTint()
    if (IsObject(this.OnChanged))
      try this.OnChanged.Call()
    for listener in this._changeListeners.Clone()
      try listener.Call()
  }

  ; More views than the overview (for example the panel) can follow state changes. A listener must not change the state.
  AddChangeListener(listener) {
    if (!HasMethod(listener, "Call"))
      throw TypeError("A change listener must be callable")
    this._changeListeners.Push(listener)
  }

  RemoveChangeListener(listener) {
    for listenerIndex, knownListener in this._changeListeners {
      if (knownListener = listener) {
        this._changeListeners.RemoveAt(listenerIndex)
        return true
      }
    }
    return false
  }

  ; The window that the user worked in last on the active workspace: the foreground window, or the first window in focus history while a Haribol window (such as the panel) has the focus.
  ; A window of the active workspace is minimized now (the title bar button, the panel). Windows then activates the next window in z-order, which can be a hidden window of another workspace. For a short time such an activation does not switch the workspace: the next window of the active workspace gets the focus instead.
  ExpectMinimize() {
    this._minimizeHandoffUntil := A_TickCount + SyntheticWorkspaceRuntime.MinimizeHandoffMs
  }

  ; After a refused focus request, this long an active window of the old workspace does not switch back.
  static FocusRefusedMs := 3000

  IsStarting() => this._starting

  _skipMinimizeActivation(record) {
    reason := ""
    if (this.HasOwnProp("_minimizeHandoffUntil") && A_TickCount <= this._minimizeHandoffUntil)
      reason := "minimize-handoff"
    else if (A_TickCount <= this._focusRefusedUntil && record.WorkspaceId = this._focusRefusedSource) {
      reason := "focus-refused"
      this._minimizeHandoffUntil := A_TickCount + SyntheticWorkspaceRuntime.MinimizeHandoffMs
    }
    else if (this._arrivedElsewhere.Has(record.Hwnd) && A_TickCount <= this._arrivedElsewhere[record.Hwnd]) {
      reason := "arrived-elsewhere"
      this._arrivedElsewhere.Delete(record.Hwnd)
      this._minimizeHandoffUntil := A_TickCount + SyntheticWorkspaceRuntime.MinimizeHandoffMs
    }
    if (reason = "")
      return false
    this._trace("switch.follow-skipped", Map("command", "SwitchWorkspace", "destinationWorkspaceId", record.WorkspaceId, "runtimeRecordId", record.RuntimeRecordId, "reason", reason))
    if (!this.HasOwnProp("_minimizeHandoffTimer"))
      this._minimizeHandoffTimer := this._focusAfterMinimize.Bind(this)
    SetTimer(this._minimizeHandoffTimer, -50)
    return true
  }

  _focusAfterMinimize() {
    if (!this.IsSwitchingEnabled() || this._overviewOpen)
      return
    if (this.IsBusy() || this.IsBackgroundWorkPaused()) {
      if (A_TickCount <= this._minimizeHandoffUntil + 2000)
        SetTimer(this._minimizeHandoffTimer, -100)
      return
    }
    activeWorkspaceId := this.Model.GetActiveWorkspaceId()
    foregroundRecord := this.Cache.GetByHwnd(this._getForegroundHwnd())
    if (IsObject(foregroundRecord) && foregroundRecord.WorkspaceId = activeWorkspaceId)
      return
    for runtimeRecordId in this.Model.GetWorkspace(activeWorkspaceId).FocusHistory {
      record := this.Cache.GetByRuntimeId(runtimeRecordId)
      if (IsObject(record) && record.WorkspaceId = activeWorkspaceId && this._isManageableRecord(record) && !record.State.Observed.Get("minimized", false)) {
        try this.FocusWorkspaceWindow(runtimeRecordId, Map("command", "MinimizeHandoff"))
        catch Error as handoffError
          this._trace("focus.refused", Map("command", "MinimizeHandoff", "runtimeRecordId", runtimeRecordId, "reason", handoffError.Message))
        return
      }
    }
    ; No other window: the stack repair keeps the other workspace hidden.
    this._requestStackRepair(true, "minimize-handoff")
  }

  GetLastActiveRuntimeId() {
    foregroundId := this.CaptureOverviewFocus()
    if (foregroundId != "")
      return foregroundId
    foreground := this._getForegroundHwnd()
    if (!foreground || !this._isInternalWindow(foreground))
      return ""
    for runtimeRecordId in this.Model.GetWorkspace(this.Model.GetActiveWorkspaceId()).FocusHistory {
      record := this.Cache.GetByRuntimeId(runtimeRecordId)
      if (IsObject(record) && this._isManageableRecord(record) && !record.State.Observed.Get("minimized", false))
        return runtimeRecordId
    }
    return ""
  }

  ; A new desktop picture can still be on its way when the overview reveals the desktop. The cover stays until Windows draws it, at most 1.5 seconds after the switch started.
  _waitForWallpaper(traceDetails) {
    if (!IsObject(this.WallpaperBackend) || !HasMethod(this.WallpaperBackend, "WaitDrawn"))
      return
    startedAt := this._diagnosticNow()
    try this._trace(this.WallpaperBackend.WaitDrawn(1500) ? "wallpaper.drawn" : "wallpaper.slow", traceDetails, startedAt, "debug")
  }

  _syncWallpaper(workspaceId:="") {
    if (!IsObject(this.WallpaperBackend))
      return
    try {
      knownPictures := Map()
      for slotId in SyntheticWorkspaceModel.GetSlotIds() {
        picture := this.Model.GetWorkspace(this.Model.GetWorkspaceIdForSlot(slotId)).Wallpaper
        if (picture != "")
          knownPictures[StrLower(picture)] := true
      }
      workspace := this.Model.GetWorkspace(workspaceId != "" ? workspaceId : this.Model.GetActiveWorkspaceId())
      if (!this.WallpaperBackend.Apply(workspace.Wallpaper, knownPictures))
        this._trace("wallpaper.failed", Map(), -1, "warning", Map("reason", SyntheticWorkspaceDiagnostics.SafeText(this.WallpaperBackend.LastError)))
    }
  }

  _syncCoverColor() {
    if (!IsObject(this.PlacementBackend) || !HasMethod(this.PlacementBackend, "SetCoverColor"))
      return
    try this.PlacementBackend.SetCoverColor(this._workspaceColor(this.Model.GetActiveWorkspaceId()))
  }

  ; The color of a workspace as RRGGBB: its own color, else the color of its direction.
  _workspaceColor(workspaceId) {
    static slotInfo := SyntheticWorkspaceSettingsDescriptor.GetSlotInfo()
    color := this.Model.GetWorkspace(workspaceId).CustomColor
    return color != "" ? LTrim(color, "#") : SubStr(slotInfo[this.Model.GetSlotForWorkspace(workspaceId)]["color"], 2)
  }

  ; A workspace with its own picture has no tint.
  _syncDesktopTint(workspaceId:="") {
    if (!IsObject(this.DesktopTint))
      return
    if (workspaceId = "")
      workspaceId := this.Model.GetActiveWorkspaceId()
    try this.DesktopTint.Show(this.Model.GetWorkspace(workspaceId).Wallpaper != "" ? "" : this._workspaceColor(workspaceId))
    catch Error as tintError
      this._trace("desktop-tint.failed", Map(), -1, "warning", Map("reason", SyntheticWorkspaceDiagnostics.SafeText(tintError.Message)))
  }

  _diagnosticNow() {
    try return this.Diagnostics.Now()
    catch Any
      return -1
  }

  _traceDestinationWindows(plan, details, readBack, priorCoverSample:=0) {
    try {
      isRepair := details["command"] = "RepairWorkspaceStack"
      stage := isRepair ? (readBack ? "repair.after" : "repair.before") : (readBack ? "destination.read-back" : "destination.plan")
      windowCount := 0
      coverSample := readBack ? plan.Get("destinationCoverSample", 0) : priorCoverSample
      if (!(coverSample is Map))
        coverSample := Map()
      for windowPlan in plan["windows"] {
        if (windowPlan["workspaceId"] != plan["destinationWorkspaceId"])
          continue
        windowCount += 1
        runtimeId := windowPlan["runtimeRecordId"]
        record := this.Cache.GetByRuntimeId(runtimeId)
        actual := readBack && IsObject(record) ? record.State.Observed : windowPlan["current"]
        state := readBack && !IsObject(record) ? "missing" : this._describeDestinationVisibility(actual)
        state .= " cover=" coverSample.Get(runtimeId, "not-checked")
        this._trace(stage, details, -1, "debug", Map("runtimeRecordId", runtimeId, "appName", windowPlan["record"].ExecutableName, "result", windowPlan["classification"],
          "expected", this._describeDestinationVisibility(windowPlan["target"]), "actual", state))
      }
      this._trace(stage, details, -1, "debug", Map("windowCount", windowCount, "result", windowCount ? "destination-windows" : "no-destination-windows", "committed", readBack))
    } catch Any {
    }
  }

  _describeDestinationVisibility(snapshot) {
    geometry := snapshot.Get("geometry", Map())
    onScreen := "unknown"
    if (this._monitors.Length && geometry.Count) {
      onScreen := "no"
      for monitor in this._monitors {
        if (geometry["left"] < monitor["right"] && geometry["top"] < monitor["bottom"] && geometry["left"] + geometry["width"] > monitor["left"] && geometry["top"] + geometry["height"] > monitor["top"]) {
          onScreen := "yes"
          break
        }
      }
    }
    ; The frame shows in the log when a window comes back to an old place after a move or a resize.
    frame := geometry.Count ? " frame=" geometry["left"] "," geometry["top"] "," geometry["width"] "x" geometry["height"] : ""
    return "visible=" (snapshot.Get("visible", false) ? 1 : 0) " minimized=" (snapshot.Get("minimized", false) ? 1 : 0) " cloaked=" (snapshot.Get("cloaked", false) ? 1 : 0) " max=" (snapshot.Get("maximized", false) ? 1 : 0) " on-screen=" onScreen frame
  }

  _trace(stage, details:=0, startedAt:=-1, level:="debug", extraDetails:=0) {
    try {
      values := details is Map ? details.Clone() : Map()
      if (extraDetails is Map) {
        for fieldName, value in extraDetails
          values[fieldName] := value
      }
      return this.Diagnostics.Write(stage, values, startedAt, level)
    } catch Any
      return 0
  }

  _operationDetails(diagnosticContext, command, runtimeRecordId, sourceWorkspaceId, destinationWorkspaceId) {
    details := diagnosticContext is Map ? diagnosticContext.Clone() : Map()
    for fieldName, value in Map("command", command, "runtimeRecordId", runtimeRecordId, "sourceWorkspaceId", sourceWorkspaceId, "destinationWorkspaceId", destinationWorkspaceId) {
      if (!details.Has(fieldName) || details[fieldName] = "")
        details[fieldName] := value
    }
    details["committed"] := false
    return details
  }

  _finishDiagnosticOperation(details, startedAt, succeeded, reason) {
    try {
      record := this.Cache.GetByRuntimeId(details.Get("runtimeRecordId", ""))
      finalState := Map("success", !!succeeded, "committed", !!details.Get("committed", succeeded), "actualWorkspaceId", IsObject(record) ? record.WorkspaceId : "",
        "activeWorkspaceId", this.Model.GetActiveWorkspaceId(), "switchingEnabled", this.IsSwitchingEnabled(), "reason", reason)
      this._trace("operation.end", details, startedAt, succeeded ? "debug" : "error", finalState)
    } catch Any {
    }
  }

  _emergencyRestore(diagnosticContext:=0) {
    this._stopThumbnails()
    startedAt := this._diagnosticNow()
    succeeded := false
    this._trace("emergency.start", diagnosticContext, -1, "warning", Map("count", this.Cache.Count()))
    try {
      succeeded := this.PlacementBackend.EmergencyRestore(this.Cache.GetAll())
      return succeeded
    } finally this._trace("emergency.end", diagnosticContext, startedAt, succeeded ? "warning" : "error", Map("success", !!succeeded))
  }

  _reportFailure(message, diagnosticContext:=0) {
    if (!this.IsSwitchingEnabled())
      this._stopThumbnails()
    changed := this.LastSwitchError != message
    this.LastSwitchError := message
    if (changed) {
      this._publishActivity()
      this._trace("failure", diagnosticContext, -1, "error", Map("reason", message, "switchingEnabled", this.IsSwitchingEnabled()))
    }
    if (changed && IsObject(this.OnFailure))
      try this.OnFailure.Call(message)
  }

  ; After a crash, windows that offscreen mode hid can stay outside the desktop. At startup, return a visible window outside every monitor when it has a saved placement or a saved assignment. This is the only startup change to a live frame.
  _returnHiddenWindowsAtStartup() {
    if (!IsObject(this.PlacementBackend) || !HasMethod(this.PlacementBackend, "ReturnWindowsOnScreen") || !this._monitors.Length)
      return 0
    fallbackMonitorKey := IsObject(this.MonitorBackend) && HasMethod(this.MonitorBackend, "GetFallbackMonitorKey") ? this.MonitorBackend.GetFallbackMonitorKey(this._monitors) : ""
    requests := []
    this._startupKeptHidden := []
    activeWorkspaceId := this.Model.GetActiveWorkspaceId()
    for record in this.Cache.GetAll() {
      observed := record.State.Observed
      if (!this._isManageableRecord(record) || record.OwnerDecoration || !record.Pid || !observed.Get("visible", false) || observed.Get("minimized", false) || observed.Get("cloaked", false) || !this._isOutsideMonitors(observed.Get("geometry", Map())))
        continue
      placement := record.State.Desired.Get("placement", 0)
      if (placement is Map)
        frame := SyntheticWorkspaceGeometry.Resolve(placement, this._monitors, fallbackMonitorKey)["geometry"]
      else if (record.MatchedProfileId != "")
        frame := this._readOnScreenFrame(observed["geometry"])
      else
        continue
      request := Map("hwnd", record.Hwnd, "pid", record.Pid, "frame", frame)
      ; A saved window of another workspace (after a reload) stays outside: the first switch keeps it hidden there, with this frame as its visible frame. A failed start returns it.
      if (placement is Map && record.WorkspaceId != "" && record.WorkspaceId != activeWorkspaceId && this._isKnownWorkspace(record.WorkspaceId)) {
        record.State.Desired["geometry"] := this._cloneValue(frame)
        this._startupKeptHidden.Push(request)
        continue
      }
      requests.Push(request)
    }
    if (this._startupKeptHidden.Length)
      this._trace("startup.hidden-windows-kept", 0, -1, "debug", Map("count", this._startupKeptHidden.Length))
    if (!requests.Length)
      return 0
    this._reportStartupStage("Returning hidden windows to the screen")
    movedHwnds := this.PlacementBackend.ReturnWindowsOnScreen(requests)
    for windowHwnd in movedHwnds {
      record := this._refreshWindow(windowHwnd)
      if (IsObject(record) && this._isManageableRecord(record))
        this._captureDesiredPlacement(record.State.Desired, record.State.Observed)
    }
    this._trace("startup.hidden-windows-returned", 0, -1, "warning", Map("count", movedHwnds.Length, "pendingCount", requests.Length))
    return movedHwnds.Length
  }

  _isKnownWorkspace(workspaceId) {
    for knownId in this.Model.GetWorkspaceIds() {
      if (knownId = workspaceId)
        return true
    }
    return false
  }

  _reportStartupStage(stage) {
    if (this._starting && IsObject(this.StartupProgress))
      try this.StartupProgress.Call(stage)
  }

  _hasRestoredWindowState() {
    if (this.TilingEnabled) {
      for monitorKey, layout in this.Model.GetWorkspace(this.Model.GetActiveWorkspaceId()).LayoutsByMonitor {
        if (layout.Get("templateId", "") = "split")
          return true
      }
    }
    for record in this.Cache.GetAll() {
      if (record.RestoredPlacementPending || ((record.MatchedProfileId != "" || record.HandoffRestored) && record.WorkspaceId != this.Model.GetActiveWorkspaceId()))
        return true
    }
    return false
  }

  _savePersistedState(immediate, captureActive:=true) {
    if (!IsObject(this.Persistence) || this._transactionGuard || !this.IsSwitchingEnabled())
      return false
    try {
      if (captureActive)
        this._saveActiveObservedAsDesired()
      return this.Persistence.Save(immediate)
    } catch Error as saveError {
      this.Persistence.LastError := saveError.Message
      return false
    }
  }

  _closePlacementBackend() {
    if (!IsObject(this.PlacementBackend))
      return
    try {
      if (HasMethod(this.PlacementBackend, "EmergencyRestore"))
        this.PlacementBackend.EmergencyRestore(this.Cache.GetAll())
    } finally {
      if (HasMethod(this.PlacementBackend, "Close"))
        this.PlacementBackend.Close()
    }
  }

  _repairRecoveredUnsupported() {
    if (!IsObject(this.PlacementBackend) || !HasMethod(this.PlacementBackend, "RepairRecoveredUnsupported"))
      return
    changedHwnds := this.PlacementBackend.RepairRecoveredUnsupported(this.Cache.GetAll())
    if (changedHwnds is Array) {
      for windowHwnd in changedHwnds
        this._refreshWindow(windowHwnd)
      if (changedHwnds.Length)
        this._requestStackRepair(true, "legacy-offscreen-recovery")
    }
  }

  _validateSnapshot(snapshot) {
    if (!(snapshot is Map))
      throw TypeError("Window backend snapshot must be a Map")
    if (!snapshot.Get("hwnd", 0))
      throw ValueError("Window backend snapshot must contain a valid HWND")
    if (!snapshot.Has("classification") || !snapshot.Has("classificationReason"))
      throw ValueError("Window backend snapshot must contain classification and diagnostic reason")
  }
}
