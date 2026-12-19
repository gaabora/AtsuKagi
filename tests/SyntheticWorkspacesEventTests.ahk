#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesEventTests)
else
   Yunit.Use(YunitWindow).Test(SyntheticWorkspacesEventTests)

CreateSyntheticWorkspaceEventModel() {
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

CreateSyntheticWorkspaceEventSnapshot(windowHwnd, overrides:=0) {
   snapshot := Map(
      "hwnd", windowHwnd,
      "pid", 2000 + windowHwnd,
      "executablePath", "C:\Apps\EventTest.exe",
      "executableName", "EventTest.exe",
      "windowClass", "EventTestWindow",
      "title", "Event Window",
      "normalizedTitle", "Event Window",
      "appUserModelId", "",
      "appUserModelIdAvailable", false,
      "appUserModelIdReason", "not set",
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
      "classification", "managed",
      "classificationReason", "normal controllable top-level window",
      "displayTitle", "Event Window",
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

CreateSyntheticWorkspaceReconciliationSnapshot(snapshot) {
   return Map(
      "hwnd", snapshot["hwnd"],
      "title", snapshot["title"],
      "ownerHwnd", snapshot["ownerHwnd"],
      "rootOwnerHwnd", snapshot["rootOwnerHwnd"],
      "geometry", snapshot["geometry"],
      "visible", snapshot["visible"],
      "minimized", snapshot["minimized"],
      "maximized", snapshot["maximized"],
      "topmost", snapshot["topmost"],
      "cloaked", snapshot["cloaked"],
      "responsive", snapshot["responsive"],
      "stackIndex", snapshot["stackIndex"]
   )
}

class SyntheticWorkspaceEventBackendTestDouble {
   __New(snapshots) {
      this.SnapshotsByHwnd := Map()
      this.SnapshotOrder := []
      this.SingleReadCount := 0
      this.ReconciliationReadCount := 0
      this.CloseCount := 0
      for snapshot in snapshots
         this.SetSnapshot(snapshot)
   }

   SetSnapshot(snapshot) {
      windowHwnd := snapshot["hwnd"]
      if (!this.SnapshotsByHwnd.Has(windowHwnd))
         this.SnapshotOrder.Push(windowHwnd)
      this.SnapshotsByHwnd[windowHwnd] := snapshot
   }

   RemoveSnapshot(windowHwnd) {
      this.SnapshotsByHwnd.Delete(windowHwnd)
   }

   ReadTopLevelWindowSnapshots() {
      snapshots := []
      for windowHwnd in this.SnapshotOrder {
         if (this.SnapshotsByHwnd.Has(windowHwnd))
            snapshots.Push(this.SnapshotsByHwnd[windowHwnd])
      }
      return snapshots
   }

   ReadWindowSnapshot(windowHwnd) {
      this.SingleReadCount += 1
      return this.SnapshotsByHwnd.Has(windowHwnd) ? this.SnapshotsByHwnd[windowHwnd] : 0
   }

   ReadReconciliationWindowSnapshots(knownHidden:=0) {
      this.ReconciliationReadCount += 1
      snapshots := []
      for windowHwnd in this.SnapshotOrder {
         if (this.SnapshotsByHwnd.Has(windowHwnd))
            snapshots.Push(CreateSyntheticWorkspaceReconciliationSnapshot(this.SnapshotsByHwnd[windowHwnd]))
      }
      return snapshots
   }

   Close() {
      this.CloseCount += 1
   }
}

class SyntheticWorkspaceRankedEventBackendDouble extends SyntheticWorkspaceEventBackendTestDouble {
   EventRanks := []

   ReadEventSnapshot(windowHwnd, cachedStackIndex) {
      this.EventRanks.Push(cachedStackIndex)
      return this.SnapshotsByHwnd.Get(windowHwnd, 0)
   }
}

class SyntheticWorkspaceEventServiceTestDouble {
   __New(failStart:=false) {
      this.FailStart := failStart
      this.StartCount := 0
      this.StopCount := 0
      this.ReconciliationPaused := false
      this._eventCallback := 0
      this._reconciliationCallback := 0
      this._isRunning := false
   }

   Start(eventCallback, reconciliationCallback) {
      this.StartCount += 1
      this._eventCallback := eventCallback
      this._reconciliationCallback := reconciliationCallback
      this._isRunning := true
      if (this.FailStart)
         throw Error("fake event service start failed")
      return true
   }

   Stop() {
      this.StopCount += 1
      wasRunning := this._isRunning
      this._isRunning := false
      this._eventCallback := 0
      this._reconciliationCallback := 0
      return wasRunning
   }

   Emit(eventType, windowHwnd, eventTime:=0) {
      if (!this._isRunning)
         return false
      return this._eventCallback.Call(Map("type", eventType, "hwnd", windowHwnd, "eventTime", eventTime))
   }

   TriggerReconciliation() {
      if (!this._isRunning || this.ReconciliationPaused)
         return false
      this._reconciliationCallback.Call()
      return true
   }

   SetReconciliationPaused(paused) {
      this.ReconciliationPaused := !!paused
   }
}

class SyntheticWorkspaceGeometryEventBackendDouble extends SyntheticWorkspaceEventBackendTestDouble {
   GeometryReads := []

   ReadGeometryEventSnapshot(windowHwnd, cachedStackIndex) {
      this.GeometryReads.Push([windowHwnd, cachedStackIndex])
      if (!this.SnapshotsByHwnd.Has(windowHwnd))
         return 0
      snapshot := this.SnapshotsByHwnd[windowHwnd].Clone()
      snapshot["stackIndex"] := cachedStackIndex
      return snapshot
   }
}

class SyntheticWorkspaceNativeGeometryReaderDouble extends WindowsSyntheticWorkspaceWindowBackend {
   __New() {
      super.__New(0, 0, 1)
      this.StackReads := 0
   }

   _isWindow(windowHwnd) => windowHwnd = 1301

   _readStackIndex(windowHwnd) {
      this.StackReads += 1
      return 3
   }

   _readWindowSnapshot(windowHwnd, stackIndex, reuseAppData:=false) => CreateSyntheticWorkspaceEventSnapshot(windowHwnd, Map("stackIndex", stackIndex))
}

class SyntheticWorkspacesEventTests {
   T01_CreateEventReadsOnlyTheNewWindow() {
      global Yunit
      backend := SyntheticWorkspaceEventBackendTestDouble([])
      eventService := SyntheticWorkspaceEventServiceTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, eventService)
      runtime.Start()
      backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(101))
      eventService.Emit("create", 101)
      Yunit.assert(runtime.Cache.HasHwnd(101) && runtime.Cache.GetByHwnd(101).WorkspaceId = runtime.Model.GetActiveWorkspaceId(), "create event should add one managed window to the active workspace")
      Yunit.assert(backend.SingleReadCount = 1 && backend.ReconciliationReadCount = 0, "create event should read only its HWND without a reconciliation scan")
      runtime.Stop()
   }

   T02_TitleStateAndGeometryEventsRefreshObservedState() {
      global Yunit
      backend := SyntheticWorkspaceEventBackendTestDouble([CreateSyntheticWorkspaceEventSnapshot(201)])
      eventService := SyntheticWorkspaceEventServiceTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, eventService)
      runtime.Start()
      backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(201, Map("title", "Renamed", "normalizedTitle", "Renamed")))
      eventService.Emit("title", 201)
      Yunit.assert(runtime.Cache.GetByHwnd(201).Title = "Renamed", "title event should refresh cached title")
      backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(201, Map("title", "Renamed", "normalizedTitle", "Renamed", "minimized", true)))
      eventService.Emit("state", 201)
      Yunit.assert(runtime.Cache.GetByHwnd(201).State.Observed["minimized"], "state event should refresh minimized state")
      backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(201, Map("title", "Renamed", "normalizedTitle", "Renamed", "minimized", true, "geometry", Map("left", 90, "top", 80, "width", 700, "height", 500))))
      eventService.Emit("geometry", 201)
      Yunit.assert(runtime.Cache.GetByHwnd(201).State.Observed["geometry"]["left"] = 90 && backend.SingleReadCount = 3, "geometry event should refresh geometry through one HWND read")
      runtime.Stop()
   }

   T03_DestroyEventRemovesBothCacheIndexes() {
      global Yunit
      backend := SyntheticWorkspaceEventBackendTestDouble([CreateSyntheticWorkspaceEventSnapshot(301)])
      eventService := SyntheticWorkspaceEventServiceTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, eventService)
      runtime.Start()
      runtimeRecordId := runtime.Cache.GetByHwnd(301).RuntimeRecordId
      backend.RemoveSnapshot(301)
      eventService.Emit("destroy", 301)
      Yunit.assert(!runtime.Cache.HasHwnd(301) && runtime.Cache.GetByRuntimeId(runtimeRecordId) = 0, "destroy event should remove HWND and runtime ID indexes")
      runtime.Stop()
   }

   T04_ActivateEventMaintainsUniqueFocusHistory() {
      global Yunit
      backend := SyntheticWorkspaceEventBackendTestDouble([CreateSyntheticWorkspaceEventSnapshot(401), CreateSyntheticWorkspaceEventSnapshot(402)])
      eventService := SyntheticWorkspaceEventServiceTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, eventService)
      runtime.Start()
      firstRuntimeId := runtime.Cache.GetByHwnd(401).RuntimeRecordId
      secondRuntimeId := runtime.Cache.GetByHwnd(402).RuntimeRecordId
      eventService.Emit("activate", 401, 10)
      eventService.Emit("activate", 402, 20)
      eventService.Emit("activate", 401, 30)
      focusHistory := runtime.Model.GetWorkspace(runtime.Model.GetActiveWorkspaceId()).FocusHistory
      Yunit.assert(focusHistory.Length = 2 && focusHistory[1] = firstRuntimeId && focusHistory[2] = secondRuntimeId, "focus history should be newest first without duplicate runtime IDs")
      Yunit.assert(runtime.Cache.GetByHwnd(401).LastFocusTime = 30, "activate event should keep its native event time")
      runtime.Stop()
   }

   T05_RootCreateRepairsAnEarlierOrphanDialogEvent() {
      global Yunit
      backend := SyntheticWorkspaceEventBackendTestDouble([])
      eventService := SyntheticWorkspaceEventServiceTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, eventService)
      runtime.Start()
      dialogOverrides := Map("ownerHwnd", 501, "rootOwnerHwnd", 501, "classification", "owned-dialog", "classificationReason", "window follows its root owner")
      dialogSnapshot := CreateSyntheticWorkspaceEventSnapshot(502, dialogOverrides)
      backend.SetSnapshot(dialogSnapshot)
      eventService.Emit("create", 502)
      Yunit.assert(runtime.Cache.GetByHwnd(502).Classification = "unsupported", "dialog should stay reachable while its root event is missing")
      backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(501))
      eventService.Emit("create", 501)
      dialogRecord := runtime.Cache.GetByHwnd(502)
      rootRecord := runtime.Cache.GetByHwnd(501)
      Yunit.assert(dialogRecord.Classification = "owned-dialog" && dialogRecord.WorkspaceId = rootRecord.WorkspaceId, "later root create should repair the dialog and its workspace")
      runtime.Stop()
   }

   T06_LightReconciliationRepairsMissedEvents() {
      global Yunit
      backend := SyntheticWorkspaceEventBackendTestDouble([CreateSyntheticWorkspaceEventSnapshot(601)])
      eventService := SyntheticWorkspaceEventServiceTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, eventService)
      runtime.Start()
      backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(601, Map("stackIndex", 9)))
      backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(602))
      eventService.TriggerReconciliation()
      Yunit.assert(runtime.Cache.HasHwnd(602) && backend.SingleReadCount = 1, "reconciliation should fully read only a missed new window")
      Yunit.assert(runtime.Cache.GetByHwnd(601).State.Observed["stackIndex"] = 9, "reconciliation should repair stack index from its light snapshot")
      backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(601, Map("title", "Missed title", "normalizedTitle", "Missed title", "stackIndex", 9)))
      backend.RemoveSnapshot(602)
      eventService.TriggerReconciliation()
      Yunit.assert(runtime.Cache.GetByHwnd(601).Title = "Missed title" && !runtime.Cache.HasHwnd(602), "reconciliation should repair a missed property event and destroy event")
      Yunit.assert(backend.SingleReadCount = 2 && backend.ReconciliationReadCount = 2, "unchanged windows should not receive full snapshots during reconciliation")
      runtime.Stop()
   }

   T07_StopCleansEventServiceBackendAndCache() {
      global Yunit
      backend := SyntheticWorkspaceEventBackendTestDouble([CreateSyntheticWorkspaceEventSnapshot(701)])
      eventService := SyntheticWorkspaceEventServiceTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, eventService)
      runtime.Start()
      Yunit.assert(runtime.SetReconciliationPaused(true) && eventService.ReconciliationPaused, "runtime should expose a reconciliation pause for later switch transactions")
      runtime.Stop()
      Yunit.assert(eventService.StopCount = 1 && backend.CloseCount = 1 && runtime.Cache.Count() = 0, "stop should clean listeners, backend resources, and cache")
      Yunit.assert(!eventService.Emit("create", 702), "stopped event service should not deliver later callbacks")
   }

   T08_FailedEventStartUsesTheSameCleanupPath() {
      global Yunit
      backend := SyntheticWorkspaceEventBackendTestDouble([CreateSyntheticWorkspaceEventSnapshot(801)])
      eventService := SyntheticWorkspaceEventServiceTestDouble(true)
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, eventService)
      startError := 0
      try runtime.Start()
      catch Error as caughtError
         startError := caughtError
      Yunit.assert(IsObject(startError) && !runtime.IsRunning() && runtime.Cache.Count() = 0, "failed event start should leave the runtime stopped and empty")
      Yunit.assert(eventService.StopCount = 1 && backend.CloseCount = 1, "failed event start should clean partial listener and icon resources")
   }

   T09_NativeSourceHasBoundedPollingIdentityIconsAndCleanup() {
      global Yunit
      eventSource := ReadRepoFile("plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk")
      backendSource := ReadRepoFile("plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk")
      AssertSourceContainsAll(eventSource, ["SetWinEventHook", "UnhookWinEvent", "CallbackFree", "SetTimer(this._reconciliationTimer, 0)", "reconciliationIntervalMs:=1500"], "native event service cleanup contract")
      AssertSourceContainsAll(eventSource, ["EVENT_OBJECT_CREATE", "EVENT_OBJECT_DESTROY", "EVENT_SYSTEM_FOREGROUND", "EVENT_OBJECT_NAMECHANGE", "EVENT_OBJECT_STATECHANGE", "EVENT_OBJECT_LOCATIONCHANGE"], "native event coverage")
      AssertSourceContainsAll(backendSource, ["ReadWindowSnapshot(windowHwnd)", "ReadWindowSnapshots(windowHwnds)", "ReadReconciliationWindowSnapshots(knownHidden:=0)", "SHGetPropertyStoreForWindow", "ExtractIconExW", "DestroyIcon"], "Windows snapshot identity and icon contract")
      Yunit.assert(!RegExMatch(backendSource, "i)Win32_Process|CommandLine"), "disabled advanced identity must not read command lines")
   }

   T10_EventBurstResolvesAndSchedulesOnlyOncePerBatch() {
      backend := SyntheticWorkspaceEventBackendTestDouble([CreateSyntheticWorkspaceEventSnapshot(1001), CreateSyntheticWorkspaceEventSnapshot(1002, Map("classification", "ignored"))])
      events := SyntheticWorkspaceBatchEventDouble()
      persistence := SyntheticWorkspaceEventPersistenceDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, events, 0, 0, persistence)
      runtime.Start()
      persistence.Resolves := 0
      persistence.Saves := 0
      changes := []
      runtime.OnChanged := () => changes.Push(true)
      loop 100 {
         backend.SnapshotsByHwnd[1001]["geometry"]["left"] := A_Index
         events.Emit("geometry", 1001)
         events.Emit("title", 1002)
      }
      Yunit.assert(!persistence.Resolves && !persistence.Saves && !changes.Length, "native events must update records without rebuilding all profiles or save data inline")
      events.OnBatchCompleted.Call()
      Yunit.assert(persistence.Resolves = 1 && persistence.Saves = 1 && changes.Length = 1, "one batch must combine identity, save scheduling, and publication")
      events.OnBatchCompleted.Call()
      Yunit.assert(persistence.Resolves = 1 && runtime.Cache.GetByHwnd(1001).State.Observed["geometry"]["left"] = 100, "an empty batch must do no work and keep the latest observed state")
      runtime.Stop()
   }

   T11_ActiveGeometryBatchUpdatesOnlyTheChangedWindow() {
      active := CreateSyntheticWorkspaceEventSnapshot(1101, Map("stackIndex", 7))
      bystander := CreateSyntheticWorkspaceEventSnapshot(1102)
      backend := SyntheticWorkspaceGeometryEventBackendDouble([active, bystander])
      events := SyntheticWorkspaceBatchEventDouble()
      persistence := SyntheticWorkspaceEventPersistenceDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, events, 0, 0, persistence)
      runtime.Start()
      try {
         persistence.Resolves := 0
         persistence.Saves := 0
         changes := []
         thumbnails := []
         runtime.OnChanged := changes.Push.Bind(changes, true)
         runtime.Cache.OnThumbnailRecordChanged := thumbnails.Push.Bind(thumbnails)
         activeRecord := runtime.Cache.GetByHwnd(1101)
         bystanderRecord := runtime.Cache.GetByHwnd(1102)
         bystanderRecord.State.Desired["geometry"] := Map("left", 35, "top", 20, "width", 800, "height", 600)
         Loop 20 {
            active["geometry"]["left"] := 20 + A_Index
            events.Emit("geometry", 1101)
         }
         Yunit.assert(!thumbnails.Length, "moving without a size change must not wake thumbnail capture")
         active["geometry"]["height"] := 620
         events.Emit("geometry", 1101)
         Yunit.assert(thumbnails.Length = 1 && thumbnails[1] = activeRecord.RuntimeRecordId)
         Yunit.assert(backend.GeometryReads.Length = 21 && backend.GeometryReads[21][1] = 1101 && backend.GeometryReads[21][2] = 7, "read one exact window with its cached rank per event")
         Yunit.assert(backend.SingleReadCount = 0 && backend.ReconciliationReadCount = 0 && events.ReconciliationRequests = 0, "ordinary movement must not request a full read or stack repair")
         Yunit.assert(!persistence.Resolves && !persistence.Saves && !changes.Length, "leave publication and saving until the end of the batch")
         events.OnBatchCompleted.Call()
         Yunit.assert(!persistence.Resolves && persistence.Saves = 1 && !persistence.LastSaveImmediate && changes.Length = 1, "save once without synchronously resolving identity")
         Yunit.assert(activeRecord.State.Observed["geometry"]["left"] = 40 && activeRecord.State.Desired["geometry"]["height"] = 620, "the latest frame must be ready for the deferred save")
         Yunit.assert(bystanderRecord.State.Observed["geometry"]["left"] = 10 && bystanderRecord.State.Desired["geometry"]["left"] = 35, "do not refresh or capture unchanged windows")
         events.Emit("geometry", 1101)
         events.OnBatchCompleted.Call()
         Yunit.assert(persistence.Saves = 1 && changes.Length = 1 && thumbnails.Length = 1, "an unchanged frame must not save or publish again")
      } finally runtime.Stop()
   }

   T12_ChangedMonitorProcessOrStateKeepsFullGeometryChecks() {
      for overrideFields in [Map("monitor", Map("handle", 2)), Map("pid", 7301), Map("maximized", true)] {
         backend := SyntheticWorkspaceGeometryEventBackendDouble([CreateSyntheticWorkspaceEventSnapshot(1201)])
         events := SyntheticWorkspaceBatchEventDouble()
         persistence := SyntheticWorkspaceEventPersistenceDouble()
         runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, events, 0, 0, persistence)
         runtime.Start()
         try {
            persistence.Resolves := 0
            persistence.Saves := 0
            priorId := runtime.Cache.GetByHwnd(1201).RuntimeRecordId
            backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(1201, overrideFields))
            events.Emit("geometry", 1201)
            Yunit.assert(backend.GeometryReads.Length = 1 && backend.SingleReadCount = 1 && events.ReconciliationRequests = 1, "fall back to the full snapshot and schedule reconciliation")
            record := runtime.Cache.GetByHwnd(1201)
            if (overrideFields.Has("pid"))
               Yunit.assert(record.Pid = 7301 && record.RuntimeRecordId != priorId, "do not reuse a replaced process lifetime")
            if (overrideFields.Has("monitor"))
               Yunit.assert(record.State.Observed["monitor"]["handle"] = 2)
            if (overrideFields.Has("maximized"))
               Yunit.assert(record.State.Observed["maximized"])
            events.OnBatchCompleted.Call()
            Yunit.assert(persistence.Resolves = 1 && persistence.Saves = 1, "the ordinary batch must still resolve identity")
         } finally runtime.Stop()
      }
   }

   T13_NativeGeometryReadUsesCachedRankWithoutStackRead() {
      backend := SyntheticWorkspaceNativeGeometryReaderDouble()
      hiddenMode := A_DetectHiddenWindows
      try {
         quick := backend.ReadGeometryEventSnapshot(1301, 8)
         Yunit.assert(quick["classification"] = "managed" && quick["stackIndex"] = 8 && backend.StackReads = 0)
         Yunit.assert(!backend.ReadGeometryEventSnapshot(1302, 8), "an absent window must not keep its cached snapshot")
         full := backend.ReadWindowSnapshot(1301)
         Yunit.assert(full["classification"] = "managed" && full["stackIndex"] = 3 && backend.StackReads = 1)
         Yunit.assert(A_DetectHiddenWindows = hiddenMode, "a bounded read must restore the script's prior hidden-window option")
      } finally backend.Close()
   }

   PropertyEventsReuseRankButStillReadIdentityAndState() {
      backend := SyntheticWorkspaceRankedEventBackendDouble([CreateSyntheticWorkspaceEventSnapshot(1351, Map("stackIndex", 7))])
      events := SyntheticWorkspaceEventServiceTestDouble()
      runtime := SyntheticWorkspaceRuntime(CreateSyntheticWorkspaceEventModel(), backend, 0, events)
      runtime.Start()
      try {
         priorId := runtime.Cache.GetByHwnd(1351).RuntimeRecordId
         backend.SnapshotsByHwnd[1351]["pid"] := 9001
         backend.SnapshotsByHwnd[1351]["title"] := "Fresh title"
         backend.SnapshotsByHwnd[1351]["topmost"] := true
         events.Emit("state", 1351)
         record := runtime.Cache.GetByHwnd(1351)
         Yunit.assert(record.RuntimeRecordId != priorId && record.Pid = 9001 && record.Title = "Fresh title" && record.State.Observed["topmost"])
         Yunit.assert(backend.EventRanks.Length = 1 && backend.EventRanks[1] = 7 && !backend.SingleReadCount, "state events avoid a full z-order scan but not identity checks")
         events.Emit("stack", 1351)
         Yunit.assert(backend.SingleReadCount = 1 && backend.EventRanks.Length = 1, "stack events still require fresh order")
         backend.SetSnapshot(CreateSyntheticWorkspaceEventSnapshot(1352))
         events.Emit("create", 1352)
         Yunit.assert(backend.SingleReadCount = 2 && runtime.Cache.HasHwnd(1352), "new windows take the normal discovery path")
      } finally runtime.Stop()
   }
}

class SyntheticWorkspaceBatchEventDouble extends SyntheticWorkspaceEventServiceTestDouble {
   OnBatchCompleted := 0
   ReconciliationRequests := 0

   RequestReconciliation() {
      this.ReconciliationRequests += 1
      return true
   }
}

class SyntheticWorkspaceEventPersistenceDouble {
   Resolves := 0
   Saves := 0
   LastSaveImmediate := false
   Attach(runtime) => true
   Open() => true
   Close() => true
   ResolveWindows() {
      this.Resolves += 1
      return false
   }
   Save(immediate:=false) {
      this.Saves += 1
      this.LastSaveImmediate := immediate
      return true
   }
}
