#Include OverviewTransitionLayer.ahk
#Include OverviewProcessPipe.ahk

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
  ; The worker closes the overview after 5 s without a parent message, so the proxy pings it.
  static PING_MS := 1000
  ; The worker sends a packet every 500 ms.
  static SILENT_MS := 3000
  static FULL_QUEUE_WAIT_MS := 1000
  ; The worker covers the desktop in FadeToBlackMs; this is the extra time for the packets.
  static TRANSITION_EXTRA_MS := 1200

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
    this._transition := 0
    ; The monitors of the overview that opens now, until the worker reports them. Without them Haribol sends no window pictures after an open, and the map and its zoom show only colors.
    this._openingMonitors := []
    this._warmReader := 0
    ; The answer of a started cover, when the poll timer read it before AwaitDesktopTransition.
    this._coverReply := 0
    this._held := []
    this._waitingThumbnails := Map()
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
    this.MotionMode := "system"
    this.FadeToBlackMs := 0
    this.RevealDesktopMs := 0
    this.RevealSettleMs := 30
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
      "transitionMode", this.DesktopTransitionMode, "motionMode", this.MotionMode, "revealMs", Max(0, Integer(this.RevealDesktopMs)), "warm", this._readWarmGenerations(state))
    ; Haribol has the foreground after the hotkey. Let the worker take it, so its overview gets the keyboard.
    this._allowForeground()
    if (!this._send("open", payload))
      throw Error(this.LastError)
    this._isOpen := true
    this._report["previewMonitors"] := []
    this._openingMonitors := []
    if (IsObject(this._iconHost) && HasMethod(this._iconHost, "GetOpeningMonitors"))
      try this._openingMonitors := this._iconHost.GetOpeningMonitors(showOnAllMonitors)
    this.LastError := ""
    return true
  }

  ; The page of the worker keeps the pictures of the last overview. Name the ones that are still current, so they show in the first frame and their data does not cross the channel again.
  _readWarmGenerations(state) {
    warm := Map()
    reader := this._warmReader
    this._warmReader := 0
    if (!IsObject(reader))
      return warm
    for workspace in state.Get("workspaces", []) {
      for card in workspace.Get("windows", []) {
        runtimeRecordId := card.Get("runtimeRecordId", "")
        try {
          if (runtimeRecordId != "" && (generation := reader.Call(runtimeRecordId)))
            warm[runtimeRecordId] := generation
        }
      }
    }
    return warm
  }

  Hide(keepTransition:=false) {
    this._cancelTimers()
    wasOpen := this._isOpen
    this._isOpen := false
    this._report["editorFocused"] := false
    ; The runtime reveals the desktop first and then hides with keepTransition, so the reveal animation can end in the worker.
    this._waitingThumbnails.Clear()
    if (!keepTransition)
      this._transition := 0
    if (wasOpen && !this.Broken) {
      this._send("hide", Map("keepTransition", !!keepTransition))
      this._flush()
    }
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

  ; Haribol captures the thumbnails, so its capture rules stay in one place; the frame goes to the worker as a packet.
  ; When the channel queue is nearly full, the newest frame of each window waits here and Pump sends it later. It never breaks the channel, and commands and replies keep room in the queue.
  static THUMBNAIL_QUEUE_ROOM := 6
  static THUMBNAIL_URI_LIMIT := 349551
  static THUMBNAIL_WAITING_LIMIT := 64

  SendThumbnail(sessionId, runtimeRecordId, generation, dataUri) {
    if (!this._isOpen || this.Broken || Type(runtimeRecordId) != "String" || Type(dataUri) != "String" || StrLen(dataUri) > WindowsSyntheticOverviewProcessProxy.THUMBNAIL_URI_LIMIT)
      return false
    frame := Map("sessionId", sessionId, "runtimeRecordId", runtimeRecordId, "generation", generation, "dataUri", dataUri)
    if (!this._waitingThumbnails.Count && this._thumbnailRoom())
      return this._send("thumbnail", frame)
    waiting := this._waitingThumbnails.Get(runtimeRecordId, 0)
    if (IsObject(waiting) && waiting["generation"] > generation)
      return true
    if (!IsObject(waiting) && this._waitingThumbnails.Count >= WindowsSyntheticOverviewProcessProxy.THUMBNAIL_WAITING_LIMIT) {
      this.LastError := "The overview process channel is busy. The thumbnail waits for the next capture"
      return false
    }
    this._waitingThumbnails[runtimeRecordId] := frame
    return true
  }

  _thumbnailRoom() => this._queuedPackets() <= WindowsSyntheticOverviewProcessPipe.MaxQueued - WindowsSyntheticOverviewProcessProxy.THUMBNAIL_QUEUE_ROOM

  _sendWaitingThumbnails() {
    if (!this._isOpen) {
      this._waitingThumbnails.Clear()
      return
    }
    while (this._waitingThumbnails.Count && this._thumbnailRoom() && !this.Broken) {
      for runtimeRecordId, frame in this._waitingThumbnails {
        this._waitingThumbnails.Delete(runtimeRecordId)
        this._send("thumbnail", frame)
        break
      }
    }
  }

  _queuedPackets() => this.Channel.HasProp("Queue") && this.Channel.Queue is Array ? this.Channel.Queue.Length : 0

  ForgetThumbnail(runtimeRecordId, generation) => this._sendWhileOpen("forget-thumbnail", Map("runtimeRecordId", runtimeRecordId, "generation", generation))

  SetWarmThumbnailReader(reader) {
    this._warmReader := reader
  }

  ; Icons are read from native windows, so Haribol reads them and puts them in the state.
  ResolveIcon(record) => IsObject(this._iconHost) ? this._iconHost.ResolveIcon(record) : ""

  ; The worker covers the desktop with its own topmost windows and names them. Haribol waits here, as with the local overview, and then checks the window stack itself.
  BeginDesktopTransition(workspaceId:="", readWarmFrame:=0) => this.StartDesktopTransition(workspaceId) && this.AwaitDesktopTransition()

  ; Start the motion and the cover in the worker and return at once, so Haribol prepares the switch at the same time. AwaitDesktopTransition must return true before a window moves.
  StartDesktopTransition(workspaceId:="") {
    if (!this._isOpen || this.Broken || IsObject(this._transition)) {
      this.LastError := "The overview is not ready for a desktop transition"
      return false
    }
    fadeMs := Max(0, Integer(this.FadeToBlackMs))
    if (!this._send("transition-begin", Map("workspaceId", workspaceId, "fadeMs", fadeMs, "revealMs", Max(0, Integer(this.RevealDesktopMs)), "settleMs", this.RevealSettleMs, "mode", this.DesktopTransitionMode, "motionMode", this.MotionMode)))
      return false
    this._coverReply := 0
    this._transition := {Windows: [], Phase: "pending", Deadline: A_TickCount + fadeMs + WindowsSyntheticOverviewProcessProxy.TRANSITION_EXTRA_MS}
    if (this._flush())
      return true
    this._transition := 0
    return false
  }

  AwaitDesktopTransition() {
    if (!IsObject(this._transition))
      return false
    if (this._transition.Phase != "pending")
      return true
    deadline := this._transition.Deadline
    this._transition.Phase := "waiting"
    ; The preparation can take longer than the cover. Always read the channel once more.
    ready := this._waitForPacket("transition-ready", Max(50, deadline - A_TickCount))
    this._transition := 0
    this._coverReply := 0
    windows := IsObject(ready) && ready.Get("ok", false) ? this._readTransitionWindows(ready.Get("windows", [])) : []
    if (!windows.Length) {
      this.LastError := IsObject(ready) ? "The overview process could not cover the desktop: " ready.Get("error", "") : "The overview process did not cover the desktop in time"
      ; A late cover must not stay on the screen.
      if (!this.Broken)
        this._send("transition-finish", Map("success", false)), this._flush()
      return false
    }
    this._transition := {Windows: windows, Phase: "black"}
    if (!this._findAnchor()) {
      this._transition := 0
      this.LastError := "The desktop is not fully covered"
      this._send("transition-finish", Map("success", false)), this._flush()
      return false
    }
    this.LastError := ""
    return true
  }

  FinishDesktopTransition(success) {
    ; The answer of a started cover must not stay in the channel for the next transition.
    if (IsObject(this._transition) && this._transition.Phase = "pending")
      this.AwaitDesktopTransition()
    transition := this._transition
    this._transition := 0
    if (!IsObject(transition) || this.Broken)
      return false
    if (!this._send("transition-finish", Map("success", !!success)))
      return false
    return this._flush()
  }

  ; 0: no transition. -1: a transition that no longer covers the desktop. Else the lowest cover window.
  GetTransitionAnchor() {
    if (!IsObject(this._transition))
      return 0
    if (this._transition.Phase = "pending" && !this.AwaitDesktopTransition())
      return -1
    anchor := this._findAnchor()
    return anchor ? anchor : -1
  }

  RepairTransitionAfterFocus(focusHwnd) {
    if (!IsObject(this._transition) || !this.WorkerPid)
      return false
    try return WindowsSyntheticWorkspaceOverviewTransitionLayer.RepairStack(this._transition.Windows, this.WorkerPid, focusHwnd)
    catch Any
      return false
  }

  ; The worker has the foreground while it covers the desktop, so Windows accepts a focus change from it. Haribol asks for this only after Windows refused its own request.
  static PASS_FOREGROUND_MS := 200
  PassForeground(windowHwnd) {
    if (!IsObject(this._transition) || this.Broken || !windowHwnd || !this._send("focus", Map("hwnd", windowHwnd)))
      return false
    startedAt := A_TickCount
    loop {
      if (!this._flush())
        return false
      if (this._foregroundHwnd() = windowHwnd)
        return true
      if (A_TickCount - startedAt >= WindowsSyntheticOverviewProcessProxy.PASS_FOREGROUND_MS)
        return false
      Sleep(5)
    }
  }

  _findAnchor() {
    if (!IsObject(this._transition) || !this.WorkerPid)
      return 0
    try return WindowsSyntheticWorkspaceOverviewTransitionLayer.FindStackAnchor(this._transition.Windows, this.WorkerPid)
    catch Any
      return 0
  }

  _readTransitionWindows(entries) {
    windows := []
    if (!(entries is Array) || entries.Length > 16)
      return windows
    for entry in entries {
      if (!(entry is Map))
        return []
      for keyName in ["hwnd", "left", "top", "width", "height"] {
        if (!(entry.Get(keyName, "") is Integer))
          return []
      }
      if (entry["hwnd"] <= 0 || entry["width"] <= 0 || entry["height"] <= 0)
        return []
      windows.Push({Hwnd: entry["hwnd"], Bounds: Map("left", entry["left"], "top", entry["top"], "width", entry["width"], "height", entry["height"])})
    }
    return windows
  }

  ; Wait for one packet kind inside a command. Other packets wait for the next Pump.
  _waitForPacket(kind, timeoutMs) {
    startedAt := A_TickCount
    loop {
      if (!this._flush())
        return 0
      if (kind = "transition-ready" && IsObject(this._coverReply))
        return this._coverReply
      for index, packet in this._held {
        if (packet["kind"] = kind) {
          this._held.RemoveAt(index)
          this.LastPacketAt := A_TickCount
          return packet["payload"]
        }
      }
      if (A_TickCount - startedAt >= timeoutMs)
        return 0
      Sleep(5)
    }
  }
  Prewarm() => false

  GetVisiblePreviewMonitors() {
    monitors := []
    if (this._isOpen) {
      for monitor in (this._report["previewMonitors"].Length ? this._report["previewMonitors"] : this._openingMonitors)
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
    if (this._pumping)
      this.KeepAlive()
    if (this.Broken || this._pumping)
      return 0
    this._pumping := true
    try return this._pump()
    finally this._pumping := false
  }

  ; Only a sign of life for the worker, and the queued packets. It runs no command, so it is safe while a command, a hotkey or a window drag holds Pump back. Without it the worker thinks after 5 s that Haribol is gone.
  KeepAlive() {
    if (this.Broken || A_TickCount - this._lastPingAt < WindowsSyntheticOverviewProcessProxy.PING_MS)
      return false
    if (IsObject(this.Diagnostics) && A_TickCount - this._lastPingAt > 2 * WindowsSyntheticOverviewProcessProxy.PING_MS)
      try this.Diagnostics.Write("overview.process", Map("result", "held", "count", A_TickCount - this._lastPingAt, "reason", "Another action held the channel back"), -1, "warning")
    this._lastPingAt := A_TickCount
    return this._send("ping", Map()) && this._flush()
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
          this._transition := 0
          this._report["editorFocused"] := false
          this._cancelTimers()
          if (IsObject(this.OnClosed))
            try this.OnClosed.Call(payload.Get("requestId", ""))
        case "timing":
          if (IsObject(this.Diagnostics) && Type(payload.Get("text", 0)) = "String")
            try this.Diagnostics.Write("overview.worker", Map("result", SubStr(payload["text"], 1, 160)))
        case "ready":
          this.Ready := true
          if (IsObject(this.OnReady))
            try this.OnReady.Call()
        case "opened", "alive", "pong", "transition-ready":
          if (packet["kind"] = "transition-ready" && IsObject(this._transition) && (this._transition.Phase = "pending" || this._transition.Phase = "waiting"))
            this._coverReply := payload
          ; Any other transition-ready here is late: BeginDesktopTransition already gave up and asked the worker to reveal.
          ; Only proof that the worker still runs; LastPacketAt is set above.
          handled += 0
        default:
          return this._fail("The overview process sent an unknown packet")
      }
      handled += 1
    }
    if (!this.Broken && this._waitingThumbnails.Count)
      this._sendWaitingThumbnails()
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
      for packet in this.Channel.Poll() {
        this.LastPacketAt := A_TickCount
        this._held.Push(packet)
      }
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
    if (sent)
      return true
    ; The queue also gets full when Haribol itself was busy and wrote nothing. Write now, and wait a short time while the worker is alive.
    startedAt := A_TickCount
    loop {
      if (!this._flush())
        return false
      try sent := this.Channel.Send(kind, payload)
      catch Error as sendError
        return this._fail("The overview process channel failed: " sendError.Message)
      if (sent)
        return true
      if (!this.LastPacketAt || A_TickCount - this.LastPacketAt > WindowsSyntheticOverviewProcessProxy.SILENT_MS || A_TickCount - startedAt > WindowsSyntheticOverviewProcessProxy.FULL_QUEUE_WAIT_MS)
        break
      Sleep(5)
    }
    ; The worker stopped reading. The old overview takes over.
    return this._fail("The overview process does not read its channel")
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
