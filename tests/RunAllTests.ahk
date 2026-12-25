#Requires AutoHotKey v2.0
#NoTrayIcon

testFiles := [
   "CliWarningsTests.ahk",
   "IniFileTests.ahk",
   "AKAppTests.ahk",
   "GeneralHandlersTests.ahk",
   "RDPWindowHandlerTests.ahk",
   "ShellMessageHookTests.ahk",
   "SwapButtonsHandlerTests.ahk",
   "TextLocaleManagerTests.ahk",
   "SyntheticWorkspacesModelTests.ahk",
   "SyntheticWorkspacesDiagnosticsTests.ahk",
   "SyntheticWorkspacesThumbnailTests.ahk",
   "SyntheticWorkspacesThumbnailWorkerTests.ahk",
   "SyntheticWorkspacesFileLogTests.ahk",
   "SyntheticWorkspacesPluginTests.ahk",
   "SyntheticWorkspacesRuntimeTests.ahk",
   "SyntheticWorkspacesEventTests.ahk",
   "SyntheticWorkspacesSwitchTests.ahk",
   "SyntheticWorkspacesGeometryTests.ahk",
   "SyntheticWorkspacesGeometryRuntimeTests.ahk",
   "SyntheticWorkspacesPlacementTests.ahk",
   "SyntheticWorkspacesWindowsContractTests.ahk",
   "SyntheticWorkspacesInputTests.ahk",
   "InputRouterTests.ahk",
   "SyntheticWorkspacesInputBackendTests.ahk",
   "SyntheticWorkspacesFastTapTests.ahk",
   "SyntheticWorkspacesInputIntegrationTests.ahk",
   "SyntheticWorkspacesIdentityTests.ahk",
   "SyntheticWorkspacesStateSchemaTests.ahk",
   "SyntheticWorkspacesStateStoreTests.ahk",
   "SyntheticWorkspacesPersistenceTests.ahk",
   "SyntheticWorkspacesSettingsTests.ahk",
   "SyntheticWorkspacesOverviewTests.ahk",
   "SyntheticWorkspacesOverviewHostTests.ahk",
   "SyntheticWorkspacesOverviewInputTests.ahk",
   "TextToSpeechTests.ahk",
   "AutomationsTests.ahk",
   "ControlSurfaceTests.ahk",
   "DeviceInputProfileTests.ahk",
   "DeviceInputRoutingTests.ahk",
   "DeviceInputBackendTests.ahk",
   "TouchGesturesSimulatorTests.ahk",
   "VirtualDesktopManagerTests.ahk",
   "WindowManagerTests.ahk",
   "WindowResizeDialogTests.ahk",
   "WindowStashTests.ahk",
   "WinDragTests.ahk",
   "TrayIconActionsTests.ahk",
   "ClipboardTests.ahk",
   "ThemeFilesTests.ahk",
   "WindowColorSettingsTests.ahk",
   "ActionFormatTests.ahk",
   "HotkeyExclusionsTests.ahk",
   "ActionCatalogTests.ahk",
   "WebViewHostTests.ahk",
   "WindowInfoTests.ahk"
]

quote := Chr(34)
ahkRuntime := A_AhkPath
shell := ComObject("WScript.Shell")
failedSuites := 0
outputToStdout := !(A_Args.Length && A_Args[1] = "--debug-output") && HasStdout()

for testFile in testFiles {
   testPath := A_ScriptDir "\" testFile
   WriteOutput("`n== " testFile " ==`n")

   runtimeCommand := quote ahkRuntime quote " /ErrorStdOut /include " quote A_ScriptDir "\CliWarnings.ahk" quote
   validation := shell.Exec(runtimeCommand " /Validate " quote testPath quote " --cli")
   validationOutput := validation.StdOut.ReadAll()
   validationErrors := validation.StdErr.ReadAll()
   if (validation.ExitCode != 0 || validationOutput != "" || validationErrors != "") {
      WriteOutput(validationOutput validationErrors)
      failedSuites += 1
      WriteOutput("SUITE FAIL: " testFile " (load check)`n")
      continue
   }

   command := runtimeCommand " " quote testPath quote " --cli"
   exec := shell.Exec(command)
   output := exec.StdOut.ReadAll()
   errorOutput := exec.StdErr.ReadAll()

   if (output != "")
      WriteOutput(output)
   if (errorOutput != "")
      WriteOutput(errorOutput)

   if (exec.ExitCode != 0 || InStr(output, "FAIL:") || InStr(output, "==>") || !InStr(output, "PASS:") || errorOutput != "") {
      failedSuites += 1
      WriteOutput("SUITE FAIL: " testFile "`n")
   } else {
      WriteOutput("SUITE PASS: " testFile "`n")
   }
}

if (failedSuites) {
   WriteOutput("`nFAILED SUITES: " failedSuites "`n")
   ExitApp(1)
}

WriteOutput("`nALL TEST SUITES PASSED`n")
ExitApp(0)

HasStdout() {
   return DllCall("GetFileType", "Ptr", DllCall("GetStdHandle", "Int", -11, "Ptr"), "UInt") != 0
}

WriteOutput(text) {
   global outputToStdout
   if (outputToStdout) {
      FileAppend(text, "*")
      return
   }
   OutputDebug(RTrim(text, "`r`n") "`n")
}
