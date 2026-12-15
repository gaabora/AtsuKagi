; Removed from WorkspaceRuntime._runSwitchTransaction in step 2 of the placement core simplification (2026-12-15).
; The two-attempt loop with preflight, WaitForPlan, stale gates, replan and resize undo.

      attemptNumber := 1
      while (attemptNumber <= 2) {
        traceDetails["attempt"] := attemptNumber
        if (attemptNumber = 2)
          this._trace("retry", traceDetails, -1, "warning", Map("reason", lastFailureReason))
        lastFailureReason := "phase=apply window state operation failed"
        if (!this._switchingEnabled)
          throw Error("Synthetic workspace switching was disabled during the transaction")
        if (attemptNumber = 2) {
          previousPlan := plan
          this._transactionStale := false
          this._transactionFailureReason := ""
          this._setTransactionPhase("refresh", attemptNumber)
          this.Refresh(traceDetails)
          if (IsObject(drop))
            this._checkPositionedDropForRetry(drop)
          if (IsObject(overviewBatch)) {
            for preparedDrop in overviewBatch.ActiveDrops
              this._checkPositionedDropForRetry(preparedDrop)
          }
          prepareStartedAt := this._diagnosticNow()
          plan := this._buildSwitchPlan(transactionId, sourceWorkspaceId, destinationWorkspaceId, rollbackSnapshot, candidateFocusHistories, priorFocusHwnd, drop, overviewBatch)
          this._clearPlanPending(previousPlan)
          this._trace("plan.prepare", traceDetails, prepareStartedAt, "debug", Map("count", plan["windows"].Length))
        }
        if (traceDestination) {
          plan["captureDestinationBands"] := true
          this._traceDestinationWindows(plan, traceDetails, false, attemptNumber = 1 ? priorCoverSample : 0)
        }
        this._markPlanPending(plan)
        this._activePlan := plan
        this._setTransactionPhase("before-apply", attemptNumber)
        this._drainCapturedWindowEvents()
        applyResult := 0
        if (!this._transactionStale && HasMethod(this.PlacementBackend, "PreflightPlan")) {
          preflight := this.PlacementBackend.PreflightPlan(plan)
          if (!preflight.Get("success", false)) {
            this._transactionStale := true
            this._transactionFailureReason := preflight.Get("reason", "window changed before apply")
            this._trace("apply.preflight-refused", traceDetails, -1, "warning", Map("reason", this._transactionFailureReason))
          }
        }
        applyAttempted := !this._transactionStale
        applyStartedAt := -1
        if (!this._transactionStale) {
          this._setTransactionPhase("apply")
          applyStartedAt := this._diagnosticNow()
          this._trace("apply.start", traceDetails, -1, "debug", Map("count", plan["windows"].Length, "pendingCount", plan["pendingEntries"].Length))
          nativeApplyAttempted := true
          try applyResult := this.PlacementBackend.ApplyPlan(plan)
          catch Error as applyError {
            lastFailureReason := "phase=apply " applyError.Message
            applyResult := Map("success", false, "unsafeStack", true, "reason", applyError.Message)
          }
        }
        applySucceeded := IsObject(applyResult) ? !!applyResult.Get("success", false) : !!applyResult
        if (IsObject(applyResult)) {
          unsafeStack := unsafeStack || !!applyResult.Get("unsafeStack", false)
          if (applyResult.Get("reason", "") != "")
            lastFailureReason := "phase=apply " applyResult["reason"]
        }
        if (applyAttempted)
          this._trace("apply.end", traceDetails, applyStartedAt, applySucceeded ? "debug" : "error", Map("success", applySucceeded, "reason", applySucceeded ? "" : lastFailureReason))
        else
          this._trace("apply.skipped", traceDetails, -1, "warning", Map("reason", this._transactionFailureReason))
        if (plan.Get("focusRefused", "") != "")
          this._trace("focus.refused", traceDetails, -1, "warning", Map("reason", plan["focusRefused"], "result", "placement-only"))
        verified := false
        if (applySucceeded && !this._transactionStale) {
          this._setTransactionPhase("verify")
          verifyStartedAt := this._diagnosticNow()
          this._trace("verify.start", traceDetails)
          lastFailureReason := "phase=verify workspace switch verification failed"
          try {
            if (HasMethod(this.PlacementBackend, "WaitForPlan"))
              verified := !!this.PlacementBackend.WaitForPlan(plan, this._continuePlanVerification.Bind(this, plan, true))
            else
              verified := !!this.PlacementBackend.VerifyPlan(plan)
          }
          catch Error as verifyError {
            if (this._windowEventDeliveryFailed) {
              this._trace("verify.end", traceDetails, verifyStartedAt, "error", Map("success", false, "reason", verifyError.Message))
              throw verifyError
            }
            lastFailureReason := "phase=verify " verifyError.Message
          }
          if (!verified && HasProp(this.PlacementBackend, "LastVerificationError") && Type(this.PlacementBackend.LastVerificationError) = "String" && this.PlacementBackend.LastVerificationError != "")
            lastFailureReason := "phase=verify " this.PlacementBackend.LastVerificationError
          unsafeStack := unsafeStack || plan.Get("unsafeStack", false)
          this._trace("verify.end", traceDetails, verifyStartedAt, verified ? "debug" : "error", Map("success", verified, "reason", verified ? plan.Get("foregroundChanged", "") : lastFailureReason))
          if (!this._transactionGuard || this._activePlan != plan || !this.IsRunning())
            throw Error("Synthetic workspace switch was stopped during confirmation")
        }
        if (verified && !this._transactionStale) {
          this._setTransactionPhase("after-verify")
          this._drainCapturedWindowEvents()
        }
        if (verified && !this._transactionStale) {
          this._setTransactionPhase("read-back")
          readBackStartedAt := this._diagnosticNow()
          readBackSucceeded := false
          this._trace("read-back.start", traceDetails)
          try {
            this._readBackPlan(plan, traceDetails)
            if (IsObject(drop))
              this._checkPositionedDropReadBack(drop)
            if (IsObject(overviewBatch)) {
              for preparedDrop in overviewBatch.ActiveDrops
                this._checkPositionedDropReadBack(preparedDrop)
            }
            readBackSucceeded := !this._transactionStale
          } finally this._trace("read-back.end", traceDetails, readBackStartedAt, readBackSucceeded ? "debug" : "error", Map("success", readBackSucceeded, "reason", this._transactionFailureReason))
        }
        if (verified && !this._transactionStale) {
          this._setTransactionPhase("before-commit")
          this._drainCapturedWindowEvents()
        }
        if (this._transactionStale)
          lastFailureReason := this._transactionFailureReason != "" ? this._transactionFailureReason : "phase=" this._transactionPhase " window state changed during workspace switch"
        if (applySucceeded && verified && !this._transactionStale && this.IsSwitchingEnabled()) {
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
          if (!IsObject(plan["resizeWindow"]))
            this._syncCoverColor()
          if (traceDestination)
            this._traceDestinationWindows(plan, traceDetails, true)
          return true
        }
        lastFailureReason := "attempt=" attemptNumber " " lastFailureReason
        if (plan.Get("draftSizeQueued", false))
          break
        ; A failed background write touched one inactive window only. Refuse it and keep switching on.
        if (((plan.Get("backgroundFrame", false) && !plan.Get("resizeQueued", false)) || plan.Get("geometryOnly", false)) && !this._windowEventDeliveryFailed) {
          checkingSelection := true
          throw ValueError(lastFailureReason)
        }
        if (IsObject(plan["resizeWindow"]) && applyAttempted) {
          if (!unsafeStack && this._tryUndoResize(plan, traceDetails))
            throw ValueError("The window could not use that size. Its previous size was restored.", -1, "resize-rejected")
          break
        }
        this._clearPlanPending(plan, attemptNumber = 1 && applyAttempted && !unsafeStack)
        attemptNumber += 1
      }
      throw Error("Synthetic workspace switch failed: " lastFailureReason)
