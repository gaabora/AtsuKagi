#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewProcessPipe.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewProcessProxy.ahk

; Desktop smoke: CHANGES THE SCREEN. It shows the sample overview of the separate process and its fade and zoom cover for about a second each. Run it only with the user's OK, with --desktop.
if (!A_Args.Length || A_Args[1] != "--desktop")
  ExitApp(2)
Check(condition, description) {
  FileAppend((condition ? "PASS: " : "FAIL: ") description "`n", "*")
  return condition
}

PumpFor(proxy, condition, timeout) {
  startedAt := A_TickCount
  while (A_TickCount - startedAt < timeout) {
    proxy.Pump()
    if (condition.Call())
      return true
    Sleep(15)
  }
  return false
}

guid := Buffer(16), guidText := Buffer(78)
DllCall("ole32\CoCreateGuid", "Ptr", guid)
DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", guidText, "Int", 39)
pipeName := "HaribolOverview" Trim(StrGet(guidText), "{}")
pipe := WindowsSyntheticOverviewProcessPipe(pipeName, true)
workerPid := 0
proxy := 0
try {
  Run('"' A_AhkPath '" /ErrorStdOut=UTF-8 "..\plugins\SyntheticWorkspaces\Windows\OverviewProcessWorker.ahk" "' pipeName '" ' ProcessExist() ' view', A_ScriptDir, "Hide", &workerPid)
  pipe.ExpectedPid := workerPid
  proxy := WindowsSyntheticOverviewProcessProxy(pipe, workerPid)
  PumpFor(proxy, () => proxy.Ready, 8000)
  state := Map("modelRevision", 1, "commandRevision", 1, "overviewSessionId", 1, "isOpen", true, "switchingEnabled", true, "activeWorkspaceId", "workspace-1", "activeWindowRuntimeId", "", "workspaces", [])
  for idx, slot in ["n", "ne", "e", "se", "s", "sw", "w", "nw"]
    state["workspaces"].Push(Map("id", "workspace-" idx, "slot", slot, "label", "Check " idx, "color", idx = 3 ? "#7A3A3A" : "#31576A", "isActive", idx = 1, "windows", [], "windowCount", 0))
  engine := (name, request, monitor := 0) => Map("ok", true, "requestId", request.Get("requestId", ""), "modelRevision", 1)
  for mode in ["fade", "zoom"] {
    proxy.DesktopTransitionMode := mode
    proxy.FadeToBlackMs := 150
    proxy.RevealDesktopMs := 150
    proxy.Open(engine, state, false, false)
    focused := PumpFor(proxy, () => proxy.IsForeground(), 4000)
    Check(focused, mode ": the process overview took the foreground (AllowSetForegroundWindow)")
    Sleep(400)
    startedAt := A_TickCount
    covered := proxy.BeginDesktopTransition("workspace-3")
    coverMs := A_TickCount - startedAt
    Check(covered, mode ": the worker covered the desktop in " coverMs " ms " proxy.LastError)
    anchor := proxy.GetTransitionAnchor()
    DllCall("GetWindowThreadProcessId", "Ptr", Max(anchor, 0), "UInt*", &anchorPid := 0)
    Check(anchor > 0 && anchorPid = workerPid && (WinGetExStyle("ahk_id " anchor) & 8), mode ": Haribol sees a topmost cover window of the worker as the anchor")
    coverHwnds := []
    if (IsObject(proxy._transition)) {
      for window in proxy._transition.Windows
        coverHwnds.Push(window.Hwnd)
    }
    Sleep(300)
    Check(proxy.FinishDesktopTransition(true), mode ": finish asks the worker to reveal")
    proxy.Hide(true)
    PumpFor(proxy, () => false, 700)
    visible := 0
    for coverHwnd in coverHwnds
      visible += DllCall("IsWindow", "Ptr", coverHwnd) && DllCall("IsWindowVisible", "Ptr", coverHwnd)
    Check(coverHwnds.Length && !visible && proxy.GetTransitionAnchor() = 0, mode ": the cover is gone after the reveal (" coverHwnds.Length " cover windows)")
    Check(!DllCall("IsWindowVisible", "Ptr", proxy.GetHostHwnd()) || !proxy.GetHostHwnd(), mode ": the overview is hidden")
  }
} catch Error as checkError {
  FileAppend("FAIL: " checkError.Message " at " checkError.Line "`n", "*")
} finally {
  if (IsObject(proxy))
    try proxy.Close()
  if (workerPid) {
    ProcessWaitClose(workerPid, 3)
    if (ProcessExist(workerPid))
      ProcessClose(workerPid)
  }
  FileAppend("DONE worker-left=" (workerPid && ProcessExist(workerPid) ? 1 : 0) "`n", "*")
}
ExitApp()
