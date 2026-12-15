; Archived tests from tests\SyntheticWorkspacesGeometryRuntimeTests.ahk. They check the two-attempt transaction: replan after outside events, preflight refusal, delayed confirmation with WaitForPlan, and resize undo. Step 2 of the placement core simplification (2026-12-15) replaced that with one apply pass.
; These methods are not loaded by any suite.

   T18_RefusedOrClampedResizeRestoresPriorFrameWithoutStoppingSwitching() {
      for outcome in ["refused", "clamped"] {
         fixture := SyntheticGeometryRuntimeFixture()
         try {
            root := fixture.Runtime.Cache.GetByHwnd(1001)
            prior := fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"].Clone()
            resize := CreateSyntheticGeometryResize(fixture, root, Map("left", 100, "top", 80, "width", 200, "height", 300), fixture.Monitors.Primary)
            fixture.Placement.ResizeOutcome := outcome
            fixture.Placement.ResizeFrame := Map("left", 100, "top", 80, "width", 320, "height", 300)
            Yunit.assert(SyntheticGeometryResizeRejected(fixture, root, resize))
            Yunit.assert(fixture.Placement.UndoResizeCount = 1 && fixture.Placement.RollbackCount = 0 && fixture.Placement.ApplyCount = 1)
            Yunit.assert(fixture.Runtime.IsSwitchingEnabled() && fixture.Model.GetRevision() = 0 && !fixture.Runtime.LastSwitchError)
            Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], prior))
         } finally fixture.Stop()
      }
   }
