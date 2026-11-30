#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk


if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(AKAppTests)
else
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
}
