#Include WindowFrameReader.ahk
#Include WindowList.ahk
class WindowsSyntheticWorkspacePlacementBackend {
  ; Longest wait for a focus request before the shell band is raised.
  static FocusSettleMs := 250
  ; Longest wait for the queued window moves of one plan, and the wait for a window that may refuse a size change in its place.
  static FrameSettleMs := 1000
  static RefusedSizeSettleMs := 150
  static HWND_TOP := 0
  static HWND_TOPMOST := -1
  static HWND_NOTOPMOST := -2
  static SWP_NOSIZE := 0x0001
  static SWP_NOMOVE := 0x0002
  static SWP_NOZORDER := 0x0004
  static SWP_NOACTIVATE := 0x0010
  static SWP_FRAMECHANGED := 0x0020
  static SWP_NOOWNERZORDER := 0x0200
  static SWP_NOSENDCHANGING := 0x0400
  static SWP_ASYNCWINDOWPOS := 0x4000
  static WS_EX_TOPMOST := 0x00000008
  static WS_THICKFRAME := 0x00040000
  static GUI_INMOVESIZE := 0x00000002
  static GA_ROOTOWNER := 3
  static DWMWA_EXTENDED_FRAME_BOUNDS := 9
  static DWMWA_CLOAKED := 14
  static WM_MOUSEACTIVATE := 0x0021
  static MA_NOACTIVATEANDEAT := 4
  static OFFSCREEN_HELPER_TIMEOUT_MS := 500
  static HIDDEN_FRAME_MARGIN := 100

  ; The hiding strategy for windows of inactive workspaces. "cover" keeps them on screen below one color cover per monitor. "offscreen" moves them outside the virtual desktop with the same size and uses no covers. Another platform backend can offer its own strategies with the same two methods: GetInactiveWindowHandling() and GetHiddenFrame().
  __New(inactiveWindowHandling:="cover") {
    if (inactiveWindowHandling != "cover" && inactiveWindowHandling != "offscreen")
      throw ValueError("Unknown inactive window handling mode", -1, inactiveWindowHandling)
    this.InactiveWindowHandling := inactiveWindowHandling
    this._hiddenByHwnd := Map()
    this._hungMoveTargets := Map()
    ; The last size request that each window refused, so a switch waits for it only once.
    this._refusedFrames := Map()
    this.LastVerificationError := ""
    this.ReadTransitionAnchor := 0
    this.RepairTransitionAfterFocus := 0
    ; Optional. The overview process holds the foreground during a transition, and Windows can refuse a focus change that Haribol asks for. PassForeground(hwnd) lets that process give the focus to the window.
    this.PassForeground := 0
    this.DescribeTransitionBlocker := 0
    this._coversByMonitor := Map()
    this._coverColor := "101820"
    this._temporaryTopmostByHwnd := Map()
    this._temporaryMinimizedByHwnd := Map()
    this._offscreenByHwnd := Map()
    this._appliedByTransaction := Map()
    this._currentTransactionId := ""
    this._mouseActivateCallback := this._onMouseActivate.Bind(this)
    this._messageCallbackRegistered := false
    this._isStarted := false
    SplitPath(A_LineFile,, &backendDirectory)
    this._helperScriptPath := backendDirectory "\OffscreenHelper.ahk"
  }

  Start() {
    if (this._isStarted)
      return false
    OnMessage(WindowsSyntheticWorkspacePlacementBackend.WM_MOUSEACTIVATE, this._mouseActivateCallback)
    this._messageCallbackRegistered := true
    this._isStarted := true
    return true
  }


  _isResponsiveWindow(windowHwnd) => !DllCall("IsHungAppWindow", "Ptr", windowHwnd)

  GetInactiveWindowHandling() => this.InactiveWindowHandling

  _usesCovers() => this.InactiveWindowHandling = "cover"

  ; Return the frame for a hidden window: the same size, moved right by the virtual desktop width plus a margin. A frame that is already outside stays the same, so a second call does not move it again.
  GetHiddenFrame(frame) {
    if (!(frame is Map) || !frame.Has("left") || !frame.Has("top") || !frame.Has("width") || !frame.Has("height"))
      throw ValueError("The visible window frame is invalid")
    if (this._isRectOutsideVirtualDesktop(frame))
      return frame.Clone()
    virtualLeft := DllCall("GetSystemMetrics", "Int", 76)
    virtualRight := virtualLeft + DllCall("GetSystemMetrics", "Int", 78)
    margin := WindowsSyntheticWorkspacePlacementBackend.HIDDEN_FRAME_MARGIN
    return Map("left", Max(virtualRight + margin, frame["left"] - virtualLeft + virtualRight + margin), "top", frame["top"], "width", frame["width"], "height", frame["height"])
  }

  ApplyPlan(plan) {
    this._requirePlan(plan)
    if (!this._isStarted)
      throw Error("Synthetic workspace placement backend is not started")
    this._currentTransactionId := plan.Get("transactionId", "")
    if (IsObject(plan.Get("resizeWindow", 0)))
      return this._applyResize(plan)
    startedAt := A_TickCount
    ; A geometry-only plan moves one hidden window back outside. A failure there leaves the rest of the desktop safe.
    geometryOnly := plan.Get("geometryOnly", false)
    if (this._usesCovers() && (!this._ensureCovers() || !this._verifyCoverGeometry()))
      return Map("success", false, "unsafeStack", true, "reason", "desktop covers could not be created or verified")
    if (!this._usesCovers()) {
      for windowPlan in plan["windows"]
        this._trackHiddenFrame(windowPlan)
      for failedPlan in this._applyBatchedFrames(plan)
        this._recordWindowFailure(plan, failedPlan)
    }
    ; A window that fails, closed, or does not respond is skipped and logged. The other windows are still placed.
    for windowPlan in plan["windows"] {
      if (windowPlan.Get("applyFailed", false))
        continue
      applied := this._applyWindowPlan(windowPlan)
      if (windowPlan.Get("draftSizeQueued", false))
        plan["draftSizeQueued"] := true
      if (!applied)
        this._recordWindowFailure(plan, windowPlan)
    }
    this._moveHungWindows(plan)
    if (geometryOnly) {
      this._waitForFrames(plan)
      return this._windowFailureResult(plan)
    }
    for windowPlan in plan["windows"] {
      if (windowPlan.Get("moveOffscreen", false)) {
        windowPlan["offscreenAttemptAccepted"] := this._startOffscreenAttempt(windowPlan)
        if (!windowPlan["offscreenAttemptAccepted"])
          this._setUnsupportedDiagnostic(windowPlan["record"], "offscreen move was unavailable or rejected; covers remain in place")
        else
          this._setUnsupportedDiagnostic(windowPlan["record"], "offscreen helper attempt started; covers remain in place")
      }
    }
    writtenAt := A_TickCount
    ; The focus moves also after a failed z-order. Without this, the focus stays on a hidden window of the old workspace, and the next reconciliation follows it back there.
    stackPlaced := this._applyStack(plan)
    focusHwnd := plan.Get("focusHwnd", 0)
    if (!this._applyFocus(plan) && !this._passForeground(plan)) {
      expectedFocus := focusHwnd ? this._describePlanWindow(plan, focusHwnd) : "active-or-shell-window"
      plan["focusRefused"] := "property=focus request-not-accepted expected=" expectedFocus " actual=" this._describePlanWindow(plan, this.GetForegroundHwnd())
      plan["focusHwnd"] := 0
      plan["preserveForeground"] := true
      plan["priorFocusHwnd"] := this.GetForegroundHwnd()
    }
    plan["pendingFocusShellRaise"] := false
    if (!plan.Get("preserveForeground", false)) {
      plan["pendingFocusShellRaise"] := focusHwnd && plan.Get("shellHwnds", []).Length && this.GetForegroundHwnd() != focusHwnd
      ; Best effort. A failed raise is logged, and the next stack check puts the band back. It does not fail the placement.
      if (!plan["pendingFocusShellRaise"] && !this._raiseShellAfterFocus(plan))
        plan["shellRaiseFailed"] := true
    }
    stackedAt := A_TickCount
    this._waitForFrames(plan)
    plan["applyParts"] := "write=" (writtenAt - startedAt) " stack-focus=" (stackedAt - writtenAt) " settle=" (A_TickCount - stackedAt) (plan.Has("frameWaits") ? " no-change=" Trim(plan["frameWaits"]) : "")
    if (!stackPlaced)
      return Map("success", false, "unsafeStack", true, "reason", "z-order band placement failed")
    return this._windowFailureResult(plan)
  }

  ; A window that is not responding cannot answer a normal move. Queue the move with SWP_ASYNCWINDOWPOS: Windows applies it when the window thread runs again, and the call never waits. A window on another workspace also gets a queued move to the bottom of the z-order. The ghost copy that Windows shows while the window does not respond cannot be moved (a desktop probe on Windows 10 got error 5, access denied), so a hidden window gets a posted minimize on its ghost instead. Each window gets one attempt per new target, and no attempt counts as a failure.
  _moveHungWindows(plan) {
    results := []
    for entry in plan.Get("hungWindows", []) {
      windowHwnd := entry["hwnd"]
      if (!this._isWindow(windowHwnd))
        continue
      target := entry["geometry"]
      ghostHwnd := this._ghostWindow(windowHwnd)
      key := target["left"] "," target["top"] "," target["width"] "," target["height"] "," entry["hide"] "," ghostHwnd
      if (this._hungMoveTargets.Get(windowHwnd, "") = key)
        continue
      this._hungMoveTargets[windowHwnd] := key
      flags := WindowsSyntheticWorkspacePlacementBackend.SWP_NOZORDER | WindowsSyntheticWorkspacePlacementBackend.SWP_NOACTIVATE | WindowsSyntheticWorkspacePlacementBackend.SWP_NOOWNERZORDER | WindowsSyntheticWorkspacePlacementBackend.SWP_ASYNCWINDOWPOS
      outer := this._toOuterFrame(windowHwnd, target)
      queued := outer.Count && this._queueWindowPos(windowHwnd, 0, outer, flags)
      ; Remember a hidden frame, so emergency restore brings the window back when Haribol stops.
      if (queued)
        this._trackHiddenFrame(entry)
      ; The ghost refuses SetWindowPos and ShowWindowAsync (access denied), but it accepts a posted minimize command, like a click on its own button. Windows then minimizes the real window when it responds; the runtime restores it on return.
      ghostMinimized := false
      if (entry["hide"] && ghostHwnd && this._isWindow(ghostHwnd))
        ghostMinimized := this._minimizeGhost(ghostHwnd)
      lowered := false
      if (entry["hide"]) {
        bottomFlags := WindowsSyntheticWorkspacePlacementBackend.SWP_NOMOVE | WindowsSyntheticWorkspacePlacementBackend.SWP_NOSIZE | WindowsSyntheticWorkspacePlacementBackend.SWP_NOACTIVATE | WindowsSyntheticWorkspacePlacementBackend.SWP_NOOWNERZORDER | WindowsSyntheticWorkspacePlacementBackend.SWP_ASYNCWINDOWPOS
        lowered := this._queueWindowPos(windowHwnd, 1, Map("left", 0, "top", 0, "width", 0, "height", 0), bottomFlags)
      }
      record := entry.Get("record", 0)
      description := IsObject(record) && HasProp(record, "RuntimeRecordId") ? record.RuntimeRecordId " app=" (HasProp(record, "ExecutableName") ? record.ExecutableName : "") : "hwnd=" windowHwnd
      results.Push(description " queued=" (queued ? 1 : 0) " ghost=" (!ghostHwnd ? "none" : !entry["hide"] ? "kept" : ghostMinimized ? "minimized" : "failed") (entry["hide"] ? " bottom=" (lowered ? 1 : 0) : ""))
    }
    for windowHwnd in this._hungMoveTargets.Clone() {
      if (!this._isWindow(windowHwnd) || this._isResponsiveWindow(windowHwnd))
        this._hungMoveTargets.Delete(windowHwnd)
    }
    plan["hungMoves"] := results
  }

  ; Return the system copy that Windows shows in place of a window that does not respond, or 0. The export is old but not documented, so a missing one is not an error.
  _ghostWindow(windowHwnd) {
    try return DllCall("user32\GhostWindowFromHungWindow", "Ptr", windowHwnd, "Ptr")
    catch
      return 0
  }

  ; WM_SYSCOMMAND with SC_MINIMIZE. PostMessage does not wait for the window.
  _minimizeGhost(ghostHwnd) {
    return !!DllCall("PostMessage", "Ptr", ghostHwnd, "UInt", 0x112, "Ptr", 0xF020, "Ptr", 0)
  }

  _queueWindowPos(windowHwnd, insertAfterHwnd, geometry, flags) {
    return !!DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", insertAfterHwnd, "Int", geometry["left"], "Int", geometry["top"], "Int", geometry["width"], "Int", geometry["height"], "UInt", flags)
  }

  _recordWindowFailure(plan, windowPlan) {
    windowPlan["applyFailed"] := true
    if (!plan.Has("failedWindows"))
      plan["failedWindows"] := []
    plan["failedWindows"].Push("operation=" windowPlan.Get("applyOperation", "unknown") " " this._describePlanWindow(plan, windowPlan["hwnd"]))
  }

  ; Skipped windows are not an unsafe stack. Report them for the log; the runtime commits the rest.
  _windowFailureResult(plan) {
    failures := plan.Get("failedWindows", [])
    if (!failures.Length)
      return Map("success", true, "unsafeStack", false, "reason", "")
    reason := "window operation failed: " failures[1]
    if (failures.Length > 1)
      reason .= " (and " (failures.Length - 1) " more)"
    return Map("success", false, "unsafeStack", false, "reason", reason)
  }

  _applyResize(plan) {
    windowPlan := plan["resizeWindow"]
    if (plan.Get("backgroundFrame", false) && !this.CanApplyBackgroundFrame(plan))
      return Map("success", false, "unsafeStack", false, "reason", "the queued window is not safely covered")
    if (this._usesCovers() && !this._verifyCoverGeometry())
      return Map("success", false, "unsafeStack", true, "reason", "desktop cover geometry changed before the resize")
    if (!this._resizeWindowIsCurrent(windowPlan) || !this._rectsMatch(this._readVisibleFrame(windowPlan["hwnd"]), windowPlan["prior"]["geometry"], 0))
      return Map("success", false, "unsafeStack", false, "reason", "the window changed before applying the resize")
    ; Resize has its own identity-checked recovery. Do not retry its write through generic rollback.
    plan["resizeQueued"] := this._moveWindow(windowPlan["hwnd"], windowPlan["target"]["geometry"])
    return Map("success", plan["resizeQueued"], "unsafeStack", false, "reason", plan["resizeQueued"] ? "" : "the window refused the resize request")
  }

  CanApplyBackgroundFrame(plan) {
    windowPlan := plan["resizeWindow"]
    windowHwnd := windowPlan["hwnd"]
    ; Without covers a background move would show an inactive window on screen.
    return this._usesCovers() && windowPlan["role"] = "inactive" && this.GetForegroundHwnd() != windowHwnd
      && !this._readTopmost(windowHwnd) && this.VerifyStackPlan(plan)
  }

  UndoResize(plan, isExpectedFrame, continueCallback) {
    windowPlan := plan["resizeWindow"]
    if (!continueCallback.Call() || !this._resizeWindowIsCurrent(windowPlan))
      return false
    windowHwnd := windowPlan["hwnd"]
    prior := windowPlan["prior"]["geometry"]
    actual := this._readVisibleFrame(windowHwnd)
    if (!plan.Get("resizeQueued", false))
      return this._rectsMatch(actual, prior, 0)
    ; A queued move may still arrive later if the frame has not changed.
    if (this._rectsMatch(actual, prior, 0) || !isExpectedFrame.Call(actual) || this.GetForegroundHwnd() = windowHwnd)
      return false
    if (!this._moveWindow(windowHwnd, prior))
      return false
    startedAt := A_TickCount
    loop {
      if (!continueCallback.Call() || A_TickCount - startedAt >= 250 || !this._resizeWindowIsCurrent(windowPlan))
        return false
      frame := this._readVisibleFrame(windowHwnd)
      if (this._rectsMatch(frame, prior, 0))
        return true
      if (!this._rectsMatch(frame, actual, 0))
        return false
      Sleep(10)
    }
  }

  _resizeWindowIsCurrent(windowPlan) {
    windowHwnd := windowPlan["hwnd"]
    actualPid := 0
    threadId := DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &actualPid, "UInt")
    if (!threadId || !actualPid || actualPid != windowPlan["resizePid"])
      return false
    if (DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspacePlacementBackend.GA_ROOTOWNER, "Ptr") != windowHwnd || !DllCall("IsWindowVisible", "Ptr", windowHwnd) || (DllCall("IsZoomed", "Ptr", windowHwnd) && !windowPlan.Get("applyMaximized", false)))
      return false
    threadInfo := Buffer(8 + 6 * A_PtrSize + 16, 0)
    NumPut("UInt", threadInfo.Size, threadInfo)
    if (!DllCall("GetGUIThreadInfo", "UInt", threadId, "Ptr", threadInfo) || (NumGet(threadInfo, 4, "UInt") & WindowsSyntheticWorkspacePlacementBackend.GUI_INMOVESIZE))
      return false
    style := DllCall("GetWindowLongW", "Ptr", windowHwnd, "Int", -16, "UInt")
    return !this._isMinimized(windowHwnd) && !DllCall("IsHungAppWindow", "Ptr", windowHwnd) && (style & WindowsSyntheticWorkspacePlacementBackend.WS_THICKFRAME) != 0
  }

  CompleteTransaction(transactionId) {
    if (this._appliedByTransaction.Has(transactionId))
      this._appliedByTransaction.Delete(transactionId)
    if (this._currentTransactionId = transactionId)
      this._currentTransactionId := ""
  }

  VerifyStackPlan(plan) {
    return (!this._usesCovers() || this._verifyCoverGeometry()) && this._verifyStack(plan)
  }

  VerifyPlan(plan) {
    this.LastVerificationError := ""
    this._requirePlan(plan)
    if (this._usesCovers() && !this._verifyCoverGeometry())
      return this._verificationFailed("property=cover expected=complete-monitor-coverage actual=missing-or-changed-cover")
    if (!this._verifyWindowPlans(plan["windows"]))
      return false
    ; A geometry-only plan writes no z-order, so it does not check the bands of other windows.
    if (!plan.Get("geometryOnly", false)) {
      this._repairTransitionAfterFocusedWindow(plan)
      if (!this._verifyStack(plan))
        return this.LastVerificationError != "" ? false : this._verificationFailed("property=stack expected=workspace-bands actual=invalid-z-order")
    }
    foregroundHwnd := this.GetForegroundHwnd()
    if (plan.Get("preserveForeground", false)) {
      ; A background repair does not own focus. If the user or the overview moved focus meanwhile, keep that foreground unless it is a window of an inactive workspace.
      if (foregroundHwnd != plan.Get("priorFocusHwnd", 0) && plan.Get("backgroundRepair", false)) {
        for windowPlan in plan["windows"] {
          if (windowPlan["role"] = "inactive" && (windowPlan["hwnd"] = foregroundHwnd || windowPlan.Get("rootOwnerHwnd", 0) = foregroundHwnd))
            return this._verificationFailed("property=focus expected=active-or-shell-window actual=" this._describePlanWindow(plan, foregroundHwnd))
        }
        plan["foregroundChanged"] := "expected=" this._describePlanWindow(plan, plan.Get("priorFocusHwnd", 0)) " actual=" this._describePlanWindow(plan, foregroundHwnd)
        return true
      }
      if (foregroundHwnd != plan.Get("priorFocusHwnd", 0))
        return this._verificationFailed("property=focus expected=" this._describePlanWindow(plan, plan.Get("priorFocusHwnd", 0)) " actual=" this._describePlanWindow(plan, foregroundHwnd))
      return true
    }
    focusHwnd := plan.Get("focusHwnd", 0)
    if (focusHwnd) {
      if (foregroundHwnd != focusHwnd)
        return this._verificationFailed("property=focus expected=" this._describePlanWindow(plan, focusHwnd) " actual=" this._describePlanWindow(plan, foregroundHwnd))
      return true
    }
    for inactiveHwnd in plan.Get("inactiveHwnds", []) {
      if (foregroundHwnd = inactiveHwnd)
        return this._verificationFailed("property=focus expected=active-or-shell-window actual=" this._describePlanWindow(plan, foregroundHwnd))
    }
    return true
  }

  ; Finish a placement and check it once for the log. When the focus request is still in progress, wait at most FocusSettleMs for it, then raise the shell band. The result never blocks a commit.
  FinishPlan(plan) {
    this.LastVerificationError := ""
    this.SettleFocus(plan)
    verified := this.VerifyPlan(plan)
    if (verified && plan.Get("shellRaiseFailed", false))
      verified := this._verificationFailed("property=stack expected=shell-above-active actual=local-raise-failed")
    return verified
  }

  ; Wait for a focus request that is still in progress, then raise the shell band. The runtime calls it before it shows the desktop, so the check of all windows does not hold the desktop back.
  SettleFocus(plan) {
    if (!plan.Get("pendingFocusShellRaise", false))
      return
    startedAt := A_TickCount
    passed := false
    while (this.GetForegroundHwnd() != plan["focusHwnd"] && A_TickCount - startedAt < WindowsSyntheticWorkspacePlacementBackend.FocusSettleMs) {
      if (!passed && A_TickCount - startedAt >= 40) {
        passed := true
        this._passForeground(plan)
      } else
        Sleep(10)
    }
    if (!this._raiseShellAfterFocus(plan))
      plan["shellRaiseFailed"] := true
    plan["pendingFocusShellRaise"] := false
  }

  _verificationFailed(reason) {
    this.LastVerificationError := reason
    return false
  }

  _describePlanWindow(plan, windowHwnd) {
    for windowPlan in plan["windows"] {
      if (windowPlan["hwnd"] != windowHwnd)
        continue
      description := windowPlan.Get("runtimeRecordId", "unknown-window")
      record := windowPlan.Get("record", 0)
      if (IsObject(record)) {
        for label, propertyName in Map("class", "Classification", "app", "ExecutableName", "windowClass", "WindowClass") {
          if (HasProp(record, propertyName))
            description .= " " label "=" record.%propertyName%
        }
      }
      return description
    }
    return windowHwnd ? "outside-plan" : "no-window"
  }

  _describeVerificationRect(rect) {
    return "[x=" rect.Get("left", "?") " y=" rect.Get("top", "?") " w=" rect.Get("width", "?") " h=" rect.Get("height", "?") "]"
  }

  RollbackPlan(plan) {
    this._requirePlan(plan)
    restoreFocusFirst := plan.Get("draftSizeQueued", false)
    rollbackSucceeded := !restoreFocusFirst || this._rollbackPlanFocus(plan)
    transactionId := plan.Get("transactionId", "")
    appliedWindows := this._appliedByTransaction.Get(transactionId, Map())
    confirmed := plan.Get("preserveForeground", false) || !plan.Get("focusHwnd", 0) || this.GetForegroundHwnd() = plan["focusHwnd"]
    for windowHwnd, appliedState in appliedWindows {
      if (!this._matchesRollbackState(windowHwnd, appliedState, "expected"))
        confirmed := false
    }
    startedAt := A_TickCount
    for windowHwnd, appliedState in appliedWindows {
      if (!this._rollbackAppliedWindow(windowHwnd, appliedState, startedAt))
        rollbackSucceeded := false
    }
    if (!restoreFocusFirst)
      rollbackSucceeded := this._rollbackPlanFocus(plan) && rollbackSucceeded
    this.RemoveAllCovers()
    if (rollbackSucceeded && confirmed) {
      for windowHwnd, appliedState in appliedWindows {
        if (!this._matchesRollbackState(windowHwnd, appliedState, "prior"))
          confirmed := false
      }
    } else confirmed := false
    plan["rollbackConfirmed"] := confirmed
    this.CompleteTransaction(transactionId)
    return rollbackSucceeded
  }

  _rollbackPlanFocus(plan) {
    expectedFocusHwnd := plan.Get("focusHwnd", 0)
    priorFocusHwnd := plan.Get("priorFocusHwnd", 0)
    if (expectedFocusHwnd && this.GetForegroundHwnd() = expectedFocusHwnd && priorFocusHwnd && this._isWindow(priorFocusHwnd))
      return this._requestFocus(priorFocusHwnd) && this.GetForegroundHwnd() = priorFocusHwnd
    return true
  }

  _matchesRollbackState(windowHwnd, appliedState, stateName) {
    expectedPid := appliedState.Get("pid", 0)
    if (!expectedPid || !this._isWindow(windowHwnd) || this._readWindowPid(windowHwnd) != expectedPid || !this._isResponsiveWindow(windowHwnd))
      return false
    for propertyName, expected in appliedState[stateName] {
      switch propertyName {
        case "geometry":
          if (!this._rectsMatch(this._readVisibleFrame(windowHwnd), expected, 0))
            return false
        case "minimized":
          if (this._isMinimized(windowHwnd) != expected)
            return false
        case "maximized":
          if (this._isMaximized(windowHwnd) != expected)
            return false
        case "topmost":
          if (this._readTopmost(windowHwnd) != expected)
            return false
        default:
          return false
      }
    }
    return true
  }

  ; True only for a reload of Haribol (see WorkspaceRuntime.KeepHiddenWindowsOnStop): close leaves the hidden windows outside the monitors.
  KeepHiddenOnClose := false

  EmergencyRestore(records) {
    this.RemoveAllCovers()
    restoreSucceeded := true
    recordsByHwnd := Map()
    for record in records
      recordsByHwnd[record.Hwnd] := record
    if (!this.KeepHiddenOnClose)
      restoreSucceeded := this._restoreHiddenFrames(recordsByHwnd)
    this._hiddenByHwnd := Map()
    for windowHwnd, originalTopmost in this._temporaryTopmostByHwnd {
      cleanupTopmost := recordsByHwnd.Has(windowHwnd) ? !!recordsByHwnd[windowHwnd].State.Desired.Get("topmost", originalTopmost) : originalTopmost
      if (this._isWindow(windowHwnd) && this._readTopmost(windowHwnd) != cleanupTopmost)
        restoreSucceeded := this._setTopmost(windowHwnd, cleanupTopmost) && restoreSucceeded
    }
    for windowHwnd, savedState in this._temporaryMinimizedByHwnd {
      if (!this._isWindow(windowHwnd))
        continue
      cleanupMinimized := recordsByHwnd.Has(windowHwnd) ? !!recordsByHwnd[windowHwnd].State.Desired.Get("minimized", savedState["minimized"]) : savedState["minimized"]
      if (cleanupMinimized != this._isMinimized(windowHwnd))
        restoreSucceeded := this._setMinimized(windowHwnd, cleanupMinimized, 0) && restoreSucceeded
    }
    this._temporaryTopmostByHwnd := Map()
    this._temporaryMinimizedByHwnd := Map()
    this.RepairRecoveredUnsupported(records)
    this._stopAllOffscreenHelpers()
    this._appliedByTransaction := Map()
    this._currentTransactionId := ""
    return restoreSucceeded
  }

  ; Move every window that this backend hid outside the desktop back to its visible frame. Prefer the current desired frame of a live record.
  _restoreHiddenFrames(recordsByHwnd) {
    restoreSucceeded := true
    for windowHwnd, hiddenState in this._hiddenByHwnd {
      expectedPid := hiddenState["pid"]
      if (!this._isWindow(windowHwnd) || (expectedPid && this._readWindowPid(windowHwnd) != expectedPid) || this._isMinimized(windowHwnd))
        continue
      if (!this._isRectOutsideVirtualDesktop(this._readVisibleFrame(windowHwnd)))
        continue
      frame := hiddenState["frame"]
      if (recordsByHwnd.Has(windowHwnd)) {
        desiredFrame := recordsByHwnd[windowHwnd].State.Desired.Get("geometry", 0)
        if (desiredFrame is Map && desiredFrame.Count && !this._isRectOutsideVirtualDesktop(desiredFrame))
          frame := desiredFrame
      }
      if (DllCall("IsHungAppWindow", "Ptr", windowHwnd) || !this._moveWindow(windowHwnd, this._readOnScreenFrame(frame)))
        restoreSucceeded := false
    }
    return restoreSucceeded
  }

  ; Use a frame inside the virtual desktop. Otherwise center the window in the primary monitor work area and keep its size when it fits.
  _readOnScreenFrame(frame) {
    if (frame is Map && frame.Get("width", 0) > 0 && frame.Get("height", 0) > 0 && !this._isRectOutsideVirtualDesktop(frame))
      return frame.Clone()
    MonitorGetWorkArea(MonitorGetPrimary(), &workLeft, &workTop, &workRight, &workBottom)
    width := Min(workRight - workLeft, frame is Map ? Max(160, frame.Get("width", 800)) : 800)
    height := Min(workBottom - workTop, frame is Map ? Max(64, frame.Get("height", 600)) : 600)
    return Map("left", workLeft + (workRight - workLeft - width) // 2, "top", workTop + (workBottom - workTop - height) // 2, "width", width, "height", height)
  }

  ; Startup recovery after a crash. Each request is a Map with hwnd, pid and frame. Move only a visible, responsive window with the same PID that is fully outside the virtual desktop. Return the moved HWNDs.
  ReturnWindowsOnScreen(requests) {
    movedHwnds := []
    for request in requests {
      windowHwnd := request["hwnd"]
      if (this._getOverviewFocusPid(windowHwnd) != request["pid"] || !this._isRectOutsideVirtualDesktop(this._readVisibleFrame(windowHwnd)))
        continue
      frame := this._readOnScreenFrame(request["frame"])
      if (!this._moveWindow(windowHwnd, frame))
        continue
      deadline := A_TickCount + 150
      while (A_TickCount < deadline && this._isRectOutsideVirtualDesktop(this._readVisibleFrame(windowHwnd)))
        Sleep(10)
      movedHwnds.Push(windowHwnd)
    }
    return movedHwnds
  }

  _readWindowPid(windowHwnd) {
    actualPid := 0
    return DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &actualPid, "UInt") ? actualPid : 0
  }

  RepairRecoveredUnsupported(records) {
    if (!this._offscreenByHwnd.Count)
      return []
    responsiveHwnds := Map()
    repairedHwnds := []
    for record in records {
      if (!this._offscreenByHwnd.Has(record.Hwnd))
        continue
      if (record.Classification = "unsupported") {
        offscreenState := this._offscreenByHwnd[record.Hwnd]
        diagnosticText := offscreenState.Get("helperPid", 0) ? "offscreen helper attempt is running; covers remain in place" : offscreenState.Get("moved", false) ? "window moved outside the virtual desktop while unsupported" : "offscreen move was unavailable or rejected; covers remain in place"
        this._setUnsupportedDiagnostic(record, diagnosticText)
      } else if (record.Classification != "unsupported" && record.Responsive && !DllCall("IsHungAppWindow", "Ptr", record.Hwnd))
        responsiveHwnds[record.Hwnd] := true
    }
    offscreenHwnds := []
    for windowHwnd, offscreenState in this._offscreenByHwnd
      offscreenHwnds.Push(windowHwnd)
    for windowHwnd in offscreenHwnds {
      offscreenState := this._offscreenByHwnd[windowHwnd]
      if (!this._isWindow(windowHwnd)) {
        this._cancelOffscreenHelper(offscreenState)
        this._offscreenByHwnd.Delete(windowHwnd)
        continue
      }
      if (!responsiveHwnds.Has(windowHwnd))
        continue
      if (offscreenState.Get("helperPid", 0))
        this._finishOffscreenAttempt(windowHwnd)
      if (this._moveOuterWindow(windowHwnd, offscreenState["geometry"])) {
        this._offscreenByHwnd.Delete(windowHwnd)
        repairedHwnds.Push(windowHwnd)
      }
    }
    return repairedHwnds
  }

  IsInternalWindow(windowHwnd) {
    for monitorNumber, coverRecord in this._coversByMonitor {
      if (coverRecord["hwnd"] = windowHwnd)
        return true
    }
    return false
  }

  ; True while the user holds a mouse button, for example during a drag of a window.
  IsPointerButtonDown() => GetKeyState("LButton", "P") || GetKeyState("RButton", "P")

  GetForegroundHwnd() {
    return DllCall("GetForegroundWindow", "Ptr")
  }

  TryRestoreOverviewFocus(windowHwnd, expectedPid, expectedForegroundHwnd) {
    if (!this._isStarted || !windowHwnd || !expectedPid || this._getOverviewFocusPid(windowHwnd) != expectedPid)
      return false
    foregroundHwnd := this.GetForegroundHwnd()
    if (foregroundHwnd = windowHwnd)
      return true
    if (foregroundHwnd != expectedForegroundHwnd || !this._setForegroundWindow(windowHwnd))
      return false
    this._repairTransitionForFocus(windowHwnd, expectedPid)
    return true
  }

  _getOverviewFocusPid(windowHwnd) {
    if (!this._isWindow(windowHwnd) || !DllCall("IsWindowVisible", "Ptr", windowHwnd) || this._isMinimized(windowHwnd) || DllCall("IsHungAppWindow", "Ptr", windowHwnd))
      return 0
    cloaked := 0
    try {
      ; Not WindowInfo.IsCloaked: a failed read must refuse the focus, and not count as a window that is not cloaked.
      if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", windowHwnd, "UInt", WindowsSyntheticWorkspacePlacementBackend.DWMWA_CLOAKED, "UInt*", &cloaked, "UInt", 4, "Int") != 0 || cloaked)
        return 0
      actualPid := 0
      return DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &actualPid, "UInt") ? actualPid : 0
    }
    return 0
  }

  SetCoverColor(color) {
    if (this._coverColor = color)
      return
    this._coverColor := color
    for monitorNumber, coverRecord in this._coversByMonitor
      try coverRecord["gui"].BackColor := color
  }

  RemoveAllCovers() {
    for monitorNumber, coverRecord in this._coversByMonitor {
      try coverRecord["gui"].Destroy()
    }
    this._coversByMonitor := Map()
  }

  Close() {
    hadResources := this._isStarted || this._coversByMonitor.Count || this._temporaryTopmostByHwnd.Count || this._temporaryMinimizedByHwnd.Count || this._offscreenByHwnd.Count || this._hiddenByHwnd.Count
    try this.EmergencyRestore([])
    this._offscreenByHwnd := Map()
    if (this._messageCallbackRegistered) {
      try OnMessage(WindowsSyntheticWorkspacePlacementBackend.WM_MOUSEACTIVATE, this._mouseActivateCallback, 0)
      this._messageCallbackRegistered := false
    }
    this._isStarted := false
    return !!hadResources
  }

  __Delete() {
    try this.Close()
  }

  _ensureCovers() {
    coverAreas := this._readCoverAreas()
    if (this._coversByMonitor.Count = coverAreas.Length && this._verifyCoverGeometry())
      return true
    this.RemoveAllCovers()
    try {
      for monitorNumber, coverArea in coverAreas {
        workLeft := coverArea["left"]
        workTop := coverArea["top"]
        workRight := workLeft + coverArea["width"]
        workBottom := workTop + coverArea["height"]
        coverGui := Gui("+ToolWindow -Caption +E0x08000000", "Haribol synthetic workspace cover")
        coverGui.BackColor := this._coverColor
        coverGui.Show("NA x" workLeft " y" workTop " w" (workRight - workLeft) " h" (workBottom - workTop))
        this._coversByMonitor[monitorNumber] := Map("gui", coverGui, "hwnd", coverGui.Hwnd, "left", workLeft, "top", workTop, "width", workRight - workLeft, "height", workBottom - workTop)
      }
    } catch {
      this.RemoveAllCovers()
      return false
    }
    return this._coversByMonitor.Count = coverAreas.Length
  }

  _readCoverAreas() {
    coverAreas := []
    for monitor in WindowInfo.Monitors()
      coverAreas.Push(Map("left", monitor.workArea.left, "top", monitor.workArea.top, "width", monitor.workArea.right - monitor.workArea.left, "height", monitor.workArea.bottom - monitor.workArea.top))
    return coverAreas
  }

  _verifyCoverGeometry() {
    coverAreas := this._readCoverAreas()
    if (this._coversByMonitor.Count != coverAreas.Length)
      return false
    for monitorNumber, coverRecord in this._coversByMonitor {
      if (!this._rectsMatch(coverRecord, coverAreas[monitorNumber]))
        return false
      windowHwnd := coverRecord["hwnd"]
      if (!this._isWindow(windowHwnd) || !DllCall("IsWindowVisible", "Ptr", windowHwnd))
        return false
      try WinGetPos(&actualLeft, &actualTop, &actualWidth, &actualHeight, "ahk_id " windowHwnd)
      catch
        return false
      if (Abs(actualLeft - coverRecord["left"]) > 2 || Abs(actualTop - coverRecord["top"]) > 2 || Abs(actualWidth - coverRecord["width"]) > 2 || Abs(actualHeight - coverRecord["height"]) > 2)
        return false
    }
    return true
  }

  _applyWindowPlan(windowPlan) {
    windowHwnd := windowPlan["hwnd"]
    if (windowPlan.Get("role", "") = "ignored" || windowPlan.Get("role", "") = "shell" || windowPlan["classification"] = "unsupported")
      return true
    windowPlan["applyOperation"] := "check-window"
    if (!this._isWindow(windowHwnd))
      return false
    if (DllCall("IsHungAppWindow", "Ptr", windowHwnd))
      return false
    targetState := windowPlan["target"]
    if (windowPlan.Get("applyMaximized", false)) {
      windowPlan["applyOperation"] := "restore-maximized"
      if (!this._resizeWindowIsCurrent(windowPlan) || !this._rectsMatch(this._readVisibleFrame(windowHwnd), windowPlan["current"]["geometry"], 0) || !this._setMaximized(windowHwnd, targetState["maximized"]))
        return false
      windowPlan["draftSizeQueued"] := true
      this._recordApplied(windowHwnd, "maximized", windowPlan["prior"].Get("maximized", false), targetState["maximized"])
      deadline := A_TickCount + 150
      while (this._isMaximized(windowHwnd) != targetState["maximized"] && A_TickCount < deadline)
        Sleep(5)
      if (this._isMaximized(windowHwnd) != targetState["maximized"] || !this._resizeWindowIsCurrent(windowPlan))
        return false
      restoredFrame := this._readVisibleFrame(windowHwnd)
      if (!restoredFrame.Count)
        return false
      if (windowPlan.Has("nativeRestorePosition")) {
        if (!this._rectsMatch(this._readWindowRect(windowHwnd), targetState["geometry"], 0))
          return false
        targetState["geometry"] := restoredFrame
        windowPlan["nativeRestorePosition"].Target := restoredFrame
        windowPlan["applyGeometry"] := false
      }
    }
    if (windowPlan.Get("applyGeometry", false) && !windowPlan.Get("frameApplied", false)) {
      windowPlan["applyOperation"] := "set-frame"
      ; Never write a normal restore rectangle while Windows owns the maximized frame.
      if (windowPlan["current"].Get("maximized", false) && !windowPlan.Get("applyMaximized", false))
        return false
      draftResize := windowPlan.Get("draftResize", false)
      expectedBeforeResize := IsSet(restoredFrame) ? restoredFrame : windowPlan["current"]["geometry"]
      if (draftResize && (!this._resizeWindowIsCurrent(windowPlan) || !this._rectsMatch(this._readVisibleFrame(windowHwnd), expectedBeforeResize, 0)))
        return false
      if (!this._moveWindow(windowHwnd, targetState["geometry"]))
        return false
      if (draftResize)
        windowPlan["draftSizeQueued"] := true
      undoWindow := windowPlan
      if (IsSet(restoredFrame)) {
        undoWindow := windowPlan.Clone()
        undoWindow["prior"] := windowPlan["prior"].Clone()
        undoWindow["prior"]["geometry"] := restoredFrame
      }
      this._recordApplied(windowHwnd, "geometry", undoWindow["prior"]["geometry"], targetState["geometry"], draftResize ? undoWindow : 0)
    }
    if (windowPlan.Get("applyTopmost", false)) {
      windowPlan["applyOperation"] := "set-topmost"
      if (!this._temporaryTopmostByHwnd.Has(windowHwnd))
        this._temporaryTopmostByHwnd[windowHwnd] := windowPlan["prior"]["topmost"]
      if (!this._setTopmost(windowHwnd, targetState["topmost"]))
        return false
      this._recordApplied(windowHwnd, "topmost", windowPlan["prior"]["topmost"], targetState["topmost"])
    }
    if (windowPlan.Get("applyMinimized", false)) {
      windowPlan["applyOperation"] := "set-minimized"
      if (!this._temporaryMinimizedByHwnd.Has(windowHwnd))
        this._temporaryMinimizedByHwnd[windowHwnd] := Map("minimized", windowPlan["prior"]["minimized"], "geometry", windowPlan["prior"]["geometry"])
      restoreGeometry := targetState.Get("maximized", false) ? 0 : targetState["geometry"]
      if (!this._setMinimized(windowHwnd, targetState["minimized"], restoreGeometry))
        return false
      this._recordApplied(windowHwnd, "minimized", windowPlan["prior"]["minimized"], targetState["minimized"])
    }
    return true
  }

  ; Remember the visible frame of each window that this plan hides outside the desktop, before any write. Emergency restore uses it.
  _trackHiddenFrame(windowPlan) {
    windowHwnd := windowPlan["hwnd"]
    if (windowPlan.Get("hideOffscreen", false)) {
      record := windowPlan.Get("record", 0)
      this._hiddenByHwnd[windowHwnd] := Map("pid", IsObject(record) && HasProp(record, "Pid") ? record.Pid : 0, "frame", windowPlan["visibleFrame"].Clone())
    } else if (windowPlan.Get("applyGeometry", false) && this._hiddenByHwnd.Has(windowHwnd))
      this._hiddenByHwnd.Delete(windowHwnd)
  }

  _isBatchedFrame(windowPlan) {
    role := windowPlan.Get("role", "")
    return windowPlan.Get("applyGeometry", false) && role != "ignored" && role != "shell" && windowPlan["classification"] != "unsupported"
      && !windowPlan.Get("applyMaximized", false) && !windowPlan.Get("draftResize", false)
  }

  ; Queue all simple frame changes of the plan. Returns the window plans that were skipped or failed; a window that does not respond never holds the others.
  _applyBatchedFrames(plan) {
    entries := []
    failed := []
    for windowPlan in plan["windows"] {
      if (!this._isBatchedFrame(windowPlan))
        continue
      windowPlan["applyOperation"] := "set-frame"
      windowHwnd := windowPlan["hwnd"]
      ; Never write a normal restore rectangle while Windows owns the maximized frame.
      if (!this._isWindow(windowHwnd) || !this._isResponsiveWindow(windowHwnd) || windowPlan["current"].Get("maximized", false)) {
        failed.Push(windowPlan)
        continue
      }
      outerFrame := this._toOuterFrame(windowHwnd, windowPlan["target"]["geometry"])
      if (!outerFrame.Count) {
        failed.Push(windowPlan)
        continue
      }
      entries.Push(Map("plan", windowPlan, "frame", outerFrame))
    }
    if (!entries.Length)
      return failed
    ; Record the undo journal before the write, so rollback also covers a partial batch.
    for entry in entries {
      windowPlan := entry["plan"]
      this._recordApplied(windowPlan["hwnd"], "geometry", windowPlan["prior"]["geometry"], windowPlan["target"]["geometry"])
    }
    for failedEntry in this._writeQueuedFrames(entries)
      failed.Push(failedEntry["plan"])
    for entry in entries {
      if (!entry["plan"].Get("applyFailed", false) && !entry.Get("failed", false))
        entry["plan"]["frameApplied"] := true
    }
    return failed
  }

  ; Queue the outer frames with SWP_ASYNCWINDOWPOS. Return the entries that failed.
  ; A DeferWindowPos batch sent each move to its window and waited for the answer before the next one, so the slow windows (browsers, editors) added up to 0.2 to 0.5 s. Queued moves run at the same time in all programs: eight windows of 30 ms each took 40 ms instead of 250 ms. _waitForFrames waits for the result.
  _writeQueuedFrames(entries) {
    failed := []
    for entry in entries {
      before := this._readWindowRect(entry["plan"]["hwnd"])
      if (!this._moveOuterWindow(entry["plan"]["hwnd"], entry["frame"])) {
        entry["failed"] := true
        failed.Push(entry)
        continue
      }
      if (before.Count && !this._rectsMatch(before, entry["frame"], 0)) {
        queued := {Before: before, Target: entry["frame"], Key: this._frameRequestKey(before, entry["frame"])}
        ; The window refused exactly this change the last time, for example a size below its minimum. The request is sent again, but nothing waits for it.
        if (this._refusedFrames.Get(entry["plan"]["hwnd"], "") != queued.Key)
          entry["plan"]["queuedFrame"] := queued
      }
    }
    return failed
  }

  _frameRequestKey(before, target) {
    key := ""
    for rect in [before, target]
      key .= rect["left"] "," rect["top"] "," rect["width"] "," rect["height"] ";"
    return key
  }

  ; Wait until each queued move took effect. A window can choose another size than the plan asks, so any change of its rectangle counts. A window that stays in its place can refuse the size without any change; it gets a short wait only.
  _waitForFrames(plan) {
    waiting := []
    for windowPlan in plan["windows"] {
      if (windowPlan.Has("queuedFrame"))
        waiting.Push(windowPlan)
    }
    startedAt := A_TickCount
    while (waiting.Length) {
      elapsed := A_TickCount - startedAt
      remaining := []
      for windowPlan in waiting {
        queued := windowPlan["queuedFrame"]
        current := this._readWindowRect(windowPlan["hwnd"])
        if (!current.Count || !this._rectsMatch(current, queued.Before, 0))
          continue
        samePlace := queued.Before["left"] = queued.Target["left"] && queued.Before["top"] = queued.Target["top"]
        if (elapsed >= (samePlace ? WindowsSyntheticWorkspacePlacementBackend.RefusedSizeSettleMs : WindowsSyntheticWorkspacePlacementBackend.FrameSettleMs) || !this._isResponsiveWindow(windowPlan["hwnd"])) {
          ; Only a size can be refused for good. A window that did not move yet can still move.
          if (samePlace && elapsed >= WindowsSyntheticWorkspacePlacementBackend.RefusedSizeSettleMs && this._isResponsiveWindow(windowPlan["hwnd"]))
            this._refusedFrames[windowPlan["hwnd"]] := queued.Key
          ; Name the window in the log: it used up the whole wait.
          waitedRecord := windowPlan.Get("record", 0)
          plan["frameWaits"] := plan.Get("frameWaits", "") " " (IsObject(waitedRecord) && HasProp(waitedRecord, "ExecutableName") ? waitedRecord.ExecutableName : "window") (samePlace ? ":size" : ":move")
          continue
        }
        remaining.Push(windowPlan)
      }
      waiting := remaining
      if (waiting.Length)
        Sleep(5)
    }
  }

  _verifyWindowPlans(windowPlans) {
    for windowPlan in windowPlans {
      if (windowPlan["classification"] = "unsupported" || windowPlan.Get("role", "") = "ignored" || windowPlan.Get("role", "") = "shell")
        continue
      windowHwnd := windowPlan["hwnd"]
      if (!this._isWindow(windowHwnd))
        return this._verificationFailed("property=exists runtime=" windowPlan.Get("runtimeRecordId", "unknown-window") " expected=live-window actual=missing-window")
      targetState := windowPlan["target"]
      actualTopmost := this._readTopmost(windowHwnd)
      if (actualTopmost != targetState["topmost"])
        return this._verificationFailed("property=topmost runtime=" windowPlan.Get("runtimeRecordId", "unknown-window") " expected=" targetState["topmost"] " actual=" actualTopmost)
      actualMinimized := this._isMinimized(windowHwnd)
      if (actualMinimized != targetState["minimized"])
        return this._verificationFailed("property=minimized runtime=" windowPlan.Get("runtimeRecordId", "unknown-window") " expected=" targetState["minimized"] " actual=" actualMinimized)
      ; A maximized window that was hidden by minimize returns to the maximized frame that Windows keeps. Check the state, not a frame.
      restoresMaximized := windowPlan.Get("restoreHiddenMaximized", false)
      if ((windowPlan.Get("applyMaximized", false) || restoresMaximized) && this._isMaximized(windowHwnd) != targetState["maximized"])
        return this._verificationFailed("property=maximized runtime=" windowPlan.Get("runtimeRecordId", "unknown-window") " expected=" targetState["maximized"])
      record := windowPlan.Get("record", 0)
      verifyGeometry := !restoresMaximized && !(IsObject(record) && HasProp(record, "OwnerDecoration") && record.OwnerDecoration) && (windowPlan.Get("applyGeometry", false) || (windowPlan.Get("role", "") = "active" && !targetState["minimized"]))
      if (verifyGeometry) {
        actualGeometry := this._readVisibleFrame(windowHwnd)
        ; A frame saved before WindowFrameReader can be the outer rectangle of the window (an off-screen window had no border in the DWM frame). The window then has exactly that outer rectangle: accept it, do not fail the switch.
        if (!this._rectsMatch(actualGeometry, targetState["geometry"], windowPlan.Has("resizePid") || windowPlan.Get("draftFrame", false) ? 0 : 2)
          && !(!windowPlan.Has("resizePid") && !windowPlan.Get("draftFrame", false) && this._rectsMatch(this._readWindowRect(windowHwnd), targetState["geometry"], 0)))
          return this._verificationFailed("property=geometry runtime=" windowPlan.Get("runtimeRecordId", "unknown-window") " expected=" this._describeVerificationRect(targetState["geometry"]) " actual=" this._describeVerificationRect(actualGeometry))
      }
    }
    return true
  }

  _recordApplied(windowHwnd, propertyName, priorValue, expectedValue, draftResize:=0) {
    transactionId := this._currentTransactionId
    if (!this._appliedByTransaction.Has(transactionId))
      this._appliedByTransaction[transactionId] := Map()
    appliedWindows := this._appliedByTransaction[transactionId]
    if (!appliedWindows.Has(windowHwnd))
      appliedWindows[windowHwnd] := Map("prior", Map(), "expected", Map(), "pid", this._readWindowPid(windowHwnd))
    appliedState := appliedWindows[windowHwnd]
    if (!appliedState["prior"].Has(propertyName))
      appliedState["prior"][propertyName] := priorValue
    appliedState["expected"][propertyName] := expectedValue
    if (IsObject(draftResize))
      appliedState["draftResize"] := draftResize
  }

  _rollbackAppliedWindow(windowHwnd, appliedState, startedAt:=0) {
    if (!this._isWindow(windowHwnd))
      return true
    expectedPid := appliedState.Get("pid", 0)
    if (expectedPid && this._readWindowPid(windowHwnd) != expectedPid)
      return false
    priorState := appliedState["prior"]
    expectedState := appliedState["expected"]
    resizeWindow := appliedState.Get("draftResize", 0)
    if (IsObject(resizeWindow) ? !this._resizeWindowIsCurrent(resizeWindow) : DllCall("IsHungAppWindow", "Ptr", windowHwnd))
      return false
    restored := true
    if (expectedState.Has("minimized") && this._isMinimized(windowHwnd) = expectedState["minimized"])
      restored := this._setMinimized(windowHwnd, priorState["minimized"], priorState.Get("geometry", Map())) && restored
    if (IsObject(resizeWindow)) {
      resizePlan := Map("resizeWindow", resizeWindow, "resizeQueued", true)
      expectedGeometry := expectedState["geometry"]
      restored := this.UndoResize(resizePlan, (frame) => this._rectsMatch(frame, expectedGeometry, 0), () => A_TickCount - startedAt < 250) && restored
    } else if (expectedState.Has("geometry") && this._rectsMatch(this._readVisibleFrame(windowHwnd), expectedState["geometry"]))
      restored := this._moveWindow(windowHwnd, priorState["geometry"]) && restored
    if (expectedState.Has("topmost") && this._readTopmost(windowHwnd) = expectedState["topmost"])
      restored := this._setTopmost(windowHwnd, priorState["topmost"]) && restored
    if (restored && expectedState.Has("maximized") && this._isMaximized(windowHwnd) = expectedState["maximized"])
      restored := this._setMaximized(windowHwnd, priorState["maximized"])
    return restored
  }

  _applyStack(plan) {
    transitionAnchor := this._readTransitionAnchor()
    if (transitionAnchor < 0) {
      ; Another window is above the transition cover. The cover only hides the window moves, so the placement goes on without it. One stack repair runs later.
      transitionAnchor := 0
      plan["unsafeStack"] := true
    }
    shellHwnds := []
    this._appendVisibleHwnds(shellHwnds, plan.Get("shellHwnds", []))
    for shellHwnd in shellHwnds {
      priorTopmost := this._readTopmost(shellHwnd)
      if (!this._temporaryTopmostByHwnd.Has(shellHwnd))
        this._temporaryTopmostByHwnd[shellHwnd] := priorTopmost
      if (!priorTopmost) {
        if (!this._setTopmost(shellHwnd, true))
          return false
        this._recordApplied(shellHwnd, "topmost", priorTopmost, true)
      }
    }
    ; Without covers, hidden windows are outside the desktop. Their z-order does not matter, so only the shell and special topmost bands move.
    if (this._usesCovers()) {
      activeHwnds := []
      inactiveHwnds := []
      this._appendGroups(activeHwnds, plan.Get("activeGroups", []))
      this._appendGroups(inactiveHwnds, plan.Get("inactiveGroups", []))
      coverAnchor := this._coversByMonitor.Count ? this._prepareCoverBand(activeHwnds) : 0
      if (this._coversByMonitor.Count && !coverAnchor)
        return false
      ; Foreign queues can finish in any order. Never use another foreign window as the boundary.
      if (!this._placeBandBottomUp(activeHwnds, WindowsSyntheticWorkspacePlacementBackend.HWND_TOP) || (inactiveHwnds.Length && (!coverAnchor || !this._placeBandBottomUp(inactiveHwnds, coverAnchor))))
        return false
    }
    if (!this._raiseShellBand(shellHwnds, transitionAnchor))
      return false
    ; A late foreign request must keep its final position below the shell.
    specialAnchor := shellHwnds.Length ? shellHwnds[shellHwnds.Length] : (transitionAnchor > 0 ? transitionAnchor : WindowsSyntheticWorkspacePlacementBackend.HWND_TOPMOST)
    if (shellHwnds.Length && (!this._isWindow(specialAnchor) || !this._readTopmost(specialAnchor)))
      return false
    specialHwnds := []
    this._appendGroups(specialHwnds, plan.Get("specialTopmostGroups", []))
    return this._placeBandBottomUp(specialHwnds, specialAnchor)
  }

  _prepareCoverBand(activeHwnds) {
    coverHwnds := []
    for monitorNumber, coverRecord in this._coversByMonitor
      coverHwnds.Push(coverRecord["hwnd"])
    if (coverHwnds.Length = 1 && !activeHwnds.Length)
      return coverHwnds[1]
    ranksByHwnd := this._readStackRanks()
    highestRank := 0
    lowestRank := 0
    lowestHwnd := 0
    for coverHwnd in coverHwnds {
      rank := ranksByHwnd.Get(coverHwnd, 0)
      if (!rank)
        return 0
      if (!highestRank || rank < highestRank)
        highestRank := rank
      if (rank > lowestRank) {
        lowestRank := rank
        lowestHwnd := coverHwnd
      }
    }
    lowestActiveRank := 0
    lowestActiveHwnd := 0
    for windowHwnd in activeHwnds {
      rank := ranksByHwnd.Get(windowHwnd, 0)
      if (rank > lowestActiveRank) {
        lowestActiveRank := rank
        lowestActiveHwnd := windowHwnd
      }
    }
    if (lowestRank - highestRank + 1 = coverHwnds.Length && lowestActiveRank < highestRank)
      return lowestHwnd
    anchorHwnd := WindowsSyntheticWorkspacePlacementBackend.HWND_TOP
    if (lowestActiveHwnd) {
      if (!this._isWindow(lowestActiveHwnd))
        return 0
      if (!this._readTopmost(lowestActiveHwnd))
        anchorHwnd := lowestActiveHwnd
      else if (lowestActiveRank >= highestRank)
        return 0
    }
    ; Move the local covers first. A foreign raise may be accepted but never take effect.
    return this._placeBandBottomUp(coverHwnds, anchorHwnd) ? coverHwnds[coverHwnds.Length] : 0
  }

  _placeBandBottomUp(windowHwnds, anchorHwnd) {
    idx := windowHwnds.Length
    while (idx >= 1) {
      if (!this._setStackPosition(windowHwnds[idx], anchorHwnd))
        return false
      idx -= 1
    }
    return true
  }

  _readTransitionAnchor() {
    if (!IsObject(this.ReadTransitionAnchor))
      return 0
    try {
      anchor := this.ReadTransitionAnchor.Call()
      return Type(anchor) = "Integer" && (anchor = 0 || (anchor > 0 && this._isWindow(anchor) && this._readTopmost(anchor))) ? anchor : -1
    } catch Any {
      return -1
    }
  }

  _raiseShellBand(shellHwnds, transitionAnchor?) {
    anchor := transitionAnchor ?? this._readTransitionAnchor()
    return this._placeBandBottomUp(shellHwnds, anchor > 0 ? anchor : WindowsSyntheticWorkspacePlacementBackend.HWND_TOPMOST)
  }

  _readStackRanks() => WindowsSyntheticWorkspaceWindowList.ReadRanks()

  _verifyStack(plan) {
    transitionAnchor := this._readTransitionAnchor()
    ranksByHwnd := this._readStackRanks()
    if (transitionAnchor < 0 || (transitionAnchor && !ranksByHwnd.Has(transitionAnchor)))
      return this._verificationFailed("property=stack expected=visible-transition-cover actual=missing-cover" (IsObject(this.DescribeTransitionBlocker) ? " blocker=" this.DescribeTransitionBlocker.Call() : ""))
    usesCovers := this._usesCovers()
    coverRanks := []
    for monitorNumber, coverRecord in this._coversByMonitor {
      if (!ranksByHwnd.Has(coverRecord["hwnd"]))
        return this._verificationFailed("property=stack monitor=" monitorNumber " expected=visible-cover actual=missing-cover")
      if (this._readTopmost(coverRecord["hwnd"]))
        return this._verificationFailed("property=stack monitor=" monitorNumber " expected=normal-cover actual=topmost-cover")
      coverRanks.Push(ranksByHwnd[coverRecord["hwnd"]])
    }
    if (usesCovers && !coverRanks.Length)
      return this._verificationFailed("property=stack expected=desktop-covers actual=no-covers")
    ; Offscreen hiding has no cover band. Active and special windows only need a valid place in the stack.
    highestCoverRank := usesCovers ? Min(coverRanks*) : ranksByHwnd.Count + 1
    lowestCoverRank := usesCovers ? Max(coverRanks*) : ranksByHwnd.Count + 1
    if (usesCovers && plan.Get("captureDestinationBands", false)) {
      sample := Map()
      for windowPlan in plan["windows"] {
        if (windowPlan["workspaceId"] != plan["destinationWorkspaceId"])
          continue
        rank := ranksByHwnd.Get(windowPlan["hwnd"], 0)
        sample[windowPlan["runtimeRecordId"]] := !rank ? "not-in-stack" : rank < highestCoverRank ? "above" : rank > lowestCoverRank ? "below" : "inside-cover-band"
      }
      plan["destinationCoverSample"] := sample
    }
    if (usesCovers && lowestCoverRank - highestCoverRank + 1 != coverRanks.Length)
      return this._verificationFailed("property=stack expected=adjacent-covers actual=split-cover-band")
    activeHwnds := []
    inactiveHwnds := []
    shellHwnds := []
    specialHwnds := []
    this._appendGroups(activeHwnds, plan.Get("activeGroups", []))
    if (usesCovers)
      this._appendGroups(inactiveHwnds, plan.Get("inactiveGroups", []))
    this._appendGroups(specialHwnds, plan.Get("specialTopmostGroups", []))
    this._appendVisibleHwnds(shellHwnds, plan.Get("shellHwnds", []))
    if (transitionAnchor) {
      guardRank := ranksByHwnd[transitionAnchor]
      for group in [activeHwnds, shellHwnds, specialHwnds] {
        for windowHwnd in group {
          if (ranksByHwnd.Get(windowHwnd, guardRank) <= guardRank)
            return this._verificationFailed("property=stack expected=below-transition-cover actual=above-or-missing")
        }
      }
    }
    for windowHwnd in activeHwnds {
      if (!ranksByHwnd.Has(windowHwnd) || ranksByHwnd[windowHwnd] >= highestCoverRank || this._readTopmost(windowHwnd))
        return this._verificationFailed("property=stack runtime=" this._describePlanWindow(plan, windowHwnd) " expected=above-covers-normal-band actual=rank:" ranksByHwnd.Get(windowHwnd, "missing") ",cover-rank:" highestCoverRank ",topmost:" this._readTopmost(windowHwnd))
    }
    for windowHwnd in inactiveHwnds {
      if (!ranksByHwnd.Has(windowHwnd) || ranksByHwnd[windowHwnd] <= lowestCoverRank || this._readTopmost(windowHwnd))
        return this._verificationFailed("property=stack runtime=" this._describePlanWindow(plan, windowHwnd) " expected=below-covers-normal-band actual=rank:" ranksByHwnd.Get(windowHwnd, "missing") ",topmost:" this._readTopmost(windowHwnd))
    }
    for windowHwnd in specialHwnds {
      if (!ranksByHwnd.Has(windowHwnd) || ranksByHwnd[windowHwnd] >= highestCoverRank || !this._readTopmost(windowHwnd))
        return this._verificationFailed("property=stack runtime=" this._describePlanWindow(plan, windowHwnd) " expected=above-covers-topmost actual=rank:" ranksByHwnd.Get(windowHwnd, "missing") ",topmost:" this._readTopmost(windowHwnd))
    }
    for shellHwnd in shellHwnds {
      if (!ranksByHwnd.Has(shellHwnd) || !this._readTopmost(shellHwnd))
        return this._verificationFailed("property=stack runtime=" this._describePlanWindow(plan, shellHwnd) " expected=shell-topmost actual=missing-or-not-topmost")
      for windowHwnd in activeHwnds {
        if (ranksByHwnd[shellHwnd] >= ranksByHwnd[windowHwnd])
          return this._verificationFailed("property=stack runtime=" this._describePlanWindow(plan, shellHwnd) " expected=shell-above-active actual=below:" this._describePlanWindow(plan, windowHwnd))
      }
      ; A pinned (topmost) app that gets the focus can put itself back on top of the topmost band, as Electron apps do. That is not a placement error.
      focusedHwnd := plan.Get("focusHwnd", 0)
      for windowHwnd in specialHwnds {
        if (windowHwnd = focusedHwnd)
          continue
        if (ranksByHwnd[shellHwnd] >= ranksByHwnd[windowHwnd])
          return this._verificationFailed("property=stack runtime=" this._describePlanWindow(plan, shellHwnd) " expected=shell-above-topmost actual=below:" this._describePlanWindow(plan, windowHwnd))
      }
    }
    return true
  }

  _appendGroups(targetHwnds, groups) {
    for groupHwnds in groups
      this._appendVisibleHwnds(targetHwnds, groupHwnds)
  }

  _appendVisibleHwnds(targetHwnds, sourceHwnds) {
    for windowHwnd in sourceHwnds {
      if (this._isWindow(windowHwnd) && !DllCall("IsHungAppWindow", "Ptr", windowHwnd) && DllCall("IsWindowVisible", "Ptr", windowHwnd) && !this._isMinimized(windowHwnd))
        targetHwnds.Push(windowHwnd)
    }
  }

  _applyFocus(plan) {
    if (plan.Get("preserveForeground", false))
      return true
    focusHwnd := plan.Get("focusHwnd", 0)
    if (focusHwnd) {
      plan["requestedFocusHwnd"] := focusHwnd
      return this._requestFocus(focusHwnd)
    }
    for shellHwnd in plan.Get("shellHwnds", []) {
      if (this._isWindow(shellHwnd) && DllCall("IsWindowVisible", "Ptr", shellHwnd)) {
        plan["requestedFocusHwnd"] := shellHwnd
        return this._requestFocus(shellHwnd)
      }
    }
    desktopHwnd := WinExist("ahk_class Progman")
    return desktopHwnd ? this._requestFocus(desktopHwnd) : true
  }

  _raiseShellAfterFocus(plan) {
    this._repairTransitionAfterFocusedWindow(plan)
    shellHwnds := []
    this._appendVisibleHwnds(shellHwnds, plan.Get("shellHwnds", []))
    return this._raiseShellBand(shellHwnds)
  }

  _passForeground(plan) {
    windowHwnd := plan.Get("requestedFocusHwnd", 0)
    if (!IsObject(this.PassForeground) || !windowHwnd || !this._isWindow(windowHwnd) || this._isMinimized(windowHwnd))
      return false
    try this.PassForeground.Call(windowHwnd)
    return this.GetForegroundHwnd() = windowHwnd
  }

  _repairTransitionAfterFocusedWindow(plan) {
    focusHwnd := plan.Get("requestedFocusHwnd", 0)
    if (!IsObject(this.RepairTransitionAfterFocus) || !focusHwnd || this.GetForegroundHwnd() != focusHwnd)
      return
    ; Restore only our own transition windows, and only for the target of this verified focus request.
    for windowPlan in plan["windows"] {
      if (windowPlan["hwnd"] != focusHwnd)
        continue
      record := windowPlan.Get("record", 0)
      if (IsObject(record))
        this._repairTransitionForFocus(focusHwnd, record.Pid)
      return
    }
  }

  _repairTransitionForFocus(focusHwnd, expectedPid) {
    if (IsObject(this.RepairTransitionAfterFocus) && expectedPid && this.GetForegroundHwnd() = focusHwnd
      && this._readTransitionAnchor() < 0 && this._getOverviewFocusPid(focusHwnd) = expectedPid)
      try this.RepairTransitionAfterFocus.Call(focusHwnd)
  }

  _requestFocus(windowHwnd) {
    if (!this._isWindow(windowHwnd) || this._isMinimized(windowHwnd))
      return false
    if (this.GetForegroundHwnd() = windowHwnd)
      return true
    try DllCall("AllowSetForegroundWindow", "Int", -1)
    return this._setForegroundWindow(windowHwnd)
  }

  _setForegroundWindow(windowHwnd) {
    return !!DllCall("SetForegroundWindow", "Ptr", windowHwnd, "Int")
  }

  _startOffscreenAttempt(windowPlan) {
    windowHwnd := windowPlan["hwnd"]
    if (this._offscreenByHwnd.Has(windowHwnd))
      return this._offscreenByHwnd[windowHwnd].Get("helperPid", 0) || this._offscreenByHwnd[windowHwnd].Get("moved", false)
    if (windowPlan["record"].Responsive)
      return false
    offscreenState := Map("geometry", this._readWindowRect(windowHwnd), "helperPid", 0, "timer", 0, "moved", false, "record", windowPlan["record"])
    this._offscreenByHwnd[windowHwnd] := offscreenState
    if (A_IsCompiled || !FileExist(this._helperScriptPath))
      return false
    virtualLeft := DllCall("GetSystemMetrics", "Int", 76)
    virtualTop := DllCall("GetSystemMetrics", "Int", 77)
    virtualWidth := DllCall("GetSystemMetrics", "Int", 78)
    offscreenLeft := virtualLeft + virtualWidth + 100
    offscreenTop := virtualTop + 100
    commandLine := '"' A_AhkPath '" /ErrorStdOut "' this._helperScriptPath '" "' windowHwnd '" "' offscreenLeft '" "' offscreenTop '"'
    try Run(commandLine, A_ScriptDir, "Hide", &helperPid)
    catch
      return false
    timerCallback := this._finishOffscreenAttempt.Bind(this, windowHwnd)
    offscreenState["helperPid"] := helperPid
    offscreenState["timer"] := timerCallback
    SetTimer(timerCallback, -WindowsSyntheticWorkspacePlacementBackend.OFFSCREEN_HELPER_TIMEOUT_MS)
    return true
  }

  _finishOffscreenAttempt(windowHwnd) {
    if (!this._offscreenByHwnd.Has(windowHwnd))
      return
    offscreenState := this._offscreenByHwnd[windowHwnd]
    this._cancelOffscreenHelper(offscreenState)
    actualRect := this._readWindowRect(windowHwnd)
    offscreenState["moved"] := this._isRectOutsideVirtualDesktop(actualRect)
    diagnosticText := offscreenState["moved"] ? "window moved outside the virtual desktop while unsupported" : "offscreen move was rejected; covers remain in place and the window may stay above a cover"
    this._setUnsupportedDiagnostic(offscreenState["record"], diagnosticText)
  }

  _stopAllOffscreenHelpers() {
    for windowHwnd, offscreenState in this._offscreenByHwnd
      this._cancelOffscreenHelper(offscreenState)
  }

  _cancelOffscreenHelper(offscreenState) {
    timerCallback := offscreenState.Get("timer", 0)
    if (IsObject(timerCallback))
      try SetTimer(timerCallback, 0)
    helperPid := offscreenState.Get("helperPid", 0)
    if (helperPid && ProcessExist(helperPid))
      try ProcessClose(helperPid)
    offscreenState["helperPid"] := 0
    offscreenState["timer"] := 0
  }

  _setTopmost(windowHwnd, enabled) {
    if (!this._isWindow(windowHwnd) || DllCall("IsHungAppWindow", "Ptr", windowHwnd))
      return false
    anchor := enabled ? this._readTransitionAnchor() : 0
    ; A topmost window must stay below the black layer. Restoration still works after a layer failure.
    insertAfterHwnd := enabled ? (anchor > 0 ? anchor : WindowsSyntheticWorkspacePlacementBackend.HWND_TOPMOST) : WindowsSyntheticWorkspacePlacementBackend.HWND_NOTOPMOST
    return this._setStackPosition(windowHwnd, insertAfterHwnd)
  }

  _setMinimized(windowHwnd, minimized, geometry) {
    if (!this._isWindow(windowHwnd) || DllCall("IsHungAppWindow", "Ptr", windowHwnd))
      return false
    if (minimized) {
      DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", 6)
      return this._waitForMinimizedState(windowHwnd, true)
    }
    DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", 9)
    if (!this._waitForMinimizedState(windowHwnd, false))
      return false
    if (IsObject(geometry) && geometry.Count && !this._isMaximized(windowHwnd))
      return this._moveWindow(windowHwnd, geometry)
    return true
  }

  _isMaximized(windowHwnd) => !!DllCall("IsZoomed", "Ptr", windowHwnd)

  _setMaximized(windowHwnd, maximized) {
    if (!this._isWindow(windowHwnd) || DllCall("IsHungAppWindow", "Ptr", windowHwnd))
      return false
    return !!DllCall("ShowWindowAsync", "Ptr", windowHwnd, "Int", maximized ? 3 : 4)
  }

  _waitForMinimizedState(windowHwnd, minimized) {
    deadline := A_TickCount + 150
    while (this._isWindow(windowHwnd) && A_TickCount <= deadline) {
      if (this._isMinimized(windowHwnd) = minimized)
        return true
      Sleep(10)
    }
    return false
  }

  _moveWindow(windowHwnd, geometry) {
    outerGeometry := this._toOuterFrame(windowHwnd, geometry)
    return outerGeometry.Count ? this._moveOuterWindow(windowHwnd, outerGeometry) : false
  }

  ; Convert a visible frame to the outer window rectangle with the current invisible border sizes. Return an empty Map on failure.
  _toOuterFrame(windowHwnd, geometry) {
    if (!(geometry is Map) || !geometry.Has("left") || !geometry.Has("top") || !geometry.Has("width") || !geometry.Has("height"))
      return Map()
    currentWindowRect := this._readWindowRect(windowHwnd)
    currentVisibleRect := this._readVisibleFrame(windowHwnd)
    if (!currentWindowRect.Count || !currentVisibleRect.Count)
      return Map()
    ; The frame reader keeps the invisible border of a window outside every monitor (see WindowFrameReader.ahk).
    borders := Map("left", currentWindowRect["left"] - currentVisibleRect["left"], "top", currentWindowRect["top"] - currentVisibleRect["top"],
      "width", currentWindowRect["width"] - currentVisibleRect["width"], "height", currentWindowRect["height"] - currentVisibleRect["height"])
    return Map("left", geometry["left"] + borders["left"], "top", geometry["top"] + borders["top"],
      "width", geometry["width"] + borders["width"], "height", geometry["height"] + borders["height"])
  }

  _moveOuterWindow(windowHwnd, geometry) {
    if (!(geometry is Map) || !geometry.Has("left") || !geometry.Has("top") || !geometry.Has("width") || !geometry.Has("height"))
      return false
    if (!this._isWindow(windowHwnd) || DllCall("IsHungAppWindow", "Ptr", windowHwnd))
      return false
    flags := WindowsSyntheticWorkspacePlacementBackend.SWP_NOZORDER | WindowsSyntheticWorkspacePlacementBackend.SWP_NOACTIVATE | WindowsSyntheticWorkspacePlacementBackend.SWP_NOOWNERZORDER | WindowsSyntheticWorkspacePlacementBackend.SWP_ASYNCWINDOWPOS
    flags |= this._returnFlags(windowHwnd, geometry)
    return !!DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", 0, "Int", geometry["left"], "Int", geometry["top"], "Int", geometry["width"], "Int", geometry["height"], "UInt", flags)
  }

  ; A window that comes back from outside every monitor gets SWP_FRAMECHANGED, so it calculates its border again on the monitor.
  ; Chromium and Electron windows (browsers, VS Code, Claude) give themselves no resize border when a size change happens outside every monitor. A move back alone does not recalculate the border, so the window then has no resize cursor at its edges.
  _returnFlags(windowHwnd, outerFrame) {
    current := Buffer(16, 0)
    if (!DllCall("GetWindowRect", "Ptr", windowHwnd, "Ptr", current) || DllCall("MonitorFromRect", "Ptr", current, "UInt", 0, "Ptr"))
      return 0
    target := Buffer(16, 0)
    NumPut("Int", outerFrame["left"], "Int", outerFrame["top"], "Int", outerFrame["left"] + outerFrame["width"], "Int", outerFrame["top"] + outerFrame["height"], target)
    return DllCall("MonitorFromRect", "Ptr", target, "UInt", 0, "Ptr") ? WindowsSyntheticWorkspacePlacementBackend.SWP_FRAMECHANGED : 0
  }

  _setStackPosition(windowHwnd, insertAfterHwnd) {
    if (!this._isWindow(windowHwnd) || DllCall("IsHungAppWindow", "Ptr", windowHwnd))
      return false
    flags := WindowsSyntheticWorkspacePlacementBackend.SWP_NOMOVE | WindowsSyntheticWorkspacePlacementBackend.SWP_NOSIZE | WindowsSyntheticWorkspacePlacementBackend.SWP_NOACTIVATE | WindowsSyntheticWorkspacePlacementBackend.SWP_NOOWNERZORDER | WindowsSyntheticWorkspacePlacementBackend.SWP_ASYNCWINDOWPOS
    return !!DllCall("SetWindowPos", "Ptr", windowHwnd, "Ptr", insertAfterHwnd, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", flags)
  }

  _readWindowRect(windowHwnd) {
    if (!this._isWindow(windowHwnd))
      return Map()
    rectBuffer := Buffer(16, 0)
    if (!DllCall("GetWindowRect", "Ptr", windowHwnd, "Ptr", rectBuffer.Ptr))
      return Map()
    left := NumGet(rectBuffer, 0, "Int")
    top := NumGet(rectBuffer, 4, "Int")
    return Map("left", left, "top", top, "width", NumGet(rectBuffer, 8, "Int") - left, "height", NumGet(rectBuffer, 12, "Int") - top)
  }

  _readVisibleFrame(windowHwnd) {
    if (!this._isWindow(windowHwnd))
      return Map()
    frame := WindowsSyntheticWorkspaceFrameReader.ReadVisibleFrame(windowHwnd)
    return frame.Count ? frame : this._readWindowRect(windowHwnd)
  }

  _readTopmost(windowHwnd) {
    if (!this._isWindow(windowHwnd))
      return false
    try return (WinGetExStyle("ahk_id " windowHwnd) & WindowsSyntheticWorkspacePlacementBackend.WS_EX_TOPMOST) != 0
    return false
  }

  _isMinimized(windowHwnd) {
    return !!DllCall("IsIconic", "Ptr", windowHwnd)
  }

  _isWindow(windowHwnd) {
    return windowHwnd && !!DllCall("IsWindow", "Ptr", windowHwnd)
  }

  _rectsMatch(firstRect, secondRect, tolerance:=2) {
    if (!(firstRect is Map) || !(secondRect is Map) || !firstRect.Count || !secondRect.Count)
      return false
    return Abs(firstRect["left"] - secondRect["left"]) <= tolerance && Abs(firstRect["top"] - secondRect["top"]) <= tolerance && Abs(firstRect["width"] - secondRect["width"]) <= tolerance && Abs(firstRect["height"] - secondRect["height"]) <= tolerance
  }

  _isRectOutsideVirtualDesktop(windowRect) {
    if (!(windowRect is Map) || !windowRect.Count)
      return false
    virtualLeft := DllCall("GetSystemMetrics", "Int", 76)
    virtualTop := DllCall("GetSystemMetrics", "Int", 77)
    virtualRight := virtualLeft + DllCall("GetSystemMetrics", "Int", 78)
    virtualBottom := virtualTop + DllCall("GetSystemMetrics", "Int", 79)
    return windowRect["left"] + windowRect["width"] <= virtualLeft || windowRect["left"] >= virtualRight || windowRect["top"] + windowRect["height"] <= virtualTop || windowRect["top"] >= virtualBottom
  }

  _onMouseActivate(wParam, lParam, messageNumber, windowHwnd) {
    if (this.IsInternalWindow(windowHwnd))
      return WindowsSyntheticWorkspacePlacementBackend.MA_NOACTIVATEANDEAT
  }

  _setUnsupportedDiagnostic(record, diagnosticText) {
    if (!IsObject(record) || record.Classification != "unsupported" || InStr(record.ClassificationReason, diagnosticText))
      return
    record.SetClassification("unsupported", record.ClassificationReason " | " diagnosticText)
  }

  _requirePlan(plan) {
    if (!(plan is Map) || !(plan.Get("windows", 0) is Array))
      throw TypeError("Synthetic workspace placement plan is invalid")
  }
}
