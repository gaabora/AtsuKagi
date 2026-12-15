; Archived tests from tests\SyntheticWorkspacesSwitchTests.ahk. They check the two-attempt transaction: replan after outside events, preflight refusal, delayed confirmation with WaitForPlan, and resize undo. Step 2 of the placement core simplification (2026-12-15) replaced that with one apply pass.
; These methods are not loaded by any suite.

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
