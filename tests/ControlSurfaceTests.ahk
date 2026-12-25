#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\plugins\ControlSurface\ControlSurfaceFiles.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(ControlSurfaceTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(ControlSurfaceTests)

; The tests read and write only their own folder in the temp folder. They create no window.
class ControlSurfaceTests {
   Begin() {
      this.Folder := A_Temp "\haribol-control-surface-tests-" A_TickCount
      DirCreate(this.Folder "\Zones\GoZones")
      FileAppend("@Surface { Version=2 }", this.Folder "\Device.txt", "UTF-8")
      FileAppend("@Zone { Version=2 Role=Home }", this.Folder "\Zones\Home.zon", "UTF-8")
      FileAppend("@Zone { Version=2 }", this.Folder "\Zones\GoZones\Volume.zon", "UTF-8")
      FileAppend("not a zone", this.Folder "\Zones\readme.txt", "UTF-8")
   }

   End() {
      try DirDelete(this.Folder, true)
   }

   EmptyPathsGiveTheBuiltInTexts() {
      files := ControlSurfaceFiles.Read("", "")
      Yunit.Assert(files["surface"] = "" && files["zones"].Length = 0 && files["errors"].Length = 0)
   }

   OneZoneFileHasItsFileNameAsZoneName() {
      files := ControlSurfaceFiles.Read(this.Folder "\Device.txt", this.Folder "\Zones\Home.zon")
      Yunit.Assert(files["errors"].Length = 0, "no errors")
      Yunit.Assert(InStr(files["surface"], "@Surface") = 1, "surface text")
      Yunit.Assert(files["zones"].Length = 1 && files["zones"][1]["name"] = "Home" && InStr(files["zones"][1]["text"], "Role=Home"), "zone")
   }

   AZoneFolderGivesAllZonFilesOfItsFolders() {
      files := ControlSurfaceFiles.Read("", this.Folder "\Zones")
      names := ""
      for zone in files["zones"]
         names .= zone["name"] ","
      Yunit.Assert(files["zones"].Length = 2 && InStr(names, "Home,") && InStr(names, "Volume,"), names)
   }

   AMissingFileIsReportedWithItsPath() {
      files := ControlSurfaceFiles.Read(this.Folder "\none.txt", this.Folder "\none.zon")
      Yunit.Assert(files["surface"] = "" && files["zones"].Length = 0, "no text")
      Yunit.Assert(files["errors"].Length = 2 && InStr(files["errors"][1], "none.txt") && InStr(files["errors"][2], "none.zon"), "two errors")
   }

   AFolderWithoutZonFilesIsReported() {
      DirCreate(this.Folder "\Empty")
      files := ControlSurfaceFiles.Read("", this.Folder "\Empty")
      Yunit.Assert(files["errors"].Length = 1 && InStr(files["errors"][1], "no .zon file"))
   }
}
