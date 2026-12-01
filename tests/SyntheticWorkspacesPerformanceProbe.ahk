#Requires AutoHotkey v2.0
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceService.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspacePersistence.ahk
#Include ..\plugins\SyntheticWorkspaces\OverviewRuntime.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)
if (A_Args.Length > 1 && A_Args[2] = "--logical")
  RunSyntheticWorkspaceLogicalProbe()

class SyntheticWorkspaceTimedReadBackend extends WindowsSyntheticWorkspaceWindowBackend {
  __New() {
    super.__New()
    DllCall("Kernel32\QueryPerformanceFrequency", "Int64*", &frequency := 0)
    this.Frequency := frequency
    this.ResetMeasurements()
  }

  ResetMeasurements() {
    this.Ticks := Map("snapshot", 0, "identity", 0, "access", 0, "icon", 0)
    this.Calls := Map("identity", 0, "access", 0, "icon", 0)
  }

  Now() {
    DllCall("Kernel32\QueryPerformanceCounter", "Int64*", &counter := 0)
    return counter
  }

  Milliseconds(ticks) {
    return Round(ticks * 1000 / this.Frequency, 2)
  }

  _readWindowSnapshot(windowHwnd, stackIndex) {
    startedAt := this.Now()
    try return super._readWindowSnapshot(windowHwnd, stackIndex)
    finally this.Ticks["snapshot"] += this.Now() - startedAt
  }

  _readAppUserModelId(windowHwnd) {
    this.Calls["identity"] += 1
    startedAt := this.Now()
    try return super._readAppUserModelId(windowHwnd)
    finally this.Ticks["identity"] += this.Now() - startedAt
  }

  _readProcessAccess(processId) {
    this.Calls["access"] += 1
    startedAt := this.Now()
    try return super._readProcessAccess(processId)
    finally this.Ticks["access"] += this.Now() - startedAt
  }

  _readCachedIcon(executablePath) {
    this.Calls["icon"] += 1
    startedAt := this.Now()
    try return super._readCachedIcon(executablePath)
    finally this.Ticks["icon"] += this.Now() - startedAt
  }
}

class SyntheticWorkspaceLogicalProbeBackend {
  __New(text) {
    this.Text := text
    this.WriteCount := 0
    this.ApplyCount := 0
  }
  ReadText() => this.Text
  WriteAtomic(text) {
    this.Text := text
    this.WriteCount += 1
  }
  Schedule(callback, delayMs) => true
  CancelScheduled() => true
  Reopen() => true
  Close() => true
  Start(eventCallback:=0, reconciliationCallback:=0) => true
  Stop() => true
  SetReconciliationPaused(paused) => true
  RequestReconciliation() => true
  ApplyPlan(plan) {
    this.ApplyCount += 1
    return Map("success", true, "unsafeStack", false, "reason", "")
  }
  VerifyPlan(plan) => true
  VerifyStackPlan(plan) => true
  RollbackPlan(plan) => true
  EmergencyRestore(records) => true
  CompleteTransaction(transactionId) => true
  GetForegroundHwnd() => 0
  IsInternalWindow(windowHwnd) => false
  ScheduleDiagnostics(callback, delayMs) => true
  CancelDiagnostics() => true
  SendDiagnostics(snapshot) => true
  ScheduleActivity(callback, delayMs) => true
  CancelActivity() => true
  SendActivity(activity) => true
}

RunSyntheticWorkspaceLogicalProbe() {
  logicalStage := "prepare"
  logicalService := 0
  logicalBackend := 0
  try {
    logicalBackend := SyntheticWorkspaceTimedReadBackend()
    savedStatePath := A_ScriptDir "\..\synthetic-workspaces.json"
    memoryBackend := SyntheticWorkspaceLogicalProbeBackend(FileExist(savedStatePath) ? FileRead(savedStatePath, "UTF-8") : 0)
    stateStore := SyntheticWorkspaceStateStore(memoryBackend)
    if (!stateStore.Load())
      throw Error("Saved state could not be loaded")
    model := SyntheticWorkspaceStateSchema.ToModel(stateStore.Current)
    journal := SyntheticWorkspaceDiagnostics(() => DllCall("Kernel32\GetTickCount64", "UInt64"))
    monitors := WindowsSyntheticWorkspaceMonitorBackend()
    runtime := SyntheticWorkspaceRuntime(model, logicalBackend, 0, memoryBackend, memoryBackend, monitors, SyntheticWorkspacePersistence(stateStore), journal)
    overview := SyntheticWorkspaceOverviewRuntime(runtime, memoryBackend)
    logicalService := SyntheticWorkspaceService(model, runtime, overview)
    logicalStage := "startup"
    startedAt := logicalBackend.Now()
    logicalService.Start()
    FileAppend("LOGICAL: startupMs=" logicalBackend.Milliseconds(logicalBackend.Now() - startedAt) " windows=" runtime.Cache.Count() " profiles=" stateStore.Current["windowProfiles"].Length "`n", "*", "UTF-8")
    selectedRecord := 0
    for record in runtime.Cache.GetAll() {
      if (record.Classification = "managed" && record.WorkspaceId != "" && record.State.Observed.Get("visible", false)) {
        selectedRecord := record
        break
      }
    }
    if (!IsObject(selectedRecord))
      throw Error("No window is available for a simulated move")
    for workspaceId in model.GetWorkspaceIds() {
      if (workspaceId != selectedRecord.WorkspaceId) {
        logicalStage := "simulated-move"
        startedAt := logicalBackend.Now()
        if (!runtime.MoveWindowToWorkspace(workspaceId, selectedRecord.Hwnd, true, selectedRecord.RuntimeRecordId))
          throw Error("The simulated move did not complete")
        movedRecord := runtime.Cache.GetByRuntimeId(selectedRecord.RuntimeRecordId)
        if (!IsObject(movedRecord) || movedRecord.WorkspaceId != workspaceId)
          throw Error("The simulated move did not change the in-memory assignment")
        FileAppend("LOGICAL: simulatedMoveMs=" logicalBackend.Milliseconds(logicalBackend.Now() - startedAt) "`n", "*", "UTF-8")
        break
      }
    }
    logicalStage := "projection-without-icons"
    startedAt := logicalBackend.Now()
    overview.GetState(true)
    FileAppend("LOGICAL: projectionWithoutIconsMs=" logicalBackend.Milliseconds(logicalBackend.Now() - startedAt) "`n", "*", "UTF-8")
    for entry in journal.GetSnapshot()["entries"]
      FileAppend("PHASE: " entry["stage"] " elapsedMs=" entry["elapsedMs"] "`n", "*", "UTF-8")
    logicalStage := "cleanup"
    logicalService.Stop()
    FileAppend("PASS: Read-only logical performance probe; memoryWrites=" memoryBackend.WriteCount " simulatedPlans=" memoryBackend.ApplyCount "`n", "*", "UTF-8")
    ExitApp(0)
  } catch Error as logicalError {
    if (IsObject(logicalService))
      try logicalService.Stop()
    if (IsObject(logicalBackend))
      try logicalBackend.Close()
    FileAppend("FAIL: Read-only logical performance probe; stage=" logicalStage " errorType=" Type(logicalError) "`n", "*", "UTF-8")
    ExitApp(1)
  }
}

performanceBackend := 0
performanceStage := "prepare"
try {
  performanceBackend := SyntheticWorkspaceTimedReadBackend()
  performanceWarmTimes := []
  loop 4 {
    performanceStage := A_Index = 1 ? "cold" : "warm-" (A_Index - 1)
    performanceBackend.ResetMeasurements()
    performanceStarted := performanceBackend.Now()
    performanceSnapshots := performanceBackend.ReadTopLevelWindowSnapshots()
    performanceElapsed := performanceBackend.Milliseconds(performanceBackend.Now() - performanceStarted)
    performanceClasses := Map("managed", 0, "owned-dialog", 0, "global", 0, "shell", 0, "ignored", 0, "unsupported", 0)
    for performanceSnapshot in performanceSnapshots
      performanceClasses[performanceSnapshot["classification"]] += 1
    performanceLine := "SCAN: " performanceStage " windows=" performanceSnapshots.Length " totalMs=" performanceElapsed
    for performanceName in ["snapshot", "identity", "access", "icon"] {
      performanceLine .= " " performanceName "Ms=" performanceBackend.Milliseconds(performanceBackend.Ticks[performanceName])
      if (performanceBackend.Calls.Has(performanceName))
        performanceLine .= " " performanceName "Calls=" performanceBackend.Calls[performanceName]
    }
    for performanceClass in ["managed", "owned-dialog", "global", "shell", "ignored", "unsupported"]
      performanceLine .= " " performanceClass "=" performanceClasses[performanceClass]
    FileAppend(performanceLine "`n", "*", "UTF-8")
    if (A_Index > 1)
      performanceWarmTimes.Push(performanceElapsed)
  }
  performanceMedian := performanceWarmTimes[1] + performanceWarmTimes[2] + performanceWarmTimes[3] - Min(performanceWarmTimes*) - Max(performanceWarmTimes*)
  performanceStage := "cleanup"
  performanceBackend.Close()
  FileAppend("PASS: Read-only native performance probe; warmMedianMs=" Round(performanceMedian, 2) "`n", "*", "UTF-8")
  ExitApp(0)
} catch Error as performanceError {
  if (IsObject(performanceBackend))
    try performanceBackend.Close()
  FileAppend("FAIL: Read-only native performance probe; stage=" performanceStage " errorType=" Type(performanceError) "`n", "*", "UTF-8")
  ExitApp(1)
}
