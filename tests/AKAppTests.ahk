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
   Yunit.Use(YunitStdOut).Test(A_Args.Length > 1 && A_Args[2] = "--hotkey-arguments" ? AKAppTests.HotkeyArguments : AKAppTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(AKAppTests)


class AKAppTests {
   class HotkeyArguments {
      Begin() {
         this.app := AKAppHotkeyArgumentsFake()
         for definition in SyntheticWorkspaceSettingsDescriptor.Describe()["actions"] {
            name := definition["action"]
            if (!HasMethod(this.app, name))
               continue
            this.app._actionRegistry[name] := definition
            this.app._registerAction(this.app, name, "SyntheticWorkspaces", "")
         }
         this.app._registerAction(this.app, "VariadicSample", "test", "")
         this.app._registerAction(this.app, "RequiredSample", "test", "")
      }

      InvalidSaveDoesNotReplaceAnyHotkey() {
         name := "NavigateSyntheticWorkspaceOverview"
         for actionText in [name, name "()", name "(,e)", name "(invalid)"] {
            saved := jsongo.Parse(this.app.SaveHotkey("F24", "^CapsLock", actionText))
            added := jsongo.Parse(this.app.AddHotkey("^CapsLock", actionText))
            Yunit.Assert(!saved["ok"] && !added["ok"] && InStr(saved["problems"][1], "Toggle synthetic workspace overview"))
            Yunit.Assert(this.app.Config.HOTKEYS.Count = 1 && this.app.Config.HOTKEYS.Has("F24") && !this.app.Hotkeys.Length)
         }
         this.app.Config.GENERAL.DisabledPlugins := ""
         changes := Map("hotkeys", [Map("hotKey", "^CapsLock", "action", name)], "disabledPlugins", ["KeepEnabled"])
         Yunit.Assert(!this.app.ApplySettingsPayload(jsongo.Stringify(changes)))
         Yunit.Assert(!this.app.ApplyEncodedSettings("", "KeepEnabled", "", "^CapsLock`t" name))
         Yunit.Assert(this.app.Config.GENERAL.DisabledPlugins = "" && this.app.Notifications[1].title = "Settings not saved")
         Yunit.Assert(this.app.Config.HOTKEYS.Count = 1 && this.app.Config.HOTKEYS.Has("F24"))
         this.app.Config.HOTKEYS["F24"] := name
         problems := AKApp.Prototype._validateHotkeysConfig.Call(this.app)
         Yunit.Assert(problems.Length = 1 && InStr(problems[1], "choose a command"))
         this.app.Config.DefineProp("Save", {Call: (*) => 0})
         repaired := jsongo.Parse(this.app.SaveHotkey("F24", "F24", name "(north)"))
         Yunit.Assert(repaired["ok"] && this.app.Config.HOTKEYS["F24"] = name "(north)")
         toggled := jsongo.Parse(this.app.AddHotkey("^CapsLock", "ToggleSyntheticWorkspaceOverview"))
         Yunit.Assert(toggled["ok"] && this.app.Config.HOTKEYS["^CapsLock"] = "ToggleSyntheticWorkspaceOverview")
      }

      RoutedAndStructuredCallsGetTheSameArgumentCheck() {
         name := "NavigateSyntheticWorkspaceOverview"
         Yunit.Assert(!this.app.RunAction(name) && !this.app.Calls.Length)
         Yunit.Assert(InStr(this.app.Notifications[1].text, "choose a command"))
         Yunit.Assert(!this.app.RunActionWithResult(name, false, ["invalid"])["ok"] && this.app.Notifications.Length = 1)
         for text in [name "(back)", name "(confirm,e)", "ToggleSyntheticWorkspaceOverview()", "VariadicSample"] {
            Yunit.Assert(!this.app._validateHotkeyEntry("^CapsLock", text, []).Length)
            this.app.RunAction(text)
         }
         Yunit.Assert(this.app.Calls.Length = 4 && this.app.Calls[2][1] == "confirm" && this.app.Calls[2][2] == "e")
         Yunit.Assert(this.app.RunActionWithResult(name, false, ["back", "q"])["ok"])
         Yunit.Assert(this.app._validateHotkeyEntry("F24", "RequiredSample", []).Length = 1)
         Yunit.Assert(this.app.RunActionWithResult("RequiredSample", false, [""])["ok"], "an explicit empty string is still a supplied parameter")
      }

      WindowIsFoundRightBeforeTheAction() {
         AddWindowSample(this.app)
         this.app.WindowUnderCursor := 777
         for text in ["WindowSample(window=cursor)", "WindowSample(2, window=active)", "WindowSample(size=3)", "NestedSample(WindowSample(window=cursor))"]
            this.app.RunAction(text)
         this.app.RunActionWithResult("WindowSample", false, [4, 555])
         Yunit.Assert(this.app.Calls.Length = 5 && this.app.Calls[1][1] = 1 && this.app.Calls[1][2] = 777)
         Yunit.Assert(this.app.Calls[2][1] = 2 && this.app.Calls[2][2] = 0 && this.app.Calls[3][1] = 3 && this.app.Calls[3][2] = 0)
         Yunit.Assert(this.app.Calls[4][2] = 777 && this.app.Calls[5][2] = 555, "a window handle from the code goes on unchanged")
         this.app.WindowUnderCursor := 0
         this.app.Logs := []
         Yunit.Assert(this.app.RunActionWithResult("WindowSample(window=cursor)", false)["ok"] && this.app.Calls.Length = 5)
         Yunit.Assert(InStr(this.app.Logs[1].text, "no window is under the cursor"))
      }

      InvalidActionIsNotBoundAndNamesItsParameter() {
         AddWindowSample(this.app)
         saved := jsongo.Parse(this.app.SaveHotkey("F24", "F24", "NestedSample(WindowSample(size=big))"))
         Yunit.Assert(!saved["ok"] && saved["problems"].Length = 1 && saved["parameterProblems"].Length = 1)
         Yunit.Assert(saved["parameterProblems"][1]["path"] = "handler.size" && InStr(saved["problems"][1], "whole number"))
         added := jsongo.Parse(this.app.AddHotkey("^F23", "WindowSample(speed=1)"))
         Yunit.Assert(!added["ok"] && InStr(added["parameterProblems"][1]["message"], "speed"))
         checked := jsongo.Parse(this.app.CheckActionForSettings("NestedSample(WindowSample(size=big))"))
         Yunit.Assert(!checked["ok"] && checked["parameterProblems"][1]["path"] = "handler.size" && jsongo.Parse(this.app.CheckActionForSettings("WindowSample(2)"))["ok"])
         result := AKApp.Prototype.BindHotkey.Call(this.app, "^F23", this.app.RunAction.Bind(this.app), "WindowSample(size=big)")
         Yunit.Assert(InStr(result, "size") && this.app.Logs[-1].level = AKApp.LOG_ERROR && this.app.Logs[-1].meta["settingRef"]["hotKey"] = "^F23")
         this.app.Config.HOTKEYS["^F23"] := "WindowSample(size=big)"
         this.app.Config.HOTKEYS["F24"] := "WindowSample(2)"
         problems := AKApp.Prototype._validateHotkeysConfig.Call(this.app)
         Yunit.Assert(problems.Length = 1 && InStr(problems[1], "^F23"), "the valid hotkey stays")
      }

      OnlyRegisteredActionsRun() {
         global AKAppTestsFunctionCalls := 0
         name := "AKAppTestsNotAnAction"
         for text in ["FileDelete", "FileDelete(C:\file.txt)", name, name "(1)"] {
            Yunit.Assert(!this.app.IsActionAvailable(text), text " is a function name, not a registered action")
            Yunit.Assert(InStr(this.app.GetActionProblems(text)[1]["message"], "Unknown action: " StrSplit(text, "(")[1] ". Choose an action"))
         }
         Yunit.Assert(!this.app.RunAction(name) && !this.app.RunAction(name "(1)") && !AKAppTestsFunctionCalls, "a function that is not registered must not run")
         Yunit.Assert(this.app.Notifications.Length = 2 && InStr(this.app.Notifications[1].text, name) && InStr(this.app.Notifications[1].text, "Settings > Hotkeys"))
         result := this.app.RunActionWithResult(name, false)
         Yunit.Assert(!result["ok"] && InStr(result["error"], "Unknown action: " name) && this.app.Notifications.Length = 2 && !AKAppTestsFunctionCalls)
         bound := AKApp.Prototype.BindHotkey.Call(this.app, "^F23", this.app.RunAction.Bind(this.app), name)
         Yunit.Assert(InStr(bound, "Unknown action: " name) && !this.app.Hotkeys.Length)
         saved := jsongo.Parse(this.app.SaveHotkey("F24", "F24", name))
         Yunit.Assert(!saved["ok"] && InStr(saved["problems"][1], name) && !AKAppTestsFunctionCalls)
         Yunit.Assert(!InStr(ReadRepoFile("includes\AKApp.ahk"), "(%actionName%)") && !InStr(ReadRepoFile("includes\AKApp.ahk"), "%actionHandler%"), "AKApp must not call a function by the name in an action text")
      }
   }

   T55_FailedPluginListWriteKeepsTheOldFileAndTheStart() {
      directory := A_Temp "\Haribol\tests\plugin-list-" DllCall("GetCurrentProcessId") "-" A_TickCount
      DirCreate(directory)
      try {
         app := AKAppStartupAppFake()
         app.Config.GENERAL.DisabledPlugins := ""
         app.DynamicPluginsAutogenFilePath := directory "\dynamicPlugins.ahk"
         reloads := []
         app.DefineProp("ReloadApp", {Call: (*) => reloads.Push(true)})
         app.DefineProp("_getAvailablePlugins", {Call: (*) => ["First"]})
         app._generateDynamicPlugins(["First"])
         Yunit.assert(Join(app._getDynamicallyEnabledPlugins(), ",") = "First", "the first write makes the file")
         app._generateDynamicPlugins(["First", "Second"])
         oldText := FileRead(app.DynamicPluginsAutogenFilePath, "RAW")
         Yunit.assert(Join(app._getDynamicallyEnabledPlugins(), ",") = "First,Second" && InStr(StrGet(oldText, "UTF-8"), "#Include plugins/Second.ahk"))
         ; Another program holds the file, so it cannot be replaced.
         lock := FileOpen(app.DynamicPluginsAutogenFilePath, "r-wd")
         try app._initPlugins()
         finally lock.Close()
         newText := FileRead(app.DynamicPluginsAutogenFilePath, "RAW")
         Yunit.assert(!reloads.Length && newText.Size = oldText.Size && StrGet(newText, "UTF-8") == StrGet(oldText, "UTF-8"), "a failed write must keep the complete old file and must not reload")
         Yunit.assert(app.Logs[-1].level = AKApp.LOG_ERROR && InStr(app.Logs[-1].text, "dynamicPlugins.ahk") && app.Notifications.Length = 1 && InStr(app.Notifications[1].text, "read-only"))
         fileCount := 0
         Loop Files, directory "\*"
            fileCount += 1
         Yunit.assert(fileCount = 1, "a failed write must leave no temporary file")
         app._initPlugins()
         Yunit.assert(reloads.Length = 1 && Join(app._getDynamicallyEnabledPlugins(), ",") = "First", "the next start saves the list and reloads")
      } finally DirDelete(directory, true)
   }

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
         '"key", "LogToFile"',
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
         '"key", "SuspendAppHotkey"'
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
         errorLog := app.Logs[app.Logs.Length]
         Yunit.assert(errorLog.level = AKApp.LOG_ERROR, stage)
         Yunit.assert(errorLog.meta["source"] = "AKAppStartupFailingPluginFake", stage)
         for detail in ["Test " stage " failure", "File:", "Line:", "Stack:"]
            Yunit.assert(InStr(errorLog.text, detail), stage ": " detail)
         Yunit.assert(!InStr(errorLog.text, "Plugin loaded:"), stage)
         Yunit.assert(app._pluginStartupStages.Count = 0)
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
      Yunit.assert(app.Logs[app.Logs.Length].text = "Plugin loaded: AKAppStartupLaterPluginFake")
      Yunit.assert(app._pluginStartupStages.Count = 0)
      Yunit.assert(app.Notifications.Length = 0)
   }

   T10_DisabledWorkspacePageIsHiddenWithoutLosingSavedValues() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DisabledPlugins := "SyntheticWorkspaces"
      app.Config["SyntheticWorkspaces"] := Map("WorkspaceInputEnabled", false, "OverviewBackKeys", "r", "WorkspaceSwitchModifier", "alt-shift", "WorkspaceWindowBlocklist", "class:Preview")
      Yunit.assert(app.GetPluginSettingsPages().Length = 0)
      app.Config.GENERAL.DisabledPlugins := ""
      pages := app.GetPluginSettingsPages()
      Yunit.assert(pages.Length = 1 && pages[1]["id"] = "SyntheticWorkspaces")
      Yunit.assert(pages[1]["enabled"])
      values := Map()
      for section in pages[1]["sections"] {
         for field in section["fields"]
            values[field["key"]] := field["value"]
      }
      Yunit.assert(values.Count = SyntheticWorkspaceSettingsDescriptor.Describe()["config"].Length)
      Yunit.assert(values["InactiveWindowHandling"] = "offscreen")
      Yunit.assert(values["WorkspaceInputEnabled"] = false)
      Yunit.assert(values["WorkspaceSwitchMode"] = "while-held")
      Yunit.assert(values["WorkspaceSwitchModifier"] = "alt-shift" && values["WorkspaceWindowBlocklist"] = "class:Preview")
      Yunit.assert(values["OverviewBackKeys"] = "r")
      Yunit.assert(values["DimOtherMonitorsInOverview"] = true)
      Yunit.assert(values["OverviewOnAllMonitors"] = false)
      Yunit.assert(values["UseOverviewV2"] = false && values["OverviewResizeGesture"] = "right")
      Yunit.assert(values["OverviewSnapEnabled"] = false && values["OverviewSnapThreshold"] = 8)
      types := app._buildPluginTypeIndex()["SyntheticWorkspaces"]
      Yunit.assert(types["WorkspaceInputEnabled"] = "boolean")
      Yunit.assert(types["DimOtherMonitorsInOverview"] = "boolean")
      Yunit.assert(types["OverviewOnAllMonitors"] = "boolean")
      Yunit.assert(types["UseOverviewV2"] = "boolean" && types["OverviewResizeGesture"] = "string")
      Yunit.assert(types["OverviewSnapEnabled"] = "boolean" && types["OverviewSnapThreshold"] = "integer")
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
      Yunit.assert(!snapshot["canEdit"] && snapshot["workspaces"].Length = 0)
      Yunit.assert(!snapshot["canOpenOverview"] && !snapshot["canRestoreWindows"])
      Yunit.assert(app._addedLibs.Count = 0 && app.SettingsReads = 0)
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
      errorLog := app.Logs[app.Logs.Length]
      Yunit.assert(InStr(errorLog.text, "private") && InStr(errorLog.text, "Stack:"))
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
      AssertSourceContains(source, 'functions["SaveSyntheticWorkspaceAppearance"] :=', "settings must expose appearance saves")
      AssertSourceContains(source, 'functions["ResetSyntheticWorkspaceAppearance"] :=', "settings must expose appearance reset")
      AssertSourceContains(source, 'functions["RunSyntheticWorkspaceSettingsAction"] :=', "settings must expose bounded workspace commands")
      AssertSourceContains(source, 'this._queueSyntheticWorkspaceSettingsAction(nw, command, requestId)', "settings callbacks must only queue workspace commands")
      AssertSourceContains(source, 'this.App.RunSyntheticWorkspaceSettingsAction(request["command"])', "deferred commands must use the checked host method")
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

   T21_AllDisabledPluginPagesAreHidden() {
      app := AKAppWorkspaceSettingsAppFake()
      app._pluginRegistry["LateSettingsPlugin"] := LateSettingsPlugin.Prototype.__DescribePlugin.Call(0)
      app.Config.GENERAL.DisabledPlugins := "SyntheticWorkspaces,LateSettingsPlugin"
      Yunit.assert(app.GetPluginSettingsPages().Length = 0)
      app.Config.GENERAL.DisabledPlugins := "SyntheticWorkspaces"
      pages := app.GetPluginSettingsPages()
      Yunit.assert(pages.Length = 1 && pages[1]["id"] = "LateSettingsPlugin")
      Yunit.assert(app.SettingsReads = 0)
   }

   T22_LoadingStatusKeepsTheCurrentStageWithoutReadingState() {
      app := AKAppWorkspaceSettingsAppFake()
      app._pluginsReadyNotified := false
      snapshot := app.GetSyntheticWorkspaceSettingsSnapshot()
      Yunit.assert(snapshot["status"] = "loading")
      Yunit.assert(app.ReportPluginStartupStage("SyntheticWorkspaces", "Reading window metadata: 4 of 10"))
      snapshot := app.GetSyntheticWorkspaceSettingsSnapshot()
      Yunit.assert(snapshot["status"] = "loading" && InStr(snapshot["message"], "4 of 10"))
      Yunit.assert(snapshot["startupStage"] = "Reading window metadata: 4 of 10")
      Yunit.assert(app.Logs[app.Logs.Length].level = AKApp.LOG_TRACE)
      Yunit.assert(snapshot["error"] = "" && !snapshot["canEdit"])
      Yunit.assert(app.SettingsReads = 0 && !IsObject(app._syntheticWorkspaceSettings))
      Yunit.assert(!app.ReportPluginStartupStage("SyntheticWorkspaces", "Reading window metadata: 4 of 10"))
      Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
      Yunit.assert(!app._pluginStartupStages.Has("SyntheticWorkspaces"))
      Yunit.assert(!app.ReportPluginStartupStage("SyntheticWorkspaces", "Later reconciliation"))
      Yunit.assert(app.GetSyntheticWorkspaceSettingsSnapshot()["status"] = "running")
   }

   T23_FailedStartupReportsItsLastStageAndClearsLoading() {
      app := AKAppWorkspaceSettingsAppFake()
      app._pluginsReadyNotified := false
      app.FailureStage := "init"
      Yunit.assert(!app.AddPlugin("SyntheticWorkspaces"))
      snapshot := app.GetSyntheticWorkspaceSettingsSnapshot()
      Yunit.assert(snapshot["status"] = "error")
      Yunit.assert(InStr(snapshot["message"], "Starting plugin"))
      Yunit.assert(snapshot["startupStage"] = "" && app._pluginStartupStages.Count = 0)
      Yunit.assert(InStr(app.Logs[app.Logs.Length].text, "Startup stage: Starting plugin"))
      Yunit.assert(InStr(app._pluginStartupErrors["SyntheticWorkspaces"], "Test init failure"))
      Yunit.assert(!InStr(jsongo.Stringify(snapshot), "Stack:"))
   }

   T24_StartupCompletionRefreshesLatePluginPagesWithoutActivation() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DebugLevel := AKApp.LOG_INFO
      app._pluginsReadyNotified := false
      gui := AKAppWorkspaceSettingsGuiFake(app)
      view := AKAppWorkspaceWebViewFake()
      gui._settingsGui := view
      app.GUI := gui
      Yunit.assert(gui.RefreshSettingsState())
      Yunit.assert(RegExMatch(view.Script, "m)const state = (.*);$", &beforeMatch))
      before := jsongo.Parse(beforeMatch[1])
      Yunit.assert(before["plugins"]["pages"].Length = 1)
      Yunit.assert(before["syntheticWorkspaces"]["status"] = "loading")
      Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
      Yunit.assert(app.AddPlugin("LateSettingsPlugin"))
      app.BindAllHotkeys()
      Yunit.assert(RegExMatch(view.Script, "m)const state = (.*);$", &afterMatch))
      after := jsongo.Parse(afterMatch[1])
      Yunit.assert(after["plugins"]["pages"].Length = 2)
      Yunit.assert(after["syntheticWorkspaces"]["status"] = "running")
      Yunit.assert(InStr(view.Script, '"preserveView":1'))
      Yunit.assert(view.ScriptCalls = 2 && gui.Activations = 0)
   }

   T25_ReopenRefreshesStateAndKeepsNavigationUnlessRequested() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DebugLevel := AKApp.LOG_INFO
      gui := AKAppWorkspaceSettingsGuiFake(app)
      view := AKAppWorkspaceWebViewFake()
      gui._settingsGui := view
      app.Settings.State["workspaces"][1]["customName"] := "Fresh name"
      gui.ShowSettings()
      Yunit.assert(InStr(view.Script, "Fresh name") && InStr(view.Script, '"preserveView":1'))
      Yunit.assert(view.ScriptCalls = 1 && gui.Activations = 1)
      gui.ShowSettings("plugins")
      Yunit.assert(InStr(view.Script, '"openPage":"plugins"') && InStr(view.Script, '"preserveView":0'))
      Yunit.assert(view.ScriptCalls = 2 && gui.Activations = 2)
   }

   T26_HotkeyBindingKeepsStartupErrorLogs() {
      previousLogs := AKBase._uiLogs
      previousLogId := AKBase._nextLogId
      try {
         AKBase._uiLogs := []
         app := AKAppBufferedStartupAppFake()
         app.FailureStage := "init"
         Yunit.assert(!app.AddPlugin("AKAppStartupFailingPluginFake"))
         app.FailureStage := ""
         Yunit.assert(app.AddPlugin("AKAppStartupLaterPluginFake"))
         app.BindAllHotkeys()
         foundError := false
         for entry in AKBase.GetUiLogs() {
            if (entry["level"] = AKApp.LOG_ERROR && InStr(entry["text"], "Test init failure") && InStr(entry["text"], "Stack:"))
               foundError := true
         }
         Yunit.assert(foundError)
         Yunit.assert(InStr(app._pluginStartupErrors["AKAppStartupFailingPluginFake"], "Test init failure"))
      } finally {
         AKBase._uiLogs := previousLogs
         AKBase._nextLogId := previousLogId
      }
   }

   T26a_LogFileKeepsTheLastRuns() {
      folder := A_Temp "\Haribol-log-test-" DllCall("GetCurrentProcessId", "UInt")
      previousLogs := AKBase._uiLogs
      try {
         DirCreate(folder)
         for name in ["2026-01-01_00-00-01", "2026-01-01_00-00-02", "2026-01-01_00-00-03"]
            FileAppend("old", folder "\haribol-" name ".log")
         AKBase._uiLogs := []
         AKBase._bufferLogMessage("before the file", AKBase.LOG_INFO)
         AKBase.SetLogFile(true, folder)
         AKBase._bufferLogMessage("in the file", AKBase.LOG_WARNING, Map("source", "test"))
         onDisk := ""
         loop files folder "\haribol-*.log"
            onDisk .= FileRead(A_LoopFilePath, "UTF-8")
         Yunit.assert(InStr(onDisk, "in the file"), "a line is on the disk at once, before the file closes")
         AKBase.SetLogFile(false, folder)
         AKBase._bufferLogMessage("after the file", AKBase.LOG_INFO)
         names := []
         loop files folder "\haribol-*.log"
            names.Push(A_LoopFileName)
         Yunit.assert(names.Length = 3 && !FileExist(folder "\haribol-2026-01-01_00-00-01.log"), "the oldest file goes: " names.Length)
         text := ""
         loop files folder "\haribol-*.log"
            text .= FileRead(A_LoopFilePath, "UTF-8")
         Yunit.assert(InStr(text, "INFO before the file") && InStr(text, "WARNING [test] in the file") && !InStr(text, "after the file"), text)
      } finally {
         AKBase.SetLogFile(false, folder)
         AKBase._uiLogs := previousLogs
         try DirDelete(folder, true)
      }
   }

   T27_PluginToggleRefreshesHiddenPagesOnlyAfterSuccess() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DebugLevel := AKApp.LOG_INFO
      gui := AKAppWorkspaceSettingsGuiFake(app)
      view := AKAppWorkspaceWebViewFake()
      gui._settingsGui := view
      Yunit.assert(jsongo.Parse(gui._togglePlugin("SyntheticWorkspaces", false))["ok"])
      Yunit.assert(RegExMatch(view.Script, "m)const state = (.*);$", &stateMatch))
      state := jsongo.Parse(stateMatch[1])
      Yunit.assert(state["plugins"]["pages"].Length = 0)
      Yunit.assert(state["syntheticWorkspaces"]["status"] = "disabled")
      Yunit.assert(app.SettingsReads = 0 && gui.Activations = 0)
      app.ToggleSucceeds := false
      Yunit.assert(!jsongo.Parse(gui._togglePlugin("SyntheticWorkspaces", true))["ok"])
      Yunit.assert(view.ScriptCalls = 1)
   }

   T28_QuietRefreshKeepsPendingOneTimeNavigation() {
      app := AKAppWorkspaceSettingsAppFake()
      app.Config.GENERAL.DebugLevel := AKApp.LOG_INFO
      gui := AKAppWorkspaceSettingsGuiFake(app)
      view := AKAppWorkspaceWebViewFake()
      gui._settingsGui := view
      Yunit.assert(gui._setSettingsNavigationRequest("plugin-Automations", Map("kind", "automation", "automationId", "test-rule")))
      Yunit.assert(gui.RefreshSettingsState())
      Yunit.assert(gui._settingsOpenPage = "plugin-Automations" && IsObject(gui._settingsPageRequest))
      Yunit.assert(!InStr(view.Script, '"pageRequest"'))
      gui._populateSettingsPage(view)
      Yunit.assert(InStr(view.Script, '"openPage":"plugin-Automations"') && InStr(view.Script, '"automationId":"test-rule"'))
      Yunit.assert(gui._settingsOpenPage = "" && gui._settingsPageRequest = 0)
      Yunit.assert(gui.Activations = 0)
   }

   ; Startup does not open Settings, also at a high debug level. The user opens it from the tray or a hotkey.
   T29_StartupDoesNotOpenSettings() {
      core := ReadRepoFile("includes\AKApp.ahk")
      Yunit.assert(RegExMatch(core, "ms)^  _initGUI\([^)]*\)\s*\{.*?^  \}", &guiInit))
      Yunit.assert(!InStr(guiInit[0], "ShowSettings"))
      main := ReadRepoFile("Haribol!.ahk")
      Yunit.assert(!InStr(main, "ShowSettings"))
   }

   T30_StartupTraceStaysOffWithoutTheExplicitFlag() {
      app := AKAppStartupTraceAppFake()
      Yunit.assert(!app._startupTraceEnabled)
      Yunit.assert(!app._writeStartupTrace("Test output"))
      app.ReportPluginStartupStage("TestPlugin", "Test stage")
      Yunit.assert(app.TraceLines.Length = 0)
      source := ReadRepoFile("includes\AKApp.ahk")
      AssertSourceContains(source, 'this._startupTraceEnabled := ArrayContains(A_Args, "--startup-trace")', "stdout tracing must require the explicit launch flag")
   }

   T31_StartupTraceIncludesStagesFullFailureAndCompletion() {
      app := AKAppStartupTraceAppFake()
      app._startupTraceEnabled := true
      app.FailureStage := "init"
      Yunit.assert(!app.AddPlugin("AKAppStartupFailingPluginFake"))
      foundStage := false
      foundError := false
      for line in app.TraceLines {
         if (InStr(line, "STARTUP STAGE | AKAppStartupFailingPluginFake | Starting plugin"))
            foundStage := true
         if (InStr(line, "STARTUP ERROR | AKAppStartupFailingPluginFake") && InStr(line, "Test init failure") && InStr(line, "File:") && InStr(line, "Stack:"))
            foundError := true
      }
      Yunit.assert(foundStage && foundError)
      app.FailureStage := ""
      Yunit.assert(app.AddPlugin("AKAppStartupLaterPluginFake"))
      app.BindAllHotkeys()
      Yunit.assert(InStr(app.TraceLines[app.TraceLines.Length], "STARTUP COMPLETE | plugins=1"))
   }

   T32_StartupTraceWriteFailureDoesNotStopPluginLoading() {
      app := AKAppStartupTraceAppFake()
      app._startupTraceEnabled := true
      app.FailTraceWrite := true
      Yunit.assert(!app._writeStartupTrace("Test output"))
      Yunit.assert(app.AddPlugin("AKAppStartupLaterPluginFake"))
      app.BindAllHotkeys()
      Yunit.assert(app.Hotkeys.Length = 1 && app.ReadyCount = 1)
   }

   T33_SettingsTraceCoversDocumentLoadAndStateApplication() {
      app := AKAppWorkspaceTraceAppFake()
      app._startupTraceEnabled := true
      app.Config.GENERAL.DebugLevel := AKApp.LOG_INFO
      gui := AKAppWorkspaceSettingsGuiFake(app)
      view := AKAppWorkspaceWebViewFake()
      gui._onSettingsDocumentReady(view)
      Yunit.assert(view.ScriptCalls = 1 && app.TraceLines.Length = 6)
      Yunit.assert(InStr(app.TraceLines[1], "SETTINGS | DOMContentLoaded begin"))
      Yunit.assert(InStr(app.TraceLines[3], "SETTINGS | Apply state begin"))
      Yunit.assert(InStr(app.TraceLines[6], "SETTINGS | DOMContentLoaded end"))
      source := ReadRepoFile("includes\AKGui.ahk")
      for phase in ["WebView constructor", "Callback registration", "Navigate", "Show"] {
         AssertSourceContains(source, 'this._traceSettingsStartup("' phase ' begin")', "settings tracing must mark the start of " phase)
         AssertSourceContains(source, 'this._traceSettingsStartup("' phase ' end")', "settings tracing must mark the end of " phase)
      }
   }

   T34_SettingsTraceRemainsOptionalAndCannotBreakRefresh() {
      gui := AKAppWorkspaceSettingsGuiFake(Map())
      Yunit.assert(!gui._traceSettingsStartup("Test stage"))
      app := AKAppWorkspaceTraceAppFake()
      app.Config.GENERAL.DebugLevel := AKApp.LOG_INFO
      gui := AKAppWorkspaceSettingsGuiFake(app)
      view := AKAppWorkspaceWebViewFake()
      gui._onSettingsDocumentReady(view)
      Yunit.assert(app.TraceLines.Length = 0 && view.ScriptCalls = 1)
      app := AKAppThrowingGuiTraceAppFake()
      app.Config.GENERAL.DebugLevel := AKApp.LOG_INFO
      gui := AKAppWorkspaceSettingsGuiFake(app)
      gui._settingsGui := view
      Yunit.assert(gui.RefreshSettingsState())
      Yunit.assert(view.ScriptCalls = 2)
   }

   T35_TurnOffHotkeyCallsTheNativeFunction() {
      app := AKAppStartupAppFake()
      keyName := "F24"
      neverActive := (*) => false
      HotIf()
      Hotkey(keyName, (*) => 0, "Off")
      HotIf(neverActive)
      try {
         app._assignedHotkeys[keyName] := Map("original", keyName)
         app._turnOffHotkey(keyName)
         Yunit.assert(!app._assignedHotkeys.Has(keyName))
         Yunit.assert(app.Logs.Length = 0, "native disable must use the recorded global context, not the current HotIf")
      } finally {
         HotIf()
         Hotkey(keyName, "Off")
      }
   }

   T52_MovedHotkeyBindsEveryVariantAndTurnsThemAllOff() {
      ; A key layout (Swap Buttons Handler) moves the hotkey F21 to F22 in one condition and to F23 everywhere. The test uses "Off", so no key is taken.
      app := AKAppKeyLayoutAppFake()
      layout := AKAppKeyLayoutFake()
      app.RegisterKeyLayout(layout)
      Yunit.assert(app.BindHotkey("F21", ObjBindMethod(app, "TranslatedTarget"), "", "Off") = 0, "the moved hotkey binds")
      definition := app._assignedHotkeys["F21"]
      Yunit.assert(definition["variants"].Length = 2 && definition["variants"][1]["name"] = "F22", "the configured name stays the key of the binding, with its native variants")
      app._translatedRuns["F22"] := "F21"
      Yunit.assert(app._translatedRuns.Get("F22", "F22") = "F21", "a running moved hotkey finds its configured name")
      app._translatedRuns.Delete("F22")
      app._turnOffHotkey("F21")
      Yunit.assert(!app._assignedHotkeys.Has("F21") && layout.Released.Length = 2, "turning it off turns off every variant and tells the layout")
      Yunit.assert(app.LogicalHotkeyForRecording("F22") = "F21", "a recorded physical key becomes the logical key")
      layout.Active := false
      Yunit.assert(app.BindHotkey("F21", ObjBindMethod(app, "TranslatedTarget"), "", "Off") = 0 && !app._assignedHotkeys["F21"].Has("variants"), "an inactive layout leaves hotkeys on their own key")
      app._turnOffHotkey("F21")
   }
   T53_RiskyHotkeysAreKeysThatPeopleNeedAlone() {
      for hotkeyText in ["LButton", "RButton", "Space", "Enter", "NumpadEnter", "Esc", "Escape", "Tab", "BS", "Delete", "Up", "WheelDown", "a", "vk41", "1", "/", "Numpad5", "LCtrl", "Shift", "LWin", "*Space", "+a", "+Left", "$Enter up"]
         Yunit.assert(AKApp.RiskyHotkeyReason(hotkeyText) != "", hotkeyText " must be risky")
      for hotkeyText in ["XButton1", "XButton2", "MButton", "WheelLeft", "WheelRight", "F1", "F24", "Media_Play_Pause", "Browser_Back", "Launch_App2", "CapsLock", "PrintScreen", "Pause", "ScrollLock", "AppsKey", "NumpadAdd", "^a", "#Space", "!Esc", "^+a", "CapsLock & w", "~Space", "~*RButton", "+F1", ""]
         Yunit.assert(AKApp.RiskyHotkeyReason(hotkeyText) = "", hotkeyText " must not be risky")
      Yunit.assert(InStr(AKApp.RiskyHotkeyReason("Space"), "Space alone"), "the reason names the key")
   }
   T54_SavingBlocksOnlyNewRiskyHotkeys() {
      app := AKAppStartupAppFake()
      app.AvailableActions["StartupLaterAction"] := Map("handlerFn", (*) => 0)
      entries := [Map("hotKey", "RButton", "action", "StartupLaterAction()")]
      blocked := app._validateHotkeyEntry("LButton", "StartupLaterAction()", entries)
      Yunit.assert(blocked.Length = 1 && InStr(blocked[1], "Risky hotkey blocked: LButton alone"), "a new left button hotkey is blocked")
      Yunit.assert(app._validateHotkeyEntry("XButton2", "StartupLaterAction()", entries).Length = 0, "button 5 is not risky")
      Yunit.assert(app._validateHotkeyEntry("LButton", "StartupLaterAction()", entries, -1, true).Length = 0, "Allow risky keys saves it")
      Yunit.assert(app._validateHotkeyEntry("RButton", "StartupLaterAction()", entries, 0, false, "RButton").Length = 0, "an old risky hotkey keeps working when its action changes")
   }
   T36_FailedNativeDisableKeepsTheAssignedHotkey() {
      app := AKAppStartupAppFake()
      keyName := "InvalidHotkeyForAKAppTest"
      definition := Map("original", keyName)
      app._assignedHotkeys[keyName] := definition
      app._turnOffHotkey(keyName)
      Yunit.assert(app._assignedHotkeys.Has(keyName))
      Yunit.assert(app._assignedHotkeys[keyName] = definition)
      Yunit.assert(app.Logs.Length = 1)
      Yunit.assert(app.Logs[1].level = AKApp.LOG_DEBUG)
      Yunit.assert(app.Logs[1].meta["source"] = "hotkeys")
      Yunit.assert(InStr(app.Logs[1].text, "Failed to unbind hotkey " keyName))
   }

   T37_WorkspaceActionWaitsUntilTheSettingsCallbackReturns() {
      app := AKAppDeferredWorkspaceAppFake()
      Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
      gui := AKAppWorkspaceActionGuiFake(app)
      accepted := jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "queue-1"))
      Yunit.assert(accepted["ok"] && accepted["queued"] && accepted["requestId"] = "queue-1")
      Yunit.assert(gui.Schedules = 1 && app.ActionCalls.Length = 0 && gui.Replies.Length = 0)
      gui._runPendingWorkspaceSettingsAction()
      gui._runPendingWorkspaceSettingsAction()
      Yunit.assert(app.ActionCalls.Length = 1 && app.ActionCalls[1] = "overview")
      Yunit.assert(gui.Replies.Length = 1 && gui.Replies[1]["requestId"] = "queue-1")
      Yunit.assert(jsongo.Parse(gui.Replies[1]["result"])["ok"] && !IsObject(gui._workspaceActionRequest))
   }

   T38_WorkspaceActionQueueRejectsInvalidAndBusyRequests() {
      gui := AKAppWorkspaceActionGuiFake(AKAppDeferredWorkspaceAppFake())
      for command in ["RunAnything()", "", 1] {
         result := jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, command, "bad-command"))
         Yunit.assert(!result["ok"])
      }
      for requestId in ["", "bad id", "<script>", Format("{:065}", 0)] {
         result := jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", requestId))
         Yunit.assert(!result["ok"])
      }
      Yunit.assert(gui.Schedules = 0)
      Yunit.assert(jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "first"))["ok"])
      Yunit.assert(!jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "restore", "second"))["ok"])
      Yunit.assert(gui.Schedules = 1 && gui._workspaceActionRequest["requestId"] = "first")
      gui._cancelPendingWorkspaceSettingsAction()
   }

   T39_ClosingSettingsCancelsAQueuedWorkspaceAction() {
      app := AKAppDeferredWorkspaceAppFake()
      gui := AKAppWorkspaceActionGuiFake(app)
      previousView := gui._settingsGui
      gui._queueSyntheticWorkspaceSettingsAction(previousView, "overview", "cancelled")
      gui._hotkeyRecorder := {StopRecording: (*) => 0}
      gui._closeSettings(previousView)
      gui._settingsGui := AKAppWorkspaceWebViewFake()
      gui._runPendingWorkspaceSettingsAction()
      Yunit.assert(app.ActionCalls.Length = 0 && gui.Replies.Length = 0 && !IsObject(gui._workspaceActionRequest))
      Yunit.assert(!jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(previousView, "overview", "stale-view"))["ok"])
      source := ReadRepoFile("includes\AKGui.ahk")
      AssertSourceContains(source, 'functions["CloseSettings"] := (wv, *) => this._closeSettings(nw)', "the WebView close must use the shared cleanup")
      ; A native close first asks the page when it has unsaved changes (SetCloseGuard); otherwise it uses the same cleanup.
      AssertSourceContains(source, 'nw.OnEvent("Close", (*) => this._onSettingsWindowClose(nw))', "native close must go through the close guard")
      AssertSourceContains(source, 'return this._closeSettings(view)', "native close without unsaved changes must use the same cleanup")
   }

   T40_DeferredWorkspaceActionRechecksAvailability() {
      app := AKAppDeferredWorkspaceAppFake()
      Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
      gui := AKAppWorkspaceActionGuiFake(app)
      gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "unavailable")
      app.RuntimeSwitchingEnabled := false
      gui._runPendingWorkspaceSettingsAction()
      result := jsongo.Parse(gui.Replies[1]["result"])
      Yunit.assert(!result["ok"] && app.ActionCalls.Length = 0)
      Yunit.assert(!result["settings"]["canOpenOverview"])
   }

   T41_UnexpectedDeferredErrorsReturnSafeResults() {
      app := AKAppDeferredWorkspaceAppFake()
      app.FailAction := true
      gui := AKAppWorkspaceActionGuiFake(app)
      gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "failure")
      gui._runPendingWorkspaceSettingsAction()
      result := jsongo.Parse(gui.Replies[1]["result"])
      Yunit.assert(!result["ok"] && InStr(result["error"], "Open Logs"))
      Yunit.assert(!InStr(gui.Replies[1]["result"], "private") && !IsObject(gui._workspaceActionRequest))
      Yunit.assert(InStr(app.Logs[1].text, "Test private failure"))
   }

   T42_RunningWorkspaceActionCannotReenterOrReplyToANewView() {
      app := AKAppDeferredWorkspaceAppFake()
      Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
      gui := AKAppWorkspaceActionGuiFake(app)
      app.ActionHook := gui.CloseDuringWorkspaceAction.Bind(gui)
      gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "old-view")
      gui._runPendingWorkspaceSettingsAction()
      Yunit.assert(app.ActionCalls.Length = 1 && gui.Replies.Length = 0)
      Yunit.assert(!gui.NestedAccepted && !IsObject(gui._workspaceActionRequest))
      Yunit.assert(jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "new-view"))["ok"])
      gui._cancelPendingWorkspaceSettingsAction()
   }

   T43_WorkspaceResultUsesTheTypedWebMessageChannel() {
      gui := AKAppWorkspaceActionGuiFake(AKAppDeferredWorkspaceAppFake())
      nativeCore := AKAppWorkspaceMessageCoreFake()
      view := {Control: {wv: nativeCore}}
      result := jsongo.Stringify(Map("ok", false, "error", '<test> "quoted"'))
      AKGui.Prototype._postWorkspaceSettingsActionResult.Call(gui, view, "wire-1", result)
      envelope := jsongo.Parse(nativeCore.Message)
      Yunit.assert(envelope["type"] = "synthetic-workspace-settings-result" && envelope["requestId"] = "wire-1")
      Yunit.assert(envelope["result"] = result && jsongo.Parse(envelope["result"])["error"] = '<test> "quoted"')
   }

   T44_FailedWorkspaceSchedulingDoesNotKeepABusyRequest() {
      gui := AKAppWorkspaceActionGuiFake(AKAppDeferredWorkspaceAppFake())
      gui.FailSchedule := true
      result := jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "schedule-failure"))
      Yunit.assert(!result["ok"] && !IsObject(gui._workspaceActionRequest))
      gui._runPendingWorkspaceSettingsAction()
      Yunit.assert(gui.Replies.Length = 0)
      gui.FailSchedule := false
      Yunit.assert(jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "retry"))["ok"])
      gui._cancelPendingWorkspaceSettingsAction()
   }

   T45_InputOwnershipRefreshTouchesOnlyChangedNativeBindings() {
      app := AKAppOwnershipRefreshFake()
      app.RefreshInputOwnedHotkeys()
      Yunit.assert(app.Disabled.Length = 1 && app.Disabled[1] = "F24" && !app.Bound.Length, "only the newly owned native binding must be disabled")
      app.Owned := false
      app.RefreshInputOwnedHotkeys()
      Yunit.assert(app.Bound.Length = 1 && app.Bound[1][1] = "F24", "only the released native binding must be restored")
      app.RefreshInputOwnedHotkeys()
      Yunit.assert(app.Bound.Length = 1 && app.Disabled.Length = 1, "unchanged ownership must not perform native work")
   }

   T46_BusyOverviewCanRetryAndDoesNotBlockRestore() {
      app := AKAppWorkspaceSettingsAppFake()
      Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
      gui := AKAppWorkspaceActionGuiFake(app)
      app.OverviewBusy := true
      Yunit.assert(jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "during-action"))["ok"])
      gui._runPendingWorkspaceSettingsAction()
      result := jsongo.Parse(gui.Replies[1]["result"])
      Yunit.assert(!result["ok"] && result["error"] = "Wait for the current workspace action to finish, then try again.")
      Yunit.assert(result["settings"]["overviewBusy"] && result["settings"]["canOpenOverview"] && result["settings"]["canRestoreWindows"])
      Yunit.assert(app.ActionCalls.Length = 0 && !IsObject(gui._workspaceActionRequest))

      app.OverviewBusy := false
      Yunit.assert(jsongo.Parse(gui._queueSyntheticWorkspaceSettingsAction(gui._settingsGui, "overview", "after-action"))["ok"])
      gui._runPendingWorkspaceSettingsAction()
      Yunit.assert(jsongo.Parse(gui.Replies[2]["result"])["ok"] && app.ActionCalls[1] = "overview")

      app.OverviewBusy := true
      Yunit.assert(jsongo.Parse(app.RunSyntheticWorkspaceSettingsAction("restore"))["ok"] && app.ActionCalls[2] = "restore")
   }

   T47_OverviewDispatchFailureUsesSafeRefreshedStatus() {
      for failure in ["busy", "stopped", "unknown"] {
         app := AKAppWorkspaceSettingsAppFake()
         Yunit.assert(app.AddPlugin("SyntheticWorkspaces"))
         app.OverviewFailure := failure
         resultJson := app.RunSyntheticWorkspaceSettingsAction("overview")
         result := jsongo.Parse(resultJson)
         Yunit.assert(!result["ok"] && app.ActionCalls.Length = 1)
         Yunit.assert(!InStr(resultJson, "private") && !InStr(resultJson, "Stack:"), "settings must not contain exception details")
         Yunit.assert(InStr(app.Logs[app.Logs.Length].text, "private"), "the real error must be in Logs")
         Yunit.assert(result["settings"]["canRestoreWindows"])
         if (failure = "busy")
            Yunit.assert(result["settings"]["canOpenOverview"] && result["error"] = "Wait for the current workspace action to finish, then try again.")
         else if (failure = "stopped")
            Yunit.assert(!result["settings"]["canOpenOverview"] && result["error"] = "Workspace switching stopped after an error. Restore the windows or reload the app.")
         else
            Yunit.assert(result["settings"]["canOpenOverview"] && result["error"] = "The workspace action failed. Open Logs for details.")
      }
   }

   T48_OverviewPointerConditionOnlyAppliesToRightButtonBindings() {
      app := AKAppStartupAppFake()
      pointerCondition := (*) => false
      Yunit.assert(!app._overviewRightButtonHotIf("RButton"))
      provider := Object()
      provider.DefineProp("GetOverviewRightButtonContext", {Call: (*) => pointerCondition})
      app._addedLibs["SyntheticWorkspaces"] := provider
      for binding in ["RButton", "~!RButton", "#RButton up", "MButton & RButton"]
         Yunit.assert(app._overviewRightButtonHotIf(binding) = pointerCondition)
      for binding in ["LButton", "F24", "WheelUp", "MyRButton"]
         Yunit.assert(!app._overviewRightButtonHotIf(binding))
      keyName := "F24"
      HotIf(pointerCondition)
      Hotkey(keyName, (*) => 0, "Off")
      HotIf()
      app._assignedHotkeys[keyName] := Map("original", keyName, "hotIf", pointerCondition)
      app._turnOffHotkey(keyName)
      Yunit.assert(!app._assignedHotkeys.Has(keyName), "the disabled variant is found by its own context")
   }

   T49_SettingsBoundsKeepNegativeCoordinatesAndPreferLargestOverlap() {
      secondary := {left: -1600, top: -120, right: 0, bottom: 840}
      primary := {left: 0, top: 30, right: 1920, bottom: 1040}
      saved := AKSettingsWindowBounds.Parse("-1250,-80,900,640")
      bounds := AKSettingsWindowBounds.Fit(saved, [secondary, primary], primary)
      Yunit.assert(bounds.left = -1250 && bounds.top = -80 && bounds.width = 900 && bounds.height = 640)
      straddling := AKSettingsWindowBounds.Parse("-550,40,900,640")
      bounds := AKSettingsWindowBounds.Fit(straddling, [primary, secondary], primary)
      Yunit.assert(bounds.left = -900 && bounds.top = 40, "the window must fit inside the monitor with most of its saved area")
   }

   T50_SettingsBoundsRecoverFromMissingMonitorAndClampToWorkArea() {
      area := {left: 0, top: 40, right: 720, bottom: 500}
      saved := AKSettingsWindowBounds.Parse("-1500,0,1000,880")
      bounds := AKSettingsWindowBounds.Fit(saved, [area], area)
      Yunit.assert(bounds.left = 0 && bounds.top = 40 && bounds.width = 720 && bounds.height = 460)
      tiny := AKSettingsWindowBounds.Fit(AKSettingsWindowBounds.Parse("170,60,100,100"), [area], area)
      Yunit.assert(tiny.left = 80 && tiny.top = 60 && tiny.width = 640 && tiny.height = 420, "too-small and unreachable bounds must be corrected together")
      other := {left: 720, top: 0, right: 2320, bottom: 900}
      fallback := AKSettingsWindowBounds.Fit(0, [area, other], other)
      Yunit.assert(fallback.left = 1110 && fallback.top = 170 && fallback.width = 820 && fallback.height = 560, "a missing saved value should center on the fallback monitor")
      for invalid in ["1,2,-3,4", "1,2,0,4", "1,2,3e2,400", "10000000,2,3,400"]
         Yunit.assert(!AKSettingsWindowBounds.Parse(invalid))
   }

   T51_SettingsBoundsCloseAndExitKeepTheLastNormalFrame() {
      configPath := A_Temp "\Haribol-settings-bounds-test-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount ".ini"
      sidecarPath := configPath ".settings-window.ini"
      store := AKSettingsWindowBounds(configPath)
      gui := AKAppSettingsBoundsGuiFake(store)
      view := gui._settingsGui
      try {
         Yunit.assert(!store.Load())
         gui.LiveBounds := {left: -810, top: 60, width: 800, height: 600}
         gui._onSettingsPositionChanged(0, 0, AKGui.WM_WINDOWPOSCHANGED, view.Hwnd + 1)
         Yunit.assert(!gui._settingsNormalBounds, "another window's notification cannot update the settings frame")
         gui._onSettingsPositionChanged(0, 0, AKGui.WM_WINDOWPOSCHANGED, view.Hwnd)
         gui.LiveBounds := 0
         Yunit.assert(!gui._onSettingsExit(), "saving on exit must not cancel reload")
         restored := AKSettingsWindowBounds(configPath).Load()
         Yunit.assert(restored.left = -810 && restored.width = 800 && !FileExist(configPath))
         gui.LiveBounds := {left: -1000, top: 80, width: 910, height: 630}
         gui._onSettingsPositionChanged(0, 0, AKGui.WM_WINDOWPOSCHANGED, view.Hwnd)
         gui.LiveBounds := 0
         Yunit.assert(gui._closeSettings(AKAppSettingsBoundsViewFake()) && !view.DestroyCalls, "an old native close event must not close the current window")
         gui._closeSettings(view)
         restored := AKSettingsWindowBounds(configPath).Load()
         Yunit.assert(restored.left = -1000 && restored.width = 910 && view.DestroyCalls = 1 && !gui._settingsGui)
         Yunit.assert(!AKSettingsWindowBounds(configPath "-another").Load(), "separate config profiles must not share bounds")
      } finally {
         if (FileExist(sidecarPath))
            FileDelete(sidecarPath)
      }
   }
}

class AKAppSettingsBoundsGuiFake extends AKGui {
   __New(store) {
      this._settingsBoundsStore := store
      this._settingsGui := AKAppSettingsBoundsViewFake()
      this._hotkeyRecorder := {StopRecording: (*) => 0}
      this.LiveBounds := 0
   }

   _readSettingsWindowBounds(windowHwnd) => this.LiveBounds
   _resumeHotkeysAfterRecording() => 0
   outputDebugLine(*) => 0
}

class AKAppSettingsBoundsViewFake {
   Hwnd := 1234
   DestroyCalls := 0

   Destroy() {
      this.DestroyCalls += 1
   }
}

class AKAppOwnershipRefreshFake extends AKApp {
   __New() {
      this.Config := Map("GENERAL", {ReloadAppHotkey: "^F23", SuspendAppHotkey: "^F22"}, "HOTKEYS", Map("F24", "OwnedAction()", "F21", "OtherAction()"))
      this.Config.DefineProp("GENERAL", {Value: this.Config["GENERAL"]})
      this.Config.DefineProp("HOTKEYS", {Value: this.Config["HOTKEYS"]})
      this._assignedHotkeys := Map("F24", true, "F21", true, "^F23", true, "^F22", true)
      this.Owned := true
      this.Bound := []
      this.Disabled := []
   }

   IsHotkeyOwnedByInputRouter(hotkeyText) => this.Owned && hotkeyText = "F24"
   _turnOffHotkey(hotkeyText) {
      this.Disabled.Push(hotkeyText)
      this._assignedHotkeys.Delete(hotkeyText)
   }
   BindHotkey(hotkeyText, callback, actionText, options:="On", exclusions:="") {
      this.Bound.Push([hotkeyText, actionText, options])
      this._assignedHotkeys[hotkeyText] := true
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

   BindHotkey(key, handler, action, options := "On", exclusions := "") {
      this.Hotkeys.Push({key: key, action: action})
   }
}

class AKAppHotkeyArgumentsFake extends AKAppStartupAppFake {
   Calls := []
   BindHotkey(key, handler, action, options := "On", exclusions := "") {
      super.BindHotkey(key, handler, action, options)
      return 0
   }
   _turnOffHotkey(*) => 0
   _getCurrentHotkeyLabel() => "Test hotkey"
   _getActionWindowContext() => "test context"
   NavigateSyntheticWorkspaceOverview(action, keyId:="") => this.Calls.Push([action, keyId])
   ToggleSyntheticWorkspaceOverview() => this.Calls.Push([])
   VariadicSample(values*) => this.Calls.Push(values)
   RequiredSample(value, optional*) => this.Calls.Push([value, optional])
   WindowUnderCursor := 0
   _getWindowUnderCursor() => this.WindowUnderCursor
   WindowSample(size := 1, hwnd := 0) => this.Calls.Push([size, hwnd])
   NestedSample(handler) => this.RunAction(handler)
}

; A plain function with a name that no action has. An action text with this name must not call it.
AKAppTestsNotAnAction(values*) {
   global AKAppTestsFunctionCalls
   AKAppTestsFunctionCalls += 1
}
; An action with a window parameter, and one that runs another action.
AddWindowSample(app) {
   app._actionRegistry["WindowSample"] := Map("action", "WindowSample", "params", [Map("name", "size", "type", "integer", "default", 1), ActionFormat.WindowParam()])
   app._actionRegistry["NestedSample"] := Map("action", "NestedSample", "params", [Map("name", "handler", "type", "action")])
   for name in ["WindowSample", "NestedSample"]
      app._registerAction(app, name, "test", "")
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

class AKAppBufferedStartupAppFake extends AKAppStartupAppFake {
   outputDebugLine(level, text, meta := 0) {
      super.outputDebugLine(level, text, meta)
      AKBase._bufferLogMessage(text, level, meta)
   }
}

class AKAppStartupTraceAppFake extends AKAppStartupAppFake {
   __New() {
      super.__New()
      this.TraceLines := []
      this.FailTraceWrite := false
   }

   _appendStartupTrace(text) {
      if (this.FailTraceWrite)
         throw Error("Test stdout write failure")
      this.TraceLines.Push(text)
   }
}

class AKAppWorkspaceTraceAppFake extends AKAppWorkspaceSettingsAppFake {
   __New() {
      super.__New()
      this.TraceLines := []
   }

   _appendStartupTrace(text) {
      this.TraceLines.Push(text)
   }
}

class AKAppThrowingGuiTraceAppFake extends AKAppWorkspaceSettingsAppFake {
   _writeStartupTrace(*) {
      throw Error("Test trace failure")
   }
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
      this.OverviewBusy := false
      this.OverviewFailure := ""
      this._pluginsReadyNotified := true
      this.ToggleSucceeds := true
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

   TogglePlugin(pluginId, enabled) {
      if (!this.ToggleSucceeds)
         return jsongo.Stringify(Map("ok", false, "error", "Test save failure"))
      this.Config.GENERAL.DisabledPlugins := enabled ? "" : pluginId
      return jsongo.Stringify(Map("ok", true))
   }
}

class AKAppWorkspaceSettingsGuiFake extends AKGui {
   __New(app) {
      this.App := app
      this.Activations := 0
   }

   IsDarkTheme() {
      return false
   }

   _activateSettingsWindow() {
      this.Activations += 1
   }
}

class AKAppWorkspaceWebViewFake {
   __New() {
      this.Script := ""
      this.ScriptCalls := 0
   }

   ExecuteScriptAsync(script) {
      this.Script := script
      this.ScriptCalls += 1
   }
}

class AKAppDeferredWorkspaceAppFake extends AKAppWorkspaceSettingsAppFake {
   ActionHook := 0
   FailAction := false

   RunSyntheticWorkspaceSettingsAction(command) {
      if (IsObject(this.ActionHook))
         this.ActionHook.Call()
      if (this.FailAction)
         throw Error("Test private failure")
      return super.RunSyntheticWorkspaceSettingsAction(command)
   }
}

class AKAppWorkspaceActionGuiFake extends AKAppWorkspaceSettingsGuiFake {
   __New(app) {
      super.__New(app)
      this._settingsGui := AKAppWorkspaceWebViewFake()
      this.Schedules := 0
      this.Replies := []
      this.FailSchedule := false
      this.NestedAccepted := false
   }

   _scheduleWorkspaceSettingsAction() {
      if (this.FailSchedule)
         throw Error("Test timer scheduling failure")
      this.Schedules += 1
   }

   _postWorkspaceSettingsActionResult(view, requestId, result) {
      this.Replies.Push(Map("view", view, "requestId", requestId, "result", result))
   }

   outputDebugLine(level, text, meta:=0) {
      this.App.outputDebugLine(level, text, meta)
   }

   CloseDuringWorkspaceAction() {
      this._runPendingWorkspaceSettingsAction()
      this._cancelPendingWorkspaceSettingsAction()
      this._settingsGui := AKAppWorkspaceWebViewFake()
      this.NestedAccepted := jsongo.Parse(this._queueSyntheticWorkspaceSettingsAction(this._settingsGui, "overview", "nested"))["ok"]
   }
}

class AKAppWorkspaceMessageCoreFake {
   Message := ""

   PostWebMessageAsJson(message) {
      this.Message := message
   }
}

class LateSettingsPlugin extends AKPlugin {
   __DescribePlugin() {
      return Map("plugin", Map("id", "LateSettingsPlugin"), "page", Map("description", "Late settings"), "config", [], "actions", [])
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
      return Map("running", this.App.RuntimeRunning, "switchingEnabled", this.App.RuntimeSwitchingEnabled, "failed", this.App.RuntimeFailed, "overviewBusy", this.App.OverviewBusy)
   }

   ShowSyntheticWorkspaceOverview() {
      this.App.ActionCalls.Push("overview")
      if (this.App.OverviewFailure = "busy")
         this.App.OverviewBusy := true
      else if (this.App.OverviewFailure = "stopped") {
         this.App.RuntimeSwitchingEnabled := false
         this.App.RuntimeFailed := true
      }
      if (this.App.OverviewFailure != "")
         throw Error("Test error with C:\private\state.json")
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

class WebViewCtrl {
}

class Notify {
   static Show(*) {
      throw Error("Startup tests must not create notifications")
   }

   static Destroy(*) {
      throw Error("Startup tests must not use native notifications")
   }
}

class AKAppKeyLayoutAppFake extends AKApp {
   __New() {
      this.Config := Map("GENERAL", {DebugLevel: AKApp.LOG_DEBUG}, "HOTKEYS", Map())
      this.Logs := []
   }
   outputDebugLine(level, text, meta := 0) => this.Logs.Push({level: level, text: text, meta: meta})
   TranslatedTarget(*) => 0
}

class AKAppKeyLayoutFake {
   Active := true
   Released := []
   neverActive := (*) => false
   IsKeyLayoutActive() => this.Active
   NativeVariants(hotkeyText) => hotkeyText = "F21" ? [Map("name", "F22", "condition", this.neverActive), Map("name", "F23", "condition", 0)] : 0
   ReleaseVariants(variants) {
      for variant in variants
         this.Released.Push(variant)
   }
   OnTranslatedHotkey(variant) {
   }
   LogicalHotkey(hotkeyText) => hotkeyText = "F22" ? "F21" : hotkeyText
}