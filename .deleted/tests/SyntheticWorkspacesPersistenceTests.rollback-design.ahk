; Archived tests from tests\SyntheticWorkspacesPersistenceTests.ahk. They check the guarded transaction design: rollback of windows and workspace assignments, switching disabled after a failed placement, and retries blocked by outside events. Step 1 of the placement core simplification (2026-12-15) replaced that with best-effort placement.
; These methods are not loaded by any suite.

  T04_FailedTransactionDoesNotSaveCandidateAssignment() {
    global Yunit
    fixture := SyntheticPersistenceFixture()
    try {
      Yunit.assert(fixture.Persistence.Save(true), "the prior committed state must save")
      baselineSaveCount := fixture.Store.SaveCount
      baselineScheduleCount := fixture.Store.ScheduleCount
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      profileId := editor.MatchedProfileId
      fixture.Placement.VerifyResults := [false, false]
      rejected := false
      try fixture.Runtime.MoveWindowAndSwitchWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      catch Error
        rejected := true
      Yunit.assert(rejected && fixture.Placement.RollbackCount = 1, "the fake failed transaction must roll back")
      Yunit.assert(fixture.Store.SaveCount = baselineSaveCount && fixture.Store.ScheduleCount = baselineScheduleCount, "an uncommitted transaction must not write or queue state")
      Yunit.assert(FindSyntheticPersistenceTestProfile(fixture.Store.Current, profileId)["workspaceId"] = fixture.SourceWorkspaceId, "failed assignment must not enter the saved profile")
      Yunit.assert(editor.WorkspaceId = fixture.SourceWorkspaceId && fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId, "failed apply must keep the prior committed model")
    } finally fixture.Stop()
  }

  T09_EventsAndStopAfterFailedApplyDoNotSavePartialGeometry() {
    global Yunit
    fixture := SyntheticPersistenceFixture()
    try {
      Yunit.assert(fixture.Persistence.Save(true), "the original placement must save before the failed apply")
      editor := fixture.Runtime.Cache.GetByHwnd(fixture.EditorHwnd)
      profileId := editor.MatchedProfileId
      originalPlacement := CloneSyntheticPersistenceTestValue(FindSyntheticPersistenceTestProfile(fixture.Store.Current, profileId)["placementsByMonitor"]["monitor-a"])
      baselineSaveCount := fixture.Store.SaveCount
      baselineScheduleCount := fixture.Store.ScheduleCount
      fixture.Snapshots.SnapshotsByHwnd[fixture.EditorHwnd]["geometry"] := Map("left", 350, "top", 240, "width", 450, "height", 350)
      fixture.Placement.VerifyResults := [false, false]
      rejected := false
      try fixture.Runtime.MoveWindowAndSwitchWorkspace(fixture.DestinationWorkspaceId, fixture.EditorHwnd)
      catch Error
        rejected := true
      Yunit.assert(rejected && !fixture.Runtime.IsSwitchingEnabled(), "the failed apply must enter the safe stopped-switch state")
      fixture.Events.Emit("geometry", fixture.EditorHwnd)
      fixture.Runtime.Reconcile()
      fixture.Runtime.Stop()
      savedProfile := FindSyntheticPersistenceTestProfile(fixture.Store.Current, profileId)
      Yunit.assert(fixture.Store.SaveCount = baselineSaveCount && fixture.Store.ScheduleCount = baselineScheduleCount, "events and shutdown after a failed apply must not write or queue observed partial state")
      Yunit.assert(SyntheticPersistenceTestValuesEqual(savedProfile["placementsByMonitor"]["monitor-a"], originalPlacement), "post-failure events and shutdown must keep the last saved placement")
      Yunit.assert(savedProfile["workspaceId"] = fixture.SourceWorkspaceId, "post-failure cleanup must keep the last saved assignment")
    } finally fixture.Stop()
  }
