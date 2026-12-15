; Archived tests from tests\SyntheticWorkspacesSwitchTests.ahk. They check the guarded transaction design: rollback of windows and workspace assignments, switching disabled after a failed placement, and retries blocked by outside events. Step 1 of the placement core simplification (2026-12-15) replaced that with best-effort placement.
; These methods are not loaded by any suite.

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
