#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)
backend := WindowsSyntheticWorkspaceWindowBackend()
try {
  snapshots := backend.ReadTopLevelWindowSnapshots()
  processIds := Map()
  rows := Map()
  for idx, snapshot in snapshots {
    rows[snapshot["hwnd"]] := idx
    if (StrLower(snapshot.Get("executableName", "")) = "telegram.exe")
      processIds[snapshot["pid"]] := true
  }
  for idx, snapshot in snapshots {
    if (!processIds.Has(snapshot["pid"]))
      continue
    frame := snapshot.Get("geometry", Map())
    style := 0
    try style := WinGetExStyle("ahk_id " snapshot["hwnd"])
    FileAppend("ROW " idx " class=" snapshot["windowClass"] " role=" snapshot["classification"] " visible=" snapshot["visible"]
      " ownerRow=" rows.Get(snapshot["ownerHwnd"], 0) " rootRow=" rows.Get(snapshot["rootOwnerHwnd"], 0) " style=" Format("0x{:X}", style)
      " frame=" frame.Get("left", 0) "," frame.Get("top", 0) "," frame.Get("width", 0) "," frame.Get("height", 0) "`n", "*")
  }
  FileAppend("PASS: Read-only window group probe complete`n", "*")
} finally backend.Close()
ExitApp()
