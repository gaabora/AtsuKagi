#Include SyntheticWorkspaces\WorkspaceService.ahk
#Include SyntheticWorkspaces\WorkspaceRuntime.ahk
#Include SyntheticWorkspaces\Windows\WindowBackend.ahk
#Include SyntheticWorkspaces\Windows\WindowEventService.ahk
#Include SyntheticWorkspaces\Windows\WorkspacePlacementBackend.ahk
#Include SyntheticWorkspaces\Windows\WallpaperBackend.ahk
#Include SyntheticWorkspaces\Windows\DesktopTint.ahk
#Include SyntheticWorkspaces\Windows\SwitchCover.ahk
#Include SyntheticWorkspaces\InputBindings.ahk
#Include SyntheticWorkspaces\Windows\InputBackend.ahk
#Include SyntheticWorkspaces\WorkspacePersistence.ahk
#Include SyntheticWorkspaces\WorkspaceStateStore.ahk
#Include SyntheticWorkspaces\SettingsDescriptor.ahk
#Include SyntheticWorkspaces\SettingsService.ahk
#Include SyntheticWorkspaces\Windows\StateFileBackend.ahk
#Include SyntheticWorkspaces\OverviewInputBindings.ahk
#Include SyntheticWorkspaces\OverviewRuntime.ahk
#Include SyntheticWorkspaces\Windows\OverviewHost.ahk
#Include SyntheticWorkspaces\Windows\OverviewProcessPipe.ahk
#Include SyntheticWorkspaces\Windows\OverviewProcessProxy.ahk
#Include SyntheticWorkspaces\ThumbnailCoordinator.ahk
#Include SyntheticWorkspaces\Windows\ThumbnailCaptureWorker.ahk
#Include SyntheticWorkspaces\Windows\DiagnosticsFileBackend.ahk
#Include SyntheticWorkspaces\PanelRuntime.ahk
#Include SyntheticWorkspaces\Windows\PanelHost.ahk
#Include SyntheticWorkspaces\PanelTray.ahk
#Include SyntheticWorkspaces\Windows\PanelTrayHost.ahk
#Include SyntheticWorkspaces\Windows\WindowNoticeHost.ahk
#Include ..\includes\InputRouter.ahk

class SyntheticWorkspaces extends AKPlugin {
  __New(app, service:=0, inputBackendFactory:=0) {
    super.__New(app)
    this._startupReporting := true
    this._lastReportedRuntimeError := ""
    this._diagnostics := 0
    this._fileDiagnostics := 0
    this._lastDiagnosticsSequence := 0
    this._stateLoadWarning := false
    this._overviewRuntime := 0
    this._overviewHost := 0
    this._panelRuntime := 0
    this._panelHost := 0
    this._panelTrayHost := 0
    this._noticeHost := 0
    this._persistence := 0
    this._prewarmTimer := 0
    this._overviewProcess := 0
    this._overviewProcessPid := 0
    this._overviewProcessTimer := 0
    this._useOverviewV2 := false
    this._overviewRightButtonContext := this._allowDesktopRightButton.Bind(this)
    this._placementBackend := 0
    this._winDragSnapProvider := 0
    if (IsObject(service))
      this._service := service
    else if (service = 0) {
      SplitPath(this.App.GetConfigFilePath(),, &configDirectory)
      if (configDirectory = "")
        configDirectory := "."
      this._attachDiagnosticsLog(WindowsSyntheticWorkspaceDiagnosticsFileBackend(configDirectory "\logs"))
      try this._createWorkspaceService()
      catch Error as constructionError {
        this._finishFailedStartup(constructionError.Message, constructionError)
        throw constructionError
      }
    }
    else
      throw TypeError("Synthetic Workspaces service must be an object")
    this._exitFn := 0
    this._exitRegistered := false
    this._inputRouter := 0
    this._inputBackend := 0
    this._inputBackendFactory := inputBackendFactory
    this._inputReady := false
    this._inputConfigured := false
    this._inputRuntimeDisabled := false
    this._closingInput := false
    this._overviewInputOpen := false
    this._inputStalledAt := 0
    this._overviewContextToken := 0
    this._capsInputEnabled := false
    this._overviewKeyIds := []
    this._nativeBindingRestorePending := false
  }

  _createWorkspaceService() {
    this._reportStartupStage("Reading saved workspace settings")
    settingsService := this.App.GetSyntheticWorkspaceSettingsService()
    stateStore := settingsService.Store
    this._stateLoadWarning := stateStore.WriteBlocked
    this._reportStartupStage("Creating the workspace model")
    workspaceModel := SyntheticWorkspaceStateSchema.ToModel(stateStore.Current)
    this._reportStartupStage("Creating workspace persistence")
    persistence := SyntheticWorkspacePersistence(stateStore)
    SplitPath(this.App.GetConfigFilePath(), , &configDirectory)
    persistence.HandoffBackend := WindowsSyntheticWorkspaceHandoffFileBackend((configDirectory != "" ? configDirectory : A_ScriptDir) "\synthetic-workspaces.handoff.json")
    settingsService.AttachPersistence(persistence)
    this._reportStartupStage("Preparing desktop placement")
    ; The hiding strategy applies after a reload. There is no live switch between strategies.
    handlingValue := this.Config.Has("InactiveWindowHandling") ? StrLower(Trim("" this.Config["InactiveWindowHandling"])) : "offscreen"
    placementBackend := WindowsSyntheticWorkspacePlacementBackend(handlingValue = "cover" ? "cover" : "offscreen")
    this._placementBackend := placementBackend
    this._reportStartupStage("Preparing monitor discovery")
    monitorBackend := WindowsSyntheticWorkspaceMonitorBackend()
    this._reportStartupStage("Preparing the overview host")
    rendererValue := this.Config.Has("UseOverviewV2") ? this.Config["UseOverviewV2"] : false
    this._useOverviewV2 := rendererValue = true || StrLower(Trim("" rendererValue)) = "true"
    this._overviewHost := WindowsSyntheticWorkspaceOverviewHost(monitorBackend, 0, this._useOverviewV2 ? "v2" : "legacy")
    this._overviewHost.OnTiming := this._reportOverviewTiming.Bind(this)
    this._overviewHost.Diagnostics := this._diagnostics
    if (this._useOverviewV2) {
      ; The active host owns the transition: the local WebView or the separate overview process.
      placementBackend.ReadTransitionAnchor := (*) => this._activeOverviewHost().GetTransitionAnchor()
      placementBackend.DescribeTransitionBlocker := (*) => WindowsSyntheticWorkspaceOverviewTransitionLayer.DescribeBlocker()
      placementBackend.PassForeground := (focusHwnd) => HasMethod(this._activeOverviewHost(), "PassForeground") && this._activeOverviewHost().PassForeground(focusHwnd)
      placementBackend.RepairTransitionAfterFocus := (focusHwnd) => this._activeOverviewHost().RepairTransitionAfterFocus(focusHwnd)
      this._configureOverviewTransition()
    }
    this._reportStartupStage("Preparing window discovery")
    windowBackend := WindowsSyntheticWorkspaceWindowBackend(this._isWorkspaceWindowBlocklisted.Bind(this), 0, 0, this._isInternalWorkspaceWindow.Bind(this), monitorBackend, this._reportStartupStage.Bind(this), this._useOverviewV2 ? 48 : 0)
    if (this.Config.Has("WorkspaceWindowBlocklist"))
      windowBackend.BlocklistRules := WindowsSyntheticWorkspaceWindowBackend.ParseBlocklist(this.Config["WorkspaceWindowBlocklist"])
    this._reportStartupStage("Preparing window events")
    windowEventService := WindowsSyntheticWorkspaceWindowEventService()
    this._reportStartupStage("Preparing the workspace runtime")
    workspaceRuntime := SyntheticWorkspaceRuntime(workspaceModel, windowBackend, 0, windowEventService, placementBackend, monitorBackend, persistence, this._diagnostics)
    tilingValue := this.Config.Has("OverviewTilingEnabled") ? this.Config["OverviewTilingEnabled"] : false
    workspaceRuntime.TilingEnabled := this._useOverviewV2 && (tilingValue = true || StrLower(Trim("" tilingValue)) = "true")
    autoValue := this.Config.Has("StrictTilesAutoArrange") ? this.Config["StrictTilesAutoArrange"] : false
    workspaceRuntime.StrictTilesAutoArrange := autoValue = true || StrLower(Trim("" autoValue)) = "true"
    this._switchCover := WindowsSyntheticWorkspaceSwitchCover()
    this._switchRuntime := workspaceRuntime
    this._switchMonitors := monitorBackend
    this._configureSwitchCover()
    workspaceRuntime.WallpaperBackend := WindowsSyntheticWorkspaceWallpaperBackend((configDirectory != "" ? configDirectory : A_ScriptDir) "\synthetic-workspaces.wallpaper.ini", A_AppData "\Haribol\Wallpapers")
    tintPercent := WindowsSyntheticWorkspaceDesktopTint.ParseOpacity(this.Config.Has("DesktopTint") ? this.Config["DesktopTint"] : 0)
    ; The color covers already paint the desktop.
    if (tintPercent && handlingValue != "cover")
      this._desktopTint := workspaceRuntime.DesktopTint := WindowsSyntheticWorkspaceDesktopTint(tintPercent)
    workspaceRuntime.StartupProgress := this._reportStartupStage.Bind(this)
    workspaceRuntime.OnFailure := this._reportRuntimeFailure.Bind(this)
    workspaceRuntime.InternalWindowCallback := this._isInternalWorkspaceWindow.Bind(this)
    this._persistence := persistence
    noticeValue := this.Config.Has("NewWindowNotice") ? this.Config["NewWindowNotice"] : true
    if (noticeValue = true || StrLower(Trim("" noticeValue)) = "true") {
      this._noticeHost := WindowsSyntheticWorkspaceNoticeHost()
      workspaceRuntime.OnWindowArrivedElsewhere := this._showArrivedNotice.Bind(this)
    }
    this._reportStartupStage("Preparing the overview runtime")
    this._overviewRuntime := SyntheticWorkspaceOverviewRuntime(workspaceRuntime, this._overviewHost)
    this._overviewRuntime.UseOverviewV2 := this._useOverviewV2
    this._overviewRuntime.SettingsService := settingsService
    thumbnailWorker := WindowsSyntheticWorkspaceThumbnailCaptureWorker()
    thumbnails := SyntheticWorkspaceThumbnailCoordinator(workspaceRuntime, thumbnailWorker, persistence.GetThumbnailMode.Bind(persistence), this._overviewRuntime.PublishThumbnail.Bind(this._overviewRuntime))
    thumbnails.StorePath := (configDirectory != "" ? configDirectory : A_ScriptDir) "\synthetic-workspaces.thumbnails.cache"
    thumbnails.BackgroundCapture := true
    workspaceRuntime.ThumbnailCoordinator := thumbnails
    this._overviewRuntime.ThumbnailCoordinator := thumbnails
    this._overviewRuntime.OnOpenChanged := this._setOverviewInputOpen.Bind(this)
    this._overviewRuntime.ReadMoveSnap := this._readOverviewMoveSnap.Bind(this)
    this._overviewRuntime.SetWaitTimer := (callback, periodMs) => SetTimer(callback, periodMs)
    this._overviewRuntime.OnDeferredError := (reason) => this.App.ShowInfo(reason, "Workspace overview", 6000, "error")
    this._overviewRuntime.OnDiagnostics := this._reportDiagnostics.Bind(this)
    this._reportStartupStage("Preparing the workspace service")
    this._service := SyntheticWorkspaceService(workspaceModel, workspaceRuntime, this._overviewRuntime)
    panelValue := this.Config.Has("PanelEnabled") ? this.Config["PanelEnabled"] : false
    if (panelValue = true || StrLower(Trim("" panelValue)) = "true") {
      this._panelHost := WindowsSyntheticWorkspacePanelHost(monitorBackend, this._overviewHost.ResolveIcon.Bind(this._overviewHost))
      toolbarText := ""
      toolbarPath := (configDirectory != "" ? configDirectory : A_ScriptDir) "\panel-toolbar.json"
      if (FileExist(toolbarPath))
        try toolbarText := FileRead(toolbarPath, "UTF-8")
      toolbar := SyntheticWorkspacePanelRuntime.ParseToolbar(toolbarText, &toolbarProblem)
      if (toolbarProblem != "")
        this._diagnostics.Write("panel.toolbar", Map("reason", toolbarProblem), -1, "warn")
      this._panelRuntime := SyntheticWorkspacePanelRuntime(workspaceRuntime, this._panelHost, SyntheticWorkspacePanelRuntime.ParseSettings((key, fallback) => this.Config.Has(key) ? this.Config[key] : fallback), toolbar, this._runPanelCommand.Bind(this))
      trayValue := this.Config.Has("PanelTrayIcons") ? this.Config["PanelTrayIcons"] : false
      if (trayValue = true || StrLower(Trim("" trayValue)) = "true") {
        this._panelRuntime.Tray := SyntheticWorkspacePanelTray()
        this._panelTrayHost := WindowsSyntheticWorkspacePanelTrayHost(this._panelRuntime.Tray, this._overviewHost._encodeIcon.Bind(this._overviewHost))
        this._panelRuntime.TrayHost := this._panelTrayHost
      }
      this._panelRuntime.OnCommandFailed := this._logPanelCommandFailure.Bind(this)
    }
    this._service.StartupProgress := this._reportStartupStage.Bind(this)
  }

  _attachDiagnosticsLog(backend) {
    this._fileDiagnostics := backend
    this._fileDiagnostics.OnFailure := this._reportFileLogFailure.Bind(this)
    this._diagnostics := SyntheticWorkspaceDiagnostics(backend.Now.Bind(backend))
    this._diagnostics.OnRecord := backend.Queue.Bind(backend)
    this._diagnostics.Write("session.start")
    ; An unhandled error still shows its dialog. Also write it to the log, so a later check sees it without a screenshot.
    if (!this.HasOwnProp("_errorLogger")) {
      this._errorLogger := this._logUnhandledError.Bind(this)
      OnError(this._errorLogger)
    }
  }

  ; A new window of a pinned app opened on another workspace. Tell the user where, and offer to go there or to stop these notices for the app.
  _showArrivedNotice(record) {
    if (!IsObject(this._noticeHost) || (IsObject(this._persistence) && this._persistence.IsNewWindowNoticeOff(record)))
      return false
    runtime := HasProp(this._service, "_workspaceRuntime") ? this._service._workspaceRuntime : 0
    if (!IsObject(runtime))
      return false
    workspaceId := record.WorkspaceId
    workspaceLabel := workspaceId
    color := ""
    defaults := SyntheticWorkspaceSettingsDescriptor.GetSlotInfo()
    for slotId in SyntheticWorkspaceModel.GetSlotIds() {
      if (runtime.Model.GetWorkspaceIdForSlot(slotId) != workspaceId)
        continue
      workspace := runtime.Model.GetWorkspace(workspaceId)
      workspaceLabel := defaults[slotId]["badge"] " " (workspace.CustomName != "" ? workspace.CustomName : defaults[slotId]["label"])
      color := workspace.HasProp("CustomColor") && workspace.CustomColor != "" ? workspace.CustomColor : defaults[slotId].Get("color", "")
      break
    }
    appName := RegExReplace(record.ExecutableName, "i)\.exe$", "")
    title := record.DisplayTitle != "" ? record.DisplayTitle : record.Title
    runtimeRecordId := record.RuntimeRecordId
    actions := [
      {label: "Go to the window", callback: () => runtime.FocusWorkspaceWindow(runtimeRecordId, Map("command", "NoticeGoTo"))},
      {label: "Always ignore " appName, callback: () => this._persistence.SaveNewWindowNoticeOff(record)}]
    try return this._noticeHost.Show("New window on " workspaceLabel, appName (title != "" ? ": " SubStr(title, 1, 120) : ""), actions, color)
    catch Error as noticeError {
      if (IsObject(this._diagnostics))
        this._diagnostics.Write("notice.failure", Map("reason", noticeError.Message), -1, "error")
      return false
    }
  }

  _logPanelCommandFailure(commandName, failure) {
    if (IsObject(this._diagnostics))
      this._diagnostics.Write("panel.command-failed", Map("command", commandName, "reason", failure.Message (failure.Extra != "" ? " (" SubStr("" failure.Extra, 1, 200) ")" : ""), "where", SyntheticWorkspaces.DescribeStack(failure)), -1, "error")
  }

  _logUnhandledError(thrown, mode) {
    try {
      ; Only the fields that the diagnostics accept: the message and its specific part, the function, the file line and the stack.
      details := Map("result", mode)
      if (thrown is Error) {
        details["reason"] := thrown.Message (thrown.Extra != "" ? " (" SubStr("" thrown.Extra, 1, 200) ")" : "")
        details["command"] := thrown.What
        details["where"] := SyntheticWorkspaces.DescribeStack(thrown)
        SplitPath(thrown.File, &fileName)
        details["operation"] := fileName ":" thrown.Line
      } else
        details["reason"] := SubStr("" thrown, 1, 200)
      if (IsObject(this._diagnostics))
        this._diagnostics.Write("app.unhandled-error", details, -1, "error")
      if (IsObject(this._fileDiagnostics))
        this._fileDiagnostics.Flush()
    }
    return 0
  }

  _reportFileLogFailure(message) {
    try this.outputDebugLine(SyntheticWorkspaces.LOG_ERROR, "Workspace file log is unavailable: " message, Map("source", "SyntheticWorkspaces"))
    catch Any {
    }
  }

  _finishFailedStartup(message, failure:=0) {
    ; The stack shows where the startup failed. Without it a message such as "Item has no value" cannot be found.
    details := Map("reason", message)
    if (failure is Error)
      details["where"] := SyntheticWorkspaces.DescribeStack(failure)
    if (IsObject(this._diagnostics))
      this._diagnostics.Write("startup.failure", details, -1, "error")
    if (IsObject(this._fileDiagnostics))
      this._fileDiagnostics.Close()
  }

  ; Only file names, lines and function names: no folders and no source text, so no private data goes to the log.
  static DescribeStack(failure) {
    frames := []
    for stackLine in StrSplit(failure.Stack, "`n", "`r") {
      if (RegExMatch(stackLine, "([^\\/]+\.ahk) \((\d+)\) : \[([^\]]*)\]", &frame))
        frames.Push(frame[1] ":" frame[2] " " frame[3])
      if (frames.Length >= 10)
        break
    }
    text := ""
    for frameText in frames
      text .= (text = "" ? "" : " < ") frameText
    return text
  }

  __DescribePlugin() {
    return SyntheticWorkspaceSettingsDescriptor.Describe()
  }

  GetSettingsRuntimeStatus() {
    running := HasMethod(this._service, "IsRunning") && this._service.IsRunning()
    runtime := HasProp(this._service, "_workspaceRuntime") ? this._service._workspaceRuntime : 0
    switchingEnabled := running && IsObject(runtime) && HasMethod(runtime, "IsSwitchingEnabled") && runtime.IsSwitchingEnabled()
    overviewBusy := running && IsObject(runtime) && ((HasMethod(runtime, "IsBusy") && runtime.IsBusy())
      || (HasMethod(runtime, "IsBackgroundWorkPaused") && runtime.IsBackgroundWorkPaused()))
    failed := IsObject(runtime) && HasProp(runtime, "LastSwitchError") && runtime.LastSwitchError != ""
    if (failed)
      this._reportRuntimeFailure(runtime.LastSwitchError)
    else
      this._lastReportedRuntimeError := ""
    exclusions := running && IsObject(runtime) && HasMethod(runtime, "GetWindowExclusionCounts") ? runtime.GetWindowExclusionCounts() : Map()
    return Map("running", !!running, "switchingEnabled", !!switchingEnabled, "failed", !!failed, "overviewBusy", !!overviewBusy, "windowExclusions", exclusions)
  }

  _reportRuntimeFailure(message) {
    if (Type(message) != "String" || message = "" || message = this._lastReportedRuntimeError)
      return false
    try {
      this.outputDebugLine(SyntheticWorkspaces.LOG_ERROR, "Workspace runtime failed: " message, Map("source", "SyntheticWorkspaces"))
      this._lastReportedRuntimeError := message
      return true
    }
    return false
  }

  _reportOverviewTiming(stage, elapsedMs) {
    if (IsObject(this._diagnostics)) {
      nowMs := this._diagnostics.Now()
      this._diagnostics.Write("overview.timing", Map("operation", stage), nowMs >= elapsedMs ? nowMs - elapsedMs : -1)
    }
    try this.outputDebugLine(SyntheticWorkspaces.LOG_DEBUG, "Overview " stage " took " elapsedMs " ms", Map("source", "SyntheticWorkspaces"))
  }

  _reportDiagnostics(snapshot) {
    for entry in snapshot["entries"] {
      if (entry["sequence"] <= this._lastDiagnosticsSequence)
        continue
      this._lastDiagnosticsSequence := entry["sequence"]
      level := entry["level"] = "error" ? SyntheticWorkspaces.LOG_ERROR : SyntheticWorkspaces.LOG_DEBUG
      try this.outputDebugLine(level, "Workspace trace #" entry["sequence"] " " entry["stage"] " elapsedMs=" entry["elapsedMs"] " " jsongo.Stringify(entry["details"]), Map("source", "SyntheticWorkspaces"))
    }
  }

  _processPluginConfig() {
    this._reportStartupStage("Applying workspace settings")
    this.__ApplyDefaultConfig()
  }

  _init() {
    this._reportStartupStage("Preparing overview input settings")
    ; An attached debugger makes script code 4 to 5 times slower, so the times in this log are not the normal ones.
    if (RegExMatch(DllCall("GetCommandLineW", "WStr"), "i)\s/Debug(=|\s)") && IsObject(this._diagnostics))
      this._diagnostics.Write("startup.debugger", Map("result", "attached", "reason", "Script code runs 4 to 5 times slower"), -1, "warning")
    this._configureOverviewOptions()
    if (this._stateLoadWarning)
      this.outputDebugLine(SyntheticWorkspaces.LOG_WARNING, "Workspace state could not be loaded. The saved file was not changed and automatic saves are blocked.", Map("source", "SyntheticWorkspaces"))
    if (!this._exitRegistered) {
      this._exitFn := this._onExit.Bind(this)
      OnExit(this._exitFn, -1)
      this._exitRegistered := true
    }
    try {
      this._reportStartupStage("Starting workspace services")
      ; The panel space is taken first, so the startup placement already uses the final work area.
      if (IsObject(this._panelHost) && IsObject(this._panelRuntime) && HasMethod(this._panelHost, "ReserveSpace"))
        try this._panelHost.ReserveSpace(this._panelRuntime.Settings)
      return this._service.Start()
    }
    catch Error as startError {
      if (IsObject(this._panelHost) && HasMethod(this._panelHost, "ReleaseSpace"))
        try this._panelHost.ReleaseSpace()
      this._unregisterExitCallback()
      this._finishFailedStartup(startError.Message, startError)
      throw startError
    } finally this._startupReporting := false
  }

  _reportStartupStage(stage) {
    if (this._startupReporting && IsObject(this._diagnostics) && !RegExMatch(stage, "^Reading (?:window metadata|window app identity|the window app icon): "))
      this._diagnostics.Write("startup.stage", Map("reason", stage))
    if (this._startupReporting && HasMethod(this.App, "ReportPluginStartupStage"))
      try this.App.ReportPluginStartupStage("SyntheticWorkspaces", stage)
  }

  OnPluginsReady() {
    if (HasMethod(this.App, "_findPluginInstanceById"))
      this._winDragSnapProvider := this.App._findPluginInstanceById("WinDrag")
    this._inputReady := true
    this._startPanel()
    processValue := this.Config.Has("OverviewInSeparateProcess") ? this.Config["OverviewInSeparateProcess"] : false
    if (this._useOverviewV2 && (processValue = true || StrLower(Trim("" processValue)) = "true"))
      this._startOverviewProcess()
    ; Prepare the overview page after startup, so the first open is fast. The delay keeps it out of the startup work.
    if (this._useOverviewV2 && IsObject(this._overviewHost) && HasMethod(this._overviewHost, "Prewarm")) {
      this._prewarmTimer := this._prewarmOverview.Bind(this)
      SetTimer(this._prewarmTimer, -2500)
    }
    this._startSelfTestCommands()
    return this._configureWorkspaceInput()
  }

  ; The live self-test (tests\SyntheticWorkspacesLiveSelfTest.ahk) cannot press the overview keys: the input layer reads the physical key state. Only when Haribol starts with --self-test, it accepts these fixed commands by WM_COPYDATA (dwData 0x48534654): the overview commands, dump, switch:<slot>, move:<slot>:<hwnd> and key:<overview input> (the action after the key binding, for example key:send-east). Nothing else runs.
  static SELF_TEST_COMMANDS := Map("overview-toggle", "ToggleSyntheticWorkspaceOverview", "overview-show", "ShowSyntheticWorkspaceOverview", "overview-hide", "HideSyntheticWorkspaceOverview")
  static SELF_TEST_SLOTS := Map("n", true, "ne", true, "e", true, "se", true, "s", true, "sw", true, "w", true, "nw", true)

  _startSelfTestCommands() {
    selfTest := false
    for argument in A_Args
      selfTest := selfTest || argument = "--self-test"
    if (!selfTest || this.HasProp("_selfTestCallback"))
      return false
    this._selfTestCallback := this._onSelfTestCommand.Bind(this)
    OnMessage(0x4A, this._selfTestCallback)
    try this._diagnostics.Write("self-test.commands", Map("result", "on"), -1, "warning")
    return true
  }

  _onSelfTestCommand(wParam, lParam, msg, hwnd) {
    if (NumGet(lParam, 0, "UPtr") != 0x48534654)
      return
    command := StrGet(NumGet(lParam, 2 * A_PtrSize, "Ptr"), NumGet(lParam, A_PtrSize, "UInt") // 2, "UTF-16")
    command := RTrim(command, "`n`r ")
    ; Run after the message returns, so the sender never waits for an overview command.
    if (command = "dump")
      SetTimer(ObjBindMethod(this, "_writeSelfTestState"), -1)
    else if (SyntheticWorkspaces.SELF_TEST_COMMANDS.Has(command))
      SetTimer(ObjBindMethod(this, "_runSelfTestCommand", SyntheticWorkspaces.SELF_TEST_COMMANDS[command]), -1)
    else if (RegExMatch(command, "^switch:([a-z]{1,2})$", &slotMatch) && SyntheticWorkspaces.SELF_TEST_SLOTS.Has(slotMatch[1]))
      SetTimer(ObjBindMethod(this, "_runSelfTestCommand", "SwitchSyntheticWorkspace", slotMatch[1]), -1)
    else if (RegExMatch(command, "^key:((?:(?:space|move|send)-)?(?:north|south|west|east)|confirm|back)$", &keyMatch))
      SetTimer(ObjBindMethod(this, "_runSelfTestCommand", "NavigateSyntheticWorkspaceOverview", keyMatch[1], "self-test"), -1)
    else if (RegExMatch(command, "^move:([a-z]{1,2}):(\d+)$", &moveMatch) && SyntheticWorkspaces.SELF_TEST_SLOTS.Has(moveMatch[1]))
      SetTimer(ObjBindMethod(this, "_runSelfTestCommand", "MoveWindowToSyntheticWorkspace", moveMatch[1], Integer(moveMatch[2])), -1)
    else
      return 0
    try this._diagnostics.Write("self-test.command", Map("command", command))
    return 1
  }

  ; Self-test only. A refused command is written to the log; it must not show an error dialog, which stops the next commands.
  _runSelfTestCommand(methodName, arguments*) {
    try this.%methodName%(arguments*)
    catch Error as commandError
      try this._diagnostics.Write(methodName = "MoveWindowToSyntheticWorkspace" ? "self-test.move" : "self-test.refused", Map("command", methodName, "result", "refused", "reason", commandError.Message), -1, "warning")
  }

  ; Self-test only: write the last overview state (cards, frames, slots) to %TEMP%\HaribolSelfTest\state.json, so the test can find cards on the screen.
  _writeSelfTestState() {
    state := IsObject(this._overviewRuntime) ? this._overviewRuntime.GetSelfTestState() : 0
    path := A_Temp "\HaribolSelfTest\state.json"
    DirCreate(A_Temp "\HaribolSelfTest")
    try FileDelete(path)
    FileAppend(state is Map ? jsongo.Stringify(state) : "{}", path, "UTF-8")
  }

  _prewarmOverview() {
    this._prewarmTimer := 0
    if (!this._inputReady || !IsObject(this._overviewHost))
      return
    try this._overviewHost.Prewarm()
    catch Error as prewarmError
      try this._diagnostics.Write("overview.prewarm", Map("result", "failed", "reason", prewarmError.Message), -1, "warning")
  }

  OnConfigChanged(key, value) {
    if (key = "OverviewFadeToBlackMs" || key = "OverviewRevealDesktopMs" || key = "OverviewRevealSettleMs" || key = "OverviewTransitionMode" || key = "OverviewMotion" || key = "SwitchMotion") {
      this._configureOverviewTransition()
      return
    }
    if (key = "OverviewOnAllMonitors" || key = "OverviewResizeGesture" || key = "OverviewSnapEnabled" || key = "OverviewSnapThreshold" || key = "DimOtherMonitorsInOverview") {
      this._configureOverviewOptions()
      return
    }
    if (key != "WorkspaceInputEnabled" && key != "WorkspaceSwitchMode" && key != "WorkspaceSwitchModifier" && key != "OverviewConfirmKeys" && key != "OverviewBackKeys")
      return
    try this._configureWorkspaceInput()
    finally this.App.RefreshInputOwnedHotkeys()
  }

  _configureWorkspaceInput() {
    if (!this._inputReady)
      return false
    enabledValue := this.Config.Has("WorkspaceInputEnabled") ? this.Config["WorkspaceInputEnabled"] : true
    inputEnabled := enabledValue = true || StrLower(Trim("" enabledValue)) = "true"
    overviewBindings := this._configureOverviewOptions()
    this._overviewKeyIds := overviewBindings["keyIds"]
    this._capsInputEnabled := inputEnabled
    this._deferGuardedBindingRestore()
    if ((!inputEnabled && !this._overviewInputOpen) || this._inputRuntimeDisabled || !this._service.IsRunning()) {
      this._stopWorkspaceInput()
      return false
    }
    switchMode := this.Config.Has("WorkspaceSwitchMode") ? this.Config["WorkspaceSwitchMode"] : "while-held"
    hotkeys := this.App.Config.Has("HOTKEYS") ? this.App.Config["HOTKEYS"] : Map()
    options := SyntheticWorkspaceInputBindings.Build(hotkeys, switchMode)
    options["modifier"] := this.Config.Has("WorkspaceSwitchModifier") ? this.Config["WorkspaceSwitchModifier"] : "capslock"
    options["onDiagnostic"] := this._writeWorkspaceGesture.Bind(this)
    session := inputEnabled ? SyntheticWorkspaceCapsLockSession(options) : 0
    if (!IsObject(this._inputRouter))
      this._inputRouter := AKInputRouter(this.App.RunAction.Bind(this.App), session)
    else
      this._inputRouter.SetCapsSession(session)
    if (this._overviewInputOpen && !this._inputRouter.GetMappingsSnapshot()["overviewOpen"])
      this._inputRouter.SetOverviewOpen(true, this._inputRouter.GetHeldSnapshot())
    this._refreshOverviewContext(overviewBindings)
    this._inputRouter.SetEnabled(true)
    this._inputConfigured := true
    try {
      if (!IsObject(this._inputBackend)) {
        this._inputBackend := IsObject(this._inputBackendFactory) ? this._inputBackendFactory.Call(this._inputRouter, this._isInputBlocked.Bind(this)) : WindowsSyntheticWorkspaceInputBackend(this._inputRouter, this._isInputBlocked.Bind(this))
        this._inputBackend.OnStopped := this._onInputBackendStopped.Bind(this)
        this._inputBackend.OnGuardsDrained := this._onInputGuardsDrained.Bind(this)
      }
      if (HasMethod(this._inputBackend, "ConfigureContextKeys"))
        this._inputBackend.ConfigureContextKeys(overviewBindings["keyIds"])
      this.App.RegisterInputRouter(this._inputRouter, this._ownsInputBinding.Bind(this), this._configureWorkspaceInput.Bind(this))
      return this._inputBackend.Start()
    }
    catch Error as backendStartError {
      this._closeWorkspaceInput()
      throw backendStartError
    }
  }

  _ownsInputBinding(hotkeyText, includeReleaseGuards:=true) {
    if (!this._inputConfigured)
      return false
    keepsGuards := includeReleaseGuards && this._hasInputReleaseGuards()
    if ((this._capsInputEnabled || keepsGuards) && SyntheticWorkspaceInputBindings.GetOwnedBindingId(hotkeyText) != "")
      return true
    ownedKeys := Map()
    if (this._overviewInputOpen) {
      for keyId in this._overviewKeyIds
        ownedKeys[keyId] := true
    }
    if (keepsGuards) {
      for keyId in this._inputRouter.GetMappingsSnapshot()["releaseGuards"]
        ownedKeys[keyId] := true
      if (IsObject(this._inputBackend) && HasMethod(this._inputBackend, "GetPendingNativeKeys")) {
        for keyId in this._inputBackend.GetPendingNativeKeys()
          ownedKeys[keyId] := true
      }
    }
    keyText := RegExReplace(Trim(hotkeyText), "i)\s+up$", "")
    keyText := RegExReplace(keyText, "^[~*$]+", "")
    if (RegExMatch(keyText, "[<>!^+#&]"))
      return false
    keyId := AKInputRouter.NormalizeKeyId(keyText)
    if (IsObject(this._inputBackend) && HasMethod(this._inputBackend, "GetBindingKeyId"))
      keyId := this._inputBackend.GetBindingKeyId(keyId)
    return ownedKeys.Has(keyId)
  }

  _deferGuardedBindingRestore() {
    if (!this._inputConfigured || !this._hasInputReleaseGuards() || !this.App.Config.Has("HOTKEYS"))
      return
    for hotkeyText, actionText in this.App.Config["HOTKEYS"] {
      if (this._ownsInputBinding(hotkeyText) && !this._ownsInputBinding(hotkeyText, false)) {
        this._nativeBindingRestorePending := true
        return
      }
    }
  }

  _hasInputReleaseGuards() {
    return (IsObject(this._inputRouter) && this._inputRouter.HasReleaseGuards()) || (IsObject(this._inputBackend) && HasMethod(this._inputBackend, "HasReleaseGuards") && this._inputBackend.HasReleaseGuards())
  }

  _onInputGuardsDrained() {
    if (!this._inputReady || this._closingInput || !this._nativeBindingRestorePending)
      return
    this._nativeBindingRestorePending := false
    this.App.RefreshInputOwnedHotkeys()
  }

  _isInputBlocked() {
    return this._inputRuntimeDisabled || this.App.IsInputRoutingBlocked() || (this._useOverviewV2 && IsObject(host := this._activeOverviewHost()) && HasMethod(host, "IsWorkspaceEditorFocused") && host.IsWorkspaceEditorFocused())
  }

  _writeWorkspaceGesture(details) => this._diagnostics.Write("input.gesture", details)

  _isOverviewInputActive() {
    return this._overviewInputOpen && (!IsObject(host := this._activeOverviewHost()) || host.IsForeground())
  }

  GetOverviewRightButtonContext() => this._useOverviewV2 ? this._overviewRightButtonContext : 0

  _allowDesktopRightButton(*) {
    if (!this._overviewInputOpen || this.App.IsInputRoutingBlocked())
      return true
    gesture := this._overviewRuntime.ResizeGesture
    if (gesture = "off" || GetKeyState("LWin", "P") || GetKeyState("RWin", "P") || GetKeyState("Alt", "P") != (gesture = "alt-right") || GetKeyState("Ctrl", "P") != (gesture = "ctrl-right") || GetKeyState("Shift", "P") != (gesture = "shift-right"))
      return true
    MouseGetPos(,, &windowHwnd)
    return !this._activeOverviewHost().IsOpenViewWindow(windowHwnd)
  }

  _stopWorkspaceInput() {
    if (IsObject(this._inputRouter))
      this._inputRouter.SetEnabled(false)
    if (IsObject(this._inputBackend))
      this._inputBackend.Stop()
  }

  _onInputBackendStopped() {
    if (this._closingInput)
      return
    this._nativeBindingRestorePending := false
    this._inputConfigured := false
    this.App.UnregisterInputRouter(this._inputRouter)
    this.App.RefreshInputOwnedHotkeys()
  }

  _closeWorkspaceInput() {
    this._closingInput := true
    try {
      if (IsObject(this._inputRouter))
        this._inputRouter.SetEnabled(false)
      if (IsObject(this._inputBackend))
        this._inputBackend.Close()
    } finally {
      if (IsObject(this._inputRouter) && HasMethod(this.App, "UnregisterInputRouter"))
        this.App.UnregisterInputRouter(this._inputRouter)
      this._nativeBindingRestorePending := false
      this._inputConfigured := false
      this._closingInput := false
    }
  }

  SwitchSyntheticWorkspace(slot) {
    return this._service.SwitchSyntheticWorkspace(slot)
  }

  MoveWindowToSyntheticWorkspace(slot, hwnd:=0) {
    return this._service.MoveWindowToSyntheticWorkspace(slot, hwnd)
  }

  MoveWindowAndSwitchSyntheticWorkspace(slot, hwnd:=0) {
    return this._service.MoveWindowAndSwitchSyntheticWorkspace(slot, hwnd)
  }

  ShowSyntheticWorkspaceOverview() {
    startedAt := A_TickCount
    try {
      result := this._service.ShowSyntheticWorkspaceOverview()
      this._setOverviewInputOpen(true)
      return result
    } finally this._reportOverviewTiming("open", A_TickCount - startedAt)
  }

  HideSyntheticWorkspaceOverview() {
    try return this._service.HideSyntheticWorkspaceOverview()
    finally {
      if (!IsObject(this._overviewRuntime) || !this._overviewRuntime.IsOpen())
        this._setOverviewInputOpen(false)
    }
  }

  ; The keys that the user pressed while Haribol was stopped all run right after it. They opened and closed the overview again, and the last one decided where the user landed. Ignore them.
  static STALL_MS := 2000
  static STALE_KEYS_MS := 300

  ToggleSyntheticWorkspaceOverview() {
    if (this._inputStalledAt && A_TickCount - this._inputStalledAt < SyntheticWorkspaces.STALE_KEYS_MS) {
      if (IsObject(this._diagnostics))
        this._diagnostics.Write("overview.toggle", Map("result", "ignored", "reason", "Keys pressed while Haribol was stopped"), -1, "warning")
      return false
    }
    result := this._service.ToggleSyntheticWorkspaceOverview()
    this._setOverviewInputOpen(IsObject(this._overviewRuntime) ? this._overviewRuntime.IsOpen() : !this._overviewInputOpen)
    return result
  }

  _setOverviewInputOpen(isOpen) {
    changed := this._overviewInputOpen != !!isOpen
    if (!changed)
      return
    this._overviewInputOpen := !!isOpen
    startedAt := A_TickCount
    steps := ""
    markStep := (stepName) => steps .= stepName "=" (A_TickCount - startedAt) " "
    if (IsObject(this._inputRouter))
      this._inputRouter.SetOverviewOpen(isOpen, this._inputRouter.GetHeldSnapshot())
    markStep("router")
    if (changed && this._inputReady && !this._inputRuntimeDisabled) {
      if (!this._inputConfigured || !this._capsInputEnabled)
        this._configureWorkspaceInput()
      else {
        this._deferGuardedBindingRestore()
        markStep("defer")
        bindings := this._configureOverviewOptions()
        markStep("options")
        this._overviewKeyIds := bindings["keyIds"]
        this._refreshOverviewContext(bindings)
        markStep("context")
        this._inputBackend.ConfigureContextKeys(bindings["keyIds"])
        markStep("keys")
      }
      this.App.RefreshInputOwnedHotkeys()
      markStep("hotkeys")
    }
    ; Something held this thread for about 10 s here several times. The times since the start name the step, and the last hotkey shows if another action interrupted it.
    if (A_TickCount - startedAt >= SyntheticWorkspaces.STALL_MS) {
      this._inputStalledAt := A_TickCount
      if (IsObject(this._diagnostics))
        this._diagnostics.Write("overview.input-stall", Map("result", Trim(steps), "reason", "last-hotkey=" A_ThisHotkey " prior=" A_PriorHotkey), A_TickCount - startedAt, "warning")
    }
  }

  _configureOverviewTransition() {
    this._configureSwitchCover()
    if (!this._useOverviewV2 || !IsObject(this._overviewHost))
      return
    this._overviewHost.FadeToBlackMs := this._readTransitionMs("OverviewFadeToBlackMs")
    this._overviewHost.RevealDesktopMs := this._readTransitionMs("OverviewRevealDesktopMs")
    this._overviewHost.RevealSettleMs := this._readTransitionMs("OverviewRevealSettleMs", 30)
    mode := this.Config.Has("OverviewTransitionMode") ? StrLower(Trim("" this.Config["OverviewTransitionMode"])) : "zoom"
    this._overviewHost.DesktopTransitionMode := mode = "fade" ? "fade" : "zoom"
    motion := this.Config.Has("OverviewMotion") ? StrLower(Trim("" this.Config["OverviewMotion"])) : "system"
    this._overviewHost.MotionMode := motion = "on" || motion = "off" ? motion : "system"
    this._copyTransitionSettings(this._overviewProcess)
  }

  ; SwitchMotion=fade: a switch without the overview cross-fades over OverviewRevealDesktopMs. OverviewMotion decides if it follows the Windows animation setting.
  _configureSwitchCover() {
    if (!this.HasOwnProp("_switchCover") || !IsObject(this._switchCover) || !this.HasOwnProp("_switchRuntime") || !IsObject(this._switchRuntime))
      return
    mode := this.Config.Has("SwitchMotion") ? StrLower(Trim("" this.Config["SwitchMotion"])) : "fade"
    motion := this.Config.Has("OverviewMotion") ? StrLower(Trim("" this.Config["OverviewMotion"])) : "system"
    this._switchCover.RevealMs := this._readTransitionMs("OverviewRevealDesktopMs")
    this._switchCover.FollowSystemMotion := motion != "on"
    ; OverviewMotion=off asks for instant switches: no cross-fade either.
    if (motion = "off")
      mode := "off"
    this._switchRuntime.SwitchCover := mode = "off" ? 0 : this._switchCover
    ; Make the cover layer a moment after start, so the first switch only copies the screen.
    if (mode != "off")
      SetTimer(this._prepareSwitchCover.Bind(this), -3000)
  }

  _prepareSwitchCover() {
    if (IsObject(this._switchRuntime.SwitchCover) && this.HasOwnProp("_switchMonitors") && IsObject(this._switchMonitors))
      try this._switchCover.Prepare(this._switchMonitors.ReadMonitors())
  }

  _copyTransitionSettings(proxy) {
    if (!IsObject(proxy))
      return
    proxy.FadeToBlackMs := this._overviewHost.FadeToBlackMs
    proxy.RevealDesktopMs := this._overviewHost.RevealDesktopMs
    proxy.RevealSettleMs := this._overviewHost.RevealSettleMs
    proxy.DesktopTransitionMode := this._overviewHost.DesktopTransitionMode
    proxy.MotionMode := this._overviewHost.MotionMode
  }

  _readTransitionMs(key, fallback:=150) {
    value := this.Config.Has(key) ? this.Config[key] : fallback
    return IsNumber(value) ? Round(Min(500, Max(0, value)) / 10) * 10 : fallback
  }

  _configureOverviewOptions() {
    confirmKeys := this.Config.Has("OverviewConfirmKeys") ? this.Config["OverviewConfirmKeys"] : "e"
    backKeys := this.Config.Has("OverviewBackKeys") ? this.Config["OverviewBackKeys"] : "q"
    bindings := SyntheticWorkspaceOverviewInputBindings.Build(confirmKeys, backKeys)
    if (IsObject(this._overviewRuntime)) {
      this._overviewRuntime.InputSettings := bindings["settings"]
      dimValue := this.Config.Has("DimOtherMonitorsInOverview") ? this.Config["DimOtherMonitorsInOverview"] : true
      this._overviewRuntime.DimOtherMonitors := dimValue = true || StrLower(Trim("" dimValue)) = "true"
      allMonitors := this.Config.Has("OverviewOnAllMonitors") ? this.Config["OverviewOnAllMonitors"] : false
      this._overviewRuntime.ShowOnAllMonitors := allMonitors = true || StrLower(Trim("" allMonitors)) = "true"
      resizeGesture := this.Config.Has("OverviewResizeGesture") ? this.Config["OverviewResizeGesture"] : "right"
      this._overviewRuntime.ResizeGesture := RegExMatch(resizeGesture, "^(right|alt-right|ctrl-right|shift-right|off)$") ? resizeGesture : "right"
      snapValue := this.Config.Has("OverviewSnapEnabled") ? this.Config["OverviewSnapEnabled"] : false
      this._overviewRuntime.OverviewSnapEnabled := snapValue = true || StrLower(Trim("" snapValue)) = "true"
      snapDistance := this.Config.Has("OverviewSnapThreshold") ? this.Config["OverviewSnapThreshold"] : 8
      this._overviewRuntime.OverviewSnapThreshold := IsInteger(snapDistance) ? Min(60, Max(0, Integer(snapDistance))) : 8
      if (HasMethod(this._overviewRuntime, "RequestUpdate"))
        this._overviewRuntime.RequestUpdate()
    }
    return bindings
  }

  _refreshOverviewContext(bindings) {
    if (this._overviewContextToken)
      this._inputRouter.PopContext(this._overviewContextToken)
    this._overviewContextToken := 0
    if (this._overviewInputOpen)
      this._overviewContextToken := this._inputRouter.PushContext("overview-space", bindings["bindings"], this._isOverviewInputActive.Bind(this))
  }

  NavigateSyntheticWorkspaceOverview(action, keyId:="") {
    if (!this._isOverviewInputActive())
      return false
    return this._service.NavigateOverview(action, keyId)
  }

  ; A toolbar command: a Haribol action (the same text as in a hotkey), a program with parameters, or a built-in command.
  _runPanelCommand(command) {
    if (command.Get("builtin", "") = "settings")
      return this.App.GUI.ShowSettings()
    if (command.Has("action"))
      return this.App.RunActionWithResult(command["action"], true)
    path := this._panelHost.FindFile(command["run"])
    commandLine := SyntheticWorkspacePanelRuntime.QuoteArgument(path != "" ? path : command["run"])
    for argument in command["arguments"]
      commandLine .= " " SyntheticWorkspacePanelRuntime.QuoteArgument(argument)
    directory := command["dir"]
    if (InStr(directory, "%")) {
      expanded := Buffer(65534, 0)
      if (DllCall("ExpandEnvironmentStringsW", "WStr", directory, "Ptr", expanded, "UInt", 32767))
        directory := StrGet(expanded)
    }
    return Run(commandLine, directory, command["windowMode"] = "minimized" ? "Min" : command["windowMode"] = "maximized" ? "Max" : "")
  }

  ; The panel starts after the workspace service, so its first state has the windows. A panel failure must not stop the workspaces.
  _startPanel() {
    if (!IsObject(this._panelRuntime) || this._panelRuntime.IsRunning() || !this._service.IsRunning())
      return false
    try {
      this._panelRuntime.Start()
      ; A tray failure leaves the panel and the Explorer tray as they are.
      if (IsObject(this._panelTrayHost)) {
        try this._panelTrayHost.Start()
        catch Error as trayError {
          if (IsObject(this._diagnostics))
            this._diagnostics.Write("panel.tray-failure", Map("reason", trayError.Message), -1, "error")
        }
      }
      return true
    } catch Error as panelError {
      try this._panelRuntime.Stop()
      try this._panelHost.ReleaseSpace()
      if (IsObject(this._diagnostics))
        this._diagnostics.Write("panel.failure", Map("reason", panelError.Message, "where", SyntheticWorkspaces.DescribeStack(panelError)), -1, "error")
      try this.outputDebugLine(SyntheticWorkspaces.LOG_ERROR, "The Haribol panel could not start: " panelError.Message, Map("source", "SyntheticWorkspaces"))
      return false
    }
  }

  _isInternalWorkspaceWindow(windowHwnd) {
    return (IsObject(this._placementBackend) && this._placementBackend.IsInternalWindow(windowHwnd)) || (IsObject(this._overviewHost) && this._overviewHost.IsInternalWindow(windowHwnd))
      || (this.HasOwnProp("_switchCover") && IsObject(this._switchCover) && this._switchCover.IsInternalWindow(windowHwnd))
      || (IsObject(this._overviewProcess) && this._overviewProcess.IsInternalWindow(windowHwnd))
      || (IsObject(this._panelHost) && this._panelHost.IsInternalWindow(windowHwnd))
      || (IsObject(this._panelTrayHost) && this._panelTrayHost.Hwnd = windowHwnd)
      || (IsObject(this._noticeHost) && this._noticeHost.Hwnd = windowHwnd)
      || (this.HasOwnProp("_desktopTint") && IsObject(this._desktopTint) && this._desktopTint.IsInternalWindow(windowHwnd))
      || (IsObject(this._winDragSnapProvider) && HasMethod(this._winDragSnapProvider, "IsSnapGuideWindow") && this._winDragSnapProvider.IsSnapGuideWindow(windowHwnd))
  }

  ; The host that shows the overview now: the separate process when it is ready, else the local WebView.
  _activeOverviewHost() => IsObject(this._overviewRuntime) && this._overviewRuntime.HasProp("Host") ? this._overviewRuntime.Host : this._overviewHost

  ; Start the separate overview process (setting OverviewInSeparateProcess, off by default). The local overview works until the process reports ready, and again when the process breaks.
  _startOverviewProcess() {
    if (!this._useOverviewV2 || A_IsCompiled || IsObject(this._overviewProcess))
      return false
    workerPath := A_LineFile "\..\SyntheticWorkspaces\Windows\OverviewProcessWorker.ahk"
    try {
      guid := Buffer(16)
      guidText := Buffer(78)
      DllCall("ole32\CoCreateGuid", "Ptr", guid)
      DllCall("ole32\StringFromGUID2", "Ptr", guid, "Ptr", guidText, "Int", 39)
      pipeName := "HaribolOverview" Trim(StrGet(guidText), "{}")
      pipe := WindowsSyntheticOverviewProcessPipe(pipeName, true)
      Run('"' A_AhkPath '" "' workerPath '" "' pipeName '" ' ProcessExist() ' view', A_ScriptDir, "Hide", &workerPid)
      pipe.ExpectedPid := workerPid
      proxy := WindowsSyntheticOverviewProcessProxy(pipe, workerPid, this._overviewHost)
      proxy.Diagnostics := this._diagnostics
      this._copyTransitionSettings(proxy)
      proxy.OnReady := this._useOverviewProcess.Bind(this)
      proxy.OnBroken := this._dropOverviewProcess.Bind(this)
      proxy.OnClosed := this._onOverviewProcessClosed.Bind(this)
      this._overviewProcess := proxy
      this._overviewProcessPid := workerPid
      proxy.StartPolling()
      ; A worker that is not ready in 10 s is not used.
      this._overviewProcessTimer := this._checkOverviewProcessStart.Bind(this)
      SetTimer(this._overviewProcessTimer, -10000)
      this._diagnostics.Write("overview.process", Map("result", "started"))
      return true
    } catch Error as startError {
      this._diagnostics.Write("overview.process", Map("result", "failed", "reason", startError.Message), -1, "warning")
      this._dropOverviewProcess(startError.Message)
      return false
    }
  }

  _useOverviewProcess() {
    proxy := this._overviewProcess
    if (!IsObject(proxy) || proxy.Broken)
      return
    if (!this._overviewRuntime.UseHost(proxy)) {
      ; The local overview is open. Try again soon.
      SetTimer(this._useOverviewProcess.Bind(this), -500)
      return
    }
    this._diagnostics.Write("overview.process", Map("result", "ready"))
  }

  _checkOverviewProcessStart() {
    this._overviewProcessTimer := 0
    if (IsObject(this._overviewProcess) && !this._overviewProcess.Ready)
      this._dropOverviewProcess("The overview process did not start in time")
  }

  ; The process broke or did not start: go back to the local overview.
  _dropOverviewProcess(reason) {
    proxy := this._overviewProcess
    this._overviewProcess := 0
    if (IsObject(this._overviewProcessTimer))
      SetTimer(this._overviewProcessTimer, 0)
    this._overviewProcessTimer := 0
    if (IsObject(this._overviewRuntime) && IsObject(proxy) && this._overviewRuntime.Host = proxy)
      this._restoreLocalOverview(proxy)
    if (IsObject(proxy))
      try proxy.Close()
    if (this._overviewProcessPid && ProcessExist(this._overviewProcessPid))
      try ProcessClose(this._overviewProcessPid)
    this._overviewProcessPid := 0
    try this._diagnostics.Write("overview.process", Map("result", "dropped", "reason", reason), -1, "warning")
    if (IsObject(proxy) && proxy.Ready && reason != "Haribol is closing")
      this._scheduleOverviewProcessRestart()
  }

  ; The local overview is slower, so one broken process must not decide for the whole run. Three restarts in ten minutes at most.
  _scheduleOverviewProcessRestart() {
    if (!this.HasOwnProp("_overviewProcessRestarts"))
      this._overviewProcessRestarts := []
    while (this._overviewProcessRestarts.Length && A_TickCount - this._overviewProcessRestarts[1] > 600000)
      this._overviewProcessRestarts.RemoveAt(1)
    if (this._overviewProcessRestarts.Length >= 3)
      return false
    this._overviewProcessRestarts.Push(A_TickCount)
    this._overviewProcessRestartTimer := this._restartOverviewProcess.Bind(this)
    SetTimer(this._overviewProcessRestartTimer, -2000)
    return true
  }

  _restartOverviewProcess() {
    this._overviewProcessRestartTimer := 0
    if (this._exitRegistered && this._service.IsRunning())
      this._startOverviewProcess()
  }

  ; Give the overview back to the local WebView. A running command keeps the host, so try again after it.
  _restoreLocalOverview(proxy, attempt:=0) {
    if (!IsObject(this._overviewRuntime) || this._overviewRuntime.Host != proxy)
      return
    if (this._overviewRuntime.IsOpen())
      try this._overviewRuntime.Hide()
    if (!this._overviewRuntime.UseHost(this._overviewHost) && attempt < 40)
      SetTimer(this._restoreLocalOverview.Bind(this, proxy, attempt + 1), -250)
  }

  ; The worker closed the overview on its own, because Haribol did not answer in time.
  _onOverviewProcessClosed(requestId) {
    if (IsObject(this._overviewRuntime) && this._overviewRuntime.IsOpen() && this._overviewRuntime.Host = this._overviewProcess)
      try this._overviewRuntime.Hide()
  }

  ; WinDrag holds the timers back during a drag. The overview process ends after 10 s without a packet, so WinDrag calls this about twice per second.
  ServeOverviewProcess() {
    if (IsObject(this._overviewProcess))
      this._overviewProcess.IsOpen() ? this._overviewProcess.KeepAlive() : this._overviewProcess.Pump()
  }

  _readOverviewMoveSnap() {
    if (IsObject(this._winDragSnapProvider) && HasMethod(this._winDragSnapProvider, "GetMoveSnapSettings"))
      return this._winDragSnapProvider.GetMoveSnapSettings()
    return 0
  }

  IsWinDragSnapCandidate(windowHwnd) {
    if (this._isInternalWorkspaceWindow(windowHwnd))
      return false
    runtime := HasProp(this._service, "_workspaceRuntime") ? this._service._workspaceRuntime : 0
    if (!IsObject(runtime) || !runtime.IsSwitchingEnabled())
      return true
    record := runtime.Cache.GetByHwnd(windowHwnd)
    return !IsObject(record) || (record.Classification != "ignored" && record.Classification != "unsupported" && (record.WorkspaceId = "" || record.WorkspaceId == runtime.Model.GetActiveWorkspaceId()))
  }

  DisableSyntheticWorkspaces() {
    this._inputRuntimeDisabled := true
    result := false
    try this._stopWorkspaceInput()
    finally {
      try result := this._service.DisableSyntheticWorkspaces()
      finally this._unregisterExitCallback()
    }
    return result
  }

  RestoreAllSyntheticWorkspaceWindows() {
    this._inputRuntimeDisabled := true
    result := false
    try this._stopWorkspaceInput()
    finally result := this._service.RestoreAllSyntheticWorkspaceWindows()
    return result
  }

  BeforeAppSuspend() {
    if (IsObject(this._inputRouter))
      this._inputRouter.SetBlocked("suspended", true)
    if (!this._service.IsRunning())
      return false
    try return this._service.PrepareForSuspend()
    catch Error as suspendError {
      try this._service.Stop()
      throw suspendError
    }
  }

  AfterAppResume() {
    if (!this._service.IsRunning())
      return false
    try {
      result := this._service.ResumeAfterSuspend()
      this._inputRuntimeDisabled := false
      if (IsObject(this._inputRouter))
        this._inputRouter.SetBlocked("suspended", false)
      this._configureWorkspaceInput()
      return result
    }
    catch Error as resumeError {
      try this._service.Stop()
      throw resumeError
    }
  }

  _isWorkspaceWindowBlocklisted(windowHwnd) {
    return this.IsWindowBlocklisted(windowHwnd, "SyntheticWorkspaces")
  }

  _shutdown() {
    this._inputReady := false
    if (this.HasOwnProp("_errorLogger")) {
      OnError(this._errorLogger, 0)
      this.DeleteProp("_errorLogger")
    }
    if (IsObject(this._prewarmTimer))
      SetTimer(this._prewarmTimer, 0)
    this._prewarmTimer := 0
    if (this.HasOwnProp("_overviewProcessRestartTimer") && IsObject(this._overviewProcessRestartTimer))
      SetTimer(this._overviewProcessRestartTimer, 0)
    if (IsObject(this._overviewProcess))
      try this._dropOverviewProcess("Haribol is closing")
    this._unregisterExitCallback()
    if (IsObject(this._noticeHost))
      try this._noticeHost.Close()
    if (IsObject(this._panelTrayHost))
      try this._panelTrayHost.Stop()
    if (IsObject(this._panelRuntime))
      try this._panelRuntime.Stop()
    try {
      try this._closeWorkspaceInput()
      finally this._service.Stop()
    } finally {
      if (IsObject(this._fileDiagnostics)) {
        this._diagnostics.Write("session.end")
        this._fileDiagnostics.Close()
      }
    }
    return true
  }

  _unregisterExitCallback() {
    if (!this._exitRegistered)
      return
    OnExit(this._exitFn, 0)
    this._exitRegistered := false
  }

  _onExit(exitReason:="", *) {
    ; A reload starts Haribol again at once: the windows of other workspaces can stay hidden.
    if (exitReason = "Reload" && this.HasOwnProp("_switchRuntime") && IsObject(this._switchRuntime))
      this._switchRuntime.KeepHiddenWindowsOnStop := true
    try this._shutdown()
    return 0
  }
}
