; The Haribol side of the separate overview process (step 1 of the overview process plan).
; It has the methods of WindowsSyntheticWorkspaceOverviewHost that the overview runtime and the plugin call. Each call becomes a packet on the channel; the proxy never waits for the worker.
; Questions such as "is the overview in front" are answered from the latest report of the worker.
; Engine commands from the worker run here and their result goes back as a reply with the same request ID.
; The channel has Send(kind, payload), Poll() and Close(), like WindowsSyntheticOverviewProcessPipe.
class WindowsSyntheticOverviewProcessProxy {
  ; Only these engine commands may come from the worker. The view-only commands (editor focus, refusal reports) stay in the worker.
  static COMMANDS := ["GetWorkspaceOverviewState", "SwitchWorkspace", "FocusWorkspaceWindow", "MoveWorkspaceWindow", "CloseWorkspaceOverview", "SetWorkspaceThumbnailMode",
    "ResizeWorkspaceWindow", "StageWorkspaceLayout", "SetWindowOutlineColor", "SetWorkspaceAppearance"]
  static DRAFT_COMMANDS := ["MoveWorkspaceWindow", "ResizeWorkspaceWindow", "StageWorkspaceLayout"]
  static MONITOR_COMMANDS := ["ResizeWorkspaceWindow", "StageWorkspaceLayout", "SetWindowOutlineColor"]
  static POLL_MS := 15
  ; The worker waits this long for a reply and then closes. An older command must not run.
  static COMMAND_TIMEOUT_MS := 1500
  ; The worker closes itself after 10 s without a parent message, so the proxy pings it.
  static PING_MS := 2000

  __New(channel, workerPid:=0, iconHost:=0) {
    if (!IsObject(channel) || !HasMethod(channel, "Send") || !HasMethod(channel, "Poll") || !HasMethod(channel, "Close"))
      throw TypeError("The overview process channel needs Send, Poll and Close")
    this.Channel := channel
    this.WorkerPid := workerPid
    this._iconHost := iconHost
    this._commandCallback := 0
    this._isOpen := false
    this._report := WindowsSyntheticOverviewProcessProxy._emptyReport()
    this._timers := Map()
    this._pollTimer := 0
    this._pumping := false
    this._held := []
    this.LastPacketAt := 0
    this._lastPingAt := A_TickCount
    this.Broken := false
    this.LastError := ""
    this.OnCommandStarted := 0
    this.OnCommandFinished := 0
    this.OnTiming := 0
    this.OnClosed := 0
    this.OnBroken := 0
    this.OnReady := 0
    this.Ready := false
    this.Diagnostics := 0
    this.DesktopTransitionMode := "fade"
    this.FadeToBlackMs := 0
    this.RevealDesktopMs := 0
  }

  static _emptyReport() => Map("hwnds", [], "foregroundHwnd", 0, "editorFocused", false, "previewMonitors", [])

  ; Start polling the channel with a timer. Tests call Pump instead.
  StartPolling() {
    if (IsObject(this._pollTimer))
      return false
    this._pollTimer := this.Pump.Bind(this)
    SetTimer(this._pollTimer, WindowsSyntheticOverviewProcessProxy.POLL_MS)
    return true
  }

  Open(commandCallback, state, dimOtherMonitors:=true, showOnAllMonitors:=false) {
    if (!IsObject(commandCallback))
      throw TypeError("The overview command callback is required")
    this._commandCallback := commandCallback
    payload := Map("state", state, "dimOtherMonitors", !!dimOtherMonitors, "showOnAllMonitors", !!showOnAllMonitors,
      "transitionMode", this.DesktopTransitionMode)
    ; Haribol has the foreground after the hotkey. Let the worker take it, so its overview gets the keyboard.
    this._allowForeground()
    if (!this._send("open", payload))
      throw Error(this.LastError)
    this._isOpen := true
    this.LastError := ""
    return true
  }

  Hide(keepTransition:=false) {
    this._cancelTimers()
    wasOpen := this._isOpen
    this._isOpen := false
    this._report["editorFocused"] := false
    if (wasOpen && !this.Broken)
      this._send("hide", Map())
    return true
  }

  Close() {
    this._cancelTimers()
    if (IsObject(this._pollTimer))
      SetTimer(this._pollTimer, 0)
    this._pollTimer := 0
    if (!this.Broken)
      try this.Channel.Send("shutdown", Map())
    try this.Channel.Poll()
    try this.Channel.Close()
    this._isOpen := false
    this._commandCallback := 0
    this._report := WindowsSyntheticOverviewProcessProxy._emptyReport()
    return true
  }

  SendState(state) => this._sendWhileOpen("state", Map("state", state))
  SendActivity(activity) => this._sendWhileOpen("activity", Map("activity", activity))
  SendDiagnostics(snapshot) => this._sendWhileOpen("diagnostics", Map("snapshot", snapshot))
  SendInput(action, keyId:="") => this._sendWhileOpen("input", Map("action", action, "keyId", keyId))

  ; The callbacks run here, in Haribol; they call the Send methods above.
  Schedule(callback, delayMs) => this._schedule("state", callback, delayMs)
  ScheduleActivity(callback, delayMs) => this._schedule("activity", callback, delayMs)
  ScheduleDiagnostics(callback, delayMs) => this._schedule("diagnostics", callback, delayMs)
  CancelScheduled() => this._cancelTimer("state")
  CancelActivity() => this._cancelTimer("activity")
  CancelDiagnostics() => this._cancelTimer("diagnostics")

  ; TODO(overview process step 3): the worker captures its own thumbnails. Until then the process overview has no thumbnails.
  SendThumbnail(sessionId, runtimeRecordId, generation, dataUri) {
    this.LastError := "Thumbnails are not available in the separate overview process yet"
    return false
  }

  ForgetThumbnail(runtimeRecordId, generation) => this._sendWhileOpen("forget-thumbnail", Map("runtimeRecordId", runtimeRecordId, "generation", generation))

  SetWarmThumbnailReader(reader) {
  }

  ; Icons are read from native windows, so Haribol reads them and puts them in the state.
  ResolveIcon(record) => IsObject(this._iconHost) ? this._iconHost.ResolveIcon(record) : ""

  ; TODO(overview process step 4): the desktop transition needs the view in front. Until then the proxy has no BeginDesktopTransition or FinishDesktopTransition, so the runtime switches without a transition, as for a host without one. A host that has the methods but refuses would stop every switch.
  GetTransitionAnchor() => 0
  RepairTransitionAfterFocus(focusHwnd) => false
  Prewarm() => false

  GetVisiblePreviewMonitors() {
    monitors := []
    if (this._isOpen) {
      for monitor in this._report["previewMonitors"]
        monitors.Push(monitor)
    }
    return monitors
  }

  GetHostHwnd() => this._report["hwnds"].Length ? this._report["hwnds"][1] : 0

  IsOpenViewWindow(windowHwnd) => this._isOpen && this._isReportedWindow(windowHwnd)

  IsForeground() {
    if (!this._isOpen)
      return false
    foregroundHwnd := this._foregroundHwnd()
    return foregroundHwnd && this._isReportedWindow(foregroundHwnd)
  }

  IsWorkspaceEditorFocused() => this._isOpen && this._report["editorFocused"]

  ; Every window of the worker process is an overview window, also one that the last report does not name yet.
  IsInternalWindow(windowHwnd) => this._isReportedWindow(windowHwnd) || (this.WorkerPid && this._windowPid(windowHwnd) = this.WorkerPid)

  IsOpen() => this._isOpen

  ; Read the channel once: run engine commands, keep reports, follow a local close of the worker.
  ; A timer can call Pump again while a command waits inside it. That call does nothing; the packets wait for the next Pump.
  Pump() {
    if (this.Broken || this._pumping)
      return 0
    this._pumping := true
    try return this._pump()
    finally this._pumping := false
  }

  _pump() {
    packets := this._held
    this._held := []
    try {
      for packet in this.Channel.Poll()
        packets.Push(packet)
    } catch Error as channelError
      return this._fail("The overview process channel failed: " channelError.Message)
    handled := 0
    for packet in packets {
      this.LastPacketAt := A_TickCount
      payload := packet["payload"]
      switch packet["kind"] {
        case "command":
          this._runCommand(payload)
        case "report":
          this._readReport(payload)
        case "closed":
          this._isOpen := false
          this._report["editorFocused"] := false
          this._cancelTimers()
          if (IsObject(this.OnClosed))
            try this.OnClosed.Call(payload.Get("requestId", ""))
        case "ready":
          this.Ready := true
          if (IsObject(this.OnReady))
            try this.OnReady.Call()
        case "opened", "alive", "pong":
          ; Only proof that the worker still runs; LastPacketAt is set above.
          handled += 0
        default:
          return this._fail("The overview process sent an unknown packet")
      }
      handled += 1
    }
    if (!this.Broken && A_TickCount - this._lastPingAt >= WindowsSyntheticOverviewProcessProxy.PING_MS) {
      this._lastPingAt := A_TickCount
      this._send("ping", Map())
    }
    return handled
  }

  _runCommand(payload) {
    requestId := payload.Get("requestId", "")
    if (Type(requestId) != "String" || StrLen(requestId) > 128)
      requestId := ""
    commandName := payload.Get("name", "")
    request := payload.Get("request", 0)
    scopeStarted := false
    try {
      if (!this._isOpen || !IsObject(this._commandCallback))
        throw Error("The overview is not open")
      if (!this._listed(WindowsSyntheticOverviewProcessProxy.COMMANDS, commandName) || !(request is Map))
        throw ValueError("The overview command is not allowed")
      sentAt := payload.Get("sentAt", 0)
      if (sentAt is Integer && sentAt && A_TickCount - sentAt > WindowsSyntheticOverviewProcessProxy.COMMAND_TIMEOUT_MS)
        throw Error("The overview command expired before Haribol could run it")
      if (commandName != "GetWorkspaceOverviewState" && !this._listed(WindowsSyntheticOverviewProcessProxy.DRAFT_COMMANDS, commandName) && IsObject(this.OnCommandStarted)) {
        this.OnCommandStarted.Call()
        scopeStarted := true
      }
      ; Haribol has the command now. The worker waits longer for the reply of an accepted command.
      if (requestId != "") {
        this._send("accepted", Map("requestId", requestId))
        this._flush()
      }
      monitor := payload.Get("monitor", 0)
      usesMonitor := this._listed(WindowsSyntheticOverviewProcessProxy.MONITOR_COMMANDS, commandName) || (commandName = "MoveWorkspaceWindow" && request.Has("placement"))
      if (usesMonitor && !(monitor is Map))
        throw ValueError("The overview command needs its monitor")
      response := usesMonitor ? this._commandCallback.Call(commandName, request, monitor) : this._commandCallback.Call(commandName, request)
    } catch Error as commandError {
      this.LastError := commandError.Message
      response := Map("ok", false, "requestId", requestId, "error", Map("code", "invalid-request", "message", commandError.Message))
    } finally {
      if (scopeStarted && IsObject(this.OnCommandFinished))
        try this.OnCommandFinished.Call()
    }
    this._send("reply", Map("requestId", requestId, "response", response))
  }

  ; Write the queued packets now, inside a long command. What arrives waits for the next Pump.
  _flush() {
    if (this.Broken)
      return false
    try {
      for packet in this.Channel.Poll()
        this._held.Push(packet)
    } catch Error as channelError
      return this._fail("The overview process channel failed: " channelError.Message)
    return true
  }

  _readReport(payload) {
    report := WindowsSyntheticOverviewProcessProxy._emptyReport()
    hwnds := payload.Get("hwnds", [])
    if (hwnds is Array) {
      for windowHwnd in hwnds {
        if (windowHwnd is Integer && windowHwnd > 0 && report["hwnds"].Length < 16)
          report["hwnds"].Push(windowHwnd)
      }
    }
    foregroundHwnd := payload.Get("foregroundHwnd", 0)
    report["foregroundHwnd"] := foregroundHwnd is Integer ? foregroundHwnd : 0
    report["editorFocused"] := payload.Get("editorFocused", false) = true
    monitors := payload.Get("previewMonitors", [])
    if (monitors is Array) {
      for monitor in monitors {
        if (monitor is Map)
          report["previewMonitors"].Push(monitor)
      }
    }
    this._report := report
  }

  _sendWhileOpen(kind, payload) {
    if (!this._isOpen)
      return false
    return this._send(kind, payload)
  }

  _send(kind, payload) {
    if (this.Broken) {
      this.LastError := "The overview process is not available"
      return false
    }
    try sent := this.Channel.Send(kind, payload)
    catch Error as sendError
      return this._fail("The overview process channel failed: " sendError.Message)
    if (!sent) {
      ; A full queue means the worker stopped reading. The old overview takes over.
      return this._fail("The overview process does not read its channel")
    }
    return true
  }

  _fail(reason) {
    this.Broken := true
    this.LastError := reason
    this._isOpen := false
    this._cancelTimers()
    if (IsObject(this._pollTimer))
      SetTimer(this._pollTimer, 0)
    this._pollTimer := 0
    try this.Channel.Close()
    if (IsObject(this.OnBroken))
      try this.OnBroken.Call(reason)
    return false
  }

  _schedule(name, callback, delayMs) {
    this._cancelTimer(name)
    this._timers[name] := callback
    SetTimer(callback, -Max(1, delayMs))
    return true
  }

  _cancelTimer(name) {
    if (this._timers.Has(name))
      SetTimer(this._timers.Delete(name), 0)
    return true
  }

  _cancelTimers() {
    for name, callback in this._timers
      SetTimer(callback, 0)
    this._timers.Clear()
  }

  _isReportedWindow(windowHwnd) {
    if (!windowHwnd)
      return false
    for reportedHwnd in this._report["hwnds"] {
      if (reportedHwnd = windowHwnd)
        return true
    }
    return false
  }

  _listed(names, name) {
    if (Type(name) != "String")
      return false
    for listedName in names {
      if (listedName == name)
        return true
    }
    return false
  }

  _foregroundHwnd() => DllCall("GetForegroundWindow", "Ptr")

  _allowForeground() {
    if (this.WorkerPid)
      DllCall("AllowSetForegroundWindow", "UInt", this.WorkerPid)
  }

  _windowPid(windowHwnd) {
    processId := 0
    if (!windowHwnd || !DllCall("GetWindowThreadProcessId", "Ptr", windowHwnd, "UInt*", &processId, "UInt"))
      return 0
    return processId
  }
}
