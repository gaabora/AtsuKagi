#Requires AutoHotKey v2.0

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
   "ActionFormatTests.ahk",
   "HotkeyExclusionsTests.ahk",
   "ActionCatalogTests.ahk",
   "WebViewHostTests.ahk",
   "WindowInfoTests.ahk"
]

quote := Chr(34)
ahkRuntime := A_AhkPath

for testFile in testFiles {
   testPath := A_ScriptDir "\" testFile
   Run(quote ahkRuntime quote " " quote testPath quote)
}
