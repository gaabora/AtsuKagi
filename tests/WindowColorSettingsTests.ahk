#Requires AutoHotKey v2.0
#NoTrayIcon
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\lib\jsongo.ahk
#Include ..\includes\WindowColorSettings.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(WindowColorSettingsTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(WindowColorSettingsTests)

; The row of a program in the reply of ListJson, or 0.
ColorRow(settings, program) {
   for row in jsongo.Parse(settings.ListJson())["programs"] {
      if (row["program"] = program)
         return row
   }
   return 0
}

; The open windows of a test: a hidden window of this script, never shown.
class ColorWindowsFake {
   __New(items) => this.items := items
   OpenWindows() => this.items
}

; WindowColors with a Pick that only records, so no picture window opens. The color that Pick gives is 0x0A0B0C.
class ColorsFake {
   picked := 0
   lastSet := ""
   Saved() => Map("Saved.exe", {Color: 0x112233, Source: "picked"})
   Of(windowHwnd) => 0x445566
   SetProgram(program, color, source) => this.lastSet := program "=" (color = "auto" ? "auto" : Format("{:06X}", color)) " " source
   Pick(windowHwnd, onPick) => (this.picked := windowHwnd, onPick(0x0A0B0C))
}

; Uses a window-colors.ini of its own in the temp folder, never the one of the app, and deletes it. Nothing is shown and no input is sent.
class WindowColorSettingsTests {
   Begin() {
      this.oldPath := WindowColors.FilePath
      this.path := A_Temp "\Haribol\tests\window-colors-" DllCall("GetCurrentProcessId") "-" A_TickCount ".ini"
      DirCreate(A_Temp "\Haribol\tests")
      FileAppend("saved.exe=112233 picked`nother.exe=ABCDEF`n", this.path, "UTF-8")
      WindowColors.FilePath := this.path
      WindowColors._rules := 0
      this.window := Gui()
      this.program := StrLower(WinGetProcessName(this.window.Hwnd))
      this.settings := WindowColorSettings(ColorWindowsFake([{program: StrUpper(this.program), title: "Test window", hwnd: this.window.Hwnd}]))
      this.heard := []
      this.listener := (windowHwnd) => this.heard.Push(windowHwnd)
      WindowColors.Listeners.Push(this.listener)
   }

   End() {
      for idx, listener in WindowColors.Listeners {
         if (listener = this.listener) {
            WindowColors.Listeners.RemoveAt(idx)
            break
         }
      }
      this.window.Destroy()
      WindowColors.FilePath := this.oldPath
      WindowColors._rules := 0
      try FileDelete(this.path)
   }

   ListHasSavedProgramsAndOpenWindows() {
      reply := jsongo.Parse(this.settings.ListJson())
      Yunit.assert(reply["ok"] && reply["programs"].Length = 3, "rows: " reply["programs"].Length)
      saved := ColorRow(this.settings, "saved.exe")
      Yunit.assert(saved["color"] == "#112233" && saved["source"] == "picked" && !saved["hasWindow"] && !saved["canPick"] && saved["icon"] == "")
      Yunit.assert(ColorRow(this.settings, "other.exe")["source"] == "own")
      open := ColorRow(this.settings, this.program)
      Yunit.assert(open["source"] == "auto" && open["hasWindow"] && open["canPick"] && open["title"] == "Test window")
      Yunit.assert(RegExMatch(open["color"], "^#[0-9A-F]{6}$"), "auto color: " open["color"])
      Yunit.assert(InStr(open["icon"], "data:image/png;base64,") = 1, "icon: " SubStr(open["icon"], 1, 40))
   }

   SetSavesThroughWindowColorsAndTellsTheListeners() {
      reply := jsongo.Parse(this.settings.SetJson(StrUpper(this.program), "#3a7bd5"))
      Yunit.assert(reply["ok"], reply.Get("error", ""))
      Yunit.assert(InStr(FileRead(this.path, "UTF-8"), this.program "=3A7BD5`n"), FileRead(this.path, "UTF-8"))
      Yunit.assert(this.heard.Length = 1 && this.heard[1] = 0, "listener calls: " this.heard.Length)
      row := ColorRow(this.settings, this.program)
      Yunit.assert(row["color"] == "#3A7BD5" && row["source"] == "own")
      Yunit.assert(jsongo.Parse(this.settings.SetJson(this.program, "auto"))["ok"])
      Yunit.assert(!InStr(FileRead(this.path, "UTF-8"), this.program "="))
      Yunit.assert(ColorRow(this.settings, this.program)["source"] == "auto" && this.heard.Length = 2)
   }

   ProgramWithoutWindowGetsAColor() {
      Yunit.assert(jsongo.Parse(this.settings.SetJson("New.exe", "0x010203"))["ok"])
      Yunit.assert(InStr(FileRead(this.path, "UTF-8"), "new.exe=010203`n"))
      row := ColorRow(this.settings, "new.exe")
      Yunit.assert(row["color"] == "#010203" && row["source"] == "own" && !row["hasWindow"])
      Yunit.assert(jsongo.Parse(this.settings.SetJson("saved.exe", "auto"))["ok"] && !ColorRow(this.settings, "saved.exe"))
   }

   WrongNamesAndColorsAreRefused() {
      before := FileRead(this.path, "UTF-8")
      for program in ["", "a=b", "c:\x.exe", "a/b.exe", "a`nb"] {
         reply := jsongo.Parse(this.settings.SetJson(program, "#112233"))
         Yunit.assert(!reply["ok"] && InStr(reply["error"], "Cannot use the program name"), program)
      }
      for color in ["", "red", "#12345", "#1234567", "0xGG0000"] {
         reply := jsongo.Parse(this.settings.SetJson(this.program, color))
         Yunit.assert(!reply["ok"] && InStr(reply["error"], "Cannot use the color"), color)
      }
      Yunit.assert(FileRead(this.path, "UTF-8") == before && this.heard.Length = 0)
   }

   PickOpensThePictureOfAWindowAndSavesPicked() {
      colors := ColorsFake()
      settings := WindowColorSettings(ColorWindowsFake([{program: "Code.exe", title: "Editor", hwnd: this.window.Hwnd}]), colors)
      Yunit.assert(jsongo.Parse(settings.PickJson("code.exe"))["ok"] && colors.picked = this.window.Hwnd)
      Yunit.assert(colors.lastSet == "code.exe=0A0B0C picked", colors.lastSet)
      reply := jsongo.Parse(settings.PickJson("saved.exe"))
      Yunit.assert(!reply["ok"] && reply["error"] == "No window of saved.exe is open.", reply.Get("error", ""))
   }

   SavedColorsComeFromWindowColors() {
      settings := WindowColorSettings(ColorWindowsFake([{program: "Code.exe", title: "Editor", hwnd: this.window.Hwnd}]), ColorsFake())
      rows := jsongo.Parse(settings.ListJson())["programs"]
      Yunit.assert(rows.Length = 2 && rows[1]["program"] == "code.exe" && rows[1]["color"] == "#445566" && rows[2]["program"] == "saved.exe" && rows[2]["color"] == "#112233" && rows[2]["source"] == "picked")
   }
}
