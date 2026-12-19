#Requires AutoHotkey v2.0
#NoTrayIcon
#SingleInstance Off
#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Include ..\plugins\SyntheticWorkspaces\Windows\OverviewHost.ahk

class AKBase {
  outputDebugLine(*) {
  }
}

class AKApp {
  static LOG_ERROR := 0
  static LOG_WARNING := 1
  static LOG_DEBUG := 4
}

class HotkeyRecorder {
}

#Include ..\includes\AKGui.ahk

if (!A_Args.Length || A_Args[1] != "--cli")
  ExitApp(2)

FileAppend("STAGE: Starting settings action smoke`n", "*")
settingsActionSmoke := SyntheticWorkspaceSettingsActionSmoke()
OnError(settingsActionSmoke.OnUnhandledError.Bind(settingsActionSmoke))
OnExit(settingsActionSmoke.OnExit.Bind(settingsActionSmoke))
try {
  settingsActionSmoke.Run()
  settingsActionSmoke.Close()
  FileAppend("SETTINGS ACTION SMOKE PASSED`n", "*")
  ExitApp(0)
} catch Error as smokeError {
  FileAppend("FAIL: " smokeError.Message "`n", "*")
  ExitApp(1)
}

class SettingsActionSmokeMonitor {
  ReadMonitors() {
    return [Map("key", "smoke-screen", "workLeft", 40, "workTop", 40, "workRight", 680, "workBottom", 520)]
  }

  GetFallbackMonitorKey(monitors) {
    return "smoke-screen"
  }
}

class SettingsActionSmokeOverviewHost extends WindowsSyntheticWorkspaceOverviewHost {
  _showOptions(monitor) {
    return "NA Hide " super._showOptions(monitor)
  }
}

class SettingsActionSmokeGui extends AKGui {
  __New(app, view) {
    this.App := app
    this._settingsGui := view
    this.CallbackActive := false
    this.CallbackCount := 0
  }

  QueueAction(view, command:="", requestId:="") {
    this.CallbackActive := true
    this.CallbackCount += 1
    try return this._queueSyntheticWorkspaceSettingsAction(view, command, requestId)
    finally this.CallbackActive := false
  }
}

class SettingsActionSmokeApp {
  __New(dataDirectory) {
    this.Gui := 0
    this.OpenCount := 0
    this.OpenedInsideCallback := false
    this.ChildCreateCount := 0
    this.DataDirectory := dataDirectory
    this.State := this._createState()
    this.Host := SettingsActionSmokeOverviewHost(SettingsActionSmokeMonitor(), this._createChildWebView.Bind(this))
  }

  RunSyntheticWorkspaceSettingsAction(command) {
    if (command != "overview")
      throw Error("The smoke test only opens its sample overview")
    this.OpenedInsideCallback := this.OpenedInsideCallback || this.Gui.CallbackActive
    if (this.OpenedInsideCallback)
      throw Error("Overview creation ran inside the settings host callback")
    this.Host.Open(this.HandleCommand.Bind(this), this.State, false)
    this.OpenCount += 1
    return jsongo.Stringify(Map("ok", true, "settings", Map("smokeOpenCount", this.OpenCount)))
  }

  HandleCommand(command, payload) {
    return Map("ok", true, "requestId", payload.Get("requestId", ""), "modelRevision", 1, "state", this.State)
  }

  _createChildWebView(settings) {
    settings.DataDir := this.DataDirectory "\overview"
    this.ChildCreateCount += 1
    return WebViewGui("+AlwaysOnTop -Caption -DPIScale", "Haribol settings action sample",, settings)
  }

  _createState() {
    workspaces := []
    for idx, slot in ["n", "ne", "e", "se", "s", "sw", "w", "nw"] {
      workspaces.Push(Map("id", "workspace-" idx, "slot", slot, "badge", StrUpper(slot), "directionLabel", "Sample " slot, "label", "Sample " slot,
        "color", "#49A84A", "layoutName", "freeform", "windowCount", 0, "isActive", idx = 1, "hasUnsupported", false, "windows", []))
    }
    return Map("modelRevision", 1, "commandRevision", 1, "overviewSessionId", 1, "isOpen", true, "switchingEnabled", true, "activeWorkspaceId", "workspace-1", "activeWindowRuntimeId", "", "workspaces", workspaces,
      "monitors", [Map("key", "smoke-screen", "left", 0, "top", 0, "width", 640, "height", 480)],
      "input", Map("confirmKeys", ["Enter"], "backKeys", ["Escape"], "ownedCodes", []), "lastError", "")
  }
}

class SyntheticWorkspaceSettingsActionSmoke {
  __New() {
    this.View := 0
    this.Gui := 0
    this.App := 0
  }

  Run() {
    FileAppend("STAGE: Preparing the hidden settings WebView`n", "*")
    priorForeground := DllCall("GetForegroundWindow", "Ptr")
    dataDirectory := A_Temp "\Haribol-settings-action-smoke-" A_TickCount "-" ProcessExist()
    DirCreate(dataDirectory "\settings")
    DirCreate(dataDirectory "\overview")
    settings := {DefaultWidth: 320, DefaultHeight: 180, DataDir: dataDirectory "\settings"}
    settings.DllPath := A_ScriptDir "\..\lib\WebViewToo-main\Lib\" (A_PtrSize * 8) "bit\WebView2Loader.dll"
    this.View := WebViewGui("-Caption -DPIScale", "Haribol settings action smoke",, settings)
    FileAppend("STAGE: Hidden settings WebView created`n", "*")
    this.App := SettingsActionSmokeApp(dataDirectory)
    this.Gui := SettingsActionSmokeGui(this.App, this.View)
    this.App.Gui := this.Gui
    this.View.AddCallbackToScript("RunSyntheticWorkspaceSettingsAction", this.Gui.QueueAction.Bind(this.Gui))
    this.View.Control.NavigateToString("<!doctype html><meta charset='utf-8'><title>Settings action smoke</title><body>Hidden sample</body>")
    this._waitFor("document.readyState === 'complete'", "The hidden settings document loads")
    bridgeSource := FileRead(A_ScriptDir "\..\includes\ui\classes\AhkHostBridge.js", "UTF-8")
    script := bridgeSource "`nwindow.__smokeBridge = new AhkHostBridge(); window.__smokeResults = {}; window.__smokeMessages = 0;"
    script .= "chrome.webview.addEventListener('message', event => {if(event.data?.type === 'synthetic-workspace-settings-result') window.__smokeMessages += 1;});"
    this.View.Control.ExecuteScriptAsync(script)
    this._waitFor("!!window.__smokeBridge", "The production settings bridge loads")
    for idx in [1, 2] {
      FileAppend("STAGE: Sending overview request " idx "`n", "*")
      script := "(()=>{const request = window.__smokeBridge.runSyntheticWorkspaceSettingsAction('overview');"
      script .= "window.__smokeResults[" idx "] = {returned: true, isPromise: !!request && typeof request.then === 'function'};"
      script .= "Promise.resolve(request).then(result => {window.__smokeResults[" idx "].result = result;}, error => {window.__smokeResults[" idx "].error = String(error);});})()"
      this.View.Control.ExecuteScriptAsync(script)
      this._waitFor("!!window.__smokeResults[" idx "]?.result || !!window.__smokeResults[" idx "]?.error", "Overview request " idx " completes through the real message bridge")
      reply := this._readDom("window.__smokeResults[" idx "]")
      this._assert(reply["returned"] && reply["isPromise"], "The settings call returns a Promise before its result")
      this._assert(!reply.Has("error") && reply["result"]["ok"] && reply["result"]["settings"]["smokeOpenCount"] = idx, "The Promise returns the completed action result")
      this._assert(this.Gui.CallbackCount = idx && this.App.OpenCount = idx && !this.App.OpenedInsideCallback, "Each overview starts once outside the host callback")
      this._assert(this.App.ChildCreateCount = idx && this.App.Host.GetHostHwnd(), "The action creates a real second WebView")
      this._assert(!DllCall("IsWindowVisible", "Ptr", this.View.Hwnd) && !DllCall("IsWindowVisible", "Ptr", this.App.Host.GetHostHwnd()), "Both test windows remain hidden")
      this._assert(this._readDom("window.__smokeMessages") = idx, "One completion message resolves each request")
      this._waitFor("window.__smokeBridge && document.body.textContent.includes('Hidden sample')", "Settings still accepts script requests after opening overview")
      this.App.Host.Close()
      this._assert(!this.App.Host.GetHostHwnd(), "Closing the sample releases its second WebView")
    }
    this._assert(!priorForeground || DllCall("GetForegroundWindow", "Ptr") = priorForeground, "The hidden test keeps the foreground window unchanged")
    this.Close()
    this._assert(!this.View && !this.Gui._settingsGui && !this.App.Host.GetHostHwnd(), "Final cleanup releases both test windows")
  }

  Close() {
    if (IsObject(this.Gui)) {
      this.Gui._cancelPendingWorkspaceSettingsAction()
      this.Gui._settingsGui := 0
    }
    if (IsObject(this.App))
      this.App.Host.Close()
    if (IsObject(this.View)) {
      view := this.View
      this.View := 0
      try view.RemoveHostObjectFromScript("RunSyntheticWorkspaceSettingsAction")
      try view.Control.wvc.Close()
      try view.Destroy()
    }
  }

  OnExit(*) {
    this.Close()
  }

  OnUnhandledError(error, mode) {
    try FileAppend("FAIL: Unhandled settings action smoke error: " error.Message "`n", "*")
    this.Close()
    ExitApp(1)
    return true
  }

  _readDom(expression) {
    return jsongo.Parse(this.View.Control.ExecuteScript(expression, 2000))
  }

  _waitFor(expression, description) {
    startedAt := A_TickCount
    while (A_TickCount - startedAt < 7000) {
      if (this._readDom("!!(" expression ")")) {
        this._assert(true, description)
        return
      }
      Sleep(25)
    }
    throw Error(description " timed out")
  }

  _assert(condition, description) {
    if (!condition)
      throw Error(description)
    FileAppend("PASS: " description "`n", "*")
  }
}
