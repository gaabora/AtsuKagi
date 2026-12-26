#Requires AutoHotKey v2.0
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include DescriptorTestHelpers.ahk
#Include ..\lib\helpers.ahk
#Include ..\lib\jsongo.ahk
#Include ..\lib\IniFile.ahk
#Include ..\includes\WindowsConstants.ahk
#Include ..\includes\defaultConfig.ahk
#Include ..\includes\AKBase.ahk
#Include ..\includes\AKGui.ahk
#Include ..\includes\AKApp.ahk
#Include ..\includes\AKPlugin.ahk

; Windows, HotIf and Hotkey are fakes: no hotkey is set, no key is sent and no window is shown or read.

if (A_Args.Length && A_Args[1] = "--cli") {
   Yunit.Use(YunitStdOut).Test(HotkeyExclusionsTests)
   ExitApp()
} else
   Yunit.Use(YunitWindow).Test(HotkeyExclusionsTests)

; Classes that the app names but these tests never use.
class Notify {
}
class HotkeyRecorder {
}
class WebViewGui {
}
class WebViewCtrl {
}

; Window 1 is Reaper, 2 is Notepad with a title, 3 is a closed window that gives no properties.
class ExclusionWindowsFake {
   __New(active := 2, cursor := 2) {
      this.activeNow := active
      this.cursorNow := cursor
      this.reads := 0
      this.fails := false
      this.open := []
   }
   Active() => this.activeNow
   UnderCursor() {
      if (this.fails)
         throw Error("Test read failure")
      return this.cursorNow
   }
   Program(hwnd) => this._read(hwnd, ["REAPER.exe", "notepad.exe", ""])
   Path(hwnd) => this._read(hwnd, ["C:\Audio\Reaper\reaper.exe", "C:\Windows\notepad.exe", ""])
   ClassName(hwnd) => this._read(hwnd, ["REAPERwnd", "Notepad", ""])
   Title(hwnd) => this._read(hwnd, ["Song", "План.txt - Notepad", ""])
   OpenWindows() => this.open
   _read(hwnd, values) {
      this.reads += 1
      return values[hwnd]
   }
}

class ExclusionAppFake extends AKApp {
   __New(hotkeys := 0, exclusions := 0, lists := 0) {
      this.Config := Map("GENERAL", {DebugLevel: 0}, "HOTKEYS", IsObject(hotkeys) ? hotkeys : Map(), "BLOCKLISTS", IsObject(lists) ? lists : Map("Audio", "exe:reaper.exe, ableton"))
      this.Config.DefineProp("GENERAL", {Value: this.Config["GENERAL"]})
      this.Config.DefineProp("HOTKEYS", {Get: (config) => config["HOTKEYS"], Set: (config, value) => config["HOTKEYS"] := value})
      this.Config.DefineProp("BLOCKLISTS", {Get: (config) => config["BLOCKLISTS"]})
      this.Saves := 0
      this.Config.DefineProp("Save", {Call: (*) => this.Saves += 1})
      if (IsObject(exclusions))
         this.Config["HOTKEY_EXCLUSIONS"] := exclusions
      this.Logs := []
      this.Native := Map()
      this.Refused := ""
      this._windows := ExclusionWindowsFake()
      this._actionRegistry["Plain"] := Map("action", "Plain", "params", [])
      this._actionRegistry["OnWindow"] := Map("action", "OnWindow", "params", [Map("name", "size", "type", "integer", "default", 1), ActionFormat.WindowParam()])
      this._actionRegistry["Drag"] := Map("action", "Drag", "params", [], "target", "cursor")
      for name in ["Plain", "OnWindow", "Drag"]
         this.AvailableActions[name] := Map("handlerFn", (*) => 0, "className", "test")
   }
   outputDebugLine(level, text, meta := 0) => this.Logs.Push({level: level, text: text})
   ; Windows keeps one hotkey per name and condition object. The fake does the same, so a wrong object cannot turn a hotkey off.
   _nativeHotkey(condition, name, handler, options := "") {
      if (name = this.Refused && handler != "Off")
         throw Error("Test bind failure")
      key := name "|" (IsObject(condition) ? ObjPtr(condition) : 0)
      if (handler = "Off") {
         if (!this.Native.Has(key))
            throw Error("Nonexistent hotkey")
         this.Native.Delete(key)
      } else this.Native[key] := {name: name, condition: condition}
   }
   Bind(hotkeyText, action, exclusions := "") => this.BindHotkey(hotkeyText, this._runHotkeyAction.Bind(this), action, , exclusions)
   ; True when a press of this native key would run a hotkey now.
   Works(name) {
      for key, registered in this.Native {
         if (registered.name = name && (!IsObject(registered.condition) || registered.condition.Call(name)))
            return true
      }
      return false
   }
   Conditions(name) {
      count := 0
      for key, registered in this.Native
         count += registered.name = name && IsObject(registered.condition)
      return count
   }
   SavedExclusion(hotkeyText) => this._savedExclusions(hotkeyText)
}

; A swap of the two side buttons, with the claims of SwapButtonsHandler.
class ExclusionLayoutFake {
   scope := true
   claims := []
   released := 0
   IsKeyLayoutActive() => true
   NativeVariants(hotkeyText) {
      if (hotkeyText != "*XButton2")
         return 0
      this.claims := [Map("name", "*XButton1", "condition", (*) => this.scope), Map("name", "*XButton2", "condition", 0)]
      return this.claims
   }
   ReleaseVariants(variants) => this.released += variants.Length
   ClaimedNow() => !IsObject(this.claims[1]["condition"]) || this.claims[1]["condition"].Call()
}

Json(check, lists, windows) => HotkeyExclusions.Write(Map("check", check, "lists", lists, "windows", windows))

class HotkeyExclusionsTests {
   T01_PatternsMatchEachProperty() {
      windows := ExclusionWindowsFake()
      for text in ["exe:reaper.EXE", "class:reaperWND", "REAPERwnd", "path:audio\reaper", "title:SON", "EXE: reaper.exe"]
         Yunit.Assert(WindowPatterns.Matches(WindowPatterns.Parse([text]), 1, windows), text " must match")
      for text in ["exe:reaper", "class:REAPER", "path:notepad", "title:Songs", "exe:", ""]
         Yunit.Assert(!WindowPatterns.Matches(WindowPatterns.Parse([text]), 1, windows), text " must not match")
      Yunit.Assert(WindowPatterns.Matches(WindowPatterns.Parse(["title:ПЛАН"]), 2, windows), "letters of other languages ignore the case too")
      Yunit.Assert(!WindowPatterns.Matches(WindowPatterns.Parse(["exe:reaper.exe", "title:a", "path:c", "x"]), 3, windows) && !WindowPatterns.Matches(WindowPatterns.Parse(["x"]), 0, windows), "a closed window matches nothing")
      windows.reads := 0
      WindowPatterns.Matches(WindowPatterns.ParseList("exe:one.exe, exe:two.exe ,, exe:three.exe"), 1, windows)
      Yunit.Assert(windows.reads = 1, "one property is read once")
   }

   ; 2026-12-26: " +" joins patterns of one entry, title~ is a regular expression. Old entries with + or & in a title read as before.
   T01b_JoinedPatternsAndExpressions() {
      windows := ExclusionWindowsFake()
      joined := WindowPatterns.Parse(["exe:notepad.exe +title:план"])
      Yunit.Assert(joined.Length = 1 && joined[1].kind = "all" && WindowPatterns.Matches(joined, 2, windows) && !WindowPatterns.Matches(joined, 1, windows), "all parts must fit")
      Yunit.Assert(!WindowPatterns.Matches(WindowPatterns.Parse(["exe:notepad.exe +title:Song"]), 2, windows), "one part that does not fit")
      Yunit.Assert(WindowPatterns.Text(joined[1]) = "exe:notepad.exe +title:план" && WindowPatterns.Narrowness(joined[1]) = 2, "the text and the narrowness")
      for text in ["title:Rock + Roll", "title:Tom & Jerry", "title:a +b:c"] {
         patterns := WindowPatterns.Parse([text])
         Yunit.Assert(patterns.Length = 1 && patterns[1].kind = "title" && WindowPatterns.Text(patterns[1]) = text, "an old entry stays one title: " text)
      }
      Yunit.Assert(WindowPatterns.Matches(WindowPatterns.Parse(["title~:^план\.txt"]), 2, windows) && !WindowPatterns.Matches(WindowPatterns.Parse(["title~:^Notepad"]), 2, windows), "an expression, without case")
      broken := WindowPatterns.Parse(["title~:(unclosed", "exe:reaper.exe"])
      Yunit.Assert(broken[1].HasOwnProp("problem") && !WindowPatterns.Matches([broken[1]], 2, windows) && WindowPatterns.Matches(broken, 1, windows), "a broken expression fits nothing and the other entries still work")
      Yunit.Assert(WindowLists.Write(["title~:(unclosed"]).problem != "" && WindowLists.Write(["exe:a.exe +title:b"]).text = "exe:a.exe +title:b", "a broken expression is not saved; a joined entry is")
      best := WindowPatterns.Best(WindowPatterns.Parse(["exe:notepad.exe", "exe:notepad.exe +title:план", "class:Notepad"]), 2, windows)
      Yunit.Assert(best && best.kind = "all", "the narrowest entry wins")
      ; AutoClose needs a program of the user and also a title or a class.
      Yunit.Assert(WindowLists.Write(["exe:tool.exe"], "AutoClose").problem != "" && WindowLists.Write(["title:Update"], "AutoClose").problem != "" && WindowLists.Write(["exe:explorer.exe +title:a"], "AutoClose").problem != "", "a rule that could close too much is not saved")
      Yunit.Assert(WindowLists.Write(["exe:tool.exe +title:Update", "exe:nag.exe +class:TNagScreen"], "AutoClose").problem = "" && WindowLists.Write(["exe:tool.exe"], "Audio").problem = "", "a narrow rule is saved, and other lists stay as they were")
   }

   T02_BlocklistsUseTheSameMatcher() {
      app := ExclusionAppFake(, , Map("Audio", "exe:reaper.exe, title:План", "Empty", ""))
      Yunit.Assert(app.IsInBlocklist("Audio", 1) && app.IsInBlocklist("Audio", 2) && !app.IsInBlocklist("Empty", 1) && !app.IsInBlocklist("Missing", 1))
      app._windows.cursorNow := 3
      Yunit.Assert(!app.IsInBlocklist("Audio"), "no window handle means the window under the cursor")
   }

   T03_TextIsReadAndWritten() {
      text := Json("either", ["Audio"], ['title:"План" \ one', "exe:a.exe"])
      Yunit.Assert(!RegExMatch(text, "[^ -~]"), "the config text is ASCII: " text)
      value := HotkeyExclusions.Read(text).value
      Yunit.Assert(value["check"] = "either" && value["lists"][1] = "Audio" && value["windows"][1] = 'title:"План" \ one' && HotkeyExclusions.Write(value) = text)
      for empty in ["", '{"check":"cursor","lists":[],"windows":[]}', '{"windows":[" "]}']
         Yunit.Assert(!HotkeyExclusions.Read(empty).value && HotkeyExclusions.Read(empty).problem = "", empty)
      for wrong in ["nonsense", "[]", '{"check":"window","lists":["Audio"]}', '{"lists":"Audio"}', '{"windows":[{"exe":"a"}]}', '{"check":["auto"]}', '{"lists":["Audio"']
         Yunit.Assert(!HotkeyExclusions.Read(wrong).value && HotkeyExclusions.Read(wrong).problem != "", wrong)
   }

   T04_AutoFollowsTheAction() {
      app := ExclusionAppFake()
      for sample in [["F24", "OnWindow(window=cursor)", "cursor"], ["XButton1", "OnWindow()", "active"], ["XButton1", "OnWindow(2, active)", "active"], ["F24", "Drag", "cursor"], ["F24", "Plain", "active"]
         , ["~*XButton2 up", "Plain", "cursor"], ["CapsLock & WheelUp", "Plain", "cursor"], ["vk05", "Plain", "cursor"], ["#a", "Plain", "active"], ["^&", "Plain", "active"], ["F24", "Unknown", "active"]] {
         info := app._parseActionInfo(sample[2])
         window := HotkeyExclusions.AutoWindow(sample[1], app._actionRegistry.Get(info.fnName, 0), info.params)
         Yunit.Assert(window = sample[3], sample[1] " " sample[2] ": " window)
      }
   }

   T05_EveryCheckLooksAtItsWindow() {
      ; active, cursor -> off for cursor, active, either
      for sample in [[1, 2, false, true, true], [2, 1, true, false, true], [1, 1, true, true, true], [2, 2, false, false, false], [0, 0, false, false, false]] {
         windows := ExclusionWindowsFake(sample[1], sample[2])
         for idx, check in ["cursor", "active", "either"]
            Yunit.Assert(!!HotkeyExclusions.IsOff(check, WindowPatterns.Parse(["exe:reaper.exe"]), windows) = sample[idx + 2], check " active=" sample[1] " cursor=" sample[2])
      }
   }

   T06_OnlyHotkeysWithExclusionsGetACondition() {
      app := ExclusionAppFake()
      Yunit.Assert(app.Bind("F24", "Plain") = 0 && app.Bind("F23", "Plain", Json("auto", ["Audio"], [])) = 0 && app.Bind("F22", "Plain", Json("auto", [], [])) = 0)
      Yunit.Assert(app.Conditions("F24") = 0 && app.Conditions("F23") = 1 && app.Conditions("F22") = 0)
      Yunit.Assert(app.Works("F23"), "Notepad is active")
      app._windows.activeNow := 1
      Yunit.Assert(!app.Works("F23") && app.Works("F24"), "Reaper gets the key")
      app._windows.cursorNow := 1
      app.Bind("XButton1", "Plain", Json("auto", [], ["exe:reaper.exe"]))
      app._windows.activeNow := 2
      Yunit.Assert(!app.Works("XButton1") && app.Works("F23"), "a mouse hotkey looks under the cursor")
      app._windows.fails := true
      Yunit.Assert(app.Works("XButton1"), "after an error the hotkey works")
      logs := app.Logs.Length
      app.Works("XButton1")
      Yunit.Assert(app.Logs.Length = logs, "the condition writes no log")
   }

   T07_WrongTextsAreLoggedAndTheHotkeyWorks() {
      app := ExclusionAppFake()
      app._windows.activeNow := 1
      app.Bind("F24", "Plain", "{broken")
      Yunit.Assert(app.Works("F24") && app.Conditions("F24") = 0 && InStr(app.Logs[1].text, "The window exclusions of F24 are ignored"))
      app.Logs := []
      app.Bind("F23", "Plain", Json("auto", ["Missing", "Audio"], []))
      Yunit.Assert(InStr(app.Logs[1].text, "does not exist: Missing") && !app.Works("F23"), "the other list still counts")
      app.Bind("F22", "Plain", Json("auto", ["Missing"], []))
      Yunit.Assert(app.Works("F22") && app.Conditions("F22") = 0)
   }

   T08_TurnOffUsesTheSameCondition() {
      app := ExclusionAppFake()
      app.Bind("F24", "Plain", Json("auto", ["Audio"], []))
      app.Bind("F23", "Plain")
      app._turnOffHotkey("F24")
      app._turnOffHotkey("F23")
      Yunit.Assert(!app.Native.Count && !app._assignedHotkeys.Count)
   }

   T09_SwappedKeysKeepBothConditions() {
      app := ExclusionAppFake()
      layout := ExclusionLayoutFake()
      app.RegisterKeyLayout(layout)
      Yunit.Assert(app.Bind("*XButton2", "Plain", Json("auto", ["Audio"], [])) = 0)
      Yunit.Assert(app.Works("*XButton1") && app.Works("*XButton2") && layout.ClaimedNow())
      app._windows.cursorNow := 1
      Yunit.Assert(!app.Works("*XButton1") && !app.Works("*XButton2") && !layout.ClaimedNow(), "in an excluded window the swap rule gets its key back")
      app._windows.cursorNow := 2
      layout.scope := false
      Yunit.Assert(!app.Works("*XButton1") && app.Works("*XButton2"), "the scope of the swap rule still counts")
      app._turnOffHotkey("*XButton2")
      Yunit.Assert(!app.Native.Count && layout.released = 2)
      app.Bind("*XButton2", "Plain")
      Yunit.Assert(app.Conditions("*XButton2") = 0 && app.Conditions("*XButton1") = 1, "without exclusions the variants keep their own conditions")
   }

   T11_AddAndSaveKeepChangeAndRemoveExclusions() {
      app := ExclusionAppFake(Map("F20", "Plain"), Map("F20", "{kept as it is"))
      text := Json("cursor", ["Audio"], ["exe:a.exe"])
      Yunit.Assert(jsongo.Parse(app.AddHotkey("F24", "Plain", false, text))["ok"] && app.SavedExclusion("F24") = text && app.Saves = 1 && app.Conditions("F24") = 1)
      Yunit.Assert(jsongo.Parse(app.SaveHotkey("F24", "F23", "Drag"))["ok"] && app.SavedExclusion("F23") = text && app.SavedExclusion("F24") = "", "new keys take the exclusions with them")
      Yunit.Assert(app.Saves = 2 && !app.Works("F24") && app.Conditions("F23") = 1 && app.SavedExclusion("F20") = "{kept as it is", "one save for both sections, other hotkeys keep their text")
      other := Json("active", [], ["title:x"])
      Yunit.Assert(jsongo.Parse(app.SaveHotkey("F23", "F23", "Plain", false, other))["ok"] && app.SavedExclusion("F23") = other && app.Native.Count = 1)
      Yunit.Assert(jsongo.Parse(app.SaveHotkey("F23", "F23", "Plain", false, '{"lists":[],"windows":[]}'))["ok"] && app.SavedExclusion("F23") = "" && app.Conditions("F23") = 0)
      refused := jsongo.Parse(app.SaveHotkey("F23", "F23", "Plain", false, "broken"))
      Yunit.Assert(!refused["ok"] && InStr(refused["problems"][1], "Window exclusions") && app.Native.Count = 1 && app.Saves = 4, "a wrong text changes nothing")
      app.SaveHotkey("F23", "F23", "Plain", false, other)
      Yunit.Assert(jsongo.Parse(app.RemoveHotkey("F23"))["ok"] && app.SavedExclusion("F23") = "" && !app.Native.Count)
      app.RemoveHotkey("F20")
      Yunit.Assert(!app.Config.Has("HOTKEY_EXCLUSIONS"), "no empty section stays")
   }

   T12_TakingAHotkeyDropsItsOldExclusions() {
      mine := Json("auto", ["Audio"], [])
      theirs := Json("auto", [], ["exe:their.exe"])
      app := ExclusionAppFake(Map("F23", "Plain", "F24", "Drag"), Map("F23", mine, "F24", theirs))
      app.Bind("F23", "Plain", mine)
      app.Bind("F24", "Drag", theirs)
      Yunit.Assert(jsongo.Parse(app.ReplaceHotkey("F23", "F24", "Plain", "F24"))["ok"])
      Yunit.Assert(app.Config.HOTKEYS.Count = 1 && app.SavedExclusion("F24") = mine && app.SavedExclusion("F23") = "" && app.Native.Count = 1 && app.Saves = 1)
      app := ExclusionAppFake(Map("F24", "Drag"), Map("F24", theirs))
      app.Bind("F24", "Drag", theirs)
      Yunit.Assert(jsongo.Parse(app.ReplaceHotkey("", "F24", "Plain", "F24"))["ok"] && app.SavedExclusion("F24") = "" && app.Conditions("F24") = 0, "a new hotkey does not get the windows of the old action")
   }

   T13_AFailedBindRestoresHotkeysAndExclusions() {
      mine := Json("auto", ["Audio"], [])
      theirs := Json("cursor", [], ["exe:reaper.exe"])
      app := ExclusionAppFake(Map("F23", "Plain", "F22", "Drag"), Map("F23", mine, "F22", theirs))
      app.Bind("F23", "Plain", mine)
      app.Bind("F22", "Drag", theirs)
      app.Refused := "F24"
      Yunit.Assert(!jsongo.Parse(app.SaveHotkey("F23", "F24", "Plain", false, theirs))["ok"])
      Yunit.Assert(!jsongo.Parse(app.ReplaceHotkey("F23", "F24", "Plain", "F22"))["ok"])
      Yunit.Assert(!app.Saves && app.SavedExclusion("F23") = mine && app.SavedExclusion("F22") = theirs && app.Native.Count = 2)
      app._windows.activeNow := 1
      Yunit.Assert(!app.Works("F23") && app.Works("F22"), "both old conditions are back")
      app._windows.cursorNow := 1
      Yunit.Assert(!app.Works("F22"))
   }

   T14_StartupAndRefreshUseSavedExclusions() {
      app := ExclusionAppFake(Map("F24", "Plain", "F23", "Plain"), Map("F24", Json("auto", ["Audio"], [])))
      app._pluginsReadyNotified := true
      app.BindAllHotkeys()
      Yunit.Assert(app.Conditions("F24") = 1 && app.Conditions("F23") = 0)
      app._replaceHotkeysConfig(Map("F23", "Plain"))
      Yunit.Assert(!app.Config.Has("HOTKEY_EXCLUSIONS"), "saving all hotkeys at once drops the exclusions of removed ones")
   }

   T15_SettingsPayload() {
      app := ExclusionAppFake(Map("F24", "Plain", "F23", "Plain"), Map("F24", Json("auto", ["Audio"], [])))
      hotkeys := app.GetHotkeysForSettings()
      Yunit.Assert(hotkeys[1]["hotKey"] = "F23" && !hotkeys[1].Has("exclusions") && hotkeys[2]["exclusions"]["lists"][1] = "Audio")
      lists := app.GetWindowListsForSettings()
      Yunit.Assert(lists[1]["name"] = "Audio" && lists[1]["windows"][1] = "exe:reaper.exe" && lists[1]["windows"][2] = "class:ableton")
      app._windows.open := [{program: "REAPER.exe", title: "Song"}, {program: "reaper.exe", title: "Mixer"}, {program: "ApplicationFrameHost.exe", title: "Calculator"}, {program: "ApplicationFrameHost.exe", title: "Photos"}, {program: "", title: "x"}, {program: "a.exe", title: ""}]
      reply := jsongo.Parse(app.GetOpenWindowsForSettings())
      Yunit.Assert(reply["ok"] && reply["windows"].Length = 3 && reply["windows"][1]["title"] = "Song" && reply["windows"][3]["pattern"] = "title:Photos", "one entry per program, store apps by title")
   }

   T16_ConfigFileRoundTrip() {
      path := A_Temp "\Haribol-exclusions-test-" DllCall("GetCurrentProcessId", "UInt") ".ini"
      text := Json("auto", ["Audio"], ["title:План = 1; x"])
      try {
         FileAppend("[HOTKEYS]`nF24=Plain`n", path)
         ini := IniFile(path)
         app := ExclusionAppFake()
         app.Config := ini
         app._saveExclusions(Map("F24", text, "F23", ""))
         ini.Save()
         again := IniFile(path)
         Yunit.Assert(again["HOTKEY_EXCLUSIONS"].Has("F24") && again["HOTKEY_EXCLUSIONS"]["F24"] = text && !again["HOTKEY_EXCLUSIONS"].Has("F23"))
         Yunit.Assert(HotkeyExclusions.Read(again["HOTKEY_EXCLUSIONS"]["F24"]).value["windows"][1] = "title:План = 1; x")
         app._saveExclusions(Map("F24", ""))
         ini.Save()
         Yunit.Assert(!IniFile(path).Has("HOTKEY_EXCLUSIONS") && IniFile(path)["HOTKEYS"]["F24"] = "Plain")
      } finally
         try FileDelete(path)
   }

   T17_DefaultRightButtonIsOffInItsList() {
      Yunit.Assert(GetDefaultHotkeysConfig()["RButton"] = "EnterGestureMode(fingers=1, movingThreshold=4)")
      value := HotkeyExclusions.Read(GetDefaultHotkeyExclusions()["RButton"]).value
      Yunit.Assert(value["check"] = "auto" && value["lists"][1] = "NoRightClickGesture" && GetDefaultWindowLists().Has("NoRightClickGesture"))
      for hotkeyText in GetDefaultHotkeyExclusions()
         Yunit.Assert(GetDefaultHotkeysConfig().Has(hotkeyText))
   }

   T18_ListNamesAndTexts() {
      for name in ["Games", "My list 2", "a-b_c.d", "Global"]
         Yunit.Assert(WindowLists.NameProblem(name, ["Audio"]) = "", name)
      for name in ["", "a=b", "[x]", "a,b", ";a", "a;b", "audio", "Has", "delete", "ToString", "__Item", "__pIniSection_Data", "global", "nomoveresize", "a`nb", " a"]
         Yunit.Assert(WindowLists.NameProblem(name, ["Audio"]) != "", "refused: " name)
      Yunit.Assert(WindowLists.Write(["exe:a.exe", "Notepad", " title: My notes "]).text = "exe:a.exe, class:Notepad, title:My notes")
      Yunit.Assert(WindowLists.Write([]).problem = "" && WindowLists.Write(["title:a, b"]).problem != "" && WindowLists.Write([Map()]).problem != "")
      Yunit.Assert(!WindowLists.IsSavable("a" Chr(0x4E2D) Chr(0x0E01) Chr(0x05D0)), "letters of many languages at once do not fit one code page")
   }

   T19_EditingAListBindsItsHotkeysAgain() {
      text := Json("active", ["Audio"], [])
      app := ExclusionAppFake(Map("F24", "Plain", "F23", "Plain"), Map("F24", text))
      app.Bind("F24", "Plain", text)
      app.Bind("F23", "Plain")
      app._windows.activeNow := 2
      Yunit.Assert(app.Works("F24"))
      reply := jsongo.Parse(app.SaveWindowList("Audio", "Audio", '["exe:notepad.exe"]'))
      Yunit.Assert(reply["ok"] && app.Saves = 1 && app.Config["BLOCKLISTS"]["Audio"] = "exe:notepad.exe" && app.SavedExclusion("F24") = text)
      Yunit.Assert(!app.Works("F24") && app.Works("F23") && app.Native.Count = 2, "the new windows work at once")
      Yunit.Assert(reply["windowLists"][1]["windows"][1] = "exe:notepad.exe" && reply["hotkeys"].Length = 2)
      Yunit.Assert(jsongo.Parse(app.SaveWindowList("", "Empty", "[]"))["ok"] && app.Config["BLOCKLISTS"].Has("Empty"))
   }

   T20_RenameGoesToEveryHotkey() {
      text := Json("auto", ["Other", "Audio"], ["exe:x.exe"])
      nested := "Outer(first=SkipIfBlocklisted(Audio, Plain), blocklistText=Audio)"
      app := ExclusionAppFake(Map("F24", "Plain", "F23", nested, "F22", "Plain", "F21", "SkipIfBlocklisted(Audio, Plain, Drag)"), Map("F24", text, "F22", "{broken Audio"), Map("Audio", "exe:reaper.exe", "Other", "x", "NoMoveResize", "Progman"))
      app._actionRegistry["SkipIfBlocklisted"] := Map("action", "SkipIfBlocklisted", "params", [Map("name", "blocklistName", "type", "string"), Map("name", "actionString", "type", "action"), Map("name", "fallbackAction", "type", "action", "default", "")])
      app._actionRegistry["Outer"] := Map("action", "Outer", "params", [Map("name", "first", "type", "action"), Map("name", "blocklistText", "type", "string", "default", "")])
      for name in ["SkipIfBlocklisted", "Outer"]
         app.AvailableActions[name] := app.AvailableActions["Plain"]
      Yunit.Assert(jsongo.Parse(app.SaveWindowList("Audio", "Music", '["exe:reaper.exe"]'))["ok"])
      Yunit.Assert(app.Saves = 1 && !app.Config["BLOCKLISTS"].Has("Audio") && app.Config["BLOCKLISTS"].Has("Music"))
      Yunit.Assert(app.SavedExclusion("F24") = Json("auto", ["Other", "Music"], ["exe:x.exe"]) && app.SavedExclusion("F22") = "{broken Audio")
      Yunit.Assert(app.Config.HOTKEYS["F23"] = "Outer(first=SkipIfBlocklisted(blocklistName=Music, actionString=Plain), blocklistText=Audio)", app.Config.HOTKEYS["F23"])
      Yunit.Assert(app.Config.HOTKEYS["F21"] = "SkipIfBlocklisted(blocklistName=Music, actionString=Plain, fallbackAction=Drag)", app.Config.HOTKEYS["F21"])
      Yunit.Assert(app.Config.HOTKEYS["F22"] = "Plain" && app.Native.Count = 3, "only hotkeys that use the list are bound again")
   }

   T21_DeleteTakesTheListOutOfHotkeys() {
      only := Json("auto", ["Audio"], [])
      app := ExclusionAppFake(Map("F24", "Plain", "F23", "Plain"), Map("F24", only, "F23", Json("either", ["Audio"], ["title:x"])))
      app.Bind("F24", "Plain", only)
      app._windows.activeNow := 1
      Yunit.Assert(!app.Works("F24") && jsongo.Parse(app.DeleteWindowList("Audio"))["ok"])
      Yunit.Assert(app.Works("F24") && app.Conditions("F24") = 0 && app.SavedExclusion("F24") = "" && app.SavedExclusion("F23") = Json("either", [], ["title:x"]) && app.Saves = 1)
   }

   T22_ListsOfPluginsAndWrongInputStay() {
      app := ExclusionAppFake(, , Map("NoMoveResize", "Progman", "NoCtrlCHotkey", "", "Audio", "x"))
      for reply in [app.SaveWindowList("NoMoveResize", "Other", "[]"), app.DeleteWindowList("NoCtrlCHotkey"), app.DeleteWindowList("Missing"), app.SaveWindowList("Missing", "A", "[]")
         , app.SaveWindowList("", "audio", "[]"), app.SaveWindowList("Audio", "Audio", "wrong"), app.SaveWindowList("Audio", "Audio", '["title:a,b"]')]
         Yunit.Assert(!jsongo.Parse(reply)["ok"] && jsongo.Parse(reply)["error"] != "", reply)
      Yunit.Assert(!app.Saves && app.Config["BLOCKLISTS"].Count = 3 && app.Config["BLOCKLISTS"]["Audio"] = "x")
      Yunit.Assert(jsongo.Parse(app.SaveWindowList("NoMoveResize", "NoMoveResize", '["class:Progman","exe:a.exe"]'))["ok"] && jsongo.Parse(app.SaveWindowList("Audio", "AUDIO", "[]"))["ok"], "the windows of a plugin list and the case of an own name can change")
      for list in app.GetWindowListsForSettings()
         Yunit.Assert((list["usedBy"] != "") = (list["name"] = "NoMoveResize" || list["name"] = "NoCtrlCHotkey" || list.Has("builtIn")))
   }

   T22a_BuiltInListsCannotChange() {
      app := ExclusionAppFake()
      windows := {ClassName: (reader, hwnd) => hwnd = 1 ? "Shell_TrayWnd" : hwnd = 2 ? "DV2ControlHost" : "Notepad"}
      Yunit.Assert(WindowLists.FitsBuiltIn(1, ["Taskbar"], windows) && !WindowLists.FitsBuiltIn(1, ["StartMenu"], windows) && WindowLists.FitsBuiltIn(2, , windows) && !WindowLists.FitsBuiltIn(3, , windows))
      for reply in [app.SaveWindowList("Taskbar", "Taskbar", "[]"), app.SaveWindowList("Taskbar", "Mine", "[]"), app.DeleteWindowList("StartMenu"), app.SaveWindowList("", "taskbar", "[]")]
         Yunit.Assert(!jsongo.Parse(reply)["ok"], reply)
      Yunit.Assert(!app.Saves && !app.Config["BLOCKLISTS"].Has("Taskbar"))
      lists := app.GetWindowListsForSettings()
      Yunit.Assert(lists[1]["name"] = "Audio" && lists[lists.Length]["builtIn"] && lists.Length = 1 + WindowLists.BUILT_IN.Count)
      other := ExclusionAppFake()
      other.Bind("F23", "Plain", Json("auto", ["Taskbar"], []))
      for log in other.Logs
         Yunit.Assert(!InStr(log.text, "does not exist"), log.text)
      Yunit.Assert(other.Conditions("F23") = 1, "a hotkey can use a built-in list")
   }

   T23_ListsInTheConfigFile() {
      path := A_Temp "\Haribol-lists-test-" DllCall("GetCurrentProcessId", "UInt") ".ini"
      try {
         FileAppend("[BLOCKLISTS]`nAudio=exe:reaper.exe`nOther=x`n[HOTKEYS]`nF24=Plain`n[HOTKEY_EXCLUSIONS]`nF24=" Json("auto", ["Audio"], []) "`n", path)
         app := ExclusionAppFake()
         app.Config := IniFile(path)
         Yunit.Assert(jsongo.Parse(app.SaveWindowList("Audio", "My music", '["exe:reaper.exe","title:a = b; c"]'))["ok"])
         again := IniFile(path)
         Yunit.Assert(again["BLOCKLISTS"]["My music"] = "exe:reaper.exe, title:a = b; c" && !again["BLOCKLISTS"].Has("Audio") && again["BLOCKLISTS"]["Other"] = "x")
         Yunit.Assert(again["HOTKEY_EXCLUSIONS"]["F24"] = Json("auto", ["My music"], []) && again["HOTKEYS"]["F24"] = "Plain")
      } finally
         try FileDelete(path)
   }
}
