#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\PanelRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\PanelTray.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\PanelTrayHost.ahk
#Include ..\plugins\SyntheticWorkspaces\SettingsDescriptor.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesGeometryRuntimeTests)
else
   Yunit.Use(YunitWindow).Test(SyntheticWorkspacesGeometryRuntimeTests)

CloneSyntheticGeometryRuntimeValue(value) {
   if (value is Map) {
      clonedMap := Map()
      for propertyName, propertyValue in value
         clonedMap[propertyName] := CloneSyntheticGeometryRuntimeValue(propertyValue)
      return clonedMap
   }
   if (value is Array) {
      clonedArray := []
      for item in value
         clonedArray.Push(CloneSyntheticGeometryRuntimeValue(item))
      return clonedArray
   }
   return value
}

SyntheticGeometryRuntimeValuesEqual(firstValue, secondValue) {
   if (firstValue is Map) {
      if (!(secondValue is Map) || firstValue.Count != secondValue.Count)
         return false
      for propertyName, propertyValue in firstValue {
         if (!secondValue.Has(propertyName) || !SyntheticGeometryRuntimeValuesEqual(propertyValue, secondValue[propertyName]))
            return false
      }
      return true
   }
   if (IsNumber(firstValue) && IsNumber(secondValue))
      return Abs(firstValue - secondValue) < 0.00001
   return firstValue = secondValue
}

class SyntheticGeometryRuntimeMonitorDouble {
   __New() {
      this.Primary := Map("key", "monitor-a", "primary", true, "left", 0, "top", 0, "right", 1000, "bottom", 800, "workLeft", 0, "workTop", 0, "workRight", 1000, "workBottom", 800)
      this.Secondary := Map("key", "monitor-b", "primary", false, "left", 2000, "top", 0, "right", 3000, "bottom", 800, "workLeft", 2000, "workTop", 0, "workRight", 3000, "workBottom", 800)
      this.Monitors := [this.Primary, this.Secondary]
   }

   ReadMonitors() {
      return CloneSyntheticGeometryRuntimeValue(this.Monitors)
   }

   GetFallbackMonitorKey(monitors) {
      return "monitor-a"
   }
}

class SyntheticGeometryRuntimeSnapshotDouble {
   __New(monitorBackend) {
      this.MonitorBackend := monitorBackend
      this.SnapshotsByHwnd := Map()
      this.FullReadCount := 0
      this.CloseCount := 0
      this.AddWindow(1001, Map("left", 100, "top", 80, "width", 400, "height", 300))
      this.AddWindow(1002, Map("left", 2100, "top", 100, "width", 400, "height", 300))
   }

   AddWindow(windowHwnd, geometry) {
      this.SnapshotsByHwnd[windowHwnd] := Map(
         "hwnd", windowHwnd,
         "pid", windowHwnd + 1000,
         "rootOwnerHwnd", windowHwnd,
         "ownerHwnd", 0,
         "classification", "managed",
         "classificationReason", "controllable test window",
         "geometry", CloneSyntheticGeometryRuntimeValue(geometry),
         "resizable", true,
         "visible", true,
         "minimized", false,
         "maximized", false,
         "fullscreen", false,
         "topmost", false,
         "cloaked", false,
         "responsive", true,
         "stackIndex", windowHwnd - 1000
      )
   }

   SetGeometry(windowHwnd, geometry) {
      this.SnapshotsByHwnd[windowHwnd]["geometry"] := CloneSyntheticGeometryRuntimeValue(geometry)
   }

   ReadTopLevelWindowSnapshots() {
      this.FullReadCount += 1
      snapshots := []
      for windowHwnd, snapshot in this.SnapshotsByHwnd
         snapshots.Push(this.ReadWindowSnapshot(windowHwnd))
      return snapshots
   }

   ReadWindowSnapshot(windowHwnd) {
      if (!this.SnapshotsByHwnd.Has(windowHwnd))
         return 0
      snapshot := CloneSyntheticGeometryRuntimeValue(this.SnapshotsByHwnd[windowHwnd])
      snapshot["monitor"] := CloneSyntheticGeometryRuntimeValue(SyntheticWorkspaceGeometry.FindMonitorForRect(snapshot["geometry"], this.MonitorBackend.Monitors))
      return snapshot
   }

   Close() {
      this.CloseCount += 1
   }
}

class SyntheticGeometryRuntimePlacementDouble {
   __New(snapshotBackend) {
      this.SnapshotBackend := snapshotBackend
      this.ForegroundHwnd := 1001
      this.VerifyResults := []
      this.ApplyCount := 0
      this.RollbackCount := 0
      this.EmergencyCount := 0
      this.Plans := []
      this.ResizeOutcome := "exact"
      this.ResizeFrame := 0
      this.UndoResizeCount := 0
      this._appliedByHwnd := Map()
   }

   Start() {
      return true
   }

   ApplyPlan(plan) {
      this.ApplyCount += 1
      this.Plans.Push(plan)
      resizeWindow := plan["resizeWindow"]
      if (IsObject(resizeWindow) && this.ResizeOutcome = "refused")
         return Map("success", false, "unsafeStack", false, "reason", "resize refused")
      for windowPlan in plan["windows"] {
         windowHwnd := windowPlan["hwnd"]
         snapshot := this.SnapshotBackend.SnapshotsByHwnd[windowHwnd]
         if (!this._appliedByHwnd.Has(windowHwnd))
            this._appliedByHwnd[windowHwnd] := Map("prior", CloneSyntheticGeometryRuntimeValue(snapshot), "expected", Map())
         for propertyName in ["geometry", "topmost", "minimized", "maximized"] {
            if (!windowPlan.Get("apply" StrTitle(propertyName), false))
               continue
            targetValue := CloneSyntheticGeometryRuntimeValue(windowPlan["target"][propertyName])
            snapshot[propertyName] := IsObject(resizeWindow) && propertyName = "geometry" && IsObject(this.ResizeFrame) ? this.ResizeFrame.Clone() : targetValue
            this._appliedByHwnd[windowHwnd]["expected"][propertyName] := CloneSyntheticGeometryRuntimeValue(targetValue)
            if (propertyName = "geometry" && windowPlan.Get("draftResize", false))
               plan["draftSizeQueued"] := true
            if (propertyName = "minimized")
               snapshot["fullscreen"] := targetValue ? false : !!windowPlan["candidateDesired"].Get("fullscreen", false)
         }
      }
      if (!plan.Get("preserveForeground", false))
         this.ForegroundHwnd := plan.Get("focusHwnd", 0)
      return Map("success", true, "unsafeStack", false, "reason", "")
   }

   VerifyPlan(plan) {
      if (this.VerifyResults.Length)
         return this.VerifyResults.RemoveAt(1)
      resizeWindow := plan["resizeWindow"]
      return !IsObject(resizeWindow) || SyntheticGeometryRuntimeValuesEqual(this.SnapshotBackend.SnapshotsByHwnd[resizeWindow["hwnd"]]["geometry"], resizeWindow["target"]["geometry"])
   }

   UndoResize(plan, isExpectedFrame, continueCallback) {
      this.UndoResizeCount += 1
      resizeWindow := plan["resizeWindow"]
      snapshot := this.SnapshotBackend.SnapshotsByHwnd[resizeWindow["hwnd"]]
      if (!continueCallback.Call() || !isExpectedFrame.Call(snapshot["geometry"]))
         return false
      snapshot["geometry"] := resizeWindow["prior"]["geometry"].Clone()
      return true
   }

   RollbackPlan(plan) {
      this.RollbackCount += 1
      for windowHwnd, appliedState in this._appliedByHwnd {
         snapshot := this.SnapshotBackend.SnapshotsByHwnd[windowHwnd]
         for propertyName, expectedValue in appliedState["expected"] {
            if (SyntheticGeometryRuntimeValuesEqual(snapshot[propertyName], expectedValue))
               snapshot[propertyName] := CloneSyntheticGeometryRuntimeValue(appliedState["prior"][propertyName])
         }
      }
      this._appliedByHwnd := Map()
      return true
   }

   CompleteTransaction(transactionId) {
      this._appliedByHwnd := Map()
   }

   EmergencyRestore(records) {
      this.EmergencyCount += 1
      return true
   }

   RepairRecoveredUnsupported(records) {
      return []
   }

   GetForegroundHwnd() {
      return this.ForegroundHwnd
   }

   IsInternalWindow(windowHwnd) {
      return false
   }

   Close() {
      return true
   }
}

class SyntheticGeometryBackgroundPlacementDouble extends SyntheticGeometryRuntimePlacementDouble {
   RefuseBackground := false

   CanApplyBackgroundFrame(plan) => plan["resizeWindow"]["role"] = "inactive"

   ApplyPlan(plan) {
      if (this.RefuseBackground && plan.Get("backgroundFrame", false))
         return Map("success", false, "unsafeStack", false, "reason", "the test cover no longer hides this window")
      return super.ApplyPlan(plan)
   }
}

; Offscreen strategy on a fake desktop from x=0 to x=3000. Minimize hides a maximized window, and a later restore maximizes it again.
class SyntheticGeometryOffscreenPlacementDouble extends SyntheticGeometryRuntimePlacementDouble {
   __New(snapshotBackend) {
      super.__New(snapshotBackend)
      this.HiddenFrames := Map()
      this.Returned := []
   }

   GetInactiveWindowHandling() => "offscreen"

   IsOutside(frame) => frame["left"] + frame["width"] <= 0 || frame["left"] >= 3000 || frame["top"] + frame["height"] <= 0 || frame["top"] >= 800

   GetHiddenFrame(frame) {
      if (this.IsOutside(frame))
         return frame.Clone()
      return Map("left", Max(3100, frame["left"] + 3100), "top", frame["top"], "width", frame["width"], "height", frame["height"])
   }

   VerifyStackPlan(plan) => true

   ApplyPlan(plan) {
      for windowPlan in plan["windows"] {
         if (windowPlan.Get("hideOffscreen", false))
            this.HiddenFrames[windowPlan["hwnd"]] := windowPlan["visibleFrame"].Clone()
      }
      result := super.ApplyPlan(plan)
      for windowPlan in plan["windows"] {
         snapshot := this.SnapshotBackend.SnapshotsByHwnd[windowPlan["hwnd"]]
         if (windowPlan["applyMinimized"] && windowPlan["target"]["minimized"])
            snapshot["maximized"] := false
         if (windowPlan.Get("restoreHiddenMaximized", false))
            snapshot["maximized"] := true
      }
      return result
   }

   EmergencyRestore(records) {
      super.EmergencyRestore(records)
      for record in records {
         snapshot := this.SnapshotBackend.SnapshotsByHwnd.Get(record.Hwnd, 0)
         if (this.HiddenFrames.Has(record.Hwnd) && IsObject(snapshot) && this.IsOutside(snapshot["geometry"]))
            snapshot["geometry"] := record.State.Desired.Get("geometry", this.HiddenFrames[record.Hwnd]).Clone()
      }
      this.HiddenFrames := Map()
      return true
   }

   ReturnWindowsOnScreen(requests) {
      movedHwnds := []
      for request in requests {
         this.Returned.Push(request["hwnd"])
         this.SnapshotBackend.SnapshotsByHwnd[request["hwnd"]]["geometry"] := request["frame"].Clone()
         movedHwnds.Push(request["hwnd"])
      }
      return movedHwnds
   }
}

; The panel host without a window: it keeps what the panel asked for.
class SyntheticPanelHostDouble {
   __New() {
      this.States := []
      this.Commands := []
      this.Menus := []
      this.Scheduled := []
      this.Closed := false
   }
   Open(callback, state, settings) => this.States.Push(state)
   Close() => this.Closed := true
   Schedule(callback, delayMs) => this.Scheduled.Push(callback)
   SendState(state) => this.States.Push(state)
   WindowCommand(windowHwnd, action) => this.Commands.Push(windowHwnd ":" action)
   ShowMenu(items, x, y, callback) => this.Menus.Push(Map("items", items, "x", x, "y", y, "callback", callback))
}

class SyntheticGeometryRuntimeFixture {
   __New(background:=false, offscreen:=false) {
      workspaces := []
      slotMap := Map()
      workspaceNumber := 1
      for slotId in SyntheticWorkspaceModel.GetSlotIds() {
         workspaceId := "workspace-" workspaceNumber
         workspaces.Push(SyntheticWorkspaceRecord(workspaceId))
         slotMap[slotId] := workspaceId
         workspaceNumber += 1
      }
      this.Model := SyntheticWorkspaceModel(workspaces, slotMap, slotMap["n"])
      this.SourceWorkspaceId := slotMap["n"]
      this.DestinationWorkspaceId := slotMap["e"]
      this.Monitors := SyntheticGeometryRuntimeMonitorDouble()
      this.Snapshots := SyntheticGeometryRuntimeSnapshotDouble(this.Monitors)
      this.Placement := offscreen ? SyntheticGeometryOffscreenPlacementDouble(this.Snapshots) : background ? SyntheticGeometryBackgroundPlacementDouble(this.Snapshots) : SyntheticGeometryRuntimePlacementDouble(this.Snapshots)
      this.Runtime := SyntheticWorkspaceRuntime(this.Model, this.Snapshots, 0, 0, this.Placement, this.Monitors)
      this.Runtime.Start()
      this.DestinationRecord := this.Runtime.Cache.GetByHwnd(1002)
      this.DestinationRecord.AssignWorkspace(this.DestinationWorkspaceId)
      this.SavedSecondaryPlacement := SyntheticWorkspaceGeometry.Capture(this.Snapshots.SnapshotsByHwnd[1002]["geometry"], this.Monitors.Secondary)
      this.DestinationRecord.State.Desired["placement"] := CloneSyntheticGeometryRuntimeValue(this.SavedSecondaryPlacement)
      this.DestinationRecord.State.Desired["geometry"] := CloneSyntheticGeometryRuntimeValue(this.Snapshots.SnapshotsByHwnd[1002]["geometry"])
   }

   DisconnectSecondary() {
      this.Monitors.Monitors := [this.Monitors.Primary]
      this.Snapshots.SetGeometry(1002, Map("left", 20, "top", 30, "width", 400, "height", 300))
   }

   Stop() {
      this.Runtime.Stop()
   }
}

class SyntheticWorkspacesGeometryRuntimeTests {
   T22_UnconfirmedDraftPlacementKeepsTheAssignmentAndSwitching() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         target := Map("left", 2260, "top", 120, "width", 420, "height", 320)
         edits := Map(root.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, root, fixture.DestinationWorkspaceId, target, fixture.Monitors.Secondary))
         fixture.Placement.VerifyResults := [false, false]
         Yunit.assert(!SyntheticOverviewDraftRejected(fixture, fixture.DestinationWorkspaceId, edits), "an unconfirmed placement does not refuse the draft")
         Yunit.assert(root.WorkspaceId = fixture.DestinationWorkspaceId && fixture.Model.GetActiveWorkspaceId() = fixture.DestinationWorkspaceId, "the new assignment and destination stay")
         Yunit.assert(!fixture.Placement.RollbackCount && fixture.Runtime.IsSwitchingEnabled(), "no rollback and no stop")
      } finally fixture.Stop()
   }

   T27_UnconfirmedTilePlacementStillCommitsTheLayout() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Runtime.TilingEnabled := true
         record := fixture.DestinationRecord
         workspaceId := fixture.DestinationWorkspaceId
         layouts := Map(workspaceId, Map("monitor-b", Map("enabled", true, "root", Map("windowId", record.RuntimeRecordId))))
         fixture.Placement.VerifyResults := [false, false]
         Yunit.assert(!SyntheticOverviewDraftRejected(fixture, workspaceId, Map(), layouts))
         Yunit.assert(fixture.Model.GetWorkspace(workspaceId).LayoutsByMonitor.Count = 1 && !fixture.Placement.RollbackCount && fixture.Runtime.IsSwitchingEnabled())
      } finally fixture.Stop()
   }
   T_OffscreenSwitchHidesInactiveWindowsWithoutCoverBands() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         source := fixture.Runtime.Cache.GetByHwnd(1001)
         visible := Map("left", 100, "top", 80, "width", 400, "height", 300)
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         plan := fixture.Placement.Plans[1]
         Yunit.Assert(!plan["inactiveGroups"].Length, "offscreen mode must not plan a cover band for hidden windows")
         sourcePlan := plan["windows"][1]["hwnd"] = 1001 ? plan["windows"][1] : plan["windows"][2]
         Yunit.Assert(sourcePlan["hideOffscreen"] && sourcePlan["applyGeometry"] && SyntheticGeometryRuntimeValuesEqual(sourcePlan["visibleFrame"], visible))
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], Map("left", 3200, "top", 80, "width", 400, "height", 300)), "the hidden window must keep its size outside the desktop")
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(source.State.Desired["geometry"], visible), "desired geometry must keep the visible frame")
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(source.State.Desired["placement"], SyntheticWorkspaceGeometry.Capture(visible, fixture.Monitors.Primary)), "the saved placement must keep the visible frame")
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId))
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], visible), "an entered workspace must show its windows at their desired frames")
         Yunit.Assert(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"]["left"] = 5200 && fixture.DestinationRecord.State.Desired["geometry"]["left"] = 2100)
      } finally fixture.Stop()
   }

   T_AHiddenHungWindowIsRestoredWhenItsWorkspaceReturnsAndItResponds() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         source := fixture.Runtime.Cache.GetByHwnd(1001)
         visible := Map("left", 100, "top", 80, "width", 400, "height", 300)
         source.Responsive := false
         fixture.Snapshots.SnapshotsByHwnd[1001]["responsive"] := false
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         hidden := 0
         for entry in fixture.Placement.Plans[1]["hungWindows"] {
            if (entry["hwnd"] = 1001)
               hidden := entry
         }
         Yunit.Assert(IsObject(hidden) && hidden["hide"] && source.State.Desired.Get("hungMinimized", false), "the hidden hung window is queued and marked as minimized by Haribol")
         ; The window wakes up minimized, because its ghost got the minimize command.
         source.Responsive := true
         fixture.Snapshots.SnapshotsByHwnd[1001]["responsive"] := true
         fixture.Snapshots.SnapshotsByHwnd[1001]["minimized"] := true
         source.State.Observed["minimized"] := true
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId))
         restore := 0
         for windowPlan in fixture.Placement.Plans[fixture.Placement.Plans.Length]["windows"] {
            if (windowPlan["hwnd"] = 1001)
               restore := windowPlan
         }
         Yunit.Assert(IsObject(restore) && restore["applyMinimized"] && !restore["target"]["minimized"] && !restore["applyGeometry"] && SyntheticGeometryRuntimeValuesEqual(restore["target"]["geometry"], visible), "the return restores the window to its visible frame")
         Yunit.Assert(!source.State.Desired.Has("hungMinimized"), "the mark is removed after the restore")
      } finally fixture.Stop()
   }

   T_AltTabToAWindowOnAnotherWorkspaceWhileBusyFollowsItWithASwitch() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         ; Alt+Tab brings back the window of the source workspace while Haribol is busy.
         fixture.Placement.ForegroundHwnd := 1001
         fixture.Runtime._preparingOperation := true
         fixture.Runtime._handleNativeWindowEvent(Map("type", "activate", "hwnd", 1001))
         fixture.Runtime._preparingOperation := false
         Yunit.Assert(fixture.Model.GetActiveWorkspaceId() = fixture.DestinationWorkspaceId && fixture.Runtime._stackRepairRequested, "a busy runtime only remembers the activation")
         fixture.Runtime._lastStackRepairAt := 0
         fixture.Runtime._repairWorkspaceStack()
         Yunit.Assert(fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId, "the next repair switches to the workspace of the activated window")
         Yunit.Assert(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"]["left"] = 100, "the activated window is visible, not hidden again")
      } finally fixture.Stop()
   }

   T_CoverModeKeepsInactiveWindowsOnScreenBelowTheCovers() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         plan := fixture.Placement.Plans[1]
         sourcePlan := plan["windows"][1]["hwnd"] = 1001 ? plan["windows"][1] : plan["windows"][2]
         Yunit.Assert(plan["inactiveGroups"].Length = 1 && !sourcePlan["hideOffscreen"] && !sourcePlan["applyGeometry"], "cover mode must keep the cover band plan")
         Yunit.Assert(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"]["left"] = 100, "cover mode must not move inactive windows")
      } finally fixture.Stop()
   }

   T_RaisedHiddenWindowNeedsNoRepairAndAReturnedWindowIsHiddenAgain() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         source := fixture.Runtime.Cache.GetByHwnd(1001)
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         fixture.Snapshots.SnapshotsByHwnd[1001]["stackIndex"] := 0
         Yunit.Assert(fixture.Runtime._handleNativeWindowEvent(Map("type", "stack", "hwnd", 1001)))
         Yunit.Assert(!fixture.Runtime._stackRepairRequested && !fixture.Runtime._hiddenFrameQueue.Count, "a z-order change of a hidden window must not request a repair")
         fixture.Runtime._repairWorkspaceStack()
         Yunit.Assert(fixture.Placement.ApplyCount = 1, "no repair transaction may run")
         fixture.Snapshots.SetGeometry(1001, Map("left", 300, "top", 200, "width", 400, "height", 300))
         Yunit.Assert(fixture.Runtime._handleNativeWindowEvent(Map("type", "geometry", "hwnd", 1001)))
         Yunit.Assert(fixture.Runtime._hiddenFrameQueue.Has(source.RuntimeRecordId) && !fixture.Runtime._stackRepairRequested, "a returned window must queue one scoped move")
         Yunit.Assert(fixture.Runtime._applyNextHiddenFrame())
         plan := fixture.Placement.Plans[2]
         Yunit.Assert(plan["geometryOnly"] && plan["preserveForeground"] && !plan["focusHwnd"])
         for windowPlan in plan["windows"] {
            if (windowPlan["hwnd"] != 1001)
               Yunit.Assert(!windowPlan["applyGeometry"] && !windowPlan["applyMinimized"] && !windowPlan["applyTopmost"], "other windows must not change")
         }
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], Map("left", 3200, "top", 80, "width", 400, "height", 300)), "the window must hide at the frame of its desired geometry")
         Yunit.Assert(source.State.Desired["geometry"]["left"] = 100 && fixture.Model.GetActiveWorkspaceId() = fixture.DestinationWorkspaceId && fixture.Runtime.IsSwitchingEnabled())
      } finally fixture.Stop()
   }

   T_RefusedHiddenFrameKeepsSwitchingOn() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         fixture.Snapshots.SetGeometry(1001, Map("left", 300, "top", 200, "width", 400, "height", 300))
         fixture.Runtime._handleNativeWindowEvent(Map("type", "geometry", "hwnd", 1001))
         fixture.Placement.VerifyResults := [false, false]
         fixture.Runtime._applyNextHiddenFrame()
         Yunit.Assert(fixture.Runtime.IsSwitchingEnabled() && !fixture.Placement.RollbackCount && !fixture.Placement.EmergencyCount, "an unconfirmed scoped move must not stop switching")
      } finally fixture.Stop()
   }

   T_OffscreenMinimizesAMaximizedInactiveWindowAndRestoresIt() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         source := fixture.Runtime.Cache.GetByHwnd(1001)
         snapshot := fixture.Snapshots.SnapshotsByHwnd[1001]
         snapshot["maximized"] := true
         snapshot["geometry"] := Map("left", 0, "top", 0, "width", 1000, "height", 800)
         snapshot["normalGeometry"] := Map("left", 100, "top", 80, "width", 400, "height", 300)
         fixture.Runtime.Refresh()
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         sourcePlan := fixture.Placement.Plans[1]["windows"][1]["hwnd"] = 1001 ? fixture.Placement.Plans[1]["windows"][1] : fixture.Placement.Plans[1]["windows"][2]
         Yunit.Assert(sourcePlan["applyMinimized"] && !sourcePlan["hideOffscreen"] && !sourcePlan["applyGeometry"], "a maximized window must be hidden by minimize")
         Yunit.Assert(snapshot["minimized"] && !snapshot["maximized"] && snapshot["geometry"]["left"] = 0)
         Yunit.Assert(source.State.Desired["maximized"] && !source.State.Desired["minimized"])
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId))
         returnPlan := fixture.Placement.Plans[2]["windows"][1]["hwnd"] = 1001 ? fixture.Placement.Plans[2]["windows"][1] : fixture.Placement.Plans[2]["windows"][2]
         Yunit.Assert(returnPlan["restoreHiddenMaximized"] && returnPlan["applyMinimized"] && !returnPlan["applyGeometry"], "the entry must restore the window without a normal frame write")
         Yunit.Assert(!snapshot["minimized"] && snapshot["maximized"])
      } finally fixture.Stop()
   }

   T_DesiredGeometryNeverStoresAHiddenFrame() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         source := fixture.Runtime.Cache.GetByHwnd(1001)
         visible := Map("left", 100, "top", 80, "width", 400, "height", 300)
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         Yunit.Assert(fixture.Runtime._isOutsideMonitors(source.State.Observed["geometry"]))
         fixture.Runtime._captureDesiredPlacement(source.State.Desired, source.State.Observed)
         fixture.Runtime._captureVisibleFramesForExit()
         fixture.Runtime._saveActiveObservedAsDesired()
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(source.State.Desired["geometry"], visible), "no capture path may store the hidden frame")
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(source.State.Desired["placement"], SyntheticWorkspaceGeometry.Capture(visible, fixture.Monitors.Primary)))
      } finally fixture.Stop()
   }

   T_OffscreenDraftMoveToAnotherWorkspaceHidesAtTheNewFrame() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         record := fixture.Runtime.Cache.GetByHwnd(1001)
         target := Map("left", 300, "top", 200, "width", 400, "height", 300)
         edits := Map(record.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, record, fixture.DestinationWorkspaceId, target, fixture.Monitors.Primary))
         Yunit.Assert(fixture.Runtime.ApplyOverviewDraft(fixture.SourceWorkspaceId, edits, "", true))
         Yunit.Assert(record.WorkspaceId = fixture.DestinationWorkspaceId && !fixture.Runtime.GetDeferredOverviewPlacement(record.RuntimeRecordId), "the move must apply now, not wait in the deferred list")
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(record.State.Desired["geometry"], target) && fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"]["left"] = 3400)
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], target))
      } finally fixture.Stop()
   }

   T_StartupReturnsOnlyHiddenWindowsWithASavedPlacement() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         saved := Map("left", 150, "top", 100, "width", 400, "height", 300)
         fixture.Snapshots.SetGeometry(1001, Map("left", 5000, "top", 100, "width", 400, "height", 300))
         fixture.Snapshots.AddWindow(1003, Map("left", 6000, "top", 100, "width", 300, "height", 200))
         fixture.Runtime.Refresh()
         source := fixture.Runtime.Cache.GetByHwnd(1001)
         source.State.Desired["placement"] := SyntheticWorkspaceGeometry.Capture(saved, fixture.Monitors.Primary)
         Yunit.Assert(fixture.Runtime._returnHiddenWindowsAtStartup() = 1)
         Yunit.Assert(fixture.Placement.Returned.Length = 1 && fixture.Placement.Returned[1] = 1001, "only a hidden window with a saved placement may move")
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], saved) && SyntheticGeometryRuntimeValuesEqual(source.State.Desired["geometry"], saved))
         Yunit.Assert(fixture.Snapshots.SnapshotsByHwnd[1003]["geometry"]["left"] = 6000 && fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"]["left"] = 2100, "other windows keep their live frames")
      } finally fixture.Stop()
   }

   T_RestoreAllWindowsReturnsHiddenWindowsToTheirDesiredFrames() {
      fixture := SyntheticGeometryRuntimeFixture(false, true)
      try {
         Yunit.Assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         Yunit.Assert(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"]["left"] = 3200)
         Yunit.Assert(fixture.Runtime.RestoreAllWindows() && fixture.Placement.EmergencyCount = 1)
         Yunit.Assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], Map("left", 100, "top", 80, "width", 400, "height", 300)), "emergency restore must return a hidden window to its desired frame")
         Yunit.Assert(!fixture.Runtime.IsSwitchingEnabled())
      } finally fixture.Stop()
   }

   T_ExternalMaximizeAndRestoreOnInactiveWorkspaceKeepNativeFrames() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         record := fixture.DestinationRecord
         snapshot := fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]
         normal := snapshot["geometry"].Clone()
         maximized := Map("left", 2000, "top", 0, "width", 1000, "height", 800)
         snapshot["maximized"] := true
         snapshot["geometry"] := maximized.Clone()
         snapshot["normalGeometry"] := normal.Clone()
         fixture.Runtime.SwitchWorkspace(record.WorkspaceId)
         Yunit.assert(snapshot["maximized"] && SyntheticGeometryRuntimeValuesEqual(snapshot["geometry"], maximized))
         Yunit.assert(!fixture.Placement.Plans[fixture.Placement.Plans.Length]["windows"][2]["applyGeometry"])
         fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId)
         snapshot["maximized"] := false
         snapshot["geometry"] := normal.Clone()
         fixture.Runtime.SwitchWorkspace(record.WorkspaceId)
         Yunit.assert(!snapshot["maximized"] && SyntheticGeometryRuntimeValuesEqual(snapshot["geometry"], normal), "a system restore must not return to a stale full-size rectangle")
      } finally fixture.Stop()
   }

   T_RefusedBackgroundFrameStaysDeferredWithoutStoppingSwitching() {
      fixture := SyntheticGeometryRuntimeFixture(true)
      try {
         record := fixture.DestinationRecord
         target := Map("left", 2240, "top", 150, "width", 400, "height", 300)
         edits := Map(record.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, record, record.WorkspaceId, target, fixture.Monitors.Secondary))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.SourceWorkspaceId, edits, "", true))
         fixture.Placement.RefuseBackground := true
         fixture.Runtime._backgroundFramesReadyAt := 0
         Yunit.assert(!fixture.Runtime._applyNextBackgroundFrame() && fixture.Runtime.IsSwitchingEnabled() && fixture.Runtime.GetDeferredOverviewPlacement(record.RuntimeRecordId))
         Yunit.assert(!fixture.Runtime._backgroundFrameQueue.Count && !fixture.Placement.RollbackCount)
         fixture.Runtime.SwitchWorkspace(record.WorkspaceId)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Observed["geometry"], target))
      } finally fixture.Stop()
   }

   T_ExitKeepsARestoredPlacementOfAClosedWorkspace() {
      fixture := SyntheticGeometryRuntimeFixture(true)
      try {
         record := fixture.DestinationRecord
         Yunit.assert(record.WorkspaceId != fixture.Model.GetActiveWorkspaceId(), "the window is on a closed workspace")
         placement := SyntheticWorkspaceGeometry.Capture(Map("left", 2240, "top", 150, "width", 400, "height", 300), fixture.Monitors.Secondary)
         record.State.Desired := Map("workspaceId", record.WorkspaceId, "placement", placement)
         record.RestoredPlacementPending := true
         fixture.Runtime.Stop()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Desired["placement"], placement), "the exit must not replace a restored placement with the older observed frame")
         Yunit.assert(record.State.Desired["geometry"]["left"] = 2240 && record.State.Desired["geometry"]["width"] = 400, "the exit restore uses the frame of the placement")
      } finally fixture.Stop()
   }

   T_ExitReturnsAWindowOfAClosedWorkspaceAtItsStagedFrame() {
      fixture := SyntheticGeometryRuntimeFixture(true)
      try {
         record := fixture.DestinationRecord
         target := Map("left", 2240, "top", 150, "width", 400, "height", 300)
         edits := Map(record.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, record, record.WorkspaceId, target, fixture.Monitors.Secondary))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.SourceWorkspaceId, edits, "", true))
         fixture.Runtime.Stop()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Desired["geometry"], target), "the exit restore puts the window at its staged frame, so the next start finds it there")
      } finally fixture.Stop()
   }

   T_RestoreAllWindowsKeepsAStagedFrameOfAClosedWorkspace() {
      fixture := SyntheticGeometryRuntimeFixture(true)
      try {
         record := fixture.DestinationRecord
         target := Map("left", 2240, "top", 150, "width", 400, "height", 300)
         edits := Map(record.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, record, record.WorkspaceId, target, fixture.Monitors.Secondary))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.SourceWorkspaceId, edits, "", true))
         Yunit.assert(fixture.Runtime.GetDeferredOverviewPlacement(record.RuntimeRecordId), "the frame waits for its workspace")
         saved := fixture.Runtime.GetDeferredPlacementForSave(record.RuntimeRecordId)
         Yunit.assert(saved is Map && saved["monitorKey"] = fixture.Monitors.Secondary["key"] && SyntheticGeometryRuntimeValuesEqual(saved, SyntheticWorkspaceGeometry.Capture(target, fixture.Monitors.Secondary)), "the restart hand-off gets the staged frame")
         fixture.Runtime.RestoreAllWindows()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Desired["geometry"], target) && record.State.Desired.Has("placement"), "exit restores and saves the window with the staged frame")
      } finally fixture.Stop()
   }

   T_BackgroundFrameMovesOneInactiveWindowWithoutSwitching() {
      fixture := SyntheticGeometryRuntimeFixture(true)
      try {
         record := fixture.DestinationRecord
         target := Map("left", 2240, "top", 150, "width", 400, "height", 300)
         edits := Map(record.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, record, record.WorkspaceId, target, fixture.Monitors.Secondary))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.SourceWorkspaceId, edits, "", true))
         Yunit.assert(fixture.Runtime.GetDeferredOverviewPlacement(record.RuntimeRecordId) && fixture.Placement.ApplyCount = 1)
         Yunit.assert(!fixture.Runtime._applyNextBackgroundFrame(), "do not write immediately after applying the selected workspace")
         fixture.Runtime._backgroundFramesReadyAt := 0
         Yunit.assert(fixture.Runtime._applyNextBackgroundFrame())
         plan := fixture.Placement.Plans[2]
         Yunit.assert(plan["backgroundFrame"] && plan["resizeWindow"]["hwnd"] = record.Hwnd && plan["preserveForeground"] && !plan["focusHwnd"])
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Observed["geometry"], target) && !fixture.Runtime.GetDeferredOverviewPlacement(record.RuntimeRecordId))
         Yunit.assert(fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId && fixture.Placement.ForegroundHwnd = 1001)
         Yunit.assert(!fixture.Runtime._applyNextBackgroundFrame() && fixture.Placement.ApplyCount = 2)
      } finally fixture.Stop()
   }

   T28_MaximizedWindowMovesThenRestoresThroughTheDraft() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         record := fixture.Runtime.Cache.GetByHwnd(1001)
         fullFrame := Map("left", 0, "top", 0, "width", 1000, "height", 800)
         normalFrame := Map("left", 100, "top", 80, "width", 400, "height", 300)
         snapshot := fixture.Snapshots.SnapshotsByHwnd[1001]
         snapshot["geometry"] := fullFrame.Clone()
         snapshot["normalGeometry"] := normalFrame.Clone()
         snapshot["maximized"] := true
         fixture.Runtime.Refresh()
         edit := CreateSyntheticOverviewDraftEdit(fixture, record, fixture.DestinationWorkspaceId, fullFrame, fixture.Monitors.Primary)
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.DestinationWorkspaceId, Map(record.RuntimeRecordId, edit), record.RuntimeRecordId))
         Yunit.assert(record.WorkspaceId = fixture.DestinationWorkspaceId && snapshot["maximized"])
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Desired["placement"], SyntheticWorkspaceGeometry.Capture(normalFrame, fixture.Monitors.Primary)))
         edit := CreateSyntheticOverviewDraftEdit(fixture, record, fixture.DestinationWorkspaceId, normalFrame, fixture.Monitors.Primary)
         edit["restoreMaximized"] := true
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.DestinationWorkspaceId, Map(record.RuntimeRecordId, edit), record.RuntimeRecordId))
         Yunit.assert(!snapshot["maximized"] && SyntheticGeometryRuntimeValuesEqual(snapshot["geometry"], normalFrame))
      } finally fixture.Stop()
   }

   T29_FullscreenEntryChecksOnlyTheDestinationMonitor() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         source := fixture.Runtime.Cache.GetByHwnd(1001)
         blocker := fixture.DestinationRecord
         blocker.State.Observed["fullscreen"] := true
         Yunit.assert(fixture.Runtime.CanEnterWorkspace(source, blocker.WorkspaceId, "monitor-a"))
         Yunit.assert(!fixture.Runtime.CanEnterWorkspace(source, blocker.WorkspaceId, "monitor-b"))
         source.State.Observed["topmost"] := true
         Yunit.assert(fixture.Runtime.CanEnterWorkspace(source, blocker.WorkspaceId, "monitor-b"))
         source.State.Observed["topmost"] := false
         blocker.State.Observed["minimized"] := true
         blocker.State.Observed["fullscreen"] := false
         blocker.State.Desired["fullscreen"] := true
         blocker.State.Desired["specialMonitorKey"] := "monitor-b"
         Yunit.assert(!fixture.Runtime.CanEnterWorkspace(source, blocker.WorkspaceId, "monitor-b"), "a fullscreen window still holds its own inactive workspace")
      } finally fixture.Stop()
   }

   T30_ExitReadsCurrentVisibleFramesOnInactiveWorkspaces() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         record := fixture.DestinationRecord
         latest := Map("left", 2220, "top", 130, "width", 540, "height", 420)
         fixture.Snapshots.SetGeometry(record.Hwnd, latest)
         fixture.Runtime._captureVisibleFramesForExit()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Desired["geometry"], latest) && !fixture.Placement.ApplyCount)
         fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]["visible"] := false
         fixture.Snapshots.SetGeometry(record.Hwnd, Map("left", 2000, "top", 0, "width", 300, "height", 200))
         fixture.Runtime._captureVisibleFramesForExit()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Desired["geometry"], latest), "do not save a hidden window frame")
      } finally fixture.Stop()
   }

   T31_NewWindowUsesTheLastFreeWorkspaceOnItsMonitor() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         visited := fixture.Model.GetWorkspaceIdForSlot("s")
         fixture.Runtime.SwitchWorkspace(visited)
         fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId)
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         root.State.Observed["fullscreen"] := true
         fixture.Snapshots.AddWindow(1003, Map("left", 160, "top", 120, "width", 400, "height", 300))
         record := fixture.Runtime._acceptWindowSnapshot(1003, fixture.Snapshots.ReadWindowSnapshot(1003))
         Yunit.assert(record.WorkspaceId = visited && fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId)
         fixture.Snapshots.AddWindow(1004, Map("left", 2110, "top", 130, "width", 400, "height", 300))
         record := fixture.Runtime._acceptWindowSnapshot(1004, fixture.Snapshots.ReadWindowSnapshot(1004))
         Yunit.assert(record.WorkspaceId = fixture.SourceWorkspaceId, "fullscreen on the first monitor does not take this spot")
      } finally fixture.Stop()
   }

   T01_SwitchCapturesRefreshedSourceAsNormalizedGeometry() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         sourceGeometry := Map("left", 250, "top", 200, "width", 500, "height", 400)
         fixture.Snapshots.SetGeometry(1001, sourceGeometry)
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         savedPlacement := fixture.Runtime.Cache.GetByHwnd(1001).State.Desired["placement"]
         Yunit.assert(savedPlacement["monitorKey"] = "monitor-a", "source save should use its stable monitor key")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(savedPlacement["normalized"], Map("left", 0.25, "top", 0.25, "width", 0.5, "height", 0.5)), "source save should use the refreshed rectangle relative to the work area")
      } finally fixture.Stop()
   }

   T02_MissingMonitorProjectsWithoutReplacingItsPlacement() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.DisconnectSecondary()
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         desiredState := fixture.DestinationRecord.State.Desired
         expectedGeometry := Map("left", 100, "top", 100, "width", 400, "height", 300)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], expectedGeometry), "missing monitor should project normalized destination geometry onto the fallback monitor")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(desiredState["placement"], fixture.SavedSecondaryPlacement), "projection must keep the original missing-monitor placement unchanged")
         Yunit.assert(desiredState.Has("temporaryFallback") && desiredState["temporaryFallback"]["monitorKey"] = "monitor-a", "projection should record a temporary fallback for later user-move detection")
      } finally fixture.Stop()
   }

   T03_ReconnectReturnsAnUnchangedProjectionToItsSavedMonitor() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.DisconnectSecondary()
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId)
         fixture.Monitors.Monitors := [fixture.Monitors.Primary, fixture.Monitors.Secondary]
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         desiredState := fixture.DestinationRecord.State.Desired
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], Map("left", 2100, "top", 100, "width", 400, "height", 300)), "reconnected monitor should receive its original saved placement when the projection was untouched")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(desiredState["placement"], fixture.SavedSecondaryPlacement) && !desiredState.Has("temporaryFallback"), "successful return should clear only the temporary projection marker")
      } finally fixture.Stop()
   }

   T04_UserMoveOnTheFallbackReplacesTheMissingMonitorPlacement() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.DisconnectSecondary()
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         userGeometry := Map("left", 300, "top", 220, "width", 450, "height", 350)
         fixture.Snapshots.SetGeometry(1002, userGeometry)
         fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId)
         desiredState := fixture.DestinationRecord.State.Desired
         expectedPlacement := SyntheticWorkspaceGeometry.Capture(userGeometry, fixture.Monitors.Primary)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(desiredState["placement"], expectedPlacement) && !desiredState.Has("temporaryFallback"), "an explicit user move on the projection should accept the new fallback-monitor placement")
         fixture.Monitors.Monitors := [fixture.Monitors.Primary, fixture.Monitors.Secondary]
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], userGeometry), "reconnecting the old monitor must not undo an accepted user move")
      } finally fixture.Stop()
   }

   T06_NormalizedPlacementAdaptsToAChangedWorkArea() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Snapshots.SetGeometry(1001, Map("left", 250, "top", 200, "width", 500, "height", 400))
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         fixture.Monitors.Primary["workRight"] := 2000
         fixture.Monitors.Primary["workBottom"] := 1000
         fixture.Monitors.Primary["right"] := 2000
         fixture.Monitors.Primary["bottom"] := 1000
         fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], Map("left", 500, "top", 250, "width", 1000, "height", 500)), "returning to a workspace should resolve normalized geometry against the current monitor work area")
      } finally fixture.Stop()
   }

   T07_MissingMonitorKeepsAMaximizedWindowOnTheFallbackWorkArea() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         savedMaximizedGeometry := Map("left", 2000, "top", 0, "width", 1000, "height", 800)
         fixture.Snapshots.SetGeometry(1002, savedMaximizedGeometry)
         fixture.Snapshots.SnapshotsByHwnd[1002]["maximized"] := true
         fixture.DestinationRecord.State.Desired["geometry"] := CloneSyntheticGeometryRuntimeValue(savedMaximizedGeometry)
         fixture.DestinationRecord.State.Desired["maximized"] := true
         fixture.DestinationRecord.State.Desired["specialMonitorKey"] := "monitor-b"
         fixture.DisconnectSecondary()
         fallbackWorkArea := Map("left", 0, "top", 0, "width", 1000, "height", 800)
         fixture.Snapshots.SetGeometry(1002, fallbackWorkArea)
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], fallbackWorkArea), "a maximized window from a missing monitor must remain reachable on the fallback work area")
         Yunit.assert(fixture.DestinationRecord.State.Desired["specialMonitorKey"] = "monitor-b", "temporary fallback must keep the maximized window's original monitor for reconnection")
      } finally fixture.Stop()
   }

   T08_UnchangedSpecialWindowProjectionReturnsToItsOriginalMonitor() {
      global Yunit
      for specialStateName in ["fullscreen", "maximized"] {
         fixture := SyntheticGeometryRuntimeFixture()
         try {
            savedSpecialGeometry := Map("left", 2000, "top", 0, "width", 1000, "height", 800)
            fixture.Snapshots.SetGeometry(1002, savedSpecialGeometry)
            fixture.Snapshots.SnapshotsByHwnd[1002][specialStateName] := true
            fixture.DestinationRecord.State.Desired["geometry"] := CloneSyntheticGeometryRuntimeValue(savedSpecialGeometry)
            fixture.DestinationRecord.State.Desired[specialStateName] := true
            fixture.DestinationRecord.State.Desired["specialMonitorKey"] := "monitor-b"
            fixture.DisconnectSecondary()
            fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
            fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId)
            Yunit.assert(fixture.DestinationRecord.State.Desired["specialMonitorKey"] = "monitor-b", "leaving an untouched " specialStateName " fallback must keep its missing monitor key")
            fixture.Monitors.Monitors := [fixture.Monitors.Primary, fixture.Monitors.Secondary]
            fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
            if (specialStateName = "maximized")
               Yunit.assert(!fixture.Placement.Plans[fixture.Placement.Plans.Length]["windows"][2]["applyGeometry"], "do not simulate maximized monitor changes with a normal frame write")
            else
               Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], savedSpecialGeometry), "reconnecting the monitor should return the unchanged fullscreen window to its original monitor")
            Yunit.assert(!fixture.DestinationRecord.State.Desired.Has("temporaryFallback"), "a returned " specialStateName " window should clear its temporary projection marker")
         } finally fixture.Stop()
      }
   }

   T09_ActiveWorkspaceKeepsNormalizedIntentAfterWorkAreaChange() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Snapshots.SetGeometry(1001, Map("left", 250, "top", 200, "width", 500, "height", 400))
         fixture.Runtime.SwitchWorkspace(fixture.SourceWorkspaceId)
         sourceRecord := fixture.Runtime.Cache.GetByHwnd(1001)
         originalPlacement := CloneSyntheticGeometryRuntimeValue(sourceRecord.State.Desired["placement"])
         fixture.Monitors.Primary["workRight"] := 2000
         fixture.Monitors.Primary["workBottom"] := 1000
         fixture.Monitors.Primary["right"] := 2000
         fixture.Monitors.Primary["bottom"] := 1000
         fixture.Runtime.Reconcile()
         expectedGeometry := Map("left", 500, "top", 250, "width", 1000, "height", 500)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], expectedGeometry), "a work-area change while the workspace stays active should restore its existing normalized intent")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(sourceRecord.State.Desired["placement"], originalPlacement), "system topology changes must not recapture old pixel geometry as new normalized intent")
      } finally fixture.Stop()
   }

   T10_SystemReflowOnFallbackKeepsTheMissingMonitorPlacement() {
      global Yunit
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.DisconnectSecondary()
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         fixture.Monitors.Primary["workRight"] := 800
         fixture.Monitors.Primary["workBottom"] := 600
         fixture.Monitors.Primary["right"] := 800
         fixture.Monitors.Primary["bottom"] := 600
         fixture.Snapshots.SetGeometry(1002, Map("left", 20, "top", 30, "width", 400, "height", 300))
         fixture.Runtime.Reconcile()
         desiredState := fixture.DestinationRecord.State.Desired
         expectedFallback := Map("left", 80, "top", 75, "width", 320, "height", 225)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], expectedFallback), "a changed fallback work area should re-project the saved normalized geometry")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(desiredState["placement"], fixture.SavedSecondaryPlacement), "Windows reflow after a topology change must not replace the missing-monitor placement as a user move")
         fixture.Monitors.Monitors := [fixture.Monitors.Primary, fixture.Monitors.Secondary]
         fixture.Runtime.Reconcile()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], Map("left", 2100, "top", 100, "width", 400, "height", 300)), "reconnection after fallback reflow should still restore the original monitor geometry")
         Yunit.assert(!fixture.DestinationRecord.State.Desired.Has("temporaryFallback"), "successful reconnection should clear the temporary fallback marker")
      } finally fixture.Stop()
   }

   T11_PositionedDropPhysicallyMovesInactiveOwnerGroupAndKeepsFocus() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         fixture.Snapshots.AddWindow(1010, Map("left", 150, "top", 120, "width", 200, "height", 100))
         dialogSnapshot := fixture.Snapshots.SnapshotsByHwnd[1010]
         dialogSnapshot["classification"] := "owned-dialog"
         dialogSnapshot["ownerHwnd"] := 1001
         dialogSnapshot["rootOwnerHwnd"] := 1001
         fixture.Placement.ForegroundHwnd := 8001
         unrelatedGeometry := CloneSyntheticGeometryRuntimeValue(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"])
         position := Map("monitorKey", "monitor-b", "left", 2430, "top", 260, "width", 400, "height", 300)
         fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, 1001, true, root.RuntimeRecordId, 0, position)
         Yunit.assert(fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId && fixture.Placement.ForegroundHwnd = 8001, "drop preserves the active workspace and overview foreground")
         Yunit.assert(root.WorkspaceId = fixture.DestinationWorkspaceId && fixture.Runtime.Cache.GetByHwnd(1010).WorkspaceId = fixture.DestinationWorkspaceId, "the group must move together")
         expectedGeometry := Map("left", 2430, "top", 260, "width", 400, "height", 300)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], expectedGeometry), "the inactive native window must reach the drop position immediately")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(dialogSnapshot["geometry"], Map("left", 2480, "top", 300, "width", 200, "height", 100)), "a reachable dialog must keep its offset from its owner")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], unrelatedGeometry), "do not move unrelated inactive windows")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(root.State.Desired["placement"], SyntheticWorkspaceGeometry.Capture(expectedGeometry, fixture.Monitors.Secondary)))
         fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], expectedGeometry), "switching to the destination must use the committed drop")
      } finally fixture.Stop()
   }

   T12_SameWorkspaceDropClampsPositionButDoesNotResize() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         fixture.Snapshots.SetGeometry(1001, Map("left", 100, "top", 80, "width", 120, "height", 48))
         position := Map("monitorKey", "monitor-a", "left", -60, "top", 850, "width", 120, "height", 48)
         fixture.Runtime.MoveWindowToWorkspace(fixture.SourceWorkspaceId, 1001, true, root.RuntimeRecordId, 0, position)
         expectedGeometry := Map("left", 0, "top", 752, "width", 120, "height", 48)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"], expectedGeometry))
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(root.State.Desired["geometry"], expectedGeometry))
         Yunit.assert(root.WorkspaceId = fixture.SourceWorkspaceId && fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId)
      } finally fixture.Stop()
   }

   T13_StaleGeometryWorkAreaAndSpecialWindowsRejectBeforeApply() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         position := Map("monitorKey", "monitor-a", "left", 200, "top", 160, "width", 400, "height", 300, "workLeft", 0, "workTop", 0, "workRight", 1000, "workBottom", 800)
         applyCount := fixture.Placement.ApplyCount
         fixture.Monitors.Primary["workTop"] := 40
         Yunit.assert(SyntheticGeometryRuntimeDropRejected(fixture, root, position), "the monitor's fresh work area no longer matches the preview")
         fixture.Monitors.Primary["workTop"] := 0
         position["width"] := 401
         Yunit.assert(SyntheticGeometryRuntimeDropRejected(fixture, root, position), "drop must not resize a changed window")
         position["width"] := 400
         snapshot := fixture.Snapshots.SnapshotsByHwnd[1001]
         for flag in ["maximized", "minimized", "fullscreen"] {
            snapshot[flag] := true
            Yunit.assert(SyntheticGeometryRuntimeDropRejected(fixture, root, position), "a special state cannot take a normal position")
            snapshot[flag] := false
         }
         position["monitorKey"] := "missing-monitor"
         Yunit.assert(SyntheticGeometryRuntimeDropRejected(fixture, root, position), "do not relocate a stale drop to the fallback monitor")
         Yunit.assert(fixture.Placement.ApplyCount = applyCount && fixture.Runtime.IsSwitchingEnabled() && root.WorkspaceId = fixture.SourceWorkspaceId)
      } finally fixture.Stop()
   }

   T15_PositionedDropRejectsTilingOnTheSelectedMonitorOnly() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         layouts := fixture.Model.GetWorkspace(fixture.DestinationWorkspaceId).LayoutsByMonitor
         layouts["monitor-a"] := Map("templateId", "two-columns")
         position := Map("monitorKey", "monitor-a", "left", 200, "top", 160, "width", 400, "height", 300)
         Yunit.assert(SyntheticGeometryRuntimeDropRejected(fixture, root, position) && fixture.Placement.ApplyCount = 0)
         position["monitorKey"] := "monitor-b"
         position["left"] := 2400
         Yunit.assert(!SyntheticGeometryRuntimeDropRejected(fixture, root, position) && fixture.Placement.ApplyCount = 1)
      } finally fixture.Stop()
   }

   T16_ResizeOnlyChangesTheSelectedInactiveRootAndKeepsFocus() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.DestinationRecord
         fixture.Snapshots.AddWindow(1010, Map("left", 2150, "top", 120, "width", 200, "height", 100))
         dialog := fixture.Snapshots.SnapshotsByHwnd[1010]
         dialog["classification"] := "owned-dialog"
         dialog["ownerHwnd"] := root.Hwnd
         dialog["rootOwnerHwnd"] := root.Hwnd
         fixture.Placement.ForegroundHwnd := 8001
         fixture.Snapshots.SetGeometry(1001, Map("left", 100, "top", 80, "width", 120, "height", 48))
         target := Map("left", 2030, "top", 100, "width", 470, "height", 350)
         resize := CreateSyntheticGeometryResize(fixture, root, target, fixture.Monitors.Secondary)
         fixture.Runtime.ResizeWindowInWorkspace(root.WorkspaceId, root.Hwnd, root.RuntimeRecordId, 0, resize)
         Yunit.assert(fixture.Model.GetActiveWorkspaceId() = fixture.SourceWorkspaceId && root.WorkspaceId = fixture.DestinationWorkspaceId && fixture.Placement.ForegroundHwnd = 8001)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], target))
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(root.State.Desired["placement"], SyntheticWorkspaceGeometry.Capture(target, fixture.Monitors.Secondary)))
         Yunit.assert(dialog["geometry"]["left"] = 2150 && dialog["geometry"]["width"] = 200 && fixture.Runtime.Cache.GetByHwnd(1010).WorkspaceId = fixture.DestinationWorkspaceId)
         Yunit.assert(fixture.Snapshots.SnapshotsByHwnd[1001]["geometry"]["width"] = 120, "do not correct unrelated active windows while resizing")
         Yunit.assert(fixture.Model.GetRevision() = 1 && fixture.Placement.ApplyCount = 1)
      } finally fixture.Stop()
   }

   T17_ResizeRejectsStaleOrUnsupportedGeometryWithoutApplying() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         root := fixture.Runtime.Cache.GetByHwnd(1001)
         target := Map("left", 100, "top", 80, "width", 440, "height", 340)
         resize := CreateSyntheticGeometryResize(fixture, root, target, fixture.Monitors.Primary)
         for fieldName, wrongValue in Map("left", 120, "width", 1001, "workTop", 1, "monitorKey", "missing-monitor") {
            rejected := resize.Clone()
            rejected[fieldName] := wrongValue
            Yunit.assert(SyntheticGeometryResizeRejected(fixture, root, rejected))
         }
         Yunit.assert(SyntheticGeometryResizeRejected(fixture, root, resize, fixture.DestinationWorkspaceId), "do not move a window to another workspace to resize it")
         resize["expected"]["top"] += 1
         Yunit.assert(SyntheticGeometryResizeRejected(fixture, root, resize), "the entire prior physical frame must still match")
         resize["expected"]["top"] -= 1
         fixture.Snapshots.SnapshotsByHwnd[1001]["resizable"] := false
         Yunit.assert(SyntheticGeometryResizeRejected(fixture, root, resize), "a normal fixed-size frame must not be resized")
         Yunit.assert(fixture.Placement.ApplyCount = 0 && fixture.Runtime.IsSwitchingEnabled() && fixture.Model.GetRevision() = 0)
      } finally fixture.Stop()
   }

   T20_OverviewDraftAppliesOnlySelectedWorkspaceFramesAndKeepsTheRestForFocusEntry() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         first := fixture.Runtime.Cache.GetByHwnd(1001)
         second := fixture.DestinationRecord
         deferredId := fixture.Model.GetWorkspaceIdForSlot("s")
         firstTarget := Map("left", 2170, "top", 160, "width", 460, "height", 320)
         secondTarget := Map("left", 2340, "top", 230, "width", 400, "height", 300)
         priorSecond := fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"].Clone()
         edits := Map(first.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, first, fixture.DestinationWorkspaceId, firstTarget, fixture.Monitors.Secondary),
            second.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, second, deferredId, secondTarget, fixture.Monitors.Secondary))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.DestinationWorkspaceId, edits, first.RuntimeRecordId))
         Yunit.assert(fixture.Model.GetActiveWorkspaceId() = fixture.DestinationWorkspaceId && fixture.Placement.ForegroundHwnd = 1001, "focus must use the final assignment")
         Yunit.assert(first.WorkspaceId = fixture.DestinationWorkspaceId && second.WorkspaceId = deferredId && fixture.Model.GetRevision() = 1)
         Yunit.assert(fixture.Placement.Plans[1].Get("draftSizeQueued", false) && SyntheticGeometryRuntimeValuesEqual(first.State.Observed["geometry"], firstTarget), "a final moved and resized frame can apply exactly")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(second.State.Observed["geometry"], priorSecond) && SyntheticGeometryRuntimeValuesEqual(second.State.Desired["geometry"], priorSecond), "do not write or save inactive draft geometry")
         deferred := fixture.Runtime.GetDeferredOverviewPlacement(second.RuntimeRecordId)
         Yunit.assert(deferred["left"] = 2340 && deferred["monitorKey"] = "monitor-b")
         deferred["left"] := -100
         fixture.Runtime.RestoreOverviewFocus(first.RuntimeRecordId)
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], priorSecond), "focus recovery must not consume future frames")
         fixture.Runtime.FocusWorkspaceWindow(second.RuntimeRecordId)
         Yunit.assert(fixture.Model.GetActiveWorkspaceId() = deferredId && fixture.Placement.ForegroundHwnd = 1002)
         Yunit.assert(!fixture.Runtime.GetDeferredOverviewPlacement(second.RuntimeRecordId) && SyntheticGeometryRuntimeValuesEqual(second.State.Observed["geometry"], secondTarget), "entry applies the latest detached frame once")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(second.State.Desired["placement"], SyntheticWorkspaceGeometry.Capture(secondTarget, fixture.Monitors.Secondary)))
      } finally fixture.Stop()
   }

   T21_StaleDraftRejectsEveryEditBeforeChangingMembershipOrFrames() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         first := fixture.Runtime.Cache.GetByHwnd(1001)
         second := fixture.DestinationRecord
         firstTarget := Map("left", 2140, "top", 150, "width", 400, "height", 300)
         secondTarget := Map("left", 2330, "top", 120, "width", 400, "height", 300)
         edits := Map(first.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, first, fixture.DestinationWorkspaceId, firstTarget, fixture.Monitors.Secondary),
            second.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, second, fixture.DestinationWorkspaceId, secondTarget, fixture.Monitors.Secondary))
         fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"]["left"] += 1
         Yunit.assert(SyntheticOverviewDraftRejected(fixture, fixture.DestinationWorkspaceId, edits))
         Yunit.assert(first.WorkspaceId = fixture.SourceWorkspaceId && second.WorkspaceId = fixture.DestinationWorkspaceId && fixture.Placement.ApplyCount = 0)
         Yunit.assert(fixture.Runtime.IsSwitchingEnabled() && fixture.Model.GetRevision() = 0 && !fixture.Runtime.GetDeferredOverviewPlacement(first.RuntimeRecordId))
      } finally fixture.Stop()
   }

   T23_StaleDeferredGeometryDoesNotBlockNormalWorkspaceEntry() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         record := fixture.DestinationRecord
         target := Map("left", 2470, "top", 120, "width", 400, "height", 300)
         edits := Map(record.RuntimeRecordId, CreateSyntheticOverviewDraftEdit(fixture, record, fixture.DestinationWorkspaceId, target, fixture.Monitors.Secondary))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.SourceWorkspaceId, edits, "", true))
         Yunit.assert(fixture.Runtime.GetDeferredOverviewPlacement(record.RuntimeRecordId)["left"] = 2470)
         fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"]["left"] += 10
         Yunit.assert(fixture.Runtime.SwitchWorkspace(fixture.DestinationWorkspaceId))
         Yunit.assert(fixture.Runtime.IsSwitchingEnabled() && !fixture.Runtime.GetDeferredOverviewPlacement(record.RuntimeRecordId))
         Yunit.assert(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"]["left"] != 2470, "do not apply a deferred request against a changed frame")
      } finally fixture.Stop()
   }

   T24_NestedTilesApplyTogetherOnlyOnEntryAndKeepFreeformPlacement() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Runtime.TilingEnabled := true
         workspaceId := fixture.DestinationWorkspaceId
         monitor := fixture.Monitors.Secondary
         standalone := Map("left", 2100, "top", 100, "width", 400, "height", 300)
         for windowHwnd in [1003, 1004, 1005]
            fixture.Snapshots.AddWindow(windowHwnd, standalone)
         fixture.Runtime.Refresh()
         roots := []
         for windowHwnd in [1002, 1003, 1004, 1005] {
            record := fixture.Runtime.Cache.GetByHwnd(windowHwnd)
            record.AssignWorkspace(workspaceId)
            roots.Push(Map("windowId", record.RuntimeRecordId))
         }
         split := Map("axis", "x", "share", 551, "first", roots[1], "second", Map("axis", "y", "share", 500, "first", roots[2], "second", roots[3]))
         layouts := Map(workspaceId, Map("monitor-b", Map("enabled", true, "root", split)))
         frames := SyntheticWorkspaceTiles.GetFrames(split, monitor)
         edits := Map()
         for runtimeId, frame in frames {
            record := fixture.Runtime.Cache.GetByRuntimeId(runtimeId)
            edit := CreateSyntheticOverviewDraftEdit(fixture, record, workspaceId, frame, monitor)
            edit["layoutKind"] := "tile"
            edits[runtimeId] := edit
         }
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.SourceWorkspaceId, edits, "", true, 0, layouts))
         Yunit.assert(fixture.Runtime.GetOverviewTileRoot(workspaceId, "monitor-b")["share"] = 551)
         Yunit.assert(fixture.Model.GetWorkspace(workspaceId).LayoutsByMonitor["monitor-b"]["tileTree"] == "", "session-only tiles do not enter the saved tree")
         for windowHwnd in [1002, 1003, 1004]
            Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[windowHwnd]["geometry"], standalone), "inactive tiles cannot move before entry")
         Yunit.assert(fixture.Runtime.SwitchWorkspace(workspaceId))
         plan := fixture.Placement.Plans[fixture.Placement.Plans.Length]
         Yunit.assert(plan["activeGroups"][1][1] = 1005, "floating windows enter the normal band above tiled windows")
         for runtimeId, frame in frames {
            record := fixture.Runtime.Cache.GetByRuntimeId(runtimeId)
            Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]["geometry"], frame))
            Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Runtime.GetOverviewFloatingFrame(runtimeId, "monitor-b"), standalone), "the tile frame must not replace the standalone frame")
         }
         Yunit.assert(frames[roots[3]["windowId"]]["height"] = 400 && frames[roots[3]["windowId"]]["width"] = 449)
      } finally fixture.Stop()
   }

   ; Strict tiles outside the overview: a closed window gives its space away, a new window gets a tile of about its own size, and a window moved by hand goes back to its tile.
   T24b_StrictTilesReflowOnCloseNewWindowAndHandMove() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Runtime.TilingEnabled := true
         workspaceId := fixture.SourceWorkspaceId
         monitor := fixture.Monitors.Secondary
         for windowHwnd in [1003, 1004]
            fixture.Snapshots.AddWindow(windowHwnd, Map("left", 2100, "top", 100, "width", 400, "height", 300))
         fixture.Runtime.Refresh()
         first := fixture.Runtime.Cache.GetByHwnd(1003)
         second := fixture.Runtime.Cache.GetByHwnd(1004)
         for record in [first, second]
            record.AssignWorkspace(workspaceId)
         root := Map("axis", "x", "share", 500, "first", Map("windowId", first.RuntimeRecordId), "second", Map("windowId", second.RuntimeRecordId))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(workspaceId, Map(), "", true, 0, Map(workspaceId, Map("monitor-b", Map("enabled", 1, "root", root, "mode", "strict")))))
         Yunit.assert(fixture.Snapshots.SnapshotsByHwnd[1003]["geometry"]["width"] = 500, "the strict layout applies")
         fixture.Snapshots.SetGeometry(1003, Map("left", 2200, "top", 200, "width", 300, "height", 300))
         fixture.Runtime.Refresh()
         applies := fixture.Placement.ApplyCount
         fixture.Runtime._maintainStrictTiles()
         Yunit.assert(fixture.Placement.ApplyCount = applies, "without the setting, strict tiles do not change windows by themselves")
         fixture.Runtime.StrictTilesAutoArrange := true
         fixture.Runtime._maintainStrictTiles()
         applies := fixture.Placement.ApplyCount
         fixture.Runtime._maintainStrictTiles()
         Yunit.assert(fixture.Placement.ApplyCount = applies, "windows in their tiles need no work")

         fixture.Snapshots.SnapshotsByHwnd.Delete(1004)
         fixture.Runtime._handleNativeWindowEvent(Map("type", "destroy", "hwnd", 1004))
         fixture.Runtime._maintainStrictTiles()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1003]["geometry"], Map("left", 2000, "top", 0, "width", 1000, "height", 800)), "the other window takes the space of a closed window")

         fixture.Snapshots.AddWindow(1006, Map("left", 2300, "top", 100, "width", 250, "height", 700))
         fixture.Runtime.Refresh()
         added := fixture.Runtime.Cache.GetByHwnd(1006)
         added.AssignWorkspace(workspaceId)
         fixture.Runtime._maintainStrictTiles()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1006]["geometry"], Map("left", 2750, "top", 0, "width", 250, "height", 800)), "a new narrow window gets a narrow tile")

         fixture.Snapshots.SetGeometry(1003, Map("left", 2200, "top", 200, "width", 300, "height", 300))
         fixture.Runtime.Refresh()
         fixture.Runtime._maintainStrictTiles()
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1003]["geometry"], Map("left", 2000, "top", 0, "width", 750, "height", 800)), "a window moved by hand goes back to its tile")
      } finally fixture.Stop()
   }

   ; The panel lists the windows of the active workspace and the other workspaces, and a click works like a taskbar button.
   T50_PanelListsWindowsAndAClickActivatesOrMinimizes() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         host := SyntheticPanelHostDouble()
         panel := SyntheticWorkspacePanelRuntime(fixture.Runtime, host)
         Yunit.assert(panel.Start() && host.States.Length = 1)
         state := host.States[1]
         Yunit.assert(state["activeWorkspaceId"] = fixture.SourceWorkspaceId && state["workspaces"].Length = 8)
         active := state["workspaces"][1]
         Yunit.assert(active["isActive"] && active["windows"].Length = 1 && active["windows"][1]["isActive"], "the foreground window is the active button")
         destination := 0
         for workspace in state["workspaces"] {
            if (workspace["id"] = fixture.DestinationWorkspaceId)
               destination := workspace
         }
         Yunit.assert(destination["windows"].Length = 1 && destination["windows"][1]["runtimeRecordId"] = fixture.DestinationRecord.RuntimeRecordId, "other workspaces keep their windows for the groups")

         first := fixture.Runtime.Cache.GetByHwnd(1001)
         Yunit.assert(panel.HandleCommand("ActivatePanelWindow", Map("runtimeRecordId", first.RuntimeRecordId))["ok"])
         Yunit.assert(host.Commands.Length = 1 && host.Commands[1] = "1001:minimize", "a click on the active window minimizes it")
         ; Windows then activates the next window in z-order, here a hidden window of another workspace. That must not switch the workspace.
         Yunit.assert(fixture.Runtime._skipMinimizeActivation(fixture.DestinationRecord), "an activation just after the minimize does not switch")
         fixture.Runtime._minimizeHandoffUntil := A_TickCount - 1
         Yunit.assert(!fixture.Runtime._skipMinimizeActivation(fixture.DestinationRecord), "a later activation switches as before")

         applies := fixture.Placement.ApplyCount
         Yunit.assert(panel.HandleCommand("ActivatePanelWindow", Map("runtimeRecordId", fixture.DestinationRecord.RuntimeRecordId))["ok"])
         Yunit.assert(fixture.Placement.ApplyCount > applies && fixture.Model.GetActiveWorkspaceId() = fixture.DestinationWorkspaceId, "a window of another workspace switches to its workspace")
         Yunit.assert(host.Scheduled.Length >= 1, "a state change schedules a panel update")

         Yunit.assert(!panel.HandleCommand("ActivatePanelWindow", Map("runtimeRecordId", "runtime-999"))["ok"], "an unknown window is refused")
         Yunit.assert(!panel.HandleCommand("RunSomething", Map())["ok"], "an unknown command is refused")
         Yunit.assert(panel.Stop() && host.Closed)
      } finally fixture.Stop()
   }

   T50b_PanelClickWaitsForARunningActionAndTheLatestClickWins() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         host := SyntheticPanelHostDouble()
         panel := SyntheticWorkspacePanelRuntime(fixture.Runtime, host)
         panel.Start()
         destination := fixture.DestinationWorkspaceId
         fixture.Runtime._preparingOperation := true
         scheduled := host.Scheduled.Length
         Yunit.assert(panel.HandleCommand("ActivatePanelWindow", Map("runtimeRecordId", fixture.DestinationRecord.RuntimeRecordId))["ok"], "a click during a repair is not refused")
         Yunit.assert(panel.HandleCommand("SwitchWorkspace", Map("workspaceId", destination))["ok"] && host.Scheduled.Length = scheduled + 1, "one timer waits for the latest click")
         panel._runWaitingSwitch()
         Yunit.assert(fixture.Model.GetActiveWorkspaceId() != destination, "nothing runs while the action lasts")
         fixture.Runtime._preparingOperation := false
         applies := fixture.Placement.ApplyCount
         panel._runWaitingSwitch()
         Yunit.assert(fixture.Model.GetActiveWorkspaceId() = destination && fixture.Placement.ApplyCount = applies + 1, "the latest click runs once")
         panel.HandleCommand("SwitchWorkspace", Map("workspaceId", destination))
         Yunit.assert(fixture.Placement.ApplyCount = applies + 1, "a repeated click does not run the same switch again")
         panel.Stop()
      } finally fixture.Stop()
   }

   T51_PanelMenusListWindowsAndMoveTargets() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         host := SyntheticPanelHostDouble()
         panel := SyntheticWorkspacePanelRuntime(fixture.Runtime, host)
         panel.Start()
         Yunit.assert(panel.HandleCommand("OpenPanelMenu", Map("kind", "group", "id", fixture.DestinationWorkspaceId, "x", 10, "y", 900))["ok"])
         items := host.Menus[1]["items"]
         Yunit.assert(items[1]["action"] = "switch" && items[2].Get("separator", false) && items[3]["runtimeRecordId"] = fixture.DestinationRecord.RuntimeRecordId, "a group menu can switch and lists the windows")
         record := fixture.Runtime.Cache.GetByHwnd(1001)
         Yunit.assert(panel.HandleCommand("OpenPanelMenu", Map("kind", "window", "id", record.RuntimeRecordId, "x", 10, "y", 900))["ok"])
         moves := 0
         for item in host.Menus[2]["items"] {
            if (item.Has("items"))
               moves := item["items"]
         }
         Yunit.assert(moves.Length = 8 && moves[1]["disabled"] && !moves[2]["disabled"], "the window menu can move to every other workspace")
         Yunit.assert(host.Menus[2]["callback"].Call(moves[3]), "a menu item moves the window")
         Yunit.assert(record.WorkspaceId = moves[3]["workspaceId"])
         Yunit.assert(!panel.HandleCommand("OpenPanelMenu", Map("kind", "group", "id", fixture.DestinationWorkspaceId, "x", "10", "y", 900))["ok"], "a menu needs a numeric point")
      } finally fixture.Stop()
   }

   T52_PanelSettingsFallBackToSafeValues() {
      values := Map("PanelEdge", "Middle", "PanelSize", "999", "PanelMonitors", "ALL", "PanelAutoHide", "true", "PanelOtherWorkspaces", "windows", "PanelButtonWidth", "abc")
      settings := SyntheticWorkspacePanelRuntime.ParseSettings((key, fallback) => values.Has(key) ? values[key] : fallback)
      Yunit.assert(settings["edge"] = "bottom" && settings["size"] = 120 && settings["monitors"] = "all" && settings["autoHide"] && settings["otherWorkspaces"] = "windows" && settings["buttonWidth"] = 200 && settings["reserveSpace"])
   }

   ; The toolbar file has the KoMandir form. One bad entry is left out; the rest works.
   T53_PanelToolbarParsesTheKoMandirFormAndRunsCommands() {
      text := '{"default":{"display":"icons","items":["overview"]},"current":{"display":"both","items":["overview","custom:notepad",{"id":"tools","label":"Tools","icon":"T","commands":["custom:notepad","nothing"]},{"id":"gone","label":"Gone","icon":"G","hidden":true,"commands":["custom:notepad"]},"unknown"],"appearance":{"custom:notepad":{"display":"icons","row":"bottom"},"group:tools":{"row":"top"}}},"commands":[{"id":"notepad","label":"Notepad","icon":"document","executable":"notepad.exe","arguments":["a b.txt"],"windowMode":"maximized"},{"id":"broken","label":"No program"}]}'
      toolbar := SyntheticWorkspacePanelRuntime.ParseToolbar(text, &problem)
      Yunit.assert(problem != "" && !toolbar["commands"].Has("custom:broken"), "a command without executable or action is refused with a reason")
      Yunit.assert(toolbar["commands"]["custom:notepad"]["arguments"][1] = "a b.txt" && toolbar["commands"]["custom:notepad"]["windowMode"] = "maximized", "the current layout and the KoMandir command form are read")
      Yunit.assert(SyntheticWorkspacePanelRuntime.QuoteArgument('a b\') = '"a b\\"' && SyntheticWorkspacePanelRuntime.QuoteArgument('say "hi"') = '"say \"hi\""' && SyntheticWorkspacePanelRuntime.QuoteArgument("plain") = "plain")
      Yunit.assert(toolbar["items"].Length = 3 && toolbar["items"][1]["display"] = "both" && toolbar["items"][2]["display"] = "icons" && toolbar["items"][2]["row"] = "bottom")
      Yunit.assert(toolbar["items"][3]["kind"] = "group" && toolbar["items"][3]["commands"].Length = 1, "a group keeps only known commands")
      broken := SyntheticWorkspacePanelRuntime.ParseToolbar("{not json", &problem)
      Yunit.assert(problem != "" && broken["items"].Length = 2, "a broken file gives the default toolbar")
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         host := SyntheticPanelHostDouble()
         ran := []
         panel := SyntheticWorkspacePanelRuntime(fixture.Runtime, host, 0, toolbar, (command) => ran.Push(command["id"]))
         panel.Start()
         view := host.States[1]["toolbar"]
         Yunit.assert(view.Length = 3 && view[1]["icon"]["text"] = "▦" && !view[2].Has("run") && !view[2].Has("args"), "the view gets labels and icons, not the program")
         Yunit.assert(panel.HandleCommand("RunPanelCommand", Map("id", "custom:notepad"))["ok"] && host.Scheduled.Length)
         host.Scheduled[host.Scheduled.Length].Call()
         Yunit.assert(ran.Length = 1 && ran[1] = "custom:notepad", "a command runs after the view call")
         Yunit.assert(!panel.HandleCommand("RunPanelCommand", Map("id", "custom:broken"))["ok"], "an unknown command is refused")
         Yunit.assert(panel.HandleCommand("OpenPanelMenu", Map("kind", "toolbar", "id", "tools", "x", 1, "y", 1))["ok"])
         menuItems := host.Menus[1]["items"]
         Yunit.assert(menuItems.Length = 1 && menuItems[1]["commandId"] = "custom:notepad" && menuItems[1]["iconPath"] = "notepad.exe", "a catalog icon name gives the icon of the program")
      } finally fixture.Stop()
   }

   ; Notification icons follow the Shell_NotifyIcon rules: add once, change, hide, set a version, delete.
   T54_PanelTrayKeepsIconsAsShellNotifyIconDoes() {
      tray := SyntheticWorkspacePanelTray()
      changes := 0
      tray.OnChanged := () => changes += 1
      Yunit.assert(tray.Apply(0, Map("hwnd", 500, "uid", 1, "flags", 0x7, "callback", 0x8001, "iconHandle", 77, "tip", "Telegram")))
      Yunit.assert(!tray.Apply(0, Map("hwnd", 500, "uid", 1, "flags", 0x1)), "the same icon cannot be added twice")
      Yunit.assert(!tray.Apply(1, Map("hwnd", 500, "uid", 2, "flags", 0x4, "tip", "x")), "an unknown icon cannot change")
      Yunit.assert(tray.Apply(1, Map("hwnd", 500, "uid", 1, "flags", 0x4, "tip", "Telegram (3)")) && tray.Visible()[1]["tip"] = "Telegram (3)" && tray.Visible()[1]["iconHandle"] = 77)
      Yunit.assert(tray.Apply(1, Map("hwnd", 500, "uid", 1, "flags", 0x8, "state", 1, "stateMask", 1)) && !tray.Visible().Length && tray.Count() = 1, "a hidden icon stays known")
      Yunit.assert(tray.Apply(4, Map("hwnd", 500, "uid", 1, "version", 4)) && !tray.Apply(4, Map("hwnd", 500, "uid", 1, "version", 5)))
      Yunit.assert(tray.Apply(0, Map("hwnd", 600, "uid", 0, "flags", 0x21, "guid", "{11111111-2222-3333-4444-555555555555}", "callback", 0x8002)))
      Yunit.assert(tray.Apply(1, Map("hwnd", 999, "uid", 9, "flags", 0x24, "guid", "{11111111-2222-3333-4444-555555555555}", "tip", "by guid")) && tray.Visible()[1]["tip"] = "by guid", "a GUID names the icon")
      Yunit.assert(tray.Apply(2, Map("hwnd", 500, "uid", 1)) && tray.Count() = 1 && changes = 6)
      Yunit.assert(tray.RemoveWindow(600) && !tray.Count())
   }

   T55_TrayClicksUseTheVersionOfTheIcon() {
      legacy := Map("uid", 3, "version", 0)
      messages := SyntheticWorkspacePanelTray.CallbackMessages(legacy, "left", 10, 20)
      Yunit.assert(messages.Length = 2 && messages[1]["wParam"] = 3 && messages[1]["lParam"] = 0x201 && messages[2]["lParam"] = 0x202)
      modern := Map("uid", 3, "version", 4)
      messages := SyntheticWorkspacePanelTray.CallbackMessages(modern, "right", 10, 20)
      Yunit.assert(messages.Length = 3 && messages[1]["wParam"] = (10 | (20 << 16)) && messages[1]["lParam"] = (0x204 | (3 << 16)) && (messages[3]["lParam"] & 0xFFFF) = 0x7B, "version 4 gets the point, the id in lParam and WM_CONTEXTMENU")
      Yunit.assert(SyntheticWorkspacePanelTray.CallbackMessages(modern, "left", 0, 0)[3]["lParam"] & 0xFFFF = 0x400, "a version 4 left click ends with NIN_SELECT")
   }

   T56_TrayHostReadsShellTrayData() {
      tray := SyntheticWorkspacePanelTray()
      host := WindowsSyntheticWorkspacePanelTrayHost(tray)
      data := Buffer(8 + 956, 0)
      NumPut("UInt", 0x34753423, data, 0), NumPut("UInt", 0, data, 4)
      NumPut("UInt", 956, data, 8), NumPut("UInt", A_ScriptHwnd, data, 12), NumPut("UInt", 7, data, 16), NumPut("UInt", 0x1 | 0x4 | 0x8, data, 20), NumPut("UInt", 0x8123, data, 24)
      StrPut("Haribol test", data.Ptr + 8 + 24, 128, "UTF-16")
      NumPut("UInt", 0, data, 8 + 280), NumPut("UInt", 1, data, 8 + 284)
      Yunit.assert(host._readNotifyMessage(data.Ptr, data.Size), "a NIM_ADD message is read")
      icon := tray.All()[1]
      Yunit.assert(icon["hwnd"] = A_ScriptHwnd && icon["uid"] = 7 && icon["callback"] = 0x8123 && icon["tip"] = "Haribol test" && !icon["hidden"] && icon["pid"] = ProcessExist())
      NumPut("UInt", 0x1234, data, 0)
      Yunit.assert(!host._readNotifyMessage(data.Ptr, data.Size) && tray.Count() = 1, "a message without the signature is ignored")
      Yunit.assert(!host._readNotifyMessage(data.Ptr, 20), "a short message is ignored")
   }

   T57_PanelSendsTrayClicksToTheHost() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         host := SyntheticPanelHostDouble()
         panel := SyntheticWorkspacePanelRuntime(fixture.Runtime, host)
         panel.Tray := SyntheticWorkspacePanelTray()
         clicks := []
         panel.TrayHost := {IconImage: (this, icon) => "data:image/png;base64,AAAA", Click: (this, icon, button, x, y) => clicks.Push(icon["id"] " " button " " x " " y)}
         panel.Start()
         panel.Tray.Apply(0, Map("hwnd", 500, "uid", 1, "flags", 0x5, "callback", 0x8001, "tip", "Telegram"))
         Yunit.assert(host.Scheduled.Length >= 1, "a new icon updates the panel")
         state := panel.GetState()
         Yunit.assert(state["tray"].Length = 1 && state["tray"][1]["tip"] = "Telegram" && state["tray"][1]["icon"] = "data:image/png;base64,AAAA" && !state["tray"][1].Has("hwnd"))
         Yunit.assert(panel.HandleCommand("ClickTrayIcon", Map("id", state["tray"][1]["id"], "button", "right", "x", 5, "y", 6))["ok"] && clicks[1] = "tray-1 right 5 6")
         Yunit.assert(!panel.HandleCommand("ClickTrayIcon", Map("id", "tray-1", "button", "nose", "x", 5, "y", 6))["ok"] && !panel.HandleCommand("ClickTrayIcon", Map("id", "tray-9", "button", "left", "x", 5, "y", 6))["ok"])
         panel.Stop()
         Yunit.assert(!IsObject(panel.Tray.OnChanged), "a stopped panel no longer follows the tray")
      } finally fixture.Stop()
   }

   T25_SplitDraftRejectsAFrameThatDoesNotMatchTheTree() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         record := fixture.DestinationRecord
         workspaceId := fixture.DestinationWorkspaceId
         layouts := Map(workspaceId, Map("monitor-b", Map("enabled", true, "root", Map("windowId", record.RuntimeRecordId))))
         target := Map("left", 2000, "top", 0, "width", 999, "height", 800)
         edit := CreateSyntheticOverviewDraftEdit(fixture, record, workspaceId, target, fixture.Monitors.Secondary)
         edit["layoutKind"] := "tile"
         edits := Map(record.RuntimeRecordId, edit)
         Yunit.assert(SyntheticOverviewDraftRejected(fixture, workspaceId, edits, layouts), "layout commands are off by default")
         fixture.Runtime.TilingEnabled := true
         Yunit.assert(SyntheticOverviewDraftRejected(fixture, workspaceId, edits, layouts), "native must calculate the final tile frame")
         Yunit.assert(fixture.Placement.ApplyCount = 0 && fixture.Runtime.IsSwitchingEnabled() && fixture.Model.GetRevision() = 0)
      } finally fixture.Stop()
   }

   T26_FloatingRestoresTheStandaloneFrameAndLeavesTheTileTree() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Runtime.TilingEnabled := true
         record := fixture.DestinationRecord
         workspaceId := fixture.DestinationWorkspaceId
         monitor := fixture.Monitors.Secondary
         layouts := Map(workspaceId, Map("monitor-b", Map("enabled", true, "root", Map("windowId", record.RuntimeRecordId))))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(workspaceId, Map(), "", true, 0, layouts))
         Yunit.assert(record.State.Desired.Get("tilePlacement", false))
         standalone := fixture.Runtime.GetOverviewFloatingFrame(record.RuntimeRecordId, "monitor-b")
         edit := CreateSyntheticOverviewDraftEdit(fixture, record, workspaceId, standalone, monitor)
         edit["layoutKind"] := "float"
         layouts[workspaceId]["monitor-b"]["root"] := ""
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(workspaceId, Map(record.RuntimeRecordId, edit), "", true, 0, layouts))
         Yunit.assert(fixture.Runtime.GetOverviewTileRoot(workspaceId, "monitor-b") == "" && !record.State.Desired.Has("tilePlacement"))
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]["geometry"], standalone))
      } finally fixture.Stop()
   }

   T29b_MaximizedWindowRestoresAndTakesItsStagedTile() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Runtime.TilingEnabled := true
         record := fixture.DestinationRecord
         workspaceId := fixture.DestinationWorkspaceId
         monitor := fixture.Monitors.Secondary
         snapshot := fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]
         fullFrame := Map("left", monitor["workLeft"], "top", monitor["workTop"], "width", monitor["workRight"] - monitor["workLeft"], "height", monitor["workBottom"] - monitor["workTop"])
         snapshot["normalGeometry"] := snapshot["geometry"].Clone()
         snapshot["geometry"] := fullFrame.Clone()
         snapshot["maximized"] := true
         snapshot["resizable"] := true
         fixture.Runtime.Refresh()
         Yunit.assert(fixture.Runtime.GetOverviewTileRefusal(record.RuntimeRecordId, "monitor-b") = "state=maximized", "a maximized window still cannot join a live tile by itself")
         Yunit.assert(fixture.Runtime.GetOverviewTileRefusal(record.RuntimeRecordId, "monitor-b", true) = "", "a staged restore lets it take a tile")
         root := Map("windowId", record.RuntimeRecordId)
         frame := SyntheticWorkspaceTiles.GetFrames(root, monitor)[record.RuntimeRecordId]
         edit := CreateSyntheticOverviewDraftEdit(fixture, record, workspaceId, frame, monitor)
         edit["layoutKind"] := "tile"
         edit["restoreMaximized"] := true
         layouts := Map(workspaceId, Map("monitor-b", Map("enabled", true, "root", root)))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(workspaceId, Map(record.RuntimeRecordId, edit), "", true, 0, layouts), "the draft must apply")
         tileRoot := fixture.Runtime.GetOverviewTileRoot(workspaceId, "monitor-b")
         Yunit.assert(tileRoot is Map && tileRoot["windowId"] = record.RuntimeRecordId, "the restored window keeps its tile instead of being dropped from the tree")
         Yunit.assert(!snapshot["maximized"] && SyntheticGeometryRuntimeValuesEqual(snapshot["geometry"], frame), "the window is restored to normal and takes the tile frame")
      } finally fixture.Stop()
   }

   T31_HungWindowGetsAQueuedMoveOutsideTheCheckedPass() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         record := fixture.DestinationRecord
         workspaceId := fixture.DestinationWorkspaceId
         record.Responsive := false
         fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]["responsive"] := false
         target := record.State.Observed["geometry"].Clone()
         target["left"] += 60
         edit := CreateSyntheticOverviewDraftEdit(fixture, record, workspaceId, target, fixture.Monitors.Secondary)
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(workspaceId, Map(record.RuntimeRecordId, edit), "", true), "a draft move of a hung window is accepted")
         plan := fixture.Placement.Plans[fixture.Placement.Plans.Length]
         queued := 0
         for entry in plan["hungWindows"] {
            if (entry["hwnd"] = record.Hwnd)
               queued := entry
         }
         Yunit.assert(IsObject(queued) && SyntheticGeometryRuntimeValuesEqual(queued["geometry"], target) && !queued["hide"], "the hung window gets one queued move to the dropped frame")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(record.State.Desired["geometry"], target), "the dropped frame becomes the desired frame")
         for windowPlan in plan["windows"]
            Yunit.assert(windowPlan["hwnd"] != record.Hwnd, "the hung window is not in the checked pass")
         Yunit.assert(fixture.Runtime.IsSwitchingEnabled(), "a hung window does not stop switching")
      } finally fixture.Stop()
   }

   T30_PlainEditAppliesWhenTheSameDraftTurnsTilingOff() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Runtime.TilingEnabled := true
         record := fixture.DestinationRecord
         workspaceId := fixture.DestinationWorkspaceId
         fixture.Model.GetWorkspace(workspaceId).LayoutsByMonitor["monitor-b"] := Map("templateId", "split", "gaps", Map("outer", 0, "inner", 0), "profileOrder", [], "tileTree", "")
         target := record.State.Observed["geometry"].Clone()
         target["left"] += 40
         edit := CreateSyntheticOverviewDraftEdit(fixture, record, workspaceId, target, fixture.Monitors.Secondary)
         edits := Map(record.RuntimeRecordId, edit)
         Yunit.assert(SyntheticOverviewDraftRejected(fixture, workspaceId, edits, 0), "a plain edit on a tiled monitor is still refused")
         layouts := Map(workspaceId, Map("monitor-b", Map("enabled", false, "root", "")))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(workspaceId, edits, "", true, 0, layouts), "the draft turns tiling off, so its plain edit applies")
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]["geometry"], target))
         Yunit.assert(!fixture.Model.GetWorkspace(workspaceId).LayoutsByMonitor.Has("monitor-b"))
      } finally fixture.Stop()
   }

   T28_DraftDropsATileThatCannotBeAppliedAndAppliesTheRest() {
      fixture := SyntheticGeometryRuntimeFixture()
      try {
         fixture.Runtime.TilingEnabled := true
         workspaceId := fixture.DestinationWorkspaceId
         monitor := fixture.Monitors.Secondary
         standalone := Map("left", 2100, "top", 100, "width", 400, "height", 300)
         for windowHwnd in [1003, 1004]
            fixture.Snapshots.AddWindow(windowHwnd, standalone)
         fixture.Runtime.Refresh()
         roots := []
         for windowHwnd in [1002, 1003, 1004] {
            record := fixture.Runtime.Cache.GetByHwnd(windowHwnd)
            record.AssignWorkspace(workspaceId)
            roots.Push(Map("windowId", record.RuntimeRecordId))
         }
         split := Map("axis", "x", "share", 500, "first", roots[1], "second", Map("axis", "y", "share", 500, "first", roots[2], "second", roots[3]))
         frames := SyntheticWorkspaceTiles.GetFrames(split, monitor)
         edits := Map()
         for runtimeId, frame in frames {
            record := fixture.Runtime.Cache.GetByRuntimeId(runtimeId)
            edit := CreateSyntheticOverviewDraftEdit(fixture, record, workspaceId, frame, monitor)
            edit["layoutKind"] := "tile"
            edits[runtimeId] := edit
         }
         ; The user minimizes one tiled window and moves another one to a different workspace before the draft is applied.
         fixture.Snapshots.SnapshotsByHwnd[1003]["minimized"] := true
         fixture.Runtime.Refresh()
         movedRecord := fixture.Runtime.Cache.GetByHwnd(1004)
         edits[movedRecord.RuntimeRecordId]["workspaceId"] := fixture.SourceWorkspaceId
         edits[movedRecord.RuntimeRecordId].Delete("layoutKind")
         movedFrame := movedRecord.State.Observed["geometry"].Clone()
         for field in ["left", "top", "width", "height"]
            edits[movedRecord.RuntimeRecordId][field] := movedFrame[field]
         layouts := Map(workspaceId, Map("monitor-b", Map("enabled", true, "root", split)))
         Yunit.assert(fixture.Runtime.ApplyOverviewDraft(fixture.SourceWorkspaceId, edits, "", true, 0, layouts), "one window that cannot use its tile must not block the rest of the draft")
         root := fixture.Runtime.GetOverviewTileRoot(workspaceId, "monitor-b")
         Yunit.assert(root is Map && root.Has("windowId") && root["windowId"] = fixture.DestinationRecord.RuntimeRecordId, "the remaining window gets the whole tile tree")
         Yunit.assert(movedRecord.WorkspaceId = fixture.SourceWorkspaceId, "the moved window keeps its new workspace")
         Yunit.assert(fixture.Runtime.IsSwitchingEnabled())
         Yunit.assert(fixture.Runtime.SwitchWorkspace(workspaceId))
         Yunit.assert(SyntheticGeometryRuntimeValuesEqual(fixture.Snapshots.SnapshotsByHwnd[1002]["geometry"], SyntheticWorkspaceTiles.GetFrames(root, monitor)[fixture.DestinationRecord.RuntimeRecordId]), "the remaining tile uses the frame of the smaller tree")
         Yunit.assert(fixture.Runtime.GetOverviewTileRefusal(fixture.Runtime.Cache.GetByHwnd(1003).RuntimeRecordId, "monitor-b") = "state=minimized", "the refusal names the failed condition")
      } finally fixture.Stop()
   }
}

CreateSyntheticOverviewDraftEdit(fixture, record, workspaceId, target, monitor) {
   edit := CreateSyntheticGeometryResize(fixture, record, target, monitor)
   edit["workspaceId"] := workspaceId
   edit["sourceWorkspaceId"] := record.WorkspaceId
   return edit
}

SyntheticOverviewDraftRejected(fixture, workspaceId, edits, layouts:=0) {
   try fixture.Runtime.ApplyOverviewDraft(workspaceId, edits, "", true, 0, layouts)
   catch Error
      return true
   return false
}

CreateSyntheticGeometryResize(fixture, record, target, monitor) {
   resize := target.Clone()
   resize["monitorKey"] := monitor["key"]
   resize["expected"] := fixture.Snapshots.SnapshotsByHwnd[record.Hwnd]["geometry"].Clone()
   for fieldName in ["workLeft", "workTop", "workRight", "workBottom"]
      resize[fieldName] := monitor[fieldName]
   return resize
}

SyntheticGeometryResizeRejected(fixture, record, resize, workspaceId:="") {
   try fixture.Runtime.ResizeWindowInWorkspace(workspaceId = "" ? record.WorkspaceId : workspaceId, record.Hwnd, record.RuntimeRecordId, 0, resize)
   catch Error
      return true
   return false
}

SyntheticGeometryRuntimeDropRejected(fixture, record, position) {
   try fixture.Runtime.MoveWindowToWorkspace(fixture.DestinationWorkspaceId, record.Hwnd, true, record.RuntimeRecordId, 0, position)
   catch Error
      return true
   return false
}
