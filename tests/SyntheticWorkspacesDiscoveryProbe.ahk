#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)

syntheticWorkspaceDiscoveryStage := "Preparing read-only discovery"
WriteSyntheticWorkspaceDiscoveryStage(syntheticWorkspaceDiscoveryStage)
discoveryBackend := 0
try {
  discoveryMonitorBackend := WindowsSyntheticWorkspaceMonitorBackend()
  discoveryBackend := WindowsSyntheticWorkspaceWindowBackend(0, 0, 0, 0, discoveryMonitorBackend, WriteSyntheticWorkspaceDiscoveryStage)
  discoveryStarted := A_TickCount
  discoveredSnapshots := discoveryBackend.ReadTopLevelWindowSnapshots()
  WriteSyntheticWorkspaceDiscoveryStage("Read-only discovery returned " discoveredSnapshots.Length " windows in " (A_TickCount - discoveryStarted) " ms")
  WriteSyntheticWorkspaceDiscoveryStage("Closing cached app icons")
  discoveryBackend.Close()
  FileAppend("PASS: Read-only startup discovery completed`n", "*", "UTF-8")
  ExitApp(0)
} catch Error as discoveryError {
  FileAppend("FAIL: Read-only discovery stopped with " Type(discoveryError) " at " syntheticWorkspaceDiscoveryStage "`n", "*", "UTF-8")
  ExitApp(1)
}

WriteSyntheticWorkspaceDiscoveryStage(stage) {
  global syntheticWorkspaceDiscoveryStage
  syntheticWorkspaceDiscoveryStage := stage
  FileAppend("STAGE: " stage "`n", "*", "UTF-8")
}
