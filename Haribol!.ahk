#SingleInstance force
SetWorkingDir(A_ScriptDir)
ListLines(false)
SetWinDelay(-1)
SetControlDelay(-1)

; <+>+Backspace::MsgBox('Left and Right Shift')
; >+Backspace::MsgBox('Right Shift Only')

#Include lib/helpers.ahk
#Include lib/jsongo.ahk
#Include lib/Notify.ahk
#Include lib/IniFile.ahk
#Include lib/WebViewToo-main/Lib/WebViewToo.ahk
; #Include lib/ShinsOverlayClass.ahk
#Include includes/WindowsConstants.ahk
#Include includes/HotkeyRecorder.ahk
#Include includes/defaultConfig.ahk
#Include includes/AKBase.ahk
#Include includes/AKGui.ahk
#Include includes/AKApp.ahk
#Include includes/AKPlugin.ahk

APP := AKApp()
APP.Debug(APP.Config.GENERAL.DebugLevel)

#Include includes/GeneralHandlers.ahk
APP.AddPlugin('GeneralHandlers')

#Include dynamicPlugins.ahk


APP.BindAllHotkeys()

launchSuspendRequested := GetKeyState("Ctrl", "P")

if (launchSuspendRequested) {
  APP.ToolTip("Safe launch mode: Ctrl was held, hotkeys are suspended. Open Settings to fix mappings", 20, 20, 6000)
  if (!A_IsSuspended)
    APP.ToggleAppSuspend()
} else {
  APP.ToolTip("Tip: Hold Ctrl while launching to start with hotkeys suspended", 20, 20, 4000)
}



if (APP.Config.GENERAL.WelcomeMessage) {
  APP.ShowInfo(APP.Config.GENERAL.WelcomeMessage)

}

; APP.SoundPlay(APP.Config.GENERAL.StartupSound)

; Resources for compiled builds (needed by settings WebView in .exe mode)
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\ui\overview.html, plugins\SyntheticWorkspaces\ui\overview.html
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\ui\overview.css, plugins\SyntheticWorkspaces\ui\overview.css
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\ui\overview.js, plugins\SyntheticWorkspaces\ui\overview.js
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\ui-v2\overview.html, plugins\SyntheticWorkspaces\ui-v2\overview.html
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\ui-v2\overview.css, plugins\SyntheticWorkspaces\ui-v2\overview.css
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\ui-v2\overview.js, plugins\SyntheticWorkspaces\ui-v2\overview.js
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\panel-ui\panel.html, plugins\SyntheticWorkspaces\panel-ui\panel.html
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\panel-ui\panel.css, plugins\SyntheticWorkspaces\panel-ui\panel.css
;@Ahk2Exe-AddResource plugins\SyntheticWorkspaces\panel-ui\panel.js, plugins\SyntheticWorkspaces\panel-ui\panel.js
;@Ahk2Exe-AddResource lib\WebViewToo-main\Lib\32bit\WebView2Loader.dll, 32bit\WebView2Loader.dll
;@Ahk2Exe-AddResource lib\WebViewToo-main\Lib\64bit\WebView2Loader.dll, 64bit\WebView2Loader.dll
;@Ahk2Exe-AddResource includes\ui\classes\AhkHostBridge.js, includes\ui\classes\AhkHostBridge.js
;@Ahk2Exe-AddResource includes\ui\classes\AutomationsController.js, includes\ui\classes\AutomationsController.js
;@Ahk2Exe-AddResource includes\ui\classes\SyntheticWorkspacesController.js, includes\ui\classes\SyntheticWorkspacesController.js
;@Ahk2Exe-AddResource includes\ui\app.js, includes\ui\app.js
;@Ahk2Exe-AddResource includes\ui\classes\ColorPickerController.js, includes\ui\classes\ColorPickerController.js
;@Ahk2Exe-AddResource includes\ui\classes\HotkeyRecorderController.js, includes\ui\classes\HotkeyRecorderController.js
;@Ahk2Exe-AddResource includes\ui\classes\hotkeyUtils.js, includes\ui\classes\hotkeyUtils.js
;@Ahk2Exe-AddResource includes\ui\vendor\lch-color-wheel.js, includes\ui\vendor\lch-color-wheel.js
;@Ahk2Exe-AddResource includes\ui\classes\LogsController.js, includes\ui\classes\LogsController.js
;@Ahk2Exe-AddResource includes\ui\settings.css, includes\ui\settings.css
;@Ahk2Exe-AddResource includes\ui\settings.html, includes\ui\settings.html
;@Ahk2Exe-AddResource includes\ui\classes\SettingsForm.js, includes\ui\classes\SettingsForm.js
;@Ahk2Exe-AddResource includes\ui\classes\SettingsFormActionsRenderer.js, includes\ui\classes\SettingsFormActionsRenderer.js
;@Ahk2Exe-AddResource includes\ui\classes\SettingsFormPluginPagesRenderer.js, includes\ui\classes\SettingsFormPluginPagesRenderer.js
;@Ahk2Exe-AddResource includes\ui\classes\SettingsFormRenderer.js, includes\ui\classes\SettingsFormRenderer.js
;@Ahk2Exe-AddResource includes\ui\classes\SettingsUi.js, includes\ui\classes\SettingsUi.js
;@Ahk2Exe-AddResource includes\ui\classes\SettingsSearchController.js, includes\ui\classes\SettingsSearchController.js
;@Ahk2Exe-AddResource includes\ui\classes\SettingsFormSerializer.js, includes\ui\classes\SettingsFormSerializer.js
;@Ahk2Exe-AddResource includes\ui\Pages\SettingsPage.js, includes\ui\Pages\SettingsPage.js
;@Ahk2Exe-AddResource includes\ui\vendor\windows-ui.min.css, includes\ui\vendor\windows-ui.min.css
;@Ahk2Exe-AddResource includes\ui\vendor\windows-ui.min.js, includes\ui\vendor\windows-ui.min.js
;@Ahk2Exe-AddResource includes\ui\vendor\winui-icons.min.css, includes\ui\vendor\winui-icons.min.css
;@Ahk2Exe-AddResource includes\ui\vendor\winui-icons.slim.css, includes\ui\vendor\winui-icons.slim.css
; New settings UI ([GENERAL] SettingsUi=svelte). ui\dist is not in Git: the "Haribol: Build (EXE)" task runs "bun run build" in ui\ first.
;@Ahk2Exe-AddResource ui\dist\index.html, ui\dist\index.html
;@Ahk2Exe-AddResource ui\dist\assets\settings.js, ui\dist\assets\settings.js
;@Ahk2Exe-AddResource ui\dist\assets\settings.css, ui\dist\assets\settings.css
;@Ahk2Exe-AddResource plugins\Workspaces\ui\dist\index.html, plugins\Workspaces\ui\dist\index.html
;@Ahk2Exe-AddResource plugins\Workspaces\ui\dist\overview.js, plugins\Workspaces\ui\dist\overview.js
;@Ahk2Exe-AddResource plugins\Workspaces\ui\dist\overview.css, plugins\Workspaces\ui\dist\overview.css
;@Ahk2Exe-AddResource plugins\ControlSurface\ui\dist\index.html, plugins\ControlSurface\ui\dist\index.html
;@Ahk2Exe-AddResource plugins\ControlSurface\ui\dist\surface.js, plugins\ControlSurface\ui\dist\surface.js
;@Ahk2Exe-AddResource plugins\ControlSurface\ui\dist\surface.css, plugins\ControlSurface\ui\dist\surface.css
