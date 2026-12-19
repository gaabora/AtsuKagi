#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewHost.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\WindowBackend.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesOverviewHostTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesOverviewHostTests)

class SyntheticOverviewHostMonitorDouble {
  SelectedKey := "left"

  ReadMonitors() {
    return [Map("key", "left", "left", -1440, "top", 0, "right", 0, "bottom", 900, "workLeft", -1400, "workTop", 40, "workRight", 0, "workBottom", 900),
      Map("key", "right", "left", 0, "top", 0, "right", 1800, "bottom", 1040, "workLeft", 0, "workTop", 0, "workRight", 1800, "workBottom", 1000)]
  }

  GetFallbackMonitorKey(monitors) {
    return this.SelectedKey
  }
}

class SyntheticOverviewHostCoreDouble {
  __New() {
    this.Source := "about:blank"
    this.Settings := {}
    this.Events := Map()
    this.RemovedEvents := []
    this.RemovedObjects := Map()
    this.ClearedHosts := []
    this.ResourceFilters := []
    this._nextToken := 1
  }

  __Call(methodName, params) {
    if (SubStr(methodName, 1, 4) = "add_") {
      token := this._nextToken
      this._nextToken += 1
      this.Events[SubStr(methodName, 5)] := Map("token", token, "callback", params[1])
      return token
    }
    if (SubStr(methodName, 1, 7) = "remove_") {
      this.RemovedEvents.Push(Map("event", SubStr(methodName, 8), "token", params[1]))
      return
    }
    throw Error("Unknown fake core method: " methodName)
  }

  ClearVirtualHostNameToFolderMapping(hostName) {
    this.ClearedHosts.Push(hostName)
  }

  AddWebResourceRequestedFilter(pattern, context) {
    this.ResourceFilters.Push(pattern)
  }

  RemoveHostObjectFromScript(objectName) {
    this.RemovedObjects[objectName] := true
  }

  Emit(eventName, args) {
    return this.Events[eventName]["callback"].Call(this, args)
  }
}

class SyntheticOverviewHostControllerDouble {
  __New() {
    this.CloseCount := 0
  }

  Close() {
    this.CloseCount += 1
  }
}

class SyntheticOverviewHostControlDouble {
  __New() {
    this.Hwnd := 10002
    this.wv := SyntheticOverviewHostCoreDouble()
    this.wvc := SyntheticOverviewHostControllerDouble()
    this.Routes := Map()
  }

  AddRoute(path, callback, hostName) {
    this.Routes[path] := Map("callback", callback, "host", hostName)
  }
}

class SyntheticOverviewHostWebViewDouble {
  __New() {
    this.Hwnd := 10001
    this.Control := SyntheticOverviewHostControlDouble()
    this.Callbacks := Map()
    this.Events := Map()
    this.Statements := []
    this.ShowOptions := ""
    this.HideCount := 0
    this.DestroyCount := 0
    this.FailShow := false
    this.FailExecute := false
    this.FailThen := false
    this.PendingPromises := []
    this.NextPromise := 0
  }

  RemoveHostObjectFromScript(objectName) {
    this.Control.wv.RemoveHostObjectFromScript(objectName)
  }

  AddCallbackToScript(commandName, callback) {
    this.Callbacks[commandName] := callback
  }

  RemoveCallbackFromScript(commandName) {
    this.Callbacks.Delete(commandName)
  }

  OnEvent(eventName, callback) {
    this.Events[eventName] := callback
  }

  Navigate(url) {
    this.Control.wv.Source := url
  }

  Show(options) {
    if (this.FailShow)
      throw Error("Test overview show failed")
    this.ShowOptions := options
  }

  Hide() {
    this.HideCount += 1
  }

  Destroy() {
    this.DestroyCount += 1
  }

  ExecuteScriptAsync(statement) {
    this.Statements.Push(statement)
    if (this.FailExecute)
      throw Error("Private script failure C:\Private\overview.html")
    promise := IsObject(this.NextPromise) ? this.NextPromise : SyntheticOverviewHostPromiseDouble(this.FailThen)
    this.NextPromise := 0
    this.PendingPromises.Push(promise)
    return promise
  }
}

class SyntheticOverviewHostPromiseDouble {
  __New(failThen:=false) {
    this.FailThen := failThen
    this.ThenCount := 0
    this.AwaitCount := 0
  }

  then(onSuccess, onFailure) {
    this.ThenCount += 1
    if (this.FailThen)
      throw Error("Private promise failure C:\Private\promise.txt")
    this.OnSuccess := onSuccess
    this.OnFailure := onFailure
    return this
  }

  await(*) {
    this.AwaitCount += 1
    throw Error("Host delivery must not wait for a promise")
  }

  Resolve(result) {
    return this.OnSuccess.Call(result)
  }

  Reject(reason) {
    return this.OnFailure.Call(reason)
  }
}

class SyntheticOverviewHostDiagnosticsDouble {
  __New() {
    this.Entries := []
    this.FailWrites := false
    this.OnWrite := 0
  }

  Write(stage, details, startedAt, level) {
    if (this.FailWrites)
      throw Error("Private sink failure C:\Private\logs.txt")
    this.Entries.Push(Map("stage", stage, "details", details, "startedAt", startedAt, "level", level))
    if (IsObject(this.OnWrite))
      this.OnWrite.Call()
  }
}

class SyntheticOverviewHostAnyFailureDiagnostics {
  Write(*) {
    throw Map("private", "Private diagnostic failure")
  }
}

class SyntheticOverviewHostDimDouble {
  __New(windowHwnd) {
    this.Hwnd := windowHwnd
    this.DestroyCount := 0
  }

  Destroy() {
    this.DestroyCount += 1
  }
}

class SyntheticOverviewTransitionDouble {
  __New(host, bounds) {
    this.Host := host, this.Bounds := bounds, this.Ids := [], this.Frames := []
    for idx, rect in bounds
      this.Ids.Push(190000 + idx)
    this.Anchor := this.Ids[this.Ids.Length], this.Polls := 0, this.Closed := 0, this.FailFence := false
  }
  GetHwnds() => this.Ids
  GetAnchor() => this.Anchor
  RepairAfterFocus(focusHwnd) => this.RepairedFocus := focusHwnd
  Close() => this.Closed += 1
  Show() {
    this.WasInternalBeforeShow := true
    for windowHwnd in this.Ids
      this.WasInternalBeforeShow := this.WasInternalBeforeShow && this.Host.IsInternalWindow(windowHwnd)
    return true
  }
  Animate(fromAlpha, toAlpha, durationMs) {
    this.Frames.Push(fromAlpha ":" toAlpha ":" durationMs)
    return true
  }
  GetCoverageReady() {
    if (this.FailFence)
      throw Error("Test projection failed")
    this.Polls += 1
    return this.Polls >= 2
  }
}

class SyntheticOverviewHostTestAdapter extends WindowsSyntheticWorkspaceOverviewHost {
  MotionEnabled := true
  ViewVisible := true
  ElapsedMs := 0
  BreakReason := ""
  _useTransitionMotion() => this.MotionEnabled
  _isTransitionViewVisible(windowHwnd) => this.ViewVisible
  Flushes := 0
  _flushComposition() => this.Flushes += 1
  _prepareZoomCover(bounds, workspaceId, milliseconds, readWarmFrame) => this.ZoomPreparedAt := this.ElapsedMs
  _createTransitionLayer(bounds) {
    this.TestLayer := SyntheticOverviewTransitionDouble(this, bounds)
    if (this.BreakReason = "hide-while-creating")
      this.Hide()
    return this.TestLayer
  }
  _waitTransitionFrame() {
    this.ElapsedMs += 10
    switch this.BreakReason {
      case "focus": this.ForegroundHwnd := 78000
      case "display": this._transition.DisplayCallback.Call()
      case "timeout": this.ElapsedMs += 2000
      case "anchor": this.TestLayer.Anchor := 0
      case "failure": this.TestLayer.FailFence := true
    }
  }
  __New(view, renderer:="legacy") {
    this.View := view
    this.CreatedDims := []
    this.Commands := []
    this.FailDiagnosticClock := false
    super.__New(SyntheticOverviewHostMonitorDouble(), this._makeView.Bind(this), renderer)
  }

  _makeView(settings) {
    this.FactoryCalls := this.HasProp("FactoryCalls") ? this.FactoryCalls + 1 : 1
    ; A hotkey that runs while the real WebView2 creation waits (Promise.await lets other threads run).
    if (this.HasProp("DuringCreation") && IsObject(this.DuringCreation)) {
      callback := this.DuringCreation
      this.DuringCreation := 0
      callback.Call()
    }
    return this.View
  }

  GetDiagnosticTimeMs() {
    if (this.FailDiagnosticClock)
      throw Error("Private clock failure C:\Private\clock.txt")
    return 12345678900 + this.ElapsedMs
  }

  _createDimLayer(monitor) {
    dimLayer := SyntheticOverviewHostDimDouble(11000 + this.CreatedDims.Length)
    this.CreatedDims.Push(dimLayer)
    return dimLayer
  }

  _readAsset(assetName, *) {
    return Buffer(4, 0)
  }

  _makeResourceResponse(core, bytes, mimeType, statusCode) {
    return Map("mimeType", mimeType, "statusCode", statusCode)
  }

  HandleCommand(commandName, payload, viewMonitor:=0) {
    this.Commands.Push(Map("name", commandName, "payload", payload, "viewMonitor", viewMonitor))
    return Map("ok", true, "requestId", payload.Get("requestId", ""), "modelRevision", 7)
  }
}

class SyntheticOverviewMultiHostTestAdapter extends SyntheticOverviewHostTestAdapter {
  __New(view, renderer:="legacy") {
    super.__New(view, renderer)
    this.PeerView := SyntheticOverviewHostWebViewDouble()
    this.PeerView.Hwnd := 20001
    this.ForegroundHwnd := 0
  }

  _createPeerHost() => SyntheticOverviewHostTestAdapter(this.PeerView, this._renderer)

  _foregroundHwnd() => this.ForegroundHwnd
}

class SyntheticOverviewHostAnyFailureClockAdapter extends SyntheticOverviewHostTestAdapter {
  GetDiagnosticTimeMs() {
    throw Map("private", "Private clock failure")
  }
}

class SyntheticWorkspacesOverviewHostTests {
  T49_BlackBarrierCoversBothDisplaysAndTheCommittedRevealSurvivesLogicalHide() {
    host := SyntheticOverviewMultiHostTestAdapter(SyntheticOverviewHostWebViewDouble(), "v2")
    try {
      state := Map("modelRevision", 1)
      host.Open(host.HandleCommand.Bind(host), state, false, true)
      host.ForegroundHwnd := host.PeerView.Hwnd
      host.FadeToBlackMs := 180, host.RevealDesktopMs := 240
      Yunit.Assert(host.BeginDesktopTransition())
      layer := host.TestLayer
      Yunit.Assert(layer.Bounds.Length = 2 && layer.Bounds[1]["left"] = -1440 && layer.Bounds[1]["width"] = 1440 && layer.Bounds[2]["height"] = 1040)
      Yunit.Assert(layer.WasInternalBeforeShow && layer.Frames[1] = "0:255:180" && layer.Polls >= 2 && host.GetTransitionAnchor() = layer.Anchor)
      Yunit.Assert(!host.View.HideCount && !host.PeerView.HideCount && host.ForegroundHwnd = host.PeerView.Hwnd)
      settleStart := host.ElapsedMs
      Yunit.Assert(host.FinishDesktopTransition(true) && layer.Frames[2] = "255:0:240" && host.GetTransitionAnchor() = 0)
      Yunit.Assert(host.ElapsedMs - settleStart >= host.RevealSettleMs && host.Flushes = 2, "the cover stays until the moved windows drew themselves")
      endTimer := host._transition.EndTimer
      host.Hide(true)
      Yunit.Assert(host.View.HideCount = 1 && host.PeerView.HideCount = 1 && !layer.Closed && host.IsInternalWindow(layer.Anchor))
      host.Open(host.HandleCommand.Bind(host), state, false, true)
      Yunit.Assert(layer.Closed = 1 && !host.IsInternalWindow(layer.Anchor) && host.BeginDesktopTransition(), "warm reopen releases the previous group")
      layer := host.TestLayer
      endTimer.Call()
      Yunit.Assert(!layer.Closed && host.GetTransitionAnchor() = layer.Anchor, "an old callback cannot destroy the next transition")
      host.Close()
      Yunit.Assert(layer.Closed = 1 && !host.IsInternalWindow(layer.Anchor) && !host.GetTransitionAnchor())
    } finally host.Close()
  }

  T49b_TheCoverFadesInOverTheEndOfALongZoomAndAfterAShortOne() {
    host := SyntheticOverviewMultiHostTestAdapter(SyntheticOverviewHostWebViewDouble(), "v2")
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 1), false)
      host.ForegroundHwnd := host.View.Hwnd
      host.DesktopTransitionMode := "zoom", host.FadeToBlackMs := 180, host.RevealDesktopMs := 100
      Yunit.Assert(host.BeginDesktopTransition("space-a"))
      layer := host.TestLayer
      Yunit.Assert(layer.Frames[1] = "0:255:60", "the cover fades in fast after the zoom")
      coveredAt := host.ElapsedMs - host.ZoomPreparedAt
      Yunit.Assert(coveredAt >= 120 && coveredAt < 180, "the cover starts 60 ms before a long zoom ends: " coveredAt)
      Yunit.Assert(host.FinishDesktopTransition(false) && layer.Frames[2] = "255:0:100" && host.Flushes = 0, "a refused change does not wait for windows")
      host.Close()
      host := SyntheticOverviewMultiHostTestAdapter(SyntheticOverviewHostWebViewDouble(), "v2")
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 1), false)
      host.ForegroundHwnd := host.View.Hwnd
      host.DesktopTransitionMode := "zoom", host.FadeToBlackMs := 100
      Yunit.Assert(host.BeginDesktopTransition("space-a") && host.ElapsedMs - host.ZoomPreparedAt >= 100, "a short zoom ends before the cover shows")
    } finally host.Close()
  }

  ; WebView2 gives no script result inside a view command. The view sends the map before its exit command, and the host never waits for the view there.
  T49c_TheViewSendsTheExitMapBeforeItsCommand() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewMultiHostTestAdapter(view, "v2")
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 1, "isOpen", true, "overviewSessionId", 4, "workspaces", [Map("id", "space-a", "color", "#336699", "windows", [])]), false)
      Yunit.Assert(!view.Callbacks["ProvideExitMap"].Call(view, "3|space-a|2x1:AAAAAAAAAAA="), "a map from an old overview session is refused")
      Yunit.Assert(!view.Callbacks["ProvideExitMap"].Call(view, "4|space-a|2x1:<script>"), "a map must be base64")
      Yunit.Assert(view.Callbacks["ProvideExitMap"].Call(view, "4|space-a|2x1:AAAAAAAAAAA="))
      bounds := [Map("key", host._viewMonitorKey)]
      before := view.Statements.Length
      WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth += 1
      try WindowsSyntheticWorkspaceOverviewHost.Prototype._prepareZoomCover.Call(host, bounds, "space-a", 150, 0)
      finally WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth -= 1
      Yunit.Assert(bounds[1].Get("zoomFrame", "") = "2x1:AAAAAAAAAAA=" && bounds[1]["transitionColor"] = "#336699", "the cover uses the map that the view sent")
      Yunit.Assert(view.Statements.Length = before + 1 && InStr(view.Statements[-1], "playExitMotion") && InStr(view.Statements[-1], "150"), "the view zoom starts without a wait for a result")
      bounds := [Map("key", host._viewMonitorKey)]
      WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth += 1
      try WindowsSyntheticWorkspaceOverviewHost.Prototype._prepareZoomCover.Call(host, bounds, "space-a", 150, 0)
      finally WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth -= 1
      Yunit.Assert(!bounds[1].Has("zoomFrame") && !InStr(view.Statements[-1], "prepareExitMotion"), "a map is used once, and the host does not ask the view inside a command")
    } finally host.Close()
  }

  T50_RefusalAndReducedMotionKeepTheRealBlackFrameBoundary() {
    host := SyntheticOverviewMultiHostTestAdapter(SyntheticOverviewHostWebViewDouble(), "v2")
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 1), false)
      host.ForegroundHwnd := host.View.Hwnd
      host.MotionEnabled := false
      Yunit.Assert(host.BeginDesktopTransition())
      layer := host.TestLayer
      Yunit.Assert(layer.Bounds.Length = 2 && layer.Frames[1] = "0:255:0" && layer.Polls >= 2, "one overview still covers every physical monitor")
      Yunit.Assert(host.FinishDesktopTransition(false) && layer.Frames[2] = "255:0:0" && layer.Closed = 1 && !host.View.HideCount && host._isOpen)
      host.MotionEnabled := true
      host.FadeToBlackMs := 0, host.RevealDesktopMs := 0
      Yunit.Assert(host.BeginDesktopTransition())
      layer := host.TestLayer
      host.Hide(true)
      Yunit.Assert(!host._isOpen && host.GetTransitionAnchor() = layer.Anchor && layer.Frames.Length = 1, "clean close keeps black during focus restoration")
      Yunit.Assert(host.FinishDesktopTransition(true) && layer.Frames[2] = "255:0:0" && layer.Closed = 1 && !host.GetTransitionAnchor())
    } finally host.Close()
  }

  T51_MissingCoverageTimeoutFocusLossAndMonitorChangesCannotPass() {
    host := SyntheticOverviewMultiHostTestAdapter(SyntheticOverviewHostWebViewDouble(), "v2")
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 1), false)
      host.ForegroundHwnd := host.View.Hwnd
      host.ViewVisible := false
      Yunit.Assert(!host.BeginDesktopTransition() && !host.HasOwnProp("TestLayer"))
      host.ViewVisible := true
      for reason in ["focus", "display", "timeout", "anchor", "failure"] {
        host.ForegroundHwnd := host.View.Hwnd
        host.BreakReason := reason
        Yunit.Assert(!host.BeginDesktopTransition() && host.LastError != "" && host.TestLayer.Closed = 1 && !host.View.HideCount && !host._transition, reason)
      }
      host.BreakReason := ""
      host.ForegroundHwnd := host.View.Hwnd
      Yunit.Assert(host.BeginDesktopTransition())
      Yunit.Assert(!host.RepairTransitionAfterFocus(90001) && !host.TestLayer.HasOwnProp("RepairedFocus"))
      host.ForegroundHwnd := 90001
      Yunit.Assert(host.RepairTransitionAfterFocus(90001) && host.TestLayer.RepairedFocus = 90001)
      host.TestLayer.Anchor := 0
      Yunit.Assert(host.GetTransitionAnchor() = -1, "losing an active curtain must not look like no transition")
      host.TestLayer.Anchor := host.TestLayer.Ids[2]
      host._transition.DisplayCallback.Call()
      Yunit.Assert(!host.RepairTransitionAfterFocus(90001) && host.GetTransitionAnchor() = -1)
      host.Hide()
      Yunit.Assert(!host.GetTransitionAnchor() && host.TestLayer.Closed = 1)
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 1), false)
      host.ForegroundHwnd := host.View.Hwnd, host.BreakReason := "hide-while-creating"
      Yunit.Assert(!host.BeginDesktopTransition() && host.TestLayer.Closed = 1 && !host.TestLayer.Frames.Length && !host._transition)
    } finally host.Close()
  }

  T_WarmOpenAndHideDoNotWaitForRendererAcknowledgement() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    host._renderer := "v2"
    try {
      state := Map("modelRevision", 1, "overviewSessionId", 1)
      host.Open(host.HandleCommand.Bind(host), state, false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      host.Hide()
      opening := SyntheticOverviewHostPromiseDouble()
      firstStatement := view.Statements.Length + 1
      view.NextPromise := opening
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 2, "overviewSessionId", 2), false)
      Yunit.assert(opening.ThenCount = 1 && opening.AwaitCount = 0 && InStr(view.Statements[firstStatement], "setMotion") && InStr(view.Statements[firstStatement + 1], "prepareOpen"), "the motion choice reaches the view before the opening zoom")
      host.Hide()
      Yunit.assert(view.HideCount = 2 && !opening.Resolve("true"), "a late reply cannot change the closed view")
    } finally host.Close()
  }

  T01_PointerMonitorBoundsAndOtherMonitorDimLayer() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7))
      Yunit.assert(view.ShowOptions = "x-1440 y0 w1440 h900", "overview must use the full pointer monitor bounds, including the taskbar area and negative origins")
      Yunit.assert(host.CreatedDims.Length = 1, "only other monitors receive dim layers")
      Yunit.assert(host.IsInternalWindow(view.Hwnd) && host.IsInternalWindow(host.CreatedDims[1].Hwnd), "overview and dim windows must be internal")
      Yunit.assert(host.GetHostHwnd() = view.Hwnd, "input ownership must be able to check the overview HWND")
    } finally host.Close()
  }

  T02_DisabledDimSettingDoesNotCreateLayers() {
    host := SyntheticOverviewHostTestAdapter(SyntheticOverviewHostWebViewDouble())
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      Yunit.assert(host.CreatedDims.Length = 0, "disabled dim setting must not create a layer")
    } finally host.Close()
  }

  T30_AllMonitorViewsUseOwnBoundsAndSharedState() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewMultiHostTestAdapter(view)
    peerView := host.PeerView
    state := Map("modelRevision", 7, "commandRevision", 3)
    reply := Map("ok", true, "requestId", "sample-state", "state", state)
    try {
      host.Open((*) => reply, state, true, true)
      Yunit.assert(view.ShowOptions = "x-1440 y0 w1440 h900" && peerView.ShowOptions = "NA x0 y0 w1800 h1040", "only the pointer monitor may activate")
      Yunit.assert(host.CreatedDims.Length = 0 && host.IsInternalWindow(peerView.Hwnd))
      view.Control.wv.Emit("DOMContentLoaded", {})
      peerView.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(InStr(view.Statements[1], '"previewMonitor"') && InStr(view.Statements[1], '"width":1440'))
      Yunit.assert(InStr(peerView.Statements[1], '"previewMonitor"') && InStr(peerView.Statements[1], '"width":1800'))
      primaryResponse := jsongo.Parse(view.Callbacks["GetWorkspaceOverviewState"].Call(view))
      peerResponse := jsongo.Parse(peerView.Callbacks["GetWorkspaceOverviewState"].Call(peerView))
      Yunit.assert(primaryResponse["state"]["previewMonitor"]["left"] = -1440 && peerResponse["state"]["previewMonitor"]["height"] = 1040)
      Yunit.assert(peerResponse["state"]["commandRevision"] = 3 && !state.Has("previewMonitor"), "view context cannot change the shared state")
      host.SendState(Map("modelRevision", 8, "commandRevision", 4))
      host.SendActivity(Map("sequence", 1))
      host.SendDiagnostics(Map("sequence", 2))
      Yunit.assert(view.Statements.Length = 4 && peerView.Statements.Length = 4, "each view gets all shared update channels")
      host.ForegroundHwnd := peerView.Hwnd
      Yunit.assert(host.IsForeground() && host.SendInput("north", "w"))
      Yunit.assert(view.Statements.Length = 4 && peerView.Statements.Length = 5 && InStr(peerView.Statements[5], 'receiver.input("north","w")'))
      host.Hide()
      Yunit.assert(view.HideCount = 1 && peerView.HideCount = 1 && !host.IsForeground())
      host.Open((*) => reply, state, false)
      Yunit.assert(peerView.DestroyCount = 1 && !host.IsInternalWindow(peerView.Hwnd), "return to pointer mode retires the peer")
    } finally host.Close()
    Yunit.assert(view.DestroyCount = 1 && peerView.DestroyCount = 1)
  }

  T31_AllMonitorOpenFailureReleasesThePartialViews() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewMultiHostTestAdapter(view)
    view.FailShow := true
    caughtError := 0
    try host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false, true)
    catch Error as openError
      caughtError := openError
    Yunit.assert(IsObject(caughtError) && host.PeerView.DestroyCount = 1 && view.DestroyCount = 1)
    Yunit.assert(host.GetHostHwnd() = 0 && !host.IsInternalWindow(host.PeerView.Hwnd))
  }

  T03_BridgeExposesOnlyTypedCommandsAndRemovesBroadObjects() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      Yunit.assert(view.Callbacks.Count = 6, "bridge must expose only the six typed command callbacks")
      for commandName in WindowsSyntheticWorkspaceOverviewHost.COMMANDS
        Yunit.assert(view.Callbacks.Has(commandName), "every canonical callback must be available")
      Yunit.assert(view.Control.wv.RemovedObjects.Has("gui") && view.Control.wv.RemovedObjects.Has("global"), "vendor GUI and global proxies must not remain exposed")
      Yunit.assert(view.Control.wv.ClearedHosts[1] = "ahk.localhost", "the broad project folder mapping must be removed")
      Yunit.assert(view.Control.Routes.Count = 3 && view.Control.Routes["/overview.html"]["host"] = "workspace-overview.invalid", "only overview assets use the dedicated origin")
    } finally host.Close()
  }

  T33_ThumbnailDeliveryIsScopedSeparateAndClearedOnHide() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewMultiHostTestAdapter(view)
    peer := host.PeerView
    card := Map("runtimeRecordId", "runtime-7", "thumbnailMode", "resize", "geometry", Map("left", -720, "top", 20, "width", 80, "height", 80))
    state := Map("overviewSessionId", 4, "modelRevision", 7, "commandRevision", 3, "workspaces", [Map("windows", [card])])
    jpeg := "data:image/jpeg;base64,/9j/AAAA"
    try {
      host.Open(host.HandleCommand.Bind(host), state, false, true)
      monitors := host.GetVisiblePreviewMonitors()
      Yunit.assert(monitors.Length = 2 && monitors[1]["left"] = -1440 && monitors[2]["left"] = 0)
      monitors[1]["left"] := -1
      Yunit.assert(host.GetVisiblePreviewMonitors()[1]["left"] = -1440, "visible geometry is detached")
      Yunit.assert(!host.SendThumbnail(3, "runtime-7", 6, jpeg) && !host.SendThumbnail(4, "runtime-7", 6, "https://bad.invalid/image.jpeg"))
      Yunit.assert(host.SendThumbnail(4, "runtime-7", 6, jpeg))
      view.Control.wv.Emit("DOMContentLoaded", {})
      peer.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(view.Statements.Length = 2 && InStr(view.Statements[1], "receiver.receiveState(") && !InStr(view.Statements[1], "base64") && InStr(view.Statements[2], "receiver.receiveThumbnail("))
      Yunit.assert(peer.Statements.Length = 1, "the right monitor must not receive the left card's image")
      host.SendThumbnail(4, "runtime-7", 5, jpeg)
      host.SendThumbnail(4, "runtime-7", 6, jpeg)
      Yunit.assert(view.Statements.Length = 2, "older and duplicate frames do not send again")
      card["geometry"]["left"] := 20
      host.SendState(state)
      Yunit.assert(view.Statements.Length = 3 && peer.Statements.Length = 3 && InStr(peer.Statements[3], "receiver.receiveThumbnail("), "a card arriving on a peer gets its in-memory frame")
      host.SendThumbnail(4, "runtime-7", 7, "")
      Yunit.assert(peer.Statements.Length = 4 && InStr(peer.Statements[4], '"dataUri":""'), "clear is separate from view state")
      host.Hide()
      Yunit.assert(InStr(peer.Statements[5], "receiver.clearThumbnails(4)") && host.GetVisiblePreviewMonitors().Length = 0)
      Yunit.assert(!host.SendThumbnail(4, "runtime-7", 8, jpeg), "a hidden session does not allow image delivery")
    } finally host.Close()
  }

  ; OverviewMotion=off: no zoom and no fades, and the view gets "off" for its own animations.
  T33b_MotionOffTurnsEveryTransitionOff() {
    host := WindowsSyntheticWorkspaceOverviewHost(0, 0, "..\ui-v2")
    try {
      host.MotionMode := "off"
      host.DesktopTransitionMode := "zoom"
      Yunit.assert(!host._useTransitionMotion() && host._openZoomMs() = 0 && host._motionArgument() = "`"off`"", "off turns the zoom and fades off")
      host.MotionMode := "on"
      Yunit.assert(host._useTransitionMotion() && host._motionArgument() = "true", "on always animates")
    } finally host.Close()
  }

  T34_V2UsesOnlyFixedAssetsAndPassesTrustedMonitorForResize() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewMultiHostTestAdapter(view, "v2")
    legacy := WindowsSyntheticWorkspaceOverviewHost(0, 0, "..\ui-v2")
    peer := host.PeerView
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7, "isOpen", true, "overviewSessionId", 3), false, true)
      Yunit.assert(view.Callbacks.Count = 14 && peer.Callbacks.Count = 14 && view.Callbacks.Has("ReportEntryMotion") && view.Callbacks.Has("ProvideExitMap") && view.Callbacks.Has("ReportOverviewRefusal") && view.Callbacks.Has("ResizeWorkspaceWindow") && view.Callbacks.Has("StageWorkspaceLayout") && peer.Callbacks.Has("SetWindowOutlineColor") && peer.Callbacks.Has("SetWorkspaceAppearance"))
      Yunit.assert(!peer.Callbacks["SetWorkspaceEditorFocus"].Call(peer, '{"focused":1,"overviewSessionId":2}'))
      Yunit.assert(peer.Callbacks["SetWorkspaceEditorFocus"].Call(peer, '{"focused":1,"overviewSessionId":3}') && IsObject(host._openGroup.EditorHost))
      host.Diagnostics := SyntheticOverviewHostRefusalLog()
      commandCount := host.Commands.Length
      Yunit.assert(view.Callbacks["ReportOverviewRefusal"].Call(view, '{"overviewSessionId":3,"gesture":"move","reason":"tile-too-small"}'), "a UI refusal is logged")
      Yunit.assert(!view.Callbacks["ReportOverviewRefusal"].Call(view, '{"overviewSessionId":3,"gesture":"move","reason":"C:\\Private"}'), "only fixed reason codes are logged")
      Yunit.assert(!view.Callbacks["ReportOverviewRefusal"].Call(view, '{"overviewSessionId":2,"gesture":"move","reason":"other"}'), "a stale session is ignored")
      Yunit.assert(!view.Callbacks["ReportOverviewRefusal"].Call(view, '{"overviewSessionId":3,"gesture":"move","reason":"other","runtimeRecordId":"My title"}'), "only a runtime record id is logged with a refusal")
      Yunit.assert(view.Callbacks["ReportOverviewRefusal"].Call(view, '{"overviewSessionId":3,"gesture":"move","reason":"move-blocked","runtimeRecordId":"runtime-12"}'))
      Yunit.assert(host.Diagnostics.Entries.Length = 2 && host.Diagnostics.Entries[2].details["runtimeRecordId"] = "runtime-12")
      Yunit.assert(host.Diagnostics.Entries[1].stage = "overview.refused" && host.Diagnostics.Entries[1].details["reason"] = "tile-too-small" && host.Diagnostics.Entries[1].details["gesture"] = "move")
      Yunit.assert(host.Commands.Length = commandCount, "a refusal report is not a workspace command")
      host.Diagnostics := 0
      Yunit.assert(host._assetResourcePath("overview.js") == "plugins\SyntheticWorkspaces\ui-v2\overview.js")
      Yunit.assert(legacy._assetResourcePath("overview.js") == "plugins\SyntheticWorkspaces\ui\overview.js")
      Yunit.assert(view.Control.Routes.Count = 3 && peer.Control.Routes.Count = 3, "v2 must not expose extra URLs")
      rejected := {Request: {Uri: WindowsSyntheticWorkspaceOverviewHost.ORIGIN "/ui-v2/overview.js"}, Response: 0}
      peer.Control.wv.Emit("WebResourceRequested", rejected)
      Yunit.assert(rejected.Response["statusCode"] = 403)
      payload := '{"requestId":"resize-peer","previewMonitor":{"key":"left"}}'
      reply := jsongo.Parse(peer.Callbacks["ResizeWorkspaceWindow"].Call(peer, payload))
      command := host.Commands[1]
      Yunit.assert(reply["ok"] && command["name"] = "ResizeWorkspaceWindow" && command["viewMonitor"]["key"] = "right")
      Yunit.assert(command["viewMonitor"]["workHeight"] = 1000 && command["payload"]["previewMonitor"]["key"] = "left", "browser fields cannot replace the sender's work area")
      payload := '{"requestId":"layout-peer","monitorKey":"left"}'
      Yunit.assert(jsongo.Parse(peer.Callbacks["StageWorkspaceLayout"].Call(peer, payload))["ok"])
      command := host.Commands[2]
      Yunit.assert(command["name"] = "StageWorkspaceLayout" && command["viewMonitor"]["key"] = "right" && command["payload"]["monitorKey"] = "left")
      Yunit.assert(host.IsOpenViewWindow(view.Hwnd) && host.IsOpenViewWindow(peer.Hwnd) && !host.IsOpenViewWindow(0))
      host.Hide()
      Yunit.assert(!host.IsOpenViewWindow(view.Hwnd) && !host.IsOpenViewWindow(peer.Hwnd) && !IsObject(host._openGroup.EditorHost))
    } finally host.Close()
  }

  T35_V2ReusesBothMonitorViewsWhenPointerChangesMonitor() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewMultiHostTestAdapter(view, "v2")
    peer := host.PeerView
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7, "overviewSessionId", 1), false, true)
      host.Hide()
      host._monitorBackend.SelectedKey := "right"
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 8, "overviewSessionId", 2), false, true)
      Yunit.assert(view.ShowOptions = "NA x-1440 y0 w1440 h900" && peer.ShowOptions = "x0 y0 w1800 h1040")
      Yunit.assert(host._peerHosts.Has("right") && !view.DestroyCount && !peer.DestroyCount, "pointer focus must not move existing views between monitors")
      host.ForegroundHwnd := peer.Hwnd
      peer.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(host.SendInput("north"))
      Yunit.assert(InStr(peer.Statements[peer.Statements.Length], 'receiver.input("north")'))
    } finally host.Close()
  }

  T36_V2WarmThumbnailsKeepFifoAndRetryOnlyForTheCurrentSession() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view, "v2")
    cards := []
    maxWarm := WindowsSyntheticWorkspaceOverviewHost.WARM_THUMBNAIL_COUNT
    overflowId := "runtime-" (maxWarm + 1)
    Loop maxWarm + 1
      cards.Push(Map("runtimeRecordId", "runtime-" A_Index, "thumbnailMode", "resize", "geometry", Map("left", -720, "top", 20, "width", 80, "height", 80)))
    state := Map("modelRevision", 7, "overviewSessionId", 4, "workspaces", [Map("windows", cards)])
    jpeg := "data:image/jpeg;base64,/9j/AAAA"
    try {
      host.Open(host.HandleCommand.Bind(host), state, false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      Loop maxWarm
        Yunit.assert(host.SendThumbnail(4, "runtime-" A_Index, A_Index, jpeg))
      Yunit.assert(host._warmThumbnailIds.Count = maxWarm && InStr(view.Statements[view.Statements.Length], '"dataUri":'))
      host.Hide()
      Yunit.assert(InStr(view.Statements[view.Statements.Length], "receiver.clearThumbnails(4)") && host._warmThumbnailIds.Count = maxWarm)
      state["overviewSessionId"] := 5
      host.Open(host.HandleCommand.Bind(host), state, false)
      host.SendThumbnail(5, "runtime-1", 1, jpeg)
      warmRef := view.Statements[view.Statements.Length]
      warmAck := view.PendingPromises[view.PendingPromises.Length]
      Yunit.assert(InStr(warmRef, '"reuse":true') && !InStr(warmRef, '"dataUri"'), "warm replay should send only a reference")
      host.SendThumbnail(5, overflowId, maxWarm + 1, jpeg)
      Yunit.assert(host._warmThumbnailIds.Count = maxWarm && !host._warmThumbnailIds.Has("runtime-1"), "successful warm use must not promote the oldest entry")
      host.Hide()
      state["overviewSessionId"] := 6
      host.Open(host.HandleCommand.Bind(host), state, false)
      beforeStaleAck := view.Statements.Length
      Yunit.assert(!warmAck.Resolve("false") && view.Statements.Length = beforeStaleAck, "a late miss must not send data to a new session")
      host.SendThumbnail(6, overflowId, maxWarm + 1, jpeg)
      Yunit.assert(InStr(view.Statements[view.Statements.Length], '"reuse":true'))
      ack := view.PendingPromises[view.PendingPromises.Length]
      beforeMiss := view.Statements.Length
      Yunit.assert(ack.Resolve("false") && view.Statements.Length = beforeMiss + 1)
      Yunit.assert(InStr(view.Statements[view.Statements.Length], '"dataUri":') && !InStr(view.Statements[view.Statements.Length], '"reuse"'))
      host.SendThumbnail(6, overflowId, maxWarm + 1, "")
      Yunit.assert(!host._warmThumbnailIds.Has(overflowId) && InStr(view.Statements[view.Statements.Length], '"dataUri":""'))
    } finally host.Close()
    Yunit.assert(host._warmThumbnailIds.Count = 0)
  }

  T37_V2ForgetsRevokedImagesOnAllHiddenViews() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewMultiHostTestAdapter(view, "v2")
    peer := host.PeerView
    card := Map("runtimeRecordId", "runtime-7", "thumbnailMode", "resize", "geometry", Map("left", -20, "top", 20, "width", 80, "height", 80))
    state := Map("modelRevision", 7, "overviewSessionId", 4, "workspaces", [Map("windows", [card])])
    try {
      host.Open(host.HandleCommand.Bind(host), state, false, true)
      view.Control.wv.Emit("DOMContentLoaded", {})
      peer.Control.wv.Emit("DOMContentLoaded", {})
      host.SendThumbnail(4, "runtime-7", 6, "data:image/jpeg;base64,/9j/AAAA")
      host.Hide()
      Yunit.assert(host._warmThumbnailIds.Has("runtime-7") && host._peerHosts["right"]._warmThumbnailIds.Has("runtime-7"))
      Yunit.assert(!host.ForgetThumbnail("invalid id", 6) && host.ForgetThumbnail("runtime-7", 6))
      Yunit.assert(!host._warmThumbnailIds.Has("runtime-7") && !host._peerHosts["right"]._warmThumbnailIds.Has("runtime-7"))
      Yunit.assert(InStr(view.Statements[view.Statements.Length], "receiver.forgetThumbnail(") && InStr(peer.Statements[peer.Statements.Length], "receiver.forgetThumbnail("))
    } finally host.Close()
  }

  T39_V2TransportEvictionDoesNotRevokeAValidGeneration() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view, "v2")
    card := Map("runtimeRecordId", "runtime-7", "thumbnailMode", "resize", "geometry", Map("left", -720, "top", 20, "width", 80, "height", 80))
    state := Map("modelRevision", 7, "overviewSessionId", 4, "workspaces", [Map("windows", [card])])
    jpeg := "data:image/jpeg;base64,/9j/AAAA"
    try {
      host.Open(host.HandleCommand.Bind(host), state, false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      host.SendThumbnail(4, "runtime-7", 6, jpeg)
      Loop WindowsSyntheticWorkspaceOverviewHost.THUMBNAIL_CACHE_COUNT
        host.SendThumbnail(4, "offscreen-" A_Index, 6 + A_Index, "")
      Yunit.assert(!host._openGroup.Thumbnails.Has("runtime-7"), "the session transport cache must still be bounded")
      Yunit.assert(host._warmThumbnailIds.Has("runtime-7"), "transport eviction must not revoke a valid decoded generation")
      host.Hide()
      state["overviewSessionId"] := 5
      host.Open(host.HandleCommand.Bind(host), state, false)
      host.SendThumbnail(5, "runtime-7", 6, jpeg)
      Yunit.assert(InStr(view.Statements[view.Statements.Length], '"reuse":true'), "verified replay may reuse a frame that left the transport cache")
      host.SendThumbnail(5, "runtime-7", 7, "")
      Yunit.assert(!host._warmThumbnailIds.Has("runtime-7") && InStr(view.Statements[view.Statements.Length], '"dataUri":""'), "an explicit clear still revokes a frame")
    } finally host.Close()
  }

  T40_V2ReplaysAtMostTwoCachedFramesSeparatelyFromStateAndNeverWhileBusy() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view, "v2")
    cards := []
    Loop 3
      cards.Push(Map("runtimeRecordId", "runtime-" A_Index, "thumbnailMode", "resize", "geometry", Map("left", -720, "top", 20, "width", 80, "height", 80)))
    state := Map("modelRevision", 7, "overviewSessionId", 4, "workspaces", [Map("windows", cards)])
    jpeg := "data:image/jpeg;base64,/9j/AAAA"
    try {
      host.Open(host.HandleCommand.Bind(host), state, false)
      for generation, card in cards
        Yunit.assert(host.SendThumbnail(4, card["runtimeRecordId"], generation, jpeg))
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(!host._sentThumbnailIds.Count && host._thumbnailSyncPending, "state transfer must not replay image bytes inline")
      host.SendActivity(Map("sequence", 1, "busy", true))
      host._flushThumbnailSync()
      Yunit.assert(!host._sentThumbnailIds.Count && !host._thumbnailSyncPending, "a pending replay must wait without polling a busy engine")
      host.SendActivity(Map("sequence", 2, "busy", false))
      Yunit.assert(host._thumbnailSyncPending)
      host._flushThumbnailSync()
      Yunit.assert(host._sentThumbnailIds.Count = 2 && host._thumbnailSyncPending)
      host._flushThumbnailSync()
      Yunit.assert(host._sentThumbnailIds.Count = 3 && !host._thumbnailSyncPending)
      host.SendState(state)
      host.Hide()
      host._flushThumbnailSync()
      Yunit.assert(!host._thumbnailSyncPending && !host._sentThumbnailIds.Count, "a closed view must not deliver the queued image replay")
    } finally host.Close()
  }

  T04_ExternalNavigationFramesNewWindowsAndDownloadsAreBlocked() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      externalArgs := {Uri: "https://example.com/", Cancel: false}
      view.Control.wv.Emit("NavigationStarting", externalArgs)
      Yunit.assert(externalArgs.Cancel, "external navigation must be cancelled")
      pageArgs := {Uri: WindowsSyntheticWorkspaceOverviewHost.PAGE_URL, Cancel: false}
      view.Control.wv.Emit("NavigationStarting", pageArgs)
      Yunit.assert(!pageArgs.Cancel, "the exact local overview page must be allowed")
      frameArgs := {Cancel: false}
      view.Control.wv.Emit("FrameNavigationStarting", frameArgs)
      newWindowArgs := {Handled: false}
      view.Control.wv.Emit("NewWindowRequested", newWindowArgs)
      downloadArgs := {Cancel: false, Handled: false}
      view.Control.wv.Emit("DownloadStarting", downloadArgs)
      Yunit.assert(frameArgs.Cancel && newWindowArgs.Handled && downloadArgs.Cancel && downloadArgs.Handled, "frames, popups and downloads must not open external content")
    } finally host.Close()
  }

  T05_StateWaitsForDocumentAndUsesJsonSafeScriptArguments() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      state := Map("modelRevision", 7, "title", 'A "quoted" title </script>')
      host.Open(host.HandleCommand.Bind(host), state, false)
      Yunit.assert(view.Statements.Length = 0, "state must wait until the overview document is ready")
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(view.Statements.Length = 1 && InStr(view.Statements[1], '\"quoted\"'), "state must be serialized as JSON, not inserted as raw JavaScript")
      Yunit.assert(host.SendInput("confirm") && InStr(view.Statements[2], 'input("confirm")'), "native input must enter the same frontend action path")
    } finally host.Close()
  }

  T06_CommandPayloadsAreParsedAndRepliesAreStructuredJson() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      result := jsongo.Parse(view.Callbacks["MoveWorkspaceWindow"].Call(view, '{"requestId":"drop-1","basedOnRevision":7,"runtimeRecordId":"runtime-3"}'))
      Yunit.assert(result["ok"] && result["requestId"] = "drop-1", "host command response must preserve the request ID")
      Yunit.assert(host.Commands[1]["payload"]["runtimeRecordId"] = "runtime-3", "structured runtime identity must reach the controller")
      invalidResult := jsongo.Parse(view.Callbacks["MoveWorkspaceWindow"].Call(view, "[1,2]"))
      Yunit.assert(!invalidResult["ok"] && invalidResult["modelRevision"] = 7 && host.Commands.Length = 1, "non-object payload must fail without reaching the controller")
    } finally host.Close()
  }

  T07_CommandFromAnExternalSourceIsRejected() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.Control.wv.Source := "https://example.com/"
      result := jsongo.Parse(view.Callbacks["SwitchWorkspace"].Call(view, "{}"))
      Yunit.assert(!result["ok"] && !host.Commands.Length, "an external page must not invoke a workspace command")
    } finally host.Close()
  }

  T08_HideAndCloseRemoveLayersCallbacksTimersAndController() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7))
    dimLayer := host.CreatedDims[1]
    host.Hide()
    Yunit.assert(dimLayer.DestroyCount = 1 && !host.IsInternalWindow(dimLayer.Hwnd), "hide must remove every dim layer")
    Yunit.assert(!host.SendInput("confirm") && !host.IsForeground(), "hidden overview must not own input")
    host.Close()
    host.Close()
    Yunit.assert(view.DestroyCount = 1 && view.Control.wvc.CloseCount = 1, "final close must close the WebView controller and destroy its GUI exactly once")
    Yunit.assert(view.Callbacks.Count = 0 && view.Control.wv.RemovedEvents.Length = 6, "final close must unregister callbacks and native browser events")
    Yunit.assert(host.GetHostHwnd() = 0 && !host.IsInternalWindow(view.Hwnd), "final close must clear internal HWNDs")
  }

  T09_NativeCloseUsesTheControllerCloseCommand() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7, "commandRevision", 3), false)
      Yunit.assert(view.Events["Close"].Call(), "native close must be handled by the overview controller")
      Yunit.assert(host.Commands[1]["name"] = "CloseWorkspaceOverview" && host.Commands[1]["payload"]["basedOnRevision"] = 3, "native close must use the command revision, not the display revision")
    } finally host.Close()
  }

  T41_V2DraftEditsDoNotStartTheNativeHostScopeAndRefusedNativeCloseStaysOpen() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view, "v2")
    counters := Map("started", 0, "finished", 0)
    host.OnCommandStarted := (*) => counters["started"] += 1
    host.OnCommandFinished := (*) => counters["finished"] += 1
    state := Map("modelRevision", 7, "commandRevision", 3, "draftCount", 2)
    handler := (commandName, payload, *) => Map("ok", commandName != "CloseWorkspaceOverview", "state", state, "modelRevision", 7, "requestId", payload.Get("requestId", ""))
    try {
      host.Open(handler, state, false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      for commandName in ["MoveWorkspaceWindow", "ResizeWorkspaceWindow", "StageWorkspaceLayout"]
        Yunit.assert(jsongo.Parse(view.Callbacks[commandName].Call(view, '{"requestId":"draft-edit"}'))["ok"])
      Yunit.assert(!counters["started"] && !counters["finished"])
      Yunit.assert(!jsongo.Parse(view.Callbacks["CloseWorkspaceOverview"].Call(view, '{"requestId":"apply"}'))["ok"])
      Yunit.assert(counters["started"] = 1 && counters["finished"] = 1)
      Yunit.assert(view.Events["Close"].Call() && host._isOpen && InStr(view.Statements[view.Statements.Length], '"draftCount":2'))
    } finally host.Close()
  }

  T10_FailedOpenUsesTheSameCleanupPath() {
    view := SyntheticOverviewHostWebViewDouble()
    view.FailShow := true
    host := SyntheticOverviewHostTestAdapter(view)
    caughtError := 0
    try host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7))
    catch Error as openError
      caughtError := openError
    Yunit.assert(IsObject(caughtError) && view.DestroyCount = 1 && host.GetHostHwnd() = 0, "failed opening must close the partial WebView and clear its HWND")
    Yunit.assert(host.CreatedDims[1].DestroyCount = 1, "failed opening must remove partial dim layers")
  }

  T11_NativeTimerIsCancelledByHide() {
    host := SyntheticOverviewHostTestAdapter(SyntheticOverviewHostWebViewDouble())
    timerState := Map("calls", 0)
    callback := (*) => timerState["calls"] += 1
    try {
      host.Schedule(callback, 100)
      host.Hide()
      Sleep(150)
      Yunit.assert(timerState["calls"] = 0, "hiding must cancel an outstanding update timer")
    } finally host.Close()
  }

  T12_NativeIconConversionUsesPngDataWithoutChangingTheSourceIcon() {
    host := SyntheticOverviewHostTestAdapter(SyntheticOverviewHostWebViewDouble())
    try {
      iconHandle := DllCall("LoadIconW", "Ptr", 0, "Ptr", 32512, "Ptr")
      iconData := host.ResolveIcon(Map("icon", iconHandle))
      Yunit.assert(InStr(iconData, "data:image/png;base64,iVBORw0KGgo") = 1, "app icons must be encoded as PNG data instead of exposing a path or handle to JavaScript")
      Yunit.assert(iconData = host.ResolveIcon(Map("icon", iconHandle)), "icon conversion must use the cache")
      copiedIcon := DllCall("CopyIcon", "Ptr", iconHandle, "Ptr")
      Yunit.assert(copiedIcon != 0, "encoding must not destroy the source icon")
      if (copiedIcon)
        DllCall("DestroyIcon", "Ptr", copiedIcon)
    } finally host.Close()
  }

  T38_V2ExtractsAndEncodesANative48PixelIcon() {
    backend := WindowsSyntheticWorkspaceWindowBackend(0, 0, 0, 0, 0, 0, 48)
    host := SyntheticOverviewHostTestAdapter(SyntheticOverviewHostWebViewDouble(), "v2")
    try {
      iconHandle := backend._readCachedIcon(A_AhkPath)
      Yunit.assert(iconHandle && iconHandle = backend._readCachedIcon(A_AhkPath), "v2 must own and cache one app icon handle")
      iconData := host.ResolveIcon(Map("icon", iconHandle))
      Yunit.assert(InStr(iconData, "data:image/png;base64,iVBORw0KGgo") = 1)
      pngBase64 := SubStr(iconData, InStr(iconData, ",") + 1)
      byteCount := 0
      Yunit.assert(DllCall("Crypt32\CryptStringToBinaryW", "WStr", pngBase64, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &byteCount, "Ptr", 0, "Ptr", 0))
      bytes := Buffer(byteCount, 0)
      Yunit.assert(DllCall("Crypt32\CryptStringToBinaryW", "WStr", pngBase64, "UInt", 0, "UInt", 1, "Ptr", bytes, "UInt*", &byteCount, "Ptr", 0, "Ptr", 0))
      Yunit.assert(byteCount >= 24 && NumGet(bytes, 16, "UInt") = 0x30000000 && NumGet(bytes, 20, "UInt") = 0x30000000, "the PNG must contain a real 48 by 48 raster")
    } finally {
      host.Close()
      backend.Close()
    }
  }

  OverviewPngCacheSurvivesHideAndStaysBounded() {
    host := SyntheticOverviewHostTestAdapter(SyntheticOverviewHostWebViewDouble(), "v2")
    counts := Map()
    host.DefineProp("_encodeIcon", {Call: (host, handle) => (counts[handle] := counts.Get(handle, 0) + 1, "png:" handle)})
    try {
      Yunit.Assert(host.ResolveIcon(Map("icon", 1)) = "png:1")
      host.Hide()
      Yunit.Assert(host.ResolveIcon(Map("icon", 1)) = "png:1" && counts[1] = 1, "hiding must keep the PNG cache")
      loop WindowsSyntheticWorkspaceOverviewHost.ICON_CACHE_COUNT
        host.ResolveIcon(Map("icon", A_Index + 1))
      Yunit.Assert(host._iconsByHandle.Count = WindowsSyntheticWorkspaceOverviewHost.ICON_CACHE_COUNT && !host._iconsByHandle.Has(1), "only the oldest PNG must expire")
      host.ResolveIcon(Map("icon", 1))
      Yunit.Assert(counts[1] = 2 && !host._iconsByHandle.Has(2))
    } finally host.Close()
    Yunit.Assert(!host._iconsByHandle.Count && !host._iconOrder.Length, "closing must clear the cache")
  }

  OverviewPngKeepsAlphaMaskAndOpaqueWhite() {
    host := SyntheticOverviewHostTestAdapter(SyntheticOverviewHostWebViewDouble(), "v2")
    moduleHandle := DllCall("LoadLibraryW", "WStr", "gdiplus.dll", "Ptr")
    startup := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
    NumPut("UInt", 1, startup)
    token := 0
    Yunit.Assert(DllCall("gdiplus\GdiplusStartup", "Ptr*", &token, "Ptr", startup, "Ptr", 0) = 0)
    icons := []
    try {
      for kind in ["alpha", "mask", "mono"] {
        mask := Buffer(48 * 6, 0)
        xorData := Buffer(48 * (kind = "mono" ? 6 : 48 * 4), 0)
        loop 48 {
          row := A_Index - 1
          loop 48 {
            column := A_Index - 1
            if (column < 16)
              NumPut("UChar", 255, mask, row * 6 + (column >> 3))
            else if (kind = "mono")
              NumPut("UChar", 255, xorData, row * 6 + (column >> 3))
            else {
              pixel := kind = "mask" ? 0x00FFFFFF : column < 32 ? 0xFFFFFFFF : 0x80FF0000
              NumPut("UInt", pixel, xorData, (row * 48 + column) * 4)
            }
          }
        }
        iconHandle := DllCall("User32\CreateIcon", "Ptr", 0, "Int", 48, "Int", 48, "UChar", 1, "UChar", kind = "mono" ? 1 : 32, "Ptr", mask, "Ptr", xorData, "Ptr")
        Yunit.Assert(!!iconHandle)
        icons.Push(iconHandle)
        pixels := SyntheticWorkspacesOverviewHostTests._decodePngSamples(host.ResolveIcon(Map("icon", iconHandle)))
        Yunit.Assert((pixels[1] >> 24) = 0, kind " must keep the transparent area")
        Yunit.Assert(pixels[2] = 0xFFFFFFFF, kind " must keep opaque white")
        if (kind = "alpha")
          Yunit.Assert((pixels[3] >> 24) = 128 && ((pixels[3] >> 16) & 255) >= 254 && !(pixels[3] & 65535), "the red edge must stay red with half opacity: " Format("{:08X}", pixels[3]))
      }
    } finally {
      host.Close()
      for iconHandle in icons
        DllCall("DestroyIcon", "Ptr", iconHandle)
      DllCall("gdiplus\GdiplusShutdown", "Ptr", token)
      DllCall("FreeLibrary", "Ptr", moduleHandle)
    }
  }

  static _decodePngSamples(iconData) {
    pngBase64 := SubStr(iconData, InStr(iconData, ",") + 1)
    byteCount := 0
    Yunit.Assert(pngBase64 != "" && DllCall("Crypt32\CryptStringToBinaryW", "WStr", pngBase64, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &byteCount, "Ptr", 0, "Ptr", 0))
    bytes := Buffer(byteCount)
    Yunit.Assert(DllCall("Crypt32\CryptStringToBinaryW", "WStr", pngBase64, "UInt", 0, "UInt", 1, "Ptr", bytes, "UInt*", &byteCount, "Ptr", 0, "Ptr", 0))
    stream := DllCall("Shlwapi\SHCreateMemStream", "Ptr", bytes, "UInt", byteCount, "Ptr")
    bitmap := 0
    try {
      Yunit.Assert(stream && DllCall("gdiplus\GdipLoadImageFromStream", "Ptr", stream, "Ptr*", &bitmap) = 0)
      samples := []
      for column in [7, 23, 39] {
        argb := 0
        Yunit.Assert(DllCall("gdiplus\GdipBitmapGetPixel", "Ptr", bitmap, "Int", column, "Int", 23, "UInt*", &argb) = 0)
        samples.Push(argb)
      }
      return samples
    } finally {
      if (bitmap)
        DllCall("gdiplus\GdipDisposeImage", "Ptr", bitmap)
      if (stream)
        ObjRelease(stream)
    }
  }

  T13_AssetsUseExactRoutesAndExplicitContentTypes() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      scriptArgs := {Request: {Uri: WindowsSyntheticWorkspaceOverviewHost.ORIGIN "/overview.js"}, Response: 0}
      view.Control.wv.Emit("WebResourceRequested", scriptArgs)
      Yunit.assert(scriptArgs.Response["statusCode"] = 200 && scriptArgs.Response["mimeType"] = "text/javascript", "scripts must have an explicit MIME type for strict browser loading")
      unknownArgs := {Request: {Uri: WindowsSyntheticWorkspaceOverviewHost.ORIGIN "/../config.ini"}, Response: 0}
      view.Control.wv.Emit("WebResourceRequested", unknownArgs)
      Yunit.assert(unknownArgs.Response["statusCode"] = 403, "unknown resource paths must not read other local files")
      hostSource := FileRead(A_ScriptDir "\..\plugins\SyntheticWorkspaces\Windows\OverviewHost.ahk")
      Yunit.assert(InStr(hostSource, "Content-Security-Policy:") && InStr(hostSource, "X-Content-Type-Options: nosniff"), "native resource responses must enforce local-only content and strict types")
    } finally host.Close()
  }

  T14_OpeningReportsCreationAndDocumentReadyTime() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    timings := []
    host.OnTiming := (stage, elapsedMs) => timings.Push(Map("stage", stage, "elapsedMs", elapsedMs))
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      Yunit.assert(timings.Length = 1 && timings[1]["stage"] = "WebView creation" && timings[1]["elapsedMs"] >= 0)
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(timings.Length = 2 && timings[2]["stage"] = "document ready" && timings[2]["elapsedMs"] >= 0)
      host.Hide()
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 8), false)
      Yunit.assert(timings.Length = 2, "opening an existing WebView must not report a new creation")
    } finally host.Close()
  }

  T14c_AnOpenDuringThePrewarmFailsFastAndDoesNotCreateASecondWebView() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view, "v2")
    nestedError := ""
    try {
      host.DuringCreation := () => NestedOverviewOpen(host, &nestedError)
      Yunit.assert(host.Prewarm() && host.FactoryCalls = 1, "the prewarm creates one WebView, also when a hotkey opens the overview during the creation")
      Yunit.assert(InStr(nestedError, "still loading") && !host._isOpen && !host._creatingWebView, "the nested open fails at once: " nestedError)
      Yunit.assert(IsObject(host._webView) && host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false) && host.FactoryCalls = 1 && host._isOpen, "the next open uses the prewarmed WebView")
    } finally host.Close()
  }

  T14b_PrewarmLoadsThePageHiddenSoTheFirstOpenIsQueued() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view, "v2")
    timings := []
    host.OnTiming := (stage, elapsedMs) => timings.Push(stage)
    try {
      Yunit.assert(host.Prewarm() && !host._isOpen, "prewarm creates the WebView without opening the overview")
      Yunit.assert(view.ShowOptions = "", "a prewarmed WebView stays hidden")
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(host._documentReady && !host._isOpen && !host.Prewarm(), "the page loads hidden, and a second prewarm does nothing")
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      created := 0
      queued := 0
      for stage in timings {
        created += stage = "WebView creation"
        queued += stage = "opening state dispatch"
      }
      Yunit.assert(!created && queued = 1, "the first open after a prewarm only sends the state")
    } finally host.Close()
    legacy := SyntheticOverviewHostTestAdapter(SyntheticOverviewHostWebViewDouble())
    try Yunit.assert(!legacy.Prewarm(), "the legacy page is not prewarmed")
    finally legacy.Close()
  }

  T15_FailedTimingReportsDoNotBreakTheOverview() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    host.OnTiming := (stage, elapsedMs) => Integer("invalid timing callback")
    try {
      Yunit.assert(host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false))
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(host._isOpen && host._documentReady && view.Statements.Length > 0)
    } finally host.Close()
  }

  T16_DiagnosticsWaitForDocumentWithoutChangingModelState() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    state := Map("modelRevision", 7, "commandRevision", 3)
    snapshot := Map("sequence", 4, "entries", [])
    try {
      Yunit.assert(host.SendDiagnostics(snapshot) && view.Statements.Length = 0)
      host.Open(host.HandleCommand.Bind(host), state, false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(view.Statements.Length = 2 && InStr(view.Statements[2], "receiver.receiveDiagnostics("))
      Yunit.assert(!InStr(view.Statements[2], "modelRevision") && !InStr(view.Statements[2], "receiveState"))
      Yunit.assert(host._latestState = state && state["modelRevision"] = 7 && state["commandRevision"] = 3)
    } finally host.Close()
  }

  T17_DiagnosticsTimerDoesNotCancelTheModelTimer() {
    host := SyntheticOverviewHostTestAdapter(SyntheticOverviewHostWebViewDouble())
    calls := Map("state", 0, "diagnostics", 0)
    try {
      host.Schedule((*) => calls["state"] += 1, 25)
      host.ScheduleDiagnostics((*) => calls["diagnostics"] += 1, 25)
      Sleep(90)
      Yunit.assert(calls["state"] = 1 && calls["diagnostics"] = 1)
      host.Schedule((*) => calls["state"] += 1, 25)
      host.ScheduleDiagnostics((*) => calls["diagnostics"] += 1, 25)
      host.CancelDiagnostics()
      Sleep(90)
      Yunit.assert(calls["state"] = 2 && calls["diagnostics"] = 1, "cancelling diagnostics must keep the state timer")
    } finally host.Close()
  }

  T18_DeliveryPromisesUseBooleanAcksWithoutWaiting() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    journal := SyntheticOverviewHostDiagnosticsDouble()
    host.Diagnostics := journal
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(host.SendInput("north", "w") && host.SendDiagnostics(Map("sequence", 1)))
      for idx, promise in view.PendingPromises {
        Yunit.assert(promise.ThenCount = 1 && promise.AwaitCount = 0)
        promise.Resolve(idx = 2 ? 1 : "true")
      }
      Yunit.assert(journal.Entries.Length = 0)
      Yunit.assert(InStr(view.Statements[2], 'receiver.input("north","w")'))
      Yunit.assert(InStr(view.Statements[1], "typeof receiver.receiveState") && InStr(view.Statements[1], "!== false"))
    } finally host.Close()
  }

  T19_DeliveryFailuresKeepOnlySafeFixedDetails() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    journal := SyntheticOverviewHostDiagnosticsDouble()
    host.Diagnostics := journal
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      view.PendingPromises[1].Reject(Error("Private title C:\Private\state.txt hwnd=123"))
      Yunit.assert(host.SendInput("confirm"))
      view.PendingPromises[2].Reject(Map("path", "C:\Private\input.txt", "pid", 900))
      Yunit.assert(host.SendDiagnostics(Map("sequence", 1)))
      view.PendingPromises[3].Resolve("false")
      Yunit.assert(journal.Entries.Length = 3 && view.Statements.Length = 3)
      for idx, operation in ["state", "input", "diagnostics"] {
        entry := journal.Entries[idx]
        Yunit.assert(entry["stage"] = "host.delivery" && entry["level"] = "error" && entry["startedAt"] = 12345678900)
        Yunit.assert(entry["details"]["operation"] = operation && entry["details"]["result"] = "failed")
      }
      safeText := jsongo.Stringify(journal.Entries)
      Yunit.assert(!InStr(safeText, "Private") && !InStr(safeText, "hwnd") && !InStr(safeText, "pid"))
    } finally host.Close()
  }

  T20_DispatchAndPromiseAttachmentFailuresRemainNonfatal() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    host.Diagnostics := SyntheticOverviewHostDiagnosticsDouble()
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.FailExecute := true
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(host.SendInput("back") && host.Diagnostics.Entries.Length = 2)
      view.FailExecute := false
      view.FailThen := true
      Yunit.assert(host.SendState(Map("modelRevision", 8)) && host.Diagnostics.Entries.Length = 3)
      Yunit.assert(host._isOpen && host._documentReady)
    } finally host.Close()
  }

  T21_ClockAndJournalFailuresDoNotChangeDelivery() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    host.Diagnostics := SyntheticOverviewHostDiagnosticsDouble()
    host.Diagnostics.FailWrites := true
    host.FailDiagnosticClock := true
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.FailExecute := true
      view.Control.wv.Emit("DOMContentLoaded", {})
      Yunit.assert(host.SendInput("confirm") && host.SendDiagnostics(Map("sequence", 1)))
      view.FailExecute := false
      host.Diagnostics.FailWrites := false
      Yunit.assert(host.SendInput("back"))
      view.PendingPromises[1].Reject(Error("Private rejection"))
      Yunit.assert(host.Diagnostics.Entries.Length = 1 && host.Diagnostics.Entries[1]["startedAt"] = -1)
    } finally host.Close()
  }

  T22_CloseIgnoresLatePromisesAndKeepsTheSharedJournal() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    journal := SyntheticOverviewHostDiagnosticsDouble()
    host.Diagnostics := journal
    host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
    view.Control.wv.Emit("DOMContentLoaded", {})
    host.SendDiagnostics(Map("sequence", 2))
    host.Close()
    view.PendingPromises[1].Reject(Error("Closed renderer"))
    view.PendingPromises[2].Resolve("false")
    Yunit.assert(journal.Entries.Length = 0 && host.Diagnostics = journal)
    Yunit.assert(host._latestDiagnostics = 0 && host._scheduledDiagnosticsCallback = 0)
  }

  T23_DiagnosticsFailureCannotCreateADeliveryLoop() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    journal := SyntheticOverviewHostDiagnosticsDouble()
    snapshot := Map("sequence", 1)
    host.Diagnostics := journal
    journal.OnWrite := () => host.SendDiagnostics(snapshot)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      host.SendDiagnostics(snapshot)
      view.PendingPromises[2].Resolve("false")
      Yunit.assert(view.PendingPromises.Length = 3 && journal.Entries.Length = 1)
      view.PendingPromises[3].Reject(Error("Private repeat"))
      Yunit.assert(journal.Entries.Length = 1 && view.PendingPromises.Length = 3)
      Yunit.assert(host._scheduledCallback = 0 && host._scheduledDiagnosticsCallback = 0)
    } finally host.Close()
  }

  T24_HideCancelsBothTimersButKeepsCachedDiagnostics() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    snapshot := Map("sequence", 5)
    calls := Map("state", 0, "diagnostics", 0)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      host.SendDiagnostics(snapshot)
      host.Schedule((*) => calls["state"] += 1, 25)
      host.ScheduleDiagnostics((*) => calls["diagnostics"] += 1, 25)
      host.Hide()
      Sleep(90)
      Yunit.assert(calls["state"] = 0 && calls["diagnostics"] = 0)
      Yunit.assert(host._latestDiagnostics = snapshot && host._scheduledDiagnosticsCallback = 0)
    } finally host.Close()
  }

  T25_VendorPromiseRejectionIsHandledWithoutAwait() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    host.Diagnostics := SyntheticOverviewHostDiagnosticsDouble()
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.NextPromise := Promise((resolve, reject) => reject(Error("Private vendor rejection C:\Private\promise.txt")))
      view.Control.wv.Emit("DOMContentLoaded", {})
      Sleep(50)
      Yunit.assert(host.Diagnostics.Entries.Length = 1 && host.Diagnostics.Entries[1]["details"]["reason"] = "script-execution-failed")
    } finally host.Close()
  }

  T26_InputUnavailableBeforeDocumentReadyKeepsItsFalseResult() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    host.Diagnostics := SyntheticOverviewHostDiagnosticsDouble()
    try {
      Yunit.assert(!host.SendInput("north", "w"))
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      Yunit.assert(!host.SendInput("north", "w") && view.Statements.Length = 0)
      Yunit.assert(host.Diagnostics.Entries[1]["details"]["reason"] = "overview-closed")
      Yunit.assert(host.Diagnostics.Entries[2]["details"]["reason"] = "document-not-ready")
      Yunit.assert(!host.Diagnostics.Entries[2]["details"].Has("keyId"))
    } finally host.Close()
  }

  T27_ArbitraryDiagnosticThrowsDoNotRejectTheVendorPromiseChain() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostAnyFailureClockAdapter(view)
    host.Diagnostics := SyntheticOverviewHostAnyFailureDiagnostics()
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.NextPromise := Promise((resolve, reject) => reject(Error("Test renderer rejection")))
      view.Control.wv.Emit("DOMContentLoaded", {})
      Sleep(50)
      Yunit.assert(host._isOpen && host._documentReady && host.SendInput("confirm"))
      Yunit.assert(view.PendingPromises[2].Resolve("false") = false)
    } finally host.Close()
  }

  T28_ActivityHasAnIndependentTimerAndCachedDelivery() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    activity := Map("sequence", 1, "busy", true, "phase", "verify", "attempt", 1, "switchingEnabled", true)
    calls := Map("state", 0, "diagnostics", 0, "activity", 0)
    try {
      host.SendActivity(activity)
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      view.Control.wv.Emit("DOMContentLoaded", {})
      foundActivity := false
      for statement in view.Statements
        foundActivity := foundActivity || InStr(statement, "receiveActivity")
      Yunit.assert(foundActivity && host._latestActivity = activity, "activity must be sent from its own cached payload when the document is ready")
      host.Schedule((*) => calls["state"] += 1, 25)
      host.ScheduleDiagnostics((*) => calls["diagnostics"] += 1, 25)
      host.ScheduleActivity((*) => calls["activity"] += 1, 25)
      Sleep(90)
      Yunit.assert(calls["state"] = 1 && calls["diagnostics"] = 1 && calls["activity"] = 1, "activity must not cancel model or journal work")
      host.ScheduleActivity((*) => calls["activity"] += 1, 25)
      host.Hide()
      Sleep(60)
      Yunit.assert(calls["activity"] = 1 && host._latestActivity = activity, "hide cancels activity work but keeps its current payload")
    } finally host.Close()
    Yunit.assert(!host._latestActivity.Count && !host._scheduledActivityCallback, "close clears activity payloads and timers")
  }

  T31_AnEarlyEntryReportLeavesNoFadeTimerBehind() {
    host := SyntheticOverviewHostScopeAdapter(SyntheticOverviewHostWebViewDouble())
    try {
      host._prepareOpenFade(100)
      host._beginOpenFade()
      stepTimer := host._openFadeTimer
      host._startOpenFade()
      Yunit.assert(IsObject(stepTimer) && host._openFadeTimer = stepTimer, "a report before the open ends keeps the one fade timer")
      host._stopOpenFade()
      Yunit.assert(!host._openFadeTimer && !host._openFadeMs)
      host._stepOpenFade()
      Yunit.assert(!host._openFadeMs, "a late step after the fade ended does nothing")
    } finally host.Close()
  }

  T30_BusyEngineGetsACheapRefusalWithoutAScope() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostScopeAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      host._renderer := "v2"
      calls := Map("scope", 0, "command", 0)
      host.OnCommandStarted := () => calls["scope"] += 1
      host._commandCallback := (*) => (calls["command"] += 1, Map("ok", true))
      host.CanRunCommand := () => false
      reply := jsongo.Parse(host._dispatchCommand("FocusWorkspaceWindow", view, '{"requestId":"busy"}'))
      Yunit.assert(!reply["ok"] && reply["requestId"] = "busy" && reply["error"]["code"] = "workspace-busy" && !reply.Has("state"), "a busy engine refuses without a state")
      Yunit.assert(!calls["scope"] && !calls["command"], "the refusal starts no scope, so the repeated requests schedule no work")
      host.CanRunCommand := () => true
      Yunit.assert(jsongo.Parse(host._dispatchCommand("FocusWorkspaceWindow", view, '{"requestId":"busy"}'))["ok"] && calls["command"] = 1, "the same request runs when the engine is free")
    } finally host.Close()
  }

  T29_CommandScopeCoversReplyJsonAndAlwaysEnds() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostScopeAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      host.OnCommandStarted := () => host.ScopeDepth += 1
      host.OnCommandFinished := () => host.ScopeDepth -= 1
      host.CheckScope := true
      reply := jsongo.Parse(host._dispatchCommand("MoveWorkspaceWindow", view, '{"requestId":"scope"}'))
      Yunit.assert(reply["ok"] && host.SerializedInScope && !host.ScopeDepth, "the background-work pause must include JSON construction and end after it")
      host._commandCallback := (*) => Integer("test command failure")
      reply := jsongo.Parse(host._dispatchCommand("MoveWorkspaceWindow", view, '{"requestId":"scope-failure"}'))
      Yunit.assert(!reply["ok"] && !host.ScopeDepth, "a failed command must release the same scope after its error reply")
    } finally host.Close()
  }
}

class SyntheticOverviewHostScopeAdapter extends SyntheticOverviewHostTestAdapter {
  ScopeDepth := 0
  CheckScope := false
  SerializedInScope := false

  _stringify(value) {
    if (this.CheckScope)
      this.SerializedInScope := this.ScopeDepth = 1
    return super._stringify(value)
  }
}

class SyntheticOverviewHostRefusalLog {
  __New() {
    this.Entries := []
  }

  Write(stage, details:=0, startedAt:=-1, level:="debug") {
    this.Entries.Push({stage: stage, details: details, level: level})
  }
}

; Open the overview as a hotkey thread would, and keep its error.
NestedOverviewOpen(host, &message) {
  try host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
  catch Error as openError
    message := openError.Message
}
