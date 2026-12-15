; Archived tests from tests\SyntheticWorkspacesGeometryRuntimeTests.ahk. They check the guarded transaction design: rollback of windows and workspace assignments, switching disabled after a failed placement, and retries blocked by outside events. Step 1 of the placement core simplification (2026-12-15) replaced that with best-effort placement.
; These methods are not loaded by any suite.

   T05_FailedVerificationDoesNotCommitNormalizedCandidateState() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         sourceRecord := fixture.Runtime.Cache.GetByHwnd(1001)
         originalPlacement := SyntheticWorkspaceGeometry.Capture(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], fixture.Monitors.Primary)
         sourceRecord.State.Desired["placement"] := CloneSyntheticGeometryRuntimeValue(originalPlacement)
         fixture.Snapshots.SetGeometry(1001, Map("left", 250, "top", 200, "width", 500, "height", 400))
         fixture.Placement.VerifyResults := [false, false]
         switchError := 0
         try fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         catch Error as caughtError
            switchError := caughtError
         Yunit.assert(IsObject(switchError) && fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId && fixture.Model.GetRevision() = 0, "failed geometry verification should leave the prior workspace and revision committed")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(sourceRecord.State.Desired["placement"], originalPlacement), "failed switch must not save its newly captured normalized geometry")
         Yunit.assert(fixture.Placement.ApplyCount = 2 && fixture.Placement.RollbackCount = 1, "geometry verification failure should use at most one repair and one rollback")
      } finally fixture.Stop()
   }

   T14_PositionedDropKeepsItsTargetThroughRepairAndRollsBackOnFailure() {
      for verifySecond in [true, false] {
         fixture := SyntheticGeometryRuntimeFixture()
         try {
            root := fixture.Runtime.Cache.GetByHwnd(1001)
            prior := CloneSyntheticGeometryRuntimeValue(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"])
            target := Map("left", 300, "top", 250, "width", 400, "height", 300)
            position := target.Clone()
            position["monitorKey"] := "monitor-a"
            fixture.Placement.VerifyResults := [false, verifySecond]
            rejected := SyntheticGeometryRuntimeDropRejected(fixture, root, position)
            Yunit.assert(rejected = !verifySecond && fixture.Placement.Plans.Length = 2)
            for plan in fixture.Placement.Plans {
               matchingPlan := false
               for windowPlan in plan["windows"] {
                  if (windowPlan["runtimeRecordId"] = root.RuntimeRecordId) {
                     matchingPlan := SyntheticGeometryRuntimeValuesEqual(windowPlan["target"]["geometry"], target)
                     break
                  }
               }
               Yunit.assert(matchingPlan, "each attempt keeps the requested frame for the selected window")
            }
            expected := verifySecond ? target : prior
            Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], expected), "rollback restores the old geometry after both verification attempts fail")
            Yunit.assert(root.WorkspaceId = (verifySecond ? fixture.DestinationWorkspaceId : fixture.SourceWorkspaceId))
         } finally fixture.Stop()
      }
   }

   T19_ResizeDoesNotUndoUnrelatedFramesAndStillFailsClosed() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         resize := CreateSyntheticGeometryResize(fixture, root, Map("left", 100, "top", 80, "width", 200, "height", 300), fixture.Monitors.Primary)
         unrelated := Map("left", 110, "top", 80, "width", 320, "height", 300)
         fixture.Placement.ResizeFrame := unrelated
         Yunit.assert(SyntheticGeometryResizeRejected(fixture, root, resize))
         Yunit.assert(!fixture.Runtime.IsSwitchingEnabled() && fixture.Model.GetRevision() = 0 && fixture.Placement.RollbackCount = 1)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], unrelated), "a different frame is not our write to undo")
      } finally fixture.Stop()
   }

   T22_OverviewDraftFailureRollsBackAssignmentAndExactNativeWrites() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         prior := root.State.Observed["geometry"].Clone()
         target := Map("left", 2260, "top", 120, "width", 420, "height", 320)
         edits := Map(root.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, root, fixture.DestinationWorkspaceId, target, fixture.Monitors.Secondary))
         fixture.Placement.VerifyResults := [false]
         Yunit.assert(SyntheticOverviewDraftRejected(fixture, fixture.DestinationWorkspaceId, edits))
         Yunit.assert(fixture.Placement.ApplyCount = 1 && fixture.Placement.RollbackCount = 1, "do not resend an already queued draft resize")
         Yunit.assert(root.WorkspaceId = fixture.SourceWorkspaceId && fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId && fixture.Model.GetRevision() = 0)
         Yunit.assert(!fixture.Runtime.GetDeferredOverviewPlacement(root.RuntimeRecordId) && SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], prior))
      } finally fixture.Stop()
   }

   T27_FailedTilePlacementDoesNotCommitTheLayout() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Runtime.TilingEnabled := true
         record := fixture.DestinationRecord
         workspaceId := fixture.DestinationWorkspaceId
         monitor := fixture.Monitors.Secondary
         layouts := Map(workspaceId, Map("monitor-b", Map("enabled", true, "root", Map("windowId", record.RuntimeRecordId))))
         prior := record.State.Observed["geometry"].Clone()
         fixture.Placement.VerifyResults := [false]
         Yunit.assert(SyntheticOverviewDraftRejected(fixture, workspaceId, Map(), layouts))
         Yunit.assert(!fixture.Model.GetWorkspace(workspaceId).LayoutsByMonitor.Count && fixture.Model.GetRevision() = 0)
         Yunit.assert(fixture.Placement.ApplyCount = 1 && fixture.Placement.RollbackCount = 1 && SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]["geometry"], prior))
      } finally fixture.Stop()
   }
