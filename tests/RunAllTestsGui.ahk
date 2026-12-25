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
