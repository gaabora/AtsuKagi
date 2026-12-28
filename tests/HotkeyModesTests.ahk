#Requires AutoHotKey v2.0
#NoTrayIcon
#Include CliWarnings.ahk
#Include Yunit\Yunit.ahk
#Include Yunit\Window.ahk
#Include Yunit\Stdout.ahk
#Include ..\lib\jsongo.ahk
#Include ..\plugins\HotkeyModes\HotkeyModeTable.ahk

; The plugin base of the real program, without OS calls. The plugin under test replaces the InputHook, sending, key state, timers and the menu window.
class AKBase {
   static LOG_ERROR := 1, LOG_WARNING := 2, LOG_INFO := 3, LOG_DEBUG := 4
}
class AKPlugin extends AKBase {
   __New(App) {
      this.App := App
   }
   outputDebugLine(level, text, *) {
      this.App.logs.Push(text)
   }
   ShowInfo(text, *) {
      this.App.infos.Push(text)
   }
}
; The real menu needs WebView2; the tests give their own (TestModes._createMenu), so the window is never made.
; lib/WebViewHost.ahk leaves the WebViewToo library to the main script, as its first line says. These empty classes stand in for it.
class WebViewGui {
}
class WebViewCtrl {
}
#Include ..\plugins\HotkeyModes.ahk

if (A_Args.Length && A_Args[1] = "--cli")
   Yunit.Use(YunitStdOut).Test(HotkeyModesTests)
else
   Yunit.Use(YunitWindow).Test(HotkeyModesTests)

class FakeModesConfig extends Map {
   saved := 0
   Save() => this.saved += 1
}

class FakeModesApp {
   __New(section) {
      this.Config := FakeModesConfig()
      this.Config["GENERAL"] := Map("DarkTheme", 1)
      this.Config["HOTKEY_MODES"] := section
      this.ran := []
      this.logs := []
      this.infos := []
      this._actionRegistry := Map("ToggleWindowMaximized", Map("label", "Toggle maximize"))
      this.AvailableActions := Map("ToggleWindowMaximized", Map("className", "WindowManager"))
   }
   RunAction(text) => this.ran.Push(text)
   GetActionProblems(text) => InStr(text, "Missing") = 1 ? [Map("message", 'unknown action "' text '"')] : []
}

class FakeMenu {
   __New() {
      this.states := []
      this.IsShown := false
      this.Hwnd := 999
   }
   ShowState(state, active) {
      this.states.Push(state)
      this.IsShown := true
   }
   Hide() => this.IsShown := false
}

class TestModes extends HotkeyModes {
   __New(App) {
      super.__New(App)
      this.down := Map()
      this.physical := Map()
      this.sent := []
      this.hookOn := false
      this.watching := false
      this.active := 100
      this.menu := FakeMenu()
      this._init()
      this.OnPluginsReady()
   }
   _createMenu() => this.menu
   _startHook() => this.hookOn := true
   _stopHook() => this.hookOn := false
   _send(keys) => this.sent.Push(keys)
   _later(callback) => callback.Call()
   _setWatch(on) => this.watching := on
   _isDown(name) => this.down.Has(name)
   _isPhysicallyDown(name) => this.physical.Has(name)
   _activeId() => this.active
   ; Timers of the action run at once in the tests.
   Press(name) => this.OnKeyDown(HotkeyModeTable.CodeOf(name))
   Release(name) => this.OnKeyUp(HotkeyModeTable.CodeOf(name))
}

; Lines in file order from "name=value" text.
ModeLines(text) {
   lines := []
   for line in StrSplit(text, "`n")
      if (pos := InStr(line, "="))
         lines.Push([SubStr(line, 1, pos - 1), SubStr(line, pos + 1)])
   return lines
}

NoProblems(*) => []

KnownActions(text) => InStr(text, "Missing") = 1 ? ['unknown action "' text '"'] : []

class HotkeyModesTests {
   static SAMPLE := "Windows.E=ToggleWindowMaximized`nWindows.+M=MinimizeWindow`nWindows.W=EnterHotkeyMode(Windows.SendTo)`nWindows.SendTo.1=MoveWindowToWorkspace(1)`nWindows.@title=Window keys`nWindows.@view=list`nWindows.@timeout=3000`nWindows.vkBE=DoNothing"

   class Table {
      Test_01_the_section_gives_levels_keys_and_options() {
         table := HotkeyModeTable(ModeLines(HotkeyModesTests.SAMPLE), KnownActions)
         Yunit.Assert(table.Problems.Length = 0, "no problems: " (table.Problems.Length ? table.Problems[1] : ""))
         top := table.Level("windows")
         Yunit.Assert(top["title"] = "Window keys" && top["view"] = "list" && top["timeout"] = 3000 && top["keys"].Length = 4, "the top level")
         Yunit.Assert(HotkeyModeTable.FindKey(top, 0x4D, 4)["action"] = "MinimizeWindow", "Shift+M")
         Yunit.Assert(!HotkeyModeTable.FindKey(top, 0x4D, 0), "M is not Shift+M")
         Yunit.Assert(HotkeyModeTable.FindKey(top, 0x57, 0)["next"] = "Windows.SendTo", "W opens the next level")
         Yunit.Assert(HotkeyModeTable.FindKey(top, 0xBE, 0)["text"] = "vkBE", "a dot is written as its code")
         next := table.Level("Windows.SendTo")
         Yunit.Assert(next["title"] = "SendTo" && next["view"] = "list" && next["timeout"] = 3000, "a next level takes the options of its top mode")
         expected := "Windows.@title=Window keys|Windows.@view=list|Windows.@timeout=3000|Windows.E=ToggleWindowMaximized|Windows.+M=MinimizeWindow|Windows.W=EnterHotkeyMode(Windows.SendTo)|Windows.vkBE=DoNothing|Windows.SendTo.1=MoveWindowToWorkspace(1)"
         Yunit.Assert(JoinLines(table.Lines()) = expected, "lines for a save: " JoinLines(table.Lines()))
      }

      Test_02_wrong_lines_are_named_and_the_others_work() {
         text := "A.E=Missing`nA.<^E=DoNothing`nA.LButton=DoNothing`nA.Esc=DoNothing`nA.Shift=DoNothing`nA.F=DoNothing`nA.f=DoNothing`nA.@view=grid`nA.@speed=1`nA.W=EnterHotkeyMode(Nowhere)`nNoDot=DoNothing`nA.G=EnterHotkeyMode()"
         table := HotkeyModeTable(ModeLines(text), KnownActions)
         Yunit.Assert(table.Level("A")["keys"].Length = 1, "only F works")
         expected := ["unknown action", "^, !, + and #", "keyboard key", "Escape", "modifier key alone", "has this key already", "keyboard or list", "unknown option @speed", "write the mode", "needs the name", 'there is no mode "Nowhere"']
         Yunit.Assert(table.Problems.Length = expected.Length, "11 problems, not " table.Problems.Length)
         for idx, part in expected
            Yunit.Assert(InStr(table.Problems[idx], part), '"' table.Problems[idx] '" should say "' part '"')
      }

      Test_03_a_mode_cannot_open_itself_again() {
         table := HotkeyModeTable(ModeLines("A.B=EnterHotkeyMode(A.Next)`nA.Next.C=EnterHotkeyMode(A)`nA.Next.D=DoNothing`nSelf.E=EnterHotkeyMode(Self)`nSelf.F=DoNothing"), NoProblems)
         Yunit.Assert(table.Problems.Length = 2 && InStr(table.Problems[1], "leads back") && InStr(table.Problems[2], "leads back"), "two circles")
         Yunit.Assert(table.Level("A")["keys"].Length + table.Level("A.Next")["keys"].Length = 2, "one key of the circle stays")
      }

      Test_04_the_page_sends_modes_that_become_lines() {
         payload := '{"modes":[{"name":"Win","title":"Windows","view":"list","timeout":null,"keys":[{"key":"+m","action":"MinimizeWindow"},{"key":".","action":"DoNothing"}]}]}'
         result := HotkeyModeTable.LinesOfPage(payload, KnownActions)
         Yunit.Assert(!result.Has("error") && !result["problems"].Length, "valid")
         Yunit.Assert(JoinLines(result["lines"]) = "Win.@title=Windows|Win.@view=list|Win.+M=MinimizeWindow|Win.vkBE=DoNothing", JoinLines(result["lines"]))
         Yunit.Assert(InStr(HotkeyModeTable.LinesOfPage('{"modes":[{"name":"a b.","keys":[]}]}', KnownActions)["error"], "not a mode name"), "bad name")
         Yunit.Assert(HotkeyModeTable.LinesOfPage("modes", KnownActions)["error"] = "The modes are not valid JSON.", "bad JSON")
         Yunit.Assert(HotkeyModeTable.LinesOfPage('{"modes":[{"name":"A","keys":[{"key":"E","action":"Missing"}]}]}', KnownActions)["problems"].Length = 1, "a bad action")
      }

      Test_05_a_run_follows_levels_and_ignores_the_modifiers_of_the_entry() {
         table := HotkeyModeTable(ModeLines(HotkeyModesTests.SAMPLE), KnownActions)
         run := HotkeyModeRun(table, "Windows", ["LAlt"])
         Yunit.Assert(run.Counted(["LAlt"]) = 0, "Alt of Alt+F1 does not count")
         Yunit.Assert(run.Press(0x45, run.Counted(["LAlt"]))["action"] = "ToggleWindowMaximized", "E")
         Yunit.Assert(run.Press(0x4D, run.Counted(["LAlt", "RShift"]))["action"] = "MinimizeWindow", "Shift+M with Alt still held")
         Yunit.Assert(run.Press(0x57, 0)["kind"] = "level" && run.Level["name"] = "Windows.SendTo", "W")
         Yunit.Assert(run.Press(0x08, 0)["kind"] = "level" && run.Path.Length = 1, "Backspace goes up")
         Yunit.Assert(run.Press(0x08, 0)["kind"] = "other", "at the top Backspace is another key")
         Yunit.Assert(run.Press(0x1B, 0)["kind"] = "escape", "Escape")
         Yunit.Assert(run.Released("LAlt") && run.Counted(["LAlt"]) = 2, "Alt counts after its release")
         passing := HotkeyModeTable(ModeLines("P.E=DoNothing`nP.@other=pass`nP.@show=400`nP.Next.F=DoNothing`nP.X=EnterHotkeyMode(P.Next)"), NoProblems)
         Yunit.Assert(passing.Problems.Length = 0 && passing.Level("P.Next")["show"] = 400, "options")
         Yunit.Assert(HotkeyModeRun(passing, "P", []).Press(0x51, 0)["kind"] = "passed", "@other=pass")
         try {
            HotkeyModeRun(table, "Nothing", [])
            Yunit.Assert(false, "an unknown mode")
         } catch ValueError {
         }
      }

      Test_06_the_menu_state_is_the_one_of_the_rust_version() {
         table := HotkeyModeTable(ModeLines(HotkeyModesTests.SAMPLE), KnownActions)
         run := HotkeyModeRun(table, "Windows", [])
         state := run.MenuState(4, ["LShift"], (name) => Map("label", "Label of " name, "group", "WindowManager"))
         Yunit.Assert(state["type"] = "mode" && state["trail"][1] = "Window keys" && state["layer"] = "+" && state["held"][1] = "LShift" && state["view"] = "list", "the head")
         keys := state["keys"]
         Yunit.Assert(keys[2]["key"] = "M" && keys[2]["mods"] = "+" && keys[2]["action"] = "MinimizeWindow" && keys[3]["next"] = "SendTo" && keys[4]["key"] = "vkBE", "the keys")
         Yunit.Assert(state["actions"]["MinimizeWindow"]["label"] = "Label of MinimizeWindow" && !state["actions"].Has("EnterHotkeyMode"), "the names")
      }
   }

   class Plugin {
      Test_01_a_key_runs_its_action_and_the_mode_ends() {
         modes := TestModes(FakeModesApp(Map("W.E", "ToggleWindowMaximized", "W.S", "EnterHotkeyMode(W.Send)", "W.Send.1", "Go(1)")))
         modes.down["LAlt"] := true
         Yunit.Assert(modes.EnterHotkeyMode("W") && modes.hookOn && modes.watching && modes.menu.IsShown, "the mode is on with its menu")
         state := modes.menu.states[1]
         Yunit.Assert(state["actions"]["ToggleWindowMaximized"]["group"] = "WindowManager" && state["actions"]["ToggleWindowMaximized"]["label"] = "Toggle maximize", "labels and groups")
         modes.Press("E")
         Yunit.Assert(!modes.IsOn && !modes.hookOn && !modes.watching && !modes.menu.IsShown, "the mode ended")
         Yunit.Assert(modes.sent.Length = 1 && modes.sent[1] = "{Blind}{vkE8}", "Alt is down, so its release gets a mask")
         Yunit.Assert(modes.App.ran.Length = 1 && modes.App.ran[1] = "ToggleWindowMaximized", "the action ran")
         Yunit.Assert(modes._hotkeyDuringMode("vk45"), "the hotkey E of the same press does nothing")
      }

      Test_02_levels_repeats_escape_and_other_keys() {
         modes := TestModes(FakeModesApp(Map("W.E", "A", "W.S", "EnterHotkeyMode(W.Send)", "W.Send.1", "Go(1)")))
         modes.EnterHotkeyMode("W")
         modes.Press("S")
         Yunit.Assert(modes.IsOn && modes._run.Level["name"] = "W.Send" && modes.menu.states.Length = 2, "the next level")
         modes.Press("S")
         Yunit.Assert(modes.IsOn, "a held key repeats and does nothing")
         modes.Release("S")
         modes.Press("Q")
         Yunit.Assert(!modes.IsOn && !modes.sent.Length, "another key ends the mode and is swallowed")
         modes.EnterHotkeyMode("W")
         modes.Press("Esc")
         Yunit.Assert(!modes.IsOn, "Escape")
         Yunit.Assert(modes.App.ran.Length = 0, "nothing ran")
      }

      Test_03_hotkeys_go_to_the_mode_and_the_entry_hotkey_ends_it() {
         modes := TestModes(FakeModesApp(Map("W.E", "A")))
         Yunit.Assert(!modes._hotkeyDuringMode("!F1"), "without a mode the hotkeys run")
         modes.EnterHotkeyMode("W")
         Yunit.Assert(modes._hotkeyDuringMode("~*vk45 up") && modes.IsOn, "the up hotkey of a key does nothing")
         Yunit.Assert(modes._hotkeyDuringMode("!vk70") && !modes.IsOn, "Alt+F1 again ends the mode")
         modes.EnterHotkeyMode("W")
         Yunit.Assert(!modes.EnterHotkeyMode("W") && !modes.IsOn, "the action again ends the mode")
      }

      Test_04_clicks_windows_timeout_and_suspend_end_the_mode() {
         modes := TestModes(FakeModesApp(Map("W.E", "A", "W.@timeout", "1000")))
         modes.physical["XButton1"] := true
         modes.EnterHotkeyMode("W")
         modes._watch()
         Yunit.Assert(modes.IsOn, "the button of the entry is still down")
         modes.physical.Delete("XButton1")
         modes._watch()
         modes.physical["XButton1"] := true
         modes._watch()
         Yunit.Assert(!modes.IsOn, "a new click ends the mode")
         modes.EnterHotkeyMode("W")
         modes.active := 200
         modes._watch()
         Yunit.Assert(!modes.IsOn, "another window ends the mode")
         modes.active := 100
         modes.EnterHotkeyMode("W")
         modes._lastKeyAt := A_TickCount - 1500
         modes._watch()
         Yunit.Assert(!modes.IsOn, "the timeout")
         modes.EnterHotkeyMode("W")
         modes.BeforeAppSuspend()
         Yunit.Assert(!modes.IsOn && !modes.hookOn, "suspend")
      }

      Test_05_a_pass_key_goes_to_the_program() {
         modes := TestModes(FakeModesApp(Map("W.E", "A", "W.@other", "pass")))
         modes.EnterHotkeyMode("W")
         modes.Press("Q")
         Yunit.Assert(!modes.IsOn && modes.sent.Length = 1 && modes.sent[1] = "{Blind}{vk51 down}", "Q goes on")
      }

      Test_06_unknown_modes_and_bad_lines_tell_the_user() {
         modes := TestModes(FakeModesApp(Map("W.E", "Missing", "W.F", "A")))
         Yunit.Assert(modes.App.logs.Length = 1 && InStr(modes.App.logs[1], "unknown action"), "the bad line is in Logs")
         Yunit.Assert(!modes.EnterHotkeyMode("Nothing") && InStr(modes.App.infos[1], "no hotkey mode"), "an unknown mode")
      }

      Test_07_the_settings_page_saves_the_whole_section() {
         app := FakeModesApp(Map("Old.E", "A"))
         modes := TestModes(app)
         state := jsongo.Parse(modes.GetModesJson())
         Yunit.Assert(state["ok"] && state["modes"].Length = 1 && state["modes"][1]["name"] = "Old", "the page gets the modes")
         bad := jsongo.Parse(modes.SaveModesJson('{"modes":[{"name":"N","keys":[{"key":"E","action":"Missing"}]}]}'))
         Yunit.Assert(!bad["ok"] && app.Config.saved = 0, "nothing is saved with a problem")
         good := jsongo.Parse(modes.SaveModesJson('{"modes":[{"name":"N","title":"New","keys":[{"key":"e","action":"A"}]}]}'))
         Yunit.Assert(good["ok"] && app.Config.saved = 1 && app.Config["HOTKEY_MODES"].Count = 2 && app.Config["HOTKEY_MODES"]["N.E"] = "A", "saved")
         Yunit.Assert(!app.Config["HOTKEY_MODES"].Has("Old.E"), "the old mode is gone")
         Yunit.Assert(modes.EnterHotkeyMode("N"), "the new mode works at once")
      }
   }
}

JoinLines(lines) {
   text := ""
   for line in lines
      text .= (text = "" ? "" : "|") line[1] "=" line[2]
   return text
}
