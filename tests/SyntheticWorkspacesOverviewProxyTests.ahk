#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewProcessProxy.ahk

; Step 1 of the overview process plan: the Haribol-side proxy, tested with a fake channel. No process, pipe or window is used.
if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesOverviewProxyTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesOverviewProxyTests)

class SyntheticOverviewProxyChannelDouble {
  __New() {
    this.Sent := []
    this.Incoming := []
    this.Full := false
    this.FailPoll := false
    this.FullPolls := 0
    this.Closed := false
    ; Packets that the real pipe has not written yet.
    this.Queue := []
  }

  Send(kind, payload) {
    if (this.Full || this.Closed)
      return false
    this.Sent.Push(Map("kind", kind, "payload", payload))
    return true
  }

  Poll() {
    if (this.FailPoll)
      throw Error("Overview pipe disconnected")
    if (this.FullPolls && --this.FullPolls = 0)
      this.Full := false
    packets := this.Incoming
    this.Incoming := []
    return packets
  }

  Close() {
    this.Closed := true
  }

  Receive(kind, payload) {
    this.Incoming.Push(Map("version", 1, "kind", kind, "payload", payload))
  }

  Kinds() {
    kinds := ""
    for packet in this.Sent
      kinds .= (kinds = "" ? "" : ",") packet["kind"]
    return kinds
  }

  Last() => this.Sent[this.Sent.Length]

  Replies() {
    replies := []
    for packet in this.Sent {
      if (packet["kind"] = "reply")
        replies.Push(packet["payload"])
    }
    return replies
  }
}

class SyntheticOverviewProxyUnderTest extends WindowsSyntheticOverviewProcessProxy {
  ForegroundHwnd := 0
  CoverAnchor := 901
  _foregroundHwnd() => this.ForegroundHwnd
  ; The real check walks the desktop window stack. The test decides the answer.
  _findAnchor() => IsObject(this._transition) ? this.CoverAnchor : 0
  _windowPid(windowHwnd) => windowHwnd = 777 ? 4242 : 0
}

class SyntheticWorkspacesOverviewProxyTests {
  Begin() {
    this.Channel := SyntheticOverviewProxyChannelDouble()
    this.Proxy := SyntheticOverviewProxyUnderTest(this.Channel, 4242)
    this.Calls := []
    this.Callback := (name, request, monitor := 0) => (this.Calls.Push(Map("name", name, "request", request, "monitor", monitor)), Map("ok", true, "requestId", request.Get("requestId", ""), "name", name))
  }

  End() {
    try this.Proxy.Close()
  }

  T01_OpenAndStateGoToTheWorkerWithoutWaiting() {
    Yunit.assert(!this.Proxy.SendState(Map("modelRevision", 1)), "no state before the overview opens")
    Yunit.assert(this.Proxy.Open(this.Callback, Map("modelRevision", 2), false, true))
    Yunit.assert(this.Channel.Kinds() = "open" && this.Channel.Last()["payload"]["showOnAllMonitors"] = true && this.Channel.Last()["payload"]["state"]["modelRevision"] = 2, "open carries the state and options")
    Yunit.assert(this.Proxy.SendState(Map("modelRevision", 3)) && this.Proxy.SendActivity(Map("busy", true)) && this.Proxy.SendInput("left", "key-1"))
    Yunit.assert(this.Channel.Kinds() = "open,state,activity,input", "kinds=" this.Channel.Kinds())
    this.Proxy.Hide()
    Yunit.assert(this.Channel.Last()["kind"] = "hide" && !this.Proxy.IsOpen() && !this.Proxy.SendState(Map()), "hide stops further state")
  }

  T02_AnEngineCommandRunsHereAndTheReplyKeepsItsRequestId() {
    started := 0
    finished := 0
    this.Proxy.OnCommandStarted := () => started += 1
    this.Proxy.OnCommandFinished := () => finished += 1
    this.Proxy.Open(this.Callback, Map())
    this.Channel.Receive("command", Map("requestId", "v2-1", "name", "SwitchWorkspace", "request", Map("requestId", "v2-1", "slotId", "ne")))
    this.Channel.Receive("command", Map("requestId", "v2-2", "name", "MoveWorkspaceWindow", "request", Map("requestId", "v2-2")))
    Yunit.assert(this.Proxy.Pump() = 2 && this.Calls.Length = 2 && this.Calls[1]["name"] = "SwitchWorkspace", "both commands ran")
    reply := this.Channel.Replies()[1]
    Yunit.assert(reply["requestId"] = "v2-1" && reply["response"]["ok"], "the reply names its request")
    Yunit.assert(this.Channel.Kinds() = "open,accepted,reply,accepted,reply", "Haribol says accepted before it runs a command; kinds=" this.Channel.Kinds())
    Yunit.assert(started = 1 && finished = 1, "a draft edit is not a command scope; started=" started)
  }

  T03_OnlyKnownCommandsRunAndAMonitorCommandNeedsItsMonitor() {
    this.Proxy.Open(this.Callback, Map())
    this.Channel.Receive("command", Map("requestId", "x-1", "name", "DllCall", "request", Map()))
    this.Channel.Receive("command", Map("requestId", "x-2", "name", "ResizeWorkspaceWindow", "request", Map("requestId", "x-2")))
    monitor := Map("key", "monitor-a", "left", 0, "top", 0, "right", 100, "bottom", 100)
    this.Channel.Receive("command", Map("requestId", "x-3", "name", "ResizeWorkspaceWindow", "request", Map("requestId", "x-3"), "monitor", monitor))
    this.Proxy.Pump()
    Yunit.assert(this.Calls.Length = 1 && this.Calls[1]["monitor"]["key"] = "monitor-a", "only the valid resize ran, with its monitor")
    replies := this.Channel.Replies()
    Yunit.assert(replies.Length = 3 && !replies[1]["response"]["ok"] && !replies[2]["response"]["ok"] && replies[3]["response"]["ok"], "refused commands still get a reply")
  }

  T04_QuestionsAreAnsweredFromTheLatestReport() {
    this.Proxy.Open(this.Callback, Map())
    this.Channel.Receive("report", Map("hwnds", [501, 502], "editorFocused", true, "previewMonitors", [Map("key", "monitor-a")]))
    this.Proxy.Pump()
    this.Proxy.ForegroundHwnd := 502
    Yunit.assert(this.Proxy.IsOpenViewWindow(501) && !this.Proxy.IsOpenViewWindow(600), "view windows come from the report")
    Yunit.assert(this.Proxy.IsForeground() && this.Proxy.IsWorkspaceEditorFocused() && this.Proxy.GetHostHwnd() = 501)
    Yunit.assert(this.Proxy.GetVisiblePreviewMonitors().Length = 1)
    Yunit.assert(this.Proxy.IsInternalWindow(777) && !this.Proxy.IsInternalWindow(600), "any window of the worker process is internal")
    this.Proxy.Hide()
    Yunit.assert(!this.Proxy.IsForeground() && !this.Proxy.IsWorkspaceEditorFocused() && !this.Proxy.GetVisiblePreviewMonitors().Length, "a hidden overview answers no")
  }

  T05_TheWorkerCanCloseTheOverviewOnItsOwn() {
    closedWith := "none"
    this.Proxy.OnClosed := (requestId) => closedWith := requestId
    this.Proxy.Open(this.Callback, Map())
    this.Channel.Receive("closed", Map("requestId", "esc-1"))
    this.Proxy.Pump()
    Yunit.assert(!this.Proxy.IsOpen() && closedWith = "esc-1", "a local close (Esc) reaches Haribol")
    this.Channel.Receive("command", Map("requestId", "late", "name", "SwitchWorkspace", "request", Map()))
    this.Proxy.Pump()
    Yunit.assert(!this.Calls.Length && !this.Channel.Last()["payload"]["response"]["ok"], "a command after the close does not run")
  }

  T06b_AHeldPumpStillSendsASignOfLife() {
    this.Proxy.Open(this.Callback, Map())
    this.Proxy._pumping := true
    this.Proxy._lastPingAt := A_TickCount - WindowsSyntheticOverviewProcessProxy.PING_MS - 100
    this.Channel.Receive("command", Map("requestId", "held", "name", "SwitchWorkspace", "request", Map()))
    this.Proxy.Pump()
    Yunit.assert(this.Channel.Last()["kind"] = "ping" && !this.Calls.Length, "the ping goes out, the command waits")
    this.Proxy._pumping := false
    this.Proxy.Pump()
    Yunit.assert(this.Calls.Length = 1, "the waiting command runs after that")
    records := []
    this.Proxy.Diagnostics := {Write: (self, stage, details, *) => records.Push(stage " " details["result"])}
    this.Channel.Receive("timing", Map("text", "cover=1-2 settle=3-4 reveal=5"))
    this.Proxy.Pump()
    Yunit.assert(records.Length = 1 && records[1] = "overview.worker cover=1-2 settle=3-4 reveal=5" && !this.Proxy.Broken)
  }

  T06a_AFullQueueIsWrittenBeforeTheProcessIsGivenUp() {
    this.Proxy.Open(this.Callback, Map())
    this.Channel.Receive("alive", Map())
    this.Proxy.Pump()
    this.Channel.Full := true
    this.Channel.FullPolls := 3
    Yunit.assert(this.Proxy.SendState(Map("modelRevision", 7)) && !this.Proxy.Broken && this.Channel.Last()["payload"]["state"]["modelRevision"] = 7, "a queue that fills while Haribol is busy must not end the overview process")
    this.Channel.Full := true
    this.Proxy.LastPacketAt := A_TickCount - WindowsSyntheticOverviewProcessProxy.SILENT_MS - 1000
    Yunit.assert(!this.Proxy.SendState(Map()) && this.Proxy.Broken, "a silent worker is still given up at once")
  }

  T06_ABlockedOrBrokenChannelHandsOverToTheOldOverview() {
    reason := ""
    this.Proxy.OnBroken := (text) => reason := text
    this.Proxy.Open(this.Callback, Map())
    this.Channel.Full := true
    Yunit.assert(!this.Proxy.SendState(Map()) && this.Proxy.Broken && InStr(reason, "does not read") && this.Channel.Closed, "a full queue stops the process path")
    threw := false
    try this.Proxy.Open(this.Callback, Map())
    catch Error
      threw := true
    Yunit.assert(threw, "a broken proxy does not open")
    other := SyntheticOverviewProxyUnderTest(SyntheticOverviewProxyChannelDouble())
    other.Open(this.Callback, Map())
    other.Channel.Receive("eval", Map("code", "1"))
    other.Pump()
    Yunit.assert(other.Broken && !other.IsOpen(), "an unknown packet stops the process path")
    third := SyntheticOverviewProxyUnderTest(SyntheticOverviewProxyChannelDouble())
    third.Channel.FailPoll := true
    third.Pump()
    Yunit.assert(third.Broken, "a failed read stops the process path")
  }

  T06b_ACommandThatTheWorkerGaveUpDoesNotRun() {
    this.Proxy.Open(this.Callback, Map())
    this.Channel.Receive("command", Map("requestId", "old", "name", "FocusWorkspaceWindow", "request", Map(), "sentAt", A_TickCount - 5000))
    this.Channel.Receive("command", Map("requestId", "new", "name", "FocusWorkspaceWindow", "request", Map(), "sentAt", A_TickCount))
    this.Proxy.Pump()
    replies := this.Channel.Replies()
    Yunit.assert(this.Calls.Length = 1 && !replies[1]["response"]["ok"] && replies[2]["response"]["ok"] && this.Channel.Kinds() = "open,reply,accepted,reply", "only the fresh command runs; kinds=" this.Channel.Kinds())
  }

  T06c_PumpDoesNotRunAgainInsideACommand() {
    proxy := this.Proxy
    inner := -1
    channel := this.Channel
    callback := (name, request, monitor := 0) => (channel.Receive("command", Map("requestId", "inner", "name", "SwitchWorkspace", "request", Map())), inner := proxy.Pump(), Map("ok", true, "name", name))
    proxy.Open(callback, Map())
    channel.Receive("command", Map("requestId", "outer", "name", "SwitchWorkspace", "request", Map()))
    proxy.Pump()
    Yunit.assert(inner = 0 && channel.Replies().Length = 1, "the inner Pump waits; replies=" channel.Replies().Length)
    proxy.Pump()
    Yunit.assert(channel.Replies().Length = 2 && channel.Replies()[2]["requestId"] = "inner", "the waiting command runs on the next Pump")
  }

  T07_CloseShutsTheWorkerDown() {
    this.Proxy.Open(this.Callback, Map())
    this.Proxy.Close()
    Yunit.assert(this.Channel.Last()["kind"] = "shutdown" && this.Channel.Closed && !this.Proxy.IsOpen())
  }

  T08a_TheWorkerCoversTheDesktopAndHaribolChecksTheCover() {
    this.Proxy.FadeToBlackMs := 120
    this.Proxy.MotionMode := "on"
    this.Proxy.Open(this.Callback, Map())
    Yunit.assert(this.Channel.Last()["payload"]["motionMode"] = "on" && this.Channel.Last()["payload"]["revealMs"] = 0, "the worker needs the animation setting: it does not read config.ini")
    cover := [Map("hwnd", 901, "left", 0, "top", 0, "width", 1920, "height", 1080)]
    this.Channel.Receive("transition-ready", Map("ok", true, "error", "", "windows", cover))
    Yunit.assert(this.Proxy.BeginDesktopTransition("workspace-2"), "the cover is ready: " this.Proxy.LastError)
    begin := this.Channel.Sent[2]
    Yunit.assert(begin["kind"] = "transition-begin" && begin["payload"]["workspaceId"] = "workspace-2" && begin["payload"]["fadeMs"] = 120 && begin["payload"]["motionMode"] = "on")
    Yunit.assert(this.Proxy.GetTransitionAnchor() = 901, "the anchor comes from the live stack check")
    this.Proxy.CoverAnchor := 0
    Yunit.assert(this.Proxy.GetTransitionAnchor() = -1, "a broken cover stops placement")
    this.Proxy.CoverAnchor := 901
    this.Proxy.Hide(true)
    Yunit.assert(this.Channel.Last()["kind"] = "hide" && this.Channel.Last()["payload"]["keepTransition"] && this.Proxy.GetTransitionAnchor() = 901, "hide keeps the cover for the reveal")
    Yunit.assert(this.Proxy.FinishDesktopTransition(true) && this.Channel.Last()["kind"] = "transition-finish" && this.Channel.Last()["payload"]["success"], "finish reveals the desktop")
    Yunit.assert(this.Proxy.GetTransitionAnchor() = 0 && !this.Proxy.FinishDesktopTransition(true), "the transition ends once")
  }

  T08c_HaribolPreparesTheSwitchWhileTheWorkerCovers() {
    this.Proxy.Open(this.Callback, Map())
    Yunit.assert(this.Proxy.StartDesktopTransition("workspace-2") && this.Channel.Last()["kind"] = "transition-begin", "the start does not wait for the cover")
    cover := [Map("hwnd", 901, "left", 0, "top", 0, "width", 1920, "height", 1080)]
    this.Channel.Receive("transition-ready", Map("ok", true, "error", "", "windows", cover))
    Yunit.assert(this.Proxy.AwaitDesktopTransition() && this.Proxy.GetTransitionAnchor() = 901)
    Yunit.assert(this.Proxy.FinishDesktopTransition(true))
    Yunit.assert(this.Proxy.StartDesktopTransition("workspace-2"))
    this.Channel.Receive("transition-ready", Map("ok", true, "error", "", "windows", cover))
    Yunit.assert(this.Proxy.FinishDesktopTransition(false) && !this.Channel.Last()["payload"]["success"], "a switch that stops early reveals the overview")
    Yunit.assert(!this.Proxy._held.Length && !this.Proxy.AwaitDesktopTransition(), "no old answer stays for the next transition")
    Yunit.assert(this.Proxy.StartDesktopTransition("workspace-2"))
    this.Channel.Receive("transition-ready", Map("ok", true, "error", "", "windows", cover))
    this.Proxy.Pump()
    Yunit.assert(this.Proxy.AwaitDesktopTransition() && this.Proxy.GetTransitionAnchor() = 901, "the poll timer can read the answer first, for example after an exit with a key")
  }

  ; Without the monitors at once, Haribol sent no pictures after an open, and the map and its zoom were only colors.
  T08e_TheWorkerPassesTheFocusOnlyDuringATransition() {
    this.Proxy.Open(this.Callback, Map())
    Yunit.assert(!this.Proxy.PassForeground(555) && this.Channel.Kinds() = "open", "no focus request outside a transition")
    this.Proxy._transition := {Windows: [], Phase: "black"}
    Yunit.assert(!this.Proxy.PassForeground(555) && this.Channel.Last()["kind"] = "focus" && this.Channel.Last()["payload"]["hwnd"] = 555, "a focus that never arrives ends the wait")
    this.Proxy.ForegroundHwnd := 556
    Yunit.assert(this.Proxy.PassForeground(556))
  }

  T08d_TheOpenKnowsItsMonitorsAndItsCurrentPicturesAtOnce() {
    monitor := Map("key", "one", "left", 0, "top", 0, "width", 1920, "height", 1080)
    this.Proxy._iconHost := {GetOpeningMonitors: (owner, showOnAll) => [monitor]}
    this.Proxy.SetWarmThumbnailReader((runtimeRecordId) => runtimeRecordId = "runtime-1" ? 7 : 0)
    state := Map("workspaces", [Map("windows", [Map("runtimeRecordId", "runtime-1"), Map("runtimeRecordId", "runtime-2")])])
    this.Proxy.Open(this.Callback, state)
    warm := this.Channel.Last()["payload"]["warm"]
    Yunit.assert(warm.Count = 1 && warm["runtime-1"] = 7, "only a current picture is named")
    this.Channel.Receive("report", Map("hwnds", [], "foregroundHwnd", 0, "editorFocused", false, "previewMonitors", []))
    this.Proxy.Pump()
    Yunit.assert(this.Proxy.GetVisiblePreviewMonitors().Length = 1, "a late report of the last close does not hide the pictures")
    this.Proxy.Hide()
    Yunit.assert(!this.Proxy.GetVisiblePreviewMonitors().Length)
  }

  T08b_ARefusedOrLateCoverIsRevealedAndTheSwitchStops() {
    this.Proxy.Open(this.Callback, Map())
    this.Channel.Receive("transition-ready", Map("ok", false, "error", "The overview no longer has focus", "windows", []))
    Yunit.assert(!this.Proxy.BeginDesktopTransition("workspace-2") && InStr(this.Proxy.LastError, "no longer has focus"), "error=" this.Proxy.LastError)
    Yunit.assert(this.Channel.Last()["kind"] = "transition-finish" && !this.Channel.Last()["payload"]["success"], "the worker is told to reveal")
    startedAt := A_TickCount
    Yunit.assert(!this.Proxy.BeginDesktopTransition("workspace-2") && InStr(this.Proxy.LastError, "in time"), "no answer is a refusal")
    Yunit.assert(A_TickCount - startedAt < 3000 && this.Channel.Last()["kind"] = "transition-finish", "the wait has a limit")
    this.Channel.Receive("transition-ready", Map("ok", true, "windows", []))
    this.Proxy.Pump()
    Yunit.assert(!this.Proxy.Broken && this.Proxy.GetTransitionAnchor() = 0, "a late cover is ignored")
  }

  T08_ThumbnailsGoToTheWorkerAndWaitWhenTheChannelIsBusy() {
    this.Proxy.Open(this.Callback, Map())
    Yunit.assert(this.Proxy.SendThumbnail(1, "runtime-1", 1, "data:image/jpeg;base64,/9j/AA") && this.Channel.Last()["kind"] = "thumbnail" && this.Channel.Last()["payload"]["runtimeRecordId"] = "runtime-1")
    loop 12
      this.Channel.Queue.Push(A_Index)
    sent := this.Channel.Sent.Length
    Yunit.assert(this.Proxy.SendThumbnail(1, "runtime-2", 1, "data:image/jpeg;base64,/9j/BB") && this.Proxy.SendThumbnail(1, "runtime-2", 2, "data:image/jpeg;base64,/9j/CC") && this.Proxy.SendThumbnail(1, "runtime-2", 1, "data:image/jpeg;base64,/9j/DD"), "a busy channel keeps the frame")
    Yunit.assert(this.Channel.Sent.Length = sent && !this.Proxy.Broken, "nothing is written while the queue is busy")
    this.Proxy.Pump()
    Yunit.assert(this.Channel.Sent.Length = sent, "the frame still waits")
    this.Channel.Queue := []
    this.Proxy.Pump()
    frames := []
    for packet in this.Channel.Sent {
      if (packet["kind"] = "thumbnail")
        frames.Push(packet["payload"])
    }
    Yunit.assert(frames.Length = 2 && frames[2]["generation"] = 2 && frames[2]["dataUri"] = "data:image/jpeg;base64,/9j/CC", "only the newest frame of the window is sent")
    loop 12
      this.Channel.Queue.Push(A_Index)
    this.Proxy.SendThumbnail(1, "runtime-3", 1, "data:image/jpeg;base64,/9j/EE")
    this.Proxy.Hide()
    this.Channel.Queue := []
    this.Proxy.Pump()
    Yunit.assert(this.Channel.Last()["kind"] != "thumbnail" && !this.Proxy.SendThumbnail(1, "runtime-4", 1, "data:image/jpeg;base64,/9j/FF"), "a hidden overview gets no frames")
  }
}
