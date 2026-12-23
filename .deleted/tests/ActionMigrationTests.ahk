#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\IniFile.ahk
#Include ..\includes\TrayIconActions.ahk
#Include ..\includes\ActionMigration.ahk


if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(ActionMigrationTests)
else
   Yunit.Use(YunitWindow).Test(ActionMigrationTests)


; TrayIconActions reads this name.
class AKApp {
   static LOG_ERROR := 0
}

; Works only on files in its own temporary folder.
class ActionMigrationTests {
   Begin() {
      this.folder := A_Temp "\HaribolActionMigration-" DllCall("GetCurrentProcessId") "-" A_TickCount
      DirCreate(this.folder)
      this.logs := []
      this.log := (isError, message) => this.logs.Push({isError: isError, message: message})
   }

   End() {
      DirDelete(this.folder, true)
   }

   T01_OldNamesGetTheCursorWindow() {
      for oldText, newText in Map(
         "MinimizeHoveredWindow", "MinimizeWindow(window=cursor)",
         "MinimizeHoveredWindow()", "MinimizeWindow(window=cursor)",
         "ToggleHoveredWindowOnTop(0xFF0000)", "ToggleWindowOnTop(0xFF0000, window=cursor)",
         "GoWithHoveredWindowToDesktop(2)", "GoWithWindowToDesktop(2, window=cursor)",
         "IfThenElse(IsMouseOverWindowTitlebar, MinimizeHoveredWindow, EnterWindowResizingMode)", "IfThenElse(IsMouseOverWindowTitlebar, MinimizeWindow(window=cursor), EnterWindowResizingMode)",
         "SkipIfBlocklisted(NoMove, IfThenElse(A, B, CloseHoveredWindow))", "SkipIfBlocklisted(NoMove, IfThenElse(A, B, CloseWindow(window=cursor)))",
         "EnterGestureMode(4, 4, ShowHoveredWindowInfo)", "EnterGestureMode(4, 4, ShowWindowInfo(window=cursor))",
         "EnterGestureMode(runIfNoMove=ShowHoveredWindowInfo)", "EnterGestureMode(runIfNoMove=ShowWindowInfo(window=cursor))"
      ) {
         Yunit.Assert(ActionMigration.ConvertText(oldText) == newText, oldText)
         Yunit.Assert(ActionMigration.ConvertText(newText) == newText, "second run: " newText)
      }
   }

   T02_OtherTextStaysTheSame() {
      for text in ["MinimizeWindow", "UnstashHoveredWindow", 'Run("MinimizeHoveredWindow")', "SkipIfBlocklisted(MinimizeHoveredWindow, A)", "MinimizeHoveredWindow(5)", "IfThenElse( A ,B,  C )", "RemapKeyTo(.)", ""]
         Yunit.Assert(ActionMigration.ConvertText(text) == text, text)
   }

   T03_ConfigIsConvertedOnceWithABackup() {
      path := this.folder "\config.ini"
      original := "[GENERAL]`r`nTrayMiddleClick=CloseHoveredWindow`r`nWelcomeMessage=CloseHoveredWindow`r`n[HOTKEYS]`r`n#!i=ShowHoveredWindowInfo`r`n#F1=GoToDesktop(1)`r`n"
      FileAppend(original, path, "UTF-8-RAW")
      ActionMigration.Run(IniFile(path), path, this.log)
      converted := IniFile(path)
      Yunit.Assert(converted.HOTKEYS["#!i"] = "ShowWindowInfo(window=cursor)" && converted.HOTKEYS["#F1"] = "GoToDesktop(1)")
      Yunit.Assert(converted.GENERAL["TrayMiddleClick"] = "CloseWindow(window=cursor)" && converted.GENERAL["WelcomeMessage"] = "CloseHoveredWindow")
      Yunit.Assert(this._backups("config.ini").Length = 1 && FileRead(this._backups("config.ini")[1], "UTF-8") == original)
      savedText := FileRead(path, "UTF-8")
      ActionMigration.Run(IniFile(path), path, this.log)
      Yunit.Assert(FileRead(path, "UTF-8") == savedText && this._backups("config.ini").Length = 1 && this.logs.Length = 1, "the second start changes nothing")
   }

   T04_AutomationFileKeepsEverythingElse() {
      path := this.folder "\automations.json"
      original := '{`n  "schemaVersion": 1,`n  "automations": [`n    {"id": "a", "enabled": true, "action": "MinimizeHoveredWindow()", "options": {"catchUp": false}},`n    {"id": "b", "enabled": false, "action": "PreventSleep()"}`n  ]`n}`n'
      FileAppend(original, path, "UTF-8-RAW")
      Yunit.Assert(ActionMigration.MigrateFile(path, ObjBindMethod(ActionMigration, "ConvertAutomations"), this.log))
      Yunit.Assert(FileRead(path, "UTF-8") == StrReplace(original, "MinimizeHoveredWindow()", "MinimizeWindow(window=cursor)"))
      Yunit.Assert(this._backups("automations.json").Length = 1 && FileRead(this._backups("automations.json")[1], "UTF-8") == original)
      Yunit.Assert(!ActionMigration.MigrateFile(path, ObjBindMethod(ActionMigration, "ConvertAutomations"), this.log))
   }

   T05_DeviceAssignmentsOfBothFormsAreConverted() {
      source := '{"schemaVersion": 2, "devices": {"P": {"target": {"path": "p"}, "bindings": {"A.press": {"name": "CloseHoveredWindow", "params": []}, "B.press": "MinimizeHoveredWindow", "C.press": {"name": "GoToPrevDesktop", "params": []}, "D.press": {"name": "ToggleHoveredWindowOnTop", "params": []}}}}}'
      bindings := jsongo.Parse(ActionMigration.ConvertDeviceBindings(source))["devices"]["P"]["bindings"]
      Yunit.Assert(bindings["A.press"]["name"] = "CloseWindow" && bindings["A.press"]["params"].Length = 1 && bindings["A.press"]["params"][1] = "cursor")
      Yunit.Assert(bindings["B.press"] = "MinimizeWindow(window=cursor)" && bindings["C.press"]["name"] = "GoToPrevDesktop")
      Yunit.Assert(bindings["D.press"]["params"].Length = 2 && bindings["D.press"]["params"][1] = -1 && bindings["D.press"]["params"][2] = "cursor")
      unchanged := '{"schemaVersion": 1, "target": {}, "bindings": {"A.press": "GoToPrevDesktop"}}'
      Yunit.Assert(ActionMigration.ConvertDeviceBindings(unchanged) == unchanged)
   }

   T06_ABrokenFileStaysAndIsLogged() {
      configPath := this.folder "\config.ini"
      FileAppend("[HOTKEYS]`r`n#F1=GoToDesktop(1)`r`n", configPath, "UTF-8-RAW")
      path := this.folder "\automations.json"
      FileAppend('{"automations": [{"action": "MinimizeHoveredWindow()"', path, "UTF-8-RAW")
      ActionMigration.Run(IniFile(configPath), configPath, this.log)
      Yunit.Assert(FileRead(path, "UTF-8") = '{"automations": [{"action": "MinimizeHoveredWindow()"')
      Yunit.Assert(this.logs.Length = 1 && this.logs[1].isError && InStr(this.logs[1].message, "automations.json"))
   }

   _backups(fileName := "") {
      files := []
      Loop Files this.folder "\settings-backups\" fileName ".*"
         files.Push(A_LoopFileFullPath)
      return files
   }
}
