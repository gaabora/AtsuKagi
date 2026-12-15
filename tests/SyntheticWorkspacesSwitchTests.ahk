#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceService.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesSwitchTests)
else
   Yunit.Use(YunitWindow).Test(SyntheticWorkspacesSwitchTests)

ChangeSyntheticFrameDuringRepair(runtime, samples) {
   samples.SnapshotsByHwnd[101]["geometry"]["left"] := 345
   runtime._handleNativeWindowEvent(Map("type", "geometry", "hwnd", 101))
}

CreateSyntheticWorkspaceSwitchModel() {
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

CreateSyntheticWorkspaceSwitchSnapshot(windowHwnd, overrides:=0) {
   snapshot := Map(
      "hwnd", windowHwnd,
      "pid", windowHwnd + 1000,
      "isHaribolShell", false,
      "executablePath", "C:\Fake\App.exe",
      "executableName", "App.exe",
      "windowClass", "FakeWindow",
      "title", "Window " windowHwnd,
      "normalizedTitle", "Window " windowHwnd,
      "appUserModelId", "",
      "appUserModelIdAvailable", false,
      "appUserModelIdReason", "not set",
      "ownerHwnd", 0,
      "rootOwnerHwnd", windowHwnd,
      "popupHwnd", 0,
      "geometry", Map("left", windowHwnd, "top", 50, "width", 800, "height", 600),
      "monitor", Map("handle", 1),
      "visible", true,
      "minimized", false,
      "maximized", false,
      "fullscreen", false,
      "topmost", false,
      "cloaked", false,
      "responsive", true,
      "stackIndex", windowHwnd,
      "snapshotFailed", false,
      "metadataReadable", true,
      "classification", "managed",
      "classificationReason", "normal controllable top-level window",
      "displayTitle", "Window " windowHwnd,
      "icon", 0,
      "baseColor", "",
      "colorPreset", ""
   )
   if (overrides is Map) {
      for propertyName, propertyValue in overrides
         snapshot[propertyName] := propertyValue
   }
   return snapshot
}

CloneSyntheticWorkspaceSwitchValue(value) {
   if (value is Map) {
      clonedMap := Map()
      for propertyName, propertyValue in value
         clonedMap[propertyName] := CloneSyntheticWorkspaceSwitchValue(propertyValue)
      return clonedMap
   }
   if (value is Array) {
      clonedArray := []
      for item in value
         clonedArray.Push(CloneSyntheticWorkspaceSwitchValue(item))
      return clonedArray
   }
   return value
}

SyntheticWorkspaceSwitchValuesEqual(firstValue, secondValue) {
   if (firstValue is Map) {
      if (!(secondValue is Map) || firstValue.Count != secondValue.Count)
         return false
      for propertyName, propertyValue in firstValue {
         if (!secondValue.Has(propertyName) || !SyntheticWorkspaceSwitchValuesEqual(propertyValue, secondValue[propertyName]))
            return false
      }
      return true
   }
   return firstValue = secondValue
}

SyntheticWorkspaceSwitchGroupContains(groups, firstHwnd, secondHwnd) {
   for groupHwnds in groups {
      firstFound := false
      secondFound := false
      for windowHwnd in groupHwnds {
         firstFound := firstFound || windowHwnd = firstHwnd
         secondFound := secondFound || windowHwnd = secondHwnd
      }
      if (firstFound && secondFound)
         return true
   }
   return false
}

class SyntheticWorkspaceSwitchSnapshotBackendTestDouble {
   __New(snapshots) {
      this.SnapshotsByHwnd := Map()
      for snapshot in snapshots
         this.SetSnapshot(snapshot)
      this.FullReadCount := 0
      this.SingleReadCount := 0
      this.CloseCount := 0
   }

   SetSnapshot(snapshot) {
      this.SnapshotsByHwnd[snapshot["hwnd"]] := snapshot
   }

   ReadTopLevelWindowSnapshots() {
      this.FullReadCount += 1
      snapshots := []
      for windowHwnd, snapshot in this.SnapshotsByHwnd
         snapshots.Push(snapshot)
      return snapshots
   }

   ReadWindowSnapshot(windowHwnd) {
      this.SingleReadCount += 1
      return this.SnapshotsByHwnd.Has(windowHwnd) ? this.SnapshotsByHwnd[windowHwnd] : 0
   }

   ReadFocusSnapshot(windowHwnd, cachedStackIndex) => this.ReadWindowSnapshot(windowHwnd)

   Close() {
      this.CloseCount += 1
   }
}

class SyntheticWorkspaceClassifiedSwitchSnapshotBackend extends SyntheticWorkspaceSwitchSnapshotBackendTestDouble {
   __New(snapshots) {
      this.Classifier := WindowsSyntheticWorkspaceWindowBackend(0, 0, 900)
      this.OnFullRead := 0
      this.OnSingleRead := 0
      super.__New(snapshots)
   }

   SetSnapshot(snapshot) {
      classification := this.Classifier.ClassifySnapshot(snapshot)
      snapshot["classification"] := classification["class"]
      snapshot["classificationReason"] := classification["reason"]
      super.SetSnapshot(snapshot)
   }

   ReadTopLevelWindowSnapshots() {
      snapshots := super.ReadTopLevelWindowSnapshots()
      if (IsObject(this.OnFullRead))
         this.OnFullRead.Call()
      return snapshots
   }

   ReadWindowSnapshot(windowHwnd) {
      snapshot := super.ReadWindowSnapshot(windowHwnd)
      if (IsObject(this.OnSingleRead)) {
         snapshot := CloneSyntheticWorkspaceSwitchValue(snapshot)
         this.OnSingleRead.Call()
      }
      return snapshot
   }

   ReadReconciliationWindowSnapshots() {
      return this.ReadTopLevelWindowSnapshots()
   }
}

class SyntheticWorkspaceQueuedSwitchEventService extends WindowsSyntheticWorkspaceWindowEventService {
   Start(eventCallback, reconciliationCallback) {
      this._eventCallback := eventCallback
      this._reconciliationCallback := reconciliationCallback
      this._isRunning := true
      return true
   }

   _isChildWindow(windowHwnd) => false

   _scheduleEventDrain() {
      if (this._isRunning && !this._drainingEvents && this._pendingEvents.Length && this._eventDeliveryError = "")
         this._eventDrainScheduled := true
   }

   RequestReconciliation() => true
}

class SyntheticWorkspaceThrowingDiagnostics {
   Now() {
      throw Error("test diagnostic clock failure")
   }

   Write(*) {
      throw Error("test diagnostic sink failure")
   }
}

class SyntheticWorkspaceFailingCompletionBackend extends SyntheticWorkspacePlacementBackendTestDouble {
   CompleteTransaction(transactionId) {
      throw Error("test completion cleanup failure")
   }
}

class SyntheticWorkspaceBusyActivationEvents {
   __New() {
      this.RequestCount := 0
   }
   Start(eventCallback, reconciliationCallback) => true
   Stop() => true
   SetReconciliationPaused(paused) => true
   RequestReconciliation() {
      this.RequestCount += 1
      return true
   }
}

class SyntheticWorkspacePlacementBackendTestDouble {
   __New() {
      this.StartCount := 0
      this.ApplyCount := 0
      this.VerifyCount := 0
      this.RollbackCount := 0
      this.EmergencyCount := 0
      this.CloseCount := 0
      this.CoverColor := ""
      this.ForegroundHwnd := 0
      this.OverviewFocusRequests := []
      this.AcceptOverviewFocus := true
      this.PendingSeen := false
      this.VerifyResults := []
      this.VerifyErrors := []
      this.LastVerificationError := ""
      this.LastPlan := 0
      this.OnApply := 0
      this.OnVerify := 0
      this.ExternalChangeOnApplyCount := 0
      this.ExternalChangeHwnd := 0
      this.ExternalChangeProperty := ""
      this.ExternalChangeValue := 0
      this.SkippedExternalRollback := false
      this.SnapshotBackend := 0
      this.ThrowOnEmergency := false
      this.StackValid := true
   }

   Start() {
      this.StartCount += 1
      return true
   }

   SetCoverColor(color) {
      this.CoverColor := color
   }

   ApplyPlan(plan) {
      this.ApplyCount += 1
      this.LastPlan := plan
      this.PendingSeen := plan["pendingEntries"].Length > 0
      for pendingEntry in plan["pendingEntries"] {
         if (!pendingEntry["record"].State.Pending.Has(pendingEntry["property"]))
            this.PendingSeen := false
      }
      for windowPlan in plan["windows"] {
         record := windowPlan["record"]
         for propertyName in ["geometry", "topmost", "minimized"] {
            applyFlag := "apply" StrTitle(propertyName)
            if (windowPlan.Get(applyFlag, false))
               record.State.Observed[propertyName] := CloneSyntheticWorkspaceSwitchValue(windowPlan["target"][propertyName])
            if (IsObject(this.SnapshotBackend) && windowPlan.Get(applyFlag, false))
               this.SnapshotBackend.SnapshotsByHwnd[record.Hwnd][propertyName] := CloneSyntheticWorkspaceSwitchValue(windowPlan["target"][propertyName])
         }
      }
      if (!plan.Get("preserveForeground", false))
         this.ForegroundHwnd := plan["focusHwnd"]
      if (this.ExternalChangeOnApplyCount = this.ApplyCount) {
         for windowPlan in plan["windows"] {
            if (windowPlan["hwnd"] = this.ExternalChangeHwnd)
               windowPlan["record"].State.Observed[this.ExternalChangeProperty] := CloneSyntheticWorkspaceSwitchValue(this.ExternalChangeValue)
         }
      }
      if (IsObject(this.OnApply))
         this.OnApply.Call(plan, this)
      return Map("success", true, "unsafeStack", false, "reason", "")
   }

   VerifyPlan(plan) {
      this.VerifyCount += 1
      if (IsObject(this.OnVerify))
         this.OnVerify.Call(plan, this)
      this.LastVerificationError := this.VerifyErrors.Length ? this.VerifyErrors.RemoveAt(1) : ""
      return this.VerifyResults.Length ? this.VerifyResults.RemoveAt(1) : true
   }

   RollbackPlan(plan) {
      this.RollbackCount += 1
      for windowPlan in plan["windows"] {
         record := windowPlan["record"]
         for propertyName in ["geometry", "topmost", "minimized"] {
            applyFlag := "apply" StrTitle(propertyName)
            if (!windowPlan.Get(applyFlag, false))
               continue
            if (SyntheticWorkspaceSwitchValuesEqual(record.State.Observed[propertyName], windowPlan["target"][propertyName]))
               record.State.Observed[propertyName] := CloneSyntheticWorkspaceSwitchValue(windowPlan["prior"][propertyName])
            else
               this.SkippedExternalRollback := true
         }
      }
      return true
   }

   EmergencyRestore(records) {
      this.EmergencyCount += 1
      if (this.ThrowOnEmergency)
         throw Error("simulated emergency cleanup failure")
      return true
   }

   VerifyStackPlan(plan) {
      return this.StackValid
   }

   RepairRecoveredUnsupported(records) {
   }

   IsInternalWindow(windowHwnd) {
      return false
   }

   GetForegroundHwnd() {
      return this.ForegroundHwnd
   }

   TryRestoreOverviewFocus(windowHwnd, expectedPid, expectedForegroundHwnd) {
      this.OverviewFocusRequests.Push(windowHwnd)
      if (!this.AcceptOverviewFocus || expectedForegroundHwnd != this.ForegroundHwnd)
         return false
      this.ForegroundHwnd := windowHwnd
      return true
   }

   Close() {
      this.CloseCount += 1
      return true
   }
}

class SyntheticWorkspaceDelayedPlacementBackendTestDouble extends SyntheticWorkspacePlacementBackendTestDouble {
   __New() {
      super.__New()
      this.WaitCount := 0
      this.SampleCount := 0
      this.MaxSamples := 3
      this.OnWait := 0
   }

   WaitForPlan(plan, continueCallback) {
      this.WaitCount += 1
      loop this.MaxSamples {
         this.SampleCount += 1
         verified := this.VerifyPlan(plan)
         if (IsObject(this.OnWait))
            this.OnWait.Call(plan, this)
         if (!continueCallback.Call())
            return false
         if (verified)
            return true
      }
      return false
   }
}

class SyntheticWorkspaceNativeWaitBackendDouble extends SyntheticWorkspacePlacementBackendTestDouble {
   WaitForPlan(plan, continueCallback) => WindowsSyntheticWorkspacePlacementBackend.Prototype.WaitForPlan.Call(this, plan, continueCallback)

   _verificationFailed(reason) {
      this.LastVerificationError := reason
      return false
   }
}

class SyntheticWorkspaceBatchSnapshotBackend extends SyntheticWorkspaceClassifiedSwitchSnapshotBackend {
   __New(snapshots) {
      super.__New(snapshots)
      this.BatchCount := 0
      this.BatchSizes := []
      this.OnBatch := 0
   }

   ReadWindowSnapshots(windowHwnds) {
      this.BatchCount += 1
      this.BatchSizes.Push(windowHwnds.Length)
      if (IsObject(this.OnBatch))
         this.OnBatch.Call()
      results := Map()
      for windowHwnd in windowHwnds
         results[windowHwnd] := this.SnapshotsByHwnd.Get(windowHwnd, 0)
      return results
   }
}

class SyntheticWorkspacePreflightRefusalBackend extends SyntheticWorkspacePlacementBackendTestDouble {
   Refuse := true
   PreflightCount := 0

   PreflightPlan(plan) {
      this.PreflightCount += 1
      return Map("success", !this.Refuse, "reason", "operation=preflight property=frame runtime=test-window")
   }
}

class SyntheticWorkspaceConfirmedRollbackBackend extends SyntheticWorkspacePlacementBackendTestDouble {
   ConfirmRollback := true
   RollbackPlan(plan) {
      result := super.RollbackPlan(plan)
      plan["rollbackConfirmed"] := this.ConfirmRollback
      return result
   }
}

class SyntheticWorkspacesSwitchTests {
   T_ConfirmedRollbackAllowsTheNextSwitchWithoutSavingTheFailedRequest() {
      for confirmed in [false, true] {
         model := CreateSyntheticWorkspaceSwitchModel()
         samples := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(101)])
         placement := SyntheticWorkspaceConfirmedRollbackBackend()
         placement.ConfirmRollback := confirmed
         placement.VerifyResults := [false, false]
         runtime := SyntheticWorkspaceRuntime(model, samples, 0, 0, placement)
         runtime.Start()
         try {
            before := model.GetActiveWorkspaceId()
            destination := model.GetWorkspaceIdForSlot("e")
            failure := 0
            try runtime.SwitchWorkspace(destination)
            catch Error as operationError
               failure := operationError
            Yunit.assert(IsObject(failure) && placement.RollbackCount = 1 && model.GetActiveWorkspaceId() = before && !model.GetRevision())
            Yunit.assert(runtime.IsSwitchingEnabled() = confirmed, "a generic rollback boolean is not enough to resume")
            if (confirmed) {
               Yunit.assert(failure.Extra = "workspace-request-restored" && runtime.LastSwitchError = "")
               Yunit.assert(runtime.SwitchWorkspace(destination) && model.GetActiveWorkspaceId() = destination)
            }
         } finally runtime.Stop()
      }
   }

   T_PreflightRefusalKeepsTheNextUserSwitchAvailable() {
      model := CreateSyntheticWorkspaceSwitchModel()
      samples := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(101)])
      placement := SyntheticWorkspacePreflightRefusalBackend()
      runtime := SyntheticWorkspaceRuntime(model, samples, 0, 0, placement)
      runtime.Start()
      try {
         before := model.GetActiveWorkspaceId()
         destination := model.GetWorkspaceIdForSlot("e")
         refused := false
         try runtime.SwitchWorkspace(destination)
         catch ValueError as refusedError
            refused := refusedError.Extra = "workspace-request-changed"
         Yunit.assert(refused && placement.PreflightCount = 2 && !placement.ApplyCount && !placement.RollbackCount)
         Yunit.assert(runtime.IsSwitchingEnabled() && model.GetActiveWorkspaceId() = before && runtime.LastSwitchError = "")
         placement.Refuse := false
         Yunit.assert(runtime.SwitchWorkspace(destination) && placement.ApplyCount = 1 && model.GetActiveWorkspaceId() = destination)
      } finally runtime.Stop()
   }

   T_StackRepairAcceptsExternalGeometryWithoutWritingItBack() {
      model := CreateSyntheticWorkspaceSwitchModel()
      samples := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(101, Map("pid", 1101))])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, samples, 0, 0, placement)
      runtime.Start()
      try {
         runtime._repairingWorkspaceStack := true
         placement.OnApply := (plan, backend) => ChangeSyntheticFrameDuringRepair(runtime, samples)
         Yunit.assert(runtime._runSwitchTransaction(model.GetActiveWorkspaceId(), Map(), true))
         Yunit.assert(runtime.IsSwitchingEnabled() && placement.ApplyCount = 1 && !placement.RollbackCount)
         Yunit.assert(!placement.LastPlan["windows"][1]["applyGeometry"] && runtime.Cache.GetByHwnd(101).State.Observed["geometry"]["left"] = 345)
      } finally {
         runtime._repairingWorkspaceStack := false
         runtime.Stop()
      }
   }

   T_CachedSwitchRechecksManagedWindowsAndFallsBackOnIdentityChange() {
      for reuseHandle in [false, true] {
         model := CreateSyntheticWorkspaceSwitchModel()
         samples := [CreateSyntheticWorkspaceSwitchSnapshot(101), CreateSyntheticWorkspaceSwitchSnapshot(102)]
         Loop 500
            samples.Push(CreateSyntheticWorkspaceSwitchSnapshot(1000 + A_Index, Map("classification", "ignored", "classificationReason", "window is hidden", "visible", false)))
         snapshots := SyntheticWorkspaceBatchSnapshotBackend(samples)
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         events := SyntheticWorkspaceQueuedSwitchEventService()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
         runtime.Start()
         try {
            destination := model.GetWorkspaceIdForSlot("e")
            runtime.Cache.GetByHwnd(102).AssignWorkspace(destination)
            if (reuseHandle)
               snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(102, Map("pid", 4500)))
            Yunit.assert(runtime.SwitchWorkspace(destination))
            Yunit.assert(snapshots.FullReadCount = (reuseHandle ? 2 : 1), "only a changed identity needs the full discovery pass")
            Yunit.assert(snapshots.BatchCount = 2 && placement.ApplyCount = 1, "read the bounded set before planning and again after placement")
            Yunit.assert(snapshots.BatchSizes[1] = 2 && snapshots.BatchSizes[2] = 2 && runtime.Cache.Count() = 502, "keep excluded windows cached without reading their placement metadata")
         } finally runtime.Stop()
      }
   }

   T_CachedSwitchKeepsTheFastPathWhenOnlyTitlesChange() {
      model := CreateSyntheticWorkspaceSwitchModel()
      samples := [CreateSyntheticWorkspaceSwitchSnapshot(101), CreateSyntheticWorkspaceSwitchSnapshot(102)]
      snapshots := SyntheticWorkspaceBatchSnapshotBackend(samples)
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      events := SyntheticWorkspaceQueuedSwitchEventService()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      try {
         destination := model.GetWorkspaceIdForSlot("e")
         runtime.Cache.GetByHwnd(102).AssignWorkspace(destination)
         ; Editors and browsers change titles all the time. A title event also leaves identity work pending.
         snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(102, Map("title", "Renamed project - Editor", "executablePath", "C:\Apps\Editor\editor.exe")))
         runtime._eventIdentityUpdatesPending := true
         Yunit.assert(runtime.SwitchWorkspace(destination))
         Yunit.assert(snapshots.FullReadCount = 1, "a title change must not start a full desktop scan")
         Yunit.assert(runtime.Cache.GetByHwnd(102).Title = "Renamed project - Editor" && !runtime._eventIdentityUpdatesPending, "the cached path updates the title and resolves identities")
         snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(101, Map("windowClass", "OtherClass")))
         Yunit.assert(runtime.SwitchWorkspace(model.GetWorkspaceIdForSlot("n")))
         Yunit.assert(snapshots.FullReadCount = 2, "a structural change still needs a full scan")
      } finally runtime.Stop()
   }

   T01_SuccessCommitsOnlyAfterApplyAndVerify() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      sourceWorkspaceId := model.GetActiveWorkspaceId()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(101), CreateSyntheticWorkspaceSwitchSnapshot(102)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      placementBackend.ForegroundHwnd := 101
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      Yunit.assert(placementBackend.CoverColor = "49A84A", "startup should use the current slot color")
      model.GetWorkspace(destinationWorkspaceId).CustomColor := "2468AC"
      runtime._notifyStateChanged()
      Yunit.assert(placementBackend.CoverColor = "49A84A", "editing an inactive workspace must not change the cover")
      runtime.Cache.GetByHwnd(102).AssignWorkspace(destinationWorkspaceId)
      placementBackend.OnVerify := (plan, backend) => Yunit.assert(backend.CoverColor = "49A84A", "the cover must not show the destination before verification")
      runtime.SwitchWorkspace(destinationWorkspaceId)
      Yunit.assert(placementBackend.CoverColor = "2468AC", "a verified switch should use the committed custom color")
      Yunit.assert(model.GetActiveWorkspaceId() = destinationWorkspaceId && model.GetRevision() = 1, "verified switch should commit the destination and one revision")
      Yunit.assert(placementBackend.ApplyCount = 1 && placementBackend.VerifyCount = 1 && placementBackend.PendingSeen, "switch should apply and verify once with pending state visible during apply")
      Yunit.assert(runtime.Cache.GetByHwnd(101).State.Pending.Count = 0 && runtime.Cache.GetByHwnd(102).State.Pending.Count = 0, "successful switch should clear pending state")
      Yunit.assert(sourceWorkspaceId != destinationWorkspaceId && placementBackend.LastPlan["focusHwnd"] = 102, "destination fallback should receive focus")
      model.GetWorkspace(destinationWorkspaceId).CustomColor := ""
      runtime._notifyStateChanged()
      Yunit.assert(placementBackend.CoverColor = "D48A33", "a committed reset should restore the active slot color")
      runtime.Stop()
   }

   T01b_PresentCommittedDesktopAfterCleanupBeforeSave() {
      model := CreateSyntheticWorkspaceSwitchModel()
      destination := model.GetWorkspaceIdForSlot("e")
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(103)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      record := runtime.Cache.GetByHwnd(103)
      record.AssignWorkspace(destination)
      events := []
      placement.OnVerify := (*) => events.Push("verify")
      placement.DefineProp("CompleteTransaction", {Call: (*) => events.Push("cleanup:" model.GetRevision())})
      runtime.Persistence := {ResolveWindows: (*) => false, Save: (store, immediate) => events.Push("save:" immediate ":" runtime.IsBusy()), Close: (*) => true}
      present() {
         events.Push("present:" runtime.Model.GetActiveWorkspaceId() ":" runtime.IsBusy() ":" record.State.Pending.Count)
         throw Error("test presentation failure")
      }
      Yunit.Assert(runtime.FocusWorkspaceWindow(record.RuntimeRecordId, 0, present), "a visual callback error must not fail the verified selection")
      Yunit.Assert(events.Length = 4 && events[1] = "verify" && events[2] = "cleanup:1" && events[3] = "present:" destination ":1:0" && events[4] = "save:1:1",
         "verify and commit, clear pending state, then present and save while still busy")
      Yunit.Assert(!runtime.IsBusy() && runtime.IsSwitchingEnabled() && snapshots.SingleReadCount > 0)
      events.Length := 0
      placement.VerifyResults := [false, false]
      failed := false
      try runtime.SwitchWorkspace(model.GetWorkspaceIdForSlot("n"), 0, present)
      catch Error
         failed := true
      Yunit.Assert(failed && model.GetActiveWorkspaceId() = destination && model.GetRevision() = 1)
      Yunit.Assert(events.Length = 3 && events[1] = "verify" && events[2] = "verify" && events[3] = "cleanup:1", "a refused switch must not present or save")
      runtime.Stop()
   }

   T02_FailedVerificationKeepsCommittedWorkspaceAndRollsBack() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      sourceWorkspaceId := model.GetActiveWorkspaceId()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(201), CreateSyntheticWorkspaceSwitchSnapshot(202)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      placementBackend.VerifyResults := [false, false]
      placementBackend.ForegroundHwnd := 201
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      runtime.Cache.GetByHwnd(202).AssignWorkspace(destinationWorkspaceId)
      switchError := 0
      try runtime.SwitchWorkspace(destinationWorkspaceId)
      catch Error as caughtError
         switchError := caughtError
      Yunit.assert(IsObject(switchError) && model.GetActiveWorkspaceId() = sourceWorkspaceId && model.GetRevision() = 0, "failed verification must keep the prior committed workspace")
      Yunit.assert(placementBackend.CoverColor = "49A84A", "a failed switch must keep the committed cover color")
      Yunit.assert(placementBackend.ApplyCount = 2 && placementBackend.RollbackCount = 1, "failed switch should use one repair pass and one rollback")
      runtime.Stop()
   }

   T03_UnexpectedCreateEventCausesOneReplan() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(301), CreateSyntheticWorkspaceSwitchSnapshot(302)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      runtime.Cache.GetByHwnd(302).AssignWorkspace(destinationWorkspaceId)
      placementBackend.OnApply := (plan, backend) => SyntheticWorkspaceSwitchEmitUnexpectedCreate(runtime, snapshotBackend, placementBackend)
      runtime.SwitchWorkspace(destinationWorkspaceId)
      Yunit.assert(placementBackend.ApplyCount = 2 && runtime.Cache.HasHwnd(303), "one unexpected create event should make the transaction refresh and replan once")
      Yunit.assert(model.GetActiveWorkspaceId() = destinationWorkspaceId, "repaired transaction should commit only after its second verification")
      runtime.Stop()
   }

   T04_RollbackDoesNotOverwriteNewerExternalGeometry() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(401), CreateSyntheticWorkspaceSwitchSnapshot(402)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      placementBackend.VerifyResults := [false, false]
      placementBackend.ExternalChangeOnApplyCount := 2
      placementBackend.ExternalChangeHwnd := 402
      placementBackend.ExternalChangeProperty := "geometry"
      placementBackend.ExternalChangeValue := Map("left", 999, "top", 77, "width", 640, "height", 480)
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      destinationRecord := runtime.Cache.GetByHwnd(402)
      destinationRecord.AssignWorkspace(destinationWorkspaceId)
      destinationRecord.State.Desired["geometry"] := Map("left", 500, "top", 60, "width", 700, "height", 500)
      try runtime.SwitchWorkspace(destinationWorkspaceId)
      Yunit.assert(placementBackend.SkippedExternalRollback && destinationRecord.State.Observed["geometry"]["left"] = 999, "rollback should skip a property that no longer matches the transaction target")
      runtime.Stop()
   }

   T05_OwnerAndDialogStayInOneStackGroup() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      dialogOverrides := Map("ownerHwnd", 501, "rootOwnerHwnd", 501, "classification", "owned-dialog", "classificationReason", "window follows its root owner", "stackIndex", 1)
      rootOverrides := Map("stackIndex", 2)
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(501, rootOverrides), CreateSyntheticWorkspaceSwitchSnapshot(502, dialogOverrides)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      runtime.Cache.GetByHwnd(501).AssignWorkspace(destinationWorkspaceId)
      runtime.Cache.GetByHwnd(502).AssignWorkspace(destinationWorkspaceId)
      runtime.SwitchWorkspace(destinationWorkspaceId)
      Yunit.assert(SyntheticWorkspaceSwitchGroupContains(placementBackend.LastPlan["activeGroups"], 501, 502), "root owner and its dialog should be one active stacking group")
      runtime.Stop()
   }

   T06_SessionFocusHistoryRestoresLastValidWindow() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(601), CreateSyntheticWorkspaceSwitchSnapshot(602), CreateSyntheticWorkspaceSwitchSnapshot(603)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      placementBackend.ForegroundHwnd := 601
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      secondRecord := runtime.Cache.GetByHwnd(602)
      thirdRecord := runtime.Cache.GetByHwnd(603)
      secondRecord.AssignWorkspace(destinationWorkspaceId)
      thirdRecord.AssignWorkspace(destinationWorkspaceId)
      model.GetWorkspace(destinationWorkspaceId).FocusHistory := [thirdRecord.RuntimeRecordId, secondRecord.RuntimeRecordId]
      runtime.SwitchWorkspace(destinationWorkspaceId)
      Yunit.assert(placementBackend.LastPlan["focusHwnd"] = 603, "session runtime focus history should select its newest valid destination window")
      runtime.Stop()
   }

   T07_MissingFocusEntryUsesSafeStackFallback() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      firstDestinationOverrides := Map("stackIndex", 2)
      secondDestinationOverrides := Map("stackIndex", 3)
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(701), CreateSyntheticWorkspaceSwitchSnapshot(702, firstDestinationOverrides), CreateSyntheticWorkspaceSwitchSnapshot(703, secondDestinationOverrides)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      runtime.Cache.GetByHwnd(702).AssignWorkspace(destinationWorkspaceId)
      runtime.Cache.GetByHwnd(703).AssignWorkspace(destinationWorkspaceId)
      model.GetWorkspace(destinationWorkspaceId).FocusHistory := ["missing-runtime-id"]
      runtime.SwitchWorkspace(destinationWorkspaceId)
      Yunit.assert(placementBackend.LastPlan["focusHwnd"] = 702, "missing focus history should use the first safe destination window by observed stack")
      runtime.Stop()
   }

   T08_MoveActionsKeepOwnerGroupAndUseTheSameTransaction() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      sourceWorkspaceId := model.GetActiveWorkspaceId()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      dialogOverrides := Map("ownerHwnd", 801, "rootOwnerHwnd", 801, "classification", "owned-dialog", "classificationReason", "window follows its root owner")
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(801), CreateSyntheticWorkspaceSwitchSnapshot(802, dialogOverrides)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      runtime.MoveWindowToWorkspace(destinationWorkspaceId, 802)
      Yunit.assert(model.GetActiveWorkspaceId() = sourceWorkspaceId && runtime.Cache.GetByHwnd(801).WorkspaceId = destinationWorkspaceId && runtime.Cache.GetByHwnd(802).WorkspaceId = destinationWorkspaceId, "move should assign the complete owner group without switching")
      runtime.MoveWindowAndSwitchWorkspace(destinationWorkspaceId, 801)
      Yunit.assert(model.GetActiveWorkspaceId() = destinationWorkspaceId && placementBackend.ApplyCount = 2, "move-and-switch should use the guarded transaction and commit the destination")
      runtime.Stop()
   }

   T09_SuspendEmergencyAndResumeUseSafeCleanup() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(901)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      Yunit.assert(runtime.PrepareForSuspend() && !runtime.IsSwitchingEnabled() && placementBackend.EmergencyCount = 1, "suspend should restore windows before switching is disabled")
      Yunit.assert(runtime.ResumeAfterSuspend() && runtime.IsSwitchingEnabled() && snapshotBackend.FullReadCount >= 2, "resume should rebuild the cache before switching is enabled")
      Yunit.assert(runtime.RestoreAllWindows() && !runtime.IsSwitchingEnabled() && placementBackend.EmergencyCount = 2, "emergency restore should stay available and disable further switching")
      runtime.Stop()
      Yunit.assert(placementBackend.CloseCount = 1 && snapshotBackend.CloseCount = 1, "stop should clean both placement and snapshot backends")
   }

   T10_SourceKeepsPortableBoundaryHelperCleanupAndTrayPath() {
      global Yunit
      runtimeSource := ReadRepoFile("plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk")
      placementSource := ReadRepoFile("plugins\SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk")
      helperSource := ReadRepoFile("plugins\SyntheticWorkspaces\Windows\OffscreenHelper.ahk")
      pluginSource := ReadRepoFile("plugins\SyntheticWorkspaces.ahk")
      serviceSource := ReadRepoFile("plugins\SyntheticWorkspaces\WorkspaceService.ahk")
      appSource := ReadRepoFile("includes\AKApp.ahk")
      Yunit.assert(!RegExMatch(runtimeSource, "i)\b(?:WinGet\w*|WinMove|DllCall)\b"), "portable switch runtime should not call Windows APIs")
      AssertSourceContainsAll(placementSource, ['Gui("+ToolWindow -Caption +E0x08000000"', "SetWindowPos", "RollbackPlan(plan)", "RemoveAllCovers()", "OFFSCREEN_HELPER_TIMEOUT_MS := 500", "ProcessClose(helperPid)"], "Windows placement and cleanup contract")
      AssertSourceContainsAll(helperSource, ["#SingleInstance Off", "SWP_NOSENDCHANGING", "SetWindowPos"], "bounded offscreen helper contract")
      AssertSourceContains(ReadRepoFile("plugins\SyntheticWorkspaces\SettingsDescriptor.ahk"), '"trayLabel", "Restore synthetic workspace windows"', "plugin descriptor emergency action")
      AssertSourceContainsAll(pluginSource, ["BeforeAppSuspend()", "AfterAppResume()"], "plugin emergency lifecycle contract")
      AssertSourceContainsAll(serviceSource, ["PrepareForSuspend()", "ResumeAfterSuspend()", "RestoreAllSyntheticWorkspaceWindows()"], "service recovery delegation contract")
      AssertSourceContainsAll(appSource, ['_runPluginLifecycleHook("BeforeAppSuspend")', '_runPluginLifecycleHook("AfterAppResume")', "_trayActionByLabel"], "unsuspended generic tray and suspend hook contract")
   }

   T11_ActivatingAnInactiveWindowSwitchesToItsWorkspace() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1101), CreateSyntheticWorkspaceSwitchSnapshot(1102)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      placementBackend.ForegroundHwnd := 1102
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      destinationRecord := runtime.Cache.GetByHwnd(1102)
      destinationRecord.AssignWorkspace(destinationWorkspaceId)
      runtime._handleNativeWindowEvent(Map("type", "activate", "hwnd", 1102, "eventTime", 10))
      Yunit.assert(model.GetActiveWorkspaceId() = destinationWorkspaceId && placementBackend.LastPlan["focusHwnd"] = 1102, "activating an inactive managed window should switch through the guarded transaction and keep that window focused")
      runtime.Stop()
   }

   T12_RepairKeepsOriginalTopmostAndFullscreenIntent() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1201, Map("topmost", true, "fullscreen", true)), CreateSyntheticWorkspaceSwitchSnapshot(1202)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      placementBackend.SnapshotBackend := snapshotBackend
      placementBackend.VerifyResults := [false, true]
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      destinationId := model.GetWorkspaceIdForSlot("e")
      runtime.Cache.GetByHwnd(1202).AssignWorkspace(destinationId)
      runtime.SwitchWorkspace(destinationId)
      sourceRecord := runtime.Cache.GetByHwnd(1201)
      Yunit.assert(!snapshotBackend.SnapshotsByHwnd[1201]["topmost"] && snapshotBackend.SnapshotsByHwnd[1201]["minimized"], "native-like snapshots must reflect the first pass changes")
      Yunit.assert(sourceRecord.State.Desired["topmost"] && sourceRecord.State.Desired["fullscreen"] && !sourceRecord.State.Desired["minimized"], "repair must not turn temporary cleared topmost or minimized state into saved intent")
      runtime.Stop()
   }

   T13_NestedMoveCannotChangeAssignmentDuringApply() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1301)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      sourceId := model.GetActiveWorkspaceId()
      destinationId := model.GetWorkspaceIdForSlot("e")
      placementBackend.OnApply := (plan, backend) => SyntheticWorkspaceSwitchAttemptNestedMove(runtime, destinationId)
      runtime.SwitchWorkspace(sourceId)
      Yunit.assert(runtime.Cache.GetByHwnd(1301).WorkspaceId = sourceId, "a rejected nested move must not change assignment before guard validation")
      runtime.Stop()
   }

   T14_EmergencyFailureDisablesSwitchingAndStillClosesBackend() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1401)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      placementBackend.ThrowOnEmergency := true
      try runtime.RestoreAllWindows()
      Yunit.assert(!runtime.IsSwitchingEnabled(), "emergency cleanup failure must leave switching disabled")
      try runtime.Stop()
      Yunit.assert(placementBackend.CloseCount = 1 && snapshotBackend.CloseCount = 1, "cleanup failure must not skip closing placement or snapshot backends")
   }

   T15_ReconcileRepairsBrokenStackWithoutRefocusingValidStack() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1501)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      runtime._handleNativeWindowEvent(Map("type", "stack", "hwnd", 1501))
      runtime.Reconcile()
      Yunit.assert(placementBackend.ApplyCount = 1, "delayed expected stack events must not cause an endless repair and focus loop")
      placementBackend.StackValid := false
      runtime.Reconcile()
      Yunit.assert(placementBackend.ApplyCount = 2, "a broken stack should receive one guarded repair")
      runtime.Stop()
   }

   LatestUserSwitchRunsAfterBackgroundRepair() {
      model := CreateSyntheticWorkspaceSwitchModel()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1502)])
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      service := SyntheticWorkspaceService(model, runtime)
      service.Start()
      try {
         currentWorkspace := model.GetActiveWorkspaceId()
         runtime.SwitchWorkspace(currentWorkspace)
         placement.StackValid := false
         accepted := []
         placement.OnApply := (plan, backend) => backend.ApplyCount = 2 && (accepted.Push(service.SwitchSyntheticWorkspace("e")), accepted.Push(service.SwitchSyntheticWorkspace("w")))
         runtime._repairWorkspaceStack()
         Yunit.assert(accepted.Length = 2 && accepted[1] && accepted[2])
         Yunit.assert(placement.ApplyCount = 3 && model.GetActiveWorkspaceId() = model.GetWorkspaceIdForSlot("w"), "repair must finish first and apply only the latest user request")
         history := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "switch.queued")
         Yunit.assert(history.Length = 2 && history[1]["details"]["result"] = "queued" && history[2]["details"]["result"] = "replaced")
      } finally service.Stop()
   }

   BackgroundRepairWaitsWhileTheOverviewIsOpen() {
      model := CreateSyntheticWorkspaceSwitchModel()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1504)])
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      try {
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         applies := placement.ApplyCount
         placement.StackValid := false
         runtime.SetOverviewOpen(true)
         runtime._requestStackRepair(true, "reconcile-role-changed")
         runtime._repairWorkspaceStack()
         Yunit.assert(placement.ApplyCount = applies && runtime._stackRepairRequested, "an open overview keeps the repair request without running it")
         runtime.SetOverviewOpen(false)
         runtime._repairWorkspaceStack()
         Yunit.assert(placement.ApplyCount = applies + 1 && !runtime._stackRepairRequested && runtime.IsSwitchingEnabled(), "the repair runs once after the overview closes")
         plan := placement.LastPlan
         Yunit.assert(plan["backgroundRepair"] && plan["preserveForeground"], "a background repair plan does not own focus")
      } finally runtime.Stop()
   }

   FailedBackgroundRepairDiscardsTheQueuedSwitch() {
      model := CreateSyntheticWorkspaceSwitchModel()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1503)])
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      try {
         currentWorkspace := model.GetActiveWorkspaceId()
         runtime.SwitchWorkspace(currentWorkspace)
         placement.StackValid := false
         placement.VerifyResults := [false, false]
         placement.OnApply := (plan, backend) => runtime.RequestWorkspaceSwitch(model.GetWorkspaceIdForSlot("e"))
         runtime._repairWorkspaceStack()
         Yunit.assert(placement.ApplyCount = 3 && !runtime.IsSwitchingEnabled() && runtime._queuedRepairSwitch = "")
         Yunit.assert(model.GetActiveWorkspaceId() = currentWorkspace, "repair failure must not start a later move")
      } finally runtime.Stop()
   }

   T16_DialogFocusUsesRootHistoryAndUnsupportedFocusIsIgnored() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      dialogOverrides := Map("ownerHwnd", 1601, "rootOwnerHwnd", 1601, "classification", "owned-dialog", "classificationReason", "owned dialog")
      unsupportedOverrides := Map("classification", "unsupported", "classificationReason", "not responding", "responsive", false)
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1601), CreateSyntheticWorkspaceSwitchSnapshot(1602, dialogOverrides), CreateSyntheticWorkspaceSwitchSnapshot(1603, unsupportedOverrides)])
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend)
      runtime.Start()
      runtime._handleNativeWindowEvent(Map("type", "activate", "hwnd", 1602, "eventTime", 10))
      runtime._handleNativeWindowEvent(Map("type", "activate", "hwnd", 1603, "eventTime", 20))
      history := model.GetWorkspace(model.GetActiveWorkspaceId()).FocusHistory
      Yunit.assert(history.Length = 1 && history[1] = runtime.Cache.GetByHwnd(1601).RuntimeRecordId, "focus history should contain the manageable root only")
      runtime.Stop()
   }

   T17_RootFocusHistoryResolvesToItsVisibleModalDialog() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      destinationId := model.GetWorkspaceIdForSlot("e")
      rootOverrides := Map("popupHwnd", 1702)
      dialogOverrides := Map("ownerHwnd", 1701, "rootOwnerHwnd", 1701, "classification", "owned-dialog", "classificationReason", "modal dialog", "stackIndex", 1)
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1701, rootOverrides), CreateSyntheticWorkspaceSwitchSnapshot(1702, dialogOverrides)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      runtime.Cache.GetByHwnd(1701).AssignWorkspace(destinationId)
      model.GetWorkspace(destinationId).FocusHistory := [runtime.Cache.GetByHwnd(1701).RuntimeRecordId]
      runtime.SwitchWorkspace(destinationId)
      Yunit.assert(placementBackend.LastPlan["focusHwnd"] = 1702, "root focus history must focus its live owned modal dialog")
      runtime.Stop()
   }

   T18_IgnoredTooltipsDoNotRefocusAndStackRepairPreservesExternalFocus() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      unsupportedOverrides := Map("classification", "unsupported", "classificationReason", "protected window")
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1801), CreateSyntheticWorkspaceSwitchSnapshot(1802, unsupportedOverrides)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      placementBackend.ForegroundHwnd := 1802
      tooltipOverrides := Map("classification", "ignored", "classificationReason", "tooltip")
      snapshotBackend.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(1803, tooltipOverrides))
      runtime._handleNativeWindowEvent(Map("type", "create", "hwnd", 1803))
      runtime.Reconcile()
      Yunit.assert(placementBackend.ApplyCount = 1 && placementBackend.ForegroundHwnd = 1802, "an ignored tooltip must not start a refocusing transaction")
      placementBackend.StackValid := false
      runtime.Reconcile()
      Yunit.assert(placementBackend.LastPlan["preserveForeground"] && placementBackend.ForegroundHwnd = 1802, "repair should preserve focus on an external unsupported window")
      runtime.Stop()
   }

   T19_MoveSavesTheLatestSourceRectangleBeforeReassignment() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshotBackend := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(1901)])
      placementBackend := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshotBackend, 0, 0, placementBackend)
      runtime.Start()
      record := runtime.Cache.GetByHwnd(1901)
      record.State.Desired["geometry"] := Map("left", 40, "top", 40, "width", 800, "height", 600)
      snapshotBackend.SnapshotsByHwnd[1901]["geometry"] := Map("left", 900, "top", 80, "width", 900, "height", 700)
      runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 1901)
      Yunit.assert(record.State.Desired["geometry"]["left"] = 900, "moving an active owner group must save its latest source rectangle before changing assignment")
      runtime.Stop()
   }

   T20_OverviewFocusChoosesOneWindowInTheSwitchTransaction() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2001), CreateSyntheticWorkspaceSwitchSnapshot(2002), CreateSyntheticWorkspaceSwitchSnapshot(2003)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      destinationId := model.GetWorkspaceIdForSlot("e")
      runtime.Cache.GetByHwnd(2002).AssignWorkspace(destinationId)
      runtime.Cache.GetByHwnd(2003).AssignWorkspace(destinationId)
      runtime.FocusWorkspaceWindow(runtime.Cache.GetByHwnd(2003).RuntimeRecordId)
      Yunit.assert(placement.ApplyCount = 1 && placement.VerifyCount = 1 && placement.LastPlan["focusHwnd"] = 2003, "overview focus must be part of one verified switch, not a second focus action")
      Yunit.assert(model.GetActiveWorkspaceId() = destinationId && model.GetRevision() = 1, "the requested window and workspace must commit together")
      runtime.Stop()
   }

   T21_OverviewFocusRestoresOnlyTheRequestedMinimizedGroup() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2101, Map("minimized", true)), CreateSyntheticWorkspaceSwitchSnapshot(2102, Map("minimized", true))])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      placement.SnapshotBackend := snapshots
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtime.FocusWorkspaceWindow(runtime.Cache.GetByHwnd(2101).RuntimeRecordId)
      Yunit.assert(!snapshots.SnapshotsByHwnd[2101]["minimized"] && snapshots.SnapshotsByHwnd[2102]["minimized"], "explicit overview focus must restore the chosen window without restoring another minimized window")
      Yunit.assert(placement.LastPlan["focusHwnd"] = 2101, "the restored requested window must receive transaction focus")
      runtime.Stop()
   }

   T22_OverviewFocusCaptureExcludesInternalWindowsAndUsesFallback() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2201), CreateSyntheticWorkspaceSwitchSnapshot(2202), CreateSyntheticWorkspaceSwitchSnapshot(2203)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.InternalWindowCallback := (windowHwnd) => windowHwnd = 2203
      runtime.Start()
      placement.ForegroundHwnd := 2201
      capturedId := runtime.CaptureOverviewFocus()
      revision := model.GetRevision(), applies := placement.ApplyCount, scans := snapshots.FullReadCount
      placement.ForegroundHwnd := 2203
      Yunit.assert(capturedId != "" && runtime.CaptureOverviewFocus() = "" && !runtime.Cache.HasHwnd(2203), "internal overview windows must never enter focus capture or the runtime cache")
      Yunit.assert(runtime.RestoreOverviewFocus(capturedId) && placement.OverviewFocusRequests[-1] = 2201, "closing requests the captured valid window")
      placement.ForegroundHwnd := 2203
      snapshots.SnapshotsByHwnd.Delete(2201)
      Yunit.assert(runtime.RestoreOverviewFocus(capturedId) && placement.OverviewFocusRequests[-1] = 2202, "a missing captured window uses the safe active workspace fallback")
      Yunit.assert(model.GetRevision() = revision && placement.ApplyCount = applies && snapshots.FullReadCount = scans, "clean close does not commit, place, or scan the desktop")
      runtime.Stop()
   }

   T22b_OverviewClosePreservesExternalFocusAndARefusalLeavesSwitchingAvailable() {
      global Yunit
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2204), CreateSyntheticWorkspaceSwitchSnapshot(2205)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      model := CreateSyntheticWorkspaceSwitchModel()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      captured := runtime.Cache.GetByHwnd(2204).RuntimeRecordId
      scans := snapshots.FullReadCount, applies := placement.ApplyCount, reads := snapshots.SingleReadCount, revision := model.GetRevision()
      placement.ForegroundHwnd := 2205
      Yunit.assert(runtime.RestoreOverviewFocus(captured) && placement.ForegroundHwnd = 2205 && !placement.OverviewFocusRequests.Length && snapshots.SingleReadCount = reads)
      placement.ForegroundHwnd := 0
      placement.AcceptOverviewFocus := false
      Yunit.assert(!runtime.RestoreOverviewFocus(captured) && placement.OverviewFocusRequests.Length = 1 && runtime.IsSwitchingEnabled(), "one declined request cannot disable workspace switching")
      Yunit.assert(snapshots.FullReadCount = scans && placement.ApplyCount = applies && model.GetRevision() = revision && !placement.RollbackCount)
      Yunit.assert(runtime.SwitchWorkspace(model.GetWorkspaceIdForSlot("s")), "the next actual workspace switch can commit")
      runtime.Stop()
   }

   T22c_OverviewCloseRejectsReusedAndMinimizedTargetsAndUnsettledEvents() {
      global Yunit
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2206), CreateSyntheticWorkspaceSwitchSnapshot(2207)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceSwitchModel(), snapshots, 0, 0, placement)
      runtime.Start()
      captured := runtime.Cache.GetByHwnd(2206).RuntimeRecordId
      snapshots.SnapshotsByHwnd[2206]["pid"] += 1
      snapshots.SnapshotsByHwnd[2207]["minimized"] := true
      placement.ForegroundHwnd := 0
      Yunit.assert(!runtime.RestoreOverviewFocus(captured) && !placement.OverviewFocusRequests.Length && runtime.IsSwitchingEnabled(), "neither stale target may receive focus")
      snapshots.SnapshotsByHwnd[2206]["pid"] -= 1
      reads := snapshots.SingleReadCount
      runtime.WindowEventService := {IsQueueSettled: (*) => false}
      Yunit.assert(!runtime.RestoreOverviewFocus(captured) && !placement.OverviewFocusRequests.Length && snapshots.SingleReadCount = reads, "an unsettled native queue skips optional focus without draining or reading")
      runtime.WindowEventService := 0
      runtime.Stop()
   }

   T22d_OverviewCloseKeepsOwnerGroupFocusAndChecksTheOwnerBeforeADialog() {
      global Yunit
      root := CreateSyntheticWorkspaceSwitchSnapshot(2208, Map("popupHwnd", 2209))
      dialog := CreateSyntheticWorkspaceSwitchSnapshot(2209, Map("classification", "owned-dialog", "ownerHwnd", 2208, "rootOwnerHwnd", 2208))
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([root, dialog])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceSwitchModel(), snapshots, 0, 0, placement)
      runtime.Start()
      placement.ForegroundHwnd := 0
      captured := runtime.Cache.GetByHwnd(2208).RuntimeRecordId
      Yunit.assert(runtime.RestoreOverviewFocus(captured) && placement.OverviewFocusRequests[-1] = 2209, "a live owned popup stays the focus target of its group")
      root["classification"] := "unsupported"
      placement.ForegroundHwnd := 0
      Yunit.assert(!runtime.RestoreOverviewFocus(captured) && placement.OverviewFocusRequests.Length = 1, "an owned popup cannot bypass a changed root identity or policy")
      runtime.Stop()
   }

   T23_FailedOverviewFocusDoesNotCommitWorkspaceOrHistory() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2301), CreateSyntheticWorkspaceSwitchSnapshot(2302)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      placement.VerifyResults := [false, false]
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      destinationId := model.GetWorkspaceIdForSlot("s")
      runtime.Cache.GetByHwnd(2302).AssignWorkspace(destinationId)
      failed := false
      try runtime.FocusWorkspaceWindow(runtime.Cache.GetByHwnd(2302).RuntimeRecordId)
      catch Error
         failed := true
      Yunit.assert(failed && model.GetActiveWorkspaceId() != destinationId && !model.GetWorkspace(destinationId).FocusHistory.Length, "failed requested focus must not publish its candidate workspace or history")
      Yunit.assert(placement.ApplyCount = 2 && placement.RollbackCount = 1 && !runtime.Cache.GetByHwnd(2302).State.Pending.Count, "requested focus must use the same bounded repair and cleanup")
      runtime.Stop()
   }

   T24_OverviewDropPreservesItsForegroundWindow() {
      global Yunit
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2401)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.ForegroundHwnd := 9000
      runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("w"), 2401, true)
      Yunit.assert(placement.ForegroundHwnd = 9000 && placement.LastPlan["preserveForeground"] && !placement.LastPlan["focusHwnd"], "a drop must not put an application in front of the open overview")
      runtime.Stop()
   }

   T25_IgnoredWindowsShellEventsDoNotCancelTheTransaction() {
      for eventType in ["create", "show", "state", "geometry", "stack", "destroy"] {
         model := CreateSyntheticWorkspaceSwitchModel()
         shell := CreateSyntheticWorkspaceSwitchSnapshot(2502, Map("classification", "shell", "classificationReason", "Windows shell"))
         snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2501), shell])
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
         runtime.Start()
         placement.OnApply := SyntheticWorkspaceSwitchEmitNotification.Bind(runtime, eventType, 2502)
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         Yunit.assert(placement.ApplyCount = 1 && model.GetRevision() = 1, "excluded Windows shell notifications must not cancel a verified switch")
         runtime.Stop()
      }
   }

   T26_UnchangedManagedNotificationsDoNotNeedPendingWrites() {
      for eventType in ["state", "geometry", "show"] {
         model := CreateSyntheticWorkspaceSwitchModel()
         snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2601)])
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
         runtime.Start()
         placement.OnApply := SyntheticWorkspaceSwitchEmitNotification.Bind(runtime, eventType, 2601)
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         Yunit.assert(placement.ApplyCount = 1 && placement.VerifyCount = 1, "a notification without a tracked state change must not trigger repair")
         runtime.Stop()
      }
   }

   T27_ExpectedShowDuringRestoreIsNotANewWindow() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2701, Map("minimized", true))])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      placement.SnapshotBackend := snapshots
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.OnApply := SyntheticWorkspaceSwitchEmitRestoreShow.Bind(runtime, 2701)
      runtime.FocusWorkspaceWindow(runtime.Cache.GetByHwnd(2701).RuntimeRecordId)
      Yunit.assert(placement.ApplyCount = 1 && !snapshots.SnapshotsByHwnd[2701]["minimized"], "restoring a known selected window must accept its expected show notification")
      runtime.Stop()
   }

   T28_ExternalStateChangesStillAbortAndIdentifyTheProperty() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2801)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      placement.SnapshotBackend := snapshots
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.OnApply := (plan, backend) => SyntheticWorkspaceSwitchFlipTopmost(runtime, snapshots, 2801)
      failed := false
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      catch Error
         failed := true
      Yunit.assert(failed && placement.ApplyCount = 2 && !model.GetRevision(), "repeated real state changes must not be committed")
      AssertSourceContainsAll(runtime.LastSwitchError, ["attempt=2", "phase=apply", "event=state", "runtime=runtime-1", "class=managed", "property=topmost"], "state failure details")
      runtime.Stop()
   }

   T29_ExternalGeometryStillUsesOneRepairAndKeepsTheNewRectangle() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(2901)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      placement.SnapshotBackend := snapshots
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.OnApply := (plan, backend) => SyntheticWorkspaceSwitchMoveExternally(runtime, snapshots, placement, 2901)
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(placement.ApplyCount = 2 && placement.LastPlan["windows"][1]["target"]["geometry"]["left"] = 900, "a real move must replan once and keep the user's new rectangle")
      runtime.Stop()
   }

   T30_DisappearedManagedWindowsStillRequireRepair() {
      for eventType in ["destroy", "geometry"] {
         model := CreateSyntheticWorkspaceSwitchModel()
         snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(3001)])
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
         runtime.Start()
         placement.OnApply := SyntheticWorkspaceSwitchRemoveWindow.Bind(runtime, snapshots, placement, 3001, eventType)
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         Yunit.assert(placement.ApplyCount = 2 && !runtime.Cache.HasHwnd(3001), "a removed managed window must invalidate the old plan, including a delayed non-destroy notification")
         runtime.Stop()
      }
   }

   T31_ShowOfANewManagedWindowStillRequiresRepair() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(3101)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.OnApply := (plan, backend) => SyntheticWorkspaceSwitchShowNewWindow(runtime, snapshots, placement)
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(placement.ApplyCount = 2 && runtime.Cache.HasHwnd(3102), "a newly shown managed window must not be mistaken for an expected restore")
      runtime.Stop()
   }

   T32_SecondAttemptReportsItsOwnVerificationFailure() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(3201)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      placement.VerifyResults := [false]
      placement.VerifyErrors := ["runtime=runtime-1 class=managed property=geometry expected=planned observed=changed"]
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.OnApply := (plan, backend) => SyntheticWorkspaceSwitchEmitUnexpectedCreate(runtime, snapshots, placement)
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      AssertSourceContainsAll(runtime.LastSwitchError, ["attempt=2", "phase=verify", "property=geometry", "expected=planned", "observed=changed"], "fresh backend verification details")
      Yunit.assert(!InStr(runtime.LastSwitchError, "event=create") && placement.VerifyCount = 1, "an earlier stale event must not replace the last attempt's verification reason")
      runtime.Stop()
   }

   T33_ReadBackIdentityChangesHaveTheirOwnFailurePhase() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(3301)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.OnApply := (plan, backend) => SyntheticWorkspaceSwitchChangeClassification(snapshots, 3301)
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      AssertSourceContainsAll(runtime.LastSwitchError, ["attempt=2", "phase=read-back", "event=read-back", "runtime=runtime-1", "property=identity"], "read-back failure details")
      Yunit.assert(placement.ApplyCount = 2 && !model.GetRevision(), "a changed window identity must not be committed after a successful native verification")
      runtime.Stop()
   }

   T34_AnIgnoredWindowTakingForegroundStillCancelsTheSwitch() {
      model := CreateSyntheticWorkspaceSwitchModel()
      ignored := CreateSyntheticWorkspaceSwitchSnapshot(3402, Map("classification", "ignored", "classificationReason", "tool window"))
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(3401), ignored])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.OnApply := (plan, backend) => SyntheticWorkspaceSwitchTakeForeground(runtime, placement, 3402)
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(placement.ApplyCount = 2 && !model.GetRevision() && InStr(runtime.LastSwitchError, "event=activate"), "ignoring background notifications must not ignore a real external foreground move")
      runtime.Stop()
   }

   T35_IgnoredIdentityChangesStayOutsideThePlan() {
      for classification in ["shell", "ignored"] {
         model := CreateSyntheticWorkspaceSwitchModel()
         excluded := CreateSyntheticWorkspaceSwitchSnapshot(3502, Map("classification", classification, "classificationReason", "excluded surface"))
         snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(3501), excluded])
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
         runtime.Start()
         placement.OnApply := SyntheticWorkspaceSwitchReplaceIgnoredWindow.Bind(runtime, snapshots, 3502)
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         Yunit.assert(placement.ApplyCount = 1 && model.GetRevision() = 1, "a replacement that stays excluded must not cancel the plan")
         runtime.Stop()
      }
   }

   T36_OwnedD3DGeometryCreationAndDestructionDoNotCancelTheSwitch() {
      for eventType in ["geometry", "create", "destroy"] {
         model := CreateSyntheticWorkspaceSwitchModel()
         initialSnapshots := [CreateSyntheticWorkspaceSwitchSnapshot(3601)]
         if (eventType != "create")
            initialSnapshots.Push(CreateSyntheticWorkspaceSwitchRenderingSurface(3602, 3601))
         snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend(initialSnapshots)
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
         runtime.Start()
         placement.OnApply := SyntheticWorkspaceSwitchChangeRenderingSurface.Bind(runtime, snapshots, eventType, 3602, 3601)
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         Yunit.assert(placement.ApplyCount = 1 && placement.VerifyCount = 1 && model.GetRevision() = 1, "an actual-classified owned rendering surface must not invalidate a verified workspace switch")
         runtime.Stop()
      }
   }

   T37_RealModalAndManagedGeometryChangesStillFailAfterOneRepair() {
      for windowClass in ["#32770", "Chrome_WidgetWin_1"] {
         model := CreateSyntheticWorkspaceSwitchModel()
         owned := windowClass = "#32770"
         changed := CreateSyntheticWorkspaceSwitchSnapshot(3702, Map("windowClass", windowClass, "executableName", "ChatGPT.exe", "ownerHwnd", owned ? 3701 : 0, "rootOwnerHwnd", owned ? 3701 : 3702))
         snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(3701), changed])
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
         runtime.Start()
         expectedClass := owned ? "owned-dialog" : "managed"
         Yunit.assert(runtime.Cache.GetByHwnd(3702).Classification = expectedClass, "normal app windows and modal dialogs must stay managed")
         placement.OnApply := (plan, backend) => SyntheticWorkspaceSwitchRepeatedGeometryChange(runtime, snapshots, 3702)
         failed := false
         try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         catch Error
            failed := true
         Yunit.assert(failed && placement.ApplyCount = 2 && !model.GetRevision(), "repeated external geometry changes must remain guarded after the one repair attempt")
         AssertSourceContainsAll(runtime.LastSwitchError, ["attempt=2", "event=geometry", "class=" expectedClass, "property=geometry"], "real window geometry failure")
         runtime.Stop()
      }
   }

   T38_OwnedD3DNotificationsDuringRefreshDoNotMakeThePlanStale() {
      for eventType in ["geometry", "create", "destroy"] {
         model := CreateSyntheticWorkspaceSwitchModel()
         initialSnapshots := [CreateSyntheticWorkspaceSwitchSnapshot(3801)]
         if (eventType != "create")
            initialSnapshots.Push(CreateSyntheticWorkspaceSwitchRenderingSurface(3802, 3801))
         snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend(initialSnapshots)
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
         runtime.Start()
         phases := []
         snapshots.OnFullRead := SyntheticWorkspaceSwitchRenderingSurfaceDuringRefresh.Bind(runtime, snapshots, eventType, 3802, 3801, phases)
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         Yunit.assert(phases.Length = 1 && phases[1] = "refresh" && placement.ApplyCount = 1 && model.GetRevision() = 1, "auxiliary rendering notifications during initial refresh must not make the first plan stale")
         snapshots.OnFullRead := 0
         runtime.Stop()
      }
   }

   T39_QueuedGeometryDuringVerificationCannotBeCommitted() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(3901)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      placement.OnVerify := (plan, backend) => QueueSyntheticWorkspaceExternalGeometry(snapshots, events, 3901)
      failed := false
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      catch Error
         failed := true
      Yunit.assert(failed && placement.ApplyCount = 2 && placement.VerifyCount = 2 && !model.GetRevision(), "events captured during verification must be delivered before committing")
      AssertSourceContainsAll(runtime.LastSwitchError, ["phase=after-verify", "event=geometry", "property=geometry"], "queued geometry guard")
      runtime.Stop()
   }

   ExpectedEventBurstSettlesWithoutReapplyingOrDisabling() {
      for hasExternalChange in [false, true] {
         model := CreateSyntheticWorkspaceSwitchModel()
         rows := [CreateSyntheticWorkspaceSwitchSnapshot(3951)]
         loop 140
            rows.Push(CreateSyntheticWorkspaceSwitchSnapshot(4000 + A_Index, Map("classification", "ignored", "classificationReason", "window is hidden", "visible", false)))
         snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble(rows)
         events := SyntheticWorkspaceQueuedSwitchEventService()
         placement := SyntheticWorkspaceNativeWaitBackendDouble()
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
         runtime.Start()
         placement.OnApply := QueueSyntheticWorkspaceHarmlessBurst.Bind(snapshots, events, hasExternalChange)
         caught := false
         failureText := ""
         try runtime.SwitchWorkspace(model.GetWorkspaceIdForSlot("e"))
         catch Error as switchError {
            caught := true
            failureText := switchError.Message
         }
         if (!hasExternalChange) {
            Yunit.assert(!caught && placement.ApplyCount = 1 && model.GetRevision() = 1 && runtime.IsSwitchingEnabled(), "a normal burst must finish without retrying native writes; applies=" placement.ApplyCount " error=" failureText)
            Yunit.assert(!events._pendingEvents.Length && !runtime.Cache.GetByHwnd(3951).State.Pending.Count)
         } else {
            Yunit.assert(caught && !model.GetRevision() && !runtime.IsSwitchingEnabled(), "a real geometry change at the tail must still block commit")
            Yunit.assert(InStr(runtime.LastSwitchError, "event=geometry") && !InStr(runtime.LastSwitchError, "pending-window-events"), "report the real change, not the unfinished earlier slice")
         }
         runtime.Stop()
      }
   }

   T40_PreApplyDrainSkipsTheStalePlanBeforeNativeChanges() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(4001)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      snapshots.OnFullRead := QueueSyntheticWorkspaceCreatedWindow.Bind(snapshots, events)
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(snapshots.FullReadCount = 3 && placement.ApplyCount = 1 && model.GetRevision() = 1, "a queued creation must rebuild the plan before the first apply")
      Yunit.assert(placement.LastPlan["windows"].Length = 2, "the one repair must include the newly created managed window")
      runtime.Stop()
   }

   PreApplyBarrierDrainsMoreThanOneOrdinaryWorkerBatch() {
      model := CreateSyntheticWorkspaceSwitchModel()
      rows := [CreateSyntheticWorkspaceSwitchSnapshot(3951)]
      loop 140
         rows.Push(CreateSyntheticWorkspaceSwitchSnapshot(4000 + A_Index, Map("classification", "ignored", "classificationReason", "window is hidden", "visible", false)))
      snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend(rows)
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      try {
         snapshots.OnFullRead := QueueSyntheticWorkspaceHarmlessBurst.Bind(snapshots, events, false, Map(), 0)
         runtime.SwitchWorkspace(model.GetWorkspaceIdForSlot("e"))
         Yunit.assert(snapshots.FullReadCount = 2 && placement.ApplyCount = 1 && model.GetRevision() = 1)
         Yunit.assert(!events._pendingEvents.Length && runtime.IsSwitchingEnabled(), "the pre-apply barrier must not replan only because one ordinary worker slice ended")
      } finally runtime.Stop()
   }

   T41_EventOverflowCannotCommitAndRestoresSafeWindowAccess() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(4101)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      loop WindowsSyntheticWorkspaceWindowEventService.MAX_PENDING_EVENTS + 1
         events._queueWindowEvent(Map("type", "create", "hwnd", A_Index, "nativeEvent", 0, "eventTime", 1))
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(!model.GetRevision() && !placement.ApplyCount && placement.EmergencyCount = 1, "overflow must fail before apply and restore safe access")
      Yunit.assert(!runtime.IsSwitchingEnabled() && !runtime.Cache.GetByHwnd(4101).State.Pending.Count && events.DrainPending()["status"] = "failed", "transaction pending state must clear while event failure stays sticky")
      runtime.Stop()
   }

   T42_OutsideTransactionDeliveryFailureAlsoRestoresWindowAccess() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(4201)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      events._eventCallback := (eventData) => Integer("invalid event callback")
      events._queueWindowEvent(Map("type", "geometry", "hwnd", 4201, "nativeEvent", 0, "eventTime", 1))
      try runtime.Reconcile()
      Yunit.assert(!runtime.IsSwitchingEnabled() && placement.EmergencyCount = 1 && runtime.LastSwitchError != "", "a broken delivery callback must not leave windows behind covers")
      runtime.Stop()
   }

   T43_QueuedGeometryCapturedDuringReadBackBlocksCommit() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(4301)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      snapshots.OnSingleRead := () => QueueSyntheticWorkspaceReadBackGeometry(runtime, snapshots, events, 4301)
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(!model.GetRevision() && placement.ApplyCount = 2, "events captured after snapshot reads must be checked before commit")
      AssertSourceContainsAll(runtime.LastSwitchError, ["phase=before-commit", "event=geometry"], "read-back queued geometry")
      runtime.Stop()
   }

   T44_QueuedActivationSwitchesThroughReconciliationOutsideDelivery() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(4401), CreateSyntheticWorkspaceSwitchSnapshot(4402)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      destination := model.GetWorkspaceIdForSlot("e")
      runtime.Cache.GetByHwnd(4402).AssignWorkspace(destination)
      placement.ForegroundHwnd := 4402
      events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_SYSTEM_FOREGROUND, 4402, 0, 0, 0, 1)
      events.DrainPending(64, 100)
      Yunit.assert(!placement.ApplyCount && model.GetActiveWorkspaceId() != destination, "activation delivery must not recursively start a switch")
      runtime.Reconcile()
      Yunit.assert(model.GetActiveWorkspaceId() = destination && placement.ApplyCount = 1, "reconciliation must perform the same guarded activation switch after delivery")
      runtime.Stop()
   }

   T45_BackgroundRepairReportsTheOriginalFailureOnce() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(4501)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      failures := []
      runtime.OnFailure := failures.Push.Bind(failures)
      placement.StackValid := false
      placement.VerifyResults := [false, false]
      runtime._repairWorkspaceStack()
      Yunit.assert(failures.Length = 1 && failures[1] = runtime.LastSwitchError, "nested transaction and background repair catches must report one original failure")
      AssertSourceContainsAll(failures[1], ["attempt=2", "phase=verify"], "background failure details")
      Yunit.assert(!runtime.IsSwitchingEnabled() && placement.EmergencyCount = 1 && placement.RollbackCount = 1, "reporting a failure must preserve guarded rollback and emergency restore")
      runtime.Stop()
   }

   T46_FailedDiagnosticsCannotChangeTheTransactionFailure() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(4601)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtime.OnFailure := (message) => Integer("failed diagnostic callback")
      placement.VerifyResults := [false, false]
      errorMessage := ""
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      catch Error as switchError
         errorMessage := switchError.Message
      Yunit.assert(errorMessage = runtime.LastSwitchError && InStr(errorMessage, "Synthetic workspace switch failed"), "an optional callback failure must not replace the original transaction error")
      Yunit.assert(!runtime.IsSwitchingEnabled() && !model.GetRevision() && placement.RollbackCount = 1, "a failed diagnostic sink must not change rollback or commit policy")
      runtime.Stop()
   }

   T47_QueueFaultReportsOnceAcrossNestedAndLaterCatches() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(4701)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      failures := []
      runtime.OnFailure := failures.Push.Bind(failures)
      events._eventDeliveryError := "test native delivery failure"
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      try runtime.DrainPendingWindowEvents()
      Yunit.assert(failures.Length = 1 && failures[1] = "Native window event delivery failed: test native delivery failure", "a sticky queue failure must report once, not once for each catch or retry")
      Yunit.assert(!runtime.IsSwitchingEnabled() && !placement.ApplyCount && placement.EmergencyCount = 1 && !model.GetRevision(), "a queue diagnostic must preserve the safe failure cleanup")
      runtime.Stop()
   }

   T48_OverviewEventSyncUsesCapturedEventsWithoutAFullScan() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(4801)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      fullReads := snapshots.FullReadCount
      snapshots.SnapshotsByHwnd[4801]["title"] := "Updated captured title"
      snapshots.SnapshotsByHwnd[4801]["displayTitle"] := "Updated captured title"
      events._queueWindowEvent(Map("type", "title", "hwnd", 4801, "nativeEvent", 0, "eventTime", 1))
      Yunit.assert(runtime.DrainPendingWindowEvents() && runtime.Cache.GetByHwnd(4801).DisplayTitle = "Updated captured title", "the overview sync must apply captured native updates")
      Yunit.assert(snapshots.FullReadCount = fullReads && snapshots.SingleReadCount = 1 && !placement.ApplyCount, "event sync must use only one changed-window read, not a desktop scan or placement")
      runtime.Stop()
   }

   T49_MoveKeepsItsFreshTargetAndGuardedPlanningReads() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(4901)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      fullReads := snapshots.FullReadCount
      runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 4901, true)
      Yunit.assert(snapshots.FullReadCount = fullReads + 1 && snapshots.SingleReadCount = 1, "one fresh scan must validate the move and build its plan; keep read-back")
      Yunit.assert(placement.ApplyCount = 1 && model.GetRevision() = 1, "scan reduction outside the transaction must not add another mutation")
      runtime.Stop()
   }

   T50_FreshFocusReadRejectsAReusedNativeWindow() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5001)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtimeId := runtime.Cache.GetByHwnd(5001).RuntimeRecordId
      snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(5001, Map("pid", 17000)))
      rejected := false
      try runtime.FocusWorkspaceWindow(runtimeId)
      catch Error
         rejected := true
      Yunit.assert(rejected && !runtime.Cache.GetByRuntimeId(runtimeId) && !placement.ApplyCount && !model.GetRevision() && runtime.IsSwitchingEnabled(), "reject a reused native window without placement or stopping workspace switching")
      runtime.Stop()
   }

   T51_FocusKeepsItsFreshTargetAndGuardedPlanningReads() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5101)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      fullReads := snapshots.FullReadCount
      runtime.FocusWorkspaceWindow(runtime.Cache.GetByHwnd(5101).RuntimeRecordId)
      Yunit.assert(snapshots.FullReadCount = fullReads + 1 && snapshots.SingleReadCount = 1 && placement.ApplyCount = 1, "one fresh scan must validate the focus target and build its plan; keep read-back")
      runtime.Stop()
   }

   T52_AsyncActivationFailureReportsOnceAndKeepsRollback() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5201), CreateSyntheticWorkspaceSwitchSnapshot(5202)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtime.Cache.GetByHwnd(5202).AssignWorkspace(model.GetWorkspaceIdForSlot("e"))
      placement.ForegroundHwnd := 5202
      placement.VerifyResults := [false, false]
      failures := []
      runtime.OnFailure := failures.Push.Bind(failures)
      runtime._handleNativeWindowEvent(Map("type", "activate", "hwnd", 5202, "eventTime", 1))
      Yunit.assert(failures.Length = 1 && failures[1] = runtime.LastSwitchError && InStr(failures[1], "attempt=2"), "an async activation catch must retain and report the original switch failure once")
      Yunit.assert(!runtime.IsSwitchingEnabled() && placement.RollbackCount = 1 && !model.GetRevision(), "async diagnostics must keep the original rollback and no-commit behavior")
      runtime.Stop()
   }

   T53_DelayedNativeConfirmationKeepsTheGuardAndDoesNotReapply() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5301)])
      placement := SyntheticWorkspaceDelayedPlacementBackendTestDouble()
      placement.VerifyResults := [false, false, true]
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      samples := []
      placement.OnWait := (plan, backend) => samples.Push(runtime.IsApplyingTransaction() && !model.GetRevision() && runtime.Cache.GetByHwnd(5301).State.Pending.Count > 0)
      runtime.SwitchWorkspace(model.GetWorkspaceIdForSlot("e"))
      Yunit.assert(placement.WaitCount = 1 && placement.SampleCount = 3 && placement.ApplyCount = 1, "delayed confirmation must wait without a second apply or repair")
      Yunit.assert(samples.Length = 3 && samples[1] && samples[2] && samples[3], "the transaction guard and pending state must stay active before confirmation")
      Yunit.assert(model.GetRevision() = 1 && !runtime.Cache.GetByHwnd(5301).State.Pending.Count, "only confirmed state may commit and clear pending entries")
      runtime.Stop()
   }

   T54_ExternalGeometryStopsConfirmationWithoutWaitingForTheLimit() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5401)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspaceDelayedPlacementBackendTestDouble()
      placement.VerifyResults := [false, false]
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      placement.OnWait := (plan, backend) => QueueSyntheticWorkspaceExternalGeometry(snapshots, events, 5401)
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(placement.WaitCount = 2 && placement.SampleCount = 2 && placement.ApplyCount = 2, "external geometry must stop each confirmation attempt immediately and permit only one repair")
      Yunit.assert(!model.GetRevision() && !runtime.IsSwitchingEnabled() && placement.RollbackCount = 1, "external changes during confirmation must not commit")
      AssertSourceContainsAll(runtime.LastSwitchError, ["attempt=2", "phase=verify", "event=geometry"], "confirmation event guard")
      runtime.Stop()
   }

   T55_ConfirmationTimeoutKeepsOneRepairAndTheOriginalFailure() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5501)])
      placement := SyntheticWorkspaceDelayedPlacementBackendTestDouble()
      placement.VerifyResults := [false, false, false, false, false, false]
      loop 6
         placement.VerifyErrors.Push("property=stack runtime=runtime-1 expected=below-covers-normal-band actual=rank:5,topmost:0")
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(placement.WaitCount = 2 && placement.SampleCount = 6 && placement.ApplyCount = 2 && placement.RollbackCount = 1, "a bounded timeout must retain one repair and one rollback")
      Yunit.assert(!model.GetRevision() && !runtime.IsApplyingTransaction() && !runtime.Cache.GetByHwnd(5501).State.Pending.Count, "timeout must clear the guard and pending state without committing")
      AssertSourceContainsAll(runtime.LastSwitchError, ["attempt=2", "phase=verify", "property=stack", "expected=below-covers-normal-band"], "last confirmation failure")
      runtime.Stop()
   }

   T56_ConfirmationQueueFailureCannotCommitOrKeepWaiting() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5601)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspaceDelayedPlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      placement.OnWait := (plan, backend) => SyntheticWorkspaceSwitchFailConfirmationQueue(events)
      failures := []
      runtime.OnFailure := failures.Push.Bind(failures)
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(placement.WaitCount = 1 && placement.SampleCount = 1 && placement.ApplyCount = 1, "a failed event queue must stop confirmation without more samples or a repair apply")
      Yunit.assert(!model.GetRevision() && !runtime.IsSwitchingEnabled() && placement.EmergencyCount = 1, "confirmation queue failure must restore safe access without committing")
      Yunit.assert(runtime.LastSwitchError = "Native window event delivery failed: test confirmation queue failure" && failures.Length = 1, "confirmation must keep the original queue failure without a generic duplicate")
      runtime.Stop()
   }

   T57_OverviewMoveRejectsNativeReuseDuringItsFreshRead() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5701)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtimeId := runtime.Cache.GetByHwnd(5701).RuntimeRecordId
      snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(5701, Map("pid", 27000)))
      rejected := false
      try runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 5701, true, runtimeId)
      catch Error
         rejected := true
      Yunit.assert(rejected && !runtime.Cache.GetByRuntimeId(runtimeId) && !placement.ApplyCount && !model.GetRevision(), "a native handle reused during the fresh move read must not receive the old window's command")
      runtime.Stop()
   }

   T58_OverviewMoveRejectsASourceChangeDuringItsFreshRead() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(5801)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      record := runtime.Cache.GetByHwnd(5801)
      changedSourceId := model.GetWorkspaceIdForSlot("w")
      snapshots.OnFullRead := () => record.AssignWorkspace(changedSourceId)
      rejected := false
      try runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 5801, true, record.RuntimeRecordId)
      catch Error
         rejected := true
      snapshots.OnFullRead := 0
      Yunit.assert(rejected && record.WorkspaceId = changedSourceId && !placement.ApplyCount && !model.GetRevision(), "a source workspace changed during fresh validation must remain unchanged by the old move")
      runtime.Stop()
   }

   T59_StoppingDuringConfirmationPreventsAnotherApply() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(5901)])
      placement := SyntheticWorkspaceDelayedPlacementBackendTestDouble()
      placement.VerifyResults := [false]
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      placement.OnWait := (plan, backend) => runtime.Stop()
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(placement.WaitCount = 1 && placement.SampleCount = 1 && placement.ApplyCount = 1, "stopping during confirmation must prevent another sample or repair apply")
      Yunit.assert(!runtime.IsRunning() && !runtime.IsApplyingTransaction() && !model.GetRevision(), "a stopped transaction must clear its guard without committing")
   }

   T60_MoveTraceReportsVerifiedAssignmentAndStageDurations() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(6001)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      clock := Map("nowMs", 100)
      diagnostics := SyntheticWorkspaceDiagnostics(() => clock["nowMs"])
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement, 0, 0, diagnostics)
      runtime.Start()
      sourceId := model.GetActiveWorkspaceId()
      destinationId := model.GetWorkspaceIdForSlot("e")
      runtimeId := runtime.Cache.GetByHwnd(6001).RuntimeRecordId
      context := Map("requestId", "move-trace", "command", "MoveWorkspaceWindow")
      placement.OnApply := (plan, backend) => clock["nowMs"] += 20
      placement.OnVerify := (plan, backend) => clock["nowMs"] += 30
      runtime.MoveWindowToWorkspace(destinationId, 6001, true, runtimeId, context)
      result := GetSyntheticWorkspaceTraceStages(diagnostics, "operation.end")[1]
      Yunit.assert(result["details"]["success"] && result["details"]["committed"] && result["details"]["actualWorkspaceId"] = destinationId, "only the verified committed assignment may be logged as the move result")
      Yunit.assert(result["details"]["sourceWorkspaceId"] = sourceId && result["details"]["destinationWorkspaceId"] = destinationId && result["details"]["activeWorkspaceId"] = sourceId, "the move destination must not be replaced by the active transaction workspace")
      Yunit.assert(result["details"]["requestId"] = "move-trace" && result["details"]["command"] = "MoveWorkspaceWindow" && !context.Has("transactionId"), "request context must be explicit and detached from caller data")
      Yunit.assert(GetSyntheticWorkspaceTraceStages(diagnostics, "apply.end")[1]["elapsedMs"] = 20 && GetSyntheticWorkspaceTraceStages(diagnostics, "verify.end")[1]["elapsedMs"] = 30 && result["elapsedMs"] = 50, "stage and operation durations must use the injected clock")
      Yunit.assert(model.GetRevision() = 1 && snapshots.FullReadCount = 2 && snapshots.SingleReadCount = 1, "diagnostic writes must not publish model revisions or read additional native snapshots")
      runtime.Stop()
   }

   T61_FailedMoveTraceReportsTheRestoredAssignmentAndReason() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(6101)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      diagnostics := SyntheticWorkspaceDiagnostics(() => 100)
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement, 0, 0, diagnostics)
      runtime.Start()
      record := runtime.Cache.GetByHwnd(6101)
      sourceId := record.WorkspaceId
      placement.VerifyResults := [false, false]
      placement.VerifyErrors := ["property=stack C:\Private\state.json hwnd=123 ahk_id 456", "property=stack C:\Private\state.json hwnd=123 ahk_id 456"]
      try runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 6101, true, record.RuntimeRecordId, Map("requestId", "failed-move"))
      result := GetSyntheticWorkspaceTraceStages(diagnostics, "operation.end")[1]
      Yunit.assert(!result["details"]["committed"] && result["details"]["actualWorkspaceId"] = sourceId && !result["details"]["switchingEnabled"], "failed placement must report the assignment after rollback, not the optimistic destination")
      Yunit.assert(GetSyntheticWorkspaceTraceStages(diagnostics, "rollback.end").Length = 1 && !GetSyntheticWorkspaceTraceStages(diagnostics, "commit").Length, "the failed move must have rollback evidence and no false commit")
      retry := GetSyntheticWorkspaceTraceStages(diagnostics, "retry")[1]
      Yunit.assert(retry["details"]["attempt"] = 2 && InStr(retry["details"]["reason"], "phase=verify"), "retry must retain the actual first-attempt failure")
      Yunit.assert(InStr(result["details"]["reason"], "property=stack") && !InStr(result["details"]["reason"], "Private") && !InStr(result["details"]["reason"], "ahk_id"), "technical reasons must survive with private paths and native IDs removed")
      runtime.Stop()
   }

   T62_ThrowingDiagnosticsCannotChangeCommitOrRollback() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(6201)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement, 0, 0, SyntheticWorkspaceThrowingDiagnostics())
      runtime.Start()
      Yunit.assert(runtime.SwitchWorkspace(model.GetActiveWorkspaceId()) && model.GetRevision() = 1, "a failed clock and journal must not prevent a verified commit")
      placement.VerifyResults := [false, false]
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(model.GetRevision() = 1 && placement.RollbackCount = 1 && InStr(runtime.LastSwitchError, "Synthetic workspace switch failed"), "a failed diagnostic sink must not replace the real transaction failure or skip rollback")
      Yunit.assert(!runtime.IsApplyingTransaction() && !runtime.Cache.GetByHwnd(6201).State.Pending.Count, "diagnostic failures must not leave the transaction or pending state active")
      runtime.Stop()
   }

   T63_RoutineRefreshAndReconcileDoNotFillTheActionJournal() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(6301)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtime.Refresh()
      runtime.Reconcile()
      Yunit.assert(!runtime.Diagnostics.GetSnapshot()["sequence"], "routine startup and background scans must not add action trace noise")
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      sequence := runtime.Diagnostics.GetSnapshot()["sequence"]
      runtime.Refresh()
      runtime.Reconcile()
      Yunit.assert(sequence > 0 && runtime.Diagnostics.GetSnapshot()["sequence"] = sequence, "only the explicit switch and its refreshes must have trace entries")
      runtime.Stop()
   }

   T64_QueueFailureTraceIncludesEmergencyAndFinalFailure() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(6401)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      events._eventDeliveryError := "test trace queue failure"
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId(), Map("requestId", "queue-failure"))
      Yunit.assert(GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "failure").Length = 1 && GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "emergency.end").Length = 1, "a queue fault must retain its original failure and emergency-cleanup evidence")
      result := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "operation.end")[1]
      Yunit.assert(!result["details"]["committed"] && !result["details"]["switchingEnabled"] && !placement.ApplyCount, "the final queue-failure result must not claim placement or commit")
      runtime.Stop()
   }

   T65_FreshReuseRejectionDoesNotApplyOrDisableSwitching() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(6501)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtimeId := runtime.Cache.GetByHwnd(6501).RuntimeRecordId
      snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(6501, Map("pid", 27000)))
      try runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 6501, true, runtimeId, Map("requestId", "reused-move"))
      result := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "operation.end")[1]
      Yunit.assert(!result["details"]["success"] && result["details"]["actualWorkspaceId"] = "" && InStr(result["details"]["reason"], "changed before the move"), "a vanished source identity must have a rejected result, not a restored assignment to a new window")
      Yunit.assert(GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "refresh.end").Length = 1 && !placement.ApplyCount && runtime.IsSwitchingEnabled(), "fresh identity rejection must take one scan without placement or stopping workspace switching")
      runtime.Stop()
   }

   T66_UnavailableClockKeepsUnknownTimingWithoutLosingTheResult() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(6601)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      diagnostics := SyntheticWorkspaceDiagnostics(() => Integer("unavailable clock"))
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement, 0, 0, diagnostics)
      runtime.Start()
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      result := GetSyntheticWorkspaceTraceStages(diagnostics, "operation.end")[1]
      Yunit.assert(result["elapsedMs"] = -1 && result["timeMs"] = -1 && result["details"]["committed"], "unknown time must remain unknown while the real operation result stays available")
      runtime.Stop()
   }

   T67_CleanupErrorAfterCommitDoesNotClaimTheMoveWasUndone() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(6701)])
      placement := SyntheticWorkspaceFailingCompletionBackend()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      record := runtime.Cache.GetByHwnd(6701)
      destinationId := model.GetWorkspaceIdForSlot("e")
      try runtime.MoveWindowToWorkspace(destinationId, 6701, true, record.RuntimeRecordId)
      result := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "operation.end")[1]
      Yunit.assert(!result["details"]["success"] && result["details"]["committed"] && result["details"]["actualWorkspaceId"] = destinationId, "a cleanup failure after commit must show the actual moved assignment, not a false rollback")
      Yunit.assert(model.GetRevision() = 1 && !placement.RollbackCount && InStr(result["details"]["reason"], "completion cleanup failure"), "the journal must describe the existing commit and cleanup error without changing transaction behavior")
      runtime.Stop()
   }
   T68_ActivityStaysBusyThroughPreparationCleanupAndSaving() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(6801)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      activities := []
      runtime.OnActivityChanged := () => activities.Push(runtime.GetActivity())
      runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 6801, true, runtime.Cache.GetByHwnd(6801).RuntimeRecordId)
      phases := Map()
      priorSequence := -1
      for activity in activities {
         Yunit.assert(activity["sequence"] > priorSequence, "activity sequence must increase without publishing a model revision")
         priorSequence := activity["sequence"]
         if (activity["phase"] != "") {
            phases[activity["phase"]] := true
            Yunit.assert(activity["busy"], "preparation, apply, cleanup, and save must all remain busy")
         }
      }
      Yunit.assert(phases.Has("refresh-target") && phases.Has("apply") && phases.Has("cleanup") && phases.Has("save"), "activity must cover work before and after the native transaction guard")
      Yunit.assert(!runtime.GetActivity()["busy"] && model.GetRevision() = 1, "idle must return after one committed model revision")
      runtime.Stop()
   }

   T69_NestedMoveDuringFreshPreparationCannotClearTheOuterBusyState() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(6901)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      attempts := []
      snapshots.OnFullRead := () => TrySyntheticWorkspaceNestedPreparation(runtime, model.GetWorkspaceIdForSlot("w"), attempts)
      runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 6901, true)
      snapshots.OnFullRead := 0
      Yunit.assert(attempts.Length = 1 && attempts[1] && placement.ApplyCount = 1, "a nested preparation request must be rejected without releasing the outer busy guard")
      Yunit.assert(runtime.Cache.GetByHwnd(6901).WorkspaceId = model.GetWorkspaceIdForSlot("e") && !runtime.IsBusy(), "only the original move may commit and clear busy")
      runtime.Stop()
   }

   T70_IgnoredRecordsStayInTheCacheButNotInPlacementOrRollbackPlans() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshotList := [CreateSyntheticWorkspaceSwitchSnapshot(7001)]
      loop 500
         snapshotList.Push(CreateSyntheticWorkspaceSwitchSnapshot(7100 + A_Index, Map("classification", "ignored", "classificationReason", "hidden sample")))
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble(snapshotList)
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(runtime.Cache.Count() = 501 && placement.LastPlan["windows"].Length = 1 && runtime._captureRuntimeSnapshot().Count = 1, "ignored records must stay observable without hundreds of unused plan copies")
      Yunit.assert(model.GetRevision() = 1 && placement.ApplyCount = 1, "plan filtering must not skip the verified transaction")
      runtime.Stop()
   }

   T71_BatchedReadBackStillRejectsReusedNativeWindowIdentity() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceBatchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(7101)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      snapshots.OnBatch := () => snapshots.SnapshotsByHwnd[7101]["pid"] += 1
      try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
      Yunit.assert(snapshots.BatchCount = 2 && snapshots.SingleReadCount = 0 && placement.ApplyCount = 2, "each attempt must use one fresh batch instead of per-window reads")
      Yunit.assert(!model.GetRevision() && !runtime.IsBusy() && InStr(runtime.LastSwitchError, "property=identity"), "a changed native lifetime in a batch must still block commit")
      runtime.Stop()
   }

   T72_InactiveActivationDuringPreparationAndCleanupIsDeferred() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(7201), CreateSyntheticWorkspaceSwitchSnapshot(7202)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      events := SyntheticWorkspaceBusyActivationEvents()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      runtime.Cache.GetByHwnd(7202).AssignWorkspace(model.GetWorkspaceIdForSlot("w"))
      phases := Map()
      failures := []
      runtime.OnFailure := (message) => failures.Push(message)
      runtime.OnActivityChanged := () => EmitSyntheticWorkspaceBusyActivation(runtime, phases, 7202)
      try {
         destinationId := model.GetWorkspaceIdForSlot("e")
         runtime.MoveWindowToWorkspace(destinationId, 7201, true, runtime.Cache.GetByHwnd(7201).RuntimeRecordId)
         Yunit.assert(phases.Has("refresh-target") && phases.Has("cleanup"), "both unguarded busy phases must receive an inactive-window activation")
         Yunit.assert(runtime.LastSwitchError = "" && !failures.Length, "expected busy activation must not become a runtime failure")
         Yunit.assert(events.RequestCount = 2 && placement.ApplyCount = 1 && model.GetRevision() = 1, "busy activation must defer through reconciliation without a nested transaction")
         Yunit.assert(runtime.Cache.GetByHwnd(7201).WorkspaceId = destinationId && !runtime.IsBusy(), "the original move must commit and release busy after cleanup")
      } finally runtime.Stop()
   }

   T73_OverviewCommandPausesBackgroundRepairButKeepsItsOwnMove() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(7301)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      runtime.BeginOverviewCommand()
      try {
         readCount := snapshots.FullReadCount
         runtime.Reconcile()
         Yunit.assert(snapshots.FullReadCount = readCount && runtime.GetActivity()["busy"] && !runtime.IsBusy(), "background work must wait without blocking the command's own public operation")
         runtime.MoveWindowToWorkspace(model.GetWorkspaceIdForSlot("e"), 7301, true)
         Yunit.assert(placement.ApplyCount = 1 && runtime.GetActivity()["busy"] && runtime.GetActivity()["phase"] = "overview-command", "reply preparation must stay busy after the native operation commits")
      } finally runtime.EndOverviewCommand()
      Yunit.assert(!runtime.IsBackgroundWorkPaused() && !runtime.GetActivity()["busy"], "the command scope must release background work and activity")
      runtime.Stop()
   }

   T74_RepairRefreshAcceptsOnlyTheAlreadyRequestedRectangle() {
      for isExpected in [true, false] {
         model := CreateSyntheticWorkspaceSwitchModel()
         snapshots := SyntheticWorkspaceClassifiedSwitchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(7401)])
         placement := SyntheticWorkspacePlacementBackendTestDouble()
         placement.VerifyResults := [false, true]
         runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
         runtime.Start()
         destinationId := model.GetWorkspaceIdForSlot("e")
         record := runtime.Cache.GetByHwnd(7401)
         record.AssignWorkspace(destinationId)
         requested := Map("left", 800, "top", 50, "width", 800, "height", 600)
         record.State.Desired["geometry"] := requested
         placement.OnApply := DelaySyntheticWorkspaceGeometryForRepair.Bind(runtime, snapshots, record, isExpected)
         try {
            if (isExpected) {
               Yunit.assert(runtime.SwitchWorkspace(destinationId) && placement.ApplyCount = 2 && model.GetActiveWorkspaceId() = destinationId && !record.State.Pending.Count, "delayed geometry that matches the first apply must not block the repair")
            } else {
               rejected := false
               try runtime.SwitchWorkspace(destinationId)
               catch Error
                  rejected := true
               Yunit.assert(rejected && placement.ApplyCount = 1 && !model.GetRevision() && InStr(runtime.LastSwitchError, "phase=refresh event=geometry"), "an unrelated move during repair must still block the second apply")
            }
         } finally runtime.Stop()
      }
   }

   T75_DestinationLogSeparatesPlanAndReadBackWithoutPrivateData() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(7501, Map("minimized", true, "title", "Private example")), CreateSyntheticWorkspaceSwitchSnapshot(7502)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      destinationId := model.GetWorkspaceIdForSlot("s")
      record := runtime.Cache.GetByHwnd(7501)
      record.AssignWorkspace(destinationId)
      placement.OnVerify := (plan, backend) => plan["destinationCoverSample"] := Map(record.RuntimeRecordId, "below")
      try {
         runtime.SwitchWorkspace(destinationId, Map("requestId", "destination-sample"))
         planned := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "destination.plan")
         confirmed := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "destination.read-back")
         Yunit.assert(planned.Length = 2 && confirmed.Length = 2 && confirmed[2]["details"]["windowCount"] = 1, "report only the destination window and a count for each stage")
         details := confirmed[1]["details"]
         Yunit.assert(details["requestId"] = "destination-sample" && details["runtimeRecordId"] = record.RuntimeRecordId && InStr(details["actual"], "minimized=1") && InStr(details["actual"], "cover=below"))
         Yunit.assert(!details.Has("title") && !details.Has("executablePath") && !details.Has("hwnd") && details["appName"] = "App.exe", "report only a safe identity")
         runtime.SwitchWorkspace(model.GetWorkspaceIdForSlot("e"))
         summaries := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "destination.read-back")
         Yunit.assert(summaries.Length = 3 && summaries[3]["details"]["result"] = "no-destination-windows", "distinguish an empty plan from a minimized window")
      } finally runtime.Stop()
   }

   T76_BackgroundRepairReportsTheActiveWindowAndPreservesForeground() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceSwitchSnapshotBackendTestDouble([CreateSyntheticWorkspaceSwitchSnapshot(7601), CreateSyntheticWorkspaceSwitchSnapshot(7602)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      try {
         activeId := model.GetActiveWorkspaceId()
         record := runtime.Cache.GetByHwnd(7601)
         runtime.Cache.GetByHwnd(7602).AssignWorkspace(model.GetWorkspaceIdForSlot("w"))
         runtime.SwitchWorkspace(activeId)
         placement.ForegroundHwnd := 7601
         placement.StackValid := false
         placement.OnVerify := (plan, backend) => plan["destinationCoverSample"] := Map(record.RuntimeRecordId, "above")
         runtime._requestStackRepair(true, "event-geometry")
         runtime._repairWorkspaceStack()
         Yunit.assert(placement.ApplyCount = 2 && placement.LastPlan["preserveForeground"] && placement.ForegroundHwnd = 7601, "background repair must keep the active foreground window")
         beforeRows := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "repair.before")
         afterRows := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "repair.after")
         Yunit.assert(beforeRows.Length = 2 && afterRows.Length = 2 && beforeRows[2]["details"]["windowCount"] = 1, "only the active workspace windows need repair evidence")
         before := beforeRows[1]["details"]
         after := afterRows[1]["details"]
         Yunit.assert(before["reason"] = "event-geometry" && before["transactionId"] = after["transactionId"] && before["runtimeRecordId"] = after["runtimeRecordId"] && InStr(after["actual"], "cover=above"), "repair evidence must link one live window, trigger, and transaction to the result")
      } finally runtime.Stop()
   }

   ExcludedWindowsAreNeverPlannedAndCanRecover() {
      model := CreateSyntheticWorkspaceSwitchModel()
      original := CreateSyntheticWorkspaceSwitchSnapshot(7691)
      hidden := CreateSyntheticWorkspaceSwitchSnapshot(7692, Map("classification", "unsupported", "classificationReason", "window is not responding", "responsive", false))
      snapshots := SyntheticWorkspaceBatchSnapshotBackend([original, hidden])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      try {
         initialWorkspace := model.GetActiveWorkspaceId()
         destination := model.GetWorkspaceIdForSlot("e")
         empty := original.Clone()
         empty["classification"] := "ignored"
         empty["classificationReason"] := "window has no usable frame"
         empty["geometry"] := Map("left", 0, "top", 0, "width", 0, "height", 0)
         snapshots.SetSnapshot(empty)
         runtime.SwitchWorkspace(destination)
         Yunit.assert(!placement.LastPlan["windows"].Length, "zero-area and unavailable windows have no native work")
         Yunit.assert(runtime.GetWindowExclusionCounts()["window has no usable frame"] = 1)
         snapshots.SetSnapshot(original)
         runtime.SwitchWorkspace(initialWorkspace)
         Yunit.assert(placement.LastPlan["windows"].Length = 1 && placement.LastPlan["windows"][1]["hwnd"] = 7691)
         Yunit.assert(runtime.Cache.GetByHwnd(7691).WorkspaceId = initialWorkspace, "a usable frame restores eligibility without losing workspace")
      } finally runtime.Stop()
   }

   T77_HiddenHaribolShellDisappearingDuringReadBackDoesNotRetryRepair() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceBatchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(7701)])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      try {
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(7702, Map("pid", 900, "isHaribolShell", true, "visible", false)))
         snapshots.OnBatch := () => snapshots.SnapshotsByHwnd.Has(7702) && snapshots.SnapshotsByHwnd.Delete(7702)
         runtime._requestStackRepair(true, "event-show")
         runtime._repairWorkspaceStack()
         Yunit.assert(snapshots.SnapshotsByHwnd.Has(7702) && placement.ApplyCount = 1 && snapshots.BatchCount = 1, "an unchanged valid plan skips a redundant inventory repair")
         placement.StackValid := false
         runtime._repairWorkspaceStack()
         Yunit.assert(!snapshots.SnapshotsByHwnd.Has(7702), "the hidden Haribol window must disappear during read-back")
         Yunit.assert(placement.LastPlan["windows"].Length = 1 && !placement.LastPlan["shellHwnds"].Length, "do not plan placement for a hidden Haribol window")
         Yunit.assert(runtime.IsSwitchingEnabled() && placement.ApplyCount = 2 && snapshots.BatchCount = 2, "background repair must finish without retrying")
         Yunit.assert(model.GetRevision() = 2 && !runtime.LastSwitchError)
      } finally runtime.Stop()
   }

   T78_VisibleHaribolShellDisappearingDuringReadBackStillRequiresRepair() {
      model := CreateSyntheticWorkspaceSwitchModel()
      shell := CreateSyntheticWorkspaceSwitchSnapshot(7802, Map("pid", 900, "isHaribolShell", true))
      snapshots := SyntheticWorkspaceBatchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(7801), shell])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      try {
         snapshots.OnBatch := () => snapshots.SnapshotsByHwnd.Has(7802) && snapshots.SnapshotsByHwnd.Delete(7802)
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         Yunit.assert(!runtime.Cache.HasHwnd(7802), "read-back must remove the closed Haribol window")
         Yunit.assert(runtime.IsSwitchingEnabled() && model.GetRevision() = 1 && placement.ApplyCount = 2 && snapshots.BatchCount = 2, "retry if a planned visible shell closed before confirmation")
      } finally runtime.Stop()
   }

   T79_VisibleForeignWindowReusingHaribolShellHandleStillBlocksCommit() {
      model := CreateSyntheticWorkspaceSwitchModel()
      shell := CreateSyntheticWorkspaceSwitchSnapshot(7902, Map("pid", 900, "isHaribolShell", true))
      snapshots := SyntheticWorkspaceBatchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(7901), shell])
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, 0, placement)
      runtime.Start()
      try {
         snapshots.OnBatch := ReuseSyntheticWorkspaceSwitchWindow.Bind(snapshots, 7902)
         try runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         retries := GetSyntheticWorkspaceTraceStages(runtime.Diagnostics, "retry")
         retryReason := retries.Length = 1 ? retries[1]["details"]["reason"] : ""
         Yunit.assert(InStr(retryReason, "class=shell") && InStr(retryReason, "property=identity"), "a visible window replacing the shell must invalidate the first plan")
         Yunit.assert(snapshots.BatchCount = 2 && !model.GetRevision() && InStr(runtime.LastSwitchError, "property=identity"), "another visible replacement must block the retry too")
      } finally runtime.Stop()
   }

   T80_HiddenHaribolShellEventsDoNotQueueRepairButShowDoes() {
      model := CreateSyntheticWorkspaceSwitchModel()
      snapshots := SyntheticWorkspaceBatchSnapshotBackend([CreateSyntheticWorkspaceSwitchSnapshot(8001)])
      events := SyntheticWorkspaceQueuedSwitchEventService()
      placement := SyntheticWorkspacePlacementBackendTestDouble()
      runtime := SyntheticWorkspaceRuntime(model, snapshots, 0, events, placement)
      runtime.Start()
      try {
         runtime.SwitchWorkspace(model.GetActiveWorkspaceId())
         shell := CreateSyntheticWorkspaceSwitchSnapshot(8002, Map("pid", 900, "isHaribolShell", true, "visible", false))
         snapshots.SetSnapshot(shell)
         events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE, 8002, 0, 0, 0, 1)
         runtime.Reconcile()
         Yunit.assert(runtime.Cache.HasHwnd(8002) && placement.ApplyCount = 1, "keep a hidden shell in the cache without a repair on create")
         snapshots.SnapshotsByHwnd.Delete(8002)
         events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_DESTROY, 8002, 0, 0, 0, 2)
         runtime.Reconcile()
         Yunit.assert(!runtime.Cache.HasHwnd(8002) && placement.ApplyCount = 1, "a hidden shell may close without a repair")
         snapshots.SetSnapshot(shell)
         runtime.Reconcile()
         Yunit.assert(runtime.Cache.HasHwnd(8002) && placement.ApplyCount = 1, "finding a hidden shell on the next scan does not require repair either")
         shell["visible"] := true
         events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_SHOW, 8002, 0, 0, 0, 3)
         runtime.Reconcile()
         Yunit.assert(placement.ApplyCount = 2 && placement.LastPlan["shellHwnds"].Length = 1 && placement.LastPlan["shellHwnds"][1] = 8002, "showing the shell must restore its band")
      } finally runtime.Stop()
   }
}

ReuseSyntheticWorkspaceSwitchWindow(snapshots, windowHwnd) {
   replacement := snapshots.SnapshotsByHwnd[windowHwnd].Clone()
   replacement["pid"] += 1
   replacement["isHaribolShell"] := false
   snapshots.SetSnapshot(replacement)
}

QueueSyntheticWorkspaceHarmlessBurst(snapshots, events, hasExternalChange, plan, backend) {
   plan["draftSizeQueued"] := true
   loop 140
      events._queueWindowEvent(Map("type", "state", "hwnd", 4000 + A_Index, "nativeEvent", 0, "eventTime", 1))
   if (hasExternalChange)
      QueueSyntheticWorkspaceExternalGeometry(snapshots, events, 3951)
}

DelaySyntheticWorkspaceGeometryForRepair(runtime, snapshots, record, isExpected, plan, placement) {
   if (placement.ApplyCount != 1)
      return
   windowPlan := plan["windows"][1]
   record.State.Observed["geometry"] := windowPlan["current"]["geometry"].Clone()
   geometry := windowPlan["target"]["geometry"].Clone()
   if (!isExpected)
      geometry["left"] += 100
   snapshots.OnFullRead := PublishSyntheticWorkspaceRepairGeometry.Bind(runtime, snapshots, record.Hwnd, geometry)
}

PublishSyntheticWorkspaceRepairGeometry(runtime, snapshots, windowHwnd, geometry) {
   snapshots.OnFullRead := 0
   snapshots.SnapshotsByHwnd[windowHwnd]["geometry"] := geometry
   runtime._handleNativeWindowEvent(Map("type", "geometry", "hwnd", windowHwnd))
}

EmitSyntheticWorkspaceBusyActivation(runtime, phases, windowHwnd) {
   activity := runtime.GetActivity()
   phase := activity["phase"]
   if (!activity["busy"] || runtime.IsApplyingTransaction() || (phase != "refresh-target" && phase != "cleanup") || phases.Has(phase))
      return
   phases[phase] := true
   runtime._handleNativeWindowEvent(Map("type", "activate", "hwnd", windowHwnd))
}

TrySyntheticWorkspaceNestedPreparation(runtime, destinationId, attempts) {
   rejected := false
   try runtime.MoveWindowToWorkspace(destinationId, 6901, true)
   catch Error
      rejected := true
   attempts.Push(rejected && runtime.IsBusy())
}

GetSyntheticWorkspaceTraceStages(diagnostics, stage) {
   entries := []
   for entry in diagnostics.GetSnapshot()["entries"] {
      if (entry["stage"] = stage)
         entries.Push(entry)
   }
   return entries
}

SyntheticWorkspaceSwitchFailConfirmationQueue(events) {
   events._eventDeliveryError := "test confirmation queue failure"
}

QueueSyntheticWorkspaceReadBackGeometry(runtime, snapshots, events, windowHwnd) {
   if (runtime._transactionPhase = "read-back")
      QueueSyntheticWorkspaceExternalGeometry(snapshots, events, windowHwnd)
}

QueueSyntheticWorkspaceExternalGeometry(snapshots, events, windowHwnd) {
   snapshots.SnapshotsByHwnd[windowHwnd]["geometry"]["left"] += 100
   events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_LOCATIONCHANGE, windowHwnd, 0, 0, 0, 1)
}

QueueSyntheticWorkspaceCreatedWindow(snapshots, events) {
   snapshots.OnFullRead := 0
   snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(4002))
   events._onWinEvent(0, WindowsSyntheticWorkspaceWindowEventService.EVENT_OBJECT_CREATE, 4002, 0, 0, 0, 1)
}

CreateSyntheticWorkspaceSwitchRenderingSurface(windowHwnd, ownerHwnd) {
   return CreateSyntheticWorkspaceSwitchSnapshot(windowHwnd, Map("windowClass", "Intermediate D3D Window", "executableName", "ChatGPT.exe", "child", true, "ownerHwnd", ownerHwnd, "rootOwnerHwnd", ownerHwnd))
}

SyntheticWorkspaceSwitchChangeRenderingSurface(runtime, snapshots, eventType, windowHwnd, ownerHwnd, *) {
   if (eventType = "create")
      snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchRenderingSurface(windowHwnd, ownerHwnd))
   else if (eventType = "destroy")
      snapshots.SnapshotsByHwnd.Delete(windowHwnd)
   else
      snapshots.SnapshotsByHwnd[windowHwnd]["geometry"]["left"] += 100
   runtime._handleNativeWindowEvent(Map("type", eventType, "hwnd", windowHwnd))
}

SyntheticWorkspaceSwitchRepeatedGeometryChange(runtime, snapshots, windowHwnd) {
   snapshots.SnapshotsByHwnd[windowHwnd]["geometry"]["left"] += 100
   runtime._handleNativeWindowEvent(Map("type", "geometry", "hwnd", windowHwnd))
}

SyntheticWorkspaceSwitchRenderingSurfaceDuringRefresh(runtime, snapshots, eventType, windowHwnd, ownerHwnd, phases) {
   phases.Push(runtime._transactionPhase)
   SyntheticWorkspaceSwitchChangeRenderingSurface(runtime, snapshots, eventType, windowHwnd, ownerHwnd)
}

SyntheticWorkspaceSwitchAttemptNestedMove(runtime, destinationId) {
   try runtime.MoveWindowToWorkspace(destinationId, 1301)
}

SyntheticWorkspaceSwitchEmitUnexpectedCreate(runtime, snapshotBackend, placementBackend) {
   placementBackend.OnApply := 0
   snapshotBackend.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(303))
   runtime._handleNativeWindowEvent(Map("type", "create", "hwnd", 303, "eventTime", 1))
}

SyntheticWorkspaceSwitchFlipTopmost(runtime, snapshots, windowHwnd) {
   snapshots.SnapshotsByHwnd[windowHwnd]["topmost"] := !snapshots.SnapshotsByHwnd[windowHwnd]["topmost"]
   runtime._handleNativeWindowEvent(Map("type", "state", "hwnd", windowHwnd))
}

SyntheticWorkspaceSwitchMoveExternally(runtime, snapshots, placement, windowHwnd) {
   placement.OnApply := 0
   snapshots.SnapshotsByHwnd[windowHwnd]["geometry"] := Map("left", 900, "top", 80, "width", 900, "height", 700)
   runtime._handleNativeWindowEvent(Map("type", "geometry", "hwnd", windowHwnd))
}

SyntheticWorkspaceSwitchRemoveWindow(runtime, snapshots, placement, windowHwnd, eventType, *) {
   placement.OnApply := 0
   snapshots.SnapshotsByHwnd.Delete(windowHwnd)
   runtime._handleNativeWindowEvent(Map("type", eventType, "hwnd", windowHwnd))
}

SyntheticWorkspaceSwitchEmitNotification(runtime, eventType, windowHwnd, *) {
   runtime._handleNativeWindowEvent(Map("type", eventType, "hwnd", windowHwnd))
}

SyntheticWorkspaceSwitchEmitRestoreShow(runtime, windowHwnd, *) {
   runtime.Cache.GetByHwnd(windowHwnd).State.Observed["minimized"] := true
   runtime._handleNativeWindowEvent(Map("type", "show", "hwnd", windowHwnd))
}

SyntheticWorkspaceSwitchReplaceIgnoredWindow(runtime, snapshots, windowHwnd, *) {
   snapshot := snapshots.SnapshotsByHwnd[windowHwnd]
   snapshot["classification"] := snapshot["classification"] = "shell" ? "ignored" : "shell"
   snapshot["pid"] += 1
   runtime._handleNativeWindowEvent(Map("type", "state", "hwnd", windowHwnd))
}

SyntheticWorkspaceSwitchShowNewWindow(runtime, snapshots, placement) {
   placement.OnApply := 0
   snapshots.SetSnapshot(CreateSyntheticWorkspaceSwitchSnapshot(3102))
   runtime._handleNativeWindowEvent(Map("type", "show", "hwnd", 3102))
}

SyntheticWorkspaceSwitchChangeClassification(snapshots, windowHwnd) {
   snapshot := snapshots.SnapshotsByHwnd[windowHwnd]
   snapshot["classification"] := snapshot["classification"] = "managed" ? "global" : "managed"
}

SyntheticWorkspaceSwitchTakeForeground(runtime, placement, windowHwnd) {
   placement.ForegroundHwnd := windowHwnd
   runtime._handleNativeWindowEvent(Map("type", "activate", "hwnd", windowHwnd))
}
