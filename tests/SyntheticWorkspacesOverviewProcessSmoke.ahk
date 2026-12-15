#Requires AutoHotkey v2.0
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewProcessPipe.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)

CheckOverviewProcess(condition, description) {
  if (!condition)
    throw Error(description)
  FileAppend("PASS: " description "`n", "*")
}

WaitOverviewPacket(pipe, kind, timeout:=8000) {
  startedAt := A_TickCount
  while (A_TickCount - startedAt < timeout) {
    for packet in pipe.Poll() {
      if (packet["kind"] = kind)
        return packet["payload"]
    }
    Sleep(15)
  }
  throw Error("Overview process packet timeout: " kind)
}

guid := Buffer(16)
guidText := Buffer(78)
DllCall("ole32\CoCreateGuid", "Ptr", guid)
DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", guidText, "Int", 39)
pipeName := "HaribolOverview" Trim(StrGet(guidText), "{}")
pipe := WindowsSyntheticOverviewProcessPipe(pipeName, true)
childPid := 0
foreground := DllCall("GetForegroundWindow", "Ptr")
try {
  command := '"' A_AhkPath '" /ErrorStdOut=UTF-8 "' A_ScriptDir '\..\plugins\SyntheticWorkspaces\Windows\OverviewProcessWorker.ahk" "' pipeName '" ' ProcessExist() ' hidden-test'
  Run(command, A_ScriptDir, "Hide", &childPid)
  pipe.ExpectedPid := childPid
  WaitOverviewPacket(pipe, "ready")
  CheckOverviewProcess(pipe.Connected, "Separate overview connects only to its expected parent")
  state := Map("modelRevision", 1, "commandRevision", 1, "overviewSessionId", 1, "isOpen", true, "switchingEnabled", false, "activeWorkspaceId", "workspace-1", "activeWindowRuntimeId", "", "workspaces", [])
  for idx, slot in ["n", "ne", "e", "se", "s", "sw", "w", "nw"]
    state["workspaces"].Push(Map("id", "workspace-" idx, "slot", slot, "label", "Sample", "color", "#31576A", "isActive", idx = 1, "windows", [], "windowCount", 0))
  CheckOverviewProcess(pipe.Send("open", state), "Parent queues an opening state without waiting for the renderer")
  opened := WaitOverviewPacket(pipe, "opened")
  windowHwnd := opened["hwnd"]
  CheckOverviewProcess(windowHwnd && !DllCall("IsWindowVisible", "Ptr", windowHwnd), "Real child WebView remains hidden in this test")
  CheckOverviewProcess(DllCall("GetForegroundWindow", "Ptr") = foreground, "Opening the isolated sample keeps actual foreground")
  ; Stop polling in the parent and ask only our child window to close.
  DllCall("PostMessageW", "Ptr", windowHwnd, "UInt", 0x10, "Ptr", 0, "Ptr", 0)
  Sleep(400)
  WaitOverviewPacket(pipe, "closed")
  CheckOverviewProcess(ProcessExist(childPid), "The child handles local close while the parent does not poll")
  pipe.Send("open", state)
  reopened := WaitOverviewPacket(pipe, "opened")
  CheckOverviewProcess(reopened["hwnd"] = windowHwnd, "Reopen reuses the same child WebView")
  pipe.Send("shutdown", Map())
  pipe.Poll()
  ProcessWaitClose(childPid, 4)
  CheckOverviewProcess(!ProcessExist(childPid), "Shutdown ends the owned overview process")
  childPid := 0
  pipe.Close()
  pipe := WindowsSyntheticOverviewProcessPipe(pipeName, true)
  Run(command, A_ScriptDir, "Hide", &childPid)
  pipe.ExpectedPid := childPid
  WaitOverviewPacket(pipe, "ready")
  pipe.Send("open", state)
  WaitOverviewPacket(pipe, "opened")
  pipe.Close()
  ProcessWaitClose(childPid, 4)
  CheckOverviewProcess(!ProcessExist(childPid), "Losing the parent channel closes the child and its WebView")
  childPid := 0
} catch Error as testError {
  FileAppend("FAIL: " testError.Message "`n", "*")
  errorPath := A_Temp "\HaribolOverview-" childPid ".error"
  if (FileExist(errorPath))
    FileAppend("FAIL: worker " FileRead(errorPath, "UTF-8") "`n", "*")
  ExitApp(1)
} finally {
  pipe.Close()
  if (childPid && ProcessExist(childPid))
    ProcessClose(childPid)
}
ExitApp()
