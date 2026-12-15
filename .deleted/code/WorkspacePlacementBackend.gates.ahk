; Removed from WorkspacePlacementBackend.ahk in step 3 of the placement core simplification (2026-12-15). PreflightPlan refused a plan before apply, and WaitForPlan repeated verification as a commit gate.

  PreflightPlan(plan) {
    for windowPlan in plan["windows"] {
      record := windowPlan["record"]
      windowHwnd := windowPlan["hwnd"]
      if (windowPlan["role"] = "ignored" || windowPlan["classification"] = "unsupported")
        continue
      reason := ""
      ; Read the PID without the focus checks: a minimized or hidden window still has the same identity.
      if (!this._isWindow(windowHwnd) || !record.Pid || this._readWindowPid(windowHwnd) != record.Pid)
        reason := "identity"
      else if (!this._isResponsiveWindow(windowHwnd))
        reason := "not-responding"
      else if (this._isMinimized(windowHwnd) != windowPlan["current"].Get("minimized", false)
        || this._isMaximized(windowHwnd) != windowPlan["current"].Get("maximized", false))
        reason := "window-state"
      else if (windowPlan.Get("applyGeometry", false) && !this._rectsMatch(this._readVisibleFrame(windowHwnd), windowPlan["current"]["geometry"], 0))
        reason := "frame"
      if (reason != "")
        return Map("success", false, "reason", "operation=preflight property=" reason " " this._describePlanWindow(plan, windowHwnd))
    }
    return Map("success", true)
  }

  WaitForPlan(plan, continueCallback) {
    this.LastVerificationError := ""
    startedAt := A_TickCount
    firstVerification := true
    loop {
      if (!firstVerification) {
        if (A_TickCount - startedAt >= 250 || !continueCallback.Call() || A_TickCount - startedAt >= 250)
          return false
        if (plan.Get("pendingWindowEvents", false)) {
          Sleep(Min(10, Max(0, 250 - (A_TickCount - startedAt))))
          continue
        }
      }
      firstVerification := false
      if (plan.Get("pendingFocusShellRaise", false) && this.GetForegroundHwnd() = plan["focusHwnd"]) {
        if (!continueCallback.Call() || A_TickCount - startedAt >= 250)
          return false
        if (!this._raiseShellAfterFocus(plan)) {
          plan["unsafeStack"] := true
          return this._verificationFailed("property=stack expected=shell-above-active actual=local-raise-failed")
        }
        plan["pendingFocusShellRaise"] := false
        if (A_TickCount - startedAt >= 250)
          return false
      }
      verified := this.VerifyPlan(plan)
      if (!continueCallback.Call())
        return false
      if (plan.Get("pendingWindowEvents", false)) {
        if (verified)
          this._verificationFailed("property=queue expected=settled actual=pending")
        verified := false
      }
      if (verified && plan.Get("pendingFocusShellRaise", false))
        verified := this._verificationFailed("property=stack expected=shell-above-active actual=waiting-for-post-focus-raise")
      if (verified)
        return true
      remainingMs := 250 - (A_TickCount - startedAt)
      if (remainingMs <= 0)
        return false
      Sleep(Min(10, remainingMs))
    }
  }

