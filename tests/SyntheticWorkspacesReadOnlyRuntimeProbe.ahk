#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspaceService.ahk
#Include ..\plugins\SyntheticWorkspaces\WorkspacePersistence.ahk
#Include ..\plugins\SyntheticWorkspaces\OverviewRuntime.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)

class SyntheticReadOnlyProbeMemoryBackend {
  __New(text) {
    this.Text := text
    this.WriteCount := 0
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
}

class SyntheticReadOnlyProbePlacement {
  __New() {
    this.ApplyCount := 0
  }
  Start() => true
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
  Close() => true
}

class SyntheticReadOnlyProbeEvents {
  Start(eventCallback, reconciliationCallback) => true
  Stop() => true
  SetReconciliationPaused(paused) => true
  RequestReconciliation() => true
}

class SyntheticReadOnlyProbeOverviewHost {
  Close() => true
}

readOnlyRuntimeProbeStage := "Reading saved state into memory"
WriteSyntheticReadOnlyRuntimeStage(readOnlyRuntimeProbeStage)
readOnlyRuntimeProbeBackend := 0
readOnlyRuntimeProbeStore := 0
readOnlyRuntimeProbeService := 0
try {
  readOnlyStatePath := A_ScriptDir "\..\synthetic-workspaces.json"
  readOnlyStateText := FileExist(readOnlyStatePath) ? FileRead(readOnlyStatePath, "UTF-8") : 0
  readOnlyMemoryBackend := SyntheticReadOnlyProbeMemoryBackend(readOnlyStateText)
  readOnlyRuntimeProbeStore := SyntheticWorkspaceStateStore(readOnlyMemoryBackend)
  if (!readOnlyRuntimeProbeStore.Load())
    throw Error(readOnlyRuntimeProbeStore.LastError)
  WriteSyntheticReadOnlyRuntimeStage("Creating logical runtime services")
  readOnlyModel := SyntheticWorkspaceStateSchema.ToModel(readOnlyRuntimeProbeStore.Current)
  readOnlyPersistence := SyntheticWorkspacePersistence(readOnlyRuntimeProbeStore)
  readOnlyMonitors := WindowsSyntheticWorkspaceMonitorBackend()
  readOnlyRuntimeProbeBackend := WindowsSyntheticWorkspaceWindowBackend(0, 0, 0, 0, readOnlyMonitors, WriteSyntheticReadOnlyRuntimeStage)
  readOnlyPlacement := SyntheticReadOnlyProbePlacement()
  readOnlyRuntime := SyntheticWorkspaceRuntime(readOnlyModel, readOnlyRuntimeProbeBackend, 0, SyntheticReadOnlyProbeEvents(), readOnlyPlacement, readOnlyMonitors, readOnlyPersistence)
  readOnlyRuntime.StartupProgress := WriteSyntheticReadOnlyRuntimeStage
  readOnlyOverview := SyntheticWorkspaceOverviewRuntime(readOnlyRuntime, SyntheticReadOnlyProbeOverviewHost())
  readOnlyRuntimeProbeService := SyntheticWorkspaceService(readOnlyModel, readOnlyRuntime, readOnlyOverview)
  readOnlyRuntimeProbeService.StartupProgress := WriteSyntheticReadOnlyRuntimeStage
  WriteSyntheticReadOnlyRuntimeStage("Starting logical services with read-only native discovery")
  readOnlyRuntimeProbeService.Start()
  WriteSyntheticReadOnlyRuntimeStage("Logical startup returned: " readOnlyRuntime.Cache.Count() " windows; " readOnlyRuntimeProbeStore.Current["windowProfiles"].Length " profiles")
  WriteSyntheticReadOnlyRuntimeStage("Stopping logical services; saved changes stay in memory")
  readOnlyRuntimeProbeService.Stop()
  FileAppend("PASS: Read-only logical runtime startup completed; memory writes=" readOnlyMemoryBackend.WriteCount "; simulated plans=" readOnlyPlacement.ApplyCount "`n", "*", "UTF-8")
  ExitApp(0)
} catch Error as readOnlyProbeError {
  FileAppend("FAIL: " Type(readOnlyProbeError) ": " readOnlyProbeError.Message "`nFile: " readOnlyProbeError.File "`nLine: " readOnlyProbeError.Line "`nStack:`n" readOnlyProbeError.Stack "`nLast stage: " readOnlyRuntimeProbeStage "`n", "*", "UTF-8")
  ExitApp(1)
}

WriteSyntheticReadOnlyRuntimeStage(stage) {
  global readOnlyRuntimeProbeStage
  readOnlyRuntimeProbeStage := stage
  FileAppend("STAGE: " stage "`n", "*", "UTF-8")
}
