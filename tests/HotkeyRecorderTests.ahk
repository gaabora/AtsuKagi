#Requires AutoHotKey v2.0
#NoTrayIcon
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\lib\helpers.ahk
#Include ..\includes\HotkeyRecorder.ahk

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(HotkeyRecorderTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(HotkeyRecorderTests)

; A recorder that gets its events from the test: no hook is installed, nothing is shown and no input is sent.
RecorderWithReports(options := Map()) {
   recorder := HotkeyRecorder()
   for name, value in options
      recorder.options[name] := value
   recorder.reports := []
   recorder.OnKeyRecorded := (raw, display, isFinal) => recorder.reports.Push(raw (isFinal ? " final" : ""))
   return recorder
}

; Key events by AHK key name: "LCtrl" is a press, "-LCtrl" a release.
PressKeys(recorder, keys*) {
   for name in keys {
      isDown := SubStr(name, 1, 1) != "-"
      keyName := LTrim(name, "-")
      recorder._ProcessKeyboardEvent({vk: Format("vk{:X}", GetKeyVK(keyName)), sc: Format("sc{:03X}", GetKeySC(keyName)), isDown: isDown})
   }
   return JoinReports(recorder.reports)
}

JoinReports(reports) {
   text := ""
   for report in reports
      text .= (A_Index > 1 ? ", " : "") report
   return text
}

class HotkeyRecorderTests {
   ModifiersShowLiveAndTheFirstKeyIsFinal() {
      recorder := RecorderWithReports()
      Yunit.assert(PressKeys(recorder, "LCtrl", "LCtrl", "LShift", "-LShift") = "^, ^+, ^", "a held modifier repeats nothing; a release shows what is still held")
      recorder.reports := []
      Yunit.assert(PressKeys(recorder, "F8") = "^F8 final")
   }

   ModifiersAloneEndWithTheLastRelease() {
      recorder := RecorderWithReports(Map("markOnly", true, "lrModifiers", true))
      Yunit.assert(PressKeys(recorder, "RAlt", "LCtrl", "-LCtrl", "-RAlt") = ">!, <^>!, >!, <^>! final")
      plain := RecorderWithReports()
      Yunit.assert(PressKeys(plain, "LCtrl", "-LCtrl") = "^, ", "without markOnly a modifier alone is not final")
   }

   LettersAndDigitsAreRecordedByTheKeyInEveryLayout() {
      recorder := RecorderWithReports()
      ; vk45 is the E key: in the Russian layout GetKeyName would give the letter of the layout.
      Yunit.assert(recorder._VkToKeyName("vk45", "sc012") = "E")
      Yunit.assert(recorder._VkToKeyName("vk31", "sc002") = "1")
      Yunit.assert(recorder._VkToKeyName("vkBA", "sc027") = ";")
      Yunit.assert(recorder._VkToKeyName("vk70", "sc03B") = "F1")
      ; The saved letter binds the same key, whatever layout AHK reads it in: AHK takes vk41-vk5A for a letter that the layout does not have.
      Yunit.assert(ConvertToUniversalVkHotkey("!E") = "!vk45")
   }

   LeftAndRightClicksAreNeverRecorded() {
      recorder := RecorderWithReports()
      recorder._ProcessMouseEvent({button: "LButton", isDown: true})
      recorder._ProcessMouseEvent({button: "RButton", isDown: true})
      Yunit.assert(recorder.reports.Length = 0)
      recorder._ProcessMouseEvent({button: "XButton1", isDown: true})
      Yunit.assert(JoinReports(recorder.reports) = "XButton1 final")
   }
}
