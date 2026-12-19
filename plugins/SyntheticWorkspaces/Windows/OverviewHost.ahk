#Include MonitorBackend.ahk
#Include ExeResource.ahk
#Include OverviewTransitionLayer.ahk
#Include ..\..\..\lib\jsongo.ahk
#Include ..\..\..\lib\WebViewToo-main\Lib\WebViewToo.ahk

class WindowsSyntheticWorkspaceOverviewHost {
  static ORIGIN := "https://workspace-overview.invalid"
  static PAGE_URL := "https://workspace-overview.invalid/overview.html"
  static COMMANDS := ["GetWorkspaceOverviewState", "SwitchWorkspace", "FocusWorkspaceWindow", "MoveWorkspaceWindow", "CloseWorkspaceOverview", "SetWorkspaceThumbnailMode"]
  static THUMBNAIL_URI_LIMIT := 349551
  static THUMBNAIL_CACHE_BYTES := 8388608
  static THUMBNAIL_CACHE_COUNT := 256
  static ICON_CACHE_COUNT := 128
  static WARM_THUMBNAIL_COUNT := 48
  FadeToBlackMs := 150
  RevealDesktopMs := 150
  ; "system": no motion when Windows animations are off (and the view follows prefers-reduced-motion). "on": always use the times above.
  MotionMode := "system"
  _openFadeTimer := 0
  _openFadeMs := 0
  _openFadeStartedAt := 0
  _viewLayeredHwnd := 0
  ; After the windows move, apps need a few frames to draw at the new place (more for a window that comes back from minimized). The cover stays this long, so the reveal shows finished windows.
  RevealSettleMs := 30
  ; Zoom: the map zooms first, then the cover fades in over the finished zoom this fast, so two different pictures do not move at the same time.
  static ZOOM_COVER_FADE_MS := 60
  ; From this zoom time on, the cover fades in over the end of the zoom. The eased zoom almost stands still there, so the exit gets more motion for the same time.
  static ZOOM_OVERLAP_FROM_MS := 150
  ; Inside a view command, WebView2 gives no script result: the host must not wait for one.
  static ViewCommandDepth := 0

  __New(monitorBackend:=0, webViewFactory:=0, renderer:="legacy") {
    this._monitorBackend := IsObject(monitorBackend) ? monitorBackend : WindowsSyntheticWorkspaceMonitorBackend()
    this._webViewFactory := webViewFactory
    this._renderer := renderer == "v2" ? "v2" : "legacy"
    this._webView := 0
    this._creatingWebView := false
    this._commandCallback := 0
    this.OnCommandStarted := 0
    this.OnCommandFinished := 0
    this.CanRunCommand := 0
    this._latestState := Map()
    this._previewMonitor := 0
    this._viewMonitorKey := ""
    this._peerHosts := Map()
    this._latestActivity := Map()
    this._scheduledActivityCallback := 0
    this._latestDiagnostics := 0
    this._internalHwnds := Map()
    this._dimLayers := []
    this._transition := 0
    this.DesktopTransitionMode := "fade"
    this._visualsHidden := true
    this._eventTokens := []
    this._callbackNames := []
    this._scheduledCallback := 0
    this._scheduledDiagnosticsCallback := 0
    this._deliveryGeneration := 0
    this._diagnosticsDeliveryFailed := false
    this._iconsByHandle := Map()
    this._iconOrder := []
    this._iconFactory := 0
    this._assetBytes := Map()
    this._gdiplusToken := 0
    this._gdiplusModule := 0
    this._documentReady := false
    this._isOpen := false
    this._openGroup := {Opening: false, NextCloseNumber: 1, ThumbnailSession: 0, Thumbnails: Map(), ThumbnailBytes: 0, WarmThumbnailReader: 0, EditorHost: 0}
    this._ownsThumbnailCache := true
    this._visibleThumbnailIds := Map()
    this._sentThumbnailIds := Map()
    this._warmThumbnailIds := Map()
    this._nextWarmThumbnailOrder := 0
    this._thumbnailScopeCurrent := false
    this._thumbnailSyncPending := false
    this._thumbnailSyncCallback := this._flushThumbnailSync.Bind(this)
    SplitPath(A_LineFile,, &sourceDirectory)
    this._projectDirectory := A_IsCompiled ? A_ScriptDir : sourceDirectory "\..\..\.."
    this.LastError := ""
    this.OnTiming := 0
    this.Diagnostics := 0
    this._openStartedAt := 0
  }

  Open(commandCallback, state, dimOtherMonitors:=true, showOnAllMonitors:=false) {
    if (!IsObject(commandCallback) || !HasMethod(commandCallback, "Call"))
      throw TypeError("Overview host requires a command callback")
    if (!(state is Map))
      throw TypeError("Overview host requires a state Map")
    this._cancelDesktopTransition()
    monitors := this._monitorBackend.ReadMonitors()
    selectedMonitor := this._selectMonitor(monitors)
    this._openGroup.Opening := true
    try {
      sessionId := state.Get("overviewSessionId", 0)
      if (sessionId != this._openGroup.ThumbnailSession) {
        this._clearThumbnailCache()
        this._openGroup.ThumbnailSession := sessionId
      }
      rootMonitor := selectedMonitor
      if (this._renderer = "v2" && showOnAllMonitors) {
        for monitor in monitors {
          if (monitor["key"] == this._viewMonitorKey) {
            rootMonitor := monitor
            break
          }
        }
      }
      rootActive := rootMonitor["key"] == selectedMonitor["key"]
      if (!rootActive)
        this._openView(commandCallback, state, rootMonitor, [], false)
      this._openPeers(commandCallback, state, monitors, rootMonitor["key"], showOnAllMonitors, selectedMonitor["key"])
      if (rootActive)
        this._openView(commandCallback, state, rootMonitor, dimOtherMonitors && !showOnAllMonitors ? monitors : [])
      return true
    } catch Error as openError {
      this.LastError := openError.Message
      commandStarted := this.OnCommandStarted
      commandFinished := this.OnCommandFinished
      this.Close()
      this.OnCommandStarted := commandStarted
      this.OnCommandFinished := commandFinished
      throw openError
    } finally {
      this._openGroup.Opening := false
      this._openGroup.WarmThumbnailReader := 0
    }
  }

  SetWarmThumbnailReader(reader) {
    this._openGroup.WarmThumbnailReader := reader
  }

  _openPeers(commandCallback, state, monitors, rootKey, showOnAllMonitors, activeKey) {
    otherMonitors := Map()
    if (showOnAllMonitors) {
      for monitor in monitors {
        if (monitor["key"] != rootKey)
          otherMonitors[monitor["key"]] := monitor
      }
    }
    oldKeys := []
    for monitorKey in this._peerHosts {
      if (!otherMonitors.Has(monitorKey))
        oldKeys.Push(monitorKey)
    }
    for monitorKey in oldKeys
      this._peerHosts.Delete(monitorKey).Close()
    activePeer := otherMonitors.Get(activeKey, 0)
    if (IsObject(activePeer))
      otherMonitors.Delete(activeKey)
    for monitorKey, monitor in otherMonitors
      this._openPeer(commandCallback, state, monitor, false)
    if (IsObject(activePeer))
      this._openPeer(commandCallback, state, activePeer, true)
  }

  _openPeer(commandCallback, state, monitor, activate) {
    monitorKey := monitor["key"]
    if (!this._peerHosts.Has(monitorKey))
      this._peerHosts[monitorKey] := this._createPeerHost()
    peer := this._peerHosts[monitorKey]
    peer.OnCommandStarted := this.OnCommandStarted
    peer.OnCommandFinished := this.OnCommandFinished
    peer.CanRunCommand := this.CanRunCommand
    peer.Diagnostics := this.Diagnostics
    peer._openGroup := this._openGroup
    peer._ownsThumbnailCache := false
    peer._latestDiagnostics := this._latestDiagnostics
    peer._latestActivity := this._latestActivity
    peer.DesktopTransitionMode := this.DesktopTransitionMode
    peer.RevealDesktopMs := this.RevealDesktopMs
    peer.MotionMode := this.MotionMode
    peer.RevealSettleMs := this.RevealSettleMs
    peer._openView(commandCallback, state, monitor, [], activate)
  }

  ; Create the hidden WebView and load the page before the first open. The first open then costs only the show, not 1.4 to 2.6 s of WebView start and page load. Only for v2: its page waits hidden for the opening state.
  Prewarm() {
    if (this._renderer != "v2" || IsObject(this._webView) || this._isOpen || this._creatingWebView)
      return false
    startedAt := A_TickCount
    this._createWebView()
    this._reportTiming("WebView prewarm", A_TickCount - startedAt)
    return true
  }

  _createPeerHost() {
    return WindowsSyntheticWorkspaceOverviewHost(this._monitorBackend, this._webViewFactory, this._renderer)
  }

  _openView(commandCallback, state, monitor, dimMonitors, activate:=true) {
    this._commandCallback := commandCallback
    this._latestState := state
    this._previewMonitor := this._monitorRectangle(monitor)
    if (this._viewMonitorKey != monitor["key"]) {
      this._viewMonitorKey := monitor["key"]
      this._thumbnailScopeCurrent := false
    }
    this._sentThumbnailIds.Clear()
    this._openStartedAt := A_TickCount
    if (!IsObject(this._webView)) {
      createStartedAt := A_TickCount
      this._createWebView()
      this._reportTiming("WebView creation", A_TickCount - createStartedAt)
    }
    this._removeDimLayers()
    for otherMonitor in dimMonitors {
      if (otherMonitor["key"] = monitor["key"])
        continue
      dimLayer := this._createDimLayer(otherMonitor)
      this._dimLayers.Push(dimLayer)
      this._internalHwnds[dimLayer.Hwnd] := true
    }
    this._isOpen := true
    ; Size the hidden view to the monitor first. Else the first frames after Show have the layout of the old size (a small map in the corner on the first open).
    try {
      bounds := this._monitorRectangle(monitor)
      if (this._visualsHidden || !IsObject(this._webView) || !DllCall("IsWindowVisible", "Ptr", this._webView.Hwnd)) {
        this._webView.Move(bounds["left"], bounds["top"], bounds["width"], bounds["height"])
        this._fitWebView()
      }
    }
    queuedOpening := this._renderer = "v2" && this._documentReady
    ; The view fades in over the desktop while its map zooms out of the active workspace, as the exit fades the desktop in.
    this._prepareOpenFade(queuedOpening ? this._openZoomMs() : 0)
    if (queuedOpening) {
      prepareStartedAt := A_TickCount
      this._thumbnailScopeCurrent := false
      argumentsText := this._stringify(this._scopeState(state)) "," this._stringify(this._openingWarmThumbnailReferences()) "," this._openZoomMs()
      this._sendDelivery("transition", "setMotion", this._motionArgument())
      this._sendDelivery("state", "prepareOpen", argumentsText)
      this._exitMap := 0
      this._sendDelivery("transition", "setExitZoom", this.DesktopTransitionMode = "zoom" ? "true" : "false")
      if (this.DesktopTransitionMode = "zoom")
        this._sendDelivery("transition", "playZoomIn", this._openZoomMs())
      this._reportTiming("opening state dispatch", A_TickCount - prepareStartedAt)
    }
    showStartedAt := A_TickCount
    this._webView.Show((activate ? "" : "NA ") this._showOptions(monitor))
    this._fitWebView()
    this._startOpenFade()
    this._visualsHidden := false
    if (!queuedOpening)
      this._sendViewState(state)
    if (this._renderer = "v2") {
      this._reportTiming("native show", A_TickCount - showStartedAt)
      this._scheduleThumbnailSync()
    }
    this._sendViewActivity(this._latestActivity)
    if (IsObject(this._latestDiagnostics))
      this._sendViewDiagnostics(this._latestDiagnostics)
    this.LastError := ""
  }

  Hide(keepTransition:=false) {
    this._stopOpenFade()
    this._deliveryGeneration += 1
    this._openGroup.EditorHost := 0
    if (!keepTransition)
      this._cancelDesktopTransition()
    this.CancelScheduled()
    this.CancelDiagnostics()
    this.CancelActivity()
    this._cancelThumbnailSync()
    hideError := 0
    try this._hideViewVisuals()
    catch Error as visualError
      hideError := visualError
    this._clearViewThumbnails()
    this._isOpen := false
    for monitorKey, peer in this._peerHosts {
      try peer.Hide(keepTransition)
      catch Error as peerError {
        if (!IsObject(hideError))
          hideError := peerError
      }
    }
    this._clearThumbnailCache()
    if (IsObject(hideError))
      throw hideError
    return true
  }

  Close() {
    this._openGroup.EditorHost := 0
    this._cancelDesktopTransition()
    this.CancelScheduled()
    this.CancelDiagnostics()
    this.CancelActivity()
    this._cancelThumbnailSync()
    this._deliveryGeneration += 1
    this._isOpen := false
    for monitorKey, peer in this._peerHosts
      try peer.Close()
    this._peerHosts.Clear()
    this._visibleThumbnailIds.Clear()
    this._sentThumbnailIds.Clear()
    this._warmThumbnailIds.Clear()
    this._nextWarmThumbnailOrder := 0
    this._clearThumbnailCache()
    this._removeDimLayers()
    if (IsObject(this._webView)) {
      view := this._webView
      this._webView := 0
      for eventEntry in this._eventTokens {
        try view.Control.wv.%eventEntry["removeMethod"]%(eventEntry["token"])
      }
      for callbackName in this._callbackNames
        try view.RemoveCallbackFromScript(callbackName)
      try view.RemoveHostObjectFromScript("gui")
      try view.RemoveHostObjectFromScript("global")
      try view.Control.wvc.Close()
      if (view.Control.HasProp("Hwnd") && WebViewCtrl.ActiveHwnds.Has(view.Control.Hwnd))
        WebViewCtrl.ActiveHwnds.Delete(view.Control.Hwnd)
      try view.Destroy()
    }
    this._eventTokens := []
    this._callbackNames := []
    this._internalHwnds := Map()
    this._documentReady := false
    this._previewMonitor := 0
    this._viewMonitorKey := ""
    this._commandCallback := 0
    this.OnCommandStarted := 0
    this.OnCommandFinished := 0
    this._latestDiagnostics := 0
    this._latestActivity := Map()
    this._diagnosticsDeliveryFailed := false
    this._iconsByHandle := Map()
    this._iconOrder := []
    this._iconFactory := 0
    this._assetBytes := Map()
    if (this._gdiplusToken) {
      DllCall("Gdiplus\GdiplusShutdown", "Ptr", this._gdiplusToken)
      this._gdiplusToken := 0
    }
    if (this._gdiplusModule) {
      DllCall("FreeLibrary", "Ptr", this._gdiplusModule)
      this._gdiplusModule := 0
    }
    return true
  }

  ; Opens a picture file dialog over the overview after the current command returns, then calls onPicked with the full path, or with "" when the user cancels.
  PickPictureFile(onPicked) {
    SetTimer(this._pickPictureFile.Bind(this, onPicked), -1)
  }

  _pickPictureFile(onPicked) {
    ; A timer can run inside a view callback that waits for WebView2. The dialog must not hold that callback: the view would show the overview as busy until the dialog closes.
    if (WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth > 0) {
      try this.Diagnostics.Write("overview.picture-dialog", Map("result", "deferred", "reason", "depth " WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth), -1, "debug")
      SetTimer(this._pickPictureFile.Bind(this, onPicked), -50)
      return
    }
    picked := ""
    try {
      if (IsObject(this._webView))
        this._webView.Opt("+OwnDialogs")
      picked := FileSelect(1, "", "Picture for the workspace", "Pictures (*.jpg; *.jpeg; *.png; *.bmp; *.gif; *.tif; *.tiff; *.webp; *.jxr)")
    } catch Error as pickError {
      if (IsObject(this.Diagnostics))
        try this.Diagnostics.Write("overview.picture-dialog", Map("result", "failed", "reason", pickError.Message " in " pickError.What), -1, "warning")
    }
    try onPicked.Call(picked)
  }

  GetHostHwnd() {
    return IsObject(this._webView) ? this._webView.Hwnd : 0
  }

  IsOpenViewWindow(windowHwnd) {
    if (!windowHwnd)
      return false
    if (this._isOpen && this.GetHostHwnd() = windowHwnd)
      return true
    for monitorKey, peer in this._peerHosts {
      if (peer._isOpen && peer.GetHostHwnd() = windowHwnd)
        return true
    }
    return false
  }

  IsForeground() {
    return IsObject(this._foregroundHost())
  }

  IsWorkspaceEditorFocused() {
    return IsObject(this._openGroup.EditorHost) && this._foregroundHost() = this._openGroup.EditorHost
  }

  _foregroundHwnd() {
    return DllCall("GetForegroundWindow", "Ptr")
  }

  _foregroundHost() {
    if (!this._isOpen)
      return 0
    frontHwnd := this._foregroundHwnd()
    if (!frontHwnd)
      return 0
    if (frontHwnd = this.GetHostHwnd())
      return this
    for monitorKey, peer in this._peerHosts {
      if (peer._isOpen && frontHwnd = peer.GetHostHwnd())
        return peer
    }
    return 0
  }

  IsInternalWindow(windowHwnd) {
    if (this._ownsHwnd(windowHwnd))
      return true
    rootHwnd := windowHwnd ? DllCall("GetAncestor", "Ptr", windowHwnd, "UInt", 3, "Ptr") : 0
    return rootHwnd && this._ownsHwnd(rootHwnd)
  }

  _ownsHwnd(windowHwnd) {
    if (this._internalHwnds.Has(windowHwnd))
      return true
    for monitorKey, peer in this._peerHosts {
      if (peer._internalHwnds.Has(windowHwnd))
        return true
    }
    return false
  }

  SendState(state) {
    this._sendViewState(state)
    for monitorKey, peer in this._peerHosts
      peer._sendViewState(state)
    return true
  }

  _sendViewState(state) {
    this._latestState := state
    this._thumbnailScopeCurrent := false
    if (IsObject(this._webView) && this._documentReady) {
      argumentsText := this._stringify(this._scopeState(state))
      references := this._openingWarmThumbnailReferences()
      if (references.Length)
        argumentsText .= "," this._stringify(references)
      this._sendDelivery("state", "receiveState", argumentsText)
      if (this._renderer = "v2")
        this._scheduleThumbnailSync()
      else
        this._syncViewThumbnails()
    }
  }

  _openingWarmThumbnailReferences() {
    references := []
    reader := this._openGroup.WarmThumbnailReader
    if (this._renderer != "v2" || !this._openGroup.Opening || !this._warmThumbnailIds.Count || !IsObject(reader))
      return references
    this._refreshThumbnailVisibility()
    for runtimeRecordId, cached in this._warmThumbnailIds {
      if (!this._visibleThumbnailIds.Get(runtimeRecordId, false))
        continue
      try {
        if (reader.Call(runtimeRecordId) = cached.Generation)
          references.Push(Map("runtimeRecordId", runtimeRecordId, "generation", cached.Generation))
      }
    }
    return references
  }

  ; Opacity of the view window from 0 to 255 over the first part of the opening zoom. The window stays layered after it: a change of the style would repaint the view.
  _prepareOpenFade(zoomMs) {
    this._stopOpenFade()
    this._openFadeStartedAt := 0
    ; A short fade: most of the eased zoom is in its first half, and a longer fade hid it.
    this._openFadeMs := zoomMs > 0 ? Max(60, Round(zoomMs * 0.35)) : 0
    this._setViewAlpha(this._openFadeMs ? 0 : 255)
  }

  ; The view reports when its zoom starts (ReportEntryMotion), and the fade starts then: else the view fades in as it was and zooms later.
  ; Without the report (an old page, a lost frame) the fade starts after 400 ms.
  _startOpenFade() {
    ; The report can come first, while the open still runs. Then the fade already has its timer. A second timer here left the first one without an owner, and it ran on after the fade ended.
    if (!this._openFadeMs || IsObject(this._openFadeTimer))
      return
    this._openFadeTimer := this._beginOpenFade.Bind(this)
    SetTimer(this._openFadeTimer, -400)
  }

  _beginOpenFade(*) {
    if (!this._openFadeMs || this._openFadeStartedAt)
      return true
    if (IsObject(this._openFadeTimer))
      SetTimer(this._openFadeTimer, 0)
    ; The zoom of the view already runs. Show a part of the fade at once: the first timer tick can come 50 to 90 ms later, and the zoom would be half over.
    this._openFadeTimer := this._stepOpenFade.Bind(this)
    SetTimer(this._openFadeTimer, 10)
    this._openFadeStartedAt := A_TickCount - Round(this._openFadeMs * 0.3)
    this._stepOpenFade()
    return true
  }

  _stepOpenFade() {
    ; Another thread can end the fade at any time, so read the duration once.
    fadeMs := this._openFadeMs
    if (!fadeMs) {
      try SetTimer(, 0)
      return
    }
    if (!this._openFadeStartedAt)
      this._openFadeStartedAt := A_TickCount - 1
    progress := Min(1, (A_TickCount - this._openFadeStartedAt) / fadeMs)
    this._setViewAlpha(Round(255 * progress))
    if (progress >= 1)
      this._stopOpenFade()
  }

  _stopOpenFade() {
    if (IsObject(this._openFadeTimer))
      SetTimer(this._openFadeTimer, 0)
    this._openFadeTimer := 0
    if (this._openFadeMs) {
      this._openFadeMs := 0
      this._setViewAlpha(255)
    }
  }

  _setViewAlpha(alpha) {
    try {
      hwnd := this._webView.Hwnd
      if (this._viewLayeredHwnd != hwnd) {
        if (alpha >= 255)
          return
        WinSetExStyle("+0x80000", hwnd)
        this._viewLayeredHwnd := hwnd
      }
      DllCall("SetLayeredWindowAttributes", "Ptr", hwnd, "UInt", 0, "UChar", alpha, "UInt", 2)
    }
  }

  _openZoomMs() => this.DesktopTransitionMode = "zoom" && this._useTransitionMotion() ? this.RevealDesktopMs : 0

  _awaitViewResult(methodName, argumentsText, timeout) {
    if (!this._documentReady || !IsObject(this._webView))
      return ""
    try {
      statement := "window.WorkspaceOverview?." methodName "?.(" argumentsText ")"
      promise := this._webView.ExecuteScriptAsync(statement)
      ; Promise.await of WebViewToo subtracts the whole elapsed time again on each wake-up, so a long timeout ends much too early. Wait in short steps up to our own deadline.
      deadline := A_TickCount + timeout
      loop {
        try return promise.await(Min(20, Max(1, deadline - A_TickCount)))
        catch TimeoutError as waitError {
          if (A_TickCount >= deadline)
            throw waitError
        }
      }
    } catch Any as viewError {
      this.LastViewResultError := methodName ": " (viewError is Error ? Type(viewError) " " viewError.Message : Type(viewError))
      return ""
    }
  }

  ; The monitors that an overview would use if it opened now.
  GetOpeningMonitors(showOnAllMonitors:=false) {
    monitors := this._monitorBackend.ReadMonitors()
    opening := []
    for monitor in (showOnAllMonitors ? monitors : [this._selectMonitor(monitors)])
      opening.Push(this._monitorRectangle(monitor))
    return opening
  }

  GetVisiblePreviewMonitors() {
    monitors := []
    if (!this._isOpen)
      return monitors
    if (this._previewMonitor is Map)
      monitors.Push(this._previewMonitor.Clone())
    for monitorKey, peer in this._peerHosts {
      if (peer._isOpen && peer._previewMonitor is Map)
        monitors.Push(peer._previewMonitor.Clone())
    }
    return monitors
  }

  SendThumbnail(sessionId, runtimeRecordId, generation, dataUri) {
    if (!this._isOpen || Type(sessionId) != "Integer" || sessionId <= 0 || sessionId != this._openGroup.ThumbnailSession)
      return false
    if (!this._isThumbnailIdentity(runtimeRecordId, generation) || Type(dataUri) != "String")
      return false
    if (dataUri != "" && (StrLen(dataUri) > WindowsSyntheticWorkspaceOverviewHost.THUMBNAIL_URI_LIMIT || !RegExMatch(dataUri, "^data:image/jpeg;base64,/9j/[A-Za-z0-9+/]*={0,2}\z")))
      return false
    frames := this._openGroup.Thumbnails
    previous := frames.Get(runtimeRecordId, 0)
    if (IsObject(previous)) {
      sameGenerationClear := this._renderer = "v2" && dataUri = "" && previous["dataUri"] != ""
      if (generation < previous["generation"] || (generation = previous["generation"] && !sameGenerationClear))
        return true
    }
    this._openGroup.ThumbnailBytes += 2 * (StrLen(dataUri) - (IsObject(previous) ? StrLen(previous["dataUri"]) : 0))
    frame := Map("sessionId", sessionId, "runtimeRecordId", runtimeRecordId, "generation", generation, "dataUri", dataUri)
    frames[runtimeRecordId] := frame
    this._publishThumbnail(frame)
    this._trimThumbnails()
    return true
  }

  ForgetThumbnail(runtimeRecordId, generation) {
    if (this._renderer != "v2" || !this._isThumbnailIdentity(runtimeRecordId, generation))
      return false
    this._forgetViewThumbnail(runtimeRecordId, generation)
    for monitorKey, peer in this._peerHosts
      peer._forgetViewThumbnail(runtimeRecordId, generation)
    return true
  }

  _isThumbnailIdentity(runtimeRecordId, generation) {
    return Type(generation) = "Integer" && generation > 0 && Type(runtimeRecordId) = "String" && StrLen(runtimeRecordId) <= 128 && RegExMatch(runtimeRecordId, "^[A-Za-z0-9:-]+\z")
  }

  _forgetViewThumbnail(runtimeRecordId, generation, notify:=true) {
    cached := this._warmThumbnailIds.Get(runtimeRecordId, 0)
    if (IsObject(cached) && cached.Generation <= generation)
      this._warmThumbnailIds.Delete(runtimeRecordId)
    if (notify && this._documentReady)
      this._sendDelivery("thumbnail", "forgetThumbnail", this._stringify(Map("runtimeRecordId", runtimeRecordId, "generation", generation)))
  }

  _publishThumbnail(frame) {
    this._sendViewThumbnail(frame)
    for monitorKey, peer in this._peerHosts
      peer._sendViewThumbnail(frame)
  }

  _sendViewThumbnail(frame) {
    runtimeRecordId := frame["runtimeRecordId"]
    if (!this._isOpen || !this._documentReady)
      return false
    isV2 := this._renderer = "v2"
    clear := frame["dataUri"] = ""
    this._refreshThumbnailVisibility()
    if (!this._visibleThumbnailIds.Has(runtimeRecordId) || (!clear && !this._visibleThumbnailIds[runtimeRecordId])) {
      if (isV2 && clear)
        this._forgetViewThumbnail(runtimeRecordId, frame["generation"])
      return false
    }
    sent := this._sentThumbnailIds.Get(runtimeRecordId, 0)
    if (!isV2 && !IsObject(sent) && clear)
      return true
    if (IsObject(sent) && sent.Generation = frame["generation"] && sent.Clear = clear)
      return true
    this._sentThumbnailIds[runtimeRecordId] := {Generation: frame["generation"], Clear: clear}
    if (isV2) {
      if (clear)
        this._forgetViewThumbnail(runtimeRecordId, frame["generation"], false)
      else {
        cached := this._warmThumbnailIds.Get(runtimeRecordId, 0)
        if (IsObject(cached) && cached.Generation = frame["generation"]) {
          reference := this._stringify(Map("sessionId", frame["sessionId"], "runtimeRecordId", runtimeRecordId, "generation", frame["generation"]))
          this._sendDelivery("thumbnail", "receiveThumbnail", SubStr(reference, 1, -1) ',"reuse":true}', this._retryWarmThumbnail.Bind(this, frame["sessionId"], runtimeRecordId, frame["generation"]))
          return true
        }
        this._rememberWarmThumbnail(runtimeRecordId, frame["generation"])
      }
    }
    this._sendDelivery("thumbnail", "receiveThumbnail", this._stringify(frame))
    return true
  }

  _rememberWarmThumbnail(runtimeRecordId, generation) {
    this._warmThumbnailIds[runtimeRecordId] := {Generation: generation, Order: ++this._nextWarmThumbnailOrder}
    if (this._warmThumbnailIds.Count <= WindowsSyntheticWorkspaceOverviewHost.WARM_THUMBNAIL_COUNT)
      return
    oldestOrder := this._nextWarmThumbnailOrder
    oldestId := ""
    for candidateId, candidate in this._warmThumbnailIds {
      if (candidate.Order < oldestOrder) {
        oldestOrder := candidate.Order
        oldestId := candidateId
      }
    }
    this._warmThumbnailIds.Delete(oldestId)
  }

  _retryWarmThumbnail(sessionId, runtimeRecordId, generation) {
    if (!this._isOpen || sessionId != this._openGroup.ThumbnailSession)
      return false
    sent := this._sentThumbnailIds.Get(runtimeRecordId, 0)
    frame := this._openGroup.Thumbnails.Get(runtimeRecordId, 0)
    if (!IsObject(sent) || !IsObject(frame) || sent.Clear || sent.Generation != generation || frame["generation"] != generation || frame["dataUri"] = "")
      return false
    this._sentThumbnailIds.Delete(runtimeRecordId)
    this._forgetViewThumbnail(runtimeRecordId, generation, false)
    return this._sendViewThumbnail(frame)
  }

  _trimThumbnails() {
    frames := this._openGroup.Thumbnails
    while (this._openGroup.ThumbnailBytes > WindowsSyntheticWorkspaceOverviewHost.THUMBNAIL_CACHE_BYTES || frames.Count > WindowsSyntheticWorkspaceOverviewHost.THUMBNAIL_CACHE_COUNT) {
      oldest := 0
      for runtimeRecordId, frame in frames {
        if (!IsObject(oldest) || frame["generation"] < oldest["generation"])
          oldest := frame
      }
      frames.Delete(oldest["runtimeRecordId"])
      this._openGroup.ThumbnailBytes -= 2 * StrLen(oldest["dataUri"])
      if (this._renderer != "v2" && oldest["dataUri"] != "") {
        oldest["dataUri"] := ""
        this._publishThumbnail(oldest)
      }
    }
  }

  _syncViewThumbnails() {
    for runtimeRecordId, frame in this._openGroup.Thumbnails
      this._sendViewThumbnail(frame)
  }

  _scheduleThumbnailSync() {
    if (this._thumbnailSyncPending || !this._isOpen || !this._documentReady || this._latestActivity.Get("busy", false) || !this._openGroup.Thumbnails.Count)
      return
    this._thumbnailSyncPending := true
    SetTimer(this._thumbnailSyncCallback, -20)
  }

  _cancelThumbnailSync() {
    if (this._thumbnailSyncPending)
      SetTimer(this._thumbnailSyncCallback, 0)
    this._thumbnailSyncPending := false
  }

  _flushThumbnailSync() {
    this._cancelThumbnailSync()
    if (!this._isOpen || !this._documentReady || this._latestActivity.Get("busy", false))
      return
    this._refreshThumbnailVisibility()
    sentCount := 0
    for runtimeRecordId, frame in this._openGroup.Thumbnails {
      if (!this._visibleThumbnailIds.Get(runtimeRecordId, false) || frame["dataUri"] = "")
        continue
      sent := this._sentThumbnailIds.Get(runtimeRecordId, 0)
      if (IsObject(sent) && sent.Generation = frame["generation"] && !sent.Clear)
        continue
      if (sentCount >= 2) {
        this._scheduleThumbnailSync()
        return
      }
      if (this._sendViewThumbnail(frame))
        sentCount += 1
    }
  }

  _refreshThumbnailVisibility() {
    if (this._thumbnailScopeCurrent)
      return
    if (!this._isOpen || !(this._previewMonitor is Map))
      return
    monitor := this._previewMonitor
    visible := Map()
    for workspace in this._latestState.Get("workspaces", []) {
      for window in workspace.Get("windows", []) {
        geometry := window.Get("geometry", 0)
        if (!(geometry is Map) || geometry["width"] <= 0 || geometry["height"] <= 0)
          continue
        if (geometry["left"] < monitor["left"] + monitor["width"] && geometry["left"] + geometry["width"] > monitor["left"] && geometry["top"] < monitor["top"] + monitor["height"] && geometry["top"] + geometry["height"] > monitor["top"]) {
          mode := window.Get("thumbnailMode", "")
          visible[window["runtimeRecordId"]] := mode = "resize" || mode = "slow"
        }
      }
    }
    for runtimeRecordId, ignored in this._visibleThumbnailIds {
      if (!visible.Has(runtimeRecordId) && this._sentThumbnailIds.Has(runtimeRecordId))
        this._sentThumbnailIds.Delete(runtimeRecordId)
    }
    this._visibleThumbnailIds := visible
    this._thumbnailScopeCurrent := true
  }

  _clearViewThumbnails() {
    if (this._isOpen && this._documentReady && (this._sentThumbnailIds.Count || this._renderer = "v2"))
      this._sendDelivery("thumbnail", "clearThumbnails", this._openGroup.ThumbnailSession)
    this._visibleThumbnailIds.Clear()
    this._sentThumbnailIds.Clear()
    this._thumbnailScopeCurrent := false
  }

  _clearThumbnailCache() {
    if (!this._ownsThumbnailCache)
      return
    this._openGroup.Thumbnails.Clear()
    this._openGroup.ThumbnailBytes := 0
    this._openGroup.ThumbnailSession := 0
  }

  _scopeState(state) {
    if (!(this._previewMonitor is Map) || !(state is Map))
      return state
    scopedState := state.Clone()
    scopedState["previewMonitor"] := this._previewMonitor
    return scopedState
  }

  SendInput(action, keyId:="") {
    frontHost := this._foregroundHost()
    target := IsObject(frontHost) ? frontHost : this
    if (!target._isOpen || !target._documentReady) {
      target._recordDeliveryFailure("input", target._isOpen ? "document-not-ready" : "overview-closed", -1, target._deliveryGeneration)
      return false
    }
    if (!RegExMatch(action, "^(?:(?:space|move|send)-)?(?:north|south|west|east)$|^(?:confirm|back)$"))
      throw ValueError("Unknown overview input action")
    argumentsText := this._stringify(action) (keyId != "" ? "," this._stringify(keyId) : "")
    target._sendDelivery("input", "input", argumentsText)
    return true
  }

  SendDiagnostics(snapshot) {
    this._sendViewDiagnostics(snapshot)
    for monitorKey, peer in this._peerHosts
      peer._sendViewDiagnostics(snapshot)
    return true
  }

  _sendViewDiagnostics(snapshot) {
    this._latestDiagnostics := snapshot
    if (IsObject(this._webView) && this._documentReady) {
      try this._sendDelivery("diagnostics", "receiveDiagnostics", this._stringify(snapshot))
      catch Any
        this._recordDeliveryFailure("diagnostics", "invalid-snapshot", -1, this._deliveryGeneration)
    }
  }

  SendActivity(activity) {
    this._sendViewActivity(activity)
    for monitorKey, peer in this._peerHosts
      peer._sendViewActivity(activity)
    return true
  }

  _sendViewActivity(activity) {
    wasBusy := this._latestActivity.Get("busy", false)
    this._latestActivity := activity
    if (this._isOpen && this._documentReady && activity.Has("sequence"))
      this._sendDelivery("activity", "receiveActivity", this._stringify(activity))
    if (this._renderer = "v2" && wasBusy && !activity.Get("busy", false))
      this._scheduleThumbnailSync()
  }

  ScheduleActivity(callback, delayMs) {
    this.CancelActivity()
    this._scheduledActivityCallback := callback
    SetTimer(callback, -Max(1, delayMs))
  }

  CancelActivity() {
    if (IsObject(this._scheduledActivityCallback))
      SetTimer(this._scheduledActivityCallback, 0)
    this._scheduledActivityCallback := 0
  }

  GetDiagnosticTimeMs() {
    return DllCall("Kernel32\GetTickCount64", "UInt64")
  }

  _sendDelivery(operation, methodName, argumentsText, onDeclined:=0) {
    startedAt := -1
    try startedAt := this.GetDiagnosticTimeMs()
    catch Any
      startedAt := -1
    generation := this._deliveryGeneration
    statement := "(() => { const receiver = window.WorkspaceOverview; if (!receiver || typeof receiver." methodName " !== 'function') return false; return receiver." methodName "(" argumentsText ") !== false; })()"
    try {
      delivery := this._webView.ExecuteScriptAsync(statement)
      if (IsObject(delivery) && HasMethod(delivery, "then"))
        delivery.then(this._onDeliveryAck.Bind(this, operation, startedAt, generation, onDeclined), this._onDeliveryRejected.Bind(this, operation, startedAt, generation))
      else
        this._recordDeliveryFailure(operation, "missing-delivery-result", startedAt, generation)
    } catch Any
      this._recordDeliveryFailure(operation, "script-dispatch-failed", startedAt, generation)
  }

  _onDeliveryAck(operation, startedAt, generation, onDeclined, result) {
    if (generation != this._deliveryGeneration)
      return false
    if ((Type(result) = "Integer" && result = 1) || (Type(result) = "String" && result == "true"))
      return true
    if (IsObject(onDeclined))
      return onDeclined.Call()
    return this._recordDeliveryFailure(operation, "receiver-did-not-accept", startedAt, generation)
  }

  _onDeliveryRejected(operation, startedAt, generation, *) {
    return this._recordDeliveryFailure(operation, "script-execution-failed", startedAt, generation)
  }

  _recordDeliveryFailure(operation, reason, startedAt, generation) {
    if (generation != this._deliveryGeneration || (operation = "diagnostics" && this._diagnosticsDeliveryFailed))
      return false
    if (operation = "diagnostics")
      this._diagnosticsDeliveryFailed := true
    if (IsObject(this.Diagnostics) && HasMethod(this.Diagnostics, "Write")) {
      try this.Diagnostics.Write("host.delivery", Map("operation", operation, "result", "failed", "reason", reason), startedAt, "error")
      catch Any
        return false
    }
    return false
  }

  Schedule(callback, delayMs) {
    this.CancelScheduled()
    this._scheduledCallback := callback
    SetTimer(callback, -delayMs)
  }

  CancelScheduled() {
    if (IsObject(this._scheduledCallback))
      SetTimer(this._scheduledCallback, 0)
    this._scheduledCallback := 0
  }

  ScheduleDiagnostics(callback, delayMs) {
    this.CancelDiagnostics()
    this._scheduledDiagnosticsCallback := callback
    SetTimer(callback, -delayMs)
  }

  CancelDiagnostics() {
    if (IsObject(this._scheduledDiagnosticsCallback))
      SetTimer(this._scheduledDiagnosticsCallback, 0)
    this._scheduledDiagnosticsCallback := 0
  }

  ResolveIcon(record) {
    iconHandle := record is Map ? record.Get("icon", 0) : record.Icon
    if (Type(iconHandle) != "Integer" || !iconHandle)
      return ""
    if (!this._iconsByHandle.Has(iconHandle)) {
      if (this._iconOrder.Length >= WindowsSyntheticWorkspaceOverviewHost.ICON_CACHE_COUNT)
        this._iconsByHandle.Delete(this._iconOrder.RemoveAt(1))
      this._iconOrder.Push(iconHandle)
      try this._iconsByHandle[iconHandle] := this._encodeIcon(iconHandle)
      catch
        this._iconsByHandle[iconHandle] := ""
    }
    return this._iconsByHandle[iconHandle]
  }

  ; WebView creation waits without a limit and lets other AutoHotkey threads run (Promise.await). A hotkey during that wait must not start a second creation inside the first: they wait for each other, the overview command never ends and Haribol refuses every later command.
  _createWebView() {
    if (this._creatingWebView)
      throw Error("The overview is still loading. Try again in a moment")
    this._creatingWebView := true
    try this._createWebViewNow()
    finally this._creatingWebView := false
  }

  _createWebViewNow() {
    this._documentReady := false
    settings := {DefaultWidth: 640, DefaultHeight: 480}
    loaderPath := this._projectDirectory "\lib\WebViewToo-main\Lib\" (A_PtrSize * 8) "bit\WebView2Loader.dll"
    if (A_IsCompiled) {
      loaderName := (A_PtrSize * 8) "bit\WebView2Loader.dll"
      WebViewCtrl.CreateFileFromResource(loaderName, WebViewCtrl.TempDir)
      settings.DllPath := WebViewCtrl.TempDir "\" loaderName
    } else if (FileExist(loaderPath))
      settings.DllPath := loaderPath
    view := IsObject(this._webViewFactory) ? this._webViewFactory.Call(settings) : WebViewGui("+AlwaysOnTop -Caption -DPIScale", "Haribol! - Workspaces",, settings)
    this._webView := view
    this._internalHwnds[view.Hwnd] := true
    view.RemoveHostObjectFromScript("gui")
    try view.RemoveHostObjectFromScript("global")
    try view.Control.wv.ClearVirtualHostNameToFolderMapping("ahk.localhost")
    for settingName in ["AreDefaultContextMenusEnabled", "IsStatusBarEnabled", "AreDevToolsEnabled", "AreDefaultScriptDialogsEnabled", "IsZoomControlEnabled", "AreBrowserAcceleratorKeysEnabled"]
      try view.Control.wv.Settings.%settingName% := false
    this._registerCoreEvent("NavigationStarting", this._onNavigation.Bind(this))
    this._registerCoreEvent("FrameNavigationStarting", this._onFrameNavigation.Bind(this))
    this._registerCoreEvent("NewWindowRequested", this._onNewWindow.Bind(this))
    this._registerCoreEvent("DownloadStarting", this._onDownload.Bind(this))
    this._registerCoreEvent("DOMContentLoaded", this._onDocumentReady.Bind(this))
    this._registerCoreEvent("WebResourceRequested", this._onAssetRequest.Bind(this))
    view.Control.wv.AddWebResourceRequestedFilter(WindowsSyntheticWorkspaceOverviewHost.ORIGIN "/*", 0)
    for commandName in WindowsSyntheticWorkspaceOverviewHost.COMMANDS {
      view.AddCallbackToScript(commandName, this._dispatchCommand.Bind(this, commandName))
      this._callbackNames.Push(commandName)
    }
    if (this._renderer = "v2") {
      for commandName in ["ResizeWorkspaceWindow", "StageWorkspaceLayout", "SetWindowOutlineColor", "SetWorkspaceAppearance", "SetWorkspaceEditorFocus", "ReportOverviewRefusal", "ProvideExitMap", "ReportEntryMotion"] {
        view.AddCallbackToScript(commandName, this._dispatchCommand.Bind(this, commandName))
        this._callbackNames.Push(commandName)
      }
    }
    for assetName in ["overview.html", "overview.css", "overview.js"]
      view.Control.AddRoute("/" assetName, this._readAsset.Bind(this, assetName), "workspace-overview.invalid")
    view.OnEvent("Close", this._onGuiClose.Bind(this))
    view.Navigate(WindowsSyntheticWorkspaceOverviewHost.PAGE_URL)
  }

  _registerCoreEvent(eventName, callback) {
    core := this._webView.Control.wv
    token := core.%"add_" eventName%(callback)
    this._eventTokens.Push(Map("removeMethod", "remove_" eventName, "token", token, "callback", callback))
  }

  _readAsset(assetName, *) {
    if (!this._assetBytes.Has(assetName)) {
      resourcePath := this._assetResourcePath(assetName)
      this._assetBytes[assetName] := A_IsCompiled ? WindowsSyntheticWorkspaceExeResource.ReadBytes(resourcePath) : FileRead(this._projectDirectory "\" resourcePath, "RAW")
    }
    return this._assetBytes[assetName]
  }

  _assetResourcePath(assetName) {
    if (!RegExMatch(assetName, "^overview\.(html|css|js)\z"))
      throw ValueError("Unknown overview asset")
    return "plugins\SyntheticWorkspaces\" (this._renderer = "v2" ? "ui-v2" : "ui") "\" assetName
  }

  _onAssetRequest(core, args) {
    if (!RegExMatch(args.Request.Uri, "^https://workspace-overview\.invalid/(overview\.(html|css|js))$", &assetMatch)) {
      args.Response := this._makeResourceResponse(core, Buffer(0), "text/plain", 403)
      return
    }
    assetName := assetMatch[1]
    mimeType := assetMatch[2] = "js" ? "text/javascript" : assetMatch[2] = "css" ? "text/css" : "text/html"
    try args.Response := this._makeResourceResponse(core, this._readAsset(assetName), mimeType, 200)
    catch Error as assetError {
      this.LastError := "Overview asset is unavailable"
      args.Response := this._makeResourceResponse(core, Buffer(0), "text/plain", 404)
    }
  }

  _makeResourceResponse(core, bytes, mimeType, statusCode) {
    headers := "Content-Type: " mimeType "; charset=utf-8`r`nX-Content-Type-Options: nosniff`r`nCache-Control: no-store"
    headers .= "`r`nContent-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self'; img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    stream := WebView2.CreateMemStream(bytes)
    return core.Environment.CreateWebResourceResponse(stream, statusCode, statusCode = 200 ? "OK" : "Unavailable", headers)
  }

  _onNavigation(core, args) {
    try core.RemoveHostObjectFromScript("global")
    try core.RemoveHostObjectFromScript("gui")
    if (StrCompare(args.Uri, WindowsSyntheticWorkspaceOverviewHost.PAGE_URL, false) != 0)
      args.Cancel := true
  }

  _onFrameNavigation(core, args) {
    args.Cancel := true
  }

  _onNewWindow(core, args) {
    args.Handled := true
  }

  _onDownload(core, args) {
    args.Cancel := true
    args.Handled := true
  }

  _onDocumentReady(core, args) {
    if (StrCompare(core.Source, WindowsSyntheticWorkspaceOverviewHost.PAGE_URL, false) != 0)
      return
    this._documentReady := true
    this._sentThumbnailIds.Clear()
    if (this._renderer = "v2") {
      this._warmThumbnailIds.Clear()
      this._nextWarmThumbnailOrder := 0
      if (!this._isOpen)
        return
    }
    this._sendViewActivity(this._latestActivity)
    if (this._renderer = "v2") {
      this._sendDelivery("transition", "setMotion", this._motionArgument())
      this._sendDelivery("transition", "setExitZoom", this.DesktopTransitionMode = "zoom" ? "true" : "false")
    }
    if (this._renderer = "v2" && this.DesktopTransitionMode = "zoom") {
      zoomMs := this._openZoomMs()
      this._sendDelivery("state", "prepareOpen", this._stringify(this._scopeState(this._latestState)) ",[]," zoomMs)
      this._sendDelivery("transition", "playZoomIn", zoomMs)
    } else this._sendViewState(this._latestState)
    if (IsObject(this._latestDiagnostics))
      this._sendViewDiagnostics(this._latestDiagnostics)
    this._reportTiming("document ready", A_TickCount - this._openStartedAt)
  }

  _reportTiming(stage, elapsedMs) {
    if (IsObject(this.OnTiming))
      try this.OnTiming.Call(stage, elapsedMs)
  }

  static REFUSAL_GESTURES := Map("move", true, "resize", true, "divider", true)
  static REFUSAL_CODES := Map("tile-too-small", true, "tile-split-limit", true, "no-drop-target", true, "action-unavailable", true, "source-changed", true, "tile-changed", true, "resize-blocked", true, "move-blocked", true, "fixed-layout", true, "maximized-same-workspace", true, "other", true)

  ; Log a gesture that the overview refused before it sent a command. Only fixed codes are written, so the log never holds titles or frames.
  _reportRefusal(request) {
    if (!this._latestState.Get("isOpen", false) || (request.Count != 3 && request.Count != 4) || !(request.Get("overviewSessionId", -1) is Integer) || request["overviewSessionId"] != this._latestState.Get("overviewSessionId", 0))
      return false
    gesture := request.Get("gesture", "")
    reason := request.Get("reason", "")
    if (Type(gesture) != "String" || !WindowsSyntheticWorkspaceOverviewHost.REFUSAL_GESTURES.Has(gesture) || Type(reason) != "String" || !WindowsSyntheticWorkspaceOverviewHost.REFUSAL_CODES.Has(reason))
      return false
    ; The runtime record id links the refusal to the window in other log lines. It is a counter, not a title.
    runtimeRecordId := request.Get("runtimeRecordId", "")
    if (request.Count = 4 && (Type(runtimeRecordId) != "String" || !(runtimeRecordId = "" || RegExMatch(runtimeRecordId, "^runtime-\d{1,9}$"))))
      return false
    details := Map("gesture", gesture, "reason", reason)
    if (runtimeRecordId != "")
      details["runtimeRecordId"] := runtimeRecordId
    if (IsObject(this.Diagnostics))
      try this.Diagnostics.Write("overview.refused", details, -1, "warn")
    return true
  }

  _dispatchCommand(commandName, view, payload:="") {
    requestId := ""
    scopeStarted := false
    WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth += 1
    try {
      if (!IsObject(this._commandCallback) || StrCompare(view.Control.wv.Source, WindowsSyntheticWorkspaceOverviewHost.PAGE_URL, false) != 0)
        throw Error("Overview command source is not allowed")
      if (commandName = "ProvideExitMap")
        return this._acceptExitMap(payload)
      if (commandName = "ReportEntryMotion")
        return this._beginOpenFade()
      if (Type(payload) != "String" || StrLen(payload) > 65536)
        throw ValueError("Overview command must contain a small JSON object")
      previousSilent := jsongo.silent_error
      try {
        jsongo.silent_error := false
        request := payload = "" ? Map() : jsongo.Parse(payload)
      } finally jsongo.silent_error := previousSilent
      if (!(request is Map))
        throw TypeError("Overview command must contain a JSON object")
      requestId := request.Get("requestId", "")
      if (this._openGroup.Opening && commandName != "GetWorkspaceOverviewState")
        throw Error("Wait for the overview to open")
      if (commandName = "SetWorkspaceEditorFocus") {
        if (!this._latestState.Get("isOpen", false) || request.Count != 2 || !request.Has("focused") || !(request["focused"] is Integer) || (request["focused"] != 0 && request["focused"] != 1)
          || !(request.Get("overviewSessionId", -1) is Integer) || request["overviewSessionId"] != this._latestState.Get("overviewSessionId", 0))
          return false
        if (request["focused"])
          this._openGroup.EditorHost := this
        else if (this._openGroup.EditorHost = this)
          this._openGroup.EditorHost := 0
        return true
      }
      if (commandName = "ReportOverviewRefusal")
        return this._reportRefusal(request)
      isDraftEdit := this._renderer = "v2" && (commandName = "MoveWorkspaceWindow" || commandName = "ResizeWorkspaceWindow" || commandName = "StageWorkspaceLayout")
      ; Refuse a command while the engine works, before the command scope starts. The scope end schedules a new state, and a state in this reply takes 100 ms or more. With both, the repeated requests of the view kept the engine busy by themselves.
      if (this._renderer = "v2" && commandName != "GetWorkspaceOverviewState" && IsObject(this.CanRunCommand) && !this.CanRunCommand.Call())
        return this._stringify(Map("ok", false, "requestId", requestId, "modelRevision", this._latestState.Get("modelRevision", 0), "error", Map("code", "workspace-busy", "message", "Wait for the current workspace action to finish")))
      if (commandName != "GetWorkspaceOverviewState" && !isDraftEdit && IsObject(this.OnCommandStarted)) {
        this.OnCommandStarted.Call()
        scopeStarted := true
      }
      usesMonitor := (commandName = "MoveWorkspaceWindow" && request.Has("placement")) || (this._renderer = "v2" && (commandName = "ResizeWorkspaceWindow" || commandName = "StageWorkspaceLayout" || commandName = "SetWindowOutlineColor"))
      response := usesMonitor ? this._commandCallback.Call(commandName, request, this._previewMonitor) : this._commandCallback.Call(commandName, request)
      if (response is Map && response.Get("state", 0) is Map) {
        response := response.Clone()
        response["state"] := this._scopeState(response["state"])
      }
      startedAt := -1
      try startedAt := this.GetDiagnosticTimeMs()
      catch Any {
      }
      try return this._stringify(response)
      finally {
        if (IsObject(this.Diagnostics)) {
          try this.Diagnostics.Write("overview.reply-json", Map("requestId", requestId), startedAt)
          catch Any {
          }
        }
      }
    } catch Error as commandError {
      this.LastError := commandError.Message
      safeRequestId := Type(requestId) = "String" && StrLen(requestId) <= 128 ? requestId : ""
      return this._stringify(Map("ok", false, "requestId", safeRequestId, "modelRevision", this._latestState.Get("modelRevision", 0), "error", Map("code", "invalid-request", "message", commandError.Message)))
    } finally {
      WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth -= 1
      if (scopeStarted && IsObject(this.OnCommandFinished))
        this.OnCommandFinished.Call()
    }
  }

  _onGuiClose(*) {
    if (this._openGroup.Opening)
      return true
    try {
      request := Map("requestId", "host-close-" this._openGroup.NextCloseNumber, "basedOnRevision", this._latestState.Get("commandRevision", 0))
      this._openGroup.NextCloseNumber += 1
      response := this._commandCallback.Call("CloseWorkspaceOverview", request)
      if (this._renderer = "v2" && response is Map && !response.Get("ok", false) && response.Get("state", 0) is Map)
        this._sendViewState(response["state"])
    } catch Error as closeError {
      this.LastError := closeError.Message
      if (this._renderer != "v2")
        this.Hide()
    }
    return true
  }

  _selectMonitor(monitors) {
    if (!(monitors is Array) || !monitors.Length)
      throw Error("No monitor is available for the overview")
    selectedKey := this._monitorBackend.GetFallbackMonitorKey(monitors)
    for monitor in monitors {
      if (monitor["key"] = selectedKey)
        return monitor
    }
    return monitors[1]
  }

  ; Size the WebView to the whole window after each show. The library resizes it only on a Size event, and a missed event left the page at its 640 x 480 start size in one corner.
  _fitWebView() {
    try {
      this._webView.GetClientPos(,, &width, &height)
      if (width > 0 && height > 0)
        this._webView.Control.Move(0, 0, width, height)
    }
  }

  _showOptions(monitor) {
    bounds := this._monitorRectangle(monitor)
    return "x" bounds["left"] " y" bounds["top"] " w" bounds["width"] " h" bounds["height"]
  }

  _monitorRectangle(monitor) {
    left := monitor.Get("left", monitor["workLeft"])
    top := monitor.Get("top", monitor["workTop"])
    width := monitor.Get("right", monitor["workRight"]) - left
    height := monitor.Get("bottom", monitor["workBottom"]) - top
    if (width <= 0 || height <= 0)
      throw ValueError("Overview monitor bounds must have a positive size")
    return Map("key", monitor["key"], "left", left, "top", top, "width", width, "height", height, "workLeft", monitor["workLeft"], "workTop", monitor["workTop"],
      "workWidth", monitor["workRight"] - monitor["workLeft"], "workHeight", monitor["workBottom"] - monitor["workTop"])
  }

  _formatShowBounds(left, top, right, bottom) {
    width := right - left
    height := bottom - top
    if (width <= 0 || height <= 0)
      throw ValueError("Overview monitor bounds must have a positive size")
    return "x" left " y" top " w" width " h" height
  }

  _createDimLayer(monitor) {
    layer := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20 -DPIScale +Owner" this._webView.Hwnd, "Haribol! - Workspace dim layer")
    try {
      layer.BackColor := "000000"
      WinSetTransparent(110, "ahk_id " layer.Hwnd)
      layer.Show("NA " this._formatShowBounds(monitor["workLeft"], monitor["workTop"], monitor["workRight"], monitor["workBottom"]))
      return layer
    } catch Error as dimError {
      layer.Destroy()
      throw dimError
    }
  }

  BeginDesktopTransition(workspaceId:="", readWarmFrame:=0) {
    if (this._renderer != "v2" || !this._isOpen || this._openGroup.Opening || IsObject(this._transition)) {
      this.LastError := "The overview is not ready for a desktop transition"
      return false
    }
    session := {Phase: "preparing", Layer: 0, Hwnds: [], TopologyChanged: false, DisplayCallback: 0, EndTimer: 0, Zoom: this.DesktopTransitionMode = "zoom"}
    this._transition := session
    try {
      foreground := this._foregroundHwnd()
      if (!this.IsOpenViewWindow(foreground) || !this._isTransitionViewVisible(foreground))
        throw Error("The overview no longer has focus")
      session.DisplayCallback := this._onTransitionDisplayChange.Bind(this, session)
      OnMessage(0x007E, session.DisplayCallback)
      bounds := this._transitionBounds()
      useMotion := this._useTransitionMotion()
      fadeMs := useMotion ? this.FadeToBlackMs : 0
      session.RevealMs := useMotion ? this.RevealDesktopMs : 0
      if (session.Zoom)
        this._prepareZoomCover(bounds, workspaceId, fadeMs, readWarmFrame)
      ; Zoom: wait until the map zoom in the view ends, then cover it quickly with the same map.
      coverMs := fadeMs
      zoomEnd := this.GetDiagnosticTimeMs() + fadeMs - (fadeMs >= WindowsSyntheticWorkspaceOverviewHost.ZOOM_OVERLAP_FROM_MS ? WindowsSyntheticWorkspaceOverviewHost.ZOOM_COVER_FADE_MS : 0)
      ; Make the hidden cover windows while the view still zooms. This work came after the zoom before, and the finished zoom stood still for that time.
      session.Layer := this._createTransitionLayer(bounds)
      if (this._transition != session)
        throw Error("The overview closed during the transition")
      session.Hwnds := session.Layer.GetHwnds()
      if (session.Hwnds.Length != bounds.Length)
        throw Error("The transition does not cover every monitor")
      for windowHwnd in session.Hwnds
        this._internalHwnds[windowHwnd] := session
      if (session.Zoom && fadeMs) {
        while (this.GetDiagnosticTimeMs() < zoomEnd) {
          if (this._transition != session || !this._isOpen || session.TopologyChanged)
            throw Error("The overview or its monitors changed during the transition")
          this._waitTransitionFrame()
        }
        coverMs := Min(fadeMs, WindowsSyntheticWorkspaceOverviewHost.ZOOM_COVER_FADE_MS)
      }
      deadline := this.GetDiagnosticTimeMs() + coverMs + 1000
      if (!session.Layer.Show() || !session.Layer.Animate(0, 255, coverMs))
        throw Error("Windows could not start the desktop transition")
      loop {
        if (this._transition != session || !this._isOpen || session.TopologyChanged || this._foregroundHwnd() != foreground)
          throw Error("The overview or its monitors changed during the transition")
        if (this.GetDiagnosticTimeMs() > deadline)
          throw Error("The monitors did not turn black in time")
        if (session.Layer.GetCoverageReady())
          break
        this._waitTransitionFrame()
      }
      if (!this._sameTransitionBounds(bounds, this._transitionBounds()) || !session.Layer.GetAnchor() || this.GetDiagnosticTimeMs() > deadline
        || this._transition != session || !this._isOpen || session.TopologyChanged || this._foregroundHwnd() != foreground)
        throw Error("The desktop is not fully covered")
      session.Phase := "black"
      this.LastError := ""
      return true
    } catch Error as transitionError {
      if (!IsObject(this._transition) || this._transition = session)
        this.LastError := transitionError.Message
      this._cancelDesktopTransition(session)
      return false
    }
  }

  GetTransitionAnchor() {
    session := this._transition
    if (!IsObject(session) || session.Phase = "revealing")
      return 0
    if (session.Phase = "black" && !session.TopologyChanged) {
      try {
        anchor := session.Layer.GetAnchor()
        if (anchor)
          return anchor
      }
    }
    return -1
  }

  RepairTransitionAfterFocus(focusHwnd) {
    session := this._transition
    if (!IsObject(session) || session.Phase != "black" || session.TopologyChanged || !focusHwnd || this._foregroundHwnd() != focusHwnd)
      return false
    try return session.Layer.RepairAfterFocus(focusHwnd)
    catch Any
      return false
  }

  FinishDesktopTransition(success) {
    session := this._transition
    if (!IsObject(session) || session.Phase != "black")
      return false
    try {
      if (success) {
        settleEnd := this.GetDiagnosticTimeMs() + this.RevealSettleMs
        for monitorKey, peer in this._peerHosts
          peer._hideViewVisuals()
        this._hideViewVisuals()
        this._settleUnderCover(session, settleEnd)
        if (this._transition != session)
          throw Error("The overview closed during the transition")
      } else if (session.Zoom)
        this._resetZoomViews(true)
      if (!session.Layer.Animate(255, 0, session.RevealMs) || this._transition != session)
        throw Error("Windows could not finish the desktop transition")
      session.Phase := "revealing"
      session.RevealAt := this.GetDiagnosticTimeMs()
      if (session.RevealMs) {
        session.EndTimer := this._cancelDesktopTransition.Bind(this, session)
        SetTimer(session.EndTimer, -(session.RevealMs + 16))
      } else this._cancelDesktopTransition(session)
      return true
    } catch Error as transitionError {
      this.LastError := transitionError.Message
      this._cancelDesktopTransition(session)
      return false
    }
  }

  ; The view sends "session|workspaceId|WxH:base64" just before an exit command. The host cannot ask the view for it during that command: WebView2 gives no script result inside a view callback.
  _acceptExitMap(payload) {
    this._exitMap := 0
    if (this._renderer != "v2" || Type(payload) != "String" || StrLen(payload) > 409700 || !this._latestState.Get("isOpen", false))
      return false
    parts := StrSplit(payload, "|", , 3)
    if (parts.Length != 3 || parts[1] != String(this._latestState.Get("overviewSessionId", 0)) || parts[2] = "" || StrLen(parts[2]) > 128
      || !RegExMatch(parts[3], "^(\d{1,3})x(\d{1,3}):[A-Za-z0-9+/]+={0,2}$", &size) || size[1] < 1 || size[2] < 1 || size[1] > 320 || size[2] > 240)
      return false
    this._exitMap := {WorkspaceId: parts[2], Frame: parts[3], At: A_TickCount}
    return true
  }

  _takeExitMap(workspaceId) {
    exitMap := this.HasOwnProp("_exitMap") ? this._exitMap : 0
    this._exitMap := 0
    return IsObject(exitMap) && exitMap.WorkspaceId = workspaceId && A_TickCount - exitMap.At < 3000 ? exitMap.Frame : ""
  }

  _prepareZoomCover(bounds, workspaceId, milliseconds, readWarmFrame) {
    if (workspaceId = "")
      workspaceId := this._latestState.Get("activeWorkspaceId", "")
    target := 0
    for workspace in this._latestState.Get("workspaces", []) {
      if (workspace.Get("id", "") = workspaceId) {
        target := workspace
        break
      }
    }
    views := Map(this._viewMonitorKey, this)
    for monitorKey, peer in this._peerHosts
      views[monitorKey] := peer
    ; The view paints and encodes a small map. Give it more time than the zoom: the cover now waits for the zoom to end anyway.
    prepareUntil := this.GetDiagnosticTimeMs() + 400
    for area in bounds {
      area["transitionColor"] := IsObject(target) ? target.Get("color", "#10151B") : "#10151B"
      if (!IsObject(target) || !views.Has(area["key"]) || this.GetDiagnosticTimeMs() >= prepareUntil)
        continue
      view := views[area["key"]]
      if ((sentFrame := view._takeExitMap(workspaceId)) != "") {
        area["zoomFrame"] := sentFrame
        view._sendDelivery("transition", "playExitMotion", this._stringify(workspaceId) "," milliseconds)
        if (IsObject(this.Diagnostics))
          try this.Diagnostics.Write("overview.transition.zoom-map", Map("result", SubStr(sentFrame, 1, InStr(sentFrame, ":") - 1), "reason", "sent by the view"), prepareUntil - 400, "debug")
        continue
      }
      if (WindowsSyntheticWorkspaceOverviewHost.ViewCommandDepth > 0) {
        view._sendDelivery("transition", "playExitMotion", this._stringify(workspaceId) "," milliseconds)
        if (IsObject(this.Diagnostics))
          try this.Diagnostics.Write("overview.transition.zoom-map", Map("result", "none", "reason", "the view sent no map before its command"), prepareUntil - 400, "debug")
        continue
      }
      view._refreshThumbnailVisibility()
      allowed := []
      if (IsObject(readWarmFrame)) {
        for card in target.Get("windows", []) {
          recordId := card["runtimeRecordId"]
          if (allowed.Length >= 48 || this.GetDiagnosticTimeMs() >= prepareUntil)
            break
          if (!view._visibleThumbnailIds.Get(recordId, false))
            continue
          try {
            if (generation := readWarmFrame.Call(recordId))
              allowed.Push(Map("runtimeRecordId", recordId, "generation", generation))
          }
        }
      }
      argumentsText := this._stringify(workspaceId) "," milliseconds "," this._stringify(allowed)
      budget := prepareUntil - this.GetDiagnosticTimeMs()
      if (budget > 0) {
        response := view._awaitViewResult("prepareExitMotion", argumentsText, budget)
        if (Type(response) = "String" && StrLen(response) <= 409618)
          area["zoomFrame"] := Trim(response, '"')
        if (SubStr(area.Get("zoomFrame", ""), 1, 6) = "error:") {
          zoomError := SubStr(area["zoomFrame"], 1, 200)
          area.Delete("zoomFrame")
        }
      }
      if (IsObject(this.Diagnostics)) {
        frameText := area.Get("zoomFrame", "")
        try this.Diagnostics.Write("overview.transition.zoom-map", Map("result", frameText != "" ? SubStr(frameText, 1, InStr(frameText, ":") - 1) : "none",
          "reason", frameText != "" ? "" : IsSet(zoomError) ? zoomError : (budget > 0 ? "no picture from the view (" Type(response) " " (Type(response) = "String" ? StrLen(response) : 0) ") " (view.HasOwnProp("LastViewResultError") ? SubStr(view.LastViewResultError, 1, 200) : "") : "no time left")), prepareUntil - 400, "debug")
      }
    }
  }

  ; Keep the cover until the moved windows drew themselves: one compositor frame, then the rest of RevealSettleMs. The time to hide the views counts too, so the setting is the whole pause.
  _settleUnderCover(session, settleEnd) {
    this._flushComposition()
    while (this.GetDiagnosticTimeMs() < settleEnd && this._transition = session && !session.TopologyChanged)
      this._waitTransitionFrame()
  }

  _flushComposition() {
    try DllCall("dwmapi\DwmFlush")
  }

  _resetZoomViews(wait:=false) {
    views := [this]
    for monitorKey, peer in this._peerHosts
      views.Push(peer)
    for view in views {
      if (view._documentReady && IsObject(view._webView)) {
        if (wait)
          view._awaitViewResult("resetZoom", "", 45)
        else view._sendDelivery("transition", "resetZoom", "")
      }
    }
  }

  _hideViewVisuals() {
    try {
      if (!this._visualsHidden && IsObject(this._webView)) {
        this._webView.Hide()
        this._visualsHidden := true
      }
    } finally this._removeDimLayers()
  }

  _onTransitionDisplayChange(session, *) {
    session.TopologyChanged := true
  }

  _transitionBounds() {
    bounds := []
    for monitor in this._monitorBackend.ReadMonitors()
      bounds.Push(this._monitorRectangle(monitor))
    if (!bounds.Length)
      throw Error("No monitor is available for the transition")
    return bounds
  }

  _sameTransitionBounds(before, after) {
    if (before.Length != after.Length)
      return false
    for idx, rect in before {
      for field in ["key", "left", "top", "width", "height"] {
        if (rect[field] != after[idx][field])
          return false
      }
    }
    return true
  }

  _createTransitionLayer(bounds) => WindowsSyntheticWorkspaceOverviewTransitionLayer(bounds)
  _isTransitionViewVisible(windowHwnd) => DllCall("IsWindowVisible", "Ptr", windowHwnd) && !DllCall("IsIconic", "Ptr", windowHwnd)
  ; "on": always animate. "off": never animate (instant overview and switch). "system": follow the Windows animation setting.
  _useTransitionMotion() => this.MotionMode != "off" && (this.MotionMode = "on" || DllCall("SystemParametersInfoW", "UInt", 0x1042, "UInt", 0, "Int*", &animations := 0, "UInt", 0) && animations)

  _motionArgument() => this.MotionMode = "on" ? "true" : this.MotionMode = "off" ? "`"off`"" : "false"
  _waitTransitionFrame() => Sleep(8)

  _cancelDesktopTransition(expected:=0) {
    session := IsObject(expected) ? expected : this._transition
    if (!IsObject(session))
      return
    if (this._transition = session)
      this._transition := 0
    ; A layer that ends before its reveal time cuts the fade. Log the phase and the reveal time.
    if (IsObject(this.Diagnostics) && IsObject(session.Layer))
      try this.Diagnostics.Write("overview.transition.end", Map("result", session.Phase, "reason", "reveal=" (session.HasOwnProp("RevealMs") ? session.RevealMs : "none") " motion=" this.MotionMode), session.HasOwnProp("RevealAt") ? session.RevealAt : -1, "debug")
    if (session.Zoom && session.Phase = "preparing")
      this._resetZoomViews()
    if (IsObject(session.DisplayCallback))
      try OnMessage(0x007E, session.DisplayCallback, 0)
    if (IsObject(session.EndTimer))
      SetTimer(session.EndTimer, 0)
    session.EndTimer := 0
    session.DisplayCallback := 0
    layer := session.Layer
    session.Layer := 0
    if (IsObject(layer))
      try layer.Close()
    for windowHwnd in session.Hwnds {
      if (this._internalHwnds.Get(windowHwnd, 0) = session)
        this._internalHwnds.Delete(windowHwnd)
    }
    session.Hwnds := []
  }

  _removeDimLayers() {
    for layer in this._dimLayers {
      this._internalHwnds.Delete(layer.Hwnd)
      try layer.Destroy()
    }
    this._dimLayers := []
  }

  _stringify(value) {
    previousSilent := jsongo.silent_error
    try {
      jsongo.silent_error := false
      return jsongo.Stringify(value)
    } finally jsongo.silent_error := previousSilent
  }

  _encodeIcon(iconHandle) {
    if (!this._gdiplusToken) {
      if (!this._gdiplusModule)
        this._gdiplusModule := DllCall("LoadLibraryW", "WStr", "gdiplus.dll", "Ptr")
      if (!this._gdiplusModule)
        throw Error("Cannot load icon conversion")
      startupInput := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
      NumPut("UInt", 1, startupInput)
      if (DllCall("Gdiplus\GdiplusStartup", "Ptr*", &startupToken := 0, "Ptr", startupInput, "Ptr", 0, "UInt") != 0)
        throw Error("Cannot start icon conversion")
      this._gdiplusToken := startupToken
    }
    bitmap := 0
    stream := 0
    dataHandle := 0
    dataPointer := 0
    try {
      pixels := this._readIconPixels(iconHandle, &width, &height)
      if (DllCall("Gdiplus\GdipCreateBitmapFromScan0", "Int", width, "Int", height, "Int", width * 4, "Int", 0x26200A, "Ptr", pixels, "Ptr*", &bitmap, "UInt") != 0)
        throw Error("Cannot create the app icon bitmap")
      if (DllCall("Ole32\CreateStreamOnHGlobal", "Ptr", 0, "Int", true, "Ptr*", &stream, "Int") != 0)
        throw Error("Cannot create icon output")
      encoder := Buffer(16, 0)
      DllCall("Ole32\CLSIDFromString", "WStr", "{557CF406-1A04-11D3-9A73-0000F81EF32E}", "Ptr", encoder)
      if (DllCall("Gdiplus\GdipSaveImageToStream", "Ptr", bitmap, "Ptr", stream, "Ptr", encoder, "Ptr", 0, "UInt") != 0)
        throw Error("Cannot encode the app icon")
      if (DllCall("Ole32\GetHGlobalFromStream", "Ptr", stream, "Ptr*", &dataHandle, "Int") != 0)
        throw Error("Cannot read encoded icon data")
      ComCall(5, stream, "Int64", 0, "UInt", 2, "UInt64*", &byteCount := 0)
      dataPointer := DllCall("GlobalLock", "Ptr", dataHandle, "Ptr")
      if (!dataPointer || !byteCount || byteCount > 1048576)
        throw Error("Encoded app icon has an invalid size")
      characterCount := 0
      if (!DllCall("Crypt32\CryptBinaryToStringW", "Ptr", dataPointer, "UInt", byteCount, "UInt", 0x40000001, "Ptr", 0, "UInt*", &characterCount))
        throw Error("Cannot prepare icon text")
      textBuffer := Buffer(characterCount * 2, 0)
      if (!DllCall("Crypt32\CryptBinaryToStringW", "Ptr", dataPointer, "UInt", byteCount, "UInt", 0x40000001, "Ptr", textBuffer, "UInt*", &characterCount))
        throw Error("Cannot convert icon text")
      return "data:image/png;base64," StrGet(textBuffer)
    } finally {
      if (dataPointer)
        DllCall("GlobalUnlock", "Ptr", dataHandle)
      if (stream)
        ObjRelease(stream)
      if (bitmap)
        DllCall("Gdiplus\GdipDisposeImage", "Ptr", bitmap)
    }
  }

  _readIconPixels(iconHandle, &width, &height) {
    if (!this._iconFactory)
      this._iconFactory := ComObject("{CACAF262-9370-4615-A13B-9F5539DA4C0A}", "{EC5EC8A9-C395-4314-9C77-54D7A935FF70}")
    ; WIC reads the alpha channel or the AND mask. Request straight BGRA for the PNG encoder.
    ComCall(22, this._iconFactory, "Ptr", iconHandle, "Ptr*", &source := 0)
    converted := 0
    try {
      pixelFormat := Buffer(16)
      DllCall("Ole32\CLSIDFromString", "WStr", "{6FDDC324-4E03-4BFE-B185-3D77768DC90F}", "Ptr", pixelFormat)
      if (DllCall("WindowsCodecs\WICConvertBitmapSource", "Ptr", pixelFormat, "Ptr", source, "Ptr*", &converted, "Int") < 0)
        throw Error("Cannot read the app icon pixels")
      ComCall(3, converted, "UInt*", &width := 0, "UInt*", &height := 0)
      if (width < 1 || height < 1 || width > 256 || height > 256)
        throw Error("App icon size is not supported")
      pixels := Buffer(width * height * 4)
      ComCall(7, converted, "Ptr", 0, "UInt", width * 4, "UInt", pixels.Size, "Ptr", pixels)
      return pixels
    } finally {
      if (converted)
        ObjRelease(converted)
      ObjRelease(source)
    }
  }
}
