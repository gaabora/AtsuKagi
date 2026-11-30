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

; Block GUI dependencies. The tests use the fake app constructor and notifications.
class AKGui {
   __New(*) {
      throw Error("Startup tests must not create an app GUI")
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
