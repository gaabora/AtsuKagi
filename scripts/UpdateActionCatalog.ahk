; Writes ACTION_CATALOG.md. Run it after a change of a plugin description:
; AutoHotkey64.exe /ErrorStdOut scripts\UpdateActionCatalog.ahk
#Requires AutoHotkey v2.0
#NoTrayIcon
#Include ActionCatalog.ahk

OnError(PrintError)
AtomicFile.WriteText(A_ScriptDir "\..\ACTION_CATALOG.md", ActionCatalog.Build(), "UTF-8-RAW")
ExitApp(0)

PrintError(thrown, *) {
  FileAppend(thrown.Message "`n" thrown.File ":" thrown.Line "`n", "*")
  ExitApp(1)
}
