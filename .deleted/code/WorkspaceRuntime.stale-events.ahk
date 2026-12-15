; Removed in step 3 of the placement core simplification (2026-12-15). During a placement pass, outside events marked the pass stale and caused a replan or rollback.

  _handleTransactionWindowEvent(eventType, windowHwnd) {
    priorRecord := this.Cache.GetByHwnd(windowHwnd)
    if (eventType = "destroy") {
      if (IsObject(priorRecord) && this._getWindowRole(priorRecord, false) != "ignored")
        this._markTransactionStale(eventType, priorRecord, "window")
      return this.Cache.RemoveByHwnd(windowHwnd)
    }
    if (eventType != "create" && eventType != "show" && eventType != "activate" && eventType != "title" && eventType != "state" && eventType != "geometry" && eventType != "stack")
      return false
    priorState := IsObject(priorRecord) ? this._cloneValue(priorRecord.State.Observed) : Map()
    priorRuntimeId := IsObject(priorRecord) ? priorRecord.RuntimeRecordId : ""
    priorClass := IsObject(priorRecord) ? priorRecord.Classification : ""
    priorRole := IsObject(priorRecord) ? this._getWindowRole(priorRecord, false) : "ignored"
    record := this._refreshEventWindow(windowHwnd, eventType, priorRecord)
    if (!IsObject(record)) {
      if (IsObject(priorRecord) && this._getWindowRole(priorRecord, false) != "ignored")
        this._markTransactionStale(eventType, priorRecord, "window")
      return false
    }
    if (eventType = "activate" && this._getForegroundHwnd() != windowHwnd)
      return true
    if (priorRole = "ignored" && this._getWindowRole(record, false) = "ignored" && eventType != "activate")
      return true
    if (priorRuntimeId != "" && (record.RuntimeRecordId != priorRuntimeId || record.Classification != priorClass))
      this._markTransactionStale(eventType, record, "identity")
    if (this._getWindowRole(record, false) = "ignored" && eventType != "activate")
      return true
    if (eventType = "create" || priorRuntimeId = "" || (eventType != "title" && !this._pendingEventMatches(record, eventType, priorState))) {
      propertyName := eventType = "state" || eventType = "show" ? this._unexpectedStateProperty(record, priorState) : eventType
      this._markTransactionStale(eventType, record, propertyName)
      if (eventType = "geometry")
        this._externalGeometryByRuntimeId[record.RuntimeRecordId] := this._cloneValue(record.State.Observed["geometry"])
    }
    return true
  }


  _markTransactionStale(eventType, record, propertyName) {
    this._transactionStale := true
    if (this._transactionFailureReason = "") {
      this._transactionFailureReason := "phase=" this._transactionPhase " event=" eventType
      if (IsObject(record))
        this._transactionFailureReason .= " runtime=" record.RuntimeRecordId " class=" record.Classification
      this._transactionFailureReason .= " property=" propertyName
      if (IsObject(record))
        this._transactionFailureReason .= " app=" record.ExecutableName " windowClass=" record.WindowClass
    }
  }

  _pendingEventMatches(record, eventType, priorState) {
    pendingState := record.State.Pending
    observedState := record.State.Observed
    if (eventType = "stack")
      return pendingState.Has("stack")
    if (eventType = "activate")
      return (pendingState.Has("focus") && this._getForegroundHwnd() = record.Hwnd) || this._expectedFallbackFocus(record)
    if (eventType = "geometry") {
      if (this._acceptRepairGeometry(record))
        return true
      if (record.OwnerDecoration)
        return true
      if (pendingState.Has("geometry") && this._rectanglesEqual(observedState.Get("geometry", Map()), pendingState["geometry"]["expected"]))
        return true
      resizeWindow := IsObject(this._activePlan) ? this._activePlan.Get("resizeWindow", 0) : 0
      if (IsObject(resizeWindow) && record.RuntimeRecordId = resizeWindow["runtimeRecordId"] && this._isExpectedResizeFrame(resizeWindow, observedState.Get("geometry", 0)))
        return true
      return pendingState.Has("offscreen") || pendingState.Has("minimized") || pendingState.Has("maximized") || this._rectanglesEqual(observedState.Get("geometry", Map()), priorState.Get("geometry", Map()))
    }
    if (eventType = "state" || eventType = "show")
      return this._unexpectedStateProperty(record, priorState) = ""
    return false
  }

  _unexpectedStateProperty(record, priorState) {
    for propertyName in ["topmost", "minimized", "maximized", "visible", "cloaked"] {
      observedValue := record.State.Observed.Get(propertyName, false)
      if (observedValue = priorState.Get(propertyName, false))
        continue
      if (!record.State.Pending.Has(propertyName) || observedValue != record.State.Pending[propertyName]["expected"])
        return propertyName
    }
    return ""
  }

  _expectedFallbackFocus(record) {
    if (!IsObject(this._activePlan))
      return false
    ; A background repair does not own focus. Another foreground window is not a reason to replan, unless it belongs to an inactive workspace.
    if (this._activePlan.Get("backgroundRepair", false) && this._activePlan.Get("preserveForeground", false))
      return record.Hwnd = this._activePlan["priorFocusHwnd"] || this._getWindowRole(record, record.Classification = "global" || record.WorkspaceId = this._activePlan["destinationWorkspaceId"] || record.WorkspaceId = "") != "inactive"
    if (this._activePlan.Get("preserveForeground", false))
      return record.Hwnd = this._activePlan["priorFocusHwnd"]
    return !this._activePlan["focusHwnd"] && record.Classification = "shell"
  }

  _continuePlanVerification(plan, allowPending:=false) {
    if (!this._transactionGuard || this._activePlan != plan || this._transactionStale || !this.IsSwitchingEnabled())
      return false
    settled := this._drainCapturedWindowEvents(false)
    if (plan.Get("pendingWindowEvents", false) || !settled)
      this._trace("events.drain", Map("operation", this._transactionPhase, "result", settled ? "settled" : "pending", "pendingCount", plan.Get("pendingWindowEventCount", 0), "transactionId", plan["transactionId"]))
    plan["pendingWindowEvents"] := !settled
    return (settled || allowPending) && this._transactionGuard && this._activePlan = plan && !this._transactionStale && this.IsSwitchingEnabled()
  }
