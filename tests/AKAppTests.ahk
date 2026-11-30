#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\helpers.ahk
#Include ..\lib\jsongo.ahk
#Include ..\lib\IniFile.ahk
#Include ..\includes\WindowsConstants.ahk
#Include ..\includes\defaultConfig.ahk
#Include ..\includes\AKBase.ahk
#Include ..\includes\AKGui.ahk
#Include ..\includes\AKApp.ahk
#Include ..\includes\AKPlugin.ahk


if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(AKAppTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(AKAppTests)


class AKAppTests {
   T01_GeneralSettingsDescriptorContract() {
      source := ReadRepoFile("includes\AKApp.ahk")
      AssertSourceMatches(source, "m)^class\s+AKApp\s+extends\s+AKBase\b", "AKApp class must extend AKBase")
      AssertSourceContains(source, "__DescribeGeneralSettings()", "AKApp must expose the general settings descriptor")
      AssertSourceContains(source, '"id", "general"', "General settings page id must remain stable")
      AssertSourceContainsAll(source, [
         '"key", "WelcomeMessage"',
         '"key", "DarkTheme"',
         '"key", "UIScalingPercent"',
         '"key", "DebugLevel"',
         '"key", "ToolTipTimeoutMs"',
         '"key", "StartupSound"',
         '"key", "NotificationSound"',
         '"key", "NotificationPosition"',
         '"key", "NotificationDurationMs"',
         '"key", "NotificationFontFace"',
         '"key", "NotificationTitleFontSize"',
         '"key", "NotificationMessageFontSize"',
         '"key", "NotificationPaddingX"',
         '"key", "NotificationPaddingY"',
         '"key", "NotificationMaxWidth"',
         '"key", "NotificationCornerRadius"',
         '"key", "NotificationShowBorder"',
         '"key", "ReloadAppHotkey"',
         '"key", "SuspendAppHotkey"',
         '"key", "SwapMouseXButtons"'
      ], "General settings descriptor field")
   }

   T02_ActionParameterArrayBypassesActionStringParsing() {
      source := ReadRepoFile("includes\AKApp.ahk")
      AssertSourceMatches(source, "m)^\s*RunActionWithResult\(ActionString, notifyOnError:=true, parameters\?\)\s*\{", "structured action calls must keep the optional third parameter array")
      AssertSourceMatches(source, "s)RunActionWithResult\([^)]*\)\s*\{\s*actionInfo := this\._parseActionInfo\(ActionString\)\s*if \(IsSet\(parameters\)\)\s*actionInfo\.params := parameters", "explicit values, including commas, must replace parsed parameters as the original array")
      AssertSourceContains(source, "this._callActionHandlerWithResult(actionHandler, actionInfo.params, ActionString, this._getCurrentHotkeyLabel(), notifyOnError)", "the checked parameter array must reach central dispatch")
   }

   T03_ActionDefinitionsKeepPublicMetadataAndDetachedParameters() {
      source := ReadRepoFile("includes\AKApp.ahk")
      AssertSourceMatches(source, "s)GetAvailableActionDefinitions\(\)\s*\{\s*definitions := \[\]\s*for actionName in this\.GetAvailableActionNames\(\)", "native action forms must keep the public metadata source")
      AssertSourceContainsAll(source, [
         "if (!this._actionRegistry.Has(actionName))",
         "definition := this._actionRegistry[actionName].Clone()",
         'definition["params"] := definition.Get("params", []).Clone()',
         "definitions.Push(definition)"
      ], "action definitions must keep separate metadata and parameter lists")
   }

   T04_ExistingSettingsUiResourcesSurviveTheWorkspacePort() {
      source := ReadRepoFile("Haribol!.ahk")
      for assetName in ["SettingsUi.js", "SettingsSearchController.js"] {
         resourcePath := "includes\ui\classes\" assetName
         AssertSourceContains(source, ";@Ahk2Exe-AddResource " resourcePath ", " resourcePath, "existing settings resources must remain in compiled builds")
         Yunit.assert(FileExist(A_ScriptDir "\..\" resourcePath), "existing settings resource must remain on disk: " assetName)
      }
   }

   T05_DeviceActionsStillUseStructuredDispatchAndActionDefinitions() {
      source := ReadRepoFile("includes\DeviceInputWindow.ahk")
      AssertSourceContains(source, 'this.app.RunActionWithResult(request.action["name"], true, request.action["params"])', "device actions must keep separate action names and parameter arrays")
      AssertSourceContains(source, "this.app.GetAvailableActionDefinitions()", "device action labels must keep their registered metadata source")
   }

   T06_StartupFailuresDoNotPublishPluginOrActions() {
      for stage in ["constructor", "debug", "config", "init"] {
         app := AKAppStartupAppFake()
         app.FailureStage := stage
         Yunit.assert(!app.AddPlugin("AKAppStartupFailingPluginFake"), stage)
         Yunit.assert(app._addedLibs.Count = 0, stage)
         Yunit.assert(app._pluginRegistry.Count = 0, stage)
         Yunit.assert(app._actionRegistry.Count = 0, stage)
         Yunit.assert(app._pluginConfigRegistry.Count = 0, stage)
         Yunit.assert(app.AvailableActions.Count = 0, stage)
         Yunit.assert(app.Notifications.Length = 1, stage)
         Yunit.assert(app.Notifications[1].style = "error", stage)
         Yunit.assert(app.Logs.Length = 1, stage)
         Yunit.assert(app.Logs[1].level = AKApp.LOG_ERROR, stage)
         Yunit.assert(app.Logs[1].meta["source"] = "AKAppStartupFailingPluginFake", stage)
         for detail in ["Test " stage " failure", "File:", "Line:", "Stack:"]
            Yunit.assert(InStr(app.Logs[1].text, detail), stage ": " detail)
         Yunit.assert(!InStr(app.Logs[1].text, "Plugin loaded:"), stage)
      }
   }

   T07_LaterPluginAndHotkeySetupStillRun() {
      app := AKAppStartupAppFake()
      app.FailureStage := "init"
      Yunit.assert(!app.AddPlugin("AKAppStartupFailingPluginFake"))
      app.FailureStage := ""
      Yunit.assert(app.AddPlugin("AKAppStartupLaterPluginFake"))
      app.BindAllHotkeys()
      Yunit.assert(!app._addedLibs.Has("AKAppStartupFailingPluginFake"))
      Yunit.assert(app._addedLibs.Has("AKAppStartupLaterPluginFake"))
      Yunit.assert(!app._pluginRegistry.Has("AKAppStartupFailingPluginFake"))
      Yunit.assert(app._pluginRegistry.Has("AKAppStartupLaterPluginFake"))
      Yunit.assert(app._actionRegistry.Has("StartupLaterAction"))
      Yunit.assert(app._pluginConfigRegistry.Has("AKAppStartupLaterPluginFake"))
      Yunit.assert(app.AvailableActions.Has("StartupLaterAction"))
      Yunit.assert(app.ReadyCount = 1)
      Yunit.assert(app.Hotkeys.Length = 1)
      Yunit.assert(app.Hotkeys[1].action = "StartupLaterAction()")
   }

   T08_LoadDiagnosticsFailuresDoNotAbortLaterPlugins() {
      app := AKAppStartupAppFake()
      app.FailureStage := "init"
      app.FailLog := true
      app.FailNotification := true
      Yunit.assert(!app.AddPlugin("AKAppStartupFailingPluginFake"))
      app.FailLog := false
      app.FailNotification := false
      app.FailureStage := ""
      Yunit.assert(app.AddPlugin("AKAppStartupLaterPluginFake"))
      app.BindAllHotkeys()
      Yunit.assert(app.ReadyCount = 1)
      Yunit.assert(app.Hotkeys.Length = 1)
   }

   T09_SuccessfulPluginRegistersOnlyAfterInit() {
      app := AKAppStartupAppFake()
      Yunit.assert(app.AddPlugin("AKAppStartupLaterPluginFake", AKApp.LOG_TRACE))
      plugin := app._addedLibs["AKAppStartupLaterPluginFake"]
      Yunit.assert(plugin.debugLevel = AKApp.LOG_TRACE)
      Yunit.assert(plugin.ConfigProcessed && plugin.Initialized)
      Yunit.assert(app.Logs.Length = 1)
      Yunit.assert(app.Logs[1].text = "Plugin loaded: AKAppStartupLaterPluginFake")
      Yunit.assert(app.Notifications.Length = 0)
   }

   T10_DisabledWorkspacePageUsesSavedValuesAndDefaultTypes() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DisabledPlugins := "SyntheticWorkspaces"
      app.Config["SyntheticWorkspaces"] := Map("WorkspaceInputEnabled", false, "OverviewBackKeys", "r")
      pages := app.GetPluginSettingsPages()
      Yunit.assert(pages.Length = 1 && pages[1]["id"] = "SyntheticWorkspaces")
      Yunit.assert(!pages[1]["enabled"])
      values := Map()
      for section in pages[1]["sections"] {
         for field in section["fields"]
            values[field["key"]] := field["value"]
      }
      Yunit.assert(values.Count = 5)
      Yunit.assert(values["WorkspaceInputEnabled"] = false)
      Yunit.assert(values["WorkspaceSwitchMode"] = "while-held")
      Yunit.assert(values["OverviewBackKeys"] = "r")
      Yunit.assert(values["DimOtherMonitorsInOverview"] = true)
      types := app._buildPluginTypeIndex()["SyntheticWorkspaces"]
      Yunit.assert(types["WorkspaceInputEnabled"] = "boolean")
      Yunit.assert(types["DimOtherMonitorsInOverview"] = "boolean")
      Yunit.assert(app._addedLibs.Count = 0 && app.AvailableActions.Count = 0)
      Yunit.assert(app.ConfigSaves = 0 && app.SettingsReads = 0)
   }

   T11_DisabledWorkspaceSettingsSaveBooleanWithoutLoadingPlugin() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DisabledPlugins := "SyntheticWorkspaces"
      app.Config["SyntheticWorkspaces"] := Map()
      result := jsongo.Parse(app.SavePluginSetting("SyntheticWorkspaces", "WorkspaceInputEnabled", "false"))
      Yunit.assert(result["ok"])
      Yunit.assert(Type(app.Config["SyntheticWorkspaces"]["WorkspaceInputEnabled"]) = "Integer")
      Yunit.assert(app.Config["SyntheticWorkspaces"]["WorkspaceInputEnabled"] = false)
      Yunit.assert(app.ConfigSaves = 1 && app._addedLibs.Count = 0)
      Yunit.assert(app.SettingsReads = 0)
   }

   T12_DisabledWorkspaceSnapshotDoesNotStartTheEngine() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DisabledPlugins := "SyntheticWorkspaces"
      snapshot := app.GetSyntheticWorkspaceSettingsSnapshot()
      Yunit.assert(snapshot["status"] = "disabled")
      Yunit.assert(!snapshot["enabled"] && !snapshot["loaded"] && !snapshot["running"])
      Yunit.assert(snapshot["canEdit"] && snapshot["workspaces"].Length = 8)
      Yunit.assert(!snapshot["canOpenOverview"] && !snapshot["canRestoreWindows"])
      Yunit.assert(app._addedLibs.Count = 0 && app.SettingsReads = 1)
      Yunit.assert(app.ConfigSaves = 0)
      Yunit.assert(!snapshot.Has("hwnd") && !snapshot.Has("path"))
   }

   T13_FailedWorkspaceStartupKeepsItsPageAndSafeStatus() {
      app := AKAppWorkspaceSettingsAppFake()
      app.FailureStage := "constructor"
      Yunit.assert(!app.AddPlugin("SyntheticWorkspaces"))
      Yunit.assert(app.GetPluginSettingsPages().Length = 1)
      snapshot := app.GetSyntheticWorkspaceSettingsSnapshot()
      Yunit.assert(snapshot["status"] = "error" && !snapshot["loaded"])
      Yunit.assert(snapshot["canEdit"])
      Yunit.assert(InStr(snapshot["message"], "Open Logs"))
      Yunit.assert(!InStr(snapshot["error"], "private") && !InStr(snapshot["error"], ":\"))
      Yunit.assert(InStr(app.Logs[1].text, "private") && InStr(app.Logs[1].text, "Stack:"))
      Yunit.assert(app.AvailableActions.Count = 0 && app._pluginRegistry.Count = 0)
   }

   T14_WorkspaceActionsAcceptOnlyTheTwoAllowedCommands() {
      app := AKAppWorkspaceSettingsAppFake()
      Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
      result := jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction("overview"))
      Yunit.assert(result["ok"] && result["settings"]["canOpenOverview"])
      Yunit.assert(result["settings"]["actionReason"] = "")
      result := jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction("restore"))
      Yunit.assert(result["ok"] && !result["settings"]["switchingEnabled"])
      Yunit.assert(result["settings"]["status"] = "stopped" && result["settings"]["error"] = "")
      Yunit.assert(!result["settings"]["canOpenOverview"] && result["settings"]["canRestoreWindows"])
      Yunit.assert(app.ActionCalls.Length = 2)
      Yunit.assert(app.ActionCalls[1] = "overview" && app.ActionCalls[2] = "restore")
      for command in ["Run(other)", "ShowSyntheticWorkspaceOverview", "overview()", "", Map("command", "restore")] {
         result := jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction(command))
         Yunit.assert(!result["ok"])
      }
      Yunit.assert(app.ActionCalls.Length = 2)
      app.RuntimeSwitchingEnabled := false
      app.RuntimeFailed := true
      result := app.GetSyntheticWorkspaceSettingsSnapshot()
      Yunit.assert(result["status"] = "error" && result["error"] != "")
      result := jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction("overview"))
      Yunit.assert(!result["ok"] && !result["settings"]["canOpenOverview"])
      Yunit.assert(result["settings"]["status"] = "error")
      Yunit.assert(jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction("restore"))["ok"])
      app.RuntimeRunning := false
      Yunit.assert(!jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction("restore"))["ok"])
      Yunit.assert(app.ActionCalls.Length = 3)
   }

   T15_WorkspaceSaveRejectsExtraAndInvalidFieldsBeforeTheService() {
      app := AKAppWorkspaceSettingsAppFake()
      invalidRequests := ["not JSON", "[]", '{}', '{"workspaceId":"workspace-1","customName":"Work","customColor":"ABCDEF","hwnd":12}',
         '{"workspaceId":1,"customName":"Work","customColor":"ABCDEF"}', '{"workspaceId":"workspace-1","customName":{},"customColor":"ABCDEF"}']
      for request in invalidRequests {
         result := jsongo.Parse(app.SaveSyntheticWorkspaceAppearance(request))
         Yunit.assert(!result["ok"])
         Yunit.assert(result.Has("settings"))
      }
      Yunit.assert(app.Settings.SaveCalls = 0)
      Yunit.assert(!jsongo.Parse(app.ResetSyntheticWorkspaceAppearance(Map()))["ok"])
      Yunit.assert(app.Settings.ResetCalls = 0)
   }

   T16_WorkspaceSaveAndResetReturnTheUpdatedSnapshot() {
      app := AKAppWorkspaceSettingsAppFake()
      request := Map("workspaceId", "workspace-1", "customName", "Work", "customColor", "ABCDEF")
      result := jsongo.Parse(app.SaveSyntheticWorkspaceAppearance(jsongo.Stringify(request)))
      Yunit.assert(result["ok"] && result["settings"]["workspaces"][1]["customName"] = "Work")
      Yunit.assert(app.Settings.SaveCalls = 1 && app.Settings.ResetCalls = 0)
      result := jsongo.Parse(app.ResetSyntheticWorkspaceAppearance("workspace-1"))
      Yunit.assert(result["ok"] && result["settings"]["workspaces"][1]["customName"] = "")
      Yunit.assert(app.Settings.ResetCalls = 1)
      app.Settings.State["canEdit"] := false
      app.Settings.State["error"] := "Workspace state could not be loaded. The saved file was not changed."
      result := jsongo.Parse(app.SaveSyntheticWorkspaceAppearance(jsongo.Stringify(request)))
      Yunit.assert(!result["ok"] && !result["settings"]["canEdit"])
      Yunit.assert(result["settings"]["status"] = "error")
   }

   T17_WorkspaceCallbacksAndPayloadUseTheNarrowHostMethods() {
      source := ReadRepoFile("includes\AKGui.ahk")
      AssertSourceContains(source, '"syntheticWorkspaces", this.App.GetSyntheticWorkspaceSettingsSnapshot()', "settings must include the workspace snapshot")
      AssertSourceContains(source, 'nw.AddCallbackToScript("SaveSyntheticWorkspaceAppearance",', "settings must expose appearance saves")
      AssertSourceContains(source, 'nw.AddCallbackToScript("ResetSyntheticWorkspaceAppearance",', "settings must expose appearance reset")
      AssertSourceContains(source, 'nw.AddCallbackToScript("RunSyntheticWorkspaceSettingsAction",', "settings must expose bounded workspace commands")
      AssertSourceContains(source, "this.App.RunSyntheticWorkspaceSettingsAction(command)", "commands must use the checked host method")
   }

   T18_WorkspaceSettingsGetterKeepsOneSharedService() {
      app := AKAppWorkspaceSettingsAppFake()
      app._syntheticWorkspaceSettings := app.Settings
      firstService := AKApp.Prototype.GetSyntheticWorkspaceSettingsService.Call(app)
      secondService := AKApp.Prototype.GetSyntheticWorkspaceSettingsService.Call(app)
      Yunit.assert(firstService = app.Settings && secondService = firstService)
      Yunit.assert(app.SettingsReads = 0 && app.ConfigSaves = 0)
      source := ReadRepoFile("plugins\SyntheticWorkspaces.ahk")
      AssertSourceContains(source, "settingsService := this.App.GetSyntheticWorkspaceSettingsService()", "the plugin must use the app-owned settings service")
      AssertSourceContains(source, "stateStore := settingsService.Store", "the plugin must share the same state store")
      AssertSourceContains(source, "settingsService.AttachPersistence(persistence)", "running saves must use the same persistence state")
   }

   T19_SettingsPayloadContainsTheSafeWorkspaceSnapshot() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DebugLevel := AKApp.LOG_INFO
      app._syntheticWorkspaceStartupError := "Synthetic Workspaces could not start. Open Logs for details."
      gui := AKAppWorkspaceSettingsGuiFake(app)
      webView := AKAppWorkspaceWebViewFake()
      gui._populateSettingsPage(webView)
      Yunit.assert(RegExMatch(webView.Script, "m)const state = (.*);$", &stateMatch))
      state := jsongo.Parse(stateMatch[1])
      Yunit.assert(state.Has("syntheticWorkspaces"))
      Yunit.assert(state["syntheticWorkspaces"]["status"] = "error")
      Yunit.assert(state["syntheticWorkspaces"]["workspaces"].Length = 8)
      Yunit.assert(state["plugins"]["pages"][1]["id"] = "SyntheticWorkspaces")
      snapshotText := jsongo.Stringify(state["syntheticWorkspaces"])
      Yunit.assert(!InStr(snapshotText, "private") && !InStr(snapshotText, '"hwnd"') && !InStr(snapshotText, '"path"'))
      Yunit.assert(app.ConfigSaves = 0)
   }

   T20_PendingDisableKeepsRunningStatusAndRecoveryUntilReload() {
      app := AKAppWorkspaceSettingsAppFake()
      Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
      app.Config.GENERAL.DisabledPlugins := "SyntheticWorkspaces"
      snapshot := app.GetSyntheticWorkspaceSettingsSnapshot()
      Yunit.assert(!snapshot["enabled"] && snapshot["loaded"] && snapshot["running"])
      Yunit.assert(snapshot["status"] = "running")
      Yunit.assert(InStr(snapshot["message"], "It will stop after the app reloads."))
      Yunit.assert(snapshot["canOpenOverview"] && snapshot["canRestoreWindows"])
      result := jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction("restore"))
      Yunit.assert(result["ok"] && !result["settings"]["canOpenOverview"])
      Yunit.assert(result["settings"]["canRestoreWindows"])
      app.RuntimeRunning := false
      result := jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction("restore"))
      Yunit.assert(!result["ok"] && result["settings"]["status"] = "disabled")
      Yunit.assert(!result["settings"]["canRestoreWindows"])
   }
}

class AKAppStartupAppFake extends AKApp {
   __New() {
      this.Config := Map("GENERAL", {DebugLevel: AKApp.LOG_DEBUG}, "HOTKEYS", Map("F24", "StartupLaterAction()"))
      this.Config.DefineProp("GENERAL", {Value: this.Config["GENERAL"]})
      this.Config.DefineProp("HOTKEYS", {Value: this.Config["HOTKEYS"]})
      this.FailureStage := ""
      this.FailLog := false
      this.FailNotification := false
      this.Logs := []
      this.Notifications := []
      this.Hotkeys := []
      this.ReadyCount := 0
   }

   outputDebugLine(level, text, meta := 0) {
      if (this.FailLog)
         throw Error("Test log failure")
      this.Logs.Push({level: level, text: text, meta: meta})
   }

   ShowInfo(text, title := "", timeout := -1, style := "info") {
      if (this.FailNotification)
         throw Error("Test notification failure")
      this.Notifications.Push({text: text, title: title, timeout: timeout, style: style})
   }

   _validateHotkeysConfig() {
      return []
   }

   BindHotkey(key, handler, action, options := "On") {
      this.Hotkeys.Push({key: key, action: action})
   }
}

class AKAppStartupFailingPluginFake extends AKPlugin {
   __New(app) {
      super.__New(app)
      if (this.App.FailureStage = "constructor")
         throw Error("Test constructor failure")
      this.ConfigProcessed := false
      this.Initialized := false
   }

   Debug(level) {
      if (this.App.FailureStage = "debug")
         throw Error("Test debug failure")
      super.Debug(level)
   }

   _processPluginConfig() {
      if (this.App.FailureStage = "config")
         throw Error("Test config failure")
      Yunit.assert(!this.App._addedLibs.Has(this.__Class))
      this.ConfigProcessed := true
   }

   _init() {
      if (this.App.FailureStage = "init")
         throw Error("Test init failure")
      Yunit.assert(!this.App._addedLibs.Has(this.__Class))
      this.Initialized := true
   }

   __DescribePlugin() {
      return Map("plugin", Map("id", this.__Class), "config", [Map("key", "TestOption", "default", false)], "actions", [Map("action", "StartupLaterAction", "params", [])])
   }

   StartupLaterAction() {
      return true
   }

   OnPluginsReady() {
      this.App.ReadyCount += 1
   }
}

class AKAppStartupLaterPluginFake extends AKAppStartupFailingPluginFake {
}

class AKAppWorkspaceSettingsAppFake extends AKAppStartupAppFake {
   __New() {
      super.__New()
      this.Config.GENERAL.DisabledPlugins := ""
      this.ConfigSaves := 0
      this.Config.DefineProp("Save", {Call: (*) => this.ConfigSaves += 1})
      this.Settings := AKAppWorkspaceSettingsServiceFake()
      this.SettingsReads := 0
      this.ActionCalls := []
      this.RuntimeRunning := true
      this.RuntimeSwitchingEnabled := true
      this.RuntimeFailed := false
   }

   _getAvailablePlugins() {
      return ["SyntheticWorkspaces"]
   }

   GetSyntheticWorkspaceSettingsService() {
      this.SettingsReads += 1
      return this.Settings
   }

   _getActionWindowContext() {
      return "test windows"
   }

   GetGeneralSettingsPage() {
      return Map("id", "general", "sections", [])
   }

   GetDefaultActionHotkeys() {
      return Map()
   }
}

class AKAppWorkspaceSettingsGuiFake extends AKGui {
   __New(app) {
      this.App := app
   }

   IsDarkTheme() {
      return false
   }
}

class AKAppWorkspaceWebViewFake {
   ExecuteScriptAsync(script) {
      this.Script := script
   }
}

class AKAppWorkspaceSettingsServiceFake {
   __New() {
      this.SaveCalls := 0
      this.ResetCalls := 0
      workspaces := []
      loop 8
         workspaces.Push(Map("id", "workspace-" A_Index, "customName", "", "customColor", ""))
      this.State := Map("canEdit", true, "error", "", "workspaces", workspaces)
   }

   GetSnapshot() {
      return jsongo.Parse(jsongo.Stringify(this.State))
   }

   SaveAppearance(payload) {
      this.SaveCalls += 1
      if (!this.State["canEdit"])
         return Map("ok", false, "error", this.State["error"])
      this.State["workspaces"][1]["customName"] := payload["customName"]
      this.State["workspaces"][1]["customColor"] := payload["customColor"]
      return Map("ok", true)
   }

   ResetAppearance(workspaceId) {
      this.ResetCalls += 1
      return this.SaveAppearance(Map("customName", "", "customColor", ""))
   }
}

class SyntheticWorkspaces extends AKAppStartupFailingPluginFake {
   __New(app) {
      if (app.FailureStage = "constructor")
         throw Error("Test startup failure with C:\private\state.json")
      super.__New(app)
   }

   __DescribePlugin() {
      return SyntheticWorkspaceSettingsDescriptor.Describe()
   }

   __ActionsHelp() {
      return Map("ShowSyntheticWorkspaceOverview", "Show overview", "RestoreAllSyntheticWorkspaceWindows", "Restore windows")
   }

   GetSettingsRuntimeStatus() {
      return Map("running", this.App.RuntimeRunning, "switchingEnabled", this.App.RuntimeSwitchingEnabled, "failed", this.App.RuntimeFailed)
   }

   ShowSyntheticWorkspaceOverview() {
      this.App.ActionCalls.Push("overview")
   }

   RestoreAllSyntheticWorkspaceWindows() {
      this.App.ActionCalls.Push("restore")
      this.App.RuntimeSwitchingEnabled := false
   }
}

; Block GUI dependencies. The tests use the fake app constructor and notifications.
class HotkeyRecorder {
   __New(*) {
      throw Error("Startup tests must not create a hotkey recorder")
   }
}

class WebViewGui {
   __New(*) {
      throw Error("Startup tests must not create a settings window")
   }
}

class Notify {
   static Show(*) {
      throw Error("Startup tests must not create notifications")
   }

   static Destroy(*) {
      throw Error("Startup tests must not use native notifications")
   }
}
