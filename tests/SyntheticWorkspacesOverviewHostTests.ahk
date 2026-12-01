#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewHost.ahk

if (A_Args.Length && A_Args[1] = "--cli")
  Yunit.Use(YunitStdOut).Test(SyntheticWorkspacesOverviewHostTests)
else
  Yunit.Use(YunitWindow).Test(SyntheticWorkspacesOverviewHostTests)

class SyntheticOverviewHostMonitorDouble {
  ReadMonitors() {
    return [Map("key", "left", "workLeft", -1400, "workTop", 40, "workRight", 0, "workBottom", 900), Map("key", "right", "workLeft", 0, "workTop", 0, "workRight", 1800, "workBottom", 1000)]
  }

  GetFallbackMonitorKey(monitors) {
    return "left"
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

class SyntheticOverviewHostTestAdapter extends WindowsSyntheticWorkspaceOverviewHost {
  __New(view) {
    this.View := view
    this.CreatedDims := []
    this.Commands := []
    super.__New(SyntheticOverviewHostMonitorDouble(), this._makeView.Bind(this))
  }

  _makeView(settings) {
    return this.View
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

  HandleCommand(commandName, payload) {
    this.Commands.Push(Map("name", commandName, "payload", payload))
    return Map("ok", true, "requestId", payload.Get("requestId", ""), "modelRevision", 7)
  }
}

class SyntheticWorkspacesOverviewHostTests {
  T01_PointerMonitorBoundsAndOtherMonitorDimLayer() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7))
      Yunit.assert(view.ShowOptions = "x-1400 y40 w1400 h860", "overview must use the pointer monitor work area, including negative origins")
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

  T03_BridgeExposesOnlyTheFiveCommandsAndRemovesBroadObjects() {
    view := SyntheticOverviewHostWebViewDouble()
    host := SyntheticOverviewHostTestAdapter(view)
    try {
      host.Open(host.HandleCommand.Bind(host), Map("modelRevision", 7), false)
      Yunit.assert(view.Callbacks.Count = 5, "bridge must expose only the five MVP command callbacks")
      for commandName in WindowsSyntheticWorkspaceOverviewHost.COMMANDS
        Yunit.assert(view.Callbacks.Has(commandName), "every canonical callback must be available")
      Yunit.assert(view.Control.wv.RemovedObjects.Has("gui") && view.Control.wv.RemovedObjects.Has("global"), "vendor GUI and global proxies must not remain exposed")
      Yunit.assert(view.Control.wv.ClearedHosts[1] = "ahk.localhost", "the broad project folder mapping must be removed")
      Yunit.assert(view.Control.Routes.Count = 3 && view.Control.Routes["/overview.html"]["host"] = "workspace-overview.invalid", "only overview assets use the dedicated origin")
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
}
