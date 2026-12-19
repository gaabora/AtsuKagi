#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesRuntimeTests)
else
   Yunit.Use(YunitWindow).Test(SyntheticWorkspacesRuntimeTests)

CreateSyntheticWorkspaceRuntimeModel() {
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

CreateSyntheticWorkspaceRuntimeSnapshot(windowHwnd, overrides:=0) {
   snapshot := Map(
      "hwnd", windowHwnd,
      "pid", 1000 + windowHwnd,
      "executablePath", "C:\Apps\Test.exe",
      "executableName", "Test.exe",
      "windowClass", "TestWindow",
      "title", " Test  Window ",
      "appUserModelId", "",
      "appUserModelIdAvailable", false,
      "appUserModelIdReason", "unavailable",
      "ownerHwnd", 0,
      "rootOwnerHwnd", windowHwnd,
      "popupHwnd", 0,
      "geometry", Map("left", 10, "top", 20, "width", 800, "height", 600),
      "monitor", Map("handle", 1, "left", 0, "top", 0, "right", 1920, "bottom", 1080),
      "visible", true,
      "minimized", false,
      "maximized", false,
      "fullscreen", false,
      "topmost", false,
      "cloaked", false,
      "responsive", true,
      "stackIndex", 1,
      "snapshotFailed", false,
      "metadataReadable", true,
      "elevated", false,
      "protected", false,
      "toolWindow", false,
      "blocklisted", false,
      "blocklistCheckFailed", false,
      "globalWindow", false,
      "globalRuleCheckFailed", false,
      "classification", "managed",
      "classificationReason", "normal controllable top-level window",
      "displayTitle", "Test Window",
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

class SyntheticWorkspaceSnapshotBackendTestDouble {
   __New(snapshots) {
      this.Snapshots := snapshots
   }

   ReadTopLevelWindowSnapshots() {
      return this.Snapshots
   }
}

class SyntheticWindowMetadataMonitorDouble {
   __New() {
      this.ReadCount := 0
   }

   ReadMonitors() {
      this.ReadCount += 1
      return [Map("key", "test-monitor")]
   }
}

class SyntheticWindowMetadataBackendDouble extends WindowsSyntheticWorkspaceWindowBackend {
   __New(internalRule:=0) {
      this.TestMonitors := SyntheticWindowMetadataMonitorDouble()
      super.__New(0, 0, 900, internalRule, this.TestMonitors)
      this.MetadataReadCount := 0
      this.CurrentIdentity := "first-app-id"
   }

   _readWindowAppMetadata(snapshot, windowHwnd, reuseAppData:=false) {
      this.MetadataReadCount += 1
      snapshot["executablePath"] := "C:\Apps\Test.exe"
      snapshot["executableName"] := "Test.exe"
      snapshot["appUserModelId"] := this.CurrentIdentity
      snapshot["appUserModelIdAvailable"] := true
   }
}

class SyntheticWindowBatchBackendDouble extends SyntheticWindowMetadataBackendDouble {
   __New() {
      super.__New()
      this.Rows := Map(1101, CreateSyntheticWorkspaceRuntimeSnapshot(1101), 1102, CreateSyntheticWorkspaceRuntimeSnapshot(1102))
      this.Ranks := Map(1101, 3, 1102, 4)
      this.RankReadCount := 0
      this.SnapshotReadCount := 0
      this.RemoveDuringRead := 0
      this.FailRanks := false
   }

   _readStackRanks() {
      this.RankReadCount += 1
      if (this.FailRanks)
         throw Error("Test rank read failed")
      return this.Ranks.Clone()
   }

   _readStackIndex(windowHwnd) {
      this.RankReadCount += 1
      return this.Ranks.Get(windowHwnd, 0)
   }

   _isWindow(windowHwnd) {
      return this.Rows.Has(windowHwnd)
   }

   _readWindowSnapshot(windowHwnd, stackIndex, reuseAppData:=false) {
      this.SnapshotReadCount += 1
      if (this.RemoveDuringRead = windowHwnd) {
         this.Rows.Delete(windowHwnd)
         throw Error("Test window disappeared")
      }
      snapshot := this.Rows[windowHwnd].Clone()
      snapshot["stackIndex"] := stackIndex
      return this._completeWindowSnapshot(snapshot, windowHwnd, reuseAppData)
   }
}

; Counts the slow reads of program data. The window itself is a fake.
class SyntheticWindowAppDataBackendDouble extends WindowsSyntheticWorkspaceWindowBackend {
   AccessReads := 0
   IdentityReads := 0
   Identity := "first-app-id"
   _readProcessAccess(processId) {
      this.AccessReads += 1
      return Map("elevated", false, "protected", false)
   }
   _readAppUserModelId(windowHwnd) {
      this.IdentityReads += 1
      return Map("value", this.Identity, "available", true, "reason", "")
   }
   _readCachedIcon(executablePath) => 0
}

class SyntheticWindowFrameReaderDouble extends WindowsSyntheticWorkspaceFrameReader {
   static FullReads := 0
   static ReadVisibleFrame(windowHwnd) {
      this.FullReads += 1
      return super.ReadVisibleFrame(windowHwnd)
   }
}

class SyntheticWorkspacesRuntimeTests {
   T18a_ASettledFrameIsReadAgainOnlyAfterAMove() {
      reader := SyntheticWindowFrameReaderDouble
      probe := Gui("+ToolWindow")
      probe.Show("NA Hide x40 y40 w300 h200")
      try {
         first := reader.ReadSettledFrame(probe.Hwnd)
         reader.ReadSettledFrame(probe.Hwnd)
         Yunit.assert(reader.FullReads = 2, "a frame right after a move can be old, so it is read again")
         Sleep(WindowsSyntheticWorkspaceFrameReader.SETTLE_MS + 40)
         reader.ReadSettledFrame(probe.Hwnd)
         count := reader.FullReads
         settled := reader.ReadSettledFrame(probe.Hwnd)
         Yunit.assert(reader.FullReads = count && settled["left"] = first["left"] && settled["width"] = first["width"], "a settled frame needs no question to DWM")
         probe.Move(90, 40)
         moved := reader.ReadSettledFrame(probe.Hwnd)
         Yunit.assert(reader.FullReads = count + 1 && moved["left"] = first["left"] + 50, "a moved window is read again")
      } finally probe.Destroy()
   }

   T19_ABatchReadReusesTheProgramDataOfTheSameWindowOnly() {
      backend := SyntheticWindowAppDataBackendDouble(0, 0, 900)
      probe := Gui("+ToolWindow")
      previousDetectHiddenWindows := A_DetectHiddenWindows
      DetectHiddenWindows(true)
      try {
         pid := DllCall("GetCurrentProcessId", "UInt")
         read := (reuse, windowClass) => (snapshot := Map("pid", pid, "windowClass", windowClass, "metadataReadable", true, "executableName", "", "executablePath", ""), backend._readWindowAppMetadata(snapshot, probe.Hwnd, reuse), snapshot)
         first := read(false, "FirstClass")
         Yunit.assert(first["metadataReadable"] && first["executableName"] != "" && first["executablePath"] != "" && first["appUserModelId"] = "first-app-id" && backend.IdentityReads = 1)
         backend.Identity := "second-app-id"
         again := read(true, "FirstClass")
         Yunit.assert(again["executableName"] = first["executableName"] && again["executablePath"] = first["executablePath"] && again["appUserModelId"] = "first-app-id", "a batch read gives the same data")
         Yunit.assert(backend.IdentityReads = 1 && backend.AccessReads = 1, "a batch read does not ask Windows again")
         backend.BlocklistRules := WindowsSyntheticWorkspaceWindowBackend.ParseBlocklist("exe:" first["executableName"])
         Yunit.assert(read(true, "FirstClass")["blocklisted"], "the exclusion rules still run")
         backend.BlocklistRules := []
         Yunit.assert(read(false, "FirstClass")["appUserModelId"] = "second-app-id", "a window event reads the window in full")
         Yunit.assert(read(true, "FirstClass")["appUserModelId"] = "second-app-id" && backend.IdentityReads = 2)
         read(true, "OtherClass")
         Yunit.assert(backend.IdentityReads = 3, "another window behind the same handle is read in full")
      } finally {
         DetectHiddenWindows(previousDetectHiddenWindows)
         probe.Destroy()
      }
   }

   T20_TheFastWindowListMatchesWinGetList() {
      previousDetectHiddenWindows := A_DetectHiddenWindows
      try {
         for includeHidden in [true, false] {
            DetectHiddenWindows(includeHidden)
            matched := false
            ; Windows open and close all the time on a real desktop, so compare more than once.
            loop 10 {
               expected := WinGetList()
               actual := WindowsSyntheticWorkspaceWindowList.Read()
               matched := expected.Length = actual.Length
               for idx, windowHwnd in expected
                  matched := matched && actual[idx] = windowHwnd
               if (matched)
                  break
               Sleep(20)
            }
            Yunit.assert(matched, "includeHidden=" includeHidden " expected=" expected.Length " actual=" actual.Length)
         }
      } finally DetectHiddenWindows(previousDetectHiddenWindows)
   }

   T11_IgnoredHeaderReadsDoNotNeedAppMetadata() {
      backend := SyntheticWindowMetadataBackendDouble()
      for propertyName in ["visible", "cloaked", "toolWindow"] {
         snapshot := CreateSyntheticWorkspaceRuntimeSnapshot(1001, Map("executablePath", "", "executableName", "", "title", "Fresh title", "topmost", true))
         snapshot[propertyName] := propertyName != "visible"
         backend._completeWindowSnapshot(snapshot, 1001)
         backend._applyClassification(snapshot)
         Yunit.assert(snapshot["classification"] = "ignored" && backend.MetadataReadCount = 0)
         Yunit.assert(snapshot["title"] = "Fresh title" && snapshot["topmost"] && snapshot["pid"] = 2001)
         Yunit.assert(snapshot["geometry"]["width"] = 800 && snapshot["rootOwnerHwnd"] = 1001 && snapshot["appUserModelId"] = "")
      }
   }

   T12_ExcludedMetadataFastPathKeepsShellAndFailurePriority() {
      for overrides in [Map("visible", false, "pid", 900), Map("visible", false, "windowClass", "WorkerW")] {
         backend := SyntheticWindowMetadataBackendDouble()
         snapshot := CreateSyntheticWorkspaceRuntimeSnapshot(1001, overrides)
         backend._completeWindowSnapshot(snapshot, 1001)
         backend._applyClassification(snapshot)
         Yunit.assert(backend.MetadataReadCount = 1 && snapshot["classification"] != "ignored")
      }
      backend := SyntheticWindowMetadataBackendDouble((*) => Integer("failed internal rule"))
      snapshot := CreateSyntheticWorkspaceRuntimeSnapshot(1001, Map("visible", false))
      backend._completeWindowSnapshot(snapshot, 1001)
      backend._applyClassification(snapshot)
      Yunit.assert(!backend.MetadataReadCount && snapshot["classification"] = "unsupported" && snapshot["classificationReason"] = "internal-window check failed")
      backend := SyntheticWindowMetadataBackendDouble((*) => true)
      snapshot := CreateSyntheticWorkspaceRuntimeSnapshot(1001, Map("pid", 900))
      backend._completeWindowSnapshot(snapshot, 1001)
      backend._applyClassification(snapshot)
      Yunit.assert(!backend.MetadataReadCount && snapshot["classification"] = "ignored", "an internal surface keeps priority over a shell process")
   }

   ExcludesZeroAreaAndUnavailableWithoutReadingAppMetadata() {
      backend := SyntheticWindowMetadataBackendDouble()
      for overrides in [Map("geometry", Map("width", 0, "height", 700)), Map("snapshotFailed", true)] {
         snapshot := CreateSyntheticWorkspaceRuntimeSnapshot(1001, overrides)
         backend._completeWindowSnapshot(snapshot, 1001)
         backend._applyClassification(snapshot)
         Yunit.assert(snapshot["classification"] != "managed" && !backend.MetadataReadCount)
      }
      ; A hung window stays managed. Its process identity is read without a message to the window.
      hung := CreateSyntheticWorkspaceRuntimeSnapshot(1002, Map("responsive", false))
      backend._completeWindowSnapshot(hung, 1002)
      backend._applyClassification(hung)
      Yunit.assert(hung["classification"] = "managed" && backend.MetadataReadCount = 1, "a hung window keeps its workspace card and app identity")
      backend.MetadataReadCount := 0
      minimized := CreateSyntheticWorkspaceRuntimeSnapshot(1001, Map("minimized", true))
      Yunit.assert(backend.ClassifySnapshot(minimized)["class"] = "managed", "minimized windows with a usable frame stay eligible")
      backend.BlocklistRules := WindowsSyntheticWorkspaceWindowBackend.ParseBlocklist("exe:Reader.exe + class:Preview, class:Stub, exe:C:\Apps\Reader.exe, class:")
      Yunit.assert(backend.BlocklistRules.Length = 2 && backend.MatchesBlocklist("reader.EXE", "PREVIEW") && backend.MatchesBlocklist("", "Stub"))
      Yunit.assert(!backend.MatchesBlocklist("Reader.exe", "Main") && !backend.MatchesBlocklist("other-reader.exe", "Preview"))
   }

   T13_ShownWindowsAndAppIdentityAreAlwaysFresh() {
      backend := SyntheticWindowMetadataBackendDouble()
      hidden := CreateSyntheticWorkspaceRuntimeSnapshot(1001, Map("visible", false))
      backend._completeWindowSnapshot(hidden, 1001)
      shown := CreateSyntheticWorkspaceRuntimeSnapshot(1001)
      backend._completeWindowSnapshot(shown, 1001)
      Yunit.assert(shown["appUserModelId"] = "first-app-id" && backend.MetadataReadCount = 1)
      backend.CurrentIdentity := "changed-app-id"
      changed := CreateSyntheticWorkspaceRuntimeSnapshot(1001)
      backend._completeWindowSnapshot(changed, 1001)
      Yunit.assert(changed["pid"] = shown["pid"] && changed["appUserModelId"] = "changed-app-id" && backend.MetadataReadCount = 2, "same live HWND and process must not freeze AppUserModelID")
   }

   T14_InternalRuleRunsOnceForEachCompletedSnapshot() {
      ruleState := Map("calls", 0)
      backend := SyntheticWindowMetadataBackendDouble((*) => (ruleState["calls"] += 1, false))
      loop 2 {
         snapshot := CreateSyntheticWorkspaceRuntimeSnapshot(1001)
         backend._completeWindowSnapshot(snapshot, 1001)
         backend._applyClassification(snapshot)
         Yunit.assert(ruleState["calls"] = A_Index && snapshot["classification"] = "managed")
      }
   }

   T15_WindowBatchReadsRanksAndMonitorsOnce() {
      backend := SyntheticWindowBatchBackendDouble()
      previousDetectHiddenWindows := A_DetectHiddenWindows
      result := backend.ReadWindowSnapshots([1101, 1102, 1199])
      Yunit.assert(backend.RankReadCount = 1 && backend.TestMonitors.ReadCount = 1 && backend.SnapshotReadCount = 2)
      Yunit.assert(result.Count = 3 && result[1199] = 0 && result[1101]["stackIndex"] = 3 && result[1102]["stackIndex"] = 4)
      Yunit.assert(result[1101]["classification"] = "managed" && A_DetectHiddenWindows = previousDetectHiddenWindows)
   }

   T16_WindowBatchDoesNotCachePidOrCurrentState() {
      backend := SyntheticWindowBatchBackendDouble()
      first := backend.ReadWindowSnapshots([1101])
      backend.Rows[1101]["pid"] := 9001
      backend.Rows[1101]["title"] := "Changed title"
      backend.Rows[1101]["topmost"] := true
      backend.Rows[1101]["ownerHwnd"] := 1102
      backend.Rows[1101]["rootOwnerHwnd"] := 1102
      backend.Ranks[1101] := 8
      second := backend.ReadWindowSnapshots([1101])
      Yunit.assert(first[1101]["pid"] != second[1101]["pid"] && second[1101]["pid"] = 9001)
      Yunit.assert(second[1101]["title"] = "Changed title" && second[1101]["topmost"] && second[1101]["stackIndex"] = 8)
      Yunit.assert(second[1101]["classification"] = "owned-dialog" && backend.MetadataReadCount = 2 && backend.RankReadCount = 2)
   }

   KnownWindowEventReadsFreshStateWithoutAStackInventory() {
      backend := SyntheticWindowBatchBackendDouble()
      first := backend.ReadEventSnapshot(1101, 3)
      backend.Rows[1101]["pid"] := 9001
      backend.Rows[1101]["title"] := "Current event title"
      backend.Rows[1101]["geometry"] := Map("left", 40, "top", 30, "width", 640, "height", 500)
      second := backend.ReadEventSnapshot(1101, 3)
      Yunit.assert(!backend.RankReadCount && first["pid"] != second["pid"] && second["geometry"]["width"] = 640 && second["title"] = "Current event title")
      backend.ReadWindowSnapshot(1101)
      Yunit.assert(backend.RankReadCount = 1, "an ordinary or stack read must still get a fresh rank")
   }

   T17_WindowBatchKeepsOtherRowsWhenAWindowDisappears() {
      backend := SyntheticWindowBatchBackendDouble()
      backend.RemoveDuringRead := 1101
      result := backend.ReadWindowSnapshots([1101, 1102])
      Yunit.assert(result[1101] = 0 && result[1102]["classification"] = "managed" && backend.SnapshotReadCount = 2)
   }

   T18_WindowBatchRestoresReadModeAfterFailure() {
      backend := SyntheticWindowBatchBackendDouble()
      backend.FailRanks := true
      previousDetectHiddenWindows := A_DetectHiddenWindows
      caught := false
      try backend.ReadWindowSnapshots([1101])
      catch Error
         caught := true
      Yunit.assert(caught && A_DetectHiddenWindows = previousDetectHiddenWindows)
   }

   T10_OnlyOwnedKnownD3DSurfacesAreExcluded() {
      backend := WindowsSyntheticWorkspaceWindowBackend(0, 0, 900)
      cases := [
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(1001, Map("windowClass", "Intermediate D3D Window", "ownerHwnd", 1000, "rootOwnerHwnd", 1000)), "expected", "owned-dialog"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(1002, Map("windowClass", "Intermediate D3D Window", "rootOwnerHwnd", 1000)), "expected", "owned-dialog"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(1003, Map("windowClass", "Intermediate D3D Window")), "expected", "managed"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(1004, Map("windowClass", "#32770", "ownerHwnd", 1000, "rootOwnerHwnd", 1000)), "expected", "owned-dialog"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(1005, Map("windowClass", "Chrome_WidgetWin_1", "executableName", "ChatGPT.exe")), "expected", "managed"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(1006, Map("windowClass", "Intermediate D3D Window Custom", "ownerHwnd", 1000, "rootOwnerHwnd", 1000)), "expected", "owned-dialog"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(1007, Map("child", true, "windowClass", "Intermediate D3D Window", "rootOwnerHwnd", 1000)), "expected", "ignored")
      ]
      for item in cases {
         result := backend.ClassifySnapshot(item["snapshot"])
         Yunit.assert(result["class"] = item["expected"], "only actual child controls may be excluded as rendering surfaces")
         if (item["expected"] = "ignored")
            Yunit.assert(InStr(result["reason"], "child control"), "the exclusion must explain the child control")
      }
      backend.Close()
   }

   T09_FailedProgressCallbackDoesNotStopTheRuntime() {
      snapshots := SyntheticWorkspaceSnapshotBackendTestDouble([CreateSyntheticWorkspaceRuntimeSnapshot(101)])
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceRuntimeModel(), snapshots)
      runtime.StartupProgress := (stage) => Integer("invalid stage")
      try {
         Yunit.assert(runtime.Start() && runtime.IsRunning() && runtime.Cache.Count() = 1, "diagnostic callback errors must not stop discovery or runtime startup")
      } finally runtime.Stop()
   }

   T00_StartupProgressCountsSnapshotsWithoutRuntimeIdentity() {
      stages := []
      snapshots := SyntheticWorkspaceSnapshotBackendTestDouble([CreateSyntheticWorkspaceRuntimeSnapshot(101)])
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceRuntimeModel(), snapshots)
      runtime.StartupProgress := (stage) => stages.Push(stage)
      try {
         runtime.Start()
         text := ""
         for stage in stages
            text .= stage "`n"
         Yunit.assert(InStr(text, "Updating the workspace cache: 1 snapshots") && InStr(text, "Resolving saved window profiles: 1 windows"), "startup progress must expose bounded counts before cache and profile work")
         Yunit.assert(!RegExMatch(text, "i)(hwnd|pid|101|1101|C:\\|Test\.exe)"), "startup phases must not include native identity or private metadata")
         stageCount := stages.Length
         runtime.Refresh()
         Yunit.assert(stages.Length = stageCount, "ordinary refresh must not continue publishing startup progress")
      } finally runtime.Stop()
   }

   T01_RuntimeRecordKeepsCompleteSeparatedState() {
      global Yunit
      cache := SyntheticWorkspaceRuntimeWindowCache()
      snapshot := CreateSyntheticWorkspaceRuntimeSnapshot(101)
      record := cache.Upsert(snapshot, "workspace-1")
      record.State.Desired["geometry"] := "desired"
      record.State.Pending["geometry"] := "pending"
      snapshot["geometry"]["left"] := 999
      Yunit.assert(record.RuntimeRecordId = "runtime-1" && record.Hwnd = 101 && record.Pid = 1101, "record should keep stable runtime identity and process data")
      Yunit.assert(record.ExecutablePath = "C:\Apps\Test.exe" && record.WindowClass = "TestWindow" && record.NormalizedTitle = "Test Window", "record should keep app metadata and normalized title")
      Yunit.assert(record.State.Observed["geometry"]["left"] = 10, "record should clone observed geometry")
      updatedSnapshot := CreateSyntheticWorkspaceRuntimeSnapshot(101, Map("title", "Updated", "geometry", Map("left", 30, "top", 40, "width", 900, "height", 700)))
      cache.Upsert(updatedSnapshot, "workspace-1")
      Yunit.assert(record.Title = "Updated" && record.State.Observed["geometry"]["left"] = 30, "snapshot update should replace observed data")
      Yunit.assert(record.State.Desired["geometry"] = "desired" && record.State.Pending["geometry"] = "pending", "snapshot update must not change desired or pending data")
   }

   T02_CacheUpdatesRemovesAndNeverReusesRuntimeIds() {
      global Yunit
      cache := SyntheticWorkspaceRuntimeWindowCache()
      firstRecord := cache.Upsert(CreateSyntheticWorkspaceRuntimeSnapshot(201), "workspace-1")
      updatedRecord := cache.Upsert(CreateSyntheticWorkspaceRuntimeSnapshot(201, Map("title", "Updated")), "workspace-2")
      secondRecord := cache.Upsert(CreateSyntheticWorkspaceRuntimeSnapshot(202), "workspace-1")
      Yunit.assert(updatedRecord == firstRecord && firstRecord.RuntimeRecordId = "runtime-1" && firstRecord.WorkspaceId = "workspace-2", "same HWND should update one runtime record")
      cache.RemoveByHwnd(201)
      thirdRecord := cache.Upsert(CreateSyntheticWorkspaceRuntimeSnapshot(203), "workspace-1")
      Yunit.assert(!cache.HasHwnd(201) && cache.GetByRuntimeId(firstRecord.RuntimeRecordId) = 0, "removed HWND should leave both cache indexes")
      Yunit.assert(secondRecord.RuntimeRecordId = "runtime-2" && thirdRecord.RuntimeRecordId = "runtime-3", "runtime IDs should not be reused during the session")
   }

   T19_WorkspaceIndexFollowsAssignmentAndRecordLifetime() {
      cache := SyntheticWorkspaceRuntimeWindowCache()
      mainRecord := cache.Upsert(CreateSyntheticWorkspaceRuntimeSnapshot(201), "workspace-1")
      otherRecord := cache.Upsert(CreateSyntheticWorkspaceRuntimeSnapshot(202))
      Yunit.assert(cache.Count() = 2 && cache.GetByWorkspaceId("").Length = 0)
      initialGroup := cache.GetByWorkspaceId("workspace-1")
      Yunit.assert(initialGroup.Length = 1 && initialGroup[1] == mainRecord)
      initialGroup.Pop()
      Yunit.assert(cache.GetByWorkspaceId("workspace-1").Length = 1, "the group array must not expose the index")
      mainRecord.AssignWorkspace("WORKSPACE-1")
      Yunit.assert(cache.GetByWorkspaceId("workspace-1").Length = 0 && cache.GetByWorkspaceId("WORKSPACE-1")[1] == mainRecord, "workspace IDs are case-sensitive")
      mainRecord.AssignWorkspace("workspace-2")
      mainRecord.AssignWorkspace("workspace-2")
      Yunit.assert(cache.GetByWorkspaceId("workspace-1").Length = 0 && cache.GetByWorkspaceId("workspace-2").Length = 1)
      mainRecord.AssignWorkspace("workspace-1")
      Yunit.assert(cache.GetByWorkspaceId("workspace-2").Length = 0 && cache.GetByWorkspaceId("workspace-1")[1] == mainRecord, "rollback restores membership through the same assignment method")
      cache.Upsert(CreateSyntheticWorkspaceRuntimeSnapshot(201), "workspace-2")
      Yunit.assert(cache.GetByWorkspaceId("workspace-1").Length = 0 && cache.GetByWorkspaceId("workspace-2")[1] == mainRecord)
      replacement := cache.Upsert(CreateSyntheticWorkspaceRuntimeSnapshot(201, Map("pid", 3001)), "workspace-3")
      mainRecord.AssignWorkspace("workspace-3")
      Yunit.assert(cache.GetByWorkspaceId("workspace-2").Length = 0 && cache.GetByWorkspaceId("workspace-3").Length = 1 && cache.GetByWorkspaceId("workspace-3")[1] == replacement)
      cache.RemoveByHwnd(201)
      replacement.AssignWorkspace("workspace-1")
      Yunit.assert(cache.GetByWorkspaceId("workspace-3").Length = 0 && cache.GetByWorkspaceId("workspace-1").Length = 0)
      otherRecord.AssignWorkspace("workspace-1")
      cache.Clear()
      otherRecord.AssignWorkspace("workspace-2")
      Yunit.assert(cache.Count() = 0 && cache.GetByWorkspaceId("workspace-1").Length = 0 && cache.GetByWorkspaceId("workspace-2").Length = 0)
   }

   T03_BackendClassifiesEveryCanonicalClassWithReason() {
      global Yunit
      backend := WindowsSyntheticWorkspaceWindowBackend(0, 0, 900)
      backend._hostElevated := false
      classificationCases := [
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(301, Map("pid", 900)), "expected", "shell"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(302, Map("windowClass", "Shell_TrayWnd")), "expected", "shell"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(303, Map("visible", false)), "expected", "ignored"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(304, Map("cloaked", true)), "expected", "ignored"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(305, Map("toolWindow", true)), "expected", "ignored"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(306, Map("elevated", true)), "expected", "unsupported"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(307, Map("protected", true)), "expected", "unsupported"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(308, Map("responsive", false)), "expected", "managed"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(316, Map("windowClass", "Ghost")), "expected", "ignored"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(309, Map("blocklisted", true)), "expected", "ignored"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(310, Map("ownerHwnd", 300, "rootOwnerHwnd", 300)), "expected", "owned-dialog"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(311, Map("globalWindow", true)), "expected", "global"),
         Map("snapshot", CreateSyntheticWorkspaceRuntimeSnapshot(312), "expected", "managed")
      ]
      for classificationCase in classificationCases {
         result := backend.ClassifySnapshot(classificationCase["snapshot"])
         Yunit.assert(result["class"] = classificationCase["expected"], "snapshot should receive expected classification " classificationCase["expected"])
         Yunit.assert(Trim(result["reason"]) != "", "every classification should include a diagnostic reason")
      }
      backend._hostElevated := true
      Yunit.assert(backend.ClassifySnapshot(CreateSyntheticWorkspaceRuntimeSnapshot(313, Map("elevated", true)))["class"] = "managed")
      Yunit.assert(backend.ClassifySnapshot(CreateSyntheticWorkspaceRuntimeSnapshot(314, Map("elevated", true, "protected", true)))["class"] = "unsupported")
      shadow := CreateSyntheticWorkspaceRuntimeSnapshot(315, Map("toolWindow", true, "ownerDecoration", true, "ownerHwnd", 300, "rootOwnerHwnd", 300))
      Yunit.assert(backend.ClassifySnapshot(shadow)["class"] = "owned-dialog")
   }

   T04_RuntimeAssignsNormalUnsupportedAndOwnedWindows() {
      global Yunit
      model := CreateSyntheticWorkspaceRuntimeModel()
      activeWorkspaceId := model.GetActiveWorkspaceId()
      snapshots := [
         CreateSyntheticWorkspaceRuntimeSnapshot(402, Map("ownerHwnd", 401, "rootOwnerHwnd", 401, "classification", "owned-dialog", "classificationReason", "window follows its root owner")),
         CreateSyntheticWorkspaceRuntimeSnapshot(401),
         CreateSyntheticWorkspaceRuntimeSnapshot(403, Map("visible", false, "classification", "ignored", "classificationReason", "window is hidden")),
         CreateSyntheticWorkspaceRuntimeSnapshot(404, Map("responsive", false, "classification", "unsupported", "classificationReason", "window is not responding")),
         CreateSyntheticWorkspaceRuntimeSnapshot(406, Map("ownerHwnd", 405, "rootOwnerHwnd", 405, "classification", "owned-dialog", "classificationReason", "window follows its root owner")),
         CreateSyntheticWorkspaceRuntimeSnapshot(405, Map("globalWindow", true, "classification", "global", "classificationReason", "window matches an explicit global rule"))
      ]
      runtime := SyntheticWorkspaceRuntime(model, SyntheticWorkspaceSnapshotBackendTestDouble(snapshots))
      runtime.Start()
      Yunit.assert(runtime.Cache.GetByHwnd(401).WorkspaceId = activeWorkspaceId, "new normal window should join the active workspace")
      Yunit.assert(runtime.Cache.GetByHwnd(402).WorkspaceId = activeWorkspaceId, "owned dialog should follow its root owner's workspace")
      Yunit.assert(runtime.Cache.GetByHwnd(403).WorkspaceId = "", "ignored window should not join a workspace")
      Yunit.assert(runtime.Cache.GetByHwnd(404).WorkspaceId = activeWorkspaceId && runtime.Cache.GetByHwnd(404).ClassificationReason = "window is not responding", "unsupported window should keep assignment and diagnostic reason")
      Yunit.assert(runtime.Cache.GetByHwnd(405).WorkspaceId = "" && runtime.Cache.GetByHwnd(406).Classification = "owned-dialog" && runtime.Cache.GetByHwnd(406).WorkspaceId = "", "dialog should follow a global root without gaining a workspace")
      runtime.Stop()
   }

   T05_RefreshPreservesAssignmentAndRepairsMissedCreateDestroy() {
      global Yunit
      model := CreateSyntheticWorkspaceRuntimeModel()
      backend := SyntheticWorkspaceSnapshotBackendTestDouble([CreateSyntheticWorkspaceRuntimeSnapshot(501), CreateSyntheticWorkspaceRuntimeSnapshot(502)])
      runtime := SyntheticWorkspaceRuntime(model, backend)
      runtime.Start()
      existingRecord := runtime.Cache.GetByHwnd(501)
      existingRuntimeId := existingRecord.RuntimeRecordId
      destinationWorkspaceId := model.GetWorkspaceIdForSlot("e")
      existingRecord.AssignWorkspace(destinationWorkspaceId)
      backend.Snapshots := [CreateSyntheticWorkspaceRuntimeSnapshot(501, Map("title", "Changed")), CreateSyntheticWorkspaceRuntimeSnapshot(503)]
      runtime.Refresh()
      Yunit.assert(runtime.Cache.Count() = 2 && !runtime.Cache.HasHwnd(502) && runtime.Cache.HasHwnd(503), "refresh should add new and remove missing HWNDs")
      Yunit.assert(runtime.Cache.GetByHwnd(501).RuntimeRecordId = existingRuntimeId && runtime.Cache.GetByHwnd(501).WorkspaceId = destinationWorkspaceId, "refresh should preserve runtime ID and existing workspace assignment")
      Yunit.assert(runtime.Cache.GetByHwnd(501).Title = "Changed", "refresh should update observed metadata")
      runtime.Stop()
   }

   T06_OrphanDialogBecomesUnsupportedWithVisibleReason() {
      global Yunit
      model := CreateSyntheticWorkspaceRuntimeModel()
      snapshot := CreateSyntheticWorkspaceRuntimeSnapshot(601, Map("ownerHwnd", 699, "rootOwnerHwnd", 699, "classification", "owned-dialog", "classificationReason", "window follows its root owner"))
      runtime := SyntheticWorkspaceRuntime(model, SyntheticWorkspaceSnapshotBackendTestDouble([snapshot]))
      runtime.Start()
      record := runtime.Cache.GetByHwnd(601)
      Yunit.assert(record.Classification = "unsupported" && record.ClassificationReason = "owned dialog root owner is unavailable", "orphan dialog should become unsupported with an exact reason")
      Yunit.assert(record.WorkspaceId = model.GetActiveWorkspaceId(), "orphan dialog should keep a reachable session assignment")
      runtime.Stop()
   }

   T07_InvalidRefreshRollsBackRuntimeStartState() {
      global Yunit
      model := CreateSyntheticWorkspaceRuntimeModel()
      duplicateSnapshot := CreateSyntheticWorkspaceRuntimeSnapshot(701)
      runtime := SyntheticWorkspaceRuntime(model, SyntheticWorkspaceSnapshotBackendTestDouble([duplicateSnapshot, duplicateSnapshot]))
      startError := 0
      try runtime.Start()
      catch Error as caughtError
         startError := caughtError
      Yunit.assert(IsObject(startError) && !runtime.IsRunning() && runtime.Cache.Count() = 0, "invalid initial snapshot set should leave runtime stopped with an empty cache")
   }

   T08_PortableRuntimeIsNativeFreeAndWindowsBackendIsReadOnly() {
      global Yunit
      portableSource := ReadRepoFile("plugins\SyntheticWorkspaces\RuntimeWindowCache.ahk") ReadRepoFile("plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk")
      nativePortableCallFound := RegExMatch(portableSource, "i)\b(?:WinGet\w*|WinMove|DllCall|GetKeyState|A_ThisHotkey)\b")
      windowsBackendSource := ReadRepoFile("plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk")
      mutatingBackendCallFound := RegExMatch(windowsBackendSource, "i)\b(?:WinMove|WinHide|WinMinimize|WinActivate|SetWindowPos|SetWinEventHook|SetTimer|SendMessage|PostMessage)\b")
      Yunit.assert(!nativePortableCallFound, "portable runtime and cache should contain no native window or input calls")
      Yunit.assert(!mutatingBackendCallFound, "STATE-4 Windows backend should remain read-only")
   }
}
