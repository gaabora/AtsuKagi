#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\includes\ThemeFiles.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(ThemeFilesTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(ThemeFilesTests)

; Writes only to a folder of its own in the temp folder of the app and deletes it.
class ThemeFilesTests {
   Begin() {
      this.directory := A_Temp "\Haribol\tests\themes-" DllCall("GetCurrentProcessId") "-" A_TickCount
      DirCreate(this.directory)
      this.files := ThemeFiles(this.directory)
   }

   End() {
      DirDelete(this.directory, true)
   }

   ThemesAreIniFiles() {
      text := "[Theme]`nBase=dark`n`n[Colors]`naccent=#112233`n"
      Yunit.assert(this.files.List().Length = 0)
      this.files.Save("Моя тема", text)
      Yunit.assert(FileRead(this.directory "\themes\Моя тема.ini", "UTF-8") == text)
      list := this.files.List()
      Yunit.assert(list.Length = 1 && list[1]["name"] == "Моя тема" && list[1]["text"] == text)
      this.files.Delete("Моя тема")
      Yunit.assert(this.files.List().Length = 0)
   }

   ColorsInUseAreInThemeIni() {
      Yunit.assert(this.files.ActiveText() = "")
      this.files.SaveActive("[Theme]`nBase=light`n")
      Yunit.assert(this.files.ActiveText() == "[Theme]`nBase=light`n")
   }

   WrongNamesAreRefused() {
      for name in ["", "..\outside", "a/b", " a", "a.", ".a", "con", "LPT1.x"] {
         refused := false
         try this.files.Save(name, "x")
         catch ValueError
            refused := true
         Yunit.assert(refused, name)
      }
      Yunit.assert(!DirExist(this.directory "\themes"))
   }
}
