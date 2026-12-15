#Requires AutoHotkey v2.0
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include OverviewProcessPipe.ahk
#Include OverviewHost.ahk

if (A_Args.Length != 3 || !RegExMatch(A_Args[2], "^[1-9][0-9]{0,9}$") || (A_Args[3] != "view" && A_Args[3] != "hidden-test"))
  ExitApp(2)

class WindowsSyntheticOverviewWorkerHost extends WindowsSyntheticWorkspaceOverviewHost {
  HiddenTest := false
  __New() {
    super.__New(0, this._createIsolatedView.Bind(this), "v2")
  }
  _createIsolatedView(settings) {
    settings.DataDir := A_Temp "\Haribol-overview-process-" ProcessExist()
    return WebViewGui("+AlwaysOnTop -Caption -DPIScale", "Haribol overview process",, settings)
  }
  _showOptions(monitor) => (this.HiddenTest ? "NA Hide " : "") super._showOptions(monitor)
}

class WindowsSyntheticOverviewProcessWorker {
  __New(pipeName, parentPid, hiddenTest) {
    this.ParentHandle := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", parentPid, "Ptr")
    if (!this.ParentHandle)
      throw Error("Overview parent is unavailable")
    this.Pipe := WindowsSyntheticOverviewProcessPipe(pipeName, false, parentPid)
    if (!this.Pipe.CheckPeer())
      throw Error("Overview parent could not be checked")
    this.Host := WindowsSyntheticOverviewWorkerHost()
    this.Host.HiddenTest := hiddenTest
    this.State := Map()
    this.LastParentMessage := A_TickCount
    this.LastHeartbeat := 0
    this.TickCallback := this.Tick.Bind(this)
    this.ExitCallback := this.Stop.Bind(this)
    OnExit(this.ExitCallback)
    this.Pipe.Send("ready", Map())
    SetTimer(this.TickCallback, 15)
  }

  Tick() {
    try {
      if (DllCall("WaitForSingleObject", "Ptr", this.ParentHandle, "UInt", 0, "UInt") != 258 || A_TickCount - this.LastParentMessage > 10000)
        ExitApp()
      for packet in this.Pipe.Poll() {
        this.LastParentMessage := A_TickCount
        switch packet["kind"] {
          case "ping":
            this.Pipe.Send("pong", packet["payload"])
          case "open":
            this.State := packet["payload"]
            this.Host.Open(this.HandleCommand.Bind(this), this.State, false)
            this.Pipe.Send("opened", Map("hwnd", this.Host.GetHostHwnd(), "session", this.State.Get("overviewSessionId", 0)))
          case "state":
            this.State := packet["payload"]
            this.Host.SendState(this.State)
          case "hide":
            this.Host.Hide()
            this.Pipe.Send("closed", Map())
          case "shutdown":
            ExitApp()
          default:
            throw Error("Unknown overview process command")
        }
      }
      if (A_TickCount - this.LastHeartbeat >= 500) {
        this.LastHeartbeat := A_TickCount
        if (!this.Pipe.Send("alive", Map()))
          ExitApp()
      }
    } catch Error {
      ExitApp(3)
    }
  }

  HandleCommand(commandName, request, viewMonitor:=0) {
    if (commandName = "CloseWorkspaceOverview") {
      this.Host.Hide()
      this.Pipe.Send("closed", Map("requestId", request.Get("requestId", "")))
      return Map("ok", true, "requestId", request.Get("requestId", ""), "modelRevision", this.State.Get("modelRevision", 0))
    }
    if (commandName = "GetWorkspaceOverviewState")
      return Map("ok", true, "requestId", request.Get("requestId", ""), "modelRevision", this.State.Get("modelRevision", 0), "state", this.State)
    ; The isolated host does not yet execute engine commands.
    return Map("ok", false, "requestId", request.Get("requestId", ""), "modelRevision", this.State.Get("modelRevision", 0),
      "error", Map("code", "engine-not-connected", "message", "The separate overview engine bridge is not connected"))
  }

  Stop(*) {
    SetTimer(this.TickCallback, 0)
    try this.Host.Close()
    this.Pipe.Close()
    if (this.ParentHandle)
      DllCall("CloseHandle", "Ptr", this.ParentHandle)
    this.ParentHandle := 0
    return 0
  }
}

try worker := WindowsSyntheticOverviewProcessWorker(A_Args[1], Integer(A_Args[2]), A_Args[3] = "hidden-test")
catch Error as startupError {
  if (A_Args[3] = "hidden-test")
    FileAppend(startupError.Message " at " startupError.Line, A_Temp "\HaribolOverview-" ProcessExist() ".error", "UTF-8")
  ExitApp(2)
}
