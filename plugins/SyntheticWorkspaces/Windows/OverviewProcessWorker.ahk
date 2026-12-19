#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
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

  ; The cover windows of the running transition, top first, for Haribol to check the window stack.
  TransitionWindows() {
    windows := []
    session := this._transition
    if (!IsObject(session) || session.Phase != "black" || !IsObject(session.Layer))
      return windows
    for window in session.Layer._windows {
      bounds := window.Bounds
      windows.Push(Map("hwnd", window.Gui.Hwnd, "left", bounds["left"], "top", bounds["top"], "width", bounds["width"], "height", bounds["height"]))
    }
    return windows
  }

  ; The windows that Haribol must treat as overview windows.
  ReportHwnds() {
    hwnds := []
    for windowHwnd in this._internalHwnds
      hwnds.Push(windowHwnd)
    for monitorKey, peer in this._peerHosts {
      for windowHwnd in peer._internalHwnds
        hwnds.Push(windowHwnd)
    }
    return hwnds
  }
}

; The separate overview process (step 2 of the overview process plan).
; It shows the overview and sends engine commands to Haribol with a request ID. It waits for the reply only in this process, at most ReplyTimeoutMs. When Haribol does not answer, the overview closes on its own: it hides its topmost windows and releases input, so a busy or hung Haribol never leaves the overview on the screen.
class WindowsSyntheticOverviewProcessWorker {
  static ReplyTimeoutMs := 1500
  ; Haribol accepted the command and works on it, for example a switch. Wait longer, but not forever.
  static AcceptedTimeoutMs := 10000
  static ParentSilenceMs := 5000

  __New(pipeName, parentPid, hiddenTest) {
    this.ParentHandle := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", parentPid, "Ptr")
    if (!this.ParentHandle)
      throw Error("Overview parent is unavailable")
    this.Pipe := WindowsSyntheticOverviewProcessPipe(pipeName, false, parentPid)
    if (!this.Pipe.CheckPeer())
      throw Error("Overview parent could not be checked")
    this.HiddenTest := hiddenTest
    this.ParentPid := parentPid
    this.Host := WindowsSyntheticOverviewWorkerHost()
    this.Host.HiddenTest := hiddenTest
    this.State := Map()
    this.Replies := Map()
    this.NextRequestNumber := 1
    this.LastParentMessage := A_TickCount
    this.LastHeartbeat := 0
    this.CoverStartedAt := 0
    this.CoverReadyAt := 0
    this.LastReport := ""
    this.TickCallback := this.Tick.Bind(this)
    this.ExitCallback := this.Stop.Bind(this)
    OnExit(this.ExitCallback)
    ; Load the page before Haribol starts to use this process. Else the first overview shows an empty window for 0.6 s or more, without its opening motion.
    if (!hiddenTest)
      try this.Host.Prewarm()
    this.LastParentMessage := A_TickCount
    this.Pipe.Send("ready", Map())
    SetTimer(this.TickCallback, 15)
  }

  Tick() {
    try {
      if (DllCall("WaitForSingleObject", "Ptr", this.ParentHandle, "UInt", 0, "UInt") != 258)
        ExitApp()
      ; Read first: after a pause of this process the messages of Haribol wait in the channel.
      this.ReadPackets()
      ; Haribol is alive but says nothing. Only the overview must not stay on the screen; the process and its loaded page stay for the next open.
      if (A_TickCount - this.LastParentMessage > WindowsSyntheticOverviewProcessWorker.ParentSilenceMs) {
        this.LastParentMessage := A_TickCount
        if (this.Host._isOpen)
          this.CloseLocally()
      }
      this.SendReport()
      if (A_TickCount - this.LastHeartbeat >= 500) {
        this.LastHeartbeat := A_TickCount
        if (!this.Pipe.Send("alive", Map()))
          ExitApp()
      }
    } catch Error as tickError {
      if (this.HiddenTest)
        try FileAppend(tickError.Message " at " tickError.Line, A_Temp "\HaribolOverview-" ProcessExist() ".error", "UTF-8")
      ExitApp(3)
    }
  }

  ReadPackets() {
    for packet in this.Pipe.Poll() {
      this.LastParentMessage := A_TickCount
      payload := packet["payload"]
      switch packet["kind"] {
        case "ping":
          this.Pipe.Send("pong", Map())
        case "open":
          state := payload.Get("state", 0)
          if (!(state is Map))
            throw Error("The overview opening state is invalid")
          this.State := state
          this.Host.DesktopTransitionMode := payload.Get("transitionMode", "fade") = "zoom" ? "zoom" : "fade"
          this.SetMotionMode(payload)
          ; The opening zoom uses the reveal time.
          this.Host.RevealDesktopMs := Max(0, Min(500, Integer(payload.Get("revealMs", this.Host.RevealDesktopMs))))
          warm := payload.Get("warm", 0)
          this.Host.SetWarmThumbnailReader((runtimeRecordId) => warm is Map ? warm.Get(runtimeRecordId, 0) : 0)
          this.Host.Open(this.HandleCommand.Bind(this), state, !!payload.Get("dimOtherMonitors", true), !!payload.Get("showOnAllMonitors", false))
          this.Pipe.Send("opened", Map("hwnd", this.Host.GetHostHwnd(), "session", state.Get("overviewSessionId", 0)))
          this.LastReport := ""
        case "state":
          if (payload.Get("state", 0) is Map) {
            this.State := payload["state"]
            this.Host.SendState(this.State)
          }
        case "activity":
          this.Host.SendActivity(payload.Get("activity", Map()))
        case "diagnostics":
          this.Host.SendDiagnostics(payload.Get("snapshot", Map()))
        case "input":
          this.Host.SendInput(payload.Get("action", ""), payload.Get("keyId", ""))
        case "thumbnail":
          ; The host checks the session, the IDs and the JPEG data URI itself.
          this.Host.SendThumbnail(payload.Get("sessionId", 0), payload.Get("runtimeRecordId", ""), payload.Get("generation", 0), payload.Get("dataUri", ""))
        case "forget-thumbnail":
          this.Host.ForgetThumbnail(payload.Get("runtimeRecordId", ""), payload.Get("generation", 0))
        case "accepted":
          requestId := payload.Get("requestId", "")
          if (Type(requestId) = "String" && this.Replies.Has(requestId) && !IsObject(this.Replies[requestId]))
            this.Replies[requestId] := "accepted"
        case "reply":
          requestId := payload.Get("requestId", "")
          if (Type(requestId) = "String" && requestId != "" && this.Replies.Has(requestId))
            this.Replies[requestId] := payload.Get("response", Map("ok", false))
        case "hide":
          DllCall("AllowSetForegroundWindow", "UInt", this.ParentPid)
          this.Host.Hide(!!payload.Get("keepTransition", false))
          this.LastReport := ""
        case "transition-begin":
          this.Host.FadeToBlackMs := Max(0, Min(500, Integer(payload.Get("fadeMs", 0))))
          this.Host.RevealDesktopMs := Max(0, Min(500, Integer(payload.Get("revealMs", 0))))
          this.Host.RevealSettleMs := Max(0, Min(500, Integer(payload.Get("settleMs", 30))))
          this.Host.DesktopTransitionMode := payload.Get("mode", "fade") = "zoom" ? "zoom" : "fade"
          this.SetMotionMode(payload)
          this.CoverStartedAt := A_TickCount
          workspaceId := payload.Get("workspaceId", "")
          ok := this.Host.BeginDesktopTransition(Type(workspaceId) = "String" ? workspaceId : "", 0)
          this.CoverReadyAt := A_TickCount
          ; The worker has the foreground now. Without this permission Windows can refuse the focus change that Haribol makes next, and the chosen window gets no keyboard.
          DllCall("AllowSetForegroundWindow", "UInt", this.ParentPid)
          this.Pipe.Send("transition-ready", Map("ok", !!ok, "error", ok ? "" : this.Host.LastError, "windows", ok ? this.Host.TransitionWindows() : []))
        case "focus":
          focusHwnd := payload.Get("hwnd", 0)
          if (focusHwnd is Integer && focusHwnd > 0)
            DllCall("SetForegroundWindow", "Ptr", focusHwnd)
        case "transition-finish":
          settleStartedAt := A_TickCount
          if (this.Host.FinishDesktopTransition(!!payload.Get("success", false)) && payload.Get("success", false))
            ; What the user saw, for the log of Haribol. A_TickCount is the same clock there.
            this.Pipe.Send("timing", Map("text", "cover=" this.CoverStartedAt "-" this.CoverReadyAt " settle=" settleStartedAt "-" A_TickCount " reveal=" A_TickCount + this.Host.RevealDesktopMs))
        case "shutdown":
          ExitApp()
        case "test-command":
          ; Only the hidden test may act as the view.
          if (!this.HiddenTest)
            throw Error("Unknown overview process command")
          response := this.HandleCommand(payload.Get("name", ""), payload.Get("request", Map()))
          this.Pipe.Send("test-result", Map("response", response))
        case "test-thumbnails":
          if (!this.HiddenTest)
            throw Error("Unknown overview process command")
          frames := this.Host._openGroup.Thumbnails
          this.Pipe.Send("test-result", Map("response", Map("count", frames.Count, "has", frames.Has(payload.Get("runtimeRecordId", "")))))
        default:
          throw Error("Unknown overview process command")
      }
    }
  }

  ; The worker does not read config.ini. Without this the overview follows the Windows animation setting, which is off in a remote session.
  SetMotionMode(payload) {
    mode := payload.Get("motionMode", "system")
    this.Host.MotionMode := mode = "on" || mode = "off" ? mode : "system"
  }

  ; Tell Haribol which windows are the overview, and whether it is in front. Send only a change.
  SendReport() {
    foregroundHwnd := DllCall("GetForegroundWindow", "Ptr")
    report := Map("hwnds", this.Host.ReportHwnds(), "foregroundHwnd", this.Host.IsOpenViewWindow(foregroundHwnd) ? foregroundHwnd : 0,
      "editorFocused", !!this.Host.IsWorkspaceEditorFocused(), "previewMonitors", this.Host.GetVisiblePreviewMonitors())
    text := jsongo.Stringify(report)
    if (text == this.LastReport)
      return
    if (this.Pipe.Send("report", report))
      this.LastReport := text
  }

  ; The view calls this for every command. The state question is answered here; every other command goes to Haribol.
  HandleCommand(commandName, request, viewMonitor:=0) {
    requestId := request is Map ? request.Get("requestId", "") : ""
    if (Type(requestId) != "String" || requestId = "" || StrLen(requestId) > 96)
      requestId := "worker-" this.NextRequestNumber++
    if (commandName = "GetWorkspaceOverviewState")
      return Map("ok", true, "requestId", requestId, "modelRevision", this.State.Get("modelRevision", 0), "state", this.State)
    ; A_TickCount is the same clock in both processes. Haribol refuses a command that the worker already gave up.
    packet := Map("requestId", requestId, "name", commandName, "request", request, "sentAt", A_TickCount)
    if (viewMonitor is Map)
      packet["monitor"] := viewMonitor
    this.Replies[requestId] := 0
    try {
      if (this.Pipe.Send("command", packet)) {
        sentAt := A_TickCount
        loop {
          this.ReadPackets()
          response := this.Replies.Get(requestId, 0)
          if (IsObject(response))
            return response
          limit := response = "accepted" ? WindowsSyntheticOverviewProcessWorker.AcceptedTimeoutMs : WindowsSyntheticOverviewProcessWorker.ReplyTimeoutMs
          if (A_TickCount - sentAt >= limit)
            break
          Sleep(10)
        }
      }
    } finally this.Replies.Delete(requestId)
    ; Haribol did not answer. Close locally, so the topmost overview never stays on the screen.
    this.CloseLocally(requestId)
    return Map("ok", false, "requestId", requestId, "modelRevision", this.State.Get("modelRevision", 0),
      "error", Map("code", "engine-timeout", "message", "Haribol did not answer. The overview closed."))
  }

  CloseLocally(requestId:="") {
    try this.Host.Hide()
    this.LastReport := ""
    this.Pipe.Send("closed", Map("requestId", requestId, "reason", "engine-timeout"))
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
