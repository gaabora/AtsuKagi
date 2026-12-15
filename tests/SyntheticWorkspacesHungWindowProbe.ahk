#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
; Desktop probe for the queued move of a window that does not respond. Run it only with the user's approval: it shows one small test-owned window for about 20 seconds.
; It does not touch other windows or focus. Run: AutoHotkey64.exe SyntheticWorkspacesHungWindowProbe.ahk --cli
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowEventService.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk

if (A_Args.Length && A_Args[1] = "--child") {
  ProbeChild()
  return
}
ProbeMain()

ProbeChild() {
  probeGui := Gui("-MinimizeBox -MaximizeBox", "Haribol hung window probe")
  probeGui.BackColor := "C04040"
  probeGui.Show("NA x200 y200 w360 h220")
  ; Block the only window thread, so the window stops answering messages.
  SetTimer(() => DllCall("Sleep", "UInt", 14000), -300)
  SetTimer(() => ExitApp(), -30000)
}

ProbeLine(text) => FileAppend(text "`n", "*", "UTF-8")

ProbeRect(windowHwnd) {
  if (!windowHwnd || !DllCall("IsWindow", "Ptr", windowHwnd))
    return "none"
  rect := Buffer(16, 0)
  DllCall("GetWindowRect", "Ptr", windowHwnd, "Ptr", rect)
  return NumGet(rect, 0, "Int") "," NumGet(rect, 4, "Int") " " (NumGet(rect, 8, "Int") - NumGet(rect, 0, "Int")) "x" (NumGet(rect, 12, "Int") - NumGet(rect, 4, "Int"))
}

; GW_HWNDNEXT walks down the z-order. Return the number of visible top-level windows below the window, without the desktop windows.
ProbeIsLowest(windowHwnd) {
  below := 0
  nextHwnd := DllCall("GetWindow", "Ptr", windowHwnd, "UInt", 2, "Ptr")
  while (nextHwnd) {
    if (DllCall("IsWindowVisible", "Ptr", nextHwnd)) {
      windowClass := ""
      try windowClass := WinGetClass(nextHwnd)
      if (windowClass != "Progman" && windowClass != "WorkerW")
        below += 1
    }
    nextHwnd := DllCall("GetWindow", "Ptr", nextHwnd, "UInt", 2, "Ptr")
  }
  return below = 0 ? "yes" : "no (" below " below)"
}

ProbeProcess(windowHwnd) {
  try return WinGetProcessName(windowHwnd)
  catch Error as readError
    return "unreadable(" readError.Message ")"
}

ProbeOwner(windowHwnd) {
  ownerPid := 0
  DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &ownerPid)
  return "pid=" ownerPid " exe=" ProbeProcess(windowHwnd) " integrity=" ProbeIntegrity(ownerPid)
}

; Read the integrity level of a process: 0x2000 medium, 0x3000 high (administrator), 0x4000 system. PROCESS_QUERY_LIMITED_INFORMATION is enough.
ProbeIntegrity(processId) {
  processHandle := DllCall("OpenProcess", "UInt", 0x1000, "Int", false, "UInt", processId, "Ptr")
  if (!processHandle)
    return "unreadable(error " A_LastError ")"
  tokenHandle := 0
  level := "unreadable"
  if (DllCall("advapi32\OpenProcessToken", "Ptr", processHandle, "UInt", 0x0008, "Ptr*", &tokenHandle)) {
    needed := 0
    DllCall("advapi32\GetTokenInformation", "Ptr", tokenHandle, "Int", 25, "Ptr", 0, "UInt", 0, "UInt*", &needed)
    label := Buffer(Max(needed, 64), 0)
    if (DllCall("advapi32\GetTokenInformation", "Ptr", tokenHandle, "Int", 25, "Ptr", label, "UInt", label.Size, "UInt*", &needed)) {
      sid := NumGet(label, 0, "Ptr")
      count := NumGet(DllCall("advapi32\GetSidSubAuthorityCount", "Ptr", sid, "Ptr"), "UChar")
      level := Format("0x{:X}", NumGet(DllCall("advapi32\GetSidSubAuthority", "Ptr", sid, "UInt", count - 1, "Ptr"), "UInt"))
    }
    DllCall("CloseHandle", "Ptr", tokenHandle)
  }
  DllCall("CloseHandle", "Ptr", processHandle)
  return level
}

ProbeGhost(windowHwnd) {
  try return DllCall("user32\GhostWindowFromHungWindow", "Ptr", windowHwnd, "Ptr")
  catch
    return 0
}

ProbeGhostState(ghostHwnd) {
  if (!ghostHwnd || !DllCall("IsWindow", "Ptr", ghostHwnd))
    return "none"
  return "iconic=" DllCall("IsIconic", "Ptr", ghostHwnd) " visible=" DllCall("IsWindowVisible", "Ptr", ghostHwnd) " rect=" ProbeRect(ghostHwnd)
}

ProbeMinimizeGhost(windowHwnd, ghostHwnd, startedAt, foreground) {
  ; SW_SHOWMINNOACTIVE = 7
  asyncOk := DllCall("ShowWindowAsync", "Ptr", ghostHwnd, "Int", 7)
  asyncError := A_LastError
  Sleep(400)
  ProbeLine("ShowWindowAsync ok=" asyncOk " error=" asyncError " ghost " ProbeGhostState(ghostHwnd) " focusSame=" (DllCall("GetForegroundWindow", "Ptr") = foreground ? 1 : 0))
  if (!DllCall("IsIconic", "Ptr", ghostHwnd) && DllCall("IsWindowVisible", "Ptr", ghostHwnd)) {
    ; WM_SYSCOMMAND = 0x112, SC_MINIMIZE = 0xF020
    postOk := DllCall("PostMessage", "Ptr", ghostHwnd, "UInt", 0x112, "Ptr", 0xF020, "Ptr", 0)
    postError := A_LastError
    Sleep(400)
    ProbeLine("PostMessage SC_MINIMIZE ok=" postOk " error=" postError " ghost " ProbeGhostState(ghostHwnd) " focusSame=" (DllCall("GetForegroundWindow", "Ptr") = foreground ? 1 : 0))
  }
  while (DllCall("IsHungAppWindow", "Ptr", windowHwnd) && A_TickCount - startedAt < 40000)
    Sleep(200)
  Sleep(800)
  ProbeLine("awake=" (A_TickCount - startedAt) " ms real iconic=" DllCall("IsIconic", "Ptr", windowHwnd) " visible=" DllCall("IsWindowVisible", "Ptr", windowHwnd) " rect=" ProbeRect(windowHwnd) " ghost=" ProbeGhostState(ghostHwnd))
  ProbeLine("focus unchanged=" (DllCall("GetForegroundWindow", "Ptr") = foreground ? 1 : 0))
  ProbeLine("PROBE DONE")
}

ProbeMain() {
  startedAt := A_TickCount
  foreground := DllCall("GetForegroundWindow", "Ptr")
  Run('"' A_AhkPath '" "' A_ScriptFullPath '" --child',,, &childPid)
  try {
    windowHwnd := WinWait("Haribol hung window probe ahk_pid " childPid,, 5)
    if (!windowHwnd)
      throw Error("The test window did not appear")
    ProbeLine("start real=" ProbeRect(windowHwnd) " focusSame=" (DllCall("GetForegroundWindow", "Ptr") = foreground ? 1 : 0))
    hungAt := 0
    ghostHwnd := 0
    while (A_TickCount - startedAt < 13000) {
      DllCall("PostMessage", "Ptr", windowHwnd, "UInt", 0, "Ptr", 0, "Ptr", 0)
      if (!hungAt && DllCall("IsHungAppWindow", "Ptr", windowHwnd))
        hungAt := A_TickCount - startedAt
      ghostHwnd := ProbeGhost(windowHwnd)
      if (hungAt && ghostHwnd)
        break
      Sleep(100)
    }
    ProbeLine("hung=" (hungAt ? hungAt " ms" : "no") " ghost=" (ghostHwnd ? ProbeRect(ghostHwnd) " class=" WinGetClass(ghostHwnd) " owner " ProbeOwner(ghostHwnd) : "no") " probe integrity=" ProbeIntegrity(DllCall("GetCurrentProcessId")) " focusSame=" (DllCall("GetForegroundWindow", "Ptr") = foreground ? 1 : 0))
    if (!hungAt)
      throw Error("The test window did not become hung")
    ; With --minimize-ghost, try to minimize the system copy without activation, then report what the real window does when it wakes.
    if (A_Args.Length > 1 && A_Args[2] = "--minimize-ghost") {
      ProbeMinimizeGhost(windowHwnd, ghostHwnd, startedAt, foreground)
      return
    }
    backend :=WindowsSyntheticWorkspacePlacementBackend("offscreen")
    moved := Map("left", 700, "top", 320, "width", 360, "height", 220)
    plan := Map("windows", [], "hungWindows", [Map("hwnd", windowHwnd, "geometry", moved, "hide", false, "hideOffscreen", false, "visibleFrame", 0, "applyGeometry", true)])
    callStarted := A_TickCount
    backend._moveHungWindows(plan)
    ProbeLine("move call=" (A_TickCount - callStarted) " ms result=" (plan["hungMoves"].Length ? plan["hungMoves"][1] : "none"))
    Sleep(300)
    ghostHwnd := ProbeGhost(windowHwnd)
    ProbeLine("after move real=" ProbeRect(windowHwnd) " ghost=" ProbeRect(ghostHwnd))
    ; Check a direct, synchronous write to the system copy and its error code.
    directOk := DllCall("SetWindowPos", "Ptr", ghostHwnd, "Ptr", 0, "Int", 720, "Int", 330, "Int", 0, "Int", 0, "UInt", 0x0001 | 0x0004 | 0x0010)
    directError := A_LastError
    Sleep(200)
    ProbeLine("direct ghost write ok=" directOk " error=" directError " ghost=" ProbeRect(ghostHwnd))
    hidden := Map("left", SysGet(76) + SysGet(78) + 200, "top", 320, "width", 360, "height", 220)
    plan := Map("windows", [], "hungWindows", [Map("hwnd", windowHwnd, "geometry", hidden, "hide", true, "hideOffscreen", true, "visibleFrame", moved.Clone(), "applyGeometry", true)])
    callStarted := A_TickCount
    backend._moveHungWindows(plan)
    ProbeLine("hide call=" (A_TickCount - callStarted) " ms result=" (plan["hungMoves"].Length ? plan["hungMoves"][1] : "none"))
    Sleep(300)
    ProbeLine("after hide focusSame=" (DllCall("GetForegroundWindow", "Ptr") = foreground ? 1 : 0) " real=" ProbeRect(windowHwnd) " ghost=" ProbeRect(ghostHwnd) " ghostLowest=" (ghostHwnd && DllCall("IsWindow", "Ptr", ghostHwnd) ? ProbeIsLowest(ghostHwnd) : "n/a"))
    backend._moveHungWindows(plan)
    ProbeLine("repeat queued=" plan["hungMoves"].Length)
    while (DllCall("IsHungAppWindow", "Ptr", windowHwnd) && A_TickCount - startedAt < 40000)
      Sleep(200)
    Sleep(800)
    ProbeLine("awake=" (A_TickCount - startedAt) " ms real=" ProbeRect(windowHwnd) " ghost=" ProbeRect(ghostHwnd) " realLowest=" ProbeIsLowest(windowHwnd))
    ProbeLine("focus unchanged=" (DllCall("GetForegroundWindow", "Ptr") = foreground ? 1 : 0))
    ProbeLine("PROBE DONE")
  } catch Error as probeError {
    ProbeLine("PROBE FAILED: " probeError.Message)
  } finally {
    try ProcessClose(childPid)
  }
  ExitApp()
}
