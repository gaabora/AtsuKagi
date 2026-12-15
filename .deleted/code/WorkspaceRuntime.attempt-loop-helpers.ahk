; Archived tests from plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk. Helpers of the two-attempt transaction with no caller after step 2 of the placement core simplification (2026-12-15).
; These methods are not loaded by any suite.



  _tryUndoResize(plan, traceDetails) {
    if (!HasMethod(this.PlacementBackend, "UndoResize") || !this._continuePlanVerification(plan))
      return false
    startedAt := this._diagnosticNow()
    restored := false
    this._setTransactionPhase("resize-rollback")
    this._trace("rollback.start", traceDetails)
    try {
      resizeWindow := plan["resizeWindow"]
      if (!this.PlacementBackend.UndoResize(plan, this._isExpectedResizeFrame.Bind(this, resizeWindow), this._continuePlanVerification.Bind(this, plan)))
        return false
      resizeWindow["target"]["geometry"] := this._cloneValue(resizeWindow["prior"]["geometry"])
      if (!this.PlacementBackend.VerifyPlan(plan) || !this._continuePlanVerification(plan))
        return false
      this._readBackPlan(plan, traceDetails)
      record := this.Cache.GetByRuntimeId(resizeWindow["runtimeRecordId"])
      restored := IsObject(record) && this._valuesEqual(record.State.Observed["geometry"], resizeWindow["prior"]["geometry"]) && this._continuePlanVerification(plan)
      plan["resizeRestored"] := restored
      return restored
    } finally this._trace("rollback.end", traceDetails, startedAt, restored ? "warning" : "error", Map("success", restored))
  }

  _checkPositionedDropForRetry(drop) {
    monitor := this._findMonitorByKey(drop.Monitor["key"])
    if (!(monitor is Map) || !this._valuesEqual(monitor, drop.Monitor))
      throw Error("The drop monitor changed before confirmation")
    root := this.Cache.GetByRuntimeId(drop.Root)
    if (drop.LayoutKind = "" && !(drop.Exact && IsObject(root) && root.State.Observed.Get("maximized", false)))
      this._requireFreeformDrop(drop.WorkspaceId, monitor["key"])
    for runtimeRecordId, position in drop.Positions {
      record := this.Cache.GetByRuntimeId(runtimeRecordId)
      if (!this._positionedDropMemberStillCurrent(record, drop, runtimeRecordId))
        throw Error("The window changed before drop confirmation")
      currentGeometry := record.State.Observed["geometry"]
      if (this._externalGeometryByRuntimeId.Has(runtimeRecordId) || (!this._rectanglesEqual(currentGeometry, position.Prior) && !this._rectanglesEqual(currentGeometry, position.Target)))
        throw Error("The window moved outside the drop transaction")
    }
  }

  _clearPlanPending(plan, keepGeometry:=false) {
    for pendingEntry in plan["pendingEntries"] {
      record := pendingEntry["record"]
      propertyName := pendingEntry["property"]
      if (keepGeometry && propertyName = "geometry")
        continue
      if (record.State.Pending.Has(propertyName) && record.State.Pending[propertyName].Get("transactionId", "") = plan["transactionId"])
        record.State.Pending.Delete(propertyName)
    }
  }

  _checkPositionedDropReadBack(drop) {
    for runtimeRecordId, position in drop.Positions {
      record := this.Cache.GetByRuntimeId(runtimeRecordId)
      current := IsObject(record) ? record.State.Observed["geometry"] : 0
      matched := drop.Exact ? this._valuesEqual(current, position.Target) : this._rectanglesEqual(current, position.Target)
      if (!this._positionedDropMemberStillCurrent(record, drop, runtimeRecordId) || !matched)
        this._markTransactionStale("read-back", record, drop.Resize ? "resize-frame" : "drop-position")
    }
  }
