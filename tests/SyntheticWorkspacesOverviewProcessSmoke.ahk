#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewProcessPipe.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewProcessProxy.ahk

; The real worker with a hidden WebView and an isolated profile, driven by the real Haribol-side proxy over the real pipe. It starts no Haribol, hooks or window placement.
if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)

CheckOverviewProcess(condition, description) {
  if (!condition)
    throw Error(description)
  FileAppend("PASS: " description "`n", "*")
}

; The test channel keeps the test-only packets away from the proxy.
class SmokeOverviewChannel {
  __New(pipe) {
    this.Pipe := pipe
    this.Seen := []
    this.TestResults := []
    this.Held := []
  }
  ; Write the queued packets now and keep what arrives for the next Poll.
  Flush() {
    for packet in this._read()
      this.Held.Push(packet)
  }
  Queue => this.Pipe.Queue
  Send(kind, payload) => this.Pipe.Send(kind, payload)
  Close() => this.Pipe.Close()
  Poll() {
    packets := this.Held
    this.Held := []
    for packet in this._read()
      packets.Push(packet)
    return packets
  }
  _read() {
    packets := []
    for packet in this.Pipe.Poll() {
      this.Seen.Push(packet["kind"])
      if (packet["kind"] = "test-result")
        this.TestResults.Push(packet["payload"])
      else
        packets.Push(packet)
    }
    return packets
  }
}

PumpUntil(proxy, condition, timeout:=8000, label:="") {
  startedAt := A_TickCount
  while (A_TickCount - startedAt < timeout) {
    proxy.Pump()
    if (condition.Call())
      return true
    Sleep(15)
  }
  throw Error("Overview process timeout: " label)
}

WaitRawPacket(pipe, kind, timeout:=8000) {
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

NewPipeName() {
  guid := Buffer(16)
  guidText := Buffer(78)
  DllCall("ole32\CoCreateGuid", "Ptr", guid)
  DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", guidText, "Int", 39)
  return "HaribolOverview" Trim(StrGet(guidText), "{}")
}

pipeName := NewPipeName()
pipe := WindowsSyntheticOverviewProcessPipe(pipeName, true)
childPid := 0
foreground := DllCall("GetForegroundWindow", "Ptr")
commands := []
proxy := 0
try {
  command := '"' A_AhkPath '" /ErrorStdOut=UTF-8 "' A_ScriptDir '\..\plugins\SyntheticWorkspaces\Windows\OverviewProcessWorker.ahk" "' pipeName '" ' ProcessExist() ' hidden-test'
  Run(command, A_ScriptDir, "Hide", &childPid)
  pipe.ExpectedPid := childPid
  channel := SmokeOverviewChannel(pipe)
  proxy := WindowsSyntheticOverviewProcessProxy(channel, childPid)
  state := Map("modelRevision", 1, "commandRevision", 1, "overviewSessionId", 1, "isOpen", true, "switchingEnabled", false, "activeWorkspaceId", "workspace-1", "activeWindowRuntimeId", "", "workspaces", [])
  for idx, slot in ["n", "ne", "e", "se", "s", "sw", "w", "nw"]
    state["workspaces"].Push(Map("id", "workspace-" idx, "slot", slot, "label", "Sample", "color", "#31576A", "isActive", idx = 1, "windows", [], "windowCount", 0))
  answer := true
  engine := (name, request, monitor := 0) => (commands.Push(name), name = "SetWorkspaceThumbnailMode" ? Sleep(2500) : 0, answer ? Map("ok", true, "requestId", request.Get("requestId", ""), "modelRevision", 2, "name", name) : Map("ok", false))
  PumpUntil(proxy, () => pipe.Connected, 8000, "ready")
  CheckOverviewProcess(pipe.Connected, "Separate overview connects only to its expected parent")
  CheckOverviewProcess(proxy.Open(engine, state, false, false), "The proxy queues the opening state without waiting for the renderer")
  PumpUntil(proxy, () => proxy.GetHostHwnd() != 0, 8000, "report")
  windowHwnd := proxy.GetHostHwnd()
  CheckOverviewProcess(!DllCall("IsWindowVisible", "Ptr", windowHwnd) && proxy.IsInternalWindow(windowHwnd), "The worker reports its hidden WebView, and Haribol treats it as an overview window")
  CheckOverviewProcess(DllCall("GetForegroundWindow", "Ptr") = foreground, "Opening the isolated sample keeps actual foreground")

  ; A view command goes to Haribol and the reply comes back with the same request ID.
  pipe.Send("test-command", Map("name", "SwitchWorkspace", "request", Map("requestId", "smoke-1", "slotId", "ne")))
  PumpUntil(proxy, () => channel.TestResults.Length = 1, 8000, "command reply")
  response := channel.TestResults[1]["response"]
  CheckOverviewProcess(commands.Length = 1 && commands[1] = "SwitchWorkspace" && response["ok"] && response["requestId"] = "smoke-1" && response["name"] = "SwitchWorkspace", "A view command runs in Haribol and its reply returns to the view")

  ; Haribol captures a thumbnail and the worker shows it. A real-size frame passes the pipe; a flood drops frames but never breaks the channel.
  jpeg := "data:image/jpeg;base64,/9j/"
  loop 4000
    jpeg .= "QUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFB"
  CheckOverviewProcess(proxy.SendThumbnail(1, "runtime-7", 3, jpeg), "A thumbnail of " StrLen(jpeg) " characters is queued")
  dropped := 0
  loop 30
    dropped += !proxy.SendThumbnail(1, "runtime-flood-" A_Index, 1, "data:image/jpeg;base64,/9j/" A_Index "AAAA")
  CheckOverviewProcess(!dropped && !proxy.Broken && proxy._waitingThumbnails.Count, "A flood of thumbnails waits in Haribol (" proxy._waitingThumbnails.Count ") and keeps the channel")
  PumpUntil(proxy, () => !pipe.Queue.Length && !proxy._waitingThumbnails.Count, 8000, "thumbnail drain")
  pipe.Send("test-thumbnails", Map("runtimeRecordId", "runtime-7"))
  PumpUntil(proxy, () => channel.TestResults.Length = 2, 8000, "thumbnail count")
  frames := channel.TestResults[2]["response"]
  CheckOverviewProcess(frames["has"] && frames["count"] = 31, "The worker shows every thumbnail, also the ones that waited: " frames["count"])
  channel.TestResults.RemoveAt(2)

  ; The hidden view has no focus, so the worker refuses the cover. The answer comes over the real pipe, and no cover stays.
  startedAt := A_TickCount
  covered := proxy.BeginDesktopTransition("workspace-2")
  CheckOverviewProcess(!covered && InStr(proxy.LastError, "could not cover") && A_TickCount - startedAt < 1500 && proxy.GetTransitionAnchor() = 0 && proxy.IsOpen(), "A refused cover answers at once and leaves no cover: " proxy.LastError)

  ; A slow command that Haribol accepted, like a long switch, does not close the overview.
  pipe.Send("test-command", Map("name", "SetWorkspaceThumbnailMode", "request", Map("requestId", "smoke-slow")))
  PumpUntil(proxy, () => channel.TestResults.Length = 2, 8000, "slow reply")
  slow := channel.TestResults[2]["response"]
  CheckOverviewProcess(slow["ok"] && slow["requestId"] = "smoke-slow" && proxy.IsOpen(), "A slow command that Haribol accepted keeps the overview open and returns its reply")
  commands.RemoveAt(commands.Length)

  ; Haribol does not answer: the overview closes on its own.
  pipe.Send("test-command", Map("name", "FocusWorkspaceWindow", "request", Map("requestId", "smoke-2")))
  channel.Flush()
  Sleep(WindowsSyntheticOverviewWorker_ReplyTimeoutMs() + 700)
  PumpUntil(proxy, () => channel.TestResults.Length = 3 && !proxy.IsOpen(), 8000, "local close")
  late := channel.TestResults[3]["response"]
  CheckOverviewProcess(!late["ok"] && late["error"]["code"] = "engine-timeout", "Without an answer from Haribol the view gets an error, not a wait")
  CheckOverviewProcess(!proxy.IsOpen() && ProcessExist(childPid), "Without an answer the overview closes on its own and the worker stays ready")
  CheckOverviewProcess(commands.Length = 1, "The late command did not run in Haribol after the overview closed")

  ; A window close is an engine command: Haribol applies the drafts and closes.
  proxy.Open(engine, state, false, false)
  PumpUntil(proxy, () => proxy.GetHostHwnd() = windowHwnd, 8000, "reopen")
  CheckOverviewProcess(proxy.GetHostHwnd() = windowHwnd, "Reopen reuses the same child WebView")
  DllCall("PostMessageW", "Ptr", windowHwnd, "UInt", 0x10, "Ptr", 0, "Ptr", 0)
  PumpUntil(proxy, () => commands.Length = 2, 8000, "close command")
  CheckOverviewProcess(commands[2] = "CloseWorkspaceOverview", "Closing the overview window asks Haribol to close the overview")

  proxy.Close()
  ProcessWaitClose(childPid, 4)
  CheckOverviewProcess(!ProcessExist(childPid), "Shutdown ends the owned overview process")
  childPid := 0

  pipe := WindowsSyntheticOverviewProcessPipe(pipeName, true)
  Run(command, A_ScriptDir, "Hide", &childPid)
  pipe.ExpectedPid := childPid
  WaitRawPacket(pipe, "ready")
  pipe.Send("open", Map("state", state))
  WaitRawPacket(pipe, "opened")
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
  if (IsObject(proxy))
    try proxy.Close()
  pipe.Close()
  if (childPid && ProcessExist(childPid))
    ProcessClose(childPid)
}
FileAppend("OVERVIEW PROCESS SMOKE PASSED`n", "*")
ExitApp()

; The worker file cannot be included here (it starts a worker), so the test keeps its own copy of the timeout.
WindowsSyntheticOverviewWorker_ReplyTimeoutMs() => 1500
