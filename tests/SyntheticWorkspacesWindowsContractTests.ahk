#Requires AutoHotkey v2.0
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesWindowsContractTests)
  ExitApp()
} else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesWindowsContractTests)

class SyntheticWorkspaceContractEventService extends WindowsSyntheticWorkspaceWindowEventService {
  __New() {
    super.__New()
    this.Events := []
    this.LastCallbackError := ""
    this._isRunning := true
    this._eventCallback := (eventData) => this.Events.Push(eventData)
    this.ChildHwnds := Map()
    this.ChildCheckCount := 0
  }

  Stop() {
    return super.Stop()
  }

  _isChildWindow(windowHwnd) {
    this.ChildCheckCount += 1
    return this.ChildHwnds.Has(windowHwnd)
  }

  _scheduleEventDrain() {
    if (this._isRunning && !this._drainingEvents && this._pendingEvents.Length && this._eventDeliveryError = "")
      this._eventDrainScheduled := true
  }
}

class SyntheticWorkspaceChildSnapshotTestBackend extends WindowsSyntheticWorkspaceWindowBackend {
  __New() {
    super.__New(0, 0, 900)
    this.MetadataReads := 0
  }

  _readWindowStyle(windowHwnd) {
    return WindowsSyntheticWorkspaceWindowBackend.WS_CHILD
  }

  _readAppUserModelId(windowHwnd) {
    this.MetadataReads += 1
    throw Error("Child window app identity must not be read")
  }

  _readCachedIcon(executablePath) {
    this.MetadataReads += 1
    throw Error("Child window app icon must not be read")
  }
}

class SyntheticWorkspaceOutlineTestBackend extends WindowsSyntheticWorkspaceWindowBackend {
  ColorRef := 0x563412
  BorderReads := 0

  _hasWindowPid(windowHwnd, expectedPid) {
    return windowHwnd = 101 && expectedPid = 1001
  }

  _readBorderColorRef(windowHwnd) {
    this.BorderReads += 1
    if (this.ColorRef = "unavailable")
      throw Error("No border attribute")
    return this.ColorRef
  }
}

class SyntheticWorkspaceContractPlacementBackend extends WindowsSyntheticWorkspacePlacementBackend {
  __New() {
    super.__New()
    this.CoversValid := true
    this.StackValid := true
    this.Exists := true
    this.Topmost := false
    this.Minimized := false
    this.Geometry := Map("left", 10, "top", 20, "width", 300, "height", 200)
    this.ForegroundHwnd := 101
  }

  _verifyCoverGeometry() {
    return this.CoversValid
  }

  _verifyStack(plan) {
    return this.StackValid
  }

  _isWindow(windowHwnd) {
    return this.Exists
  }

  _readTopmost(windowHwnd) {
    return this.Topmost
  }

  _isMinimized(windowHwnd) {
    return this.Minimized
  }

  _readVisibleFrame(windowHwnd) {
    return this.Geometry
  }

  GetForegroundHwnd() {
    return this.ForegroundHwnd
  }

  Close() {
    return false
  }
}

class SyntheticWorkspaceContractFocusSnapshot extends WindowsSyntheticWorkspaceWindowBackend {
  _readSingleWindowSnapshot(windowHwnd, cachedStackIndex?) => [windowHwnd, cachedStackIndex ?? -1]
}

class SyntheticWorkspaceContractOverviewFocus extends SyntheticWorkspaceContractPlacementBackend {
  TargetPid := 42
  FocusRequests := 0
  AcceptsFocus := false
  _getOverviewFocusPid(windowHwnd) => this.TargetPid
  _setForegroundWindow(windowHwnd) {
    this.FocusRequests += 1
    return this.AcceptsFocus
  }
}

class SyntheticWorkspaceContractPlanWaiter extends SyntheticWorkspaceContractPlacementBackend {
  __New(results) {
    super.__New()
    this.Results := results
    this.VerifyCount := 0
  }

  VerifyPlan(plan) {
    this.VerifyCount += 1
    verified := this.Results.Length ? this.Results.RemoveAt(1) : false
    this.LastVerificationError := verified ? "" : "property=stack expected=settled actual=pending"
    return verified
  }
}

class SyntheticWorkspaceContractResizeBackend extends SyntheticWorkspaceContractPlacementBackend {
  __New() {
    super.__New()
    this._isStarted := true
    this.Outcome := "partial"
    this.MoveCount := 0
    this.CurrentWindow := true
  }

  _resizeWindowIsCurrent(windowPlan) => this.CurrentWindow
  _getOverviewFocusPid(windowHwnd) => this.CurrentWindow ? 42 : 43
  _readWindowPid(windowHwnd) => this.CurrentWindow ? 42 : 43
  _isResponsiveWindow(windowHwnd) => true

  _moveWindow(windowHwnd, frame) {
    this.MoveCount += 1
    if (this.MoveCount = 1) {
      if (this.Outcome = "refusal")
        return false
      if (this.Outcome = "pending")
        return true
      this.Geometry := Map("left", 10, "top", 20, "width", 260, "height", 200)
    } else
      this.Geometry := frame.Clone()
    return true
  }

  _applyStack(plan) {
    throw Error("A resize must not change the stack")
  }

  _applyFocus(plan) {
    throw Error("A resize must not change focus")
  }
}

class SyntheticWorkspaceContractMaximizedResizeBackend extends SyntheticWorkspaceContractResizeBackend {
  _isMaximized(windowHwnd) => !this.HasOwnProp("Normal")

  _setMaximized(windowHwnd, maximized) {
    this.Normal := true
    this.Geometry := Map("left", 60, "top", 70, "width", 520, "height", 360)
    return true
  }
}

class SyntheticWorkspaceContractStackBackend extends WindowsSyntheticWorkspacePlacementBackend {
  __New() {
    super.__New()
    this.Stack := [201, 202, 401, 402]
    this.Live := Map(201, true, 202, true, 401, true, 402, true)
    this.Deferred := []
    this.CloseAnchorOnRaise := false
    this.FocusCount := 0
    this.ForegroundHwnd := 999
    this.DelayFocus := false
    this.RejectFocus := false
    this.RejectLocalRaiseAfterFocus := false
    this.LocalRaiseCount := 0
    this._isStarted := true
  }

  _ensureCovers() {
    return true
  }

  _verifyCoverGeometry() {
    return true
  }

  _appendVisibleHwnds(targetHwnds, sourceHwnds) {
    for windowHwnd in sourceHwnds {
      if (this.Live.Has(windowHwnd))
        targetHwnds.Push(windowHwnd)
    }
  }

  _isWindow(windowHwnd) {
    return this.Live.Has(windowHwnd)
  }

  _readTopmost(windowHwnd) {
    return this.Live.Has(windowHwnd)
  }

  _setStackPosition(windowHwnd, insertAfter) {
    if (!this.Live.Has(windowHwnd) || (insertAfter > 0 && !this.Live.Has(insertAfter)))
      return false
    if (windowHwnd < 300)
      this.Deferred.Push([windowHwnd, insertAfter])
    else {
      if (this.RejectLocalRaiseAfterFocus && this.FocusCount)
        return false
      this.LocalRaiseCount += 1
      this._applyPosition(windowHwnd, insertAfter)
      if (this.CloseAnchorOnRaise && windowHwnd = 401 && this.Live.Has(402))
        this.Live.Delete(402)
    }
    return true
  }

  _requestFocus(windowHwnd) {
    this.FocusCount += 1
    if (this.RejectFocus)
      return false
    if (!this.DelayFocus)
      this.ConfirmFocus(windowHwnd)
    return true
  }

  ConfirmFocus(windowHwnd) {
    this.ForegroundHwnd := windowHwnd
    this._applyPosition(windowHwnd, WindowsSyntheticWorkspacePlacementBackend.HWND_TOPMOST)
  }

  GetForegroundHwnd() => this.ForegroundHwnd

  _verifyStack(plan) => this.Stack[1] = 401 && this.Stack[2] = 402

  _readStackRanks() {
    ranks := Map()
    for idx, windowHwnd in this.Stack
      ranks[windowHwnd] := idx
    return ranks
  }

  DrainForeignQueue() {
    for request in this.Deferred
      this._applyPosition(request[1], request[2])
  }

  _applyPosition(windowHwnd, insertAfter) {
    for idx, existingHwnd in this.Stack {
      if (existingHwnd = windowHwnd) {
        this.Stack.RemoveAt(idx)
        break
      }
    }
    insertIndex := 1
    if (insertAfter > 0) {
      for idx, existingHwnd in this.Stack {
        if (existingHwnd = insertAfter) {
          insertIndex := idx + 1
          break
        }
      }
    }
    this.Stack.InsertAt(insertIndex, windowHwnd)
  }

  Close() {
    return false
  }
}

class SyntheticWorkspaceContractNormalCoverBackend extends SyntheticWorkspaceContractStackBackend {
  IgnoreRaiseHwnd := 0

  _readTopmost(windowHwnd) => false

  _verifyStack(plan) => WindowsSyntheticWorkspacePlacementBackend.Prototype._verifyStack.Call(this, plan)

  _setStackPosition(windowHwnd, insertAfter) {
    if (windowHwnd = this.IgnoreRaiseHwnd && insertAfter = WindowsSyntheticWorkspacePlacementBackend.HWND_TOP)
      return true
    return super._setStackPosition(windowHwnd, insertAfter)
  }
}

class SyntheticWorkspaceContractPreflightBackend extends SyntheticWorkspaceContractPlacementBackend {
  TargetPid := 42
  Responsive := true
  Minimized := false
  ; Like the native helper, the focus PID is zero for a minimized window. Identity checks must use the plain PID.
  _getOverviewFocusPid(windowHwnd) => this.Minimized ? 0 : this.TargetPid
  _readWindowPid(windowHwnd) => this.TargetPid
  _isResponsiveWindow(windowHwnd) => this.Responsive
  _isMinimized(windowHwnd) => this.Minimized
  _isMaximized(windowHwnd) => false
}

class SyntheticWorkspaceContractOffscreenStackBackend extends SyntheticWorkspaceContractNormalCoverBackend {
  __New() {
    super.__New()
    this.InactiveWindowHandling := "offscreen"
  }

  _ensureCovers() {
    throw Error("Offscreen mode must not create covers")
  }
}

; A fake desktop from x=0 to x=3000 and y=0 to y=800. It never touches real windows.
class SyntheticWorkspaceContractHiddenFrameBackend extends WindowsSyntheticWorkspacePlacementBackend {
  __New() {
    super.__New("offscreen")
    this.Frames := Map()
    this.Batches := []
    this.Moves := []
    this.Hung := Map()
    this.Ghosts := Map()
    this.Queued := []
    this.MinimizedGhosts := []
  }

  _minimizeGhost(ghostHwnd) {
    this.MinimizedGhosts.Push(ghostHwnd)
    return true
  }

  _ghostWindow(windowHwnd) => this.Ghosts.Get(windowHwnd, 0)
  _queueWindowPos(windowHwnd, insertAfterHwnd, geometry, flags) {
    this.Queued.Push(Map("hwnd", windowHwnd, "after", insertAfterHwnd, "flags", flags, "left", geometry["left"]))
    return true
  }
  _describePlanWindow(plan, windowHwnd) => "hwnd=" windowHwnd

  _isWindow(windowHwnd) => this.Frames.Has(windowHwnd)
  _isResponsiveWindow(windowHwnd) => !this.Hung.Has(windowHwnd)
  _readVisibleFrame(windowHwnd) => this.Frames.Get(windowHwnd, Map()).Clone()
  _toOuterFrame(windowHwnd, geometry) => geometry.Clone()
  _isMinimized(windowHwnd) => false
  _isMaximized(windowHwnd) => false
  _readTopmost(windowHwnd) => false
  _readWindowPid(windowHwnd) => 42
  _getOverviewFocusPid(windowHwnd) => this.Frames.Has(windowHwnd) ? 42 : 0
  _isRectOutsideVirtualDesktop(windowRect) => windowRect["left"] + windowRect["width"] <= 0 || windowRect["left"] >= 3000 || windowRect["top"] + windowRect["height"] <= 0 || windowRect["top"] >= 800

  _writeQueuedFrames(entries) {
    batch := []
    for entry in entries {
      batch.Push(entry["plan"]["hwnd"])
      this.Frames[entry["plan"]["hwnd"]] := entry["frame"].Clone()
    }
    this.Batches.Push(batch)
    return []
  }

  _moveWindow(windowHwnd, geometry) {
    this.Moves.Push(windowHwnd)
    this.Frames[windowHwnd] := geometry.Clone()
    return true
  }

  Close() {
    return false
  }
}

CreateSyntheticWorkspaceContractFramePlan(windowHwnd, role, prior, target, hidden:=false) {
  windowPlan := Map("hwnd", windowHwnd, "runtimeRecordId", "window-" windowHwnd, "classification", "managed", "role", role, "record", {Pid: 42},
    "prior", Map("geometry", prior.Clone()), "current", Map("geometry", prior.Clone(), "maximized", false), "target", Map("geometry", target.Clone()), "applyGeometry", true)
  if (hidden) {
    windowPlan["hideOffscreen"] := true
    windowPlan["visibleFrame"] := prior.Clone()
  }
  return windowPlan
}

; Windows that take a queued move only after some reads.
class SyntheticWorkspaceContractQueuedFrameBackend extends WindowsSyntheticWorkspacePlacementBackend {
  __New() {
    super.__New("offscreen")
    this.Rects := Map(), this.Targets := Map(), this.Reads := Map(), this.Order := [], this.Never := Map()
  }
  _isResponsiveWindow(windowHwnd) => true
  _moveOuterWindow(windowHwnd, geometry) {
    this.Order.Push(windowHwnd)
    this.Targets[windowHwnd] := geometry
    this.Reads[windowHwnd] := 0
    return true
  }
  _readWindowRect(windowHwnd) {
    if (this.Targets.Has(windowHwnd) && ++this.Reads[windowHwnd] > 3 && !this.Never.Has(windowHwnd))
      this.Rects[windowHwnd] := this.Targets[windowHwnd]
    return this.Rects[windowHwnd].Clone()
  }
}

class SyntheticWorkspacesWindowsContractTests {
  T_QueuedFramesAreAllSentBeforeTheWait() {
    backend := SyntheticWorkspaceContractQueuedFrameBackend()
    makeRect := (left, height) => Map("left", left, "top", 10, "width", 400, "height", height)
    backend.Rects[1] := makeRect(100, 300), backend.Rects[2] := makeRect(600, 300), backend.Rects[3] := makeRect(900, 497)
    ; Window 3 stays in its place and refuses the new height, so its rectangle never changes.
    backend.Never[3] := true
    plan := Map("windows", [Map("hwnd", 1), Map("hwnd", 2), Map("hwnd", 3)])
    entries := []
    for windowPlan in plan["windows"]
      entries.Push(Map("plan", windowPlan, "frame", A_Index = 3 ? makeRect(900, 489) : makeRect(5000 + A_Index, 300)))
    Yunit.Assert(!backend._writeQueuedFrames(entries).Length && backend.Order.Length = 3, "every move is queued before the first wait")
    Yunit.Assert(backend.Rects[1]["left"] = 100, "nothing has moved yet")
    startedAt := A_TickCount
    backend._waitForFrames(plan)
    elapsed := A_TickCount - startedAt
    Yunit.Assert(backend.Rects[1]["left"] = 5001 && backend.Rects[2]["left"] = 5002, "the wait ends only after the moves arrived")
    Yunit.Assert(elapsed >= 140 && elapsed < 600, "a window that refuses a size holds the switch for a short time only: " elapsed)
    again := Map("windows", [Map("hwnd", 3)])
    backend._writeQueuedFrames([Map("plan", again["windows"][1], "frame", makeRect(900, 489))])
    startedAt := A_TickCount
    backend._waitForFrames(again)
    Yunit.Assert(backend.Order.Length = 4 && A_TickCount - startedAt < 100, "the same refused size is sent again, but the next switch does not wait for it")
    other := Map("windows", [Map("hwnd", 3)])
    backend._writeQueuedFrames([Map("plan", other["windows"][1], "frame", makeRect(900, 480))])
    Yunit.Assert(other["windows"][1].Has("queuedFrame"), "a new size gets its own wait")
  }

  T_OffscreenStackNeedsNoCoversAndIgnoresHiddenWindowOrder() {
    backend := SyntheticWorkspaceContractOffscreenStackBackend()
    plan := Map("windows", [], "activeGroups", [[401]], "inactiveGroups", [[201]], "specialTopmostGroups", [], "shellHwnds", [])
    backend.Stack := [201, 401, 202, 402]
    Yunit.Assert(backend.VerifyStackPlan(plan), "offscreen mode must pass without covers even when a hidden window is above an active window")
    Yunit.Assert(backend._applyStack(plan) && !backend.LocalRaiseCount && !backend.Deferred.Length, "offscreen mode must not move active or hidden windows in the z-order")
    coverBackend := SyntheticWorkspaceContractNormalCoverBackend()
    coverBackend.Stack := [201, 401, 202, 402]
    Yunit.Assert(!coverBackend._verifyStack(plan) && InStr(coverBackend.LastVerificationError, "no-covers"), "cover mode must still require its covers")
  }

  T_OffscreenFramesUseOneDeferredBatchAndTheUndoJournal() {
    backend := SyntheticWorkspaceContractHiddenFrameBackend()
    visible := Map("left", 100, "top", 80, "width", 400, "height", 300)
    hidden := Map("left", 3200, "top", 80, "width", 400, "height", 300)
    activePrior := Map("left", 5000, "top", 50, "width", 300, "height", 200)
    activeTarget := Map("left", 600, "top", 50, "width", 300, "height", 200)
    backend.Frames[501] := visible.Clone()
    backend.Frames[502] := activePrior.Clone()
    plan := Map("transactionId", "switch-1", "windows", [CreateSyntheticWorkspaceContractFramePlan(501, "inactive", visible, hidden, true), CreateSyntheticWorkspaceContractFramePlan(502, "active", activePrior, activeTarget)])
    backend._currentTransactionId := "switch-1"
    for windowPlan in plan["windows"]
      backend._trackHiddenFrame(windowPlan)
    Yunit.Assert(!backend._applyBatchedFrames(plan).Length, "the batch must succeed")
    Yunit.Assert(backend.Batches.Length = 1 && backend.Batches[1].Length = 2, "all frames must be queued together")
    Yunit.Assert(plan["windows"][1]["frameApplied"] && plan["windows"][2]["frameApplied"], "the window loop must not write the frames again")
    journal := backend._appliedByTransaction["switch-1"]
    Yunit.Assert(journal.Has(501) && journal.Has(502) && journal[501]["prior"]["geometry"]["left"] = 100, "rollback must know every batched write")
    Yunit.Assert(backend._hiddenByHwnd.Has(501) && !backend._hiddenByHwnd.Has(502) && backend._hiddenByHwnd[501]["frame"]["left"] = 100, "only the hidden window must be tracked, with its visible frame")
    Yunit.Assert(backend._isRectOutsideVirtualDesktop(backend.Frames[501]) && backend.Frames[502]["left"] = 600)
  }

  T_AMovedHungWindowKeepsItsGhost() {
    backend := SyntheticWorkspaceContractHiddenFrameBackend()
    backend.Frames[711] := Map("left", 100, "top", 80, "width", 400, "height", 300)
    backend.Frames[712] := Map("left", 100, "top", 80, "width", 400, "height", 300)
    backend.Hung[711] := true
    backend.Ghosts[711] := 712
    plan := Map("windows", [], "hungWindows", [Map("hwnd", 711, "geometry", Map("left", 700, "top", 80, "width", 400, "height", 300), "hide", false, "hideOffscreen", false, "visibleFrame", 0, "applyGeometry", true)])
    backend._moveHungWindows(plan)
    Yunit.Assert(backend.Queued.Length = 1 && !backend.MinimizedGhosts.Length && InStr(plan["hungMoves"][1], "ghost=kept"), "a move on the active workspace queues only the move and never minimizes")
  }

  T_AHungWindowAndItsSystemCopyGetOneQueuedMove() {
    backend := SyntheticWorkspaceContractHiddenFrameBackend()
    backend.Frames[701] := Map("left", 100, "top", 80, "width", 400, "height", 300)
    backend.Frames[702] := Map("left", 100, "top", 80, "width", 400, "height", 300)
    backend.Hung[701] := true
    backend.Ghosts[701] := 702
    target := Map("left", 3100, "top", 80, "width", 400, "height", 300)
    plan := Map("transactionId", "switch-1", "windows", [], "hungWindows", [Map("hwnd", 701, "geometry", target, "hide", true, "hideOffscreen", true, "visibleFrame", backend.Frames[701].Clone(), "applyGeometry", true)])
    backend._moveHungWindows(plan)
    Yunit.Assert(backend.Queued.Length = 2, "the window move and one z-order change are queued")
    Yunit.Assert(backend.Queued[1]["hwnd"] = 701 && backend.Queued[1]["flags"] & 0x4000 && backend.Queued[1]["left"] = 3100, "the hung window gets an asynchronous move")
    Yunit.Assert(backend.Queued[2]["hwnd"] = 701 && backend.Queued[2]["after"] = 1, "a hidden hung window gets a queued move to the bottom of the z-order")
    Yunit.Assert(backend.MinimizedGhosts.Length = 1 && backend.MinimizedGhosts[1] = 702, "the ghost copy that the user sees gets one minimize command")
    Yunit.Assert(plan["hungMoves"].Length = 1 && InStr(plan["hungMoves"][1], "ghost=minimized") && backend._hiddenByHwnd.Has(701), "the result is reported once and emergency restore knows the window")
    backend._moveHungWindows(plan)
    Yunit.Assert(backend.Queued.Length = 2 && backend.MinimizedGhosts.Length = 1 && !plan["hungMoves"].Length, "the same target is not queued again in the next pass")
    backend.Hung.Delete(701)
    backend._moveHungWindows(Map("windows", [], "hungWindows", []))
    Yunit.Assert(!backend._hungMoveTargets.Has(701), "a window that responds again is forgotten")
  }

  T_AHungWindowIsSkippedAndTheOtherFramesStillMove() {
    backend := SyntheticWorkspaceContractHiddenFrameBackend()
    first := Map("left", 100, "top", 80, "width", 400, "height", 300)
    hung := Map("left", 600, "top", 80, "width", 400, "height", 300)
    last := Map("left", 1100, "top", 80, "width", 400, "height", 300)
    for windowHwnd, frame in Map(601, first, 602, hung, 603, last)
      backend.Frames[windowHwnd] := frame.Clone()
    backend.Hung[602] := true
    offscreen := (frame) => Map("left", frame["left"] + 3000, "top", frame["top"], "width", frame["width"], "height", frame["height"])
    plan := Map("transactionId", "switch-1", "windows", [CreateSyntheticWorkspaceContractFramePlan(601, "inactive", first, offscreen(first), true),
      CreateSyntheticWorkspaceContractFramePlan(602, "inactive", hung, offscreen(hung), true), CreateSyntheticWorkspaceContractFramePlan(603, "inactive", last, offscreen(last), true)])
    backend._currentTransactionId := "switch-1"
    failed := backend._applyBatchedFrames(plan)
    Yunit.Assert(failed.Length = 1 && failed[1]["hwnd"] = 602, "only the hung window must be reported")
    Yunit.Assert(backend.Batches.Length = 1 && backend.Batches[1].Length = 2 && backend.Frames[601]["left"] = 3100 && backend.Frames[603]["left"] = 4100, "the windows before and after the hung window must still move")
    Yunit.Assert(backend.Frames[602]["left"] = 600 && !plan["windows"][2].Get("frameApplied", false), "the hung window must not get a write")
    for failedPlan in failed
      backend._recordWindowFailure(plan, failedPlan)
    result := backend._windowFailureResult(plan)
    Yunit.Assert(!result["success"] && !result["unsafeStack"] && InStr(result["reason"], "set-frame"), "a skipped window is logged as a partial placement, not an unsafe stack")
  }

  T_EmergencyRestoreReturnsHiddenWindowsToTheirDesiredFrames() {
    backend := SyntheticWorkspaceContractHiddenFrameBackend()
    backend.Frames[501] := Map("left", 3200, "top", 80, "width", 400, "height", 300)
    backend.Frames[502] := Map("left", 3300, "top", 90, "width", 200, "height", 100)
    backend.Frames[503] := Map("left", 50, "top", 60, "width", 200, "height", 100)
    backend._hiddenByHwnd[501] := Map("pid", 42, "frame", Map("left", 100, "top", 80, "width", 400, "height", 300))
    backend._hiddenByHwnd[502] := Map("pid", 42, "frame", Map("left", 300, "top", 90, "width", 200, "height", 100))
    backend._hiddenByHwnd[503] := Map("pid", 42, "frame", Map("left", 900, "top", 90, "width", 200, "height", 100))
    desired := Map("left", 700, "top", 120, "width", 400, "height", 300)
    record := {Hwnd: 501, State: {Desired: Map("geometry", desired.Clone(), "topmost", false, "minimized", false)}, Classification: "managed"}
    Yunit.Assert(backend.EmergencyRestore([record]), "emergency restore must succeed")
    Yunit.Assert(backend.Frames[501]["left"] = 700 && backend.Frames[501]["top"] = 120, "a live record must return to its desired frame")
    Yunit.Assert(backend.Frames[502]["left"] = 300, "a window without a record must return to its tracked visible frame")
    Yunit.Assert(backend.Frames[503]["left"] = 50 && backend.Moves.Length = 2, "a window that is already on screen must not move")
    Yunit.Assert(!backend._hiddenByHwnd.Count, "restore must clear the hidden window list")
  }

  T_HiddenFrameKeepsTheSizeAndIsStable() {
    backend := WindowsSyntheticWorkspacePlacementBackend("offscreen")
    frame := Map("left", 10, "top", 20, "width", 300, "height", 200)
    hidden := backend.GetHiddenFrame(frame)
    Yunit.Assert(backend._isRectOutsideVirtualDesktop(hidden) && hidden["width"] = 300 && hidden["height"] = 200 && hidden["top"] = 20, "the hidden frame must be outside the desktop with the same size")
    again := backend.GetHiddenFrame(hidden)
    Yunit.Assert(again["left"] = hidden["left"] && again["top"] = hidden["top"], "a hidden frame must not move again")
    Yunit.Assert(backend.GetInactiveWindowHandling() = "offscreen" && WindowsSyntheticWorkspacePlacementBackend().GetInactiveWindowHandling() = "cover")
    rejected := false
    try WindowsSyntheticWorkspacePlacementBackend("bogus")
    catch ValueError
      rejected := true
    Yunit.Assert(rejected, "an unknown strategy must be rejected")
  }

  Begin() {
    this.Backend := SyntheticWorkspaceContractPlacementBackend()
    target := Map("geometry", this.Backend.Geometry.Clone(), "topmost", false, "minimized", false)
    this.WindowPlan := Map("hwnd", 101, "runtimeRecordId", "test-window", "classification", "managed", "role", "active", "target", target)
    this.Plan := Map("windows", [this.WindowPlan], "focusHwnd", 101, "priorFocusHwnd", 101, "inactiveHwnds", [])
  }

  T01_CreateAndShowKeepDifferentNativeEventTypes() {
    eventService := SyntheticWorkspaceContractEventService()
    Yunit.Assert(eventService._getEventType(WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE) = "create", "only native CREATE may report a new window")
    Yunit.Assert(eventService._getEventType(WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_SHOW) = "show", "native SHOW must not reset an existing window's identity or assignment")
    Yunit.Assert(eventService._getEventType(WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_FOREGROUND) = "activate", "the activation route must remain unchanged")
  }

  T02_NativeCallbackKeepsShowSeparateAndSkipsChildObjects() {
    eventService := SyntheticWorkspaceContractEventService()
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE, 101, 0, 0, 0, 1000)
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_SHOW, 101, 0, 0, 0, 1001)
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_SHOW, 101, 0, 1, 0, 1002)
    Yunit.Assert(!eventService.Events.Length, "native callbacks must only queue events")
    eventService.DrainPending()
    Yunit.Assert(eventService.Events.Length = 2 && eventService.Events[1]["type"] = "create" && eventService.Events[2]["type"] = "show", "callbacks must keep CREATE and SHOW separate while ignoring child objects")
    Yunit.Assert(eventService.Events[2]["hwnd"] = 101 && eventService.Events[2]["eventTime"] = 1001 && eventService.LastCallbackError = "", "the event must keep its window and timing without native hooks")
  }

  T03_CoverAndStackFailuresHaveDifferentReasons() {
    this.Backend.CoversValid := false
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "cover")
    coverReason := this.Backend.LastVerificationError
    this.Backend.CoversValid := true
    this.Backend.StackValid := false
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "stack")
    Yunit.Assert(this.Backend.LastVerificationError != coverReason, "a later stack error must not reuse the prior cover error")
  }

  T04_MissingWindowFailureIdentifiesItsTarget() {
    this.Backend.Exists := false
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "exists", true)
  }

  T05_TopmostMismatchIdentifiesThePropertyAndTarget() {
    this.Backend.Topmost := true
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "topmost", true)
  }

  T06_MinimizedMismatchIdentifiesThePropertyAndTarget() {
    this.Backend.Minimized := true
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "minimiz", true)
  }

  T07_GeometryMismatchIdentifiesThePropertyAndTarget() {
    this.Backend.Geometry["left"] += 100
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "geometry", true)
  }

  T08_DestinationAndPreservedForegroundFailuresHaveReasons() {
    this.Backend.ForegroundHwnd := 202
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "focus")
    this.Plan["preserveForeground"] := true
    this.Plan["priorFocusHwnd"] := 303
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "focus")
  }

  T08b_BackgroundRepairKeepsAForegroundTheUserChose() {
    this.Plan["preserveForeground"] := true
    this.Plan["priorFocusHwnd"] := 303
    this.Plan["backgroundRepair"] := true
    this.Backend.ForegroundHwnd := 202
    Yunit.Assert(this.Backend.VerifyPlan(this.Plan), "a background repair must accept a foreground that the user changed: " this.Backend.LastVerificationError)
    Yunit.Assert(InStr(this.Plan.Get("foregroundChanged", ""), "expected="), "the changed foreground is reported for the log")
    this.Plan["windows"].Push(Map("hwnd", 202, "runtimeRecordId", "inactive-window", "classification", "managed", "role", "inactive", "target", this.WindowPlan["target"].Clone()))
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "focus")
  }

  T09_InactiveForegroundCannotPassAnUnfocusedPlan() {
    this.Plan["focusHwnd"] := 0
    this.Plan["inactiveHwnds"] := [202]
    this.Backend.ForegroundHwnd := 202
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "focus")
  }

  T10_SuccessClearsAnEarlierVerificationReason() {
    this.Backend.Topmost := true
    AssertSyntheticWorkspaceContractFailure(this.Backend, this.Plan, "topmost", true)
    this.Backend.Topmost := false
    Yunit.Assert(this.Backend.VerifyPlan(this.Plan), "matching observed state must pass after the failure is repaired")
    Yunit.Assert(Type(this.Backend.LastVerificationError) = "String" && this.Backend.LastVerificationError = "", "successful verification must clear the previous reason")
  }

  T11_NativeChildWindowsDoNotReachTheRuntimeCallback() {
    eventService := SyntheticWorkspaceContractEventService()
    eventService.ChildHwnds[101] := true
    metadataReads := Map("count", 0)
    eventService._eventCallback := (eventData) => metadataReads["count"] += 1
    for nativeEvent in [WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_DESTROY]
      eventService._onWinEvent(0, nativeEvent, 101, 0, 0, 0, 1000)
    Yunit.Assert(!metadataReads["count"] && eventService.ChildCheckCount = 3, "real WS_CHILD windows must be filtered before runtime snapshot or metadata work")
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, 102, 0, 0, 0, 1001)
    eventService.DrainPending()
    Yunit.Assert(metadataReads["count"] = 1, "top-level window events must still reach the runtime")
  }

  T12_ChildSnapshotSkipsAllExpensiveWindowMetadata() {
    backend := SyntheticWorkspaceChildSnapshotTestBackend()
    snapshot := backend._readWindowSnapshot(101, 1)
    classification := backend.ClassifySnapshot(snapshot)
    Yunit.Assert(snapshot["child"] && !snapshot["snapshotFailed"] && !backend.MetadataReads, "native child detection must return before app identity, icons, or other window metadata reads")
    Yunit.Assert(classification["class"] = "ignored" && snapshot["geometry"] is Map && snapshot.Has("pid") && snapshot.Has("ownerHwnd"), "the early ignored snapshot must keep the complete cache payload shape")
    backend.Close()
  }

  T13_TopLevelOwnedDialogsAreNotChildControls() {
    backend := SyntheticWorkspaceChildSnapshotTestBackend()
    snapshot := Map("hwnd", 101, "pid", 1001, "child", false, "windowClass", "#32770", "ownerHwnd", 100, "rootOwnerHwnd", 100, "visible", true, "responsive", true)
    Yunit.Assert(backend.ClassifySnapshot(snapshot)["class"] = "owned-dialog", "a top-level modal dialog must keep its owner-group policy")
    snapshot["child"] := true
    Yunit.Assert(backend.ClassifySnapshot(snapshot)["class"] = "ignored", "a child control must not become an owned dialog through GA_ROOTOWNER")
    backend.Close()
  }

  T14_ReentrantNativeNotificationWaitsForTheCurrentDelivery() {
    eventService := SyntheticWorkspaceContractEventService()
    state := Map("depth", 0, "maxDepth", 0, "reads", 0)
    eventService._eventCallback := (eventData) => ReadSyntheticContractMetadataAndEmit(eventService, state)
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, 101, 0, 0, 0, 1)
    Yunit.Assert(!state["reads"], "capturing a native event must not query metadata")
    first := eventService.DrainPending(1, 100)
    Yunit.Assert(first["status"] = "busy" && state["reads"] = 1 && state["maxDepth"] = 1, "a nested native event must remain queued outside the current metadata read")
    second := eventService.DrainPending(1, 100)
    Yunit.Assert(second["status"] = "settled" && state["reads"] = 2 && state["maxDepth"] = 1, "later delivery must not recurse into metadata")
  }

  T15_CoalescingCannotCrossCreateAndDestroyBoundaries() {
    eventService := SyntheticWorkspaceContractEventService()
    for eventType in ["geometry", "geometry", "create", "geometry", "geometry", "destroy", "create", "geometry"]
      eventService._queueWindowEvent(Map("type", eventType, "hwnd", 101, "nativeEvent", 0, "eventTime", 1))
    Yunit.Assert(eventService.DrainPending(64, 100)["status"] = "settled" && eventService.Events.Length = 6, "only repeated property events within one lifetime may merge")
    expected := ["geometry", "create", "geometry", "destroy", "create", "geometry"]
    for idx, eventData in eventService.Events
      Yunit.Assert(eventData["type"] = expected[idx], "creation and destruction must keep FIFO order")
  }

  T16_OverflowAndCallbackErrorsRemainExplicitFailures() {
    eventService := SyntheticWorkspaceContractEventService()
    loop WindowsSyntheticWorkspaceWindowEventService.MAX_PENDING_EVENTS + 1
      eventService._queueWindowEvent(Map("type", "create", "hwnd", A_Index, "nativeEvent", 0, "eventTime", 1))
    result := eventService.DrainPending()
    Yunit.Assert(result["status"] = "failed" && InStr(result["reason"], "overflow") && !eventService.Events.Length, "overflow must not silently discard events and report success")
    eventService.Stop()
    Yunit.Assert(!eventService._pendingEvents.Length && !eventService._eventDrainScheduled && !eventService._eventDeliveryError, "stop must clear the queue, worker, and failure state")
    failing := SyntheticWorkspaceContractEventService()
    failing._eventCallback := (eventData) => (eventData["hwnd"] = 101 ? Map()["missing"] : failing.Events.Push(eventData))
    reported := []
    failing.OnHandlerError := (description, eventData) => reported.Push(description)
    failing._queueWindowEvent(Map("type", "create", "hwnd", 101, "nativeEvent", 0, "eventTime", 1))
    failing._queueWindowEvent(Map("type", "create", "hwnd", 102, "nativeEvent", 0, "eventTime", 2))
    result := failing.DrainPending()
    Yunit.Assert(result["status"] = "settled" && failing.HandlerErrorCount = 1 && failing.Events.Length = 1 && failing.Events[1]["hwnd"] = 102, "a handler error skips only its own event; result=" result["status"])
    Yunit.Assert(reported.Length = 1 && InStr(reported[1], "at SyntheticWorkspacesWindowsContractTests.ahk:"), "the report must name the place in the code; report=" (reported.Length ? reported[1] : ""))
    failing.Stop()
  }

  T23_StackDiagnosticsDescribeOnlySafeWindowIdentity() {
    this.WindowPlan["record"] := {Classification: "owned-dialog", ExecutableName: "AutoHotkey64.exe", WindowClass: "#32770", Title: "Private title", Hwnd: 101, Pid: 900, ExecutablePath: "C:\Private\app.exe"}
    description := this.Backend._describePlanWindow(this.Plan, 101)
    for detail in ["test-window", "class=owned-dialog", "app=AutoHotkey64.exe", "windowClass=#32770"]
      Yunit.Assert(InStr(description, detail), "verification identity must include " detail)
    Yunit.Assert(!InStr(description, "Private") && !RegExMatch(description, "i)(title|hwnd|pid|path)="), "verification identity must not contain window content or native identifiers")
    this.WindowPlan.Delete("record")
    Yunit.Assert(this.Backend._describePlanWindow(this.Plan, 101) = "test-window", "record-free fake plans must keep the runtime-ID fallback")
  }

  T26_DelayedForeignTopmostStaysBelowTheLowestShell() {
    backend := SyntheticWorkspaceContractStackBackend()
    plan := Map("shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]])
    Yunit.Assert(backend._applyStack(plan) && backend.Deferred.Length = 2, "special windows must keep non-blocking foreign requests")
    Yunit.Assert(backend.Deferred[1][1] = 202 && backend.Deferred[2][1] = 201, "an owned group must retain its top-down order through reverse queue submission")
    for request in backend.Deferred
      Yunit.Assert(request[2] = 402, "each delayed special request must stay below the lowest shell, not use HWND_TOPMOST")
    backend.DrainForeignQueue()
    Yunit.Assert(backend.Stack[1] = 401 && backend.Stack[2] = 402 && backend.Stack[3] = 201 && backend.Stack[4] = 202, "foreign completion must preserve both shell and owned-group order")
  }

  T27_SpecialWindowsKeepTheTopmostFallbackWithoutAShell() {
    backend := SyntheticWorkspaceContractStackBackend()
    Yunit.Assert(backend._applyStack(Map("specialTopmostGroups", [[201, 202]])), "a plan without a shell must still place special windows")
    for request in backend.Deferred
      Yunit.Assert(request[2] = WindowsSyntheticWorkspacePlacementBackend.HWND_TOPMOST, "a missing shell band must retain the native topmost fallback")
    backend.DrainForeignQueue()
    Yunit.Assert(backend.Stack[1] = 201 && backend.Stack[2] = 202, "the no-shell fallback must retain special-group order")
  }

  T45_TransitionCoverAnchorsBothShellAndSpecialWindows() {
    backend := SyntheticWorkspaceContractStackBackend()
    transitionHwnd := 517
    backend.Live[transitionHwnd] := true
    backend.Stack.InsertAt(1, transitionHwnd)
    backend.ReadTransitionAnchor := () => transitionHwnd
    Yunit.Assert(backend._applyStack(Map("shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]])))
    backend.DrainForeignQueue()
    Yunit.Assert(backend.Stack[1] = transitionHwnd && backend.Stack[2] = 401 && backend.Stack[3] = 402 && backend.Stack[4] = 201)
    backend.Deferred := []
    Yunit.Assert(backend._applyStack(Map("specialTopmostGroups", [[201, 202]])))
    for request in backend.Deferred
      Yunit.Assert(request[2] = transitionHwnd, "without a shell the black cover still bounds foreign topmost")
    backend.Live.Delete(transitionHwnd)
    plan := Map("windows", [], "shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]], "focusHwnd", 201)
    Yunit.Assert(backend.ApplyPlan(plan)["success"] && backend.ForegroundHwnd = 201 && plan["unsafeStack"], "a lost cover does not stop the placement or the focus, and asks for one stack repair")
  }

  T47_FailedStackStillMovesTheFocus() {
    backend := SyntheticWorkspaceContractStackBackend()
    backend.CloseAnchorOnRaise := true
    result := backend.ApplyPlan(Map("windows", [], "shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]], "focusHwnd", 201))
    Yunit.Assert(!result["success"] && result["unsafeStack"] && backend.FocusCount = 1 && backend.ForegroundHwnd = 201, "the focus must not stay on the old workspace, or the next reconciliation switches back")
  }

  T46_TransitionCoverRepairRequiresTheExactForegroundAndProcess() {
    backend := SyntheticWorkspaceContractOverviewFocus()
    repaired := []
    backend.ReadTransitionAnchor := () => -1
    backend.RepairTransitionAfterFocus := repaired.Push.Bind(repaired)
    backend._repairTransitionForFocus(102, 42)
    backend._repairTransitionForFocus(101, 43)
    Yunit.Assert(!repaired.Length)
    backend._repairTransitionForFocus(101, 42)
    Yunit.Assert(repaired.Length = 1 && repaired[1] = 101)
  }

  T28_ClosedShellAnchorRejectsForeignPlacement() {
    backend := SyntheticWorkspaceContractStackBackend()
    backend.CloseAnchorOnRaise := true
    plan := Map("shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]])
    Yunit.Assert(!backend._applyStack(plan) && !backend.Deferred.Length, "a shell that closed during placement must fail before posting requests with its stale anchor")
  }

  T29_FocusReorderKeepsTheShellBandWithoutResubmittingForeignJobs() {
    backend := SyntheticWorkspaceContractStackBackend()
    plan := Map("windows", [], "shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]], "focusHwnd", 201)
    Yunit.Assert(backend.ApplyPlan(plan)["success"], "the fake focus action must apply without native calls")
    Yunit.Assert(backend.FocusCount = 1 && backend.ForegroundHwnd = 201, "shell ordering must not take focus from the selected foreign window")
    Yunit.Assert(backend.Stack[1] = 401 && backend.Stack[2] = 402, "focus may raise a topmost window, so the shell band must be restored afterward")
    Yunit.Assert(backend.Deferred.Length = 2, "restoring the local shell band must not submit foreign placement again")
    backend.DrainForeignQueue()
    Yunit.Assert(backend.Stack[1] = 401 && backend.Stack[2] = 402 && backend.Stack[3] = 201 && backend.Stack[4] = 202, "later foreign completion must retain both shell and owned-group order after focus")
  }

  T30_FailedShellRaiseAfterFocusIsLoggedNotFatal() {
    backend := SyntheticWorkspaceContractStackBackend()
    backend.RejectLocalRaiseAfterFocus := true
    plan := Map("windows", [], "shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]], "focusHwnd", 201)
    result := backend.ApplyPlan(plan)
    Yunit.Assert(result["success"] && plan["shellRaiseFailed"] && backend.Deferred.Length = 2, "a failed post-focus shell raise does not fail the placement or resubmit foreign requests")
    Yunit.Assert(!backend.FinishPlan(plan) && backend.LastVerificationError != "", "the check reports it for the log")
  }

  T31_PreservedForegroundDoesNotRepeatTheLocalShellRaise() {
    backend := SyntheticWorkspaceContractStackBackend()
    plan := Map("windows", [], "shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]], "focusHwnd", 201, "preserveForeground", true)
    Yunit.Assert(backend.ApplyPlan(plan)["success"] && !backend.FocusCount && backend.LocalRaiseCount = 2, "a preserved-foreground apply must not add focus work or a second local shell pass")
  }

  T32_EventBatchCompletionRunsOnceInsideTheDeliveryGuard() {
    events := SyntheticWorkspaceContractEventService()
    completions := []
    events.OnBatchCompleted := () => completions.Push(events.IsDeliveringEvent())
    loop 20
      events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_NAMECHANGE, 1000 + A_Index, 0, 0, 0, 1)
    result := events.DrainPending(64, 1000)
    Yunit.Assert(result["status"] = "settled" && events.Events.Length = 20 && completions.Length = 1 && completions[1], "one completed native batch must use the existing non-reentrant guard")
    events.Stop()
    Yunit.Assert(!IsObject(events.OnBatchCompleted), "cleanup must release the batch callback")
  }

  T33_AcceptedFocusCanArriveAfterApply() {
    backend := SyntheticWorkspaceContractStackBackend()
    backend.DelayFocus := true
    plan := Map("windows", [], "shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]], "focusHwnd", 201)
    Yunit.Assert(backend.ApplyPlan(plan)["success"] && backend.GetForegroundHwnd() = 999 && backend.LocalRaiseCount = 2, "an accepted request must reach verification without assuming that focus changed")
    Yunit.Assert(!backend.VerifyPlan(plan) && InStr(backend.LastVerificationError, "property=focus"), "an accepted request alone must not pass verification")
    backend.ConfirmFocus(201)
    Yunit.Assert(backend.FinishPlan(plan) && backend.LocalRaiseCount = 4 && backend.FocusCount = 1 && backend.Deferred.Length = 2, "once focus arrives, raise the shell only once without resending foreign placement or focus")
    Yunit.Assert(!plan["pendingFocusShellRaise"] && backend.FinishPlan(plan) && backend.LocalRaiseCount = 4, "a second check does not raise again")
  }

  T34_RefusedFocusHasAClearApplyReason() {
    backend := SyntheticWorkspaceContractStackBackend()
    backend.RejectFocus := true
    plan := Map("windows", [Map("hwnd", 201, "runtimeRecordId", "runtime-201", "role", "ignored")], "shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]], "focusHwnd", 201)
    result := backend.ApplyPlan(plan)
    Yunit.Assert(result["success"] && !result["unsafeStack"] && InStr(plan["focusRefused"], "request-not-accepted expected=runtime-201 actual=outside-plan"), "placement can succeed without claiming that the refused focus request succeeded")
    Yunit.Assert(plan["preserveForeground"] && !plan["focusHwnd"], "do not retry activation or stop switching")
  }

  T34b_TheOverviewProcessGivesTheFocusThatWindowsRefusedToHaribol() {
    backend := SyntheticWorkspaceContractStackBackend()
    backend.RejectFocus := true
    asked := []
    backend.PassForeground := (windowHwnd) => (asked.Push(windowHwnd), backend.ConfirmFocus(windowHwnd))
    plan := Map("windows", [Map("hwnd", 201, "runtimeRecordId", "runtime-201", "role", "ignored")], "shellHwnds", [401, 402], "specialTopmostGroups", [[201, 202]], "focusHwnd", 201)
    Yunit.Assert(backend.ApplyPlan(plan)["success"] && asked.Length = 1 && asked[1] = 201, "ask once, and only after the refusal")
    Yunit.Assert(!plan.Has("focusRefused") && plan["focusHwnd"] = 201 && !plan["pendingFocusShellRaise"], "the chosen window has the focus")
  }

  T35_NormalBandsDoNotDependOnAnotherForeignRequestFinishingFirst() {
    backend := SyntheticWorkspaceContractNormalCoverBackend()
    backend.Live[501] := true
    backend.Live[502] := true
    backend.Live[203] := true
    backend.Stack := [201, 202, 203, 501, 502]
    backend._coversByMonitor := Map(1, Map("hwnd", 501), 2, Map("hwnd", 502))
    plan := Map("activeGroups", [[203]], "inactiveGroups", [[201], [202]])
    Yunit.Assert(backend._applyStack(plan), "normal placement must accept both desktop bands")
    Yunit.Assert(!backend.LocalRaiseCount, "a contiguous cover band below all active windows must stay in place")
    idx := backend.Deferred.Length
    while (idx >= 1) {
      request := backend.Deferred[idx]
      backend._applyPosition(request[1], request[2])
      idx -= 1
    }
    Yunit.Assert(backend.Stack[1] = 203 && backend.Stack[2] = 501 && backend.Stack[3] = 502, "reverse foreign completion must leave active above and both inactive windows below the covers")
  }

  T36_SplitCoversAreRejoinedBeforeForeignPlacement() {
    backend := SyntheticWorkspaceContractNormalCoverBackend()
    backend.Live[501] := true
    backend.Live[502] := true
    backend.Stack := [502, 201, 501, 202]
    backend._coversByMonitor := Map(1, Map("hwnd", 501), 2, Map("hwnd", 502))
    Yunit.Assert(backend._applyStack(Map("activeGroups", [[202]], "inactiveGroups", [[201]])), "the local band can be repaired before queuing foreign jobs")
    backend.DrainForeignQueue()
    Yunit.Assert(backend.Stack[1] = 202 && backend.Stack[2] = 501 && backend.Stack[3] = 502 && backend.Stack[4] = 201, "a split band must close without using a foreign window as its anchor")
  }

  T37_StartupLowersCoversEvenWhenWindowsDoesNotRaiseAnActiveWindow() {
    for coverCount in [1, 2] {
      backend := SyntheticWorkspaceContractNormalCoverBackend()
      backend.IgnoreRaiseHwnd := 203
      backend.Live[501] := true
      backend.Live[203] := true
      backend.Stack := coverCount = 1 ? [201, 202, 501, 203] : [201, 202, 501, 502, 203]
      backend._coversByMonitor := Map(1, Map("hwnd", 501))
      if (coverCount = 2) {
        backend.Live[502] := true
        backend._coversByMonitor[2] := Map("hwnd", 502)
      }
      plan := Map("windows", [], "activeGroups", [[201], [203]], "inactiveGroups", [[202]], "preserveForeground", true, "priorFocusHwnd", 999)
      Yunit.Assert(backend.ApplyPlan(plan)["success"], "the startup placement requests must be accepted")
      backend.DrainForeignQueue()
      Yunit.Assert(backend.VerifyPlan(plan), "startup must verify even if Windows ignores the active window raise")
      ranks := backend._readStackRanks()
      Yunit.Assert(backend.LocalRaiseCount = coverCount && ranks[203] < ranks[501] && ranks[202] > ranks[500 + coverCount] && !backend.FocusCount, "only the local covers move below the lowest active window before placing inactive windows")
    }
  }

  T38_CoverColorChangesAllExistingCoversInPlace() {
    backend := WindowsSyntheticWorkspacePlacementBackend()
    firstCover := {BackColor: "101820"}
    secondCover := {BackColor: "101820"}
    backend._coversByMonitor := Map(1, Map("gui", firstCover, "hwnd", 501), 2, Map("gui", secondCover, "hwnd", 502))
    backend.SetCoverColor("2468AC")
    Yunit.Assert(backend._coverColor = "2468AC" && firstCover.BackColor = "2468AC" && secondCover.BackColor = "2468AC", "use one color for existing and future covers")
    Yunit.Assert(backend._coversByMonitor[1]["hwnd"] = 501 && backend._coversByMonitor[2]["hwnd"] = 502, "a color change must keep the cover handles")
    backend._coversByMonitor.Clear()
  }

  T39_ResizeUndoRestoresOnlyAConfirmedNativeWrite() {
    for mode in ["refusal", "partial", "pending", "external", "reused", "foreground"] {
      backend := SyntheticWorkspaceContractResizeBackend()
      backend.Outcome := mode
      original := backend.Geometry.Clone()
      target := Map("left", 10, "top", 20, "width", 200, "height", 200)
      windowPlan := Map("hwnd", 888, "prior", Map("geometry", original), "target", Map("geometry", target))
      plan := Map("windows", [windowPlan], "resizeWindow", windowPlan, "transactionId", "resize-test")
      result := backend.ApplyPlan(plan)
      Yunit.Assert(backend.MoveCount = 1 && result["success"] = (mode != "refusal"), "send just one request for the selected frame")
      if (mode = "external")
        backend.Geometry["left"] := 20
      if (mode = "reused")
        backend.CurrentWindow := false
      if (mode = "foreground")
        backend.ForegroundHwnd := 888
      undone := backend.UndoResize(plan, (frame) => frame["left"] = original["left"], () => true)
      Yunit.Assert(undone = (mode = "refusal" || mode = "partial"), "undo only a request that refused without a write or an acknowledged safe write")
      Yunit.Assert(backend.MoveCount = (mode = "partial" ? 2 : 1), "do not overwrite another lifetime, foreground edit, or unknown result")
      if (undone)
        Yunit.Assert(backend._rectsMatch(backend.Geometry, original), "the prior frame must be observable after recovery")
      Yunit.Assert(!backend._appliedByTransaction.Has(plan["transactionId"]), "generic rollback must not write through the scoped resize target")
      backend.CompleteTransaction(plan["transactionId"])
    }
  }

  T_NewResizeChecksTheRestoredFrameAfterLeavingMaximizedState() {
    backend := SyntheticWorkspaceContractMaximizedResizeBackend()
    before := backend.Geometry.Clone()
    prior := Map("geometry", before, "maximized", true)
    target := Map("geometry", Map("left", 60, "top", 70, "width", 540, "height", 380), "maximized", false)
    backend.Outcome := "exact"
    plan := Map("hwnd", 888, "classification", "managed", "role", "active", "applyMaximized", true, "applyGeometry", true, "draftResize", true, "resizePid", 123,
      "prior", prior, "current", prior, "target", target)
    Yunit.Assert(backend._applyWindowPlan(plan) && backend.MoveCount = 1, "the native resize must follow successful restore")
    undo := backend._appliedByTransaction[""][888]["prior"]["geometry"]
    Yunit.Assert(undo["left"] = 60 && undo["width"] = 520, "rollback must use the normal frame")
  }

  T40_ResizeVerificationRequiresTheExactVisibleFrame() {
    backend := SyntheticWorkspaceContractResizeBackend()
    expected := backend.Geometry.Clone()
    expected["width"] -= 1
    windowPlan := Map("hwnd", 888, "classification", "managed", "role", "inactive", "resizePid", 123, "applyGeometry", true,
      "target", Map("geometry", expected, "topmost", false, "minimized", false))
    plan := Map("windows", [windowPlan], "preserveForeground", true, "priorFocusHwnd", backend.ForegroundHwnd)
    Yunit.Assert(!backend.VerifyPlan(plan) && InStr(backend.LastVerificationError, "property=geometry"), "an app can refuse the exact size by one pixel")
    windowPlan.Delete("resizePid")
    Yunit.Assert(backend.VerifyPlan(plan), "ordinary placement keeps its original read-back tolerance")
  }

  T44_OverviewFocusUsesOneRankAndDoesNotDrainTheQueue() {
    snapshot := SyntheticWorkspaceContractFocusSnapshot(0, 0, 900).ReadFocusSnapshot(101, 3)
    Yunit.Assert(snapshot[1] = 101 && snapshot[2] = 3, "use the known rank in the single-window reader")
    events := SyntheticWorkspaceContractEventService()
    Yunit.Assert(events.IsQueueSettled())
    events._queueWindowEvent(Map("type", "create", "hwnd", 101, "nativeEvent", 0, "eventTime", 1))
    Yunit.Assert(!events.IsQueueSettled() && !events.Events.Length && events._pendingEvents.Length = 1, "checking must not deliver or discard events")
    observed := []
    events._eventCallback := (eventData) => observed.Push(events.IsQueueSettled())
    events.DrainPending()
    Yunit.Assert(observed.Length = 1 && !observed[1] && events.IsQueueSettled(), "a callback in progress is not settled")
    events._eventDeliveryError := "failed"
    Yunit.Assert(!events.IsQueueSettled(), "a failed empty queue is not settled")
    events.Stop()
  }

  T43_OverviewFocusChecksIdentityAndForegroundWithoutRetryOrPrivilegeChange() {
    backend := SyntheticWorkspaceContractOverviewFocus()
    backend._isStarted := true
    backend.ForegroundHwnd := 202
    Yunit.Assert(!backend.TryRestoreOverviewFocus(101, 42, 303) && !backend.FocusRequests, "keep a foreground change during close")
    Yunit.Assert(!backend.TryRestoreOverviewFocus(101, 99, 202) && !backend.FocusRequests, "skip a reused handle")
    backend.TargetPid := 0
    Yunit.Assert(!backend.TryRestoreOverviewFocus(101, 42, 202) && !backend.FocusRequests, "do not request an unavailable window")
    backend.TargetPid := 42
    backend.ForegroundHwnd := 101
    Yunit.Assert(backend.TryRestoreOverviewFocus(101, 42, 202) && !backend.FocusRequests, "already focused needs no native request")
    backend.ForegroundHwnd := 202
    Yunit.Assert(!backend.TryRestoreOverviewFocus(101, 42, 202) && backend.FocusRequests = 1, "report a refused request without retry")
    backend.AcceptsFocus := true
    Yunit.Assert(backend.TryRestoreOverviewFocus(101, 42, 202) && backend.FocusRequests = 2 && backend.ForegroundHwnd = 202, "an accepted request does not need a synchronous focus change")
    backend._isStarted := false
    Yunit.Assert(!backend.TryRestoreOverviewFocus(101, 42, 202) && backend.FocusRequests = 2, "stopped backends cannot request focus")
  }

  T42_OutlineUsesOnlyExplicitColorFromTheCurrentWindow() {
    backend := SyntheticWorkspaceOutlineTestBackend(0, 0, 900)
    Yunit.Assert(backend.ReadOutlineBorderColor(101, 1002) == "" && backend.ReadOutlineBorderColor(0, 1001) == "" && !backend.BorderReads, "do not query a missing or reused window")
    Yunit.Assert(backend.ReadOutlineBorderColor(101, 1001) == "#123456", "map Windows BGR bytes to CSS RGB")
    backend.ColorRef := 0
    Yunit.Assert(backend.ReadOutlineBorderColor(101, 1001) == "#000000", "black is an explicit color")
    for unavailable in [0xFFFFFFFF, 0xFFFFFFFE, -1, "unavailable"] {
      backend.ColorRef := unavailable
      Yunit.Assert(backend.ReadOutlineBorderColor(101, 1001) == "", "default, disabled, failed, and unsupported reads must not invent a color")
    }
  }

  T41_DraftResizeRollbackUsesOnlyAnExactKnownNativeResult() {
    for mode in ["applied", "partial", "unconfirmed", "replacement"] {
      backend := SyntheticWorkspaceContractResizeBackend()
      prior := backend.Geometry.Clone()
      expected := Map("left", 40, "top", 30, "width", 240, "height", 160)
      windowPlan := Map("hwnd", 888, "prior", Map("geometry", prior), "target", Map("geometry", expected))
      plan := Map("windows", [windowPlan], "draftSizeQueued", true, "transactionId", "draft-test")
      backend._currentTransactionId := plan["transactionId"]
      backend._recordApplied(888, "geometry", prior, expected, windowPlan)
      backend.MoveCount := 1
      if (mode != "unconfirmed")
        backend.Geometry := expected.Clone()
      if (mode = "partial")
        backend.Geometry["width"] += 1
      if (mode = "replacement")
        backend.CurrentWindow := false
      Yunit.Assert(backend.RollbackPlan(plan) = (mode = "applied"), "only an exact applied frame on the same live target can restore")
      Yunit.Assert(plan["rollbackConfirmed"] = (mode = "applied"), "continuing switching requires confirmed state before and after the undo")
      Yunit.Assert(backend.MoveCount = (mode = "applied" ? 2 : 1), "refuse partial, unconfirmed, or reused-window geometry")
      if (mode = "applied")
        Yunit.Assert(backend._rectsMatch(backend.Geometry, prior, 0), "wait for an exact restoration read-back")
    }
  }
}

SlowSyntheticWorkspaceRetryGuard(state) {
  state["calls"] += 1
  if (state["calls"] = 2)
    Sleep(260)
  return true
}

ReadSyntheticContractMetadataAndEmit(eventService, state) {
  state["depth"] += 1
  state["maxDepth"] := Max(state["maxDepth"], state["depth"])
  state["reads"] += 1
  if (state["reads"] = 1)
    eventService._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, 101, 0, 0, 0, 2)
  state["depth"] -= 1
}

AssertSyntheticWorkspaceContractFailure(backend, plan, propertyName, requireTarget := false) {
  Yunit.Assert(!backend.VerifyPlan(plan), "a changed " propertyName " must fail read-back verification")
  reason := backend.LastVerificationError
  Yunit.Assert(Type(reason) = "String" && InStr(reason, propertyName), "the reason must name the failed " propertyName " check")
  if (requireTarget)
    Yunit.Assert(InStr(reason, "test-window"), "a window-state failure must identify the checked runtime window")
  Yunit.Assert(!RegExMatch(reason, "i)(hwnd|pid|path)="), "verification messages must not expose native handles or private paths")
}
