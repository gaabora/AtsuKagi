#Requires AutoHotkey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(CliWarningsTests)
else
   Yunit.Use(YunitWindow).Test(CliWarningsTests)

class CliWarningsTests {
   T01_WarningsUseCapturedOutputWithoutADialog() {
      global Yunit
      temporaryPath := A_Temp "\Haribol-warning-probe-" ProcessExist() "-" Random(1, 0x7FFFFFFF) ".ahk"
      try {
         FileAppend("#Requires AutoHotkey v2.0`nUnusedWarningProbe() {`n   return missingProbeValue`n}`n", temporaryPath, "UTF-8-RAW")
         quote := Chr(34)
         command := quote A_AhkPath quote " /Validate /ErrorStdOut /include " quote A_ScriptDir "\CliWarnings.ahk" quote " " quote temporaryPath quote
         child := ComObject("WScript.Shell").Exec(command)
         output := child.StdOut.ReadAll()
         errorOutput := child.StdErr.ReadAll()
         Yunit.assert(InStr(output, "Warning:") && InStr(output, "missingProbeValue"), "a load warning must reach captured stdout instead of a modal dialog")
         Yunit.assert(InStr(output, "==>"), "the CLI runner must reject the captured warning through its failure marker")
         Yunit.assert(errorOutput = "", "a warning must not need an interactive error response")
      } finally {
         if (FileExist(temporaryPath))
            FileDelete(temporaryPath)
      }
   }

   T02_HeaderKeepsTheMainScriptPathAndArguments() {
      global Yunit
      temporaryPath := A_Temp "\Haribol-path-probe-" ProcessExist() "-" Random(1, 0x7FFFFFFF) ".ahk"
      try {
         FileAppend('#Requires AutoHotkey v2.0`nFileAppend(A_ScriptFullPath "|" A_ScriptDir "|" A_Args[1], "*")', temporaryPath, "UTF-8-RAW")
         quote := Chr(34)
         command := quote A_AhkPath quote " /ErrorStdOut /include " quote A_ScriptDir "\CliWarnings.ahk" quote " " quote temporaryPath quote " --cli"
         child := ComObject("WScript.Shell").Exec(command)
         output := child.StdOut.ReadAll()
         errorOutput := child.StdErr.ReadAll()
         Yunit.assert(output = temporaryPath "|" A_Temp "|--cli", "the warning header must preserve script identity for tests that start their own child process")
         Yunit.assert(child.ExitCode = 0 && errorOutput = "", "the warning header must not change a valid script result")
      } finally {
         if (FileExist(temporaryPath))
            FileDelete(temporaryPath)
      }
   }
}
