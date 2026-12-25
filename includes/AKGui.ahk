#Include SettingsWindowBounds.ahk
#Include ..\lib\WebViewHost.ahk
#Include ..\lib\WindowInfo.ahk
#Include WindowColorSettings.ahk

class AKGui extends AKBase {
  static PREFERRED_APP_MODE := { Default: 0, AllowDark: 1, ForceDark: 2, ForceLight: 3, Max: 4 }
  static QUOTE_CHAR := Chr(34)
  static WM_WINDOWPOSCHANGED := 0x0047
  static SW_SHOW := 5
  _settingsGui := 0
  _isLogPageActive := false
  _hotkeyRecorder := unset
  _recordingSuspendedByRecorder := false
  _settingsOpenPage := ""
  ; True while the new settings page (ui/) has unsaved changes. Only that page sets it, through SetCloseGuard.
  _settingsCloseGuard := false
  _settingsPageRequest := 0
  _settingsRequestSequence := 0
  _workspaceActionRequest := 0
  _workspaceActionTimer := 0
  _settingsBoundsStore := 0
  _settingsNormalBounds := 0
  _settingsPositionCallback := 0
  _settingsExitCallback := 0
  _windowColors := 0

  __New(App) {
    this.App := App
    this._hotkeyRecorder := HotkeyRecorder()
    if (this.IsDarkTheme()) {
      this.SetDarkThemeMode(AKGui.PREFERRED_APP_MODE.ForceDark)
    }
  }
  
  IsDarkTheme() {
    if (this.App.Config.GENERAL.DarkTheme = -1) {
      return NOT RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme")
    } else {
      return this.App.Config.GENERAL.DarkTheme
    }
  }

  GetAccentColor() {
    ; return RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent", "AccentColorMenu")
    return RegRead("HKCU\Software\Microsoft\Windows\DWM", "AccentColor")
  }

  SetDarkThemeMode(appMode) {
    uxthemePtr := DllCall("GetModuleHandle", "Str", "uxtheme", "Ptr")
    SetPreferredAppMode := DllCall("GetProcAddress", "Ptr", uxthemePtr, "Ptr", 135, "Ptr")
    FlushMenuThemes := DllCall("GetProcAddress", "Ptr", uxthemePtr, "Ptr", 136, "Ptr")
    DllCall(SetPreferredAppMode, "int", appMode)
    DllCall(FlushMenuThemes)
  }

  ApplyThemeMode() {
    this.SetDarkThemeMode(this.IsDarkTheme() ? AKGui.PREFERRED_APP_MODE.ForceDark : AKGui.PREFERRED_APP_MODE.ForceLight)
    if (this._settingsGui != 0) {
      this._populateSettingsPage(this._settingsGui)
    }
  }

  ; ── Settings Window (WebViewGui / HTML-based) ──────────────────────────────
  ShowSettings(openPage:="", pageRequest:=0) {
    this._traceSettingsStartup("ShowSettings begin")
    hasNavigationRequest := this._setSettingsNavigationRequest(openPage, pageRequest)
    ; If already open, just focus it
    if (this._settingsGui != 0) {
      try {
        this._populateSettingsPage(this._settingsGui, !hasNavigationRequest)
        this._activateSettingsWindow()
        return
      } catch {
        try this._saveSettingsWindowBounds()
        this._stopSettingsBoundsTracking()
        this._settingsGui := 0
      }
    }

    webViewSettings := this._getWebViewSettings()
    ; JS → AHK callbacks. The settings page gets only these functions (WebViewHost.Limit). nw is the window, made below.
    this._traceSettingsStartup("Callback registration begin")
    functions := Map()
    functions["SaveSettingsJson"] := (wv, payload:="") => this._saveSettingsJson(payload)
    functions["SaveGeneralSetting"] := (wv, key:="", value:="") => this._saveGeneralSetting(key, value)
    functions["SavePluginSetting"] := (wv, pluginId:="", key:="", value:="") => this._savePluginSetting(pluginId, key, value)
    functions["SaveSyntheticWorkspaceAppearance"] := (wv, payload:="") => this.App.SaveSyntheticWorkspaceAppearance(payload)
    functions["ResetSyntheticWorkspaceAppearance"] := (wv, workspaceId:="") => this.App.ResetSyntheticWorkspaceAppearance(workspaceId)
    functions["RunSyntheticWorkspaceSettingsAction"] := (wv, command:="", requestId:="") => this._queueSyntheticWorkspaceSettingsAction(nw, command, requestId)
    functions["GetAutomations"] := (wv, *) => this.App.GetAutomationsForSettings()
    functions["GetMetricsHistory"] := (wv, requestJson:="") => this.App.GetMetricsHistoryForSettings(requestJson)
    functions["GetDriveVolumes"] := (wv) => this.App.GetDriveVolumesForSettings()
    functions["GetSwapRules"] := (wv, *) => this.App.GetSwapRulesForSettings()
    functions["SaveSwapRules"] := (wv, payload:="") => this.App.SaveSwapRulesFromSettings(payload)
    functions["SaveAutomations"] := (wv, payload:="") => this.App.SaveAutomationsFromSettings(payload)
    functions["RunAutomation"] := (wv, automationId:="") => this.App.RunAutomationFromSettings(automationId)
    functions["TestAutomationAction"] := (wv, automationId:="") => this.App.TestAutomationActionFromSettings(automationId)
    functions["EnableAutomation"] := (wv, automationId:="") => this.App.EnableAutomationFromSettings(automationId)
    functions["DisableAutomation"] := (wv, automationId:="") => this.App.DisableAutomationFromSettings(automationId)
    functions["ToggleAutomation"] := (wv, automationId:="") => this.App.ToggleAutomationFromSettings(automationId)
    functions["ShowLowBatteryOsd"] := (wv, *) => this.App.ShowLowBatteryOsdFromSettings()
    functions["ShowTimeUntilSleep"] := (wv, *) => this.App.ShowTimeUntilSleepFromSettings()
    functions["SaveHotkey"] := (wv, oldHotKey:="", hotKey:="", action:="", allowRiskyHotkeys:=0, exclusions:="") => this._saveHotkey(oldHotKey, hotKey, action, allowRiskyHotkeys, exclusions)
    functions["RemoveHotkey"] := (wv, hotKey:="") => this._removeHotkey(hotKey)
    functions["AddHotkey"] := (wv, hotKey:="", action:="", allowRiskyHotkeys:=0, exclusions:="") => this._addHotkey(hotKey, action, allowRiskyHotkeys, exclusions)
    ; New settings page (ui/): moves a hotkey from another action in one step. The legacy page does not use it.
    functions["ReplaceHotkey"] := (wv, oldHotKey:="", hotKey:="", action:="", takeFromHotKey:="", allowRiskyHotkeys:=0, exclusions:="") => this.App.ReplaceHotkey(oldHotKey, hotKey, action, takeFromHotKey, allowRiskyHotkeys, exclusions)
    functions["GetOpenWindows"] := (wv, *) => this.App.GetOpenWindowsForSettings()
    functions["SaveWindowList"] := (wv, oldName:="", name:="", windowsJson:="[]") => this.App.SaveWindowList(oldName, name, windowsJson)
    functions["DeleteWindowList"] := (wv, name:="") => this.App.DeleteWindowList(name)
    ; New settings page (ui/): the Window colors page. The colors are in lib/WindowLook.ahk; a change reaches the page by _windowColorsChanged.
    functions["GetWindowColors"] := (wv, *) => this._windowColorSettings().ListJson()
    functions["SetWindowColor"] := (wv, program:="", color:="") => this._windowColorSettings().SetJson(program, color)
    functions["PickWindowColor"] := (wv, program:="") => this._windowColorSettings().PickJson(program)
    ; New settings page (ui/): the theme editor.
    functions["GetThemeFiles"] := (wv, *) => this.App.GetThemeFilesForSettings()
    functions["SaveOwnTheme"] := (wv, text:="") => this.App.SaveOwnTheme(text)
    functions["SaveThemeFile"] := (wv, name:="", text:="") => this.App.SaveThemeFile(name, text)
    functions["DeleteThemeFile"] := (wv, name:="") => this.App.DeleteThemeFile(name)
    ; New settings page (ui/): the page says when it has unsaved changes, so closing the window asks the page first.
    functions["SetCloseGuard"] := (wv, active:=0) => this._setSettingsCloseGuard(active)
    functions["CheckAction"] := (wv, action:="") => this.App.CheckActionForSettings(action)
    functions["StartHotkeyRecording"] := (wv, optionsJson:="") => this._startHotkeyRecording(nw, optionsJson)
    functions["StopHotkeyRecording"] := (wv, *) => this._stopHotkeyRecording()
    functions["TogglePlugin"] := (wv, pluginId:="", enabled:=1) => this._togglePlugin(pluginId, enabled)
    functions["SetPluginDebugLevel"] := (wv, pluginId:="", level:="") => this._setPluginDebugLevel(pluginId, level)
    functions["SetLogPageActive"] := (wv, active:=0) => this._setLogPageActive(active)
    functions["GetLogsSince"] := (wv, lastId:=0) => jsongo.Stringify(AKBase.GetUiLogsSince(Integer(lastId)))
    functions["ClearLogs"] := (wv, *) => AKBase.ClearLogs()
    functions["CloseSettings"] := (wv, *) => this._closeSettings(nw)
    functions["BrowseForFile"] := (wv, currentPath:="", kind:="") => kind = "program" ? this._browseForFile(currentPath, "Programs (*.exe; *.lnk; *.bat; *.cmd; *.ahk)") : this._browseForFile(currentPath)
    functions["OpenDevTools"] := (wv, *) => this._openDevTools()
    ; The page calls host.gui.Minimize() for its minimize button. It gets this one method, not the whole window.
    hostObjects := Map("gui", {Minimize: (*) => nw.Minimize()})
    this._traceSettingsStartup("Callback registration end")
    this._traceSettingsStartup("WebView constructor begin")
    ; Only the context menu and the status bar are off: the page keeps zoom, browser keys and DevTools.
    nw := WebViewHost.Create("+Resize -Caption", this.App.ScriptName " — Settings", webViewSettings, Map("functions", functions, "objects", hostObjects, "allowsPage", WebViewHost.IsProjectPage.Bind(WebViewHost), "featuresOff", ["AreDefaultContextMenusEnabled", "IsStatusBarEnabled"], "projectFolder", true))
    this._traceSettingsStartup("WebView constructor end")
    this._settingsGui := nw
    this._isLogPageActive := false
    AKBase.SetLogPushHandler(this._pushLogEntry.Bind(this))
    this.outputDebugLine(AKApp.LOG_DEBUG, "Settings window opened", Map("source", "core"))

    ; Populate form after page finishes loading
    nw.DOMContentLoaded((ICoreWebView2, Args) => this._onSettingsDocumentReady(nw))

    nw.OnEvent("Close", (*) => this._onSettingsWindowClose(nw))
    this._traceSettingsStartup("Navigate begin")
    nw.Navigate(this._settingsPagePath())
    this._traceSettingsStartup("Navigate end")
    this._traceSettingsStartup("Show begin")
    this._showSettingsAtSavedBounds(nw)
    this._startSettingsBoundsTracking()
    this._traceSettingsStartup("Show end")
    ; if (this.App.Config.GENERAL.DebugLevel >= 4)
    ;   this._openDevTools()
  }

  ; [GENERAL] SettingsUi: "legacy" (default) opens includes/ui/settings.html; "svelte" opens the build of ui/ in ui/dist.
  ; Both pages are served from https://ahk.localhost/ and use the same host callbacks and SettingsPageBridge.
  ; Without a build (script mode) or its exe resources (compiled), the legacy page opens and a warning is logged.
  static LEGACY_SETTINGS_PAGE := "includes/ui/settings.html"
  static SVELTE_SETTINGS_PAGE := "ui/dist/index.html"

  _settingsPagePath() {
    choice := ""
    try choice := StrLower(Trim("" this.App.Config.GENERAL.SettingsUi))
    if (choice != "svelte")
      return AKGui.LEGACY_SETTINGS_PAGE
    available := false
    if (A_IsCompiled) {
      try available := !!WebViewCtrl.ExeRead(AKGui.SVELTE_SETTINGS_PAGE)
    } else
      available := !!FileExist(StrReplace(AKGui.SVELTE_SETTINGS_PAGE, "/", "\"))
    if (available)
      return AKGui.SVELTE_SETTINGS_PAGE
    this.outputDebugLine(AKApp.LOG_WARNING, "SettingsUi=svelte, but " AKGui.SVELTE_SETTINGS_PAGE " is missing (run bun run build in ui/). The legacy settings page opens.", Map("source", "core", "settingRef", Map("page", "general", "key", "SettingsUi")))
    return AKGui.LEGACY_SETTINGS_PAGE
  }

  _traceSettingsStartup(stage) {
    try {
      if (HasMethod(this.App, "_writeStartupTrace"))
        return this.App._writeStartupTrace("SETTINGS | " stage)
    }
    return false
  }

  _onSettingsDocumentReady(nw) {
    this._traceSettingsStartup("DOMContentLoaded begin")
    this._populateSettingsPage(nw)
    this._traceSettingsStartup("DOMContentLoaded end")
  }

  _queueSyntheticWorkspaceSettingsAction(view, command, requestId) {
    if (Type(command) != "String" || (command != "overview" && command != "restore"))
      return jsongo.Stringify(Map("ok", false, "error", "Unknown workspace settings action."))
    if (Type(requestId) != "String" || !RegExMatch(requestId, "^[A-Za-z0-9_-]{1,64}$"))
      return jsongo.Stringify(Map("ok", false, "error", "Invalid workspace request ID."))
    if (!IsObject(this._settingsGui) || this._settingsGui != view)
      return jsongo.Stringify(Map("ok", false, "error", "The settings window is closed."))
    if (IsObject(this._workspaceActionRequest))
      return jsongo.Stringify(Map("ok", false, "error", "Wait for the current workspace action to finish."))
    if (!IsObject(this._workspaceActionTimer))
      this._workspaceActionTimer := this._runPendingWorkspaceSettingsAction.Bind(this)
    this._workspaceActionRequest := Map("view", view, "command", command, "requestId", requestId, "running", false)
    try this._scheduleWorkspaceSettingsAction()
    catch Error as queueError {
      this._workspaceActionRequest := 0
      return jsongo.Stringify(Map("ok", false, "error", "The workspace action could not be queued."))
    }
    return jsongo.Stringify(Map("ok", true, "queued", true, "requestId", requestId))
  }

  _scheduleWorkspaceSettingsAction() {
    SetTimer(this._workspaceActionTimer, -1)
  }

  _runPendingWorkspaceSettingsAction() {
    request := this._workspaceActionRequest
    if (!IsObject(request) || request["running"])
      return
    if (this._settingsGui != request["view"]) {
      this._workspaceActionRequest := 0
      return
    }
    request["running"] := true
    try result := this.App.RunSyntheticWorkspaceSettingsAction(request["command"])
    catch Error as actionError {
      try this.outputDebugLine(AKApp.LOG_ERROR, "Deferred workspace action failed: " actionError.Message "`n" actionError.Stack, Map("source", "SyntheticWorkspaces"))
      result := jsongo.Stringify(Map("ok", false, "error", "The workspace action failed. Open Logs for details."))
    } finally {
      if (this._workspaceActionRequest = request)
        this._workspaceActionRequest := 0
    }
    if (this._settingsGui != request["view"])
      return
    try this._postWorkspaceSettingsActionResult(request["view"], request["requestId"], result)
    catch Error as deliveryError
      try this.outputDebugLine(AKApp.LOG_WARNING, "Workspace action reply could not be delivered: " deliveryError.Message, Map("source", "SyntheticWorkspaces"))
  }

  _postWorkspaceSettingsActionResult(view, requestId, result) {
    message := Map("type", "synthetic-workspace-settings-result", "requestId", requestId, "result", result)
    view.Control.wv.PostWebMessageAsJson(jsongo.Stringify(message))
  }

  _cancelPendingWorkspaceSettingsAction() {
    if (IsObject(this._workspaceActionTimer))
      SetTimer(this._workspaceActionTimer, 0)
    if (!IsObject(this._workspaceActionRequest) || !this._workspaceActionRequest["running"])
      this._workspaceActionRequest := 0
  }

  RefreshSettingsState() {
    if (this._settingsGui = 0)
      return false
    try {
      this._populateSettingsPage(this._settingsGui, true)
      return true
    } catch Error as refreshError {
      try this.outputDebugLine(AKApp.LOG_WARNING, "Settings could not be refreshed: " refreshError.Message, Map("source", "core"))
      return false
    }
  }

  _activateSettingsWindow() {
    WinActivate("ahk_id " this._settingsGui.hWnd)
  }

  _showSettingsAtSavedBounds(view) {
    if (!IsObject(this._settingsBoundsStore))
      this._settingsBoundsStore := AKSettingsWindowBounds(this.App.GetConfigFilePath())
    bounds := 0
    try bounds := this._fitSettingsWindowBounds(this._settingsBoundsStore.Load())
    if (IsObject(bounds)) {
      ; Show Hide lets WebViewGui initialize without activating. Use outer screen pixels for the final bounds.
      view.Show("Hide")
      if (DllCall("SetWindowPos", "Ptr", view.Hwnd, "Ptr", 0, "Int", bounds.left, "Int", bounds.top, "Int", bounds.width, "Int", bounds.height, "UInt", WindowFlags.SWP_NOZORDER | WindowFlags.SWP_NOACTIVATE)) {
        DllCall("ShowWindow", "Ptr", view.Hwnd, "Int", AKGui.SW_SHOW)
        return
      }
    }
    view.Show("w" AKSettingsWindowBounds.DefaultWidth " h" AKSettingsWindowBounds.DefaultHeight)
  }

  _fitSettingsWindowBounds(saved) {
    cursor := Buffer(8, 0)
    hasCursor := DllCall("GetCursorPos", "Ptr", cursor)
    cursorX := NumGet(cursor, 0, "Int")
    cursorY := NumGet(cursor, 4, "Int")
    primaryIndex := MonitorGetPrimary()
    workAreas := []
    fallback := 0
    primary := 0
    for monitor in WindowInfo.Monitors() {
      area := monitor.workArea
      if (area.right <= area.left || area.bottom <= area.top)
        continue
      workAreas.Push(area)
      if (monitor.index = primaryIndex)
        primary := area
      if (hasCursor && !IsObject(fallback) && cursorX >= monitor.left && cursorX < monitor.right && cursorY >= monitor.top && cursorY < monitor.bottom)
        fallback := area
    }
    if (!IsObject(fallback))
      fallback := IsObject(primary) ? primary : workAreas.Length ? workAreas[1] : 0
    return AKSettingsWindowBounds.Fit(saved, workAreas, fallback, A_ScreenDPI / 96)
  }

  _startSettingsBoundsTracking() {
    this._settingsNormalBounds := this._readSettingsWindowBounds(this._settingsGui.Hwnd)
    this._settingsPositionCallback := this._onSettingsPositionChanged.Bind(this)
    this._settingsExitCallback := this._onSettingsExit.Bind(this)
    OnMessage(AKGui.WM_WINDOWPOSCHANGED, this._settingsPositionCallback)
    OnExit(this._settingsExitCallback)
  }

  _stopSettingsBoundsTracking() {
    if (IsObject(this._settingsPositionCallback))
      OnMessage(AKGui.WM_WINDOWPOSCHANGED, this._settingsPositionCallback, 0)
    if (IsObject(this._settingsExitCallback))
      OnExit(this._settingsExitCallback, 0)
    this._settingsPositionCallback := 0
    this._settingsExitCallback := 0
    this._settingsNormalBounds := 0
  }

  _onSettingsPositionChanged(wParam, lParam, message, windowHwnd) {
    try {
      if (IsObject(this._settingsGui) && windowHwnd = this._settingsGui.Hwnd)
        this._rememberSettingsWindowBounds(windowHwnd)
    }
  }

  _readSettingsWindowBounds(windowHwnd) {
    try {
      if (WinGetMinMax(windowHwnd) != 0)
        return 0
      WinGetPos(&left, &top, &width, &height, windowHwnd)
      if (width > 0 && height > 0)
        return {left: left, top: top, width: width, height: height}
    }
    return 0
  }

  _rememberSettingsWindowBounds(windowHwnd) {
    bounds := this._readSettingsWindowBounds(windowHwnd)
    if (IsObject(bounds))
      this._settingsNormalBounds := bounds
  }

  _saveSettingsWindowBounds() {
    if (!IsObject(this._settingsGui) || !IsObject(this._settingsBoundsStore))
      return false
    this._rememberSettingsWindowBounds(this._settingsGui.Hwnd)
    return this._settingsBoundsStore.Save(this._settingsNormalBounds)
  }

  _onSettingsExit(*) {
    try this._saveSettingsWindowBounds()
    return 0
  }

  _getWebViewSettings() {
    settings := {DefaultWidth: AKSettingsWindowBounds.DefaultWidth, DefaultHeight: AKSettingsWindowBounds.DefaultHeight}
    bits := A_PtrSize * 8
    dllRelPath :=  bits "bit\\WebView2Loader.dll"

    ; Compiled build: extract embedded loader into temp and use it.
    ; if (A_IsCompiled) {
    ;   try {
    ;     WebViewCtrl.CreateFileFromResource(dllRelPath, WebViewCtrl.TempDir)
    ;   }
    ;   extractedDll := WebViewCtrl.TempDir "\\" dllRelPath
    ;   if (FileExist(extractedDll)) {
    ;     settings.DllPath := extractedDll
    ;     settings.DataDir := WebViewCtrl.TempDir
    ;     return settings
    ;   }
    ; }

    ; Script mode: use bundled library loader path.
    localDll := A_ScriptDir "\\lib\\WebViewToo-main\\Lib\\" dllRelPath
    if (FileExist(localDll)) {
      settings.DllPath := localDll
    }
    return settings
  }

  _populateSettingsPage(nw, preserveView:=false) {
    this._traceSettingsStartup("Populate begin")
    cfg := this.App.Config

    availablePlugins := this.App._getAvailablePlugins()
    disabledPlugins  := this.App._getDisabledPlugins()
    theme := this.IsDarkTheme() ? "dark" : "light"

    state := Map(
      "generalPage", this.App.GetGeneralSettingsPage(),
      "plugins", Map(
        "available", availablePlugins,
        "disabled", disabledPlugins,
        "debugLevels", this.App._getPluginDebugOverrides(),
        "globalDebugLevel", Integer(cfg.GENERAL.DebugLevel),
        "pages", this.App.GetPluginSettingsPages()
      ),
      "defaultActionHotkeys", this.App.GetDefaultActionHotkeys(),
      "hotkeys", this.App.GetHotkeysForSettings(),
      "windowLists", this.App.GetWindowListsForSettings(),
      "logs", AKBase.GetUiLogs(),
      "syntheticWorkspaces", this.App.GetSyntheticWorkspaceSettingsSnapshot(),
      "theme", theme,
      "ownTheme", this.App.GetOwnThemeForSettings(),
      "title", this.App.ScriptName " — Settings"
    )

    if (!preserveView) {
      if (this._settingsOpenPage != "")
        state["openPage"] := this._settingsOpenPage
      if (IsObject(this._settingsPageRequest))
        state["pageRequest"] := this._settingsPageRequest
      this._settingsOpenPage := ""
      this._settingsPageRequest := 0
    }

    if (AKBase._hasBindingProblems && !state.Has("openPage")) {
      state["openPage"] := "logs"
      state["logLevelFilter"] := [0, 1]
    }

    js := "(() => {`n"
    js .= "  const state = " . jsongo.Stringify(state) . ";`n"
    js .= "  if (window.SettingsPageBridge && typeof window.SettingsPageBridge.applyState === 'function') {`n"
    js .= "    try { window.SettingsPageBridge.applyState(state, " jsongo.Stringify(Map("preserveView", !!preserveView)) "); } catch (error) { console.error('Failed to apply settings state', error); }`n"
    js .= "  }`n"
    js .= "})();`n"

    if (this.App.Config.GENERAL.DebugLevel >= 4)
      FileOpen(A_ScriptDir "\_debug.js", "w", "UTF-8").Write(js)
    this._traceSettingsStartup("Apply state begin")
    nw.ExecuteScriptAsync(js)
    this._traceSettingsStartup("Apply state end")
    this._traceSettingsStartup("Populate end")
  }

  _setSettingsNavigationRequest(openPage, pageRequest) {
    openPageText := Trim("" openPage)
    if (openPageText = "" && !IsObject(pageRequest))
      return false

    if (openPageText != "") {
      this._settingsOpenPage := openPageText
      this._settingsPageRequest := 0
    }
    if (pageRequest is Map) {
      requestCopy := Map()
      for key, value in pageRequest
        requestCopy[key] := value
      this._settingsRequestSequence += 1
      requestCopy["token"] := this._settingsRequestSequence
      this._settingsPageRequest := requestCopy
    }
    return true
  }

  _saveSettingsJson(payload) {
    if (!this.App.ApplySettingsPayload(payload))
      return false
    if (this._settingsGui != 0) {
      this._populateSettingsPage(this._settingsGui)
    }
    return true
  }

  _saveGeneralSetting(key, value) {
    return this.App.SaveGeneralSetting(key, value)
  }

  _savePluginSetting(pluginId, key, value) {
    return this.App.SavePluginSetting(pluginId, key, value)
  }

  _saveHotkey(oldHotKey, hotKey, action, allowRiskyHotkeys:=0, exclusions:="") {
    return this.App.SaveHotkey(oldHotKey, hotKey, action, allowRiskyHotkeys, exclusions)
  }

  _removeHotkey(hotKey) {
    return this.App.RemoveHotkey(hotKey)
  }

  _addHotkey(hotKey, action, allowRiskyHotkeys:=0, exclusions:="") {
    return this.App.AddHotkey(hotKey, action, allowRiskyHotkeys, exclusions)
  }

  _startHotkeyRecording(nw, optionsJson:="") {
    ; Parse options from JSON string
    options := Map()
    if (optionsJson != "") {
      try {
        parsed := jsongo.Parse(optionsJson)
        if (parsed is Map || parsed is Object) {
          for key, value in parsed {
            options.Set("" key, value)
          }
        }
      } catch {
        ; Fall through with defaults
      }
    }

    this._hotkeyRecorder.StopRecording()
    this._resumeHotkeysAfterRecording()

    ; Set the callback to push updates to JS
    this._hotkeyRecorder.OnKeyRecorded := (rawHotkey, displayString) => this._pushHotkeyUpdate(nw, rawHotkey, displayString)

    ; Suspend app hotkeys while recording so captured keys do not trigger actions.
    this._suspendHotkeysForRecording()

    ; Start recording
    result := this._hotkeyRecorder.StartRecording(options)
    if (!result)
      this._resumeHotkeysAfterRecording()
    
    return jsongo.Stringify(Map("success", result))
  }

  _stopHotkeyRecording() {
    result := this._hotkeyRecorder.StopRecording()
    this._resumeHotkeysAfterRecording()
    
    ; Return final result
    finalResult := this._hotkeyRecorder.GetResult()
    return jsongo.Stringify(Map(
      "success", result,
      "raw", finalResult["raw"],
      "display", finalResult["display"]
    ))
  }

  _pushHotkeyUpdate(nw, rawHotkey, displayString) {
    if (this._settingsGui = 0)
      return

    ; Swapped keys record as the key they now send.
    logicalHotkey := this.App.LogicalHotkeyForRecording(rawHotkey)
    if (logicalHotkey != rawHotkey) {
      rawHotkey := logicalHotkey
      try displayString := convertToReadableHotkey(rawHotkey)
    }

    ; Build JSON payload
    payload := jsongo.Stringify(Map(
      "raw", rawHotkey,
      "display", displayString
    ))

    ; Push to JS via ExecuteScriptAsync
    js := "(() => {`n"
    js .= "  if (window._onAhkHotkeyRecorded && typeof window._onAhkHotkeyRecorded === 'function') {`n"
    js .= "    try { window._onAhkHotkeyRecorded(" payload "); } catch (error) { console.error('Failed to process hotkey update', error); }`n"
    js .= "  }`n"
    js .= "})();"

    nw.ExecuteScriptAsync(js)
  }

  _togglePlugin(pluginId, enabled) {
    result := this.App.TogglePlugin(pluginId, enabled)
    if (jsongo.Parse(result).Get("ok", false))
      this.RefreshSettingsState()
    return result
  }

  _setPluginDebugLevel(pluginId, level) {
    return this.App.SetPluginDebugLevel(pluginId, level)
  }

  _setLogPageActive(active) {
    activeText := Trim("" active)
    this._isLogPageActive := (active = true || activeText = "1" || activeText = "true")
    return true
  }

  _pushLogEntry(entry) {
    if (this._settingsGui = 0 || !this._isLogPageActive)
      return

    js := "(() => {`n"
    js .= "  if (window.SettingsPageBridge && typeof window.SettingsPageBridge.appendLogs === 'function') {`n"
    js .= "    try { window.SettingsPageBridge.appendLogs(" jsongo.Stringify([entry]) "); } catch (error) { console.error('Failed to append pushed logs', error); }`n"
    js .= "  }`n"
    js .= "})();`n"
    try this._settingsGui.ExecuteScriptAsync(js)
  }

  ; Made at the first use. Its listener tells an open settings page about every color change, also one from the dock or the stash.
  _windowColorSettings() {
    if (!this._windowColors) {
      this._windowColors := WindowColorSettings(this.App._windows)
      WindowColors.Listeners.Push((*) => this._windowColorsChanged())
    }
    return this._windowColors
  }

  _windowColorsChanged() {
    if (this._settingsGui = 0)
      return
    try this._settingsGui.ExecuteScriptAsync("window.SettingsPageBridge && window.SettingsPageBridge.windowColorsChanged && window.SettingsPageBridge.windowColorsChanged()")
  }

  _openDevTools() {
    if (this._settingsGui = 0)
      return false
    this._settingsGui.AreDevToolsEnabled := true
    this._settingsGui.OpenDevToolsWindow()
    return true
  }

  _browseForFile(currentPath:="", filter:="Audio Files (*.wav; *.mp3; *.ogg; *.flac)") {
    initialDir := A_ScriptDir
    pathText := Trim("" currentPath)
    if (pathText != "") {
      candidate := pathText
      if (!RegExMatch(candidate, "i)^[A-Z]:\\") && !RegExMatch(candidate, "^(\\\\|/)") )
        candidate := A_ScriptDir "\\" candidate
      if (FileExist(candidate))
        initialDir := (InStr(FileExist(candidate), "D")) ? candidate : RegExReplace(candidate, "\\[^\\]*$")
    }

    selectedPath := FileSelect("1", initialDir, "Select file", filter)
    if (selectedPath = "")
      return ""
    if (InStr(StrLower(selectedPath), StrLower(A_ScriptDir "\\")) = 1)
      return SubStr(selectedPath, StrLen(A_ScriptDir) + 2)

    return selectedPath
  }

  _setSettingsCloseGuard(active) {
    activeText := StrLower(Trim("" active))
    this._settingsCloseGuard := active = true || activeText = "1" || activeText = "true"
    return true
  }

  ; Alt+F4 and other window closes. With unsaved changes the new page asks the user first and then calls CloseSettings itself.
  _onSettingsWindowClose(view) {
    if (this._settingsCloseGuard && IsObject(this._settingsGui) && this._settingsGui = view) {
      try {
        view.ExecuteScriptAsync("window.SettingsPageBridge && window.SettingsPageBridge.requestClose && window.SettingsPageBridge.requestClose()")
        return true
      }
    }
    return this._closeSettings(view)
  }

  _closeSettings(view:=0) {
    if (!IsObject(this._settingsGui) || (IsObject(view) && this._settingsGui != view))
      return true
    view := this._settingsGui
    this._settingsCloseGuard := false
    try this._saveSettingsWindowBounds()
    this._stopSettingsBoundsTracking()
    this._cancelPendingWorkspaceSettingsAction()
    this._isLogPageActive := false
    AKBase.SetLogPushHandler(0)
    this._hotkeyRecorder.StopRecording()
    this._resumeHotkeysAfterRecording()
    this._settingsGui := 0
    this._settingsOpenPage := ""
    this._settingsPageRequest := 0
    try view.Destroy()
    this.outputDebugLine(AKApp.LOG_DEBUG, "Settings window closed", Map("source", "core"))
    return true
  }

  _suspendHotkeysForRecording() {
    this.App.SetInputRecording(true)
    if (A_IsSuspended)
      return
    this.App.SetAppHotkeysSuspended(true)
    this._recordingSuspendedByRecorder := true
  }

  _resumeHotkeysAfterRecording() {
    this.App.SetInputRecording(false)
    if (!this._recordingSuspendedByRecorder)
      return
    this.App.SetAppHotkeysSuspended(false)
    this._recordingSuspendedByRecorder := false
  }

  _applyUIScaling(percent) {
    if (this._settingsGui = 0)
      return
    scale := percent / 100
    js := "document.documentElement.style.setProperty('--ui-scale', '" scale "');"
    try this._settingsGui.ExecuteScriptAsync(js)
  }
}
