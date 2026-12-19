#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk

class AKPlugin {
   static LOG_ERROR := 0
   static LOG_WARNING := 1
   static LOG_DEBUG := 4

   __New(app) {
      this.App := app
      this.Config := Map()
      this.DebugLines := []
   }

   outputDebugLine(level, message, metadata:=0) {
      this.DebugLines.Push(Map("level", level, "message", message, "metadata", metadata))
   }
}

#Include ..\plugins\SyntheticWorkspaces.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesPluginTests)
else
   Yunit.Use(YunitWindow).Test(SyntheticWorkspacesPluginTests)

class SyntheticWorkspaceRuntimeTestDouble {
   __New() {
      this.StartCount := 0
      this.StopCount := 0
      this.RestoreCount := 0
      this.LastAction := ""
      this.LastWorkspaceId := ""
      this.LastHwnd := 0
   }

   Start() {
      this.StartCount += 1
      return true
   }

   Stop() {
      this.StopCount += 1
      return true
   }

   SwitchWorkspace(workspaceId) {
      this.LastAction := "switch"
      this.LastWorkspaceId := workspaceId
      return workspaceId
   }

   MoveWindowToWorkspace(workspaceId, hwnd) {
      this.LastAction := "move"
      this.LastWorkspaceId := workspaceId
      this.LastHwnd := hwnd
      return workspaceId
   }

   MoveWindowAndSwitchWorkspace(workspaceId, hwnd) {
      this.LastAction := "move-and-switch"
      this.LastWorkspaceId := workspaceId
      this.LastHwnd := hwnd
      return workspaceId
   }

   RestoreAllWindows() {
      this.LastAction := "restore"
      this.RestoreCount += 1
      return true
   }
}

class SyntheticWorkspaceOverviewTestDouble {
   __New() {
      this.StartCount := 0
      this.StopCount := 0
      this.LastAction := ""
   }

   Start() {
      this.StartCount += 1
      return true
   }

   Stop() {
      this.StopCount += 1
      return true
   }

   Show() {
      this.LastAction := "show"
      return "show"
   }

   Hide() {
      this.LastAction := "hide"
      return "hide"
   }

   Toggle() {
      this.LastAction := "toggle"
      return "toggle"
   }

   HandleInput(action, keyId:="") {
      this.LastAction := action
      return true
   }
}

class SyntheticWorkspaceFailingOverviewTestDouble extends SyntheticWorkspaceOverviewTestDouble {
   Stop() {
      this.StopCount += 1
      throw Error("overview stop failed")
   }
}

class SyntheticWorkspaceDraftOverviewTestDouble extends SyntheticWorkspaceOverviewTestDouble {
   UseOverviewV2 := true
   Open := true

   IsOpen() => this.Open

   ApplyAndHide() {
      this.LastAction := "apply-current"
      this.Open := false
      return true
   }

   ApplyAndSwitch(workspaceId) {
      this.LastAction := "apply-" workspaceId
      this.Open := false
      return true
   }
}

class SyntheticWorkspaceCancellingRuntimeTestDouble extends SyntheticWorkspaceRuntimeTestDouble {
   __New() {
      super.__New()
      this.OnStart := 0
      this.Running := false
   }

   Start() {
      super.Start()
      this.Running := true
      this.OnStart.Call()
      this.Running := true
      return true
   }

   Stop() {
      this.Running := false
      return super.Stop()
   }
}

class SyntheticWorkspaceFailingStartOverviewTestDouble extends SyntheticWorkspaceOverviewTestDouble {
   Start() {
      this.StartCount += 1
      throw Error("Test overview start failed")
   }
}

class SyntheticWorkspaceStartupAppTestDouble {
   __New() {
      this.Stages := []
      this.FailReports := false
   }

   ReportPluginStartupStage(pluginId, stage) {
      if (this.FailReports)
         throw Error("Test startup reporting failed")
      this.Stages.Push(Map("pluginId", pluginId, "stage", stage))
   }
}

class SyntheticWorkspaceDiagnosticRuntimeTestDouble extends SyntheticWorkspaceRuntimeTestDouble {
   LastSwitchError := ""
   SwitchingEnabled := true
   Busy := false
   BackgroundWorkPaused := false

   IsSwitchingEnabled() {
      return this.SwitchingEnabled
   }

   IsBusy() => this.Busy

   IsBackgroundWorkPaused() => this.BackgroundWorkPaused
}

class SyntheticWorkspaceFailingLogPlugin extends SyntheticWorkspaces {
   outputDebugLine(*) {
      throw Error("Test logger failure")
   }
}

class SyntheticWorkspacesPluginTests {
   WinDragIgnoresInactiveAndInternalWindowsWithoutRefreshing() {
      runtime := SyntheticWorkspaceDiagnosticRuntimeTestDouble()
      service := SyntheticWorkspaceService(0, runtime)
      runtime.Model := service.Model
      runtime.Cache := SyntheticWorkspaceRuntimeWindowCache()
      plugin := SyntheticWorkspaces({}, service)
      provider := Object()
      provider.DefineProp("IsSnapGuideWindow", {Call: (target, windowHwnd) => windowHwnd = 104})
      provider.DefineProp("GetMoveSnapSettings", {Call: (*) => Map("enabled", false, "distance", 10, "neighborEnabled", true, "neighborDistance", 25)})
      plugin._winDragSnapProvider := provider
      activeId := runtime.Model.GetActiveWorkspaceId()
      inactiveId := runtime.Model.GetWorkspaceIdForSlot("e")
      runtime.Cache.Upsert(Map("hwnd", 101, "classification", "managed", "classificationReason", "sample"), activeId)
      runtime.Cache.Upsert(Map("hwnd", 102, "classification", "managed", "classificationReason", "sample"), inactiveId)
      runtime.Cache.Upsert(Map("hwnd", 103, "classification", "ignored", "classificationReason", "sample"))
      Yunit.Assert(plugin.IsWinDragSnapCandidate(101) && plugin.IsWinDragSnapCandidate(105))
      Yunit.Assert(!plugin.IsWinDragSnapCandidate(102) && !plugin.IsWinDragSnapCandidate(103) && !plugin.IsWinDragSnapCandidate(104))
      Yunit.Assert(!plugin._readOverviewMoveSnap()["enabled"] && plugin._readOverviewMoveSnap()["neighborDistance"] = 25)
      runtime.SwitchingEnabled := false
      Yunit.Assert(plugin.IsWinDragSnapCandidate(102) && !plugin.IsWinDragSnapCandidate(104))
   }

   T01_PluginDescriptorContract() {
      AssertPluginSourceContract("SyntheticWorkspaces", [
         "SwitchSyntheticWorkspace",
         "MoveWindowToSyntheticWorkspace",
         "MoveWindowAndSwitchSyntheticWorkspace",
         "ShowSyntheticWorkspaceOverview",
         "HideSyntheticWorkspaceOverview",
         "ToggleSyntheticWorkspaceOverview",
         "NavigateSyntheticWorkspaceOverview",
         "DisableSyntheticWorkspaces",
         "RestoreAllSyntheticWorkspaceWindows"
      ], ["WorkspaceInputEnabled", "WorkspaceSwitchMode", "OverviewConfirmKeys", "OverviewBackKeys", "OverviewOnAllMonitors", "DimOtherMonitorsInOverview"], "plugins\SyntheticWorkspaces\SettingsDescriptor.ahk")
   }

   T02_DefaultServiceModelContainsEightMappedWorkspaces() {
      global Yunit
      service := SyntheticWorkspaceService()
      Yunit.assert(service.Model.GetWorkspaceCount() = 8, "default service model should contain eight workspaces")
      for slotId in SyntheticWorkspaceModel.GetSlotIds()
         Yunit.assert(service.Model.GetWorkspaceIdForSlot(slotId) != "", "every default direction slot should resolve a workspace")
   }

   T03_DirectionUsesCurrentSlotMapping() {
      global Yunit
      model := SyntheticWorkspaceService.CreateDefaultModel()
      eastWorkspaceId := model.GetWorkspaceIdForSlot("e")
      model.SwapSlots("n", "e")
      workspaceRuntime := SyntheticWorkspaceRuntimeTestDouble()
      service := SyntheticWorkspaceService(model, workspaceRuntime)
      service.Start()
      result := service.SwitchSyntheticWorkspace("n")
      service.Stop()
      Yunit.assert(result = eastWorkspaceId && workspaceRuntime.LastWorkspaceId = eastWorkspaceId, "direction action should use the workspace currently mapped to the slot")
   }

   T04_WindowActionsDelegateStableWorkspaceAndHwnd() {
      global Yunit
      workspaceRuntime := SyntheticWorkspaceRuntimeTestDouble()
      service := SyntheticWorkspaceService(0, workspaceRuntime)
      service.Start()
      expectedWorkspaceId := service.Model.GetWorkspaceIdForSlot("sw")
      service.MoveWindowToSyntheticWorkspace("sw", 1234)
      Yunit.assert(workspaceRuntime.LastAction = "move" && workspaceRuntime.LastWorkspaceId = expectedWorkspaceId && workspaceRuntime.LastHwnd = 1234, "move action should pass the resolved workspace and HWND")
      service.MoveWindowAndSwitchSyntheticWorkspace("sw", 5678)
      Yunit.assert(workspaceRuntime.LastAction = "move-and-switch" && workspaceRuntime.LastWorkspaceId = expectedWorkspaceId && workspaceRuntime.LastHwnd = 5678, "move-and-switch action should pass the resolved workspace and HWND")
      service.RestoreAllSyntheticWorkspaceWindows()
      Yunit.assert(workspaceRuntime.RestoreCount = 1, "restore action should delegate once")
      service.Stop()
   }

   T05_OverviewActionsDelegateOnce() {
      global Yunit
      overviewRuntime := SyntheticWorkspaceOverviewTestDouble()
      service := SyntheticWorkspaceService(0, 0, overviewRuntime)
      service.Start()
      Yunit.assert(service.ShowSyntheticWorkspaceOverview() = "show" && overviewRuntime.LastAction = "show", "show overview should delegate")
      Yunit.assert(service.HideSyntheticWorkspaceOverview() = "hide" && overviewRuntime.LastAction = "hide", "hide overview should delegate")
      Yunit.assert(service.ToggleSyntheticWorkspaceOverview() = "toggle" && overviewRuntime.LastAction = "toggle", "toggle overview should delegate")
      service.Stop()
   }

   T06_MissingCapabilityFailsClearly() {
      global Yunit
      service := SyntheticWorkspaceService()
      service.Start()
      unavailableError := 0
      try service.SwitchSyntheticWorkspace("n")
      catch Error as caughtError
         unavailableError := caughtError
      service.Stop()
      Yunit.assert(IsObject(unavailableError) && InStr(unavailableError.Message, "capability unavailable") && InStr(unavailableError.Message, "workspace switching"), "missing runtime should report the unavailable capability")
   }

   T07_LifecycleIsIdempotentAndStopsBothRuntimes() {
      global Yunit
      workspaceRuntime := SyntheticWorkspaceRuntimeTestDouble()
      overviewRuntime := SyntheticWorkspaceOverviewTestDouble()
      service := SyntheticWorkspaceService(0, workspaceRuntime, overviewRuntime)
      Yunit.assert(service.Start() && !service.Start(), "service start should be idempotent")
      Yunit.assert(service.Stop() && !service.Stop(), "service stop should be idempotent")
      Yunit.assert(workspaceRuntime.StartCount = 1 && workspaceRuntime.StopCount = 1, "workspace runtime should start and stop once")
      Yunit.assert(overviewRuntime.StartCount = 1 && overviewRuntime.StopCount = 1, "overview runtime should start and stop once")
   }

   T08_StopContinuesAfterOneRuntimeFails() {
      global Yunit
      workspaceRuntime := SyntheticWorkspaceRuntimeTestDouble()
      overviewRuntime := SyntheticWorkspaceFailingOverviewTestDouble()
      service := SyntheticWorkspaceService(0, workspaceRuntime, overviewRuntime)
      service.Start()
      stopError := 0
      try service.Stop()
      catch Error as caughtError
         stopError := caughtError
      Yunit.assert(IsObject(stopError) && !service.IsRunning(), "failed cleanup should be reported after marking the service stopped")
      Yunit.assert(overviewRuntime.StopCount = 1 && workspaceRuntime.StopCount = 1, "one cleanup failure should not skip the other runtime")
   }

   T09_PluginStartsDelegatesAndStopsItsService() {
      global Yunit
      workspaceRuntime := SyntheticWorkspaceRuntimeTestDouble()
      service := SyntheticWorkspaceService(0, workspaceRuntime)
      plugin := SyntheticWorkspaces(Map(), service)
      plugin._init()
      expectedWorkspaceId := service.Model.GetWorkspaceIdForSlot("nw")
      result := plugin.SwitchSyntheticWorkspace("nw")
      plugin._shutdown()
      plugin._shutdown()
      Yunit.assert(result = expectedWorkspaceId && workspaceRuntime.LastWorkspaceId = expectedWorkspaceId, "plugin action should delegate to its service")
      Yunit.assert(workspaceRuntime.StartCount = 1 && workspaceRuntime.StopCount = 1, "plugin lifecycle should start and stop its service once")
   }

   T10_PortableServiceHasNoNativeWindowCalls() {
      global Yunit
      serviceSource := ReadRepoFile("plugins\SyntheticWorkspaces\WorkspaceService.ahk")
      forbiddenCallFound := RegExMatch(serviceSource, "i)\b(?:WinGet\w*|WinMove|DllCall|GetKeyState|A_ThisHotkey)\b")
      Yunit.assert(!forbiddenCallFound, "portable service should not contain native window or input calls")
   }

   T11_StateLoadWarningUsesInheritedLoggerWithoutADialog() {
      global Yunit
      service := SyntheticWorkspaceService(0, SyntheticWorkspaceRuntimeTestDouble())
      plugin := SyntheticWorkspaces(Map(), service)
      plugin._stateLoadWarning := true
      try {
         plugin._init()
         Yunit.assert(plugin.DebugLines.Length = 1 && plugin.DebugLines[1]["level"] = 1, "a failed state load must use the inherited warning level and logger")
         Yunit.assert(InStr(plugin.DebugLines[1]["message"], "automatic saves are blocked"), "the warning must explain the safe write block without opening a dialog")
         Yunit.assert(service.IsRunning(), "a saved-state error must not block the valid in-memory service")
      } finally plugin._shutdown()
   }

   T12_OverviewNavigationActionDelegatesThroughTheService() {
      global Yunit
      overview := SyntheticWorkspaceOverviewTestDouble()
      service := SyntheticWorkspaceService(0, SyntheticWorkspaceRuntimeTestDouble(), overview)
      plugin := SyntheticWorkspaces(Map(), service)
      try {
         plugin._init()
         Yunit.assert(!plugin.NavigateSyntheticWorkspaceOverview("confirm"), "overview navigation must not act while closed")
         plugin._setOverviewInputOpen(true)
         Yunit.assert(plugin.NavigateSyntheticWorkspaceOverview("confirm") && overview.LastAction = "confirm", "the public navigation action must delegate through the portable service")
         plugin._inputStalledAt := A_TickCount
         Yunit.assert(!plugin.ToggleSyntheticWorkspaceOverview() && overview.LastAction = "confirm", "a key from the time when Haribol was stopped must not toggle the overview")
         plugin._inputStalledAt := A_TickCount - 5000
         plugin.ToggleSyntheticWorkspaceOverview()
         Yunit.assert(overview.LastAction != "confirm", "later the key works again")
      } finally plugin._shutdown()
   }

   T13_PluginReportsStartupStagesOnlyUntilItsServiceStarts() {
      app := SyntheticWorkspaceStartupAppTestDouble()
      service := SyntheticWorkspaceService(0, SyntheticWorkspaceRuntimeTestDouble())
      plugin := SyntheticWorkspaces(app, service)
      try {
         plugin._init()
         stageCount := app.Stages.Length
         Yunit.assert(stageCount >= 2 && app.Stages[1]["pluginId"] = "SyntheticWorkspaces", "the optional app API must receive safe plugin startup stages")
         plugin._reportStartupStage("A later operation")
         Yunit.assert(app.Stages.Length = stageCount, "later operations must not restart the startup status")
      } finally plugin._shutdown()
   }

   T14_ServiceReportsRuntimeOrderWithoutStartingNativeServices() {
      stages := []
      service := SyntheticWorkspaceService(0, SyntheticWorkspaceRuntimeTestDouble(), SyntheticWorkspaceOverviewTestDouble())
      service.StartupProgress := (stage) => stages.Push(stage)
      try {
         service.Start()
         Yunit.assert(stages.Length = 3 && InStr(stages[1], "workspace runtime") && InStr(stages[2], "overview runtime") && InStr(stages[3], "ready"), "service phases must identify which runtime is starting")
      } finally service.Stop()
   }

   T15_FailedProgressCallbacksDoNotStopThePluginOrService() {
      app := SyntheticWorkspaceStartupAppTestDouble()
      app.FailReports := true
      service := SyntheticWorkspaceService(0, SyntheticWorkspaceRuntimeTestDouble(), SyntheticWorkspaceOverviewTestDouble())
      service.StartupProgress := (stage) => Integer("invalid stage")
      plugin := SyntheticWorkspaces(app, service)
      try {
         Yunit.assert(plugin._init() && service.IsRunning(), "diagnostic callback errors must not stop plugin or service startup")
      } finally plugin._shutdown()
   }

   T15a_ABrokenOverviewProcessStartsAgainButNotForever() {
      plugin := SyntheticWorkspaces(Map(), SyntheticWorkspaceService(0, SyntheticWorkspaceRuntimeTestDouble(), SyntheticWorkspaceOverviewTestDouble()))
      try {
         plugin._init()
         stop := () => (IsObject(plugin._overviewProcessRestartTimer) ? SetTimer(plugin._overviewProcessRestartTimer, 0) : 0)
         loop 3 {
            plugin._overviewProcess := {Ready: true, Close: (*) => true}
            plugin._dropOverviewProcess("test")
            Yunit.assert(IsObject(plugin._overviewProcessRestartTimer) && plugin._overviewProcessRestarts.Length = A_Index)
            stop()
            plugin._overviewProcessRestartTimer := 0
         }
         plugin._overviewProcess := {Ready: true, Close: (*) => true}
         plugin._dropOverviewProcess("test")
         Yunit.assert(!plugin._overviewProcessRestartTimer, "three restarts in ten minutes at most")
         plugin._overviewProcessRestarts := []
         plugin._overviewProcess := {Ready: false, Close: (*) => true}
         plugin._dropOverviewProcess("The overview process did not start in time")
         plugin._overviewProcess := {Ready: true, Close: (*) => true}
         plugin._dropOverviewProcess("Haribol is closing")
         Yunit.assert(!plugin._overviewProcessRestarts.Length, "a process that never started, and a normal exit, need no restart")
      } finally plugin._shutdown()
   }

   T16_StopDuringRuntimeStartupCleansUpAndCancelsPublication() {
      workspaceRuntime := SyntheticWorkspaceCancellingRuntimeTestDouble()
      overviewRuntime := SyntheticWorkspaceOverviewTestDouble()
      service := SyntheticWorkspaceService(0, workspaceRuntime, overviewRuntime)
      workspaceRuntime.OnStart := () => service.Stop()
      cancelled := false
      try service.Start()
      catch Error as startError
         cancelled := InStr(startError.Message, "cancelled")
      Yunit.assert(cancelled && !service.IsRunning() && !service._starting, "a stopped startup must not publish a running service")
      Yunit.assert(!workspaceRuntime.Running && workspaceRuntime.StopCount >= 1 && !overviewRuntime.StartCount, "partial runtime resources must be stopped and the overview must not start")
      stoppedCount := workspaceRuntime.StopCount
      Yunit.assert(!service.Stop() && workspaceRuntime.StopCount = stoppedCount, "cleanup after a cancelled startup must remain idempotent")
   }

   T17_OverviewStartFailureStillStopsTheStartedWorkspaceRuntime() {
      workspaceRuntime := SyntheticWorkspaceRuntimeTestDouble()
      overviewRuntime := SyntheticWorkspaceFailingStartOverviewTestDouble()
      service := SyntheticWorkspaceService(0, workspaceRuntime, overviewRuntime)
      failed := false
      try service.Start()
      catch Error as startError
         failed := InStr(startError.Message, "overview start failed")
      Yunit.assert(failed && !service.IsRunning() && !service._starting, "failed overview startup must clear both service lifecycle flags")
      Yunit.assert(workspaceRuntime.StartCount = 1 && workspaceRuntime.StopCount = 1, "overview failure must retain workspace rollback cleanup")
      Yunit.assert(!service.Stop() && workspaceRuntime.StopCount = 1, "later stop must not repeat completed cleanup")
   }

   T18_RuntimeStatusLogsTheOriginalFailureOnceWithoutExposingIt() {
      runtime := SyntheticWorkspaceDiagnosticRuntimeTestDouble()
      service := SyntheticWorkspaceService(0, runtime)
      plugin := SyntheticWorkspaces(Map(), service)
      try {
         plugin._init()
         runtime.LastSwitchError := "attempt=2 phase=verify property=geometry Test original failure"
         runtime.SwitchingEnabled := false
         firstStatus := plugin.GetSettingsRuntimeStatus()
         plugin.GetSettingsRuntimeStatus()
         Yunit.assert(firstStatus["failed"] && !firstStatus["switchingEnabled"])
         Yunit.assert(plugin.DebugLines.Length = 1 && plugin.DebugLines[1]["level"] = 0)
         Yunit.assert(InStr(plugin.DebugLines[1]["message"], runtime.LastSwitchError) && plugin.DebugLines[1]["metadata"]["source"] = "SyntheticWorkspaces")
         Yunit.assert(!InStr(jsongo.Stringify(firstStatus), "Test original failure"), "settings status must not include the technical runtime failure")
         runtime.LastSwitchError := ""
         plugin.GetSettingsRuntimeStatus()
         runtime.LastSwitchError := "attempt=2 phase=verify property=geometry Test original failure"
         plugin.GetSettingsRuntimeStatus()
         Yunit.assert(plugin.DebugLines.Length = 2, "the same failure may be logged again after recovery")
         source := ReadRepoFile("plugins\SyntheticWorkspaces.ahk")
         AssertSourceContains(source, "workspaceRuntime.OnFailure := this._reportRuntimeFailure.Bind(this)", "background failures must reach the plugin log without a settings read")
      } finally plugin._shutdown()
   }

   T19_RuntimeLoggingFailureDoesNotChangeTheRuntimeStatus() {
      runtime := SyntheticWorkspaceDiagnosticRuntimeTestDouble()
      service := SyntheticWorkspaceService(0, runtime)
      plugin := SyntheticWorkspaceFailingLogPlugin(Map(), service)
      try {
         plugin._init()
         runtime.LastSwitchError := "Test original failure"
         runtime.SwitchingEnabled := false
         status := plugin.GetSettingsRuntimeStatus()
         Yunit.assert(status["failed"] && !status["switchingEnabled"] && service.IsRunning())
      } finally plugin._shutdown()
   }

   T20_OverviewOpeningReportsElapsedTimeWithoutNativeWindows() {
      service := SyntheticWorkspaceService(0, SyntheticWorkspaceRuntimeTestDouble(), SyntheticWorkspaceOverviewTestDouble())
      plugin := SyntheticWorkspaces(Map(), service)
      try {
         plugin._init()
         Yunit.assert(plugin.ShowSyntheticWorkspaceOverview() = "show")
         Yunit.assert(plugin.DebugLines.Length = 1 && plugin.DebugLines[1]["level"] = 4)
         Yunit.assert(RegExMatch(plugin.DebugLines[1]["message"], "^Overview open took \d+ ms$"))
      } finally plugin._shutdown()
   }

   T21_FileJournalKeepsLifecycleWithoutAnyOverview() {
      service := SyntheticWorkspaceService(0, SyntheticWorkspaceRuntimeTestDouble())
      plugin := SyntheticWorkspaces(Map(), service)
      directory := A_Temp "\Haribol-PluginLog-" ProcessExist() "-" A_TickCount "-" Random(1, 0x7FFFFFFF)
      writer := WindowsSyntheticWorkspaceDiagnosticsFileBackend(directory)
      plugin._attachDiagnosticsLog(writer)
      try {
         plugin._init()
         plugin._diagnostics.Write("command.start", Map("requestId", "headless-command"))
      } finally plugin._shutdown()
      content := FileRead(writer.Path, "UTF-8")
      Yunit.assert(InStr(content, "session.start") && InStr(content, "headless-command") && InStr(content, "session.end"), "plugin shutdown must flush lifecycle and commands without a WebView")
      Yunit.assert(!writer.PendingCount && writer._closed && !writer._scheduled, "shutdown must close the file timer and empty its queue")
   }

   T22_FailedConstructionStillCreatesASeparateSafeFile() {
      directory := A_Temp "\Haribol-FailedPluginLog-" ProcessExist() "-" A_TickCount "-" Random(1, 0x7FFFFFFF)
      app := SyntheticWorkspaceFileLogAppDouble(directory "\config.ini")
      failed := false
      try SyntheticWorkspaceConstructionFailurePlugin(app)
      catch Error
         failed := true
      files := []
      loop files directory "\logs\*.jsonl"
         files.Push(A_LoopFileFullPath)
      Yunit.assert(failed && files.Length = 1, "a construction failure must flush its own run log")
      content := FileRead(files[1], "UTF-8")
      Yunit.assert(InStr(content, "startup.failure") && InStr(content, "session.start") && !InStr(content, "Private"), "the failed-start log must retain the safe error and session boundary")
      Yunit.assert(RegExMatch(content, '"where":"SyntheticWorkspacesPluginTests\.ahk:\d+ ') && !InStr(content, "C:\\"), "the failed-start log must say where it failed, without folders")
   }

   T23_SettingsStatusReportsAWorkspaceTransactionOrOverviewScopeAsBusy() {
      runtime := SyntheticWorkspaceDiagnosticRuntimeTestDouble()
      service := SyntheticWorkspaceService(0, runtime)
      plugin := SyntheticWorkspaces(Map(), service)
      try {
         plugin._init()
         Yunit.assert(!plugin.GetSettingsRuntimeStatus()["overviewBusy"])
         runtime.Busy := true
         status := plugin.GetSettingsRuntimeStatus()
         Yunit.assert(status["overviewBusy"] && status["switchingEnabled"])
         runtime.Busy := false
         runtime.BackgroundWorkPaused := true
         Yunit.assert(plugin.GetSettingsRuntimeStatus()["overviewBusy"])
         runtime.BackgroundWorkPaused := false
         Yunit.assert(!plugin.GetSettingsRuntimeStatus()["overviewBusy"])
      } finally plugin._shutdown()
   }

   T24_UserExitAppliesTheDraftAndRecoveryDoesNot() {
      runtime := SyntheticWorkspaceRuntimeTestDouble()
      overview := SyntheticWorkspaceDraftOverviewTestDouble()
      service := SyntheticWorkspaceService(0, runtime, overview)
      service.Start()
      try {
         Yunit.assert(service.HideSyntheticWorkspaceOverview() && overview.LastAction = "apply-current" && runtime.LastAction = "")
         overview.Open := true
         Yunit.assert(service.SwitchSyntheticWorkspace("e") && overview.LastAction = "apply-workspace-3" && runtime.LastAction = "")
         Yunit.assert(service.SwitchSyntheticWorkspace("n") = "workspace-1" && runtime.LastAction = "switch")
         overview.Open := true
         Yunit.assert(service.RestoreAllSyntheticWorkspaceWindows() && overview.LastAction = "hide" && runtime.LastAction = "restore")
      } finally service.Stop()
   }
}

class SyntheticWorkspaceFileLogAppDouble {
   __New(configPath) => this.Path := configPath
   GetConfigFilePath() => this.Path
}

class SyntheticWorkspaceConstructionFailurePlugin extends SyntheticWorkspaces {
   _createWorkspaceService() {
      throw Error("Test constructor failure C:\Private\workspace.txt")
   }
}
